import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

// DS_ANDROID_035_GUIDE: same fixed public resource as QoL 0.3.5.
// No credentials, editor text, user/account data, redirects or external URLs.
class AndroidOptimizationGuide {
  static final instance = AndroidOptimizationGuide._();
  AndroidOptimizationGuide._();

  static const maxBytes = 1024 * 1024;
  static final endpoint = Uri.parse(
    'https://spicychatarchive.drache.uk/data/character-optimization-guide.json',
  );
  static final _editor = RegExp(
    r'^/(?:[a-z]{2}/)?(?:chatbot/(?:create|edit|[^/]+/edit)|personas?/(?:create|edit)|lorebooks?/(?:create|edit|[^/]+/edit))(?:/|$)',
    caseSensitive: false,
  );

  static bool allows(Uri uri, Map<dynamic, dynamic> message) =>
      uri.scheme == 'https' && uri.port == 443 && uri.userInfo.isEmpty &&
      const {'spicychat.ai', 'www.spicychat.ai'}.contains(uri.host) &&
      _editor.hasMatch(uri.path) && message.length == 1 &&
      message['type'] == 'DS_CHARACTER_OPTIMIZATION_GUIDE_FETCH';

  // Only one active public download. No polling or native persistent cache;
  // QoL owns the cached recommendation lifecycle and full schema validation.
  Future<Map<String, dynamic>>? _pending;
  Future<Map<String, dynamic>> fetch() async {
    final prior = _pending;
    if (prior != null) return prior;
    final task = _fetch();
    _pending = task;
    try {
      return await task;
    } finally {
      if (identical(_pending, task)) _pending = null;
    }
  }

  Future<Map<String, dynamic>> _fetch() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final raw = await _download(client).timeout(const Duration(seconds: 12));
      return {'ok': true, 'raw': raw};
    } on TimeoutException {
      return {'ok': false, 'error': 'Archive guide download timed out'};
    } on FormatException catch (error) {
      return {'ok': false, 'error': error.message};
    } catch (_) {
      return {'ok': false, 'error': 'Archive guide download unavailable'};
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _download(HttpClient client) async {
    final request = await client.getUrl(endpoint);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw const FormatException('Archive guide HTTP request failed');
    }
    return readBounded(response, declaredLength: response.contentLength);
  }

  // Byte limit applies to the actual (including decompressed) response body.
  // QoL's full validator remains authoritative; do not execute downloaded data.
  static Future<String> readBounded(Stream<List<int>> body, {int declaredLength = -1}) async {
    if (declaredLength > maxBytes) {
      throw const FormatException('Guide exceeds 1 MiB');
    }
    var size = 0;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in body) {
      size += chunk.length;
      if (size > maxBytes) throw const FormatException('Guide exceeds 1 MiB');
      bytes.add(chunk);
    }
    // Use fixed errors; do not expose response content in exception messages.
    try {
      final raw = utf8.decode(bytes.takeBytes());
      final data = jsonDecode(raw);
      if (data is! Map || data['schemaVersion'] != 1 ||
          data['contract'] != 'spicychat-character-optimization-guide-v1' ||
          data['guideVersion'] is! int || (data['guideVersion'] as int) < 1) {
        throw const FormatException('Invalid Archive guide');
      }
      return raw;
    } on FormatException {
      throw const FormatException('Invalid Archive guide v1');
    }
  }
}
