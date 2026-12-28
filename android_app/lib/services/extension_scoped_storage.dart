import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'extension_inventory.dart';
import 'extension_snapshot_store.dart';

/// A native-side namespace, not an authorization token. The eventual native
/// message broker must derive this identity from the verified execution
/// context, never accept a namespace or repository claim from page JS.
class ExtensionScopedStorage {
  static const maxBytes = 1024 * 1024;
  static const maxKeys = 2048;
  final ExtensionSnapshotStore _store;
  final ExtensionRepositoryIdentity repository;

  ExtensionScopedStorage(Directory root, this.repository)
      : _store = ExtensionSnapshotStore(
          Directory('${root.path}/data/${repository.githubRepositoryId}-'
              '${sha256.convert(utf8.encode(repository.source.identity))}'),
          'storage', maxPayload: maxBytes);

  Future<ExtensionStorageSnapshot> load() async {
    final raw = await _store.read();
    if (raw == null) return ExtensionStorageSnapshot._({}, null);
    final value = jsonDecode(utf8.decode(raw));
    if (value is! Map<String,dynamic> || value.length != 4 ||
        value['schemaVersion'] != 1 ||
        value['repository'] != repository.source.identity ||
        value['repositoryId'] != repository.githubRepositoryId ||
        value['values'] is! Map<String,dynamic>) {
      throw const FormatException('Invalid extension storage namespace');
    }
    final values = value['values'] as Map<String,dynamic>;
    _validate(values);
    return ExtensionStorageSnapshot._(values, sha256.convert(raw).toString());
  }

  /// Native caller performs read/modify/write with optimistic revision check.
  /// No automatic replay on conflict; no access to legacy shared QoL keys.
  Future<ExtensionStorageSnapshot> replace(Map<String,dynamic> values,
      {required ExtensionStorageSnapshot expected}) async {
    _validate(values);
    final raw = utf8.encode(jsonEncode({
      'schemaVersion': 1, 'repositoryId': repository.githubRepositoryId,
      'repository': repository.source.identity, 'values': values,
    }));
    if (raw.length > maxBytes) throw const FormatException('Extension storage quota exceeded');
    // Decode independent bytes so the caller cannot mutate committed state.
    final copy = (jsonDecode(utf8.decode(raw)) as Map)['values'] as Map<String,dynamic>;
    await _store.replace(raw, expectedSha256: expected.revision);
    return ExtensionStorageSnapshot._(copy, sha256.convert(raw).toString());
  }

  static void _validate(Map<String,dynamic> values) {
    if (values.length > maxKeys) throw const FormatException('Too many extension storage keys');
    var nodes = 0;
    var chars = 0;
    void walk(dynamic value, int depth) {
      if (depth > 16 || ++nodes > 50000) throw const FormatException('Extension storage complexity exceeded');
      if (value == null || value is bool || (value is num && value.isFinite)) return;
      if (value is String) {
        chars += value.length;
      } else if (value is List) {
        for (final item in value) { walk(item, depth + 1); }
      } else if (value is Map) {
        for (final entry in value.entries) {
          final key = entry.key;
          if (key is! String || key.isEmpty || key.length > 512 ||
              key.contains('\u0000')) {
            throw const FormatException('Invalid storage key');
          }
          chars += key.length;
          walk(entry.value, depth + 1);
        }
      } else {
        throw const FormatException('Extension storage supports JSON values only');
      }
      if (chars > maxBytes) throw const FormatException('Extension storage quota exceeded');
    }
    walk(values, 0);
  }
}

class ExtensionStorageSnapshot {
  final Map<String,dynamic> values;
  final String? revision;
  ExtensionStorageSnapshot._(Map<String,dynamic> values, this.revision)
      : values = Map.unmodifiable(values);
}
