import 'dart:convert';

import '../models/android_chat_tab.dart';
import 'android_incoming_link.dart';

/// One local navigation checkpoint, independent of optional chat tabs.
/// No query strings, authentication redirects or conversation text are stored.
class AndroidPageCheckpoint {
  static const _listing = <String>{
    '/favorite-bots', '/recommended-bots', '/discover', '/personas',
    '/my-creations/chatbots', '/my-creations/lorebooks', '/my-creations/groups',
    '/creators/leaderboard', '/blocked-creators',
  };

  static String? safeRoute(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https' ||
        !const {'spicychat.ai', 'www.spicychat.ai'}.contains(uri.host) ||
        uri.hasPort || uri.userInfo.isNotEmpty || uri.hasQuery ||
        uri.hasFragment || raw.length > 2048 || raw.contains('%')) return null;
    if (AndroidIncomingLink.parse(raw) == null && !_listing.contains(uri.path)) {
      return null;
    }
    // A chatbot-only /chat route may create or resolve a conversation.
    if (uri.path.startsWith('/chat/') &&
        uri.pathSegments.where((s) => s.isNotEmpty).length != 3) return null;
    return uri.toString();
  }

  final String route;
  final double scrollY;
  final String? anchor;
  final double offset;
  const AndroidPageCheckpoint._(this.route, this.scrollY, this.anchor, this.offset);

  static AndroidPageCheckpoint? create(String route, num scroll,
      {Object? anchor, Object? offset}) {
    final safe = safeRoute(route);
    if (safe == null || !scroll.isFinite) return null;
    return AndroidPageCheckpoint._(safe,
      scroll.toDouble().clamp(0, 100000000).toDouble(),
      AndroidChatTab.validAnchor(anchor), AndroidChatTab.safeOffset(offset));
  }

  String encode() => jsonEncode({'version': 1, 'route': route,
    'scrollY': scrollY, 'anchor': anchor, 'offset': offset});

  static AndroidPageCheckpoint? decode(String? raw) {
    if (raw == null || raw.length > 4096) return null;
    try {
      final row = jsonDecode(raw);
      if (row is! Map || row['version'] != 1 ||
          row['route'] is! String || row['scrollY'] is! num) return null;
      return create(row['route'] as String, row['scrollY'] as num,
          anchor: row['anchor'], offset: row['offset']);
    } catch (_) { return null; }
  }
}
