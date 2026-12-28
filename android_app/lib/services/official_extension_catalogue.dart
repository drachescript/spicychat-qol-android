import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'extension_host_policy.dart';
import 'extension_snapshot_store.dart';
import 'official_extension_registry.dart';

class CatalogueReply {
  final int status;
  final List<int> bytes;
  final String? etag;
  const CatalogueReply(this.status, this.bytes, {this.etag});
}

typedef CatalogueTransport = Future<CatalogueReply> Function(String? etag);

class ExtensionCatalogueSnapshot {
  final OfficialExtensionRegistry registry;
  final DateTime checkedAt;
  final bool fresh;
  const ExtensionCatalogueSnapshot(this.registry, this.checkedAt, {required this.fresh});
}

class _CachedCatalogue {
  final List<int> raw;
  final OfficialExtensionRegistry registry;
  final DateTime checkedAt;
  final String? etag;
  final String? snapshotDigest;
  _CachedCatalogue(this.raw, this.checkedAt, this.etag, this.snapshotDigest)
      : registry = OfficialExtensionRegistry.parse(raw);
}

/// Lazy, explicitly requested catalogue refresh; never polls or installs.
/// A returned fresh result refers to that refresh only, not to future admission.
class OfficialExtensionCatalogue {
  final ExtensionSnapshotStore _store;
  final CatalogueTransport _transport;
  Future<ExtensionCatalogueSnapshot>? _refreshing;

  OfficialExtensionCatalogue(Directory root, {CatalogueTransport? transport})
      : _store = ExtensionSnapshotStore(root, 'official-catalogue'),
        _transport = transport ?? _download;

  static String? _validator(dynamic value) {
    if (value == null) return null;
    if (value is! String || value.length > 512 ||
        !RegExp(r'^(?:W/)?"[!#-~]*"$').hasMatch(value)) {
      throw const FormatException('Invalid registry ETag');
    }
    return value;
  }

  Future<_CachedCatalogue?> _load() async {
    final bytes = await _store.read();
    if (bytes == null) return null;
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, dynamic> || value.length != 4 ||
        value['schemaVersion'] != 1 || value['body'] is! String ||
        value['checkedAt'] is! String || !value.containsKey('etag')) {
      throw const FormatException('Invalid registry cache');
    }
    return _CachedCatalogue(base64Decode(value['body'] as String),
        DateTime.parse(value['checkedAt'] as String).toUtc(),
        _validator(value['etag']), sha256.convert(bytes).toString());
  }

  Future<ExtensionCatalogueSnapshot?> cached() async {
    final value = await _load();
    return value == null ? null : ExtensionCatalogueSnapshot(
        value.registry, value.checkedAt, fresh: false);
  }

  Future<ExtensionCatalogueSnapshot> refresh() async {
    final existing = _refreshing;
    if (existing != null) return existing;
    final task = _refresh();
    _refreshing = task;
    try { return await task; } finally { _refreshing = null; }
  }

  Future<ExtensionCatalogueSnapshot> _refresh() async {
    final previous = await _load();
    final reply = await _transport(previous?.etag);
    final List<int> raw;
    final String? etag;
    if (reply.status == 304) {
      if (previous == null || previous.etag == null || reply.bytes.isNotEmpty ||
          (reply.etag != null && reply.etag != previous.etag)) {
        throw const FormatException('Unexpected registry not-modified response');
      }
      raw = previous.raw;
      etag = previous.etag;
    } else if (reply.status == 200) {
      raw = reply.bytes;
      etag = _validator(reply.etag);
    } else {
      throw StateError('Registry HTTP status ${reply.status}');
    }
    final candidate = OfficialExtensionRegistry.parse(raw);
    if (previous != null) candidate.requireNonConflictingSuccessor(previous.registry);
    final now = DateTime.now().toUtc();
    final encoded = utf8.encode(jsonEncode({
      'schemaVersion': 1, 'body': base64Encode(raw),
      'checkedAt': now.toIso8601String(), 'etag': etag,
    }));
    await _store.replace(encoded, expectedSha256: previous?.snapshotDigest);
    return ExtensionCatalogueSnapshot(candidate, now, fresh: true);
  }

  static Future<CatalogueReply> _download(String? etag) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    final clock = Stopwatch()..start();
    const budget = Duration(seconds: 20);
    Duration left() {
      final remaining = budget - clock.elapsed;
      if (remaining <= Duration.zero) throw TimeoutException('Registry request deadline');
      return remaining;
    }
    try {
      final request = await client.getUrl(Uri.parse(ExtensionHostPolicy.officialRegistry)).timeout(left());
      request.followRedirects = false;
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
      if (etag != null) request.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
      final response = await request.close().timeout(left());
      if (response.statusCode != 200 && response.statusCode != 304) {
        throw StateError('Registry HTTP status ${response.statusCode}');
      }
      if (response.contentLength > OfficialExtensionRegistry.maxBytes) {
        throw const FormatException('Oversized registry response');
      }
      final bytes = <int>[];
      final iterator = StreamIterator<List<int>>(response);
      try {
        while (await iterator.moveNext().timeout(left())) {
          if (bytes.length + iterator.current.length > OfficialExtensionRegistry.maxBytes) {
            throw const FormatException('Oversized registry response');
          }
          bytes.addAll(iterator.current);
        }
      } finally {
        client.close(force: true);
        await iterator.cancel();
      }
      return CatalogueReply(response.statusCode, bytes,
          etag: response.headers.value(HttpHeaders.etagHeader));
    } finally {
      client.close(force: true);
    }
  }
}
