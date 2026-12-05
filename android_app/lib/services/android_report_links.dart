import 'dart:convert';
import 'android_opened_lifecycle.dart';

/// Local-only UUID links. No reporting or network requests.
class AndroidReportLinks {
  static const key = 'dsReportBotLinksV1';
  static const getType = 'DS_REPORT_LINK_GET';
  static const addType = 'DS_REPORT_LINK_ADD';
  static const clearType = 'DS_REPORT_LINK_CLEAR';
  static const types = {getType, addType, clearType};
  static final _id = RegExp(r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$', caseSensitive:false);
  static final _link = RegExp(r'^https://spicychat\.ai/chatbot/([0-9a-f-]{36})$', caseSensitive:false);
  static final _listing = RegExp(r'^/(?:[a-z]{2}(?:-[a-z]{2})?(?:/|$))?(?:(?:recommended-bots|discover|search-chatbot)/?|creator(?:/[^/]+)?/?)?$', caseSensitive:false);
  static bool permits(String type, Uri uri) =>
      (type == getType || type == addType) && AndroidOpenedLifecycle.trusted(uri) && _listing.hasMatch(uri.path);
  static bool permitsOptions(String type) => type == getType || type == clearType;

  static Map<String,dynamic> apply(Object? stored, Map<String,dynamic> request) {
    if (stored != null && stored is! List) throw const FormatException('Invalid collector store');
    final links = <String>{};
    for (final raw in (stored as List? ?? const [])) {
      if (raw is! String) throw const FormatException('Invalid collector row');
      final id = _link.firstMatch(raw)?.group(1);
      if (id == null || !_id.hasMatch(id)) throw const FormatException('Invalid collector link');
      links.add('https://spicychat.ai/chatbot/${id.toLowerCase()}');
    }
    switch (request['type']) {
      case getType:
        return {'ok':true,'links':links.toList(),'count':links.length};
      case clearType:
        return {'ok':true,'count':0,'encoded':'[]'};
      case addType:
        final id = request['id'];
        if (id is! String || !_id.hasMatch(id)) return {'ok':false,'error':'Invalid chatbot UUID'};
        final link = 'https://spicychat.ai/chatbot/${id.toLowerCase()}';
        if (links.contains(link)) return {'ok':true,'added':false,'link':link,'count':links.length};
        if (links.length >= 20000) return {'ok':false,'error':'Collector full; copy and clear first'};
        links.add(link);
        return {'ok':true,'added':true,'link':link,'count':links.length,'links':links.toList(),'encoded':jsonEncode(links.toList())};
      default:
        return {'ok':false,'error':'Invalid collector action'};
    }
  }
}
