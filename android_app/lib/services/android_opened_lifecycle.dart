/// QoL 0.3.13 Opened contract. Temporary membership never becomes history.
class AndroidOpenedLifecycle {
  static const temporaryKey = 'dsqTemporaryOpenedV1';
  static const historyKey = 'openedChats';
  static const metadataKey = 'openedChatMeta';
  static const preferenceKeys = ['settings', 'dsSettingV1:enabled', 'dsSettingV1:trackOpenedChats'];
  static const readKeys = [...preferenceKeys, historyKey, metadataKey, 'blockedBots', 'botStatusIgnoredIdsV1'];
  static final _uuid = RegExp(r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$', caseSensitive: false);
  static final _route = RegExp(r'^/(?:[a-z]{2}/)?chat/([^/]+)(?:/([^/]+))?/?$', caseSensitive: false);
  static final _list = RegExp(r'^/(?:[a-z]{2}/)?chats?/?$', caseSensitive: false);
  static final _worker = RegExp(r'dsQol|ds-research-export|dsQuick', caseSensitive: false);
  static bool validId(Object? value) => value is String && _uuid.hasMatch(value);
  static bool trusted(Uri u) => u.scheme == 'https' && u.userInfo.isEmpty && u.port == 443 &&
      const {'spicychat.ai','www.spicychat.ai'}.contains(u.host) && !_worker.hasMatch(u.query);
  static String? botId(String raw) {
    final u = Uri.tryParse(raw);
    if (u == null || !trusted(u)) return null;
    final m = _route.firstMatch(u.path);
    if (m == null || !validId(m.group(1)) || (m.group(2) != null && !validId(m.group(2)))) return null;
    return m.group(1)!.toLowerCase();
  }
  static List<String> membership(Iterable<String> urls) =>
      (urls.map(botId).whereType<String>().toSet().toList()..sort());
  static bool enabled(Map<String, dynamic> raw) {
    final settings = raw['settings'];
    if (settings != null && settings is! Map) throw const FormatException('Invalid Opened settings');
    final map = settings is Map ? settings : const <String, dynamic>{};
    final enabled = raw['dsSettingV1:enabled'] ?? map['enabled'];
    final track = raw['dsSettingV1:trackOpenedChats'] ?? map['trackOpenedChats'];
    if ((enabled != null && enabled is! bool) || (track != null && track is! bool)) {
      throw const FormatException('Invalid Opened preference');
    }
    return enabled != false && track == true;
  }
  static bool permitsRows(Object? rows, Uri url, {required bool foreground}) {
    if (!trusted(url) || rows is! List || rows.isEmpty || rows.length > 1000) return false;
    final current = botId(url.toString()), list = _list.hasMatch(url.path);
    if (current == null && !list) return false;
    for (final row in rows) {
      if (row is! Map || !validId(row['id'])) return false;
      final evidence = row['evidence'];
      if (!const {'history','user-message','greeting-save','manual'}.contains(evidence)) return false;
      if (list) {
        if (!foreground || evidence != 'history') return false;
      } else if ((row['id'] as String).toLowerCase() != current || (!foreground && evidence == 'manual')) {
        return false;
      }
    }
    return true;
  }
  static Set<String> _ids(Object? value) {
    if (value == null) return <String>{};
    if (value is! List) throw const FormatException('Invalid Opened exclusion list');
    return value.map((v) => v is Map ? v['id'] : v).whereType<String>().map((s) => s.toLowerCase()).toSet();
  }
  /// Pure worker transform. Preserve existing IDs, metadata, and first evidence.
  /// Reject malformed history rather than replacing it with an empty store.
  static Map<String, dynamic> promote(Map<String, dynamic> raw, List<dynamic> rows, int now) {
    if (!enabled(raw)) return {'ok':false,'error':'Opened tracking disabled'};
    final storedIds = raw[historyKey], storedMeta = raw[metadataKey];
    if ((storedIds != null && (storedIds is! List || storedIds.any((v) => v is! String))) ||
        (storedMeta != null && storedMeta is! Map)) {
      throw const FormatException('Invalid Opened history');
    }
    final ids = <String>{...?(storedIds as List?)?.cast<String>()};
    final known = ids.map((s) => s.toLowerCase()).toSet();
    final meta = Map<String, dynamic>.from(storedMeta as Map? ?? const {});
    final blocked = raw['blockedBots'];
    final excluded = _ids(blocked is Map ? blocked['ids'] : blocked)
      ..addAll(_ids(raw['botStatusIgnoredIdsV1']));
    var added = 0, updated = 0;
    final accepted = <String>{};
    for (final row in rows) {
      final id = (row['id'] as String).toLowerCase(), evidence = row['evidence'];
      if (excluded.contains(id)) continue;
      final old = meta[id];
      if (old != null && old is! Map) throw const FormatException('Invalid Opened metadata');
      final prior = Map<String, dynamic>.from(old as Map? ?? const {});
      final next = <String, dynamic>{...prior,'id':id};
      final incoming = row['meta'];
      if (incoming is Map) {
        for (final field in ['name','image','creator','description','chatUrl','profileUrl']) {
          final value = incoming[field];
          if ((next[field] == null || next[field] == '') && value is String && value.length <= 4000) next[field] = value;
        }
        final count = incoming['userMessageCount'];
        final previous = prior['userMessageCount'];
        if (const {'user-message','history'}.contains(evidence) && count is int && count > 0 && count <= 9007199254740991 &&
            (previous is! num || count > previous)) {
          next['userMessageCount'] = count;
        }
      }
      next['savedAt'] ??= now;
      next['openedConfirmedAt'] ??= now;
      next['openedEvidence'] ??= evidence;
      if (evidence == 'history' || evidence == 'user-message') next['hasConfirmedUserMessage'] = true;
      if (evidence == 'greeting-save') {
        next['hasConfirmedGreetingSave'] = true;
        next['greetingSavedAt'] ??= now;
      }
      if (known.add(id)) { ids.add(id); added++; }
      // Compare scalar changes without serializing the whole store per row.
      if (next.length != prior.length || next.entries.any((e) => prior[e.key] != e.value)) {
        meta[id] = next; updated++;
      }
      accepted.add(id);
    }
    return {'ok':true,'added':added,'updated':updated,'accepted':accepted.toList(),
      if (updated > 0) metadataKey:meta, if (added > 0) historyKey:ids.toList()};
  }
}
