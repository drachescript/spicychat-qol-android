import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/android_chat_tab.dart';
import 'android_live_tab_policy.dart';

/// Saved Android chat-tab state, independent of the live renderer budget.
/// Retained WebViews are managed by the foreground host, never persisted.
class AndroidTabsService extends ChangeNotifier {
  AndroidTabsService({bool Function(String)? conversationProtected})
      : _conversationProtected = conversationProtected;
  final bool Function(String)? _conversationProtected;
  bool isProtected(AndroidChatTab tab) => !tab.isHome &&
      (_conversationProtected?.call(tab.url) ?? false);
  static const _enabledKey = 'android.chatTabs.enabled';
  static const _restoreKey = 'android.chatTabs.restoreAfterRestart';
  static const _maxTabsKey = 'android.chatTabs.maxChatTabs';
  static const _modeKey = 'android.chatTabs.liveMode';
  AndroidLiveTabMode _liveMode = AndroidLiveTabMode.lightweight;
  AndroidLiveTabMode get liveMode => _liveMode;

  Future<void> setLiveMode(AndroidLiveTabMode mode) async {
    if (mode == _liveMode) return;
    _liveMode = mode;
    await _prefs?.setString(_modeKey, mode.name);
    notifyListeners();
  }
  static const _tabsKey = 'android.chatTabs.savedTabs';
  static const _activeKey = 'android.chatTabs.activeTabId';
  static const _stateKey = 'android.chatTabs.stateV2';
  Future<void> _writeLane = Future<void>.value();
  int _writeRevision = 0;

  static const homeId = 'home';
  static const homeUrl = 'https://spicychat.ai/';

  SharedPreferences? _prefs;

  bool _enabled = false;
  bool _restoreAfterRestart = true;
  int _maxChatTabs = 8;
  final List<AndroidChatTab> _tabs = <AndroidChatTab>[];
  // Session-local undo, no extra history is written to disk.
  final List<AndroidChatTab> _recentlyClosed = <AndroidChatTab>[];
  List<AndroidChatTab> get recentlyClosed => List.unmodifiable(_recentlyClosed);

  void togglePin(String id) {
    final tab = tabById(id);
    if (!_enabled || tab == null || tab.isHome) return;
    if (!tab.pinned && _tabs.where((item) => item.pinned && !item.isHome).length >= 31) {
      return;
    }
    tab.pinned = !tab.pinned;
    _trimToLimit();
    _persistSoon();
    notifyListeners();
  }

  void moveTab(String id, int delta) {
    if (!_enabled || (delta != -1 && delta != 1)) return;
    final from = _tabs.indexWhere((tab) => tab.id == id);
    final to = from + delta;
    if (from <= 0 || to <= 0 || to >= _tabs.length) return;
    final tab = _tabs.removeAt(from);
    _tabs.insert(to, tab);
    _persistSoon();
    notifyListeners();
  }

  void _rememberClosed(AndroidChatTab tab) {
    if (tab.isHome) return;
    _recentlyClosed.removeWhere((item) => item.id == tab.id);
    _recentlyClosed.insert(0, AndroidChatTab.fromJson(tab.toJson()));
    if (_recentlyClosed.length > 12) _recentlyClosed.removeLast();
  }

  AndroidChatTab? reopenLastClosed() {
    if (!_enabled || _recentlyClosed.isEmpty) return null;
    final tab = _recentlyClosed.removeAt(0);
    final existing = _findChat(tab.url);
    if (existing != null) {
      notifyListeners();
      return existing;
    }
    // Reopening a saved route must not evict the currently displayed tab.
    if (chatTabCount >= _maxChatTabs &&
        !_tabs.any((item) => !item.isHome && !item.pinned && !isProtected(item) && item.id != _activeTabId)) {
      _recentlyClosed.insert(0, tab);
      notifyListeners();
      return null;
    }
    if (tab.pinned && _tabs.where((item) => item.pinned && !item.isHome).length >= 31) {
      tab.pinned = false;
    }
    _makeRoomForNewChat();
    _tabs.add(tab);
    _persistSoon();
    notifyListeners();
    return tab;
  }
  String _activeTabId = homeId;
  String? _previousTabId;

  bool get enabled => _enabled;
  bool get restoreAfterRestart => _restoreAfterRestart;
  int get maxChatTabs => _maxChatTabs;
  List<AndroidChatTab> get tabs => List.unmodifiable(_tabs);
  String get activeTabId => _activeTabId;
  int get chatTabCount => _tabs.where((tab) => !tab.isHome).length;

  AndroidChatTab? get activeTab => tabById(_activeTabId);

  AndroidChatTab? get previousTab {
    final previous = _previousTabId;
    if (previous == null) return null;
    return tabById(previous);
  }

  Future<void> init() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      _enabled = _prefs?.getBool(_enabledKey) ?? false;
      _restoreAfterRestart = _prefs?.getBool(_restoreKey) ?? true;
      _maxChatTabs = _normalizeMax(_prefs?.getInt(_maxTabsKey) ?? 8);
      _liveMode = AndroidLiveTabMode.values.firstWhere(
        (mode) => mode.name == _prefs?.getString(_modeKey),
        orElse: () => AndroidLiveTabMode.lightweight,
      );

      if (_enabled && _restoreAfterRestart) {
        _loadSavedTabs();
      }
    } catch (e) {
      debugPrint('[AndroidTabs] Could not load preferences: $e');
    }

    _ensureHome();

    if (!_enabled || !_restoreAfterRestart) {
      _tabs
        ..clear()
        ..add(_newHome());
      _activeTabId = homeId;
      _previousTabId = null;
    }
  }

  static bool isSpicyChatUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return uri.scheme == 'https' && uri.userInfo.isEmpty && uri.port == 443 &&
        (host == 'spicychat.ai' || host == 'www.spicychat.ai');
  }

  static bool isChatUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || !isSpicyChatUrl(raw)) return false;
    final parts = uri.pathSegments;
    final index = parts.isNotEmpty && RegExp(r'^[a-z]{2}(?:-[a-z]{2})?$', caseSensitive: false).hasMatch(parts.first) ? 1 : 0;
    return parts.length >= index + 2 && parts.length <= index + 3 && parts[index] == 'chat';
  }

  static String normalizedRoute(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null) return raw;
    return uri.removeFragment().toString();
  }

  static List<String> _chatIdentityParts(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null) return const <String>[];
    if (!isChatUrl(raw)) return const <String>[];
    final parts = uri.pathSegments;
    final index = parts.first == 'chat' ? 0 : 1;
    final identity = <String>[];
    if (parts.length > index + 1 && parts[index + 1].isNotEmpty) identity.add(parts[index + 1].toLowerCase());
    if (parts.length > index + 2 && parts[index + 2].isNotEmpty) identity.add(parts[index + 2].toLowerCase());
    return identity;
  }

  static bool sameChat(String a, String b) {
    final aa = _chatIdentityParts(a);
    final bb = _chatIdentityParts(b);
    if (aa.isEmpty || bb.isEmpty) return false;
    if (aa.first != bb.first) return false;

    // Equality is not a wildcard. Only a directed active navigation may
    // resolve a temporary bot route into a saved conversation.
    return aa.length == bb.length && (aa.length == 1 || aa[1] == bb[1]);
  }

  // Exact route, same resolved conversation, or a temporary route resolving
  // into its own conversation. Never match a resolved target to a bot-only URL.
  static bool matchesTargetRoute(String target, String actual) {
    if (!isSpicyChatUrl(target) || !isSpicyChatUrl(actual)) return false;
    if (normalizedRoute(target) == normalizedRoute(actual)) return true;
    if (sameChat(target, actual)) return true;
    final a = _chatIdentityParts(target), b = _chatIdentityParts(actual);
    return a.length == 1 && b.length == 2 && a.first == b.first;
  }

  static bool isResolvedChat(String raw) => isChatUrl(raw) && _hasConversationId(raw);

  static bool _hasConversationId(String raw) {
    return _chatIdentityParts(raw).length >= 2;
  }

  AndroidChatTab _newHome() => AndroidChatTab(
        id: homeId,
        title: 'Home',
        url: homeUrl,
        isHome: true,
      );

  void _ensureHome() {
    final existing =
        _tabs.where((tab) => tab.isHome || tab.id == homeId).toList();
    if (existing.isEmpty) {
      _tabs.insert(0, _newHome());
      return;
    }

    final home = existing.first;
    home.id = homeId;
    home.isHome = true;
    home.title = 'Home';
    _tabs.removeWhere(
      (tab) => tab != home && (tab.isHome || tab.id == homeId),
    );
    if (_tabs.first != home) {
      _tabs.remove(home);
      _tabs.insert(0, home);
    }
  }

  AndroidChatTab? tabById(String id) {
    for (final tab in _tabs) {
      if (tab.id == id) return tab;
    }
    return null;
  }

  int _normalizeMax(int value) {
    const allowed = <int>[3, 5, 8, 12, 16, 24, 32];
    return allowed.contains(value) ? value : 8;
  }

  void _loadSavedTabs() {
    final snapshot = _prefs?.getString(_stateKey);
    final raw = snapshot ?? _prefs?.getString(_tabsKey);
    if (raw == null || raw.trim().isEmpty) return;

    try {
      final decoded = jsonDecode(raw);
      final rows = snapshot == null ? decoded : (decoded is Map ? decoded['tabs'] : null);
      if (rows is! List) throw const FormatException('Invalid tab snapshot');

      _tabs.clear();
      final seen = <String>{};
      for (final item in rows) {
        if (item is! Map) continue;
        final tab = AndroidChatTab.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (tab.id.isEmpty || !isSpicyChatUrl(tab.url) || !seen.add(tab.id)) continue;
        if (!tab.scrollY.isFinite || tab.scrollY < 0) tab.scrollY = 0;
        _tabs.add(tab);
      }

      _ensureHome();
      final savedActive = snapshot == null ? _prefs?.getString(_activeKey)
          : (decoded as Map)['activeTabId']?.toString();
      if (savedActive != null && tabById(savedActive) != null) {
        _activeTabId = savedActive;
      } else {
        _activeTabId = homeId;
      }
      final savedPrevious = snapshot == null ? null : (decoded as Map)['previousTabId']?.toString();
      _previousTabId = savedPrevious != _activeTabId && savedPrevious != null && tabById(savedPrevious) != null
          ? savedPrevious : null;
      _trimToLimit();
    } catch (e) {
      debugPrint('[AndroidTabs] Could not parse saved tabs: $e');
      _tabs
        ..clear()
        ..add(_newHome());
      _activeTabId = homeId;
    }
  }

  Future<void> _persistPreferences() async {
    final prefs = _prefs;
    if (prefs == null) return;
    try {
      await prefs.setBool(_enabledKey, _enabled);
      await prefs.setBool(_restoreKey, _restoreAfterRestart);
      await prefs.setInt(_maxTabsKey, _maxChatTabs);
    } catch (e) {
      debugPrint('[AndroidTabs] Could not save preferences: $e');
    }
  }

  Future<void> _queueTabWrite(Future<void> Function() write) {
    final task = _writeLane.then((_) => write());
    _writeLane = task.catchError((Object error, StackTrace stack) {
      debugPrint('[AndroidTabs] Could not save tab state: $error');
    });
    return _writeLane;
  }

  Future<void> _persistTabs() {
    if (!_enabled || !_restoreAfterRestart) return Future<void>.value();
    final prefs = _prefs;
    if (prefs == null) return Future<void>.value();
    final revision = ++_writeRevision;
    final snapshot = jsonEncode({
      'tabs': _tabs.map((tab) => tab.toJson()).toList(),
      'activeTabId': _activeTabId,
      'previousTabId': _previousTabId,
    });
    return _queueTabWrite(() async {
      if (revision != _writeRevision || !_enabled || !_restoreAfterRestart) return;
      if (!await prefs.setString(_stateKey, snapshot)) {
        throw StateError('Tab snapshot write failed');
      }
    });
  }

  Future<void> _clearPersistedTabs() {
    ++_writeRevision;
    final prefs = _prefs;
    return _queueTabWrite(() async {
      if (prefs == null) return;
      await prefs.remove(_stateKey);
      await prefs.remove(_tabsKey);
      await prefs.remove(_activeKey);
    });
  }

  void _persistSoon() {
    unawaited(_persistTabs());
  }

  Future<void> setEnabled(bool value) async {
    if (_enabled == value) return;

    _enabled = value;
    _recentlyClosed.clear();
    _previousTabId = null;
    _tabs
      ..clear()
      ..add(_newHome());
    _activeTabId = homeId;

    if (!value) {
      // Opt-out is clean: no stale tab state is kept behind the scenes.
      await _clearPersistedTabs();
    }

    await _persistPreferences();
    if (value) await _persistTabs();
    notifyListeners();
  }

  Future<void> setRestoreAfterRestart(bool value) async {
    if (_restoreAfterRestart == value) return;
    _restoreAfterRestart = value;

    if (!value) {
      await _clearPersistedTabs();
    } else {
      await _persistTabs();
    }

    await _persistPreferences();
    notifyListeners();
  }

  Future<void> setMaxChatTabs(int value) async {
    final normalized = _normalizeMax(value);
    if (_maxChatTabs == normalized) return;

    _maxChatTabs = normalized;
    _trimToLimit();
    await _persistPreferences();
    await _persistTabs();
    notifyListeners();
  }

  void _trimToLimit() {
    while (chatTabCount > _maxChatTabs) {
      final candidates = _tabs
          .where((tab) => !tab.isHome && !tab.pinned && !isProtected(tab) && tab.id != _activeTabId)
          .toList()
        ..sort((a, b) => a.lastUsedAtMs.compareTo(b.lastUsedAtMs));

      if (candidates.isEmpty) break;
      _rememberClosed(candidates.first);
      _tabs.remove(candidates.first);
    }
  }

  void _makeRoomForNewChat() {
    if (chatTabCount < _maxChatTabs) return;

    final candidates = _tabs
        .where((tab) => !tab.isHome && !tab.pinned && !isProtected(tab) && tab.id != _activeTabId)
        .toList()
      ..sort((a, b) => a.lastUsedAtMs.compareTo(b.lastUsedAtMs));

    if (candidates.isNotEmpty) {
      _rememberClosed(candidates.first);
      _tabs.remove(candidates.first);
      return;
    }

    final active = activeTab;
    if (active != null && !active.isHome && !active.pinned && !isProtected(active)) {
      _rememberClosed(active);
      _tabs.remove(active);
      _activeTabId = homeId;
    }
  }

  String _newTabId() => 'chat-${DateTime.now().microsecondsSinceEpoch}';

  String _fallbackChatTitle() => 'Chat ${chatTabCount + 1}';

  void _setActive(String id) {
    if (_activeTabId == id) {
      tabById(id)?.lastUsedAtMs = DateTime.now().millisecondsSinceEpoch;
      return;
    }

    if (tabById(_activeTabId) != null) {
      _previousTabId = _activeTabId;
    }
    _activeTabId = id;
    tabById(id)?.lastUsedAtMs = DateTime.now().millisecondsSinceEpoch;
  }

  void adoptCurrentPage({
    required String url,
    required double scrollY,
    String? title,
  }) {
    if (!_enabled || !isSpicyChatUrl(url)) return;

    if (isChatUrl(url)) {
      final current = activeTab;
      final existing = _findChat(url) ??
          (current != null && !current.isHome && matchesTargetRoute(current.url, url) ? current : null);
      if (existing != null) {
        if (existing.url != normalizedRoute(url)) {
          existing.messageAnchor = null;
          existing.anchorOffset = 0;
        }
        existing.url = normalizedRoute(url);
        existing.scrollY = scrollY;
        if (title != null && title.trim().isNotEmpty) {
          existing.title = title.trim();
        }
        _setActive(existing.id);
      } else {
        _makeRoomForNewChat();
        final tab = AndroidChatTab(
          id: _newTabId(),
          title: title?.trim().isNotEmpty == true
              ? title!.trim()
              : _fallbackChatTitle(),
          url: normalizedRoute(url),
          scrollY: scrollY,
        );
        _tabs.add(tab);
        _setActive(tab.id);
      }
    } else {
      final home = tabById(homeId)!;
      home.url = normalizedRoute(url);
      home.scrollY = scrollY;
      _setActive(homeId);
    }

    _persistSoon();
    notifyListeners();
  }

  AndroidChatTab? _findChat(String url) {
    final incomingHasConversation = _hasConversationId(url);

    for (final tab in _tabs) {
      if (tab.isHome) continue;

      // A bot-only temporary route is ambiguous if there are already full
      // conversations for that bot. Only reuse another temporary tab here.
      if (!incomingHasConversation && _hasConversationId(tab.url)) {
        continue;
      }

      if (sameChat(tab.url, url)) return tab;
    }
    return null;
  }

  AndroidTabRouteResult? handleRouteChange({
    required String previousUrl,
    required String newUrl,
    required double previousScrollY,
  }) {
    if (!_enabled || !isSpicyChatUrl(newUrl)) return null;

    final beforeId = _activeTabId;
    final previousActive = activeTab;

    if (previousActive != null &&
        isSpicyChatUrl(previousUrl) &&
        previousUrl != newUrl &&
        (previousActive.isHome ? !isChatUrl(previousUrl) :
          matchesTargetRoute(previousActive.url, previousUrl))) {
      previousActive.url = normalizedRoute(previousUrl);
      previousActive.scrollY = previousScrollY;
      previousActive.lastUsedAtMs = DateTime.now().millisecondsSinceEpoch;
    }

    bool created = false;
    AndroidChatTab target;

    if (isChatUrl(newUrl)) {
      final incomingHasConversation = _hasConversationId(newUrl);
      final activeHasConversation = previousActive != null &&
          _hasConversationId(previousActive.url);

      final exact = _findChat(newUrl);
      if (exact != null && exact != previousActive) {
        target = exact;
        // Retire only the active unresolved placeholder when it resolves into
        // an already-saved conversation. Never replace that saved identity.
        if (previousActive != null && !previousActive.isHome &&
            !activeHasConversation && incomingHasConversation &&
            matchesTargetRoute(previousActive.url, newUrl)) {
          _tabs.remove(previousActive);
        }
      } else if (previousActive != null &&
          !previousActive.isHome &&
          matchesTargetRoute(previousActive.url, newUrl) &&
          // Going from a resolved conversation back to /chat/<bot> may be
          // the start of a different conversation. Keep the old tab intact
          // and create a temporary tab instead.
          !(!incomingHasConversation && activeHasConversation)) {
        target = previousActive;
        if (target.url != normalizedRoute(newUrl)) {
          target.messageAnchor = null;
          target.anchorOffset = 0;
        }
        target.url = normalizedRoute(newUrl);
      } else {
        final existing = _findChat(newUrl);
        if (existing != null) {
          target = existing;
        } else {
          _makeRoomForNewChat();
          target = AndroidChatTab(
            id: _newTabId(),
            title: _fallbackChatTitle(),
            url: normalizedRoute(newUrl),
          );
          _tabs.add(target);
          created = true;
        }
      }
    } else {
      target = tabById(homeId)!;
      target.url = normalizedRoute(newUrl);
    }

    _setActive(target.id);
    _persistSoon();
    notifyListeners();

    return AndroidTabRouteResult(
      tab: target,
      activeTabChanged: beforeId != target.id,
      created: created,
    );
  }

  Future<void> updateActiveState({
    required String url,
    required double scrollY,
    String? title,
    bool notify = false,
    String? expectedTabId,
    bool anchorObserved = false,
    String? messageAnchor,
    double anchorOffset = 0,
  }) async {
    if (!_enabled) {
      return;
    }
    final tab = activeTab;
    if (tab == null || (expectedTabId != null && tab.id != expectedTabId) ||
        !isSpicyChatUrl(url) ||
        (tab.isHome ? isChatUrl(url) : !sameChat(tab.url, url))) {
      return;
    }

    // DS_ANDROID_V144_TAB_WRITE_DEDUP: multiple callbacks can report the
    // same state. Preserve route, title and scroll state, but avoid rewriting
    // SharedPreferences for an unchanged title/position on every callback.
    final normalized = normalizedRoute(url);
    final cleanedTitle = title?.trim() ?? '';
    final titleChanged = !tab.isHome && cleanedTitle.isNotEmpty &&
        tab.title != cleanedTitle;
    final anchor = AndroidChatTab.validAnchor(messageAnchor);
    final offset = AndroidChatTab.safeOffset(anchorOffset);
    final anchorChanged = anchorObserved &&
        (tab.messageAnchor != anchor || (tab.anchorOffset - offset).abs() > 1);
    final changed = tab.url != normalized ||
        (tab.scrollY - scrollY).abs() > 1 || titleChanged || anchorChanged;
    final now = DateTime.now().millisecondsSinceEpoch;
    final writeNeeded = changed || now - tab.lastUsedAtMs >= 60000;
    if (!writeNeeded) {
      return;
    }

    if (anchorObserved || tab.url != normalized) {
      tab.messageAnchor = anchorObserved ? anchor : null;
      tab.anchorOffset = anchorObserved ? offset : 0;
    }
    tab.url = normalized;
    tab.scrollY = scrollY;
    if (titleChanged) {
      tab.title = cleanedTitle;
    }
    tab.lastUsedAtMs = now;
    await _persistTabs();
    if (notify && changed) {
      notifyListeners();
    }
  }

  AndroidChatTab? activateTab(String id) {
    if (!_enabled) return null;
    final tab = tabById(id);
    if (tab == null) return null;

    _setActive(id);
    _persistSoon();
    notifyListeners();
    return tab;
  }

  AndroidChatTab? closeTab(String id) {
    if (!_enabled || id == homeId) return activeTab;

    final wasActive = _activeTabId == id;
    final closing = tabById(id);
    if (closing != null) _rememberClosed(closing);
    _tabs.removeWhere((tab) => tab.id == id);

    if (wasActive) {
      final previous = _previousTabId;
      if (previous != null && tabById(previous) != null) {
        _activeTabId = previous;
      } else {
        _activeTabId = homeId;
      }
      _previousTabId = null;
    } else if (_previousTabId == id) {
      _previousTabId = null;
    }

    _persistSoon();
    notifyListeners();
    return activeTab;
  }

  void closeOtherChatTabs(String keepId) {
    if (!_enabled) return;

    for (final tab in _tabs.where((tab) => !tab.isHome && !tab.pinned && !isProtected(tab) && tab.id != keepId)) {
      _rememberClosed(tab);
    }
    _tabs.removeWhere(
      (tab) => !tab.isHome && !tab.pinned && !isProtected(tab) && tab.id != keepId,
    );

    if (tabById(_activeTabId) == null) {
      _activeTabId = homeId;
    }
    if (_previousTabId != null && tabById(_previousTabId!) == null) {
      _previousTabId = null;
    }

    _persistSoon();
    notifyListeners();
  }

  Future<void> clearTabs() async {
    _recentlyClosed.clear();
    _tabs
      ..clear()
      ..add(_newHome());
    _activeTabId = homeId;
    _previousTabId = null;

    await _clearPersistedTabs();

    if (_enabled && _restoreAfterRestart) {
      await _persistTabs();
    }
    notifyListeners();
  }
}
