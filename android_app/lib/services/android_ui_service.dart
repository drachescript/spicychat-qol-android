import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'android_page_checkpoint.dart';

/// Android-wrapper-only UI preferences.
///
/// These settings do not live in the extension settings object because they
/// control Flutter/native overlay placement rather than SpicyChat page code.
class AndroidUiService extends ChangeNotifier {
  static const _controlsPositionKey = 'android.ui.controlsPosition';
  static const _defaultStartPageKey = 'android.ui.defaultStartPage';
  static const _extraSelectionCopyKey = 'android.ui.extraSelectionCopy';
  static const _zoomEnabledKey = 'android.ui.zoomEnabled';
  static const _pageScaleKey = 'android.ui.pageScale';
  static const _textScaleKey = 'android.ui.textScale';
  static const pageScales = <int>[80, 90, 100, 110, 125];
  static const textScales = <int>[80, 90, 100, 110, 125, 150];
  // DS_ANDROID_COG_PREFS_V1
  static const _hiddenQuickMenuItemsKey = 'android.ui.hiddenQuickMenuItems';
  static const _confirmClearAppLogKey = 'android.ui.confirmClearAppLog';

  static const bottomRight = 'bottomRight';
  static const bottomLeft = 'bottomLeft';
  static const topRight = 'topRight';
  static const topLeft = 'topLeft';
  static const chatHeader = 'chatHeader';

  static const allowedPositions = <String>[
    bottomRight,
    chatHeader,
    topRight,
    topLeft,
    bottomLeft,
  ];

  // Keep these aligned with SpicyChat's current native sidebar routes.
  // Home is `/` on the current site (not `/home`).
  static const startPages = <String, String>{
    '/': 'Home',
    '/chats': 'Chats',
    '/favorite-bots': 'Favorites',
    '/recommended-bots': 'Recommended',
    '/personas': 'Personas',
    '/my-creations/chatbots': 'My Bots',
    '/my-creations/lorebooks': 'My Lorebooks',
    '/my-creations/groups': 'My Groups',
    '/creators/leaderboard': 'Creator Leaderboard',
    '/blocked-creators': 'Blocked Creators',
  };

  // Android Settings, QoL Options, and Recover Black Screen are always
  // available so hidden controls can always be restored safely.
  static const Map<String, String> quickMenuItems = <String, String>{
    'moveCog': 'Move Android cog',
    'chatTabs': 'Android Chat Tabs',
    'commandPalette': 'Command Palette',
    'focusMode': 'Focus / Immersive Mode',
    'exportChat': 'Export Chat',
    'blockBot': 'Block Current Bot',
    'customPictures': 'Custom Pictures',
    'reinjectScripts': 'Re-inject Scripts',
    'scrollQuick': 'Check chat scrolling (quick)',
    'scrollDetailed': 'Check chat scrolling (detailed)',
    'copyAppLog': 'Copy App Log',
    'exportAppLog': 'Export App Log',
    'clearAppLog': 'Clear App Log',
    'refreshPage': 'Refresh Page',
  };

  SharedPreferences? _prefs;
  bool _restoreSinglePage = true;
  bool _qolRuntimeEnabled = true;
  AndroidPageCheckpoint? _pageCheckpoint;
  File? _pageCheckpointFile;
  Future<void> _pageWriteLane = Future<void>.value();
  bool get restoreSinglePage => _restoreSinglePage;
  bool get qolRuntimeEnabled => _qolRuntimeEnabled;
  AndroidPageCheckpoint? get pageCheckpoint => _pageCheckpoint;

  Future<void> setRestoreSinglePage(bool value) async {
    _restoreSinglePage = value;
    notifyListeners();
    await _prefs?.setBool('android.ui.restoreSinglePage', value);
    if (!value) await savePageCheckpoint(null);
  }

  bool _backgroundCloudSync = false;
  bool get backgroundCloudSync => _backgroundCloudSync;
  Future<void> setBackgroundCloudSync(bool value) async {
    _backgroundCloudSync = value;
    notifyListeners();
    await _prefs?.setBool('android.ui.backgroundCloudSync', value);
    if (!value) await _prefs?.remove('android.ui.pendingBackgroundSync');
  }

  // Durable intent only, not a sync receipt or account credential.
  int? get pendingBackgroundSync => _prefs?.getInt('android.ui.pendingBackgroundSync');
  Future<bool> markBackgroundSync(int ticket) async {
    if (!_backgroundCloudSync) return false;
    return await _prefs?.setInt('android.ui.pendingBackgroundSync', ticket) ?? false;
  }

  Future<void> finishBackgroundSync(int ticket) async {
    if (pendingBackgroundSync == ticket) {
      await _prefs?.remove('android.ui.pendingBackgroundSync');
    }
  }

  bool _autoRestoreChatDrafts = false;
  bool get autoRestoreChatDrafts => _autoRestoreChatDrafts && _persistChatDrafts;
  Future<void> setAutoRestoreChatDrafts(bool value) async {
    _autoRestoreChatDrafts = value;
    notifyListeners();
    await _prefs?.setBool('android.ui.autoRestoreChatDrafts', value);
  }

  bool _persistChatDrafts = false;
  bool get persistChatDrafts => _persistChatDrafts;
  Future<void> setPersistChatDrafts(bool value) async {
    _persistChatDrafts = value;
    notifyListeners();
    await _prefs?.setBool('android.ui.persistChatDrafts', value);
  }

  Future<void> setQolRuntimeEnabled(bool value) async {
    _qolRuntimeEnabled = value;
    notifyListeners();
    await _prefs?.setBool('android.ui.qolRuntimeEnabled', value);
  }

  Future<void> savePageCheckpoint(AndroidPageCheckpoint? value) {
    if (!_restoreSinglePage) value = null;
    final encoded = value?.encode();
    if (encoded == _pageCheckpoint?.encode()) return _pageWriteLane;
    _pageCheckpoint = value;
    _pageWriteLane = _pageWriteLane.then((_) async {
      try {
        final file = _pageCheckpointFile;
        if (file == null) return;
        if (encoded == null) {
          if (await file.exists()) await file.delete();
        } else {
          final temp = File('${file.path}.tmp');
          await temp.writeAsString(encoded, flush: true);
          await temp.rename(file.path);
        }
      } catch (error) {
        debugPrint('[AndroidUI] Could not persist navigation checkpoint: ${error.runtimeType}');
      }
    });
    return _pageWriteLane;
  }

  String _controlsPosition = bottomRight;
  String _defaultStartPage = '/';
  bool _zoomEnabled = false;
  bool _extraSelectionCopy = true;
  int _pageScale = 100;
  int _textScale = 100;
  bool _confirmClearAppLog = true;
  final Set<String> _hiddenQuickMenuItems = <String>{};

  String get controlsPosition => _controlsPosition;
  String get defaultStartPage => _defaultStartPage;
  String get defaultStartUrl => 'https://spicychat.ai$_defaultStartPage';
  bool get extraSelectionCopy => _extraSelectionCopy;
  bool get zoomEnabled => _zoomEnabled;
  int get pageScale => _pageScale;
  int get textScale => _textScale;
  bool get confirmClearAppLog => _confirmClearAppLog;
  bool isQuickMenuItemVisible(String id) =>
      !_hiddenQuickMenuItems.contains(id);

  bool get controlsAtTop =>
      _controlsPosition == topRight || _controlsPosition == topLeft;

  bool get controlsInSpicyChatTopBar => _controlsPosition == chatHeader;

  // Compatibility alias for builds that used the older chat-only name.
  bool get controlsInChatHeader => controlsInSpicyChatTopBar;

  Future<void> init() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      _restoreSinglePage = _prefs?.getBool('android.ui.restoreSinglePage') ?? true;
      _qolRuntimeEnabled = _prefs?.getBool('android.ui.qolRuntimeEnabled') ?? true;
      _persistChatDrafts = _prefs?.getBool('android.ui.persistChatDrafts') ?? false;
      _autoRestoreChatDrafts = _prefs?.getBool('android.ui.autoRestoreChatDrafts') ?? false;
      _backgroundCloudSync = _prefs?.getBool('android.ui.backgroundCloudSync') ?? false;
      final saved = _prefs?.getString(_controlsPositionKey);
      if (saved != null && allowedPositions.contains(saved)) {
        _controlsPosition = saved;
      }

      final savedStartPage = _prefs?.getString(_defaultStartPageKey);
      if (savedStartPage != null && startPages.containsKey(savedStartPage)) {
        _defaultStartPage = savedStartPage;
      }

      // Manual page zoom is opt-in for the dedicated Android app.
      _extraSelectionCopy = _prefs?.getBool(_extraSelectionCopyKey) ?? true;
      _zoomEnabled = _prefs?.getBool(_zoomEnabledKey) ?? false;
      final page = _prefs?.getInt(_pageScaleKey) ?? 100;
      final text = _prefs?.getInt(_textScaleKey) ?? 100;
      _pageScale = pageScales.contains(page) ? page : 100;
      _textScale = textScales.contains(text) ? text : 100;
      _confirmClearAppLog = _prefs?.getBool(_confirmClearAppLogKey) ?? true;
      final hidden = _prefs?.getStringList(_hiddenQuickMenuItemsKey) ?? const <String>[];
      _hiddenQuickMenuItems
        ..clear()
        ..addAll(hidden.where(quickMenuItems.containsKey));
    } catch (e) {
      debugPrint('[AndroidUI] Could not load UI preferences: $e');
    }
    try {
      final root = await getApplicationSupportDirectory();
      await root.create(recursive: true);
      final file = File('${root.path}/android-navigation-checkpoint-v1.json');
      _pageCheckpointFile = file;
      if (_restoreSinglePage && await file.exists() && await file.length() <= 4096) {
        _pageCheckpoint = AndroidPageCheckpoint.decode(await file.readAsString());
      } else if (!_restoreSinglePage && await file.exists()) {
        await file.delete();
      }
    } catch (error) {
      debugPrint('[AndroidUI] Navigation checkpoint unavailable: ${error.runtimeType}');
    }
  }

  Future<void> setControlsPosition(String value) async {
    if (!allowedPositions.contains(value) || value == _controlsPosition) {
      return;
    }

    _controlsPosition = value;
    notifyListeners();

    try {
      await _prefs?.setString(_controlsPositionKey, value);
    } catch (e) {
      debugPrint('[AndroidUI] Could not save controls position: $e');
    }
  }

  Future<void> setPageScale(int value) async {
    if (!pageScales.contains(value) || value == _pageScale) return;
    _pageScale = value;
    notifyListeners();
    try {
      await _prefs?.setInt(_pageScaleKey, value);
    } catch (e) {
      debugPrint('[AndroidUI] Could not save page scale: $e');
    }
  }

  Future<void> setTextScale(int value) async {
    if (!textScales.contains(value) || value == _textScale) return;
    _textScale = value;
    notifyListeners();
    try {
      await _prefs?.setInt(_textScaleKey, value);
    } catch (e) {
      debugPrint('[AndroidUI] Could not save text scale: $e');
    }
  }

  Future<void> setExtraSelectionCopy(bool enabled) async {
    if (_extraSelectionCopy == enabled) return;
    if (await _prefs?.setBool(_extraSelectionCopyKey, enabled) != true) return;
    _extraSelectionCopy = enabled;
    notifyListeners();
  }

  Future<void> setZoomEnabled(bool value) async {
    if (_zoomEnabled == value) return;

    _zoomEnabled = value;
    notifyListeners();

    try {
      await _prefs?.setBool(_zoomEnabledKey, value);
    } catch (e) {
      debugPrint('[AndroidUI] Could not save zoom preference: $e');
    }
  }

  Future<void> setConfirmClearAppLog(bool enabled) async {
    if (_confirmClearAppLog == enabled) return;
    _confirmClearAppLog = enabled;
    notifyListeners();
    try {
      await _prefs?.setBool(_confirmClearAppLogKey, enabled);
    } catch (error) {
      debugPrint('[AndroidUI] Could not save App Log confirmation: $error');
    }
  }

  Future<void> setQuickMenuItemVisible(String id, bool visible) async {
    if (!quickMenuItems.containsKey(id)) return;
    final changed = visible
        ? _hiddenQuickMenuItems.remove(id)
        : _hiddenQuickMenuItems.add(id);
    if (!changed) return;
    notifyListeners();
    await _saveQuickMenuVisibility();
  }

  Future<void> showAllQuickMenuItems() async {
    if (_hiddenQuickMenuItems.isEmpty) return;
    _hiddenQuickMenuItems.clear();
    notifyListeners();
    await _saveQuickMenuVisibility();
  }

  Future<void> _saveQuickMenuVisibility() async {
    try {
      final hidden = _hiddenQuickMenuItems.toList()..sort();
      await _prefs?.setStringList(_hiddenQuickMenuItemsKey, hidden);
    } catch (error) {
      debugPrint('[AndroidUI] Could not save cog visibility: $error');
    }
  }

  Future<void> setDefaultStartPage(String value) async {
    if (!startPages.containsKey(value) || value == _defaultStartPage) {
      return;
    }

    _defaultStartPage = value;
    notifyListeners();

    try {
      await _prefs?.setString(_defaultStartPageKey, value);
    } catch (e) {
      debugPrint('[AndroidUI] Could not save default start page: $e');
    }
  }

  static String labelForStartPage(String value) {
    final label = startPages[value] ?? value;
    return '$label  ($value)';
  }

  static String labelFor(String value) {
    switch (value) {
      case chatHeader:
        return 'SpicyChat top bar (recommended)';
      case topRight:
        return 'Top right / banner';
      case topLeft:
        return 'Top left / banner';
      case bottomLeft:
        return 'Bottom left';
      case bottomRight:
      default:
        return 'Bottom right (current)';
    }
  }
}
