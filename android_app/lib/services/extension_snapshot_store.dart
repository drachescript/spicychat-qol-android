import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

/// App-private metadata only. Atomic rename on Android preserves the old
/// primary on failed writes. A backup is diagnostic/recovery evidence, never
/// an automatic source of permissions or package activation.
class ExtensionSnapshotStore {
  final Directory root;
  final String name;
  final int maxPayload;
  ExtensionSnapshotStore(this.root, this.name, {this.maxPayload = 1024 * 1024}) {
    if (!RegExp(r'^[a-z][a-z-]{0,63}$').hasMatch(name) ||
        maxPayload < 1 || maxPayload > 4 * 1024 * 1024) {
      throw ArgumentError('Invalid snapshot store');
    }
  }

  File get _primary => File('${root.path}/$name.json');
  File get _backup => File('${root.path}/$name.previous.json');
  static final _queues = <String, Future<void>>{};

  Future<T> _serial<T>(Future<T> Function() work) async {
    final key = _primary.absolute.path;
    final previous = _queues[key] ?? Future<void>.value();
    final task = previous.then((_) => work());
    final settled = task.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _queues[key] = settled;
    try {
      return await task;
    } finally {
      if (identical(_queues[key], settled)) _queues.remove(key);
    }
  }

  Future<List<int>?> _read(File file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return null;
    if (type != FileSystemEntityType.file ||
        await file.length() > maxPayload * 2 + 4096) {
      throw const FormatException('Invalid extension snapshot file');
    }
    final bytes = await file.readAsBytes();
    if (bytes.length > maxPayload * 2 + 4096) {
      throw const FormatException('Oversized extension snapshot');
    }
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic> || value.length != 3 ||
        value['schemaVersion'] != 1 || value['data'] is! String ||
        value['sha256'] is! String) {
      throw const FormatException('Invalid extension snapshot envelope');
    }
    final data = base64Decode(value['data'] as String);
    if (data.length > maxPayload ||
        sha256.convert(data).toString() != value['sha256']) {
      throw const FormatException('Extension snapshot checksum mismatch');
    }
    return List.unmodifiable(data);
  }

  Future<List<int>?> _active() async {
    final data = await _read(_primary);
    if (data == null && await _backup.exists()) {
      throw const FormatException('Primary missing; explicit recovery required');
    }
    return data;
  }

  Future<List<int>?> read() => _serial(_active);

  /// For explicit recovery inspection only; does not make the backup active.
  Future<List<int>?> readPrevious() => _serial(() => _read(_backup));

  /// Compare-and-swap prevents a stale screen or failed refresh overwriting
  /// newer state. A corrupt primary blocks normal writes.
  Future<void> replace(List<int> data, {required String? expectedSha256}) {
    final copy = List<int>.of(data);
    if (copy.length > maxPayload || copy.any((b) => b < 0 || b > 255)) {
      throw const FormatException('Invalid extension snapshot payload');
    }
    return _serial(() async {
      final old = await _active();
      final digest = old == null ? null : sha256.convert(old).toString();
      if (digest != expectedSha256) {
        throw StateError('Extension snapshot changed; reload before writing');
      }
      await root.create(recursive: true);
      if (old != null) await _atomic(_backup, old);
      await _atomic(_primary, copy);
    });
  }

  Future<void> _atomic(File target, List<int> data) async {
    final temporary = await root.createTemp('.snapshot-');
    try {
      final staging = File('${temporary.path}/value');
      await staging.writeAsString(jsonEncode({
        'schemaVersion': 1, 'data': base64Encode(data),
        'sha256': sha256.convert(data).toString(),
      }), flush: true);
      await staging.rename(target.path);
    } finally {
      try { await temporary.delete(recursive: true); } on FileSystemException {
        // No replay of a write that may have committed.
      }
    }
  }
}
