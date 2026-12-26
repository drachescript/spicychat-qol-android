import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'extension_host_policy.dart';
import 'extension_inventory.dart';

/// No token, cookies, WebView or redirect following. A repository response is
/// identity evidence, not evidence that its code is safe or compatible.
class ExtensionRepositoryReader {
  static Future<ExtensionRepositoryIdentity> verify(ExtensionSource source) async {
    final response = await readPublicGithub(
        Uri.https('api.github.com', '/repos/${source.identity}'), maxBytes: 128 * 1024);
    return parseIdentity(response, source);
  }

  static ExtensionRepositoryIdentity parseIdentity(List<int> response, ExtensionSource expected) {
    final value = jsonDecode(utf8.decode(response));
    if (value is! Map || value['id'] is! int || value['full_name'] is! String ||
        value['private'] != false || value['disabled'] != false ||
        value['html_url'] is! String ||
        (value['full_name'] as String).toLowerCase() != expected.identity) {
      throw const FormatException('Repository identity unavailable or changed');
    }
    final source = ExtensionSource.fromGitHub(value['html_url'] as String);
    if (source.identity != expected.identity) {
      throw const FormatException('Repository canonical URL changed');
    }
    return ExtensionRepositoryIdentity(source, value['id'] as int);
  }

  /// Bounded helper used only for explicit repository/package operations.
  /// URI creation is performed by trusted native callers, never extension JS.
  static Future<List<int>> readPublicGithub(Uri uri, {required int maxBytes}) async {
    if (uri.scheme != 'https' || !const {'api.github.com', 'raw.githubusercontent.com'}.contains(uri.host) ||
        uri.userInfo.isNotEmpty || uri.hasPort || uri.hasFragment ||
        maxBytes < 1 || maxBytes > 8 * 1024 * 1024) {
      throw const FormatException('Invalid GitHub request');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    final clock = Stopwatch()..start();
    Duration left() {
      final remaining = const Duration(seconds: 30) - clock.elapsed;
      if (remaining <= Duration.zero) throw TimeoutException('GitHub request deadline');
      return remaining;
    }
    try {
      final request = await client.getUrl(uri).timeout(left());
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, 'DragonScript-Android-ExtensionHost/1');
      if (uri.host == 'api.github.com') {
        request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
        request.headers.set('X-GitHub-Api-Version', '2022-11-28');
      }
      final response = await request.close().timeout(left());
      if (response.statusCode != 200) throw StateError('GitHub HTTP ${response.statusCode}');
      if (response.contentLength > maxBytes) throw const FormatException('GitHub response too large');
      final result = <int>[];
      final iterator = StreamIterator<List<int>>(response);
      try {
        while (await iterator.moveNext().timeout(left())) {
          if (result.length + iterator.current.length > maxBytes) {
            throw const FormatException('GitHub response too large');
          }
          result.addAll(iterator.current);
        }
      } finally {
        client.close(force: true);
        await iterator.cancel();
      }
      return result;
    } finally {
      client.close(force: true);
    }
  }
}
