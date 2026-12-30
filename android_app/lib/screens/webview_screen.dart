import '../services/android_compatibility_registry.dart';
import '../services/android_incoming_link.dart';
import '../services/android_page_checkpoint.dart';
import '../services/android_private_sync_vault.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:file_picker/file_picker.dart';
import '../services/settings_service.dart';
import '../services/android_read_diagnostics.dart';
import '../services/android_storage_coordination.dart';
import '../services/android_private_storage.dart';
import '../services/android_optimization_guide.dart';
import '../services/android_options_changes.dart';
import '../services/android_lorebook_jobs.dart';
import '../services/js_bundle_service.dart';
import '../services/qol_update_service.dart';
import '../services/app_log_service.dart';
import '../services/android_tabs_service.dart';
import '../services/android_live_tab_policy.dart';
import '../services/android_opened_lifecycle.dart';
import '../services/android_report_links.dart';
import '../services/android_local_feature_storage.dart';
import '../services/android_native_evidence.dart';
import '../services/android_native_readers.dart';
import '../services/android_ui_service.dart';
import '../models/android_chat_tab.dart';
import 'options_screen.dart';
import 'android_settings_screen.dart';
import 'android_cog_position_picker.dart';

part 'adaptive_webview_host.dart';

class _AndroidOptionsRouteGate {
  static bool _openOrOpening = false;
  static DateTime? _lastRequestAt;

  static bool tryAcquire() {
    final now = DateTime.now();
    final last = _lastRequestAt;

    // A process-wide guard prevents duplicate Options routes even if a laggy
    // WebView dispatches the same request through more than one bridge path or
    // WebViewScreen instance. Keep a tiny cooldown for delayed duplicate taps.
    if (_openOrOpening ||
        (last != null &&
            now.difference(last) < const Duration(milliseconds: 750))) {
      return false;
    }

    _openOrOpening = true;
    _lastRequestAt = now;
    return true;
  }

  static void release() {
    _openOrOpening = false;
  }
}

class _NativeFilePayload {
  final String filename;
  final Uint8List bytes;

  const _NativeFilePayload({required this.filename, required this.bytes});
}

class WebViewScreen extends StatefulWidget {
  final JsBundleService bundleService;

  final _AndroidTabHostState? _host;
  final _AndroidLiveSlot? _slot;
  const WebViewScreen({super.key, required this.bundleService}) : _host = null, _slot = null;
  const WebViewScreen._retained({super.key, required this.bundleService,
      required _AndroidTabHostState host, required _AndroidLiveSlot slot})
      : _host = host, _slot = slot;

  @override
  State<WebViewScreen> createState() => _WebViewScreenState();
}

class _WebViewScreenState extends State<WebViewScreen> with WidgetsBindingObserver {
  InAppWebViewController? _webController;
  bool _handoffInProgress = false;
  int _liveLifecycleEpoch = 0;
  String? _liveDocumentId;
  // A surface ID is stable for its document even when Home is reassigned
  // to a saved chat by a native SPA route. Actual document IDs rotate.
  String get _lifecycleTabId => 'surface-${widget._slot?.instanceId ?? 1}';
  String get _lifecycleBootstrap => '''(() => {
    if (location.protocol !== 'https:' || !['spicychat.ai','www.spicychat.ai'].includes(location.hostname)) return;
    if (window.__dsAndroidTabLifecycle) return;
    const state = Object.freeze({schema:1, epoch:0, instanceId:globalThis.crypto?.randomUUID?.() || (String(performance.timeOrigin || Date.now()) + "-" + Math.random().toString(36).slice(2)),
      tabId:${jsonEncode(_lifecycleTabId)}, foreground:$_ownsForeground,
      appVisible:$_appIsResumed, retained:${!_ownsForeground}, desktopTabs:false, handoff:false});
    window.__dsAndroidTabLifecycle = state;
    window.dispatchEvent(new CustomEvent('ds-android-tab-lifecycle-v1',{detail:state}));
  })();''';

  Future<void> _relayAuthBoundary() async {
    final controller = _webController;
    final id = _liveDocumentId;
    if (!mounted || controller == null || id == null || !_ownsForeground) return;
    try {
      await controller.evaluateJavascript(source: '''(() => {
        if (window.__dsAndroidTabLifecycle?.instanceId !== ${jsonEncode(id)}) return;
        window.dispatchEvent(new StorageEvent('storage',{key:'auth'}));
      })()''').timeout(const Duration(seconds: 2));
    } catch (_) { /* No auth values cross this notification. */ }
  }

  bool _flushingRetainedKeys = false;
  bool _storageRefreshRunning = false;
  bool _storageRefreshAgain = false;
  int _foregroundRestoreDepth = 0;
  bool get _receivingRestoreChanges => _storageRefreshRunning || _foregroundRestoreDepth > 0 || _optionsPageOpen;
  Future<void> _flushRetainedKeys() async {
    final slot = widget._slot;
    final controller = _webController;
    final id = _liveDocumentId;
    if (_flushingRetainedKeys || slot == null || controller == null || id == null ||
        !_slotAlive || !_appIsResumed || _rendererExitBlocksCurrentWebView ||
        !_lastInjectionVerified || slot.dirtyStorageKeys.isEmpty ||
        !AndroidCompatibilityRegistry.retainedStorage.contains(_documentQolVersion)) {
      return;
    }
    final keys = slot.dirtyStorageKeys.toList();
    // Remove before awaiting so new commits to the same key remain queued.
    slot.dirtyStorageKeys.removeAll(keys);
    _flushingRetainedKeys = true;
    var ok = false;
    try {
      final result = await controller.evaluateJavascript(source: '''(() => {
        if (window.__dsAndroidTabLifecycle?.instanceId !== ${jsonEncode(id)}) return false;
        return window.__dsAndroidInvalidateStorageKeys?.(${jsonEncode(keys)}) === true;
      })()''').timeout(const Duration(seconds: 2));
      ok = result == true && mounted && _slotAlive && _liveDocumentId == id;
    } catch (_) { /* Keep pending keys for foreground restoration. */ }
    finally {
      _flushingRetainedKeys = false;
      if (!ok && _slotAlive && _liveDocumentId == id) {
        slot.dirtyStorageKeys.addAll(keys);
        slot.needsFullStorageRefresh = true;
      }
    }
  }
  String? _openedPublishedDocument;
  String? _openedPublishedIds;
  int _openedPublishedHistory = -1;
  bool _openedPublishing = false;
  bool _openedPublishAgain = false;
  Future<void> _publishOpenedMembership() async {
    final host = widget._host, controller = _webController;
    final id = _liveDocumentId, nav = _navigationSequence, spa = _spaRouteSequence, epoch = _liveLifecycleEpoch;
    bool current() => mounted && _slotAlive && _foregroundBridge && _lastInjectionVerified &&
        !_rendererExitBlocksCurrentWebView && AndroidCompatibilityRegistry.openedLifecycle.contains(_documentQolVersion) &&
        controller == _webController && id == _liveDocumentId && nav == _navigationSequence &&
        spa == _spaRouteSequence && epoch == _liveLifecycleEpoch;
    if (host == null || controller == null || id == null || !current()) return;
    if (_openedPublishing) { _openedPublishAgain = true; return; }
    final ids = host._openedMembership();
    if (ids == null) return;
    final encoded = jsonEncode(ids), revision = host._openedHistoryRevision;
    final newDocument = _openedPublishedDocument != id;
    final membershipChanged = newDocument || _openedPublishedIds != encoded;
    final historyChanged = !newDocument && _openedPublishedHistory != revision;
    if (!membershipChanged && !historyChanged) return;
    _openedPublishing = true;
    try {
      final result = await controller.evaluateJavascript(source: '''(() => {
        const state=window.__dsAndroidTabLifecycle;
        if(state?.instanceId!==${jsonEncode(id)}||state.epoch!==$epoch||!state.foreground||!state.appVisible||state.handoff)return false;
        if($membershipChanged && window.__dsAndroidOpenedMembership?.($encoded)!==true)return false;
        if($historyChanged && window.__dsAndroidOpenedHistoryChanged?.()!==true)return false;
        return true;
      })()''').timeout(const Duration(seconds: 2));
      if (result == true && current()) {
        _openedPublishedDocument = id;
        _openedPublishedIds = encoded;
        _openedPublishedHistory = revision;
      }
    } catch (_) { /* Next native lifecycle event retries; no polling. */ }
    finally {
      _openedPublishing = false;
      if (_openedPublishAgain) { _openedPublishAgain = false; host._scheduleOpenedMembership(); }
    }
  }
  String? _documentQolVersion;
  bool get _ownsForeground => widget._host?.owns(widget._slot) ?? true;
  bool get _slotAlive => widget._host?.alive(widget._slot) ?? true;
  bool get _foregroundBridge => _ownsForeground && _appIsResumed && !_handoffInProgress;

  Future<void> _publishLiveLifecycle() async {
    final controller = _webController;
    if (controller == null || !mounted || !_slotAlive || _rendererExitBlocksCurrentWebView) return;
    final nav = _navigationSequence;
    final key = _webViewKey;
    final epoch = ++_liveLifecycleEpoch;
    bool current() => mounted && _slotAlive && key == _webViewKey && nav == _navigationSequence &&
        epoch == _liveLifecycleEpoch && controller == _webController && !_rendererExitBlocksCurrentWebView;
    try {
      // Fallback for WebViews that lack true document-start injection.
      final raw = await controller.evaluateJavascript(source: '(() => { $_lifecycleBootstrap return String(window.__dsAndroidTabLifecycle?.instanceId || ""); })()')
          .timeout(const Duration(seconds: 2));
      if (!current() || raw is! String || raw.isEmpty || raw.length > 160) return;
      _liveDocumentId = raw;
      final data = jsonEncode({
        'schema': 1, 'epoch': epoch, 'instanceId': raw, 'tabId': _lifecycleTabId,
        'foreground': _ownsForeground && !_handoffInProgress, 'appVisible': _appIsResumed,
        'retained': !_ownsForeground, 'desktopTabs': false, 'handoff': _handoffInProgress,
      });
      await controller.evaluateJavascript(source: '''(() => {
        const state = Object.freeze($data);
        const prior = window.__dsAndroidTabLifecycle;
        if (!prior || prior.instanceId !== state.instanceId || prior.tabId !== state.tabId || prior.epoch > state.epoch) return false;
        window.__dsAndroidTabLifecycle = state;
        window.dispatchEvent(new CustomEvent('ds-android-tab-lifecycle-v1', {detail: state}));
        return true;
      })()''').timeout(const Duration(seconds: 2));
    } catch (_) { /* The native owner check remains authoritative. */ }
  }

  Future<bool> _prepareLiveHandoff(SettingsService settings) async {
    final controller = _webController;
    if (controller == null || !_ownsForeground || _nativeSaveBusy || _optionsPageOpen ||
        _exportMakingProgress || AndroidPrivateStorage.instance.androidStreamBusy) {
      return false;
    }
    final nav = _navigationSequence, key = _webViewKey;
    try {
      // Stop admission of new automatic sync work in this page before the
      // foreground owner changes. Never interrupt an already-running sync.
      final handoffEpoch = ++_liveLifecycleEpoch;
      final result = await controller.evaluateJavascript(source: '''(() => {
        if (window.__dsAndroidTabLifecycle?.instanceId !== ${jsonEncode(_liveDocumentId)} ||
            window.__dsAndroidSyncBusy?.() === true || Number(window.__dsAndroidTabLifecycle?.epoch || 0) > $handoffEpoch) return false;
        const state = Object.freeze({...window.__dsAndroidTabLifecycle, foreground:false, handoff:true, epoch:$handoffEpoch});
        window.__dsAndroidTabLifecycle = state;
        window.dispatchEvent(new CustomEvent('ds-android-tab-lifecycle-v1', {detail:state}));
        return true;
      })()''').timeout(const Duration(seconds: 2));
      if (result != true || !mounted || !_ownsForeground || key != _webViewKey || nav != _navigationSequence) return false;
      _handoffInProgress = true;
      await settings.drainAndroidTabWrites().timeout(const Duration(seconds: 4));
      return mounted && _ownsForeground && key == _webViewKey && nav == _navigationSequence &&
          !AndroidPrivateStorage.instance.androidStreamBusy;
    } catch (_) { return false; }
  }

  Future<void> _onRetainedForeground({bool appResume = false}) async {
    if (!mounted || !_ownsForeground) return;
    _handoffInProgress = false;
    final host = widget._host;
    final slot = widget._slot;
    _foregroundRestoreDepth++;
    try {
      // Deliver compact invalidations before QoL resumes. A change that
      // arrives during restoration is marked for a follow-up by the host.
      for (var attempt = 0; _flushingRetainedKeys && attempt < 20; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (!mounted || !_ownsForeground) return;
      }
      await _flushRetainedKeys();
      if (!mounted || !_ownsForeground) return;
      await _publishLiveLifecycle();
      if (!mounted || !_foregroundBridge || _rendererExitBlocksCurrentWebView) return;
      if (host != null && slot != null && _lastInjectionVerified &&
          (slot.seenStorageRevision != host._storageRevision ||
           slot.needsFullStorageRefresh || slot.dirtyStorageKeys.isNotEmpty)) {
        final revision = host._storageRevision;
        // QoL 0.3.11 applies confirmed deletions, including both Persona
        // sources. Keep the native deletion fallback until device validation.
        if (!AndroidCompatibilityRegistry.retainedStorage.contains(_documentQolVersion) ||
            slot.dirtyStorageKeys.isNotEmpty || _flushingRetainedKeys || slot.needsFullStorageRefresh) {
          await _pushSettingsToWebView();
        } else {
          // This records delivered invalidations, not a claim that the JS
          // targeted refresh finished. QoL owns its retry/ownership fence.
          slot.seenStorageRevision = revision;
        }
      }
    } finally {
      _foregroundRestoreDepth--;
    }
    if (!mounted || !_ownsForeground) return;
    widget._host?._scheduleOpenedMembership();
    final controller = _webController;
    if (controller != null) {
      unawaited(_resumePendingCloudSync(controller));
      unawaited(_prepareDraftRestoration(controller));
    }
    if (appResume) return; // The existing app-resume path owns its health checks.
    _scheduleHealthCheck('retained-tab-foreground', delay: const Duration(seconds: 3));
    _scheduleActiveAndroidTabTitleRefresh();
    _scheduleAndroidTopBarGearPosition(reason: 'tab-foreground');
    if (!_lastInjectionVerified) _armStartupInjectionFallback('tab-foreground');
  }

  bool _isLoading = true;
  double _progress = 0;
  bool _optionsPageOpen = false;
  bool _quickMenuOpen = false;
  Key _webViewKey = UniqueKey();
  // DS_ANDROID_031_RELIABILITY_V1: independent native Back / SPA identity.
  final GlobalKey _webViewLayoutKey = GlobalKey();
  bool _nativeBackBusy = false;
  DateTime? _lastNativeBackAt;
  int _nativeBackSequence = 0;
  int _spaRouteSequence = 0;
  bool _surfaceProbeBusy = false;
  int _webViewInstance = 0;
  WebUri _initialWebUri = WebUri('https://spicychat.ai/');
  Timer? _healthTimer;
  DateTime? _loadStartedAt;
  DateTime? _lastLoadStopAt;
  DateTime? _lastRecoveryAt;
  DateTime? _lastSpaRouteAt;
  DateTime? _lastVisualGuardAt;
  String _lastKnownUrl = 'https://spicychat.ai/';
  String? _lastSpaRouteUrl;
  String? _lastInjectedDocumentToken;
  String? _injectionInProgressToken;
  // DS_ANDROID_STARTUP_INJECTION_RECOVERY_V1: one-shot per navigation/commit.
  Timer? _startupFallbackTimer;
  int _startupFallbackSerial = 0;
  bool _startupFallbackRunning = false;
  int _startupFallbackAttempts = 0;
  int _startupFallbackVerified = 0;
  int _startupAttemptsForNavigation = 0;
  int _startupDocumentRecoveries = 0;
  int _startupDeferredBusy = 0;
  String _lastStartupStage = 'unknown';
  int _startupNativeAdmissionRetries = 0;
  bool _exportModalVisible = false;
  // Only actual export start/page activity extends this short lease. A modal
  // being open is not evidence that capture is making progress.
  String? _exportActivityId;
  DateTime? _exportActivityAt;
  int _exportActivityNav = -1, _exportActivitySpa = -1;
  bool get _exportMakingProgress => _exportActivityId != null &&
      _exportActivityNav == _navigationSequence &&
      _exportActivitySpa == _spaRouteSequence &&
      _exportActivityAt != null &&
      DateTime.now().difference(_exportActivityAt!) < const Duration(seconds: 120);

  int _exportModalSequence = 0;
  DateTime? _healthBackoffUntil;
  bool _startupProgressSignalArmed = false;
  bool _lastInjectionVerified = false;
  int _blankHealthFailures = 0;
  int _routeHealthGeneration = 0;
  int _visualGuardGeneration = 0;
  int _lastProgressPercent = -1;
  bool _recoveringWebView = false;
  bool _automaticDeadRecoveryEligible = false;
  bool _automaticDeadRecoveryScheduled = false;
  DateTime? _lastAutomaticDeadRecoveryAt;
  Key? _recoveryCreatedKey;
  Key? _backgroundCheckpointKey;
  int _backgroundCheckpointNav = -1, _backgroundCheckpointSpa = -1;
  // DS_ANDROID_V062_VERIFIED_EXPORT / lifecycle attribution. No polling.
  bool _nativeSaveBusy = false;
  DateTime? _lastBackgroundAt;
  int _navigationSequence = 0;
  // DS_ANDROID_V291_NATIVE_METRICS: bounded event counters; no polling or chat data.
  int _nativeWebViewsCreated = 0;
  int _nativeRendererExits = 0;
  int _nativeBackgroundRendererExits = 0;
  int _nativeConfirmedCrashes = 0;
  int _nativeRecoveryRequests = 0;
  int _nativeBridgeUnready = 0;
  int _nativeBridgeStale = 0;
  int _nativeBridgeTimeouts = 0;
  int _nativeNetworkFailures = 0;
  int _nativeDnsFailures = 0;
  int _nativeResizeObserverWarnings = 0;
  int? _lastInjectionBridgeMs;
  int? _lastInjectionPreflightMs;
  int? _lastInjectionReadyMs;
  bool? _lastInjectionBridgeReady;
  bool? _lastInjectionQolPresent;

  String _lastNavigationCause = 'initial';
  // DS_ANDROID_PERF59_DIAGNOSTICS: time renderer stalls without extra probes.
  DateTime? _rendererUnresponsiveSince;
  DateTime? _lastSuccessfulRendererProbeAt;
  bool _appIsResumed = true;
  bool _messageLongPressMenuOpen = false;
  String? _androidMessageLongPressSource;
  double _lastScrollY = 0;
  final Map<String, double> _scrollByUrl = <String, double>{};
  int _tabTitleRefreshGeneration = 0;
  String? _pendingTabSwitchId;
  double? _pendingTabRestoreScrollY;
  bool _switchingAndroidTab = false;
  int _androidTabSwitchEpoch = 0;
  Timer? _androidTabSwitchTimer;
  bool _androidTabRestoreRunning = false;
  AndroidPageCheckpoint? _pendingSinglePageRestore;
  AndroidPageCheckpoint? _singlePageCheckpoint;
  Timer? _singlePageScrollTimer;
  bool _singlePageRestoreRunning = false;

  void _checkpointSinglePage({Map<String, dynamic>? anchor}) {
    if (!mounted || !_ownsForeground || context.read<AndroidTabsService>().enabled ||
        _rendererExitBlocksCurrentWebView || _pendingSinglePageRestore != null) return;
    final prior = _singlePageCheckpoint;
    final route = _lastKnownUrl;
    final value = AndroidPageCheckpoint.create(route, _scrollByUrl[route] ?? 0,
        anchor: anchor != null ? anchor['id'] : prior?.route == route ? prior?.anchor : null,
        offset: anchor != null ? anchor['offset'] : prior?.route == route ? prior?.offset : null);
    if (value == null) return;
    _singlePageCheckpoint = value;
    unawaited(context.read<AndroidUiService>().savePageCheckpoint(value));
  }

  void _restoreSinglePageScroll(InAppWebViewController controller) {
    final target = _pendingSinglePageRestore;
    if (target == null || _singlePageRestoreRunning || !mounted) return;
    final key = _webViewKey;
    final nav = _navigationSequence;
    _singlePageRestoreRunning = true;
    bool current() => mounted && _ownsForeground && key == _webViewKey &&
        nav == _navigationSequence && controller == _webController &&
        _pendingSinglePageRestore == target && !_rendererExitBlocksCurrentWebView;
    unawaited(() async {
      try {
        for (var i = 0; i < 6 && current(); i++) {
          final value = await controller.evaluateJavascript(source: '''
            (() => {
              if (location.href !== ${jsonEncode(target.route)} || document.readyState === 'loading') return null;
              const anchor = ${jsonEncode(target.anchor)};
              const row = anchor && document.getElementById(anchor);
              if (row?.isConnected) {
                for(let p=row.parentElement;p&&p!==document.body;p=p.parentElement) {
                  if (/auto|scroll/.test(getComputedStyle(p).overflowY) && p.scrollHeight>p.clientHeight+4) {
                    p.scrollTop += row.getBoundingClientRect().top - ${target.offset};
                    return true;
                  }
                }
                window.scrollBy(0,row.getBoundingClientRect().top-${target.offset});
                return true;
              }
              const el=document.scrollingElement;
              if(!el || ($i<5 && (anchor || el.scrollHeight-el.clientHeight+4<${target.scrollY}))) return null;
              window.scrollTo(0,${target.scrollY});
              return true;
            })()
          ''').timeout(const Duration(seconds: 2));
          if (!current()) return;
          if (value == true) {
            _pendingSinglePageRestore = null;
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 400));
        }
      } catch (_) { /* Never reload for a failed scroll restore. */ }
      finally {
        if (mounted && _pendingSinglePageRestore == target && key == _webViewKey && nav == _navigationSequence) {
          _pendingSinglePageRestore = null;
        }
        _singlePageRestoreRunning = false;
      }
    }());
  }

  // Drafts are session memory only, never preferences, exports or logs.
  final Map<String, String> _localAndroidTabDrafts = <String, String>{};
  Map<String, String> get _androidTabDrafts => widget._host?.drafts ?? _localAndroidTabDrafts;
  bool _tabsEnabledAtSettingsOpen = false;

  // Native top-bar cog geometry. Sample only on load/route/settings changes;
  // normal chat/list DOM churn never repositions or rescans it.
  double _androidTopBarGearLeft = 0;
  double _androidTopBarGearTop = 9;
  bool _androidTopBarGearPositionReady = false;
  int _androidTopBarGearPositionGeneration = 0;

  // Android Save & Stay history repair.
  DateTime? _androidSaveStayStartedAt;
  String? _androidSaveStayEditorId;
  bool _androidSaveStayBackRepairArmed = false;
  bool _androidSaveStayBackRepairInProgress = false;
  bool _androidSaveStayBackSawNonEditor = false;
  Timer? _androidSaveStayBackRepairTimer;

  final Map<String, DateTime> _diagnosticCooldowns = <String, DateTime>{};
  final AppLogService _appLog = AppLogService.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    final androidUi = Provider.of<AndroidUiService>(
      context,
      listen: false,
    );
    _lastKnownUrl = androidUi.defaultStartUrl;
    _initialWebUri = WebUri(androidUi.defaultStartUrl);

    final tabsService = Provider.of<AndroidTabsService>(
      context,
      listen: false,
    );
    final explicitId = widget._slot?.startTabId;
    final restoreTab = explicitId != null ? tabsService.tabById(explicitId) :
        (tabsService.restoreAfterRestart ? tabsService.activeTab : null);
    if (tabsService.enabled && restoreTab != null) {
      final restored = restoreTab;
      if (explicitId != null) _switchingAndroidTab = true;
      _lastKnownUrl = restored.url;
      _initialWebUri = WebUri(restored.url);
      _pendingTabSwitchId = restored.id;
      _pendingTabRestoreScrollY = restored.scrollY;
    } else if (!tabsService.enabled && androidUi.restoreSinglePage) {
      final restored = androidUi.pageCheckpoint;
      if (restored != null) {
        _singlePageCheckpoint = restored;
        _pendingSinglePageRestore = restored;
        _lastKnownUrl = restored.route;
        _initialWebUri = WebUri(restored.route);
      }
    }

    unawaited(_appLog.log('WebView', 'WebView screen created'));
    // Fallback watchdog only. Route/resume checks handle the fast path.
    // The old 20-second probe also walked body.innerText, which gets expensive
    // in long chats.
    _healthTimer = Timer.periodic(
      const Duration(seconds: 90),
      (_) => unawaited(_runWebViewHealthCheck(trigger: 'periodic')),
    );
  }

  @override
  void dispose() {
    ++_androidTabSwitchEpoch;
    _androidTabSwitchTimer?.cancel();
    _singlePageScrollTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _healthTimer?.cancel();
    _cancelStartupInjectionFallback();
    _androidSaveStayBackRepairTimer?.cancel();
    unawaited(_appLog.log('WebView', 'WebView screen disposed; nav=$_navigationSequence; lastCause=$_lastNavigationCause; url=$_lastKnownUrl'));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // DS_ANDROID_V144_RESUME_IDLE: Android often emits inactive -> hidden ->
    // paused on one app switch. Do not persist tabs or flush the log three
    // times, nor run expensive JS health/layout probes on a quick return.
    final wasResumed = _appIsResumed;
    _appIsResumed = state == AppLifecycleState.resumed;
    if (_appIsResumed != wasResumed && _slotAlive) {
      if (_appIsResumed && _ownsForeground && !_handoffInProgress) {
        unawaited(_onRetainedForeground(appResume: true));
      } else {
        unawaited(_publishLiveLifecycle());
      }
    }
    if (!_ownsForeground) return;
    if (_appIsResumed == wasResumed) {
      return;
    }
    if (mounted && _rendererExitNeedsManualRecovery) {
      setState(() {});
    }
    final elapsed = _lastBackgroundAt == null ? -1 :
        DateTime.now().difference(_lastBackgroundAt!).inMilliseconds;
    final quickResume = _appIsResumed && elapsed >= 0 && elapsed < 20000 &&
        !_isLoading && !_recoveringWebView &&
        _rendererUnresponsiveSince == null &&
        _injectionInProgressToken == null;

    if (_appIsResumed) {
      unawaited(_appLog.log('Lifecycle',
          'App resumed after ${elapsed}ms; quick=$quickResume; '
          'nav=$_navigationSequence; loading=$_isLoading; '
          'url=$_lastKnownUrl'));
      _lastBackgroundAt = null;
      _backgroundCloudUntil = null;
      _scheduleDeadRendererRecovery();
      if (!_rendererExitBlocksCurrentWebView && !quickResume) {
        _scheduleHealthCheck('app-resumed', delay: const Duration(seconds: 3));
      }
      if (!quickResume) {
        _scheduleFavoritesLayoutDiagnostic('app-resumed');
      }
      // Only a real in-progress load/recovery needs another visual sweep.
      if (_isLoading || _recoveringWebView) {
        _scheduleVisualGuardForCurrentPage('app-resumed');
      }
      if ((_isLoading || !_lastInjectionVerified || _rendererReplacementPending) &&
          !_rendererExitBlocksCurrentWebView) {
        _armStartupInjectionFallback('app-resumed',
            delay: const Duration(seconds: 4));
      }
    } else {
      _lastBackgroundAt ??= DateTime.now();
      unawaited(_appLog.log('Lifecycle',
          'App backgrounded; state=$state; nav=$_navigationSequence; '
          'url=$_lastKnownUrl'));
      _routeHealthGeneration++;
      _visualGuardGeneration++;
      _cancelStartupInjectionFallback();
      _backgroundCheckpointKey = null;
      _singlePageScrollTimer?.cancel();
      _singlePageScrollTimer = null;
      _checkpointSinglePage();
      unawaited(_saveActiveAndroidTabState(includeTitle: false, captureRecovery: true));
      unawaited(_tryBackgroundCloudSync());
      // Flush once on leaving the app; ordinary lifecycle messages are batched.
      unawaited(_appLog.flush());
    }
  }


  // DS_ANDROID_RENDERER_NOTICE_DISMISS_V1: renderer death, dismissal, and
  // replacement verification are independent. A failed probe never reloads.
  bool _rendererExitNeedsManualRecovery = false;
  Key? _rendererExitedWebViewKey;
  Key? _rendererReplacementProbeKey;
  bool _rendererExitNoticeDismissed = false;

  bool get _rendererExitBlocksCurrentWebView =>
      _rendererExitNeedsManualRecovery && _rendererExitedWebViewKey == _webViewKey;

  bool get _rendererReplacementPending =>
      _rendererExitNeedsManualRecovery && _rendererExitedWebViewKey != _webViewKey;

  bool get _showRendererWarning => _appIsResumed &&
      _rendererExitBlocksCurrentWebView && !_rendererExitNoticeDismissed;

  // Keep the notice in this screen, not the app-wide ScaffoldMessenger.
  // This prevents a queued banner from appearing over Android/QoL Settings.
  Widget _buildRendererExitNotice() {
    final exitedKey = _rendererExitedWebViewKey;
    return MaterialBanner(
      content: Text(
        _automaticDeadRecoveryEligible
            ? 'Android stopped the background WebView renderer. One recovery is scheduled when it is safe to resume.'
            : 'Android stopped the SpicyChat WebView renderer. Recover when you are ready.',
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (!mounted || !_rendererExitBlocksCurrentWebView ||
                _rendererExitedWebViewKey != exitedKey) {
              return;
            }
            unawaited(_recoverWebView(
              reason: 'user approved recovery after renderer exit',
              useController: false,
            ));
          },
          child: const Text('Recover'),
        ),
        TextButton(
          onPressed: () {
            if (!mounted || !_rendererExitBlocksCurrentWebView ||
                _rendererExitedWebViewKey != exitedKey) {
              return;
            }
            setState(() {
              _rendererExitNoticeDismissed = true;
            });
            unawaited(_appLog.log('Renderer',
              'Renderer warning dismissed; manual recovery remains required'));
          },
          child: const Text('Dismiss'),
        ),
      ],
    );
  }

  // Only confirmed background terminations of a known safe route qualify.
  // Run once per eligible exit and never recreate a healthy or stalled view.
  void _scheduleDeadRendererRecovery() {
    if (!_automaticDeadRecoveryEligible || _automaticDeadRecoveryScheduled ||
        !_rendererExitBlocksCurrentWebView || !_appIsResumed || !_ownsForeground ||
        _optionsPageOpen || _quickMenuOpen || _nativeSaveBusy ||
        AndroidPrivateStorage.instance.androidStreamBusy) { return; }
    final exited = _rendererExitedWebViewKey;
    _automaticDeadRecoveryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _automaticDeadRecoveryScheduled = false;
      if (!mounted || !_automaticDeadRecoveryEligible ||
          !_rendererExitBlocksCurrentWebView || exited != _rendererExitedWebViewKey ||
          !_appIsResumed || !_ownsForeground || _optionsPageOpen || _quickMenuOpen ||
          _nativeSaveBusy || AndroidPrivateStorage.instance.androidStreamBusy ||
          ModalRoute.of(context)?.isCurrent != true) { return; }
      _automaticDeadRecoveryEligible = false;
      _lastAutomaticDeadRecoveryAt = DateTime.now();
      unawaited(_recoverWebView(reason: 'confirmed background renderer termination',
          useController: false));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  // Only a responsive replacement may clear the previous confirmed exit.
  // A late result from the old or subsequently crashed WebView cannot do so.
  void _confirmRendererReplacement(Key key) {
    if (!mounted || _webViewKey != key || !_rendererReplacementPending) {
      return;
    }
    _automaticDeadRecoveryEligible = false;
    _lastSuccessfulRendererProbeAt = DateTime.now();
    setState(() {
      _rendererExitNeedsManualRecovery = false;
      _rendererExitedWebViewKey = null;
      _rendererReplacementProbeKey = null;
      _rendererExitNoticeDismissed = false;
    });
    unawaited(_appLog.log('Renderer',
      'Replacement WebView responded; previous renderer recovery state cleared'));
  }

  Future<void> _verifyRendererReplacement(
    InAppWebViewController controller, Key key,
  ) async {
    if (!mounted || _webViewKey != key || !_rendererReplacementPending ||
        _rendererReplacementProbeKey == key) {
      return;
    }
    _rendererReplacementProbeKey = key;
    try {
      // Read only document readiness and the actual origin; no DOM traversal.
      final raw = await controller.evaluateJavascript(source: r'''(() => JSON.stringify({
        href: String(location.href || ''),
        ready: document.readyState,
        hasBody: !!document.body
      }))()''').timeout(const Duration(seconds: 3));
      dynamic decoded = raw;
      for (var i = 0; i < 2 && decoded is String; i++) {
        decoded = jsonDecode(decoded);
      }
      if (decoded is Map && decoded['hasBody'] == true &&
          (decoded['ready'] == 'interactive' || decoded['ready'] == 'complete')) {
        final uri = Uri.tryParse((decoded['href'] ?? '').toString());
        if (uri != null && uri.scheme == 'https' &&
            (_isSpicyChat(uri) || _isAuthDomain(uri))) {
          _confirmRendererReplacement(key);
          return;
        }
      }
    } catch (_) {
      // An unavailable/busy renderer is not evidence of another renderer exit.
    }
    if (mounted && _webViewKey == key && _rendererReplacementPending &&
        _appIsResumed && _startupFallbackTimer == null) {
      _armStartupInjectionFallback('renderer-replacement-verification',
          delay: const Duration(seconds: 5));
    }
  }

  // DS_ANDROID_STARTUP_INJECTION_RECOVERY_V1: bounded, event-driven fallback.
  // This never recreates a renderer, reloads a chat, or reads user content.
  void _cancelStartupInjectionFallback() {
    _startupFallbackTimer?.cancel();
    _startupFallbackTimer = null;
    _startupFallbackSerial++;
  }

  void _armStartupInjectionFallback(
    String trigger, {
    Duration delay = const Duration(seconds: 14),
    bool retry = false,
  }) {
    if (!mounted || _rendererExitBlocksCurrentWebView) return;
    if (_startupAttemptsForNavigation >= 3 || _startupFallbackRunning) return;
    if (_startupFallbackTimer != null && !retry && trigger != 'load-start') return;
    _startupFallbackTimer?.cancel();
    final serial = ++_startupFallbackSerial;
    _startupFallbackTimer = Timer(delay, () {
      _startupFallbackTimer = null;
      unawaited(_recoverMissedLoadStop(serial, trigger));
    });
  }

  Future<void> _recoverMissedLoadStop(int serial, String trigger) async {
    final controller = _webController;
    final recoveryKey = _webViewKey;
    if (!mounted || !_ownsForeground || !_appIsResumed || _recoveringWebView ||
        _rendererExitBlocksCurrentWebView || _startupFallbackRunning ||
        serial != _startupFallbackSerial || controller == null) {
      return;
    }
    // A page commit may represent a new document even with a stale
    // _lastInjectedDocumentToken. The page-global token decides deduplication.
    if (_rendererUnresponsiveSince != null || _injectionInProgressToken != null) {
      _startupDeferredBusy++;
      _startupAttemptsForNavigation++;
      if (_startupAttemptsForNavigation < 3) {
        _armStartupInjectionFallback('busy-$trigger', delay: const Duration(seconds: 12), retry: true);
      }
      return;
    }
    if (_startupAttemptsForNavigation >= 3) return;
    _startupAttemptsForNavigation++;
    _startupFallbackRunning = true;
    _startupFallbackAttempts++;
    final fallbackClock = Stopwatch()..start();
    var needsLaterCheck = false;
    try {
      final raw = await controller.evaluateJavascript(source: r'''(() => JSON.stringify({
        href: String(location.href || ''),
        ready: document.readyState,
        hasBody: !!document.body
      }))()''').timeout(const Duration(seconds: 3));
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is! Map || decoded['hasBody'] != true ||
          (decoded['ready'] != 'interactive' && decoded['ready'] != 'complete')) {
        needsLaterCheck = true;
        return;
      }
      final href = (decoded['href'] ?? '').toString();
      final parsed = Uri.tryParse(href);
      if (parsed == null || parsed.scheme != 'https' ||
          (!_isSpicyChat(parsed) && !_isAuthDomain(parsed))) {
        return;
      }
      if (!mounted || !_appIsResumed || serial != _startupFallbackSerial ||
          _webViewKey != recoveryKey || _webController != controller ||
          _rendererExitBlocksCurrentWebView) {
        return;
      }
      _confirmRendererReplacement(recoveryKey);
      if (!_isSpicyChat(parsed)) {
        return;
      }
      final documentWasLoading = _isLoading || _progress < 1;
      final verified = await _injectScripts(controller);
      needsLaterCheck = !verified && !(const {'disabled','worker','missing-modules','error'}.contains(_lastStartupStage));
      if (!mounted || serial != _startupFallbackSerial || _webViewKey != recoveryKey ||
          _webController != controller || _rendererExitBlocksCurrentWebView) {
        return;
      }
      _lastKnownUrl = href;
      _loadStartedAt = null;
      _lastLoadStopAt = DateTime.now();
      _blankHealthFailures = 0;
      if (_isLoading || _progress < 1) {
        setState(() {
          _isLoading = false;
          _progress = 1;
        });
      }
      _startupDocumentRecoveries++;
      if (documentWasLoading) {
        _restorePendingAndroidTabScroll(controller);
        _restoreSinglePageScroll(controller);
        _checkpointSinglePage();
        _scheduleHealthCheck('startup-fallback', delay: const Duration(seconds: 5));
        _scheduleVisualGuardForCurrentPage('startup-fallback');
        _scheduleActiveAndroidTabTitleRefresh();
      }
      if (verified) _startupFallbackVerified++;
      unawaited(_appLog.log(
        'Injection',
        'Document responsive; trigger=$trigger; startupStage=$_lastStartupStage; '
        'qolVerified=$verified; nav=$_navigationSequence; '
        'fallbackElapsedMs=${fallbackClock.elapsedMilliseconds}; '
        'route=${_isChatUrl(href) ? "chat" : "other"}',
        level: verified ? 'INFO' : 'WARN',
      ));
    } catch (error, stackTrace) {
      needsLaterCheck = _webViewKey == recoveryKey && !_lastInjectionVerified;
      if (_shouldPersistDiagnostic('startup-fallback-error',
          cooldown: const Duration(seconds: 30))) {
        unawaited(_appLog.log(
          'Injection', 'Startup fallback could not verify ready document',
          level: 'WARN', error: error, stackTrace: stackTrace,
        ));
      }
    } finally {
      _startupFallbackRunning = false;
      // At most one delayed recheck if the renderer is still loading or if
      // QoL is settling. Never re-evaluate a bundle marked for this document.
      if (needsLaterCheck && _startupAttemptsForNavigation < 3 && mounted &&
          _appIsResumed && !_rendererExitBlocksCurrentWebView &&
          serial == _startupFallbackSerial) {
        _armStartupInjectionFallback('settle-$trigger',
            delay: const Duration(seconds: 9), retry: true);
      }
    }
  }

  void _scheduleHealthCheck(
    String trigger, {
    Duration delay = const Duration(seconds: 5),
  }) {
    final generation = ++_routeHealthGeneration;
    final settledDelay = _listingHealthRoute && delay < const Duration(seconds: 15)
        ? const Duration(seconds: 15) : delay;
    Future<void>.delayed(settledDelay, () async {
      if (!mounted ||
          !_appIsResumed ||
          generation != _routeHealthGeneration) {
        return;
      }
      await _runWebViewHealthCheck(trigger: trigger);
    });
  }

  // DS_ANDROID_V291_NETWORK_CATEGORY: never log query strings or auth URLs.
  static String _nativeNetworkCategory(String name) {
    final value = name.toLowerCase();
    if (value.contains('host_lookup') || value.contains('dns') ||
        value.contains('name_not_resolved')) {
      return 'dns';
    }
    if (value.contains('timeout') || value.contains('timed_out')) {
      return 'timeout';
    }
    if (value.contains('cancel') || value.contains('abort')) {
      return 'cancelled';
    }
    if (value.contains('auth') || value.contains('certificate') ||
        value.contains('ssl')) {
      return 'tls-auth';
    }
    if (value.contains('connect') || value.contains('unreachable') ||
        value.contains('internet_disconnected')) {
      return 'connection';
    }
    return 'other';
  }

  bool _shouldPersistDiagnostic(
    String key, {
    Duration cooldown = const Duration(seconds: 30),
  }) {
    final now = DateTime.now();
    final previous = _diagnosticCooldowns[key];
    if (previous != null && now.difference(previous) < cooldown) {
      return false;
    }
    _diagnosticCooldowns[key] = now;

    if (_diagnosticCooldowns.length > 120) {
      final cutoff = now.subtract(const Duration(minutes: 10));
      _diagnosticCooldowns.removeWhere((_, value) => value.isBefore(cutoff));
      // High-cardinality resource URLs can all be recent. Cap the map anyway.
      while (_diagnosticCooldowns.length > 160) {
        _diagnosticCooldowns.remove(_diagnosticCooldowns.keys.first);
      }
    }
    return true;
  }

  static String _normalizedSpicyChatPath(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null) return '';

    var path = uri.path.replaceAll(RegExp(r'/+$'), '');
    path = path.replaceFirst(
      RegExp(r'^/[a-z]{2}(?=/)', caseSensitive: false),
      '',
    );
    return path.isEmpty ? '/' : path;
  }

  static String? _botEditorIdFromUrl(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || !_isSpicyChat(uri)) return null;

    final path = _normalizedSpicyChatPath(raw);

    var match = RegExp(
      r'^/chatbot/([^/]+)/edit$',
      caseSensitive: false,
    ).firstMatch(path);
    if (match != null) {
      final value = Uri.decodeComponent(match.group(1) ?? '').trim();
      return value.isEmpty ? null : value.toLowerCase();
    }

    match = RegExp(
      r'^/chatbot/edit/([^/]+)$',
      caseSensitive: false,
    ).firstMatch(path);
    if (match != null) {
      final value = Uri.decodeComponent(match.group(1) ?? '').trim();
      return value.isEmpty ? null : value.toLowerCase();
    }

    if (path == '/chatbot/edit') {
      final value = (
        uri.queryParameters['id'] ??
        uri.queryParameters['chatbotId'] ??
        uri.queryParameters['characterId'] ??
        ''
      ).trim();
      return value.isEmpty ? null : value.toLowerCase();
    }

    return null;
  }

  void _clearAndroidSaveStayBackRepair() {
    _androidSaveStayBackRepairTimer?.cancel();
    _androidSaveStayBackRepairTimer = null;
    _androidSaveStayStartedAt = null;
    _androidSaveStayEditorId = null;
    _androidSaveStayBackRepairArmed = false;
    _androidSaveStayBackRepairInProgress = false;
    _androidSaveStayBackSawNonEditor = false;
  }

  void _armAndroidSaveStayBackRepair() {
    final editorId = _botEditorIdFromUrl(_lastKnownUrl);
    if (editorId == null) return;

    _androidSaveStayBackRepairTimer?.cancel();
    _androidSaveStayStartedAt = DateTime.now();
    _androidSaveStayEditorId = editorId;
    _androidSaveStayBackRepairArmed = true;
    _androidSaveStayBackRepairInProgress = false;
    _androidSaveStayBackSawNonEditor = false;

    unawaited(
      _appLog.log(
        'AndroidNavigation',
        'Save & Stay armed Android Back history repair for editor=$editorId',
      ),
    );
  }

  void _observeAndroidSaveStayNavigation(
    String previousUrl,
    String nextUrl,
  ) {
    final editorId = _androidSaveStayEditorId;
    if (editorId == null) return;

    final nextEditorId = _botEditorIdFromUrl(nextUrl);

    if (_androidSaveStayBackRepairInProgress) {
      if (nextEditorId == null) {
        _androidSaveStayBackSawNonEditor = true;
        return;
      }

      if (
        nextEditorId == editorId &&
        _androidSaveStayBackSawNonEditor
      ) {
        unawaited(_finishAndroidSaveStayDuplicateBack());
        return;
      }

      if (nextEditorId != editorId) {
        _clearAndroidSaveStayBackRepair();
      }
      return;
    }

    if (!_androidSaveStayBackRepairArmed) return;

    if (nextEditorId != null && nextEditorId != editorId) {
      _clearAndroidSaveStayBackRepair();
      return;
    }

    final started = _androidSaveStayStartedAt;
    final withinSaveWindow = started != null &&
        DateTime.now().difference(started) < const Duration(seconds: 12);

    final previousEditorId = _botEditorIdFromUrl(previousUrl);
    if (
      previousEditorId == editorId &&
      nextEditorId == null &&
      !withinSaveWindow
    ) {
      _clearAndroidSaveStayBackRepair();
    }
  }

  Future<void> _finishAndroidSaveStayDuplicateBack() async {
    if (!_androidSaveStayBackRepairInProgress || _rendererExitBlocksCurrentWebView) return;

    final key = _webViewKey;
    final controller = _webController;
    final editorId = _androidSaveStayEditorId;
    if (controller == null || editorId == null) {
      _clearAndroidSaveStayBackRepair();
      return;
    }

    _androidSaveStayBackRepairTimer?.cancel();
    _androidSaveStayBackRepairTimer = null;

    try {
      final current = await controller.getUrl();
      final currentEditorId =
          current == null ? null : _botEditorIdFromUrl(current.toString());

      if (currentEditorId == editorId && await controller.canGoBack() &&
          mounted && key == _webViewKey && _androidSaveStayBackRepairInProgress &&
          !_rendererExitBlocksCurrentWebView) {
        // Consume the repair before awaiting native navigation.
        _androidSaveStayBackRepairInProgress = false;
        unawaited(
          _appLog.log(
            'AndroidNavigation',
            'Save & Stay duplicate editor history detected; applying second Back',
          ),
        );
        await controller.goBack();
      }
    } catch (e, stackTrace) {
      if (_shouldPersistDiagnostic('save-stay-back-repair')) {
        unawaited(
          _appLog.log(
            'AndroidNavigation',
            'Save & Stay Back repair failed',
            level: 'WARN',
            error: e,
            stackTrace: stackTrace,
          ),
        );
      }
    } finally {
      if (key == _webViewKey) {
        _clearAndroidSaveStayBackRepair();
      }
    }
  }

  String _safeRouteCategory(String raw) {
    final uri = Uri.tryParse(raw);
    if (uri == null || !_isSpicyChat(uri)) return 'external-or-unknown';
    final path = uri.path.replaceFirst(RegExp(r'^/[a-z]{2}(?=/)', caseSensitive: false), '');
    if (path.isEmpty || path == '/') return 'home';
    if (path == '/chat' || path.startsWith('/chat/')) return 'chat';
    if (path.startsWith('/chats')) return 'chat-list';
    if (path.startsWith('/favorite-bots')) return 'favorites';
    if (path.startsWith('/recommended-bots')) return 'recommendations';
    if (path.startsWith('/my-creations')) return 'my-creations';
    if (path.startsWith('/lorebook')) return 'lorebook';
    if (path.startsWith('/chatbot')) return 'chatbot';
    return 'other';
  }

  Future<void> _handleNativeBack() async {
    final last = _lastNativeBackAt;
    if (!mounted || !_ownsForeground || _nativeBackBusy || _recoveringWebView ||
        _androidSaveStayBackRepairInProgress ||
        (last != null && DateTime.now().difference(last) < const Duration(milliseconds: 1000))) {
      return;
    }
    if (ModalRoute.of(context)?.isCurrent != true) { return; }
    _nativeBackBusy = true;
    _lastNativeBackAt = DateTime.now();
    final back = ++_nativeBackSequence;
    final key = _webViewKey;
    final controller = _webController;
    final startRoute = _safeRouteCategory(_lastKnownUrl);
    String outcome = 'unavailable';
    try {
      if (_rendererExitBlocksCurrentWebView || controller == null) {
        outcome = 'renderer-unavailable';
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('WebView unavailable. Use the Quick Menu to check or recover it.'),
          ));
        }
        return;
      }
      final tabsService = context.read<AndroidTabsService>();
      final active = tabsService.activeTab;
      final previous = tabsService.previousTab;
      if (tabsService.enabled && active != null && !active.isHome && previous != null) {
        outcome = 'native-tab';
        await _switchToAndroidTab(previous);
        return;
      }
      final canGoBack = await controller.canGoBack().timeout(const Duration(seconds: 3));
      if (!mounted || key != _webViewKey || _rendererExitBlocksCurrentWebView ||
          ModalRoute.of(context)?.isCurrent != true) {
        outcome = 'stale';
        return;
      }
      if (canGoBack) {
        outcome = 'web-history';
        await _handleAndroidSaveStayBack(controller).timeout(const Duration(seconds: 4));
        if (mounted && key == _webViewKey && !_rendererExitBlocksCurrentWebView) {
          _scheduleHealthCheck('native-back', delay: const Duration(seconds: 6));
        }
      } else if (Navigator.of(context).canPop()) {
        outcome = 'flutter-route';
        Navigator.of(context).pop();
      } else {
        outcome = 'no-history';
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('No previous page. Use the Android Home gesture to leave the app.'),
        ));
      }
    } catch (_) {
      outcome = 'not-confirmed'; // timeout is not proof of renderer death
      if (mounted && key == _webViewKey && !_rendererExitBlocksCurrentWebView) {
        _scheduleHealthCheck('native-back-unconfirmed', delay: const Duration(seconds: 6));
      }
    } finally {
      _nativeBackBusy = false;
      _lastNativeBackAt = DateTime.now();
      unawaited(_appLog.log('AndroidNavigation',
          'Back #$back outcome=$outcome from=$startRoute instance=$_webViewInstance '
          'nativeNav=$_navigationSequence spa=$_spaRouteSequence'));
    }
  }

  Future<void> _handleAndroidSaveStayBack(
    InAppWebViewController controller,
  ) async {
    final editorId = _androidSaveStayEditorId;
    if (
      !_androidSaveStayBackRepairArmed ||
      _androidSaveStayBackRepairInProgress ||
      editorId == null ||
      _botEditorIdFromUrl(_lastKnownUrl) != editorId
    ) {
      await controller.goBack();
      return;
    }

    _androidSaveStayBackRepairArmed = false;
    _androidSaveStayBackRepairInProgress = true;
    _androidSaveStayBackSawNonEditor = false;

    _androidSaveStayBackRepairTimer?.cancel();
    _androidSaveStayBackRepairTimer = Timer(
      const Duration(milliseconds: 1200),
      () => unawaited(_finishAndroidSaveStayDuplicateBack()),
    );

    await controller.goBack();
  }

  static bool _isChatUrl(String raw) {
    final uri = Uri.tryParse(raw);
    return uri != null &&
        _isSpicyChat(uri) &&
        (uri.path == '/chat' || uri.path.startsWith('/chat/'));
  }

  /// Check whether the URL is a SpicyChat domain (for script injection)
  static bool _isSpicyChat(Uri url) {
    final host = url.host.toLowerCase();
    return host == 'spicychat.ai' || host.endsWith('.spicychat.ai');
  }

  /// Check whether the URL is an authentication provider (for navigation)
  static bool _isAuthDomain(Uri url) {
    final host = url.host.toLowerCase();
    bool isDomain(String d) => host == d || host.endsWith('.$d');

    return isDomain('kinde.com') ||
        isDomain('accounts.google.com') ||
        isDomain('apple.com') ||
        (isDomain('discord.com') && url.path.contains('oauth2'));
  }

  /// Verify the current WebView URL is allowed to access the native JS bridge.
  ///
  /// Most bridge calls originate from scripts that are already running inside
  /// the current SpicyChat document. Use the Flutter-side route cache first so
  /// opening a native control does not have to wait for WebView.getUrl().
  /// Long active chats can keep the renderer busy enough for getUrl() to take
  /// noticeably longer than it does on lightweight pages.
  Future<bool> _isCurrentUrlTrusted(InAppWebViewController controller, {bool allowBackground = false}) async {
    bool admitted() => mounted && _slotAlive && _webController == controller &&
        !_rendererExitBlocksCurrentWebView && (allowBackground || _foregroundBridge);
    if (!admitted()) return false;
    final nav = _navigationSequence;
    final cached = Uri.tryParse(_lastKnownUrl);
    if (cached != null && _isSpicyChat(cached)) {
      return true;
    }

    final url = await controller.getUrl();
    if (!admitted() || nav != _navigationSequence || url == null || !_isSpicyChat(url)) {
      return false;
    }

    _lastKnownUrl = url.toString();
    return true;
  }

  Future<void> _syncAndroidChatHeaderGear() async {
    final controller = _webController;
    if (controller == null) return;

    try {
      await controller.evaluateJavascript(
        source: r'''(() => {
          document.getElementById("ds-android-native-header-settings")?.remove();
          document.getElementById("ds-android-native-cog-appearance")?.remove();

          for (const key of [
            "__dsAndroidTopBarOverlayState",
            "__dsAndroidHeaderGearState",
            "__dsAndroidTopBarGearState"
          ]) {
            const state = window[key];
            state?.observer?.disconnect?.();
            if (state?.resizeHandler) {
              window.removeEventListener("resize", state.resizeHandler, true);
            }
            if (state?.scrollHandler) {
              window.removeEventListener("scroll", state.scrollHandler, true);
            }
            try { delete window[key]; } catch {}
          }

          return true;
        })()''',
      );
    } catch (e, stackTrace) {
      if (_shouldPersistDiagnostic('android-topbar-overlay-cleanup')) {
        unawaited(
          _appLog.log(
            'AndroidUI',
            'Could not clean up legacy DOM top-bar QoL button',
            level: 'WARN',
            error: e,
            stackTrace: stackTrace,
          ),
        );
      }
    }
  }

  void _scheduleAndroidTopBarGearPosition({String reason = 'route'}) {
    final generation = ++_androidTopBarGearPositionGeneration;

    // The native control is deliberately not tied to a MutationObserver.
    // Retry a few bounded times because SpicyChat's header can mount after the
    // route callback, then leave the position alone until the next route/load.
    for (final delay in const <Duration>[
      Duration(milliseconds: 60),
      Duration(milliseconds: 280),
      Duration(milliseconds: 900),
    ]) {
      Future<void>.delayed(delay, () {
        if (!mounted || generation != _androidTopBarGearPositionGeneration) {
          return;
        }
        unawaited(_refreshAndroidTopBarGearPosition(reason: reason));
      });
    }
  }

  Future<void> _refreshAndroidTopBarGearPosition({
    String reason = 'route',
  }) async {
    final controller = _webController;
    if (controller == null || !mounted) return;

    final androidUi = Provider.of<AndroidUiService>(
      context,
      listen: false,
    );
    if (!androidUi.controlsInSpicyChatTopBar) return;

    try {
      final value = await controller.evaluateJavascript(
        source: r'''(() => {
          const visible = element => {
            if (!(element instanceof HTMLElement)) return false;
            const rect = element.getBoundingClientRect();
            const style = getComputedStyle(element);
            return rect.width > 0 &&
              rect.height > 0 &&
              style.display !== "none" &&
              style.visibility !== "hidden";
          };

          const path = String(location.pathname || "");
          const isChat = path === "/chat" || path.startsWith("/chat/");
          let anchor = null;
          let kind = "fallback";

          if (isChat) {
            const rating = document.querySelector(
              'button[aria-label="ThumbsUp-button"]'
            );
            if (visible(rating)) {
              anchor = rating;
              kind = "rating";
            }
          }

          if (!anchor) {
            const avatar = document.querySelector('a[aria-label="avatar"]');
            if (visible(avatar)) {
              anchor = avatar;
              kind = "avatar";
            }
          }

          if (!anchor) {
            const locale = document.querySelector('[data-testid="LocaleSelector"]');
            if (visible(locale)) {
              anchor = locale;
              kind = "locale";
            }
          }

          const size = 40;
          const gap = 8;
          const viewportWidth = Math.max(1, window.innerWidth || 1);
          let left = Math.max(8, viewportWidth - size - 60);
          let top = 9;

          if (anchor) {
            const rect = anchor.getBoundingClientRect();
            left = rect.left - size - gap;
            top = rect.top + ((rect.height - size) / 2);
          }

          left = Math.max(8, Math.min(left, viewportWidth - size - 8));
          top = Math.max(4, Math.min(top, 140));

          return JSON.stringify({
            left,
            top,
            kind,
            isChat,
            reason: __REASON__
          });
        })()'''.replaceFirst(
          '__REASON__',
          jsonEncode(reason),
        ),
      );

      dynamic decoded = value;
      if (decoded is String) {
        try {
          decoded = jsonDecode(decoded);
          if (decoded is String) decoded = jsonDecode(decoded);
        } catch (_) {
          return;
        }
      }

      if (decoded is! Map) return;
      final map = Map<String, dynamic>.from(decoded);
      final leftValue = map['left'];
      final topValue = map['top'];
      if (leftValue is! num || topValue is! num) return;

      final nextLeft = leftValue.toDouble();
      final nextTop = topValue.toDouble();
      final changed =
          !_androidTopBarGearPositionReady ||
          (_androidTopBarGearLeft - nextLeft).abs() > 0.5 ||
          (_androidTopBarGearTop - nextTop).abs() > 0.5;

      _androidTopBarGearLeft = nextLeft;
      _androidTopBarGearTop = nextTop;
      _androidTopBarGearPositionReady = true;

      if (changed && mounted) setState(() {});
    } catch (e, stackTrace) {
      if (_shouldPersistDiagnostic('android-topbar-position')) {
        unawaited(
          _appLog.log(
            'AndroidUI',
            'Could not measure SpicyChat top-bar QoL button position',
            level: 'WARN',
            error: e,
            stackTrace: stackTrace,
          ),
        );
      }
    }
  }

  FloatingActionButtonLocation _androidControlsLocation(
    String position,
  ) {
    switch (position) {
      case AndroidUiService.topRight:
        return FloatingActionButtonLocation.endTop;
      case AndroidUiService.topLeft:
        return FloatingActionButtonLocation.startTop;
      case AndroidUiService.bottomLeft:
        return FloatingActionButtonLocation.startFloat;
      case AndroidUiService.bottomRight:
      default:
        return FloatingActionButtonLocation.endFloat;
    }
  }

  @override
  Widget build(BuildContext context) {
    final androidTabs = context.watch<AndroidTabsService>();
    final androidUi = context.watch<AndroidUiService>();
    // Callback identity follows the actual keyed WebView, not Dart controller
    // wrapper equality (which can differ across flutter_inappwebview events).
    final callbackWebViewKey = _webViewKey;
    final currentUri = Uri.tryParse(_lastKnownUrl);
    final useSpicyChatTopBarGear =
        androidUi.controlsInSpicyChatTopBar &&
        currentUri != null &&
        _isSpicyChat(currentUri);

    return Scaffold(
      body: SafeArea(
        child: PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              unawaited(_handleNativeBack());
            }
          },
          child: Column(
            children: [
              if (_showRendererWarning) _buildRendererExitNotice(),
              Expanded(
                child: Stack(
            key: _webViewLayoutKey,
            fit: StackFit.expand,
            children: [
              if (!_rendererExitBlocksCurrentWebView)
              InAppWebView(
                key: _webViewKey,
                initialUrlRequest: URLRequest(url: _initialWebUri),
                // DS_ANDROID_V065_EARLY_ACCOUNT_OBSERVER: the shared MAIN-world
                // listener must precede SpicyChat's early XHR, not onLoadStop.
                // On WebViews without document-start support the plugin uses
                // its earliest available injection; it cannot guarantee order.
                initialUserScripts: UnmodifiableListView<UserScript>([
                  if (widget.bundleService.runtimeEnabled) UserScript(
                    source: '$_lifecycleBootstrap\n${widget.bundleService.earlyCardTokenMainScript}',
                    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                    forMainFrameOnly: true,
                  ),
                ]),
                initialSettings: InAppWebViewSettings(
                  javaScriptEnabled: true,
                  useOnRenderProcessGone: true,
                  javaScriptCanOpenWindowsAutomatically: true,
                  supportMultipleWindows: true,
                  useShouldOverrideUrlLoading: true,
                  // Auto Voice / Auto TTS is started by JavaScript after an
                  // incoming message, not by a direct tap on the audio player.
                  // Android WebView otherwise treats that as autoplay and can
                  // silently block playback even though voice generation works.
                  mediaPlaybackRequiresUserGesture: false,
                  domStorageEnabled: true,
                  databaseEnabled: true,
                  // Only allow HTTPS content — no mixed HTTP resources
                  mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
                  // Enable wide viewport for better mobile experience
                  useWideViewPort: true,
                  loadWithOverviewMode: true,
                  // The wrapper should never expose whole-page horizontal
                  // scrolling. Internal SpicyChat carousels keep their own
                  // overflow/scroll containers.
                  horizontalScrollBarEnabled: false,
                  // Manual page zoom is Android-only and opt-in.
                  textZoom: androidUi.textScale,
                  supportZoom: androidUi.zoomEnabled,
                  builtInZoomControls: androidUi.zoomEnabled,
                  displayZoomControls: false,
                  // Keep SpicyChat on its normal mobile-browser UI path.
                  // A later build exposed the raw Android WebView UA and the
                  // site's native navigation menu could disappear. QoL itself
                  // still gets explicit Android-app capability markers below.
                  userAgent:
                      'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
                  // Allow file access
                  allowFileAccess: true,
                  allowContentAccess: true,
                  // Cache
                  cacheEnabled: true,
                  cacheMode: CacheMode.LOAD_DEFAULT,
                  // Third-party cookies (needed for auth)
                  thirdPartyCookiesEnabled: true,
                ),
                onJsAlert: (controller, request) async => _foregroundBridge
                    ? null : JsAlertResponse(handledByClient: true, action: JsAlertResponseAction.CONFIRM),
                onJsConfirm: (controller, request) async => _foregroundBridge
                    ? null : JsConfirmResponse(handledByClient: true, action: JsConfirmResponseAction.CANCEL),
                onJsPrompt: (controller, request) async => _foregroundBridge
                    ? null : JsPromptResponse(handledByClient: true, action: JsPromptResponseAction.CANCEL),
                onJsBeforeUnload: (controller, request) async => _foregroundBridge
                    ? null : JsBeforeUnloadResponse(handledByClient: true, action: JsBeforeUnloadResponseAction.CANCEL),
                onPermissionRequest: (controller, request) async {
                  final origin = Uri.tryParse(request.origin.toString());
                  if (!_foregroundBridge || origin == null || !_isSpicyChat(origin)) {
                    return PermissionResponse(
                      resources: request.resources,
                      action: PermissionResponseAction.DENY,
                    );
                  }

                  final wantsMicrophone = request.resources.contains(
                    PermissionResourceType.MICROPHONE,
                  );
                  if (!wantsMicrophone) {
                    return PermissionResponse(
                      resources: request.resources,
                      action: PermissionResponseAction.DENY,
                    );
                  }

                  var granted = false;
                  try {
                    granted =
                        await const MethodChannel(
                          'uk.drache.spicychatqol/app_info',
                        ).invokeMethod<bool>('requestMicrophonePermission') ??
                        false;
                  } catch (e, stackTrace) {
                    if (_shouldPersistDiagnostic('microphone-permission-failed')) {
                      unawaited(
                        _appLog.log(
                          'Permission',
                          'Could not request Android microphone permission',
                          level: 'WARN',
                          error: e,
                          stackTrace: stackTrace,
                        ),
                      );
                    }
                  }

                  if (_shouldPersistDiagnostic(
                    granted
                        ? 'microphone-permission-granted'
                        : 'microphone-permission-denied',
                    cooldown: const Duration(minutes: 5),
                  )) {
                    unawaited(
                      _appLog.log(
                        'Permission',
                        granted
                            ? 'Microphone permission granted to SpicyChat WebView'
                            : 'Microphone permission denied for SpicyChat WebView',
                        level: granted ? 'INFO' : 'WARN',
                      ),
                    );
                  }

                  return PermissionResponse(
                    resources: <PermissionResourceType>[
                      PermissionResourceType.MICROPHONE,
                    ],
                    action: granted && _foregroundBridge
                        ? PermissionResponseAction.GRANT
                        : PermissionResponseAction.DENY,
                  );
                },
                onWebViewCreated: (controller) {
                  if (!mounted || _webViewKey != callbackWebViewKey) return;
                  _webController = controller;
                  _webViewInstance++;
                  _clearAndroidSaveStayBackRepair();
                  _nativeWebViewsCreated++;
                  unawaited(_appLog.log('Navigation',
                      'Native WebView created; nav=$_navigationSequence; '
                      'lastCause=$_lastNavigationCause; resumed=$_appIsResumed; '
                      'url=$_lastKnownUrl'));
                  _lastInjectedDocumentToken = null;
                  _injectionInProgressToken = null;
                  _lastProgressPercent = -1;
                  _startupProgressSignalArmed = false;
                  _lastInjectionVerified = false;
                  _registerJsHandlers(controller);
                  if (widget._slot?.startTabId != null && _switchingAndroidTab) {
                    final epoch = _androidTabSwitchEpoch;
                    _androidTabSwitchTimer = Timer(const Duration(seconds: 15), () {
                      if (mounted && _ownsForeground && epoch == _androidTabSwitchEpoch) {
                        unawaited(_reconcileAndroidTabSwitch(controller, epoch));
                      }
                    });
                  }
                  _armStartupInjectionFallback('webview-created');
                  unawaited(
                    _appLog.log(
                      'WebView',
                      'Native WebView created for $_lastKnownUrl',
                    ),
                  );
                },
                onLoadStart: (controller, url) {
                  if (!_ownsForeground) {
                    widget._host?.invalidateHidden(widget._slot, 'background-document-navigation');
                    return;
                  }
                  if (!mounted || _webViewKey != callbackWebViewKey ||
                      _rendererExitBlocksCurrentWebView) {
                    return;
                  }
                  if (url != null && !_isSpicyChat(url)) {
                    widget._host?.authenticationBoundary(widget._slot);
                  }
                  _loadStartedAt = DateTime.now();
                  _navigationSequence++;
                  _liveDocumentId = null;
                  widget._slot?.work.reset();
                  _lastInjectionVerified = false;
                  final recoveryNavigation = _recoveryCreatedKey == callbackWebViewKey;
                  if (recoveryNavigation) _recoveryCreatedKey = null;
                  _lastNavigationCause = recoveryNavigation
                      ? 'native-recovery' : _appIsResumed
                          ? 'webview-or-site-navigation' : 'while-backgrounded';
                  unawaited(_appLog.log('Navigation',
                      'Load start #$_navigationSequence; cause=$_lastNavigationCause; '
                      'url=${url ?? _lastKnownUrl}'));
                  _rendererUnresponsiveSince = null;
                  _lastProgressPercent = -1;
                  _startupProgressSignalArmed = false;
                  _startupAttemptsForNavigation = 0;
                  _lastStartupStage = 'unknown';
                  _exportModalVisible = false;
                  _exportModalSequence = 0;
                  _healthBackoffUntil = null;
                  _armStartupInjectionFallback('load-start');
                  _lastSpaRouteUrl = null;
                  _lastSpaRouteAt = null;
                  if (url != null) {
                    final nextUrl = url.toString();
                    final previousUrl = _lastKnownUrl;
                    final previousScroll =
                        _scrollByUrl[previousUrl] ?? _lastScrollY;
                    _observeAndroidSaveStayNavigation(
                      previousUrl,
                      nextUrl,
                    );
                    _lastKnownUrl = nextUrl;
                    widget._host?._scheduleOpenedMembership();

                    if (!_switchingAndroidTab && previousUrl != nextUrl) {
                      unawaited(
                        _handleAndroidTabRouteChange(
                          previousUrl: previousUrl,
                          newUrl: nextUrl,
                          previousScrollY: previousScroll,
                        ),
                      );
                    }
                  }
                  _blankHealthFailures = 0;
                  unawaited(
                    _appLog.log(
                      'Navigation',
                      'Load started: ${url ?? _lastKnownUrl}',
                    ),
                  );
                  if (mounted) {
                    setState(() {
                      _isLoading = true;
                    });
                  }
                },
                onLoadStop: (controller, url) async {
                  if (!_ownsForeground) return;
                  if (!mounted || _webViewKey != callbackWebViewKey ||
                      _rendererExitBlocksCurrentWebView) {
                    return;
                  }
                  final stopNav = _navigationSequence;
                  if (url != null && _isSpicyChat(url)) {
                    unawaited(_applyAndroidPageScale(controller));
                  }
                  _cancelStartupInjectionFallback();
                  if (_rendererReplacementPending) {
                    unawaited(_verifyRendererReplacement(controller, callbackWebViewKey));
                  }
                  unawaited(_appLog.log('Navigation',
                      'Load stop #$_navigationSequence; cause=$_lastNavigationCause; '
                      'url=${url ?? _lastKnownUrl}'));
                  if (url != null) {
                    _lastKnownUrl = url.toString();
                    _initialWebUri = url;
                    if (_pendingSinglePageRestore?.route != _lastKnownUrl) _pendingSinglePageRestore = null;
                    _checkpointSinglePage();
                    widget._host?._scheduleOpenedMembership();
                  }
                  _loadStartedAt = null;
                  _lastLoadStopAt = DateTime.now();
                  _blankHealthFailures = 0;
                  if (mounted && (_isLoading || _progress < 1)) {
                    setState(() {
                      _isLoading = false;
                      _progress = 1;
                    });
                  }

                  // DS_ANDROID_V144_STARTUP_DEDUP: avoid repeating native
                  // layout/diagnostic work for duplicate onLoadStop callbacks.
                  final injectedTokenAtStop = _lastInjectedDocumentToken;
                  // Android can fire onLoadStop several times for the same
                  // document. _injectScripts now skips duplicate documents.
                  try {
                    final verified = await _injectScripts(controller);
                    if (!mounted || _webViewKey != callbackWebViewKey ||
                        stopNav != _navigationSequence || _rendererExitBlocksCurrentWebView) {
                      return;
                    }
                    if (verified) {
                      _confirmRendererReplacement(callbackWebViewKey);
                    }
                    if (!verified && _injectionInProgressToken == null) {
                      _armStartupInjectionFallback('post-load-not-ready',
                          delay: const Duration(seconds: 5));
                      unawaited(_appLog.log('Injection',
                        'QoL not ready after load stop; one bounded verification '
                        'attempt is scheduled', level: 'WARN'));
                    }
                  } catch (e, stackTrace) {
                    if (!mounted || _webViewKey != callbackWebViewKey ||
                        stopNav != _navigationSequence || _rendererExitBlocksCurrentWebView) {
                      return;
                    }
                    _armStartupInjectionFallback('post-load-exception',
                        delay: const Duration(seconds: 5));
                    unawaited(
                      _appLog.log(
                        'Injection',
                        'QoL injection failed on ${url ?? _lastKnownUrl}',
                        level: 'ERROR',
                        error: e,
                        stackTrace: stackTrace,
                      ),
                    );
                  }

                  if (!mounted || _webViewKey != callbackWebViewKey ||
                      stopNav != _navigationSequence || _rendererExitBlocksCurrentWebView) {
                    return;
                  }
                  final duplicateDocumentStop =
                      injectedTokenAtStop != null &&
                      injectedTokenAtStop == _lastInjectedDocumentToken;
                  _restorePendingAndroidTabScroll(controller);
                  _restoreSinglePageScroll(controller);
                  _checkpointSinglePage();
                  if (!duplicateDocumentStop) {
                    _scheduleHealthCheck(
                      'post-load',
                      delay: const Duration(seconds: 5),
                    );
                    _scheduleVisualGuardForCurrentPage('post-load');
                    _scheduleFavoritesLayoutDiagnostic('post-load');
                    _scheduleActiveAndroidTabTitleRefresh();
                    unawaited(_syncAndroidChatHeaderGear());
                    _scheduleAndroidTopBarGearPosition(reason: 'navigation');
                    unawaited(
                      controller.evaluateJavascript(
                        source:
                            'window.__dsAndroidListingIdentitySchedule?.("load-stop");',
                      ),
                    );
                  }
                },
                onUpdateVisitedHistory: (controller, url, androidIsReload) {
                  if (!_ownsForeground) {
                    if (url != null && AndroidTabsService.normalizedRoute(url.toString()) !=
                        AndroidTabsService.normalizedRoute(_lastKnownUrl)) {
                      widget._host?.invalidateHidden(widget._slot, 'background-spa-navigation');
                    }
                    return;
                  }
                  if (!mounted || _webViewKey != callbackWebViewKey ||
                      _rendererExitBlocksCurrentWebView) {
                    return;
                  }
                  final route = url?.toString() ?? _lastKnownUrl;
                  final previousRoute = _lastKnownUrl;
                  final previousScroll =
                      _scrollByUrl[previousRoute] ?? _lastScrollY;
                  final now = DateTime.now();
                  final duplicate = _lastSpaRouteUrl == route &&
                      _lastSpaRouteAt != null &&
                      now.difference(_lastSpaRouteAt!) <
                          const Duration(milliseconds: 1200);

                  _observeAndroidSaveStayNavigation(
                    previousRoute,
                    route,
                  );
                  _lastKnownUrl = route;
                  if (route != previousRoute) {
                    if (_pendingSinglePageRestore?.route != route) _pendingSinglePageRestore = null;
                    _checkpointSinglePage();
                  }
                  widget._host?._scheduleOpenedMembership();
                  _blankHealthFailures = 0;
                  if (duplicate) return;

                  _lastSpaRouteUrl = route;
                  _lastSpaRouteAt = now;
                  if (route != previousRoute) {
                    _spaRouteSequence++;
                    unawaited(_prepareDraftRestoration(controller));
                    widget._slot?.work.clearExportProgress();
                    unawaited(_appLog.log('AndroidNavigation',
                        'History route spa=$_spaRouteSequence nativeNav=$_navigationSequence '
                        'instance=$_webViewInstance reload=$androidIsReload '
                        'from=${_safeRouteCategory(previousRoute)} to=${_safeRouteCategory(route)}'));
                  }

                  if (!_switchingAndroidTab && previousRoute != route) {
                    unawaited(
                      _handleAndroidTabRouteChange(
                        previousUrl: previousRoute,
                        newUrl: route,
                        previousScrollY: previousScroll,
                      ),
                    );
                  }

                  _scheduleActiveAndroidTabTitleRefresh();
                  unawaited(_syncAndroidChatHeaderGear());
                  _scheduleAndroidTopBarGearPosition(reason: 'navigation');
                  unawaited(
                    controller.evaluateJavascript(
                      source:
                          'window.__dsAndroidListingIdentitySchedule?.("spa-route");',
                    ),
                  );

                  if (mounted) {
                    final ui = Provider.of<AndroidUiService>(
                      context,
                      listen: false,
                    );
                    if (ui.controlsInSpicyChatTopBar) {
                      setState(() {});
                    }
                  }

                  if (kDebugMode) {
                    debugPrint(
                      '[Navigation] SPA route: $route; reload=$androidIsReload',
                    );
                  }

                  // SPA navigation keeps the same document/QoL runtime.
                  _scheduleHealthCheck(
                    'history-route',
                    delay: const Duration(seconds: 6),
                  );
                  _scheduleVisualGuardForCurrentPage('history-route');
                  _scheduleFavoritesLayoutDiagnostic('history-route');
                },
                onScrollChanged: (controller, x, y) {
                  if (!mounted || !_ownsForeground || _webViewKey != callbackWebViewKey) return;
                  final tabsService = Provider.of<AndroidTabsService>(
                    context,
                    listen: false,
                  );
                  _lastScrollY = y.toDouble();
                  // Virtual chat tabs retain their own saved positions. This
                  // in-memory history only needs the most recent routes.
                  const maxRememberedRoutes = 96;
                  if (!_scrollByUrl.containsKey(_lastKnownUrl) &&
                      _scrollByUrl.length >= maxRememberedRoutes) {
                    _scrollByUrl.remove(_scrollByUrl.keys.first);
                  }
                  _scrollByUrl[_lastKnownUrl] = _lastScrollY;
                  if (!tabsService.enabled) {
                    _singlePageScrollTimer ??= Timer(const Duration(seconds: 2), () {
                      _singlePageScrollTimer = null;
                      _checkpointSinglePage(anchor: const {});
                    });
                  }
                },
                onPageCommitVisible: (controller, url) {
                  if (!mounted || _webViewKey != callbackWebViewKey ||
                      _rendererExitBlocksCurrentWebView) {
                    return;
                  }
                  if (url != null && _isSpicyChat(url)) {
                    _armStartupInjectionFallback('page-commit',
                        delay: const Duration(seconds: 3));
                  }
                },
                onProgressChanged: (controller, progress) {
                  if (!mounted || _webViewKey != callbackWebViewKey ||
                      _rendererExitBlocksCurrentWebView) {
                    return;
                  }
                  // Chromium often emits the same progress value twice.
                  if (progress == _lastProgressPercent) return;
                  _lastProgressPercent = progress;
                  if (progress >= 95 && _isLoading &&
                      !_startupProgressSignalArmed) {
                    _startupProgressSignalArmed = true;
                    _armStartupInjectionFallback('progress-ready',
                        delay: const Duration(seconds: 2));
                  }

                  final next = progress / 100;
                  final meaningfulStep =
                      (next - _progress).abs() >= 0.05 || progress >= 100;
                  if (mounted && meaningfulStep) {
                    setState(() {
                      _progress = next;
                    });
                  }
                },
                onReceivedError: (controller, request, error) {
                  if (_webViewKey != callbackWebViewKey) {
                    return;
                  }
                  final category = _nativeNetworkCategory(error.type.toString());
                  _nativeNetworkFailures++;
                  if (category == 'dns') {
                    _nativeDnsFailures++;
                  }
                  final host = request.url.host;
                  final key = 'resource:$host:$category';
                  if (_shouldPersistDiagnostic(key)) {
                    unawaited(_appLog.log('WebViewError',
                      'Resource failure category=$category host=$host '
                      'mainFrame=${request.isForMainFrame} '
                      '(no automatic page reload)', level: 'WARN'));
                  }
                },
                onReceivedHttpError: (controller, request, errorResponse) {
                  if (_webViewKey != callbackWebViewKey) {
                    return;
                  }
                  final status = errorResponse.statusCode;
                  final category = status == 401 || status == 403
                      ? 'authentication' : status == 429
                      ? 'rate-limit' : status != null && status >= 500
                      ? 'server' : 'http';
                  final host = request.url.host;
                  final key = 'http:$host:$status';
                  if (_shouldPersistDiagnostic(key)) {
                    unawaited(_appLog.log('WebViewHttp',
                      'HTTP failure category=$category host=$host '
                      'status=$status mainFrame=${request.isForMainFrame} '
                      '(no automatic page reload)', level: 'WARN'));
                  }
                },
                onRenderProcessUnresponsive: (controller, url) async {
                  if (!mounted || _webViewKey != callbackWebViewKey) {
                    return null;
                  }
                  _rendererUnresponsiveSince ??= DateTime.now();
                  if (_shouldPersistDiagnostic(
                    'renderer-unresponsive',
                    cooldown: const Duration(seconds: 45),
                  )) {
                    unawaited(
                      _appLog.log(
                        'Renderer',
                        'Android WebView renderer became unresponsive; recovery=deferred; route=${_safeRouteCategory(_lastKnownUrl)}; lastProbe=${_lastSuccessfulRendererProbeAt?.toIso8601String() ?? 'none'}',
                        level: 'WARN',
                      ),
                    );
                  }
                  // Do not kill it automatically; SpicyChat/large JS tasks can
                  // recover on their own and termination would lose page state.
                  return null;
                },
                onRenderProcessResponsive: (controller, url) async {
                  if (!mounted || _webViewKey != callbackWebViewKey) {
                    return null;
                  }
                  // DS_ANDROID_V072_RECOVERY_CAPTURE: native WebView can
                  // issue responsive callbacks without a paired start. Such
                  // events are not timed stalls and need no snapshot/log.
                  final stallStart = _rendererUnresponsiveSince;
                  _rendererUnresponsiveSince = null;
                  if (stallStart == null) return null;
                  final stallMs = DateTime.now()
                      .difference(stallStart).inMilliseconds;
                  unawaited(
                    _appLog.log(
                      'Renderer',
                      'Android WebView renderer responsive again; '
                      'stallMs=$stallMs; url=${url ?? _lastKnownUrl}',
                    ),
                  );
                  // Post-stall JavaScript competes with chat input. Only
                  // capture sustained, paired stalls while the app is visible.
                  if (stallMs >= 2000 && _appIsResumed &&
                      !_isLoading && _shouldPersistDiagnostic(
                        'renderer-recovery-context',
                        cooldown: const Duration(minutes: 2),
                      )) {
                    unawaited(_logRecoveredRendererSnapshot(controller));
                  }
                  return null;
                },
                onRenderProcessGone: (controller, detail) {
                  if (!mounted || _webViewKey != callbackWebViewKey ||
                      _rendererExitBlocksCurrentWebView || !_slotAlive) {
                    return;
                  }
                  if (!_ownsForeground) {
                    unawaited(_appLog.log('Renderer', 'Hidden WebView renderer exited; slot=${widget._slot?.instanceId}; didCrash=${detail.didCrash}'));
                    widget._host?.rendererGone(widget._slot);
                    return;
                  }
                  // Capture work/checkpoint evidence before the host clears its
                  // dead slot's leases. A crash or interrupted work is manual.
                  final route = Uri.tryParse(_lastKnownUrl);
                  final resolvedChat = AndroidTabsService.isResolvedChat(_lastKnownUrl);
                  final safeRoute = route != null && route.scheme == 'https' &&
                      _isSpicyChat(route) && (resolvedChat ||
                        const {'/', '/chats', '/favorite-bots', '/recommended-bots', '/discover'}.contains(route.path));
                  final previousAuto = _lastAutomaticDeadRecoveryAt;
                  final interruptedWork = _exportMakingProgress || _nativeSaveBusy ||
                      AndroidPrivateStorage.instance.androidStreamBusy ||
                      (widget._slot?.work.busy(widget._host?._now ?? 0) ?? false);
                  _automaticDeadRecoveryEligible = AndroidRendererRecoveryPolicy.permitsAutomatic(
                    confirmedExit: true, didCrash: detail.didCrash, wasBackground: !_appIsResumed,
                    safeRoute: safeRoute, chatRoute: resolvedChat,
                    freshChatCheckpoint: _backgroundCheckpointKey == callbackWebViewKey &&
                        _backgroundCheckpointNav == _navigationSequence &&
                        _backgroundCheckpointSpa == _spaRouteSequence,
                    interruptedWork: interruptedWork, recentlyAttempted: previousAuto != null &&
                        DateTime.now().difference(previousAuto) < const Duration(minutes: 5));
                  widget._host?.rendererGone(widget._slot);
                  _finishAndroidTabSwitch(_androidTabSwitchEpoch);
                  ++_androidTabSwitchEpoch;
                  _rendererUnresponsiveSince = null;
                  _cancelStartupInjectionFallback();
                  _routeHealthGeneration++;
                  _visualGuardGeneration++;
                  _androidTopBarGearPositionGeneration++;
                  _androidSaveStayBackRepairTimer?.cancel();
                  // A confirmed-dead platform view cannot be reused. Drop its
                  // controller and widget; keep the key and recovery state so
                  // only an explicit user action creates a replacement.
                  _webController = null;
                  setState(() {
                    _isLoading = false;
                    _exportModalVisible = false;
                    _rendererExitNeedsManualRecovery = true;
                    _rendererExitedWebViewKey = callbackWebViewKey;
                    _rendererReplacementProbeKey = null;
                    _rendererExitNoticeDismissed = false;
                  });
                  _nativeRendererExits++;
                  if (!_appIsResumed) {
                    _nativeBackgroundRendererExits++;
                  }
                  if (detail.didCrash) {
                    _nativeConfirmedCrashes++;
                  }
                  final reason = detail.didCrash
                      ? 'confirmed-crash' : !_appIsResumed
                      ? 'background-termination' : 'renderer-terminated';
                  unawaited(_appLog.log(
                    'Renderer',
                    'Android WebView renderer exit reason=$reason; '
                    'didCrash=${detail.didCrash}; '
                    'priority=${detail.rendererPriorityAtExit}; '
                    'appVisible=$_appIsResumed; '
                    'route=${_safeRouteCategory(_lastKnownUrl)}; '
                    'lastProbe=${_lastSuccessfulRendererProbeAt?.toIso8601String() ?? 'none'}; '
                    'recovery=${_automaticDeadRecoveryEligible ? "eligible-on-resume" : "manual"}; '
                    'interruptedWork=$interruptedWork (healthy pages never reloaded)',
                    level: detail.didCrash ? 'ERROR' : 'WARN',
                  ));
                  // An eligible background death is handled only on resume.
                  // Unknown draft state, observed work and crashes stay manual.
                },
                // Extension helpers sometimes use target="_blank" or window.open()
                // for bot/profile links. Android WebView treats those as a new
                // window and can otherwise hand them to the system browser.
                // Keep SpicyChat-owned destinations inside this same WebView.
                onCreateWindow: (controller, createWindowAction) async {
                  if (!_foregroundBridge) return false;
                  final url = createWindowAction.request.url;
                  if (url == null || url.toString().isEmpty) {
                    if (_shouldPersistDiagnostic('new-window:no-url')) {
                      unawaited(
                        _appLog.log(
                          'Navigation',
                          'Blocked empty Android WebView new-window request',
                          level: 'WARN',
                        ),
                      );
                    }
                    return false;
                  }

                  if (_isSpicyChat(url)) {
                    unawaited(
                      _appLog.log(
                        'Navigation',
                        'Keeping SpicyChat new-window navigation in app: $url',
                      ),
                    );
                    try {
                      await controller.loadUrl(
                        urlRequest: URLRequest(url: url),
                      );
                    } catch (e, stackTrace) {
                      unawaited(
                        _appLog.log(
                          'Navigation',
                          'Could not open SpicyChat new-window URL in app: $url',
                          level: 'ERROR',
                          error: e,
                          stackTrace: stackTrace,
                        ),
                      );
                    }
                    // We intentionally reject creation of a second WebView:
                    // the destination has already been loaded in the main one.
                    return false;
                  }

                  // Authentication and genuinely external popups keep using the
                  // platform/browser flow instead of spawning hidden WebViews.
                  unawaited(
                    _appLog.log(
                      'Navigation',
                      'Opening popup/new-window URL outside WebView: $url',
                    ),
                  );
                  try {
                    await launchUrl(
                      url,
                      mode: LaunchMode.externalApplication,
                    );
                  } catch (e, stackTrace) {
                    unawaited(
                      _appLog.log(
                        'Navigation',
                        'Could not launch popup URL externally: $url',
                        level: 'WARN',
                        error: e,
                        stackTrace: stackTrace,
                      ),
                    );
                  }
                  return false;
                },

                // Handle navigation — only allow SpicyChat and Auth domains in WebView
                shouldOverrideUrlLoading:
                    (controller, navigationAction) async {
                  if (!_slotAlive || !_ownsForeground) return NavigationActionPolicy.CANCEL;
                  final url = navigationAction.request.url;
                  if (url != null) {
                    if (_isSpicyChat(url) || _isAuthDomain(url)) {
                      if (kDebugMode) {
                        debugPrint('[Navigation] Allow navigation: $url');
                      }
                      return NavigationActionPolicy.ALLOW;
                    }
                    // Open external links (Google login, etc.) in system browser
                    unawaited(
                      _appLog.log(
                        'Navigation',
                        'Opening external URL outside WebView: $url',
                      ),
                    );
                    try {
                      await launchUrl(
                        url,
                        mode: LaunchMode.externalApplication,
                      );
                    } catch (e) {
                      debugPrint('[WebView] Could not launch URL: $url — $e');
                    }
                    return NavigationActionPolicy.CANCEL;
                  }
                  return NavigationActionPolicy.ALLOW;
                },
                onConsoleMessage: (controller, consoleMessage) {
                  if (!mounted || _webController != controller) {
                    return;
                  }
                  final message = consoleMessage.message;
                  final level = consoleMessage.messageLevel.toString();
                  if (kDebugMode) {
                    debugPrint('[WebView Console] $level: $message');
                  }
                  final lower = level.toLowerCase();
                  final noisySiteConsole =
                      message.contains(
                        'was preloaded using link preload but not used',
                      ) ||
                      message.contains(
                        'cross-world service worker resource mismatch',
                      ) ||
                      message.contains(
                        'logrocket-react does not work with this version of React',
                      );
                  if (noisySiteConsole) return;
                  if (message.contains('SyntaxError')) {
                    if (_shouldPersistDiagnostic('native-js-syntax',
                        cooldown: const Duration(minutes: 2))) {
                      final category = message.contains('Invalid or unexpected token')
                          ? 'invalid-or-unexpected-token' : 'other-syntax-error';
                      unawaited(_appLog.log('JavaScriptSyntax',
                          'JavaScript syntax error category=$category; '
                          'source metadata unavailable from console callback',
                          level: 'ERROR'));
                    }
                    return;
                  }
                  if (message.contains('ResizeObserver loop limit exceeded') ||
                      message.contains('ResizeObserver loop completed with undelivered notifications')) {
                    _nativeResizeObserverWarnings++;
                    if (_nativeResizeObserverWarnings == 1 ||
                        _nativeResizeObserverWarnings % 50 == 0) {
                      unawaited(_appLog.log('NativeLayout',
                          'Repeated ResizeObserver warnings (observed=$_nativeResizeObserverWarnings); '
                          'cause unknown, no observer was suppressed', level: 'WARN'));
                    }
                    return;
                  }

                  if (lower.contains('error') ||
                      lower.contains('warning') ||
                      message.contains('DragonScript') ||
                      message.contains('[DS')) {
                    final normalized = message.length > 180
                        ? message.substring(0, 180)
                        : message;
                    final key = 'console:$level:$normalized';
                    if (_shouldPersistDiagnostic(key)) {
                      unawaited(
                        _appLog.log(
                          'Console',
                          '$level: $message',
                          level: lower.contains('error') ? 'ERROR' : 'WARN',
                        ),
                      );
                    }
                  }
                },
              ),

              if (_rendererExitBlocksCurrentWebView)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('SpicyChat renderer stopped. Recover when you are ready.'),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () {
                            if (!_rendererExitBlocksCurrentWebView) return;
                            unawaited(_recoverWebView(
                              reason: 'user approved recovery after renderer exit',
                              useController: false,
                            ));
                          },
                          child: const Text('Recover WebView'),
                        ),
                      ],
                    ),
                  ),
                ),

              // Native Android top-bar QoL button. Unlike the old WebView DOM
              // overlay this never re-anchors to Search/card/chat controls.
              if (useSpicyChatTopBarGear)
                Positioned(
                  top: _androidTopBarGearTop,
                  left: _androidTopBarGearPositionReady
                      ? _androidTopBarGearLeft
                      : null,
                  right: _androidTopBarGearPositionReady ? null : 52,
                  child: FloatingActionButton(
                    heroTag: 'android-qol-topbar',
                    mini: true,
                    backgroundColor: Colors.deepPurple.withValues(alpha: 0.96),
                    onPressed: () {
                      unawaited(
                        _showQuickMenu(
                          requestedAt: DateTime.now(),
                          source: 'native-topbar',
                        ),
                      );
                    },
                    child: const Icon(
                      Icons.settings,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                ),

              // Loading progress bar
              if (_isLoading)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(
                    value: _progress > 0 ? _progress : null,
                    backgroundColor: Colors.transparent,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      Colors.deepPurpleAccent,
                    ),
                    minHeight: 3,
                  ),
                ),
            ],
                ),
              ),
            ],
          ),
        ),
      ),

      // Floating Android controls. Their location is wrapper-only and can
      // be customized from Android Settings. Bottom-right remains the default.
      floatingActionButtonLocation:
          _androidControlsLocation(
            useSpicyChatTopBarGear
                ? AndroidUiService.bottomRight
                : androidUi.controlsPosition,
          ),
      floatingActionButton:
          (_exportModalVisible || (useSpicyChatTopBarGear && !androidTabs.enabled))
              ? null
              : Padding(
        padding: androidUi.controlsAtTop
            ? const EdgeInsets.only(top: 58)
            : const EdgeInsets.only(bottom: 100),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (androidTabs.enabled) ...[
              FloatingActionButton(
                heroTag: 'android-chat-tabs',
                tooltip: 'Android Chat Tabs',
                mini: true,
                backgroundColor: Colors.deepPurple.withValues(alpha: 0.9),
                onPressed: _showAndroidTabs,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const Icon(Icons.tab, color: Colors.white, size: 20),
                    Positioned(
                      right: -9,
                      top: -9,
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 17),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black87,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Text(
                          '${androidTabs.chatTabCount}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (!useSpicyChatTopBarGear)
              FloatingActionButton(
                heroTag: 'android-qol-menu',
                mini: true,
                backgroundColor: Colors.deepPurple.withValues(alpha: 0.9),
                onPressed: () {
                  unawaited(
                    _showQuickMenu(
                      requestedAt: DateTime.now(),
                      source: 'floating-fab',
                    ),
                  );
                },
                child: const Icon(Icons.settings, color: Colors.white, size: 20),
              ),
          ],
        ),
      ),
    );
  }

  Future<String?> _readAndroidTabTitle() async {
    final controller = _webController;
    if (controller == null) return null;

    try {
      final value = await controller.evaluateJavascript(
        source: r'''(() => {
          const title = String(document.title || '').trim();
          if (!title) return '';
          return title
            .replace(/\s*[|–—-]\s*SpicyChat.*$/i, '')
            .replace(/^SpicyChat\s*[|–—-]\s*/i, '')
            .trim();
        })()''',
      ).timeout(const Duration(seconds: 2));

      final title = value?.toString().trim() ?? '';
      if (title.isEmpty || title.toLowerCase() == 'spicychat') {
        return null;
      }
      return title.length > 80 ? title.substring(0, 80) : title;
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveActiveAndroidTabState({bool includeTitle = true, bool allowDuringSwitch = false,
      bool captureRecovery = false}) async {
    if (!mounted || !_ownsForeground || (!allowDuringSwitch && (_switchingAndroidTab || _pendingTabSwitchId != null))) return;

    final tabsService = Provider.of<AndroidTabsService>(
      context,
      listen: false,
    );
    final tabId = tabsService.activeTabId;
    final route = _lastKnownUrl;
    final scrollY = _scrollByUrl[route] ?? _lastScrollY;
    final nav = _navigationSequence;
    final spa = _spaRouteSequence;
    final key = _webViewKey;
    final title = includeTitle ? await _readAndroidTabTitle() : null;
    Map<String, dynamic>? anchor;
    // One bounded viewport probe on explicit switching, not on every scroll.
    if ((captureRecovery || (includeTitle && allowDuringSwitch)) && AndroidTabsService.isResolvedChat(route) &&
        mounted && key == _webViewKey && nav == _navigationSequence && spa == _spaRouteSequence) {
      try {
        final expectedRoute = jsonEncode(AndroidTabsService.normalizedRoute(route));
        final raw = await _webController?.evaluateJavascript(source: '''(() => {
          const current = new URL(location.href); current.hash = '';
          if (current.href !== new URL($expectedRoute).href) return null;
          const result = {};
          const composers = [...document.querySelectorAll('textarea[placeholder="Message..."],textarea[maxlength="10000"]')]
            .filter(el => el.isConnected && el.getClientRects().length && el.getAttribute('aria-hidden') !== 'true' &&
              el.getAttribute('data-testid') !== 'MarkdownTextarea-AutosizeMeasure' &&
              !el.closest('[id^="message-"],#ds-qol-panel,#ds-chat-export-modal'));
          if (composers.length === 1 && composers[0].value.length <= 10000) result.draft = composers[0].value;
          const xs = [0.5, 0.25, 0.75], ys = [0.35, 0.5, 0.65];
          for (const y of ys) for (const x of xs) {
            const el = document.elementFromPoint(innerWidth*x, innerHeight*y);
            const row = el?.closest('[id^="message-"]');
            if (row && /^message-[A-Za-z0-9_-]{1,128}\$/.test(row.id)) {
              result.id = row.id; result.offset = row.getBoundingClientRect().top;
              return JSON.stringify(result);
            }
          }
          return JSON.stringify(result);
        })()''').timeout(const Duration(seconds: 1));
        if (raw is String) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) anchor = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {
        // Existing pixel restoration remains available.
      }
    }
    if (!mounted || !_ownsForeground || key != _webViewKey || nav != _navigationSequence ||
        _rendererExitBlocksCurrentWebView || spa != _spaRouteSequence || route != _lastKnownUrl ||
        tabId != tabsService.activeTabId ||
        (!allowDuringSwitch && (_switchingAndroidTab || _pendingTabSwitchId != null))) {
      return;
    }
    final draft = anchor?['draft'];
    if (draft is String && draft.length <= 10000) {
      if (captureRecovery && !_appIsResumed) {
        _backgroundCheckpointKey = key;
        _backgroundCheckpointNav = nav;
        _backgroundCheckpointSpa = spa;
      }
      final draftRoute = AndroidTabsService.normalizedRoute(route);
      _androidTabDrafts.remove(draftRoute);
      if (draft.isNotEmpty) {
        _androidTabDrafts[draftRoute] = draft;
        if (_androidTabDrafts.length > 64) {
          _androidTabDrafts.remove(_androidTabDrafts.keys.first);
        }
      }
    }
    if (!tabsService.enabled) {
      _checkpointSinglePage(anchor: anchor);
      return;
    }
    await tabsService.updateActiveState(
      url: route, scrollY: scrollY, title: title, expectedTabId: tabId,
      anchorObserved: anchor != null,
      messageAnchor: AndroidChatTab.validAnchor(anchor?['id']),
      anchorOffset: AndroidChatTab.safeOffset(anchor?['offset']),
    );
  }

  void _scheduleActiveAndroidTabTitleRefresh() {
    if (!mounted || !_ownsForeground) return;
    final tabsService = Provider.of<AndroidTabsService>(
      context,
      listen: false,
    );
    if (!tabsService.enabled) return;

    final generation = ++_tabTitleRefreshGeneration;
    final tabId = tabsService.activeTabId;
    final route = _lastKnownUrl;
    final nav = _navigationSequence;
    final spa = _spaRouteSequence;
    final key = _webViewKey;
    Future<void>.delayed(const Duration(milliseconds: 900), () async {
      // One latest title lookup per active tab/route, not one per history
      // event. Never run an old lookup after switching apps or tab routes.
      if (!mounted || !_ownsForeground || !_appIsResumed || !tabsService.enabled ||
          generation != _tabTitleRefreshGeneration || _switchingAndroidTab || _pendingTabSwitchId != null ||
          route != _lastKnownUrl || nav != _navigationSequence ||
          spa != _spaRouteSequence || key != _webViewKey ||
          tabsService.activeTabId != tabId) {
        return;
      }
      final title = await _readAndroidTabTitle();
      if (title == null || !mounted || !_ownsForeground ||
          generation != _tabTitleRefreshGeneration || _switchingAndroidTab || _pendingTabSwitchId != null ||
          route != _lastKnownUrl || nav != _navigationSequence ||
          spa != _spaRouteSequence || key != _webViewKey ||
          tabsService.activeTabId != tabId) {
        return;
      }
      await tabsService.updateActiveState(
        url: _lastKnownUrl,
        scrollY: _scrollByUrl[_lastKnownUrl] ?? _lastScrollY,
        title: title,
        expectedTabId: tabId,
        notify: true,
      );
    });
  }

  Future<void> _handleAndroidTabRouteChange({
    required String previousUrl,
    required String newUrl,
    required double previousScrollY,
  }) async {
    if (!mounted || !_ownsForeground) return;

    final tabsService = Provider.of<AndroidTabsService>(
      context,
      listen: false,
    );
    if (!tabsService.enabled || _switchingAndroidTab) return;

    final result = tabsService.handleRouteChange(
      previousUrl: previousUrl,
      newUrl: newUrl,
      previousScrollY: previousScrollY,
    );
    if (result == null) return;
    widget._host?.bindForeground(widget._slot, result.tab.id);

    if (result.activeTabChanged && !result.created && result.tab.scrollY > 0) {
      final targetId = result.tab.id;
      final restoreY = result.tab.scrollY;
      final nav = _navigationSequence;
      final spa = _spaRouteSequence;
      final key = _webViewKey;
      final controller = _webController;
      Future<void>.delayed(const Duration(milliseconds: 850), () async {
        if (!mounted ||
            !_ownsForeground || tabsService.activeTabId != targetId ||
            nav != _navigationSequence || spa != _spaRouteSequence ||
            key != _webViewKey || controller != _webController ||
            _switchingAndroidTab) {
          return;
        }
        try {
          await controller?.evaluateJavascript(
            source: 'window.scrollTo(0, ${restoreY.round()});',
          );
        } catch (_) {}
      });
    }
  }

  void _finishAndroidTabSwitch(int epoch) {
    if (epoch != _androidTabSwitchEpoch) {
      return;
    }
    ++_androidTabSwitchEpoch;
    _androidTabSwitchTimer?.cancel();
    _androidTabSwitchTimer = null;
    _pendingTabSwitchId = null;
    _pendingTabRestoreScrollY = null;
    _switchingAndroidTab = false;
    _androidTabRestoreRunning = false;
  }

  Future<void> _reconcileAndroidTabSwitch(
    InAppWebViewController controller, int epoch,
  ) async {
    if (!mounted || !_ownsForeground || epoch != _androidTabSwitchEpoch) {
      return;
    }
    final tabs = context.read<AndroidTabsService>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final actual = await controller.getUrl().timeout(const Duration(seconds: 2));
      if (!mounted || epoch != _androidTabSwitchEpoch || _webController != controller) {
        return;
      }
      if (actual != null && tabs.enabled && AndroidTabsService.isSpicyChatUrl(actual.toString())) {
        final route = actual.toString();
        final active = tabs.activeTab;
        if (active == null || !AndroidTabsService.matchesTargetRoute(active.url, route)) {
          final existing = tabs.tabs.where((tab) => AndroidTabsService.sameChat(tab.url, route) ||
              AndroidTabsService.normalizedRoute(tab.url) == AndroidTabsService.normalizedRoute(route));
          if (existing.isNotEmpty) {
            tabs.activateTab(existing.first.id);
          } else {
            tabs.adoptCurrentPage(url: route, scrollY: 0);
          }
        }
        widget._host?.bindForeground(widget._slot, tabs.activeTabId);
        _lastKnownUrl = route;
        _initialWebUri = WebUri(route);
      }
    } catch (_) {
      // Do not force a reload or discard the selected tab on an uncertain result.
    } finally {
      if (mounted && epoch == _androidTabSwitchEpoch) {
        _finishAndroidTabSwitch(epoch);
        _scheduleActiveAndroidTabTitleRefresh();
        if (messenger != null && messenger.mounted) {
          messenger.showSnackBar(const SnackBar(
            content: Text('Tab switch could not be fully verified. Check the selected chat or retry.'),
          ));
        }
      }
    }
  }

  void _restorePendingAndroidTabScroll(InAppWebViewController controller) {
    final tabId = _pendingTabSwitchId;
    final restoreY = _pendingTabRestoreScrollY ?? 0;
    if (tabId == null || _androidTabRestoreRunning || !mounted || !_ownsForeground) {
      return;
    }
    final epoch = _androidTabSwitchEpoch;
    final key = _webViewKey;
    final tabs = context.read<AndroidTabsService>();
    _androidTabRestoreRunning = true;
    bool current() => mounted && _ownsForeground && epoch == _androidTabSwitchEpoch &&
        key == _webViewKey && _webController == controller &&
        !_rendererExitBlocksCurrentWebView && _pendingTabSwitchId == tabId &&
        tabs.activeTabId == tabId && tabs.enabled;
    unawaited(() async {
      try {
        // Wait only while the exact target is loading; stale load callbacks
        // must never consume the pending restore for a different chat.
        for (var attempt = 0; attempt < 4 && current(); attempt++) {
          final actual = await controller.getUrl().timeout(const Duration(seconds: 2));
          if (!current()) {
            return;
          }
          final target = tabs.tabById(tabId);
          if (actual == null || target == null ||
              !AndroidTabsService.matchesTargetRoute(target.url, actual.toString())) {
            return;
          }
          final route = actual.toString();
          final expected = jsonEncode(AndroidTabsService.normalizedRoute(route));
          final y = restoreY.isFinite && restoreY > 0 ? restoreY.round() : 0;
          final anchorId = jsonEncode(AndroidChatTab.validAnchor(target.messageAnchor));
          final anchorOffset = AndroidChatTab.safeOffset(target.anchorOffset);
          final value = await controller.evaluateJavascript(source: '''(() => {
            const u = new URL(location.href); u.hash = '';
            const target = new URL($expected); target.hash = '';
            if (u.href !== target.href || document.readyState === 'loading') return null;
            const anchorId = $anchorId;
            if (anchorId) {
              const row = document.getElementById(anchorId);
              if (row && row.isConnected) {
                let parent = row.parentElement;
                while (parent && parent !== document.body) {
                  const style = getComputedStyle(parent);
                  if (/auto|scroll/.test(style.overflowY) && parent.scrollHeight > parent.clientHeight + 4) {
                    parent.scrollTop += row.getBoundingClientRect().top - $anchorOffset;
                    return Number(window.scrollY || 0);
                  }
                  parent = parent.parentElement;
                }
                window.scrollBy(0, row.getBoundingClientRect().top - $anchorOffset);
                return Number(window.scrollY || 0);
              }
              if ($attempt < 3) return null;
            }
            const el = document.scrollingElement;
            if (!el) return null;
            const max = Math.max(0, el.scrollHeight - el.clientHeight);
            if ($y > 0 && max + 4 < $y && $attempt < 3) return null;
            window.scrollTo(0, Math.min($y, max));
            return Number(window.scrollY || 0);
          })()''').timeout(const Duration(seconds: 2));
          if (!current()) {
            return;
          }
          if (value is num) {
            _lastKnownUrl = route;
            _initialWebUri = WebUri(route);
            _lastScrollY = value.toDouble();
            _scrollByUrl[route] = _lastScrollY;
            await tabs.updateActiveState(url: route, scrollY: _lastScrollY, expectedTabId: tabId);
            if (!current()) {
              return;
            }
            _finishAndroidTabSwitch(epoch);
            _scheduleActiveAndroidTabTitleRefresh();
            return;
          }
          await Future<void>.delayed(Duration(milliseconds: 200 * (attempt + 1)));
        }
      } catch (_) {
        // A later verified load callback or the switch watchdog can recover.
      } finally {
        if (epoch == _androidTabSwitchEpoch) {
          _androidTabRestoreRunning = false;
        }
      }
    }());
  }

  Future<void> _switchToAndroidTab(
    AndroidChatTab tab, {
    bool alreadyActivated = false,
  }) async {
    if (!mounted || !_ownsForeground || _switchingAndroidTab || _rendererExitBlocksCurrentWebView ||
        _recoveringWebView || _nativeSaveBusy || _optionsPageOpen || AndroidPrivateStorage.instance.androidStreamBusy) {
      return;
    }
    final tabsService = context.read<AndroidTabsService>();
    final settings = context.read<SettingsService>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final host = widget._host;
    if (host != null && !alreadyActivated && !host.canSwitch(widget._slot, tab)) {
      messenger?.showSnackBar(const SnackBar(content: Text('Live tab budget is busy or protected. Wait for observed work or manually sleep a retained tab.')));
      return;
    }
    final controller = _webController;
    if (!tabsService.enabled || controller == null) {
      return;
    }
    if (!alreadyActivated && tabsService.activeTabId == tab.id &&
        AndroidTabsService.normalizedRoute(_lastKnownUrl) ==
            AndroidTabsService.normalizedRoute(tab.url)) {
      return;
    }

    final epoch = ++_androidTabSwitchEpoch;
    ++_tabTitleRefreshGeneration;
    _androidTabSwitchTimer?.cancel();
    _androidTabRestoreRunning = false;
    _pendingTabSwitchId = null;
    _pendingTabRestoreScrollY = null;
    _switchingAndroidTab = true;
    final key = _webViewKey;
    final sourceId = tabsService.activeTabId;
    final sourceUrl = _lastKnownUrl;
    final sourceNav = _navigationSequence;
    final sourceSpa = _spaRouteSequence;
    bool current() => mounted && _ownsForeground && epoch == _androidTabSwitchEpoch &&
        key == _webViewKey && _webController == controller &&
        !_rendererExitBlocksCurrentWebView && tabsService.enabled;
    try {
      if (!alreadyActivated) {
        await _saveActiveAndroidTabState(allowDuringSwitch: true).timeout(const Duration(seconds: 4));
        if (!current()) {
          _finishAndroidTabSwitch(epoch);
          return;
        }
        if (sourceId != tabsService.activeTabId || sourceUrl != _lastKnownUrl ||
            sourceNav != _navigationSequence || sourceSpa != _spaRouteSequence) {
          await _reconcileAndroidTabSwitch(controller, epoch);
          return;
        }
      }
      if (host?.retainedEnabled == true && !alreadyActivated) {
        if (!await _prepareLiveHandoff(settings) || !current() || sourceId != tabsService.activeTabId ||
            sourceUrl != _lastKnownUrl || sourceSpa != _spaRouteSequence ||
            host?.canSwitch(widget._slot, tab) != true) {
          _handoffInProgress = false;
          _finishAndroidTabSwitch(epoch);
          unawaited(_publishLiveLifecycle());
          if (messenger != null && messenger.mounted) {
            messenger.showSnackBar(const SnackBar(content: Text('Tab handover was not ready. The current chat was kept; retry after active work finishes.')));
          }
          return;
        }
      }
      final target = alreadyActivated ? tabsService.tabById(tab.id) : tabsService.activateTab(tab.id);
      if (target == null) {
        _handoffInProgress = false;
        unawaited(_publishLiveLifecycle());
        _finishAndroidTabSwitch(epoch);
        return;
      }
      if (host?.retainedEnabled == true) {
        if (host?.switchTo(widget._slot, target) == true) {
          _finishAndroidTabSwitch(epoch);
          _handoffInProgress = false;
          return;
        }
        // Ownership has not changed. Keep the legacy path available.
      }
      _handoffInProgress = false;
      unawaited(_publishLiveLifecycle());
      host?.bindForeground(widget._slot, target.id);
      _pendingTabSwitchId = target.id;
      _pendingTabRestoreScrollY = target.scrollY;
      _lastKnownUrl = target.url;
      _initialWebUri = WebUri(target.url);
      _lastScrollY = 0;
      _androidTabSwitchTimer = Timer(const Duration(seconds: 15), () {
        if (current() && _pendingTabSwitchId == target.id) {
          unawaited(_reconcileAndroidTabSwitch(controller, epoch));
        } else {
          _finishAndroidTabSwitch(epoch);
        }
      });
      await controller.loadUrl(urlRequest: URLRequest(url: WebUri(target.url)))
          .timeout(const Duration(seconds: 10));
    } catch (e, stackTrace) {
      _handoffInProgress = false;
      if (_ownsForeground) unawaited(_publishLiveLifecycle());
      unawaited(_appLog.log('AndroidTabs', 'Tab switch failed', level: 'ERROR', error: e, stackTrace: stackTrace));
      if (current()) {
        await _reconcileAndroidTabSwitch(controller, epoch);
      } else {
        _finishAndroidTabSwitch(epoch);
      }
    }
  }

  Future<void> _adoptCurrentPageIntoAndroidTabs() async {
    if (!mounted || !_ownsForeground) return;

    final tabsService = Provider.of<AndroidTabsService>(
      context,
      listen: false,
    );
    if (!tabsService.enabled) return;

    final title = await _readAndroidTabTitle();
    if (!mounted || !_ownsForeground) return;
    tabsService.adoptCurrentPage(
      url: _lastKnownUrl,
      scrollY: _scrollByUrl[_lastKnownUrl] ?? _lastScrollY,
      title: title,
    );
    widget._host?.bindForeground(widget._slot, tabsService.activeTabId);
  }

  Future<void> _applyAndroidPageScale(InAppWebViewController controller) async {
    if (!mounted || !_ownsForeground || !identical(controller, _webController)) return;
    final scale = context.read<AndroidUiService>().pageScale;
    try {
      await controller.evaluateJavascript(source: """
        (() => {
          if (location.protocol !== 'https:' ||
              !['spicychat.ai','www.spicychat.ai'].includes(location.hostname)) return;
          const id = 'ds-android-native-page-scale';
          const old = document.getElementById(id);
          if ($scale === 100) { old?.remove(); return; }
          const css = 'html { zoom: ' + ($scale / 100) + ' !important; }';
          if (old) { if (old.textContent !== css) old.textContent = css; return; }
          const style = document.createElement('style');
          style.id = id; style.textContent = css;
          (document.head || document.documentElement).appendChild(style);
        })();
      """);
    } catch (_) {
      // Navigation or detached controller can race this optional visual step.
      // Never reload the page to apply a scale preference.
    }
  }

  Future<void> _applyAndroidZoomPreference() async {
    final controller = _webController;
    if (controller == null || !mounted) return;

    final androidUi = Provider.of<AndroidUiService>(
      context,
      listen: false,
    );

    try {
      await controller.setSettings(
        settings: InAppWebViewSettings(
          textZoom: androidUi.textScale,
          supportZoom: androidUi.zoomEnabled,
          builtInZoomControls: androidUi.zoomEnabled,
          displayZoomControls: false,
        ),
      );

      await _applyAndroidPageScale(controller);

      if (_shouldPersistDiagnostic('android-zoom-setting')) {
        unawaited(
          _appLog.log(
            'AndroidUI',
            androidUi.zoomEnabled
                ? 'Manual WebView zoom enabled'
                : 'Manual WebView zoom disabled',
          ),
        );
      }
    } catch (e, stackTrace) {
      if (_shouldPersistDiagnostic('android-zoom-setting-failed')) {
        unawaited(
          _appLog.log(
            'AndroidUI',
            'Could not apply Android zoom preference',
            level: 'WARN',
            error: e,
            stackTrace: stackTrace,
          ),
        );
      }
    }
  }

  void _openAndroidSettingsPage() {
    if (!mounted || !_foregroundBridge) return;

    final tabsService = Provider.of<AndroidTabsService>(
      context,
      listen: false,
    );
    _tabsEnabledAtSettingsOpen = tabsService.enabled;

    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => const AndroidSettingsScreen(),
          ),
        )
        .whenComplete(() async {
          if (!mounted) return;

          final current = Provider.of<AndroidTabsService>(
            context,
            listen: false,
          );

          if (!_tabsEnabledAtSettingsOpen && current.enabled) {
            await _adoptCurrentPageIntoAndroidTabs();
          }

          if (_tabsEnabledAtSettingsOpen && !current.enabled) {
            _androidTabDrafts.clear();
            _finishAndroidTabSwitch(_androidTabSwitchEpoch);
            ++_androidTabSwitchEpoch;
          }

          await _applyAndroidZoomPreference();
          final live = _webController;
          if (mounted && live != null) {
            await _installAndroidEditableClipboardBridge(live);
            await _prepareDraftRestoration(live);
          }
          await _syncAndroidChatHeaderGear();
    _scheduleAndroidTopBarGearPosition(reason: 'settings');
          if (mounted) setState(() {});
        });
  }

  DateTime? _backgroundCloudUntil;
  bool get _backgroundCloudLease => mounted && !_appIsResumed && _ownsForeground &&
      _slotAlive && !_optionsPageOpen && !_handoffInProgress && _lastInjectionVerified &&
      !_rendererExitBlocksCurrentWebView && _documentQolVersion == '0.3.38' &&
      context.read<AndroidUiService>().backgroundCloudSync &&
      (_backgroundCloudUntil?.isAfter(DateTime.now()) ?? false);

  bool _backgroundCloudWrites(Map<String,dynamic> values) =>
      _backgroundCloudLease && values.isNotEmpty && values.keys.every(const {
        'qolSyncStateV1','qolSyncBackoffV1','qolSyncSettingsBaselineV1',
        'qolSyncDevicePrefsV1','qolSyncListLedgerV1',
        'autoBlockWordExceptionsV1','autoBlockTagExceptionsV1',
      }.contains);

  bool _resumingCloudSync = false;

  Future<void> _resumePendingCloudSync(InAppWebViewController controller) async {
    if (!mounted || !_foregroundBridge || !_lastInjectionVerified ||
        _optionsPageOpen || _rendererExitBlocksCurrentWebView || _resumingCloudSync ||
        _documentQolVersion != '0.3.38' || controller != _webController) return;
    final ui = context.read<AndroidUiService>();
    final ticket = ui.pendingBackgroundSync;
    if (!ui.backgroundCloudSync || ticket == null) return;
    _resumingCloudSync = true;
    final nav = _navigationSequence;
    try {
      final result = await controller.callAsyncJavaScript(functionBody:
        'return await window.__dsAndroidResumePendingCloudSync?.();')
        .timeout(const Duration(seconds:45));
      if (mounted && _foregroundBridge && controller == _webController &&
          nav == _navigationSequence && const {'completed','skipped'}.contains(result?.value)) {
        await ui.finishBackgroundSync(ticket);
        unawaited(_appLog.log('CloudSync','Pending background check: ${result?.value}'));
      }
    } catch (_) {
      // Intent survives; the normal foreground scheduler remains authoritative.
    } finally { _resumingCloudSync = false; }
  }

  Future<void> _tryBackgroundCloudSync() async {
    if (!mounted || !context.read<AndroidUiService>().backgroundCloudSync ||
        _documentQolVersion != '0.3.38' || _optionsPageOpen || !_lastInjectionVerified) return;
    final controller = _webController;
    if (controller == null) return;
    final nav = _navigationSequence;
    if (_backgroundCloudLease) return;
    final ui = context.read<AndroidUiService>();
    final ticket = DateTime.now().microsecondsSinceEpoch;
    if (!await ui.markBackgroundSync(ticket)) return;
    await Future<void>.delayed(const Duration(milliseconds:500));
    if (!mounted || _appIsResumed || nav != _navigationSequence || _webController != controller) return;
    final lease = DateTime.now().add(const Duration(seconds:25));
    _backgroundCloudUntil = lease;
    if (!_backgroundCloudLease) { _backgroundCloudUntil = null; return; }
    try {
      final result = await controller.callAsyncJavaScript(functionBody:
        'return await window.__dsAndroidRunDueBackgroundCloudSync?.();')
        .timeout(const Duration(seconds:25));
      final status = result?.value;
      if (status is String && const {'completed','partial','skipped','deferred'}.contains(status)) {
        if (status == 'completed' || status == 'skipped') await ui.finishBackgroundSync(ticket);
        unawaited(_appLog.log('CloudSync','Background window: $status'));
      }
    } catch (_) {
      unawaited(_appLog.log('CloudSync','Background window interrupted; normal catch-up retained'));
    } finally { if (_backgroundCloudUntil == lease) _backgroundCloudUntil = null; }
  }

  bool _draftCaptureBusy = false;
  String? _pendingDraftCapture;
  static const _draftChannel = MethodChannel('uk.drache.spicychatqol/app_info');

  Future<String?> _draftScope(InAppWebViewController controller) async {
    try {
      final observed = await controller.callAsyncJavaScript(functionBody:
        'const a=await window.DragonScriptQoL?.readObservedAccountScope?.();return a?.importedScope||a?.scope||null;')
        .timeout(const Duration(seconds: 2));
      final scope = observed?.value;
      return scope is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(scope) ? scope : null;
    } catch (_) { return null; }
  }

  Future<void> _installNativeDraftObserver(InAppWebViewController controller) async {
    if (!mounted || !_foregroundBridge || !_lastInjectionVerified ||
        !context.read<AndroidUiService>().persistChatDrafts) return;
    try {
      await controller.evaluateJavascript(source: r'''(() => {
        if(window.__dsNativeDraftObserverV1) return;
        window.__dsNativeDraftObserverV1=true;
        let timer;
        const selector='textarea[placeholder="Message..."],textarea[maxlength="10000"]';
        const valid=el=>el?.matches?.(selector)&&el.isConnected&&el.getClientRects().length&&
          el.getAttribute('aria-hidden')!=='true'&&el.getAttribute('data-testid')!=='MarkdownTextarea-AutosizeMeasure'&&
          !el.closest('[id^="message-"],#ds-qol-panel,#ds-chat-export-modal');
        const touched=new Set();
        const routeKey=()=>{const u=new URL(location.href);u.hash='';return u.href;};
        window.__dsNativeDraftWasEdited=()=>touched.has(routeKey());
        const remember=()=>{if(touched.size>=64)touched.clear();touched.add(routeKey());};
        const capture=route=>window.flutter_inappwebview?.callHandler('androidDraftInput',route).catch(()=>{});
        document.addEventListener('click',e=>{
          if(!e.isTrusted||!e.target?.closest?.('button[aria-label="send-message"]'))return;
          const rows=[...document.querySelectorAll(selector)].filter(valid);
          if(rows.length!==1||!rows[0].value)return;
          remember();
          clearTimeout(timer);
          const route=location.href;
          // The native send action must actually empty the composer; a click
          // alone is not evidence. Failed/ambiguous UI transitions retain data.
          setTimeout(()=>{
            const live=[...document.querySelectorAll(selector)].filter(valid);
            if(location.href===route&&live.length===1&&!live[0].value)capture(route);
          },350);
        },true);
        document.addEventListener('input', e => {
          if(!e.isTrusted||!valid(e.target))return;
          remember();
          const el=e.target, route=location.href;
          clearTimeout(timer);
          timer=setTimeout(()=>{
            if(location.href!==route||!el.isConnected)return;
            capture(route);
          },300);
        },true);
      })()''').timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  Future<void> _captureDurableDraft(InAppWebViewController controller, String requested) async {
    if (!mounted || !_foregroundBridge || !_lastInjectionVerified ||
        !context.read<AndroidUiService>().persistChatDrafts) return;
    final route = AndroidTabsService.normalizedRoute(requested);
    if (!AndroidTabsService.isResolvedChat(route) || route != AndroidTabsService.normalizedRoute(_lastKnownUrl)) return;
    if (_draftCaptureBusy) { _pendingDraftCapture = route; return; }
    final nav = _navigationSequence, spa = _spaRouteSequence;
    bool current() => mounted && _foregroundBridge && _lastInjectionVerified &&
        !_rendererExitBlocksCurrentWebView && controller == _webController &&
        nav == _navigationSequence && spa == _spaRouteSequence &&
        context.read<AndroidUiService>().persistChatDrafts;
    _draftCaptureBusy = true;
    try {
      final scope = await _draftScope(controller);
      if (!current() || scope == null) return;
      final text = await controller.evaluateJavascript(source: '''(() => {
        const u=new URL(location.href);u.hash='';
        if(u.href!==new URL(${jsonEncode(route)}).href)return null;
        const rows=[...document.querySelectorAll('textarea[placeholder="Message..."],textarea[maxlength="10000"]')]
          .filter(e=>e.isConnected&&e.getClientRects().length&&e.getAttribute('aria-hidden')!=='true'&&
            e.getAttribute('data-testid')!=='MarkdownTextarea-AutosizeMeasure'&&!e.closest('[id^="message-"],#ds-qol-panel,#ds-chat-export-modal'));
        return rows.length===1&&rows[0].value.length<=10000?rows[0].value:null;
      })()''').timeout(const Duration(seconds:2));
      if (!current() || text is! String || await _draftScope(controller) != scope || !current()) return;
      await _draftChannel.invokeMethod<dynamic>('chatDraftVault', {
        'action':text.isEmpty?'suppress':'write','scope':scope,'route':route,'text':text,
      });
    } catch (_) { /* Never expose draft content to diagnostics. */ }
    finally {
      _draftCaptureBusy = false;
      final pending = _pendingDraftCapture;
      _pendingDraftCapture = null;
      if (pending != null && current()) unawaited(_captureDurableDraft(controller, pending));
    }
  }

  String? _automaticDraftAttempt;
  Future<void> _prepareDraftRestoration(InAppWebViewController controller) async {
    await _installNativeDraftObserver(controller);
    if (!mounted || !_foregroundBridge || !_lastInjectionVerified ||
        _optionsPageOpen || controller != _webController ||
        !context.read<AndroidUiService>().autoRestoreChatDrafts ||
        !AndroidTabsService.isResolvedChat(_lastKnownUrl)) return;
    final key = '$_navigationSequence|$_spaRouteSequence';
    if (_automaticDraftAttempt == key) return;
    _automaticDraftAttempt = key;
    // Bounded settling period for the site's composer; no polling/reloads.
    await Future<void>.delayed(const Duration(milliseconds:900));
    if (!mounted || !_foregroundBridge || controller != _webController ||
        key != '$_navigationSequence|$_spaRouteSequence' ||
        !context.read<AndroidUiService>().autoRestoreChatDrafts) return;
    await _restoreAndroidTabDraft(automatic: true);
  }

  Future<void> _forgetDurableDraft() async {
    if (!mounted || !_foregroundBridge || !_lastInjectionVerified ||
        !context.read<AndroidUiService>().persistChatDrafts) return;
    final controller = _webController;
    final route = AndroidTabsService.normalizedRoute(_lastKnownUrl);
    if (controller == null || !AndroidTabsService.isResolvedChat(route)) return;
    final nav = _navigationSequence, spa = _spaRouteSequence;
    bool current() => mounted && _foregroundBridge && _lastInjectionVerified &&
        controller == _webController && nav == _navigationSequence && spa == _spaRouteSequence;
    final scope = await _draftScope(controller);
    if (!current() || scope == null) return;
    final confirmed = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Forget saved draft?'),
      content: const Text('Only the encrypted backup for this verified conversation will be deleted. Current composer text is unchanged.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Forget')),
      ],
    ));
    if (confirmed != true || !current() || await _draftScope(controller) != scope || !current()) return;
    try {
      final result = await _draftChannel.invokeMapMethod<String,dynamic>('chatDraftVault',
        {'action':'clear','scope':scope,'route':route});
      if (current()) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(result?['ok'] == true ? 'Saved draft forgotten.' : 'Draft removal unconfirmed.')));
    } catch (_) { /* No private data in logs. */ }
  }

  Future<void> _restoreAndroidTabDraft({bool automatic = false}) async {
    if (!mounted || !_ownsForeground || _switchingAndroidTab) return;
    final tabs = context.read<AndroidTabsService>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final controller = _webController;
    final tab = tabs.activeTab;
    final target = automatic ? _lastKnownUrl : (tabs.enabled ? tab?.url : _lastKnownUrl);
    if (controller == null || target == null || !AndroidTabsService.isResolvedChat(target)) return;
    if (automatic && (!_foregroundBridge || !_lastInjectionVerified || _optionsPageOpen)) return;
    final route = AndroidTabsService.normalizedRoute(target);
    final durable = context.read<AndroidUiService>().persistChatDrafts;
    if (automatic && !durable) return;
    String? draft = durable ? null : _androidTabDrafts[route];
    final nav = _navigationSequence, spa = _spaRouteSequence;
    bool current() => mounted && _ownsForeground && !_switchingAndroidTab && (!tabs.enabled || tabs.activeTabId == tab?.id) &&
        controller == _webController && nav == _navigationSequence && spa == _spaRouteSequence &&
        (!automatic || (_foregroundBridge && !_optionsPageOpen && context.read<AndroidUiService>().autoRestoreChatDrafts));
    bool restored = false;
    try {
      final actual = await controller.getUrl().timeout(const Duration(seconds: 2));
      if (!current() || actual == null || AndroidTabsService.normalizedRoute(actual.toString()) != route) return;
      if (durable) {
        final scope = await _draftScope(controller);
        if (!current() || scope == null) return;
        final reply = await _draftChannel.invokeMapMethod<String,dynamic>('chatDraftVault',
          {'action':'read','scope':scope,'route':route});
        if (!current() || reply?['ok'] != true || await _draftScope(controller) != scope || !current()) return;
        if (automatic && reply?['automaticAllowed'] != true) return;
        draft = reply?['text'] is String ? reply!['text'] as String : null;
      }
      if (draft == null || draft.isEmpty) {
        if (!automatic && current() && messenger != null && messenger.mounted) {
          messenger.showSnackBar(const SnackBar(content:Text('No saved draft for this verified conversation.')));
        }
        return;
      }
      final expected = jsonEncode(route);
      final text = jsonEncode(draft);
      final value = await controller.evaluateJavascript(source: '''(() => {
        const url = new URL(location.href); url.hash = '';
        if (url.href !== new URL($expected).href) return false;
        if ($automatic && (typeof window.__dsNativeDraftWasEdited!=='function'||window.__dsNativeDraftWasEdited())) return false;
        const composers = [...document.querySelectorAll('textarea[placeholder="Message..."],textarea[maxlength="10000"]')]
          .filter(el => el.isConnected && el.getClientRects().length && el.getAttribute('aria-hidden') !== 'true' &&
            el.getAttribute('data-testid') !== 'MarkdownTextarea-AutosizeMeasure' &&
            !el.closest('[id^="message-"],#ds-qol-panel,#ds-chat-export-modal'));
        if (composers.length !== 1) return false;
        const el = composers[0];
        if (el.value || el.disabled || el.readOnly || (el.maxLength > 0 && $text.length > el.maxLength)) return false;
        const setter = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')?.set;
        if (!setter) return false;
        setter.call(el, $text);
        el.dispatchEvent(new Event('input', {bubbles:true}));
        return el.value === $text;
      })()''').timeout(const Duration(seconds: 2));
      if (!current()) return;
      restored = value == true;
      // Keep the backup until the next successful capture; React may rerender.
    } catch (_) {
      // Never log draft content or automatically retry a write.
    }
    if ((!automatic || restored) && current() && messenger != null && messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(restored
          ? 'Draft restored. Review it before sending.'
          : 'Draft kept. Open its exact chat with an empty composer and retry.')));
    }
  }

  void _showAndroidTabs() {
    if (!_ownsForeground) return;
    if (_switchingAndroidTab) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
        content: Text('Tab switch in progress.'),
      ));
      return;
    }
    final tabsService = Provider.of<AndroidTabsService>(
      context,
      listen: false,
    );
    if (!tabsService.enabled) return;

    final tabSettings = context.read<SettingsService>();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF1A1A2E),
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) {
        return Consumer<AndroidTabsService>(
          builder: (context, tabs, _) {
            final entries = tabs.tabs;
            return SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.78,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Android Chat Tabs',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Text(
                            '${tabs.chatTabCount}/${tabs.maxChatTabs}',
                            style: const TextStyle(color: Colors.white54),
                          ),
                        ],
                      ),
                    ),
                    ListTile(
                      leading: const Icon(
                        Icons.add_circle_outline,
                        color: Colors.deepPurpleAccent,
                      ),
                      title: const Text(
                        'Browse for another chat',
                        style: TextStyle(color: Colors.white),
                      ),
                      subtitle: const Text(
                        'Returns to Home. Opening a chat creates or activates '
                        'its Android tab.',
                      ),
                      onTap: () {
                        final home = tabs.tabById(AndroidTabsService.homeId);
                        Navigator.pop(sheetContext);
                        if (home != null) {
                          _switchToAndroidTab(home);
                        }
                      },
                    ),
                    const Divider(height: 1),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: entries.length,
                        itemBuilder: (context, index) {
                          final tab = entries[index];
                          final active = tab.id == tabs.activeTabId;
                          final uri = Uri.tryParse(tab.url);
                          final subtitle = tab.isHome
                              ? ((uri?.path.isNotEmpty ?? false)
                                  ? uri!.path
                                  : '/')
                              : (uri?.path ?? tab.url);

                          return ListTile(
                            selected: active,
                            leading: Icon(
                              tab.isHome
                                  ? Icons.home_outlined
                                  : tab.pinned ? Icons.push_pin : Icons.chat_bubble_outline,
                              color: active
                                  ? Colors.deepPurpleAccent
                                  : Colors.white70,
                            ),
                            title: Text(
                              tab.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight:
                                    active ? FontWeight.w700 : FontWeight.w400,
                              ),
                            ),
                            subtitle: Text(
                              '${widget._host?.label(tab.id) ?? (active ? "Active" : "Sleeping")}${tabs.isProtected(tab) ? " · Protected" : ""} · $subtitle',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: tab.isHome
                                ? (active
                                    ? const Icon(
                                        Icons.check,
                                        color: Colors.deepPurpleAccent,
                                      )
                                    : null)
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      PopupMenuButton<String>(
                                        tooltip: 'Tab actions',
                                        onSelected: (action) {
                                          if (_switchingAndroidTab) return;
                                          if (action == 'pin') tabs.togglePin(tab.id);
                                          if (action == 'up') tabs.moveTab(tab.id, -1);
                                          if (action == 'down') tabs.moveTab(tab.id, 1);
                                          if (action == 'sleep') {
                                            widget._host?.sleep(tab.id);
                                            Navigator.pop(sheetContext);
                                          }
                                        },
                                        itemBuilder: (_) => [
                                          PopupMenuItem(value: 'pin', child: Text(tab.pinned ? 'Unpin' : 'Pin')),
                                          const PopupMenuItem(value: 'up', child: Text('Move up')),
                                          const PopupMenuItem(value: 'down', child: Text('Move down')),
                                          if (widget._host?.canSleep(tab.id) == true)
                                            const PopupMenuItem(value: 'sleep', child: Text('Sleep tab (may interrupt work)')),
                                        ],
                                      ),
                                      IconButton(
                                    tooltip: 'Close tab',
                                    icon: const Icon(Icons.close),
                                    onPressed: () async {
                                      if (_switchingAndroidTab) return;
                                      final wasActive = tabs.activeTabId == tab.id;
                                      if (wasActive) {
                                        try {
                                          await _saveActiveAndroidTabState(allowDuringSwitch: true)
                                              .timeout(const Duration(seconds: 4));
                                        } catch (_) {
                                          return;
                                        }
                                        if (!mounted || !sheetContext.mounted || _switchingAndroidTab ||
                                            tabs.activeTabId != tab.id) {
                                          return;
                                        }
                                      }
                                      if (wasActive && (AndroidPrivateStorage.instance.androidStreamBusy || _nativeSaveBusy)) return;
                                      if (wasActive && widget._host?.retainedEnabled == true) {
                                        final prepared = await _prepareLiveHandoff(tabSettings);
                                        if (!prepared || !mounted || !sheetContext.mounted || !_ownsForeground ||
                                            tabs.activeTabId != tab.id) {
                                          _handoffInProgress = false;
                                          unawaited(_publishLiveLifecycle());
                                          return;
                                        }
                                      }
                                      final next = tabs.closeTab(tab.id);

                                      if (wasActive && next != null && sheetContext.mounted) {
                                        Navigator.pop(sheetContext);
                                        _switchToAndroidTab(
                                          next,
                                          alreadyActivated: true,
                                        );
                                      }
                                    },
                                      ),
                                    ],
                                  ),
                            onTap: () {
                              Navigator.pop(sheetContext);
                              _switchToAndroidTab(tab);
                            },
                          );
                        },
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.filter_1_outlined),
                      title: const Text('Close other chat tabs'),
                      subtitle: const Text('Home, pinned and protected chats are kept'),
                      onTap: () {
                        tabs.closeOtherChatTabs(tabs.activeTabId);
                      },
                    ),
                    if (_androidTabDrafts.containsKey(AndroidTabsService.normalizedRoute(tabs.activeTab?.url ?? '')))
                      ListTile(
                        leading: const Icon(Icons.edit_note),
                        title: const Text('Restore saved draft'),
                        subtitle: const Text('Session only; never overwrites current text'),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          unawaited(_restoreAndroidTabDraft());
                        },
                      ),
                    if (tabs.recentlyClosed.isNotEmpty)
                      ListTile(
                        leading: const Icon(Icons.undo),
                        title: const Text('Reopen last closed chat'),
                        subtitle: Text(tabs.recentlyClosed.first.title,
                            maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: () {
                          if (_switchingAndroidTab) return;
                          final restored = tabs.reopenLastClosed();
                          Navigator.pop(sheetContext);
                          if (restored != null) _switchToAndroidTab(restored);
                        },
                      ),
                    ListTile(
                      leading: const Icon(Icons.settings_outlined),
                      title: const Text('Android tab settings'),
                      onTap: () {
                        Navigator.pop(sheetContext);
                        _openAndroidSettingsPage();
                      },
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openAndroidCommandPalette() async {
    final controller = _webController;
    if (controller == null || !mounted) return;

    try {
      // DS_ANDROID_V291_COMMAND_PALETTE_JS: raw string must contain valid JS.
      final rawResult = await controller.evaluateJavascript(
        source: r'''(async () => {
          const visiblePalette = () => !!document.querySelector(
            '#ds-command-palette:not([hidden]), ' +
            '.ds-command-palette:not([hidden]), ' +
            '[data-ds-command-palette]:not([hidden]), ' +
            '[role="dialog"][data-ds-palette-open="1"]'
          );

          if (visiblePalette()) {
            return JSON.stringify({ ok: true, via: "already-open" });
          }

          const DS = window.DragonScriptQoL;
          const directAttempts = [
            ["DS.openCommandPalette", () => DS?.openCommandPalette?.()],
            ["DS.showCommandPalette", () => DS?.showCommandPalette?.()],
            ["DS.commandPalette.open", () => DS?.commandPalette?.open?.()],
            ["DS.commandPalette.show", () => DS?.commandPalette?.show?.()]
          ];

          for (const [name, fn] of directAttempts) {
            try {
              if (typeof fn !== "function") continue;
              const result = fn();
              if (result && typeof result.then === "function") await result;
              await new Promise(resolve => setTimeout(resolve, 30));
              if (visiblePalette()) return JSON.stringify({ ok: true, via: name });
            } catch {}
          }

          const shortcuts = [
            { key: "k", code: "KeyK", ctrlKey: true, metaKey: false, shiftKey: false, altKey: false },
            { key: "k", code: "KeyK", ctrlKey: true, metaKey: false, shiftKey: true, altKey: false },
            { key: "k", code: "KeyK", ctrlKey: false, metaKey: false, shiftKey: false, altKey: true },
            { key: "k", code: "KeyK", ctrlKey: false, metaKey: true, shiftKey: false, altKey: false },
            { key: "k", code: "KeyK", ctrlKey: false, metaKey: true, shiftKey: true, altKey: false }
          ];

          for (const init of shortcuts) {
            try {
              document.dispatchEvent(new KeyboardEvent("keydown", { ...init, bubbles: true, cancelable: true }));
              window.dispatchEvent(new KeyboardEvent("keydown", { ...init, bubbles: true, cancelable: true }));
              await new Promise(resolve => setTimeout(resolve, 45));
              if (visiblePalette()) return JSON.stringify({ ok: true, via: "shortcut" });
            } catch {}
          }

          try {
            window.dispatchEvent(new CustomEvent("spicychat-qol:open-command-palette"));
            document.dispatchEvent(new CustomEvent("spicychat-qol:open-command-palette"));
            await new Promise(resolve => setTimeout(resolve, 50));
            if (visiblePalette()) return JSON.stringify({ ok: true, via: "custom-event" });
          } catch {}

          return JSON.stringify({ ok: false });
        })()''',
      );

      var opened = false;
      if (rawResult is String && rawResult.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawResult);
          opened = decoded is Map && decoded['ok'] == true;
        } catch (_) {}
      } else if (rawResult is Map) {
        opened = rawResult['ok'] == true;
      }

      if (!opened && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Command Palette could not be opened. Make sure it is enabled in QoL Settings.',
            ),
          ),
        );
      }
    } catch (e, stackTrace) {
      unawaited(
        _appLog.log(
          'AndroidOptions',
          'Could not open QoL Command Palette from Android',
          level: 'WARN',
          error: e,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  Future<Map<String, dynamic>?> _queryAndroidMainTab() async {
    final controller = _webController;
    if (controller == null) return null;

    try {
      // _lastKnownUrl is updated by both full navigation and SPA route
      // changes. Prefer it here so opening Diagnostics/Performance does not
      // wait for WebView.getUrl() while a large chat renderer is busy.
      var currentUrl = _lastKnownUrl;
      var parsed = Uri.tryParse(currentUrl);

      if (parsed == null || !_isSpicyChat(parsed)) {
        final current = await controller
            .getUrl()
            .timeout(const Duration(milliseconds: 650));
        if (current == null || !_isSpicyChat(current)) return null;

        currentUrl = current.toString();
        _lastKnownUrl = currentUrl;
      }

      // The title is cosmetic for the synthetic one-tab bridge. Do not call
      // WebView.getTitle() here: that can stall behind long-chat main-thread
      // work and used to make Android Options report the live page as unknown.
      var title = 'SpicyChat';
      try {
        if (!mounted) return null;
        final tabsService = Provider.of<AndroidTabsService>(
          context,
          listen: false,
        );
        final tabTitle = tabsService.activeTab?.title.trim() ?? '';
        if (tabTitle.isNotEmpty) title = tabTitle;
      } catch (_) {}

      return <String, dynamic>{
        'id': 1,
        'index': 0,
        'windowId': 1,
        'active': true,
        'highlighted': true,
        'pinned': false,
        'audible': false,
        'discarded': false,
        'autoDiscardable': true,
        'status': 'complete',
        'url': currentUrl,
        'title': title,
        'lastAccessed': DateTime.now().millisecondsSinceEpoch,
        '__spicyChatQolAndroidSynthetic': true,
      };
    } catch (e, stackTrace) {
      if (_shouldPersistDiagnostic('android-options-main-tab-query')) {
        unawaited(
          _appLog.log(
            'AndroidDiagnostics',
            'Could not describe the live SpicyChat WebView for Options',
            level: 'WARN',
            error: e,
            stackTrace: stackTrace,
          ),
        );
      }
      return null;
    }
  }

  // DS_ANDROID_DIAGNOSTIC_RELAY_V1: Android-owned, passive browser Long Task
  // counters for listing routes only. One observer per document, no DOM scan.
  Future<void> _installAndroidListingLongTaskMetrics(
    InAppWebViewController controller,
  ) async {
    try {
      await controller.evaluateJavascript(source: r'''(() => {
        if (window.__dsAndroidListingLongTaskMetrics) return;
        const rows = Object.fromEntries(["home", "favorites", "recommendations"]
          .map(name => [name, { count: 0, totalMs: 0, maxMs: 0, lastMs: 0 }]));
        const state = { supported: false, rows };
        window.__dsAndroidListingLongTaskMetrics = {
          snapshot() {
            return {
              supported: state.supported,
              scope: "visible-browser-main-thread-not-qol-causation",
              at: Date.now(),
              home: { ...rows.home },
              favorites: { ...rows.favorites },
              recommendations: { ...rows.recommendations }
            };
          }
        };
        if (typeof PerformanceObserver !== "function" ||
            !PerformanceObserver.supportedEntryTypes?.includes?.("longtask")) return;
        function routeType() {
          const path = String(location.pathname || "/")
            .replace(/^\/[a-z]{2}(?=\/|$)/i, "") || "/";
          if (path === "/") return "home";
          if (path === "/favorite-bots" || path.startsWith("/favorite-bots/"))
            return "favorites";
          if (path === "/recommended-bots" || path.startsWith("/recommended-bots/"))
            return "recommendations";
          return "";
        }
        try {
          const observer = new PerformanceObserver(list => {
            if (document.visibilityState !== "visible") return;
            const kind = routeType();
            if (!kind) return;
            const row = rows[kind];
            for (const entry of list.getEntries()) {
              const ms = Number(entry.duration || 0);
              if (!Number.isFinite(ms) || ms < 50) continue;
              row.count = Math.min(2147483647, row.count + 1);
              row.totalMs = Math.round(Math.min(2147483647, row.totalMs + ms));
              row.maxMs = Math.max(row.maxMs, Math.round(ms));
              row.lastMs = Math.round(ms);
            }
          });
          observer.observe({ type: "longtask" });
          state.supported = true;
        } catch (_) { /* Unsupported WebView; no fatal effect. */ }
      })()''');
    } catch (_) {
      // Measurements are optional. A diagnostic feature cannot stop QoL.
    }
  }

  // DS_ANDROID_DIAGNOSTIC_RELAY_V1: resolve diagnostic Promises through the
  // WebView plugin's asynchronous API instead of evaluateJavascript. Keep
  // failures categorical and never place user content or error stacks in UI.
  Future<dynamic> _sendAndroidDiagnosticMessage(
    InAppWebViewController controller,
    String expectedToken,
    String encodedMessage,
    String type,
  ) async {
    final expectedWebView = _webViewKey;
    try {
      final result = await controller.callAsyncJavaScript(
        functionBody: '''  const expectedToken = __EXPECTED_TOKEN__;
  const message = __ENCODED_MESSAGE__;
  if (window.__spicyChatQolAndroidDocumentToken !== expectedToken) {
    return { ok: false, error: "document-stale" };
  }
  const dispatch = window.__dsAndroidDispatchRuntimeMessage;
  if (typeof dispatch !== "function") {
    return { ok: false, error: "runtime-dispatch-unavailable" };
  }
  const sender = {
    id: "spicychat-qol-android",
    url: location.href,
    tab: { id: 1, index: 0, windowId: 1, active: true, pinned: false,
      discarded: false, status: "complete", url: location.href,
      title: document.title || "SpicyChat", __spicyChatQolAndroidSynthetic: true }
  };
  try {
    const response = await dispatch(message, sender);
    if (window.__spicyChatQolAndroidDocumentToken !== expectedToken) {
      return { ok: false, error: "document-stale" };
    }
    if (response == null) {
      return { ok: false, error: "diagnostic-handler-no-response" };
    }
    if (response?.ok === false) {
      return { ok: false, error: "diagnostic-handler-failed" };
    }
    if (message?.type === "DS_GET_PAGE_DIAGNOSTICS" &&
        response?.ok === true && typeof response === "object") {
      const summary = window.__dsAndroidListingLongTaskMetrics?.snapshot?.();
      if (summary) response.androidRouteLongTasks = summary;
    }
    return { ok: true, response };
  } catch (_) {
    return { ok: false, error: "diagnostic-dispatch-exception" };
  }
'''.replaceAll('__EXPECTED_TOKEN__', jsonEncode(expectedToken))
          .replaceAll('__ENCODED_MESSAGE__', encodedMessage),
      ).timeout(type == 'DS_GET_PAGE_DIAGNOSTICS_LIGHT'
          ? const Duration(milliseconds: 3200)
          : const Duration(milliseconds: 6500));

      if (!mounted || _webViewKey != expectedWebView ||
          _rendererExitBlocksCurrentWebView ||
          _lastInjectedDocumentToken != expectedToken) {
        _nativeBridgeStale++;
        return <String, dynamic>{'ok': false, 'error': 'webview-stale'};
      }
      if (result == null) {
        return <String, dynamic>{'ok': false, 'error': 'async-result-missing'};
      }
      if (result.error != null) {
        return <String, dynamic>{'ok': false, 'error': 'async-javascript-error'};
      }
      dynamic decoded = result.value;
      for (var i = 0; i < 2 && decoded is String; i++) {
        try {
          decoded = jsonDecode(decoded);
        } catch (_) {
          break;
        }
      }
      if (decoded is! Map) {
        return <String, dynamic>{'ok': false, 'error': 'async-result-invalid'};
      }
      if (decoded['ok'] != true) {
        final error = (decoded['error'] ?? '').toString();
        const allowed = <String>{
          'document-stale', 'runtime-dispatch-unavailable',
          'diagnostic-handler-no-response', 'diagnostic-handler-failed',
          'diagnostic-dispatch-exception'
        };
        if (error == 'document-stale') _nativeBridgeStale++;
        return <String, dynamic>{
          'ok': false,
          'error': allowed.contains(error) ? error : 'diagnostic-dispatch-failed',
        };
      }
      final response = decoded['response'];
      if (response is! Map || response['ok'] != true) {
        return <String, dynamic>{'ok': false, 'error': 'diagnostic-response-invalid'};
      }
      if (type == 'DS_GET_PAGE_DIAGNOSTICS') {
        final summary = response['androidRouteLongTasks'];
        if (summary is Map) {
          String display(String route) {
            final row = summary[route];
            if (row is! Map) return '$route=unavailable';
            return '$route=${row['count'] ?? 0} tasks, '
                'max=${row['maxMs'] ?? 0}ms, sum=${row['totalMs'] ?? 0}ms';
          }
          unawaited(_appLog.log('AndroidDiagnostics',
              'Visible browser Long Tasks (not QoL attribution): '
              '${display('home')}; ${display('favorites')}; '
              '${display('recommendations')}; '
              'supported=${summary['supported'] == true}'));
        }
      }
      return response;
    } on TimeoutException {
      _nativeBridgeTimeouts++;
      return <String, dynamic>{'ok': false, 'error': 'diagnostic-bridge-timeout'};
    } catch (_) {
      return <String, dynamic>{'ok': false, 'error': 'diagnostic-native-exception'};
    }
  }

  Future<dynamic> _sendAndroidMainTabMessage(dynamic message) async {
    final controller = _webController;
    final diagnosticType = message is Map
        ? (message['type'] ?? '').toString() : '';
    if (diagnosticType == 'DS_GET_SPICYCHAT_TAB_SUMMARY') {
      // Native inventory is independent of renderer readiness. Never query
      // hidden pages or expose URLs, titles, drafts, or account identifiers.
      final host = widget._host;
      if (!mounted || host == null || !host._attached) {
        return <String, dynamic>{'ok': false, 'error': 'tab-inventory-unavailable'};
      }
      final total = host._tabs.enabled ? host._tabs.tabs.length : 1;
      final loaded = host._slots.where((slot) {
        final state = slot.key.currentState;
        return slot.valid && state != null && state.mounted &&
            state._webController != null && !state._rendererExitBlocksCurrentWebView;
      }).map((slot) => slot.tabId).toSet().length.clamp(0, total).toInt();
      return <String, dynamic>{'ok': true, 'summary': <String, dynamic>{
        'totalSpicyTabs': total, 'loadedNormal': loaded,
        'discardedNormal': total - loaded, 'workerTabs': 0, 'loadedWorkers': 0,
        'source': 'android-native-tab-host',
      }};
    }
    final isDiagnostic = diagnosticType == 'DS_GET_PAGE_DIAGNOSTICS' ||
        diagnosticType == 'DS_GET_PAGE_DIAGNOSTICS_LIGHT';
    if (controller == null || _rendererExitBlocksCurrentWebView) {
      return isDiagnostic ? <String, dynamic>{'ok': false,
          'error': 'webview-unavailable'} : null;
    }

    try {
      if (!await _isCurrentUrlTrusted(controller)) {
        return isDiagnostic ? <String, dynamic>{'ok': false,
            'error': 'untrusted-route'} : null;
      }
      // DS_ANDROID_V291_NATIVE_BRIDGE_EPOCH: don't report startup as a QoL
      // failure before this document has finished its one-time injection.
      final expectedToken = _lastInjectedDocumentToken;
      if (expectedToken == null || _injectionInProgressToken != null) {
        _nativeBridgeUnready++;
        return isDiagnostic ? <String, dynamic>{'ok': false,
            'error': 'injection-not-complete'} : null;
      }

      final encodedMessage = jsonEncode(message);
      if (isDiagnostic) {
        return await _sendAndroidDiagnosticMessage(
            controller, expectedToken, encodedMessage, diagnosticType);
      }
      // callAsyncJavaScript awaits a promise on the real Android WebView.
      // The ordinary legacy relay remains unchanged for unrelated messages.
      final accountAction = message is Map && (
          diagnosticType == 'DSQ_ANDROID_PRIVATE_SCOPE' ||
          diagnosticType == 'DSQ_ANDROID_VERIFY_ACCOUNT' ||
          (diagnosticType == 'DSQ_YOUR_STATS_NATIVE' &&
             const {'ready','account'}.contains(message['action'])));
      if (accountAction) {
        final nav = _navigationSequence, spa = _spaRouteSequence;
        bool current() => mounted && _slotAlive && _foregroundBridge &&
            controller == _webController && _optionsPageOpen &&
            const {'0.3.32','0.3.33','0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}.contains(_documentQolVersion) && _lastInjectionVerified &&
            (Uri.tryParse(_lastKnownUrl) != null && AndroidPrivateStorage.trusted(Uri.parse(_lastKnownUrl))) &&
            nav == _navigationSequence && spa == _spaRouteSequence &&
            expectedToken == _lastInjectedDocumentToken;
        if (!current()) return null;
        final result = await controller.callAsyncJavaScript(
          functionBody: """
            const valid=()=>window.__spicyChatQolAndroidDocumentToken===expectedToken &&
              !window.__DSQ_TAB_GATE__?.paused && window.DragonScriptQoL?.state?.settings?.enabled!==false;
            const cached=request.type==='DSQ_ANDROID_PRIVATE_SCOPE';
            if(!valid()) return cached?null:{ok:false,error:'document-unavailable'};
            if(request.action==='ready') return {ok:true,ready:
              document.documentElement?.getAttribute('data-dsq-your-stats-bridge')==='1'};
            // Options owns sync, but does not own the native login. Request only
            // the account identity from the authenticated page's MAIN reader.
            // Do not start the desktop dashboard, an idle scan, or a reload.
            if(!cached) window.DSCardTokenBridgeLoader?.ensure?.();
            if(!cached) for(let i=0;i<20&&document.documentElement?.getAttribute('data-dsq-your-stats-bridge')!=='1'&&valid();i++)
              await new Promise(r=>setTimeout(r,100));
            if(!valid()||document.documentElement?.getAttribute('data-dsq-your-stats-bridge')!=='1')
              return cached?null:{ok:false,error:'native-reader-unavailable'};
            const read=()=>new Promise(resolve=>{
              const requestId=crypto.randomUUID(), event='ds-qol-your-stats-response-v1';
              let timer;
              const finish=r=>{clearTimeout(timer);window.removeEventListener(event,on);resolve(r);};
              const on=e=>{try{
                const d=typeof e.detail==='string'?JSON.parse(e.detail):e.detail;
                if(d?.requestId!==requestId)return;
                if(!valid())return finish({ok:false,error:'document-changed'});
                if(d.ok===true&&typeof d.id==='string'&&d.id.length>0&&d.id.length<=160)
                  return finish({ok:true,id:d.id,username:String(d.username||'').slice(0,80)});
                return finish({ok:false,error:String(d.error||'native-account-unavailable').slice(0,160)});
              }catch{}};
              timer=setTimeout(()=>finish({ok:false,error:'native-reader-timeout'}),cached?750:28000);
              window.addEventListener(event,on);
              window.dispatchEvent(new CustomEvent('ds-qol-your-stats-request-v1',{detail:JSON.stringify({requestId,action:cached?'cachedAccount':'account'})}));
            });
            const result=cached?await read():navigator.locks?.request?
              await navigator.locks.request('dsq-research-export-v1',{mode:'shared',ifAvailable:true},
                lock=>lock?read():{ok:false,error:'native-research-busy'}):await read();
            return valid()?(cached?(result?.ok?result.id:null):result):null;
          """,
          arguments: {'request':message,'expectedToken':expectedToken},
        ).timeout(Duration(seconds: diagnosticType == 'DSQ_ANDROID_PRIVATE_SCOPE' ||
            message['action']=='ready' ? 4 : 33));
        return current() && await _isCurrentUrlTrusted(controller) ? result?.value : null;
      }
      final rawResultFuture = controller.evaluateJavascript(
        source: '''(async () => {
          const expectedToken = ${jsonEncode(expectedToken)};
          if (window.__spicyChatQolAndroidDocumentToken !== expectedToken) {
            return JSON.stringify({ ok: false, error: 'document-stale' });
          }
          const dispatch = window.__dsAndroidDispatchRuntimeMessage;
          if (typeof dispatch !== "function") {
            return JSON.stringify({
              ok: false,
              error: "runtime-dispatch-unavailable"
            });
          }

          const sender = {
            id: "spicychat-qol-android",
            url: location.href,
            tab: {
              id: 1,
              index: 0,
              windowId: 1,
              active: true,
              highlighted: true,
              pinned: false,
              discarded: false,
              status: "complete",
              url: location.href,
              title: document.title || "SpicyChat",
              __spicyChatQolAndroidSynthetic: true
            }
          };

          try {
            const response = await dispatch($encodedMessage, sender);
            if (window.__spicyChatQolAndroidDocumentToken !== expectedToken) {
              return JSON.stringify({ ok: false, error: 'document-stale' });
            }
            return JSON.stringify({
              ok: true,
              response: response === undefined ? null : response
            });
          } catch (error) {
            return JSON.stringify({
              ok: false,
              error: String(error?.message || error || "runtime-message-failed")
            });
          }
        })()''',
      );
      // DS_ANDROID_V072_NATIVE_DIAGNOSTIC_GUARD: never wait indefinitely
      // for an already busy renderer. A timeout ends this native request,
      // but does not reload the page or cancel an in-flight JS operation.
      final type = message is Map ? (message['type'] ?? '').toString() : '';
      final rawResult = type == 'DS_GET_PAGE_DIAGNOSTICS_LIGHT'
          ? await rawResultFuture.timeout(const Duration(milliseconds: 1500))
          : type == 'DS_GET_PAGE_DIAGNOSTICS'
              ? await rawResultFuture.timeout(const Duration(milliseconds: 4500))
              : await rawResultFuture;

      // A disposed/replaced WebView must never answer an active Options page.
      if (!mounted || _webController != controller ||
          expectedToken != _lastInjectedDocumentToken) {
        _nativeBridgeStale++;
        return null;
      }
      // Android WebView can return either JSON text or a JSON-quoted
      // string containing JSON. Decode no more than twice and never treat a
      // failed dispatch as a successful full QoL runtime response.
      dynamic decoded = rawResult;
      for (var attempt = 0; attempt < 2 && decoded is String; attempt++) {
        try {
          decoded = jsonDecode(decoded);
        } catch (_) {
          break;
        }
      }

      if (decoded is Map && decoded['ok'] == true &&
          decoded['response'] != null) {
        if (message is Map && message['type'] == 'DS_GET_PAGE_DIAGNOSTICS') {
          unawaited(_appLog.log('AndroidDiagnostics',
              'On-demand QoL runtime diagnostics answered through active WebView'));
        }
        return decoded['response'];
      }
      // A failed full snapshot is not a reason to evaluate JavaScript again.
      // Options constructs an explicitly labeled partial result instead.
      return null;
    } catch (e, stackTrace) {
      if (e is TimeoutException) {
        _nativeBridgeTimeouts++;
      }
      if (_shouldPersistDiagnostic('android-options-main-runtime-message')) {
        unawaited(
          _appLog.log(
            'AndroidDiagnostics',
            'Could not relay Options runtime message to live SpicyChat WebView',
            level: 'WARN',
            error: e,
            stackTrace: stackTrace,
          ),
        );
      }
      return null;
    }
  }

  bool _requestOpenOptionsPage() {
    if (mounted && !widget.bundleService.runtimeEnabled) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
        content: Text('QoL is disabled. Enable it in Android Settings and restart.')));
      return false;
    }
    if (!mounted || !_foregroundBridge || _optionsPageOpen) return false;
    if (!_AndroidOptionsRouteGate.tryAcquire()) {
      if (_shouldPersistDiagnostic('android-options-duplicate-open')) {
        unawaited(
          _appLog.log(
            'AndroidOptions',
            'Ignored duplicate Android Options open request',
          ),
        );
      }
      return false;
    }

    // Lock synchronously before Navigator can push anything. Repeated taps
    // during a UI/WebView stall therefore collapse into one Options route.
    _optionsPageOpen = true;
    unawaited(_openOptionsPageLocked());
    return true;
  }

  Future<bool> _pauseMainSyncForOptions(bool paused) async {
    final controller = _webController;
    final nav = _navigationSequence;
    if (controller == null || _rendererExitBlocksCurrentWebView) return true;
    if (!mounted) return false;
    final settings = context.read<SettingsService>();
    try {
      bool current() => mounted && controller == _webController &&
          nav == _navigationSequence && !_rendererExitBlocksCurrentWebView;
      final value = await controller.evaluateJavascript(source: '''(() => {
        window.__dsAndroidOptionsSyncPaused = $paused;
        window.dispatchEvent(new CustomEvent('ds-android-options-sync-v1'));
        return true;
      })()''').timeout(const Duration(seconds: 3));
      if (value != true || !current()) return false;
      if (!paused) return true;
      // Fence admissions first, then let already admitted work settle.
      final deadline = Stopwatch()..start();
      while (current() && deadline.elapsed < const Duration(seconds: 20)) {
        final busy = await controller.evaluateJavascript(
          source: 'window.__dsAndroidSyncBusy?.() === true',
        ).timeout(const Duration(seconds: 3));
        if (busy == false) {
          await settings.drainAndroidTabWrites().timeout(const Duration(seconds: 5));
          return current();
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      return false;
    } catch (_) { return false; }
  }

  Future<void> _openOptionsPageLocked() async {
    String? requestedSpicyChatUrl;
    final changes = AndroidOptionsChanges();

    try {
      await widget.bundleService.ensureOptionsAssets();
      if (!mounted) return;
      final paused = await _pauseMainSyncForOptions(true);
      if (!mounted) return;
      if (!paused || !_foregroundBridge) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
          content: Text('Options could not safely take sync ownership. Retry after current work finishes.'),
        ));
        return;
      }
      final route = MaterialPageRoute<String>(
        builder: (_) => OptionsScreen(
          storageChanges: changes,
          extensionVersion: widget.bundleService.extensionVersion,
          bundleService: widget.bundleService,
          onQueryMainTab: _queryAndroidMainTab,
          onSendMainTabMessage: _sendAndroidMainTabMessage,
        ),
      );
      requestedSpicyChatUrl = await Navigator.of(context).push<String>(route);
      // A popped route can still receive callbacks until its exit transition
      // ends. Allow those writes to finish before closing the mutation lane.
      await route.completed;
    } catch (e, stackTrace) {
      unawaited(
        _appLog.log(
          'AndroidOptions',
          'Android Options route failed to open',
          level: 'ERROR',
          error: e,
          stackTrace: stackTrace,
        ),
      );
    } finally {
      try {
        // DS_ANDROID_034_OPTIONS_REFRESH: refresh once, after writes settle.
        // Read-only Settings visits do not load the main WebView state again.
        final changed = await changes.finish();
        if (mounted && changed && !_rendererExitBlocksCurrentWebView) {
          await _pushSettingsToWebView();
        }
      } catch (e, stackTrace) {
        unawaited(
          _appLog.log(
            'AndroidOptions',
            'Could not refresh settings after Android Options closed',
            level: 'WARN',
            error: e,
            stackTrace: stackTrace,
          ),
        );
      } finally {
        _optionsPageOpen = false;
        widget.bundleService.releaseOptionsAssets();
        if (mounted) context.read<SettingsService>().releaseAndroidOptionsProjectionCache();
        await _pauseMainSyncForOptions(false);
        _AndroidOptionsRouteGate.release();
        if (mounted) _scheduleDeadRendererRecovery();
      }
    }

    if (!mounted ||
        requestedSpicyChatUrl == null ||
        requestedSpicyChatUrl.trim().isEmpty) {
      return;
    }

    if (requestedSpicyChatUrl == 'ds-action:command-palette') {
      await _openAndroidCommandPalette();
      return;
    }

    final target = WebUri(requestedSpicyChatUrl);
    if (!_isSpicyChat(target)) return;

    final controller = _webController;
    if (controller == null) return;

    unawaited(
      _appLog.log(
        'Navigation',
        'Opening SpicyChat URL from Android Options inside app: $target',
      ),
    );

    try {
      await controller.loadUrl(
        urlRequest: URLRequest(url: target),
      );
    } catch (e, stackTrace) {
      unawaited(
        _appLog.log(
          'Navigation',
          'Could not open SpicyChat URL returned by Android Options: $target',
          level: 'ERROR',
          error: e,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  Future<void> _toggleAndroidFocusMode() async {
    final controller = _webController;
    if (!mounted || controller == null) return;

    try {
      final raw = await controller.evaluateJavascript(
        source: r"""(() => {
  const DS = window.DragonScriptQoL;
  if (!DS?.toggleFocusMode || !DS?.isFocusModeActive) {
    return JSON.stringify({ ok: false, error: "focus-mode-unavailable" });
  }

  const settings = DS.state?.settings || {};
  const onChat = !!DS.isSingleChatPage?.();
  const enabled = !!settings.enabled && !!settings.enableFocusMode && onChat;

  DS.toggleFocusMode();
  window.__dsAndroidFocusSafety?.refresh?.();

  return JSON.stringify({
    ok: true,
    enabled,
    onChat,
    active: !!DS.isFocusModeActive?.()
  });
})()""",
      );

      dynamic decoded = raw;
      if (raw is String && raw.isNotEmpty) {
        try {
          decoded = jsonDecode(raw);
        } catch (_) {}
      }

      if (!mounted) return;

      if (decoded is! Map || decoded['ok'] != true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Focus Mode is not available in this QoL build.'),
          ),
        );
        return;
      }

      if (decoded['enabled'] != true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Enable Focus / Immersive Mode in QoL Options first.',
            ),
          ),
        );
        return;
      }

      final active = decoded['active'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(active ? 'Focus Mode enabled' : 'Focus Mode disabled'),
          duration: const Duration(seconds: 1),
        ),
      );
    } catch (e, stackTrace) {
      unawaited(
        _appLog.log(
          'AndroidFocusMode',
          'Could not toggle Focus / Immersive Mode from Android',
          level: 'WARN',
          error: e,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  void _registerJsHandlers(InAppWebViewController controller) {
    controller.addJavaScriptHandler(handlerName:'androidBackgroundCloudAllowed', callback:(args) async {
      final id = _liveDocumentId, epoch = _liveLifecycleEpoch;
      return _backgroundCloudLease && controller == _webController &&
          await _isCurrentUrlTrusted(controller, allowBackground:true) &&
          _backgroundCloudLease && id == _liveDocumentId && epoch == _liveLifecycleEpoch;
    });
    controller.addJavaScriptHandler(handlerName:'androidDraftInput', callback:(args) async {
      if (args.length == 1 && args.first is String && await _isCurrentUrlTrusted(controller)) {
        await _captureDurableDraft(controller,args.first as String);
      }
      return true;
    });

    final settingsService = Provider.of<SettingsService>(
      context,
      listen: false,
    );


    // DS_ANDROID_V143_LAZY_OPTIONAL_MODULES: evaluate only known, downloaded
    // modules in the same WebView world as QoL. Never expose their source to
    // the website as a file URL. Reject requests across document reloads.
    // DS_ANDROID_FLEXIBLE_OPTIONAL_V1: capability-screened optional modules.
    controller.addJavaScriptHandler(
      handlerName: 'dsLoadOptionalQolModule',
      callback: (args) async {
        if (!mounted || _webController != controller ||
            !await _isCurrentUrlTrusted(controller)) {
          return {'ok': false, 'error': 'untrusted or inactive WebView'};
        }
        if (_documentQolVersion != null && _documentQolVersion != widget.bundleService.extensionVersion) {
          return {'ok': false, 'error': 'QoL updated; reopen this tab before loading new modules'};
        }
        final relative = args.isNotEmpty ? args[0].toString() : '';
        final requestedToken = args.length > 1 ? args[1].toString() : '';
        if (requestedToken.isEmpty) {
          return {'ok': false, 'error': 'missing document token'};
        }
        try {
          final current = await controller.evaluateJavascript(
            source: 'String(window.__spicyChatQolAndroidDocumentToken || "")',
          );
          if (current?.toString() != requestedToken) {
            return {'ok': false, 'error': 'document changed'};
          }
          final source = await widget.bundleService.readAndroidOptionalModule(
            relative,
          );
          if (source == null) {
            final desktopOnly = QolUpdateService.androidUnavailableOptionalModules
                .contains(relative);
            final allowed = QolUpdateService.androidSupportedOptionalModules
                .contains(relative);
            return {'ok': false,
              'error': desktopOnly
                  ? 'This module requires desktop background/browser tabs: $relative'
                  : allowed
                      ? 'Android module asset unavailable: $relative. Check the active QoL update or APK fallback.'
                      : 'Android optional module unavailable or failed capability checks: $relative.'};
          }
          if (!mounted || _webController != controller ||
              !await _isCurrentUrlTrusted(controller)) {
            return {'ok': false, 'error': 'WebView changed'};
          }
          // The token is checked again inside the evaluated script: the page
          // might reload while Flutter is reading this optional module.
          final result = await controller.evaluateJavascript(source: '''
(() => {
  if (String(window.__spicyChatQolAndroidDocumentToken || "") !==
      ${jsonEncode(requestedToken)}) {
    return JSON.stringify({ok: false, error: "document changed"});
  }
  try {
$source
    return JSON.stringify({ok: true});
  } catch (error) {
    return JSON.stringify({ok: false,
      error: String(error?.message || error).slice(0, 240)});
  }
})()
''');
          if (result is String) {
            final decoded = jsonDecode(result);
            if (decoded is Map && decoded['ok'] == true) {
              return {'ok': true};
            }
            if (decoded is Map) {
              return {'ok': false,
                'error': (decoded['error'] ?? 'module failed').toString()};
            }
          }
          return {'ok': false, 'error': 'no module execution confirmation'};
        } catch (error) {
          return {'ok': false, 'error': error.toString()};
        }
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'dsAndroidAuthStorageChanged',
      callback: (args) async {
        if (!await _isCurrentUrlTrusted(controller, allowBackground: true)) return false;
        widget._host?.authenticationBoundary(widget._slot);
        return true;
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'dsAndroidActivityHint',
      callback: (args) async {
        final slot = widget._slot;
        final host = widget._host;
        final id = _liveDocumentId;
        final epoch = _liveLifecycleEpoch;
        if (slot == null || host == null || id == null || args.length != 1 || args.first is! Map ||
            !await _isCurrentUrlTrusted(controller, allowBackground: true) ||
            _liveDocumentId != id || epoch != _liveLifecycleEpoch) {
          return false;
        }
        final accepted = slot.work.activity(args.first as Map, instanceId: id,
            tabId: _lifecycleTabId, epoch: epoch, wall: DateTime.now().millisecondsSinceEpoch, now: host._now);
        if (accepted) host._armIdle();
        return accepted;
      },
    );

    // A short, document- and conversation-bound lease for real capture progress.
    controller.addJavaScriptHandler(
      handlerName: 'androidExportProgress',
      callback: (args) async {
        if (args.length != 5 || args[0] is! String || args[1] is! String ||
            args[2] is! String || args[3] is! String || args[4] is! String) {
          return false;
        }
        final token=args[0] as String, id=args[1] as String, phase=args[2] as String;
        final nav=_navigationSequence, spa=_spaRouteSequence;
        bool current()=>mounted&&_slotAlive&&_foregroundBridge&&controller==_webController&&
            !_rendererExitBlocksCurrentWebView&&_lastInjectionVerified&&token.isNotEmpty&&
            token==_lastInjectedDocumentToken&&const {'0.3.32','0.3.33','0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}.contains(_documentQolVersion)&&
            nav==_navigationSequence&&spa==_spaRouteSequence;
        if (!current() || !RegExp(r'^[a-fA-F0-9-]{36}$').hasMatch(id) ||
            !const {'start','touch','end'}.contains(phase) ||
            !await _isCurrentUrlTrusted(controller)) {
          return false;
        }
        final route=Uri.tryParse(_lastKnownUrl);
        if (!current() || route==null || !AndroidPrivateStorage.matchesChat(route,
            {'characterId':args[3],'conversationId':args[4]})) {
          return false;
        }
        if (phase=='end') {
          if (_exportActivityId!=id) return false;
          _exportActivityId=null; _exportActivityAt=null;
        } else {
          if (phase=='touch' && _exportActivityId!=id) return false;
          _exportActivityId=id; _exportActivityAt=DateTime.now();
          _exportActivityNav=nav; _exportActivitySpa=spa;
        }
        final host=widget._host;
        final slot=widget._slot;
        if (host!=null&&slot!=null) {
          slot.work.exportProgress(id,phase,host._now);
          host._armIdle();
        }
        return true;
      },
    );

    // Export modal notification: exact document, trusted top-level page,
    // ordered events. No polling, content inspection or clipboard payloads.
    controller.addJavaScriptHandler(
      handlerName: 'androidExportModalVisibility',
      callback: (args) async {
        if (args.length != 3 || args[0] is! String || args[1] is! int ||
            args[2] is! bool) {
          return false;
        }
        final token = args[0] as String, sequence = args[1] as int;
        final visible = args[2] as bool;
        final nav = _navigationSequence;
        if (sequence <= 0 || !await _isCurrentUrlTrusted(controller, allowBackground: true) ||
            !mounted || !_slotAlive || controller != _webController ||
            nav != _navigationSequence || token.isEmpty ||
            token != _lastInjectedDocumentToken ||
            !const {'0.3.24','0.3.25','0.3.26','0.3.27','0.3.28','0.3.29','0.3.30','0.3.31','0.3.32','0.3.33','0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}.contains(_documentQolVersion) || sequence <= _exportModalSequence ||
            (visible && !_foregroundBridge)) {
          return false;
        }
        _exportModalSequence = sequence;
        if (_exportModalVisible != visible) {
          setState(() => _exportModalVisible = visible);
        }
        return true;
      },
    );

    // Handle chrome.storage.local.get()
    controller.addJavaScriptHandler(
      handlerName: 'storageGet',
      callback: (args) async {
        final clock = Stopwatch()..start();
        final diagnostics = AndroidReadDiagnostics.instance;
        final stamp = diagnostics.start();
        final key = _webViewKey;
        final nav = _navigationSequence, epoch = _liveLifecycleEpoch;
        // SPA route changes are fine, but an ownership/document change is
        // not an authoritative read of the new foreground state.
        bool current() => mounted && _slotAlive && key == _webViewKey && nav == _navigationSequence &&
            epoch == _liveLifecycleEpoch && controller == _webController && !_rendererExitBlocksCurrentWebView;
        if (!await _isCurrentUrlTrusted(controller, allowBackground: true) || !current()) {
          diagnostics.finish(stamp, stale: true);
          return jsonEncode({'__dsAndroidStorageError': true, 'ok': false, 'error': 'document-stale'});
        }
        final trustedMs = clock.elapsedMilliseconds;
        try {
          final keys = args.isNotEmpty ? jsonDecode(args[0].toString()) : null;
          final readStart = clock.elapsedMilliseconds;
          // DS_ANDROID_STORAGE_PRESSURE_V1: avoid large decode/encode on UI.
          final initialStartupRead = const {'0.3.24','0.3.25','0.3.26','0.3.27','0.3.28','0.3.29','0.3.30','0.3.31','0.3.32','0.3.33','0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}.contains(_documentQolVersion) &&
              !_lastInjectionVerified && keys is List &&
              keys.contains('settings') &&
              keys.contains('generationMetadataDefaultsMigrationV01841');
          final result = await (() async {
            try {
              return await settingsService.storageGetJson(keys, isCurrent: current);
            } on AndroidReadCanceled catch (e) {
              // One extra native admission retry per injected document. QoL
              // owns the longer retry schedule; do not retry writes or restore.
              if (!initialStartupRead || e.reason != 'projection-busy' ||
                  _startupNativeAdmissionRetries != 0 || !current() ||
                  !_foregroundBridge || _lastInjectionVerified) {
                rethrow;
              }
              _startupNativeAdmissionRetries++;
              await Future<void>.delayed(const Duration(milliseconds: 150));
              if (!current() || !_foregroundBridge) {
                throw const AndroidReadCanceled('document-stale');
              }
              return await settingsService.storageGetJson(keys, isCurrent: current);
            }
          })();
          final response = result.response;
          final total = clock.elapsedMilliseconds;
          final stale = !current();
          final sample = diagnostics.finish(stamp, stale: stale);
          if (!sample.eligible || (total >= 100 && _shouldPersistDiagnostic('native-storage-get',
              cooldown: const Duration(seconds: 15)))) {
            unawaited(_appLog.log('NativeStorage', 'main read total=${total}ms '
                'trust=${trustedMs}ms decodeKeys=${readStart - trustedMs}ms '
                'projection=${total - readStart}ms mutationWaitMs=${result.mutationWaitMs} snapshotMs=${result.snapshotMs} '
                'queueMs=${result.queueMs} workerElapsedMs=${result.workerMs} '
                'dispatchWaitMs=${result.dispatchMs} sharedProjection=${result.sharedProjection} ${sample.fields} '
                'keys=${result.keyCount} chars=${response.length}'));
          }
          return stale ? jsonEncode({'__dsAndroidStorageError': true, 'ok': false, 'error': 'document-stale'}) : response;
        } on AndroidReadCanceled catch (e) {
          final sample = diagnostics.finish(stamp, canceled: true);
          unawaited(_appLog.log('NativeStorage', 'main read canceled reason=${e.reason} ${sample.fields}'));
          return jsonEncode({'__dsAndroidStorageError': true, 'ok': false, 'error': e.reason});
        } catch (e) {
          diagnostics.finish(stamp, canceled: true);
          debugPrint('[Bridge] storageGet error: $e');
          return jsonEncode({'__dsAndroidStorageError': true, 'ok': false, 'error': 'storage-read-failed'});
        }
      },
    );

    // DS_ANDROID_V061_KEYLIST: getKeys() returns names only, not stored values.
    controller.addJavaScriptHandler(
      handlerName: 'storageGetKeys',
      callback: (args) async {
        if (!await _isCurrentUrlTrusted(controller, allowBackground: true)) return {'__dsAndroidStorageError': true, 'error': 'document-stale'};
        try {
          return await settingsService.storageGetKeys();
        } catch (e) {
          debugPrint('[Bridge] storageGetKeys error: $e');
          return {'__dsAndroidStorageError': true, 'error': 'storage-read-failed'};
        }
      },
    );

    // Handle chrome.storage.local.set()
    controller.addJavaScriptHandler(
      handlerName: 'storageSet',
      callback: (args) async {
        if (!await _isCurrentUrlTrusted(controller,allowBackground:true)) return {'ok': false, 'error': 'document-stale'};
        try {
          final obj = jsonDecode(args[0].toString()) as Map<String, dynamic>;
          if (!_foregroundBridge && !_backgroundCloudWrites(obj)) return {'ok':false,'error':'foreground-tab-required'};
          await settingsService.storageSet(obj);
          return {'ok': true};
        } catch (e) {
          debugPrint('[Bridge] storageSet error: $e');
          return {'ok': false, 'error': 'storage-write-failed'};
        }
      },
    );

    // DS_ANDROID_STORAGE_FASTPATH_V060: one WebView/native call performs the
    // storage write and returns a verified onChanged delta. The existing
    // storageSet handler stays for Android Settings and older bridge callers.
    controller.addJavaScriptHandler(
      handlerName: 'storageSetWithChanges',
      callback: (args) async {
        if (!await _isCurrentUrlTrusted(controller,allowBackground:true)) {
          return jsonEncode({'ok': false, 'error': 'document-stale'});
        }
        try {
          final obj = jsonDecode(args[0].toString()) as Map<String, dynamic>;
          if (!_foregroundBridge && !_backgroundCloudWrites(obj)) return jsonEncode({'ok':false,'error':'foreground-tab-required'});
          final changes = await settingsService.storageSetWithChanges(obj);
          return jsonEncode({'ok': true, 'changes': changes});
        } catch (e) {
          debugPrint('[Bridge] storageSetWithChanges error: $e');
          return jsonEncode({'ok': false});
        }
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'androidStorageChangesSince',
      callback: (args) async {
        final id = _liveDocumentId;
        final epoch = _liveLifecycleEpoch;
        bool current() => mounted && _slotAlive && _foregroundBridge &&
            controller == _webController && id == _liveDocumentId && epoch == _liveLifecycleEpoch;
        try {
          if (!await _isCurrentUrlTrusted(controller) || !current()) return {'ok': false};
          final since = args.isNotEmpty && args.first is num ? (args.first as num).toInt() : null;
          final result = await settingsService.androidStorageChangesSince(since);
          return current() ? result : {'ok': false};
        } catch (_) { return {'ok': false}; }
      },
    );
    controller.addJavaScriptHandler(
      handlerName: 'androidCompareCloudStorage',
      callback: (args) async {
        final id = _liveDocumentId;
        final epoch = _liveLifecycleEpoch;
        final nav = _navigationSequence;
        final spa = _spaRouteSequence;
        bool current() => mounted && _slotAlive && (_foregroundBridge || _backgroundCloudLease) && !_optionsPageOpen &&
            controller == _webController && id == _liveDocumentId && epoch == _liveLifecycleEpoch && nav == _navigationSequence && spa == _spaRouteSequence;
        try {
          if (!await _isCurrentUrlTrusted(controller,allowBackground:true) || !current() || args.length != 2) return {'ok': false};
          final expected = jsonDecode(args[0].toString()) as Map<String, dynamic>;
          final payload = jsonDecode(args[1].toString()) as Map<String, dynamic>;
          final changes = await settingsService.androidCompareCloudStorage(expected, payload, isCurrent: current);
          return {'ok': true, 'changes': changes};
        } catch (error) {
          final message = error is StateError ? error.message : '';
          final code = message == 'Cloud list changed; retry from authoritative storage'
              ? 'cloud-storage-conflict'
              : message.startsWith('Large saved-list shrink quarantined')
                  ? 'cloud-list-quarantined'
                  : 'cloud-list-write-unconfirmed';
          return {'ok': false, 'error': code};
        }
      },
    );

    // Handle chrome.storage.local.remove()
    controller.addJavaScriptHandler(
      handlerName: 'storageRemove',
      callback: (args) async {
        if (!await _isCurrentUrlTrusted(controller) || !_foregroundBridge) return {'ok': false, 'error': 'foreground-tab-required'};
        try {
          final rawKeys = args.isNotEmpty ? args[0].toString() : '[]';
          await settingsService.storageRemove(jsonDecode(rawKeys));
          return {'ok': true};
        } catch (e) {
          debugPrint('[Bridge] storageRemove error: $e');
          return {'ok': false};
        }
      },
    );

    // Handle chrome.storage.local.getBytesInUse()
    controller.addJavaScriptHandler(
      handlerName: 'storageGetBytesInUse',
      callback: (args) async {
        if (!await _isCurrentUrlTrusted(controller, allowBackground: true)) return {'__dsAndroidStorageError': true, 'error': 'document-stale'};
        try {
          final rawKeys = args.isNotEmpty ? args[0].toString() : 'null';
          return await settingsService.storageGetBytesInUse(
            jsonDecode(rawKeys),
          );
        } catch (e) {
          debugPrint('[Bridge] storageGetBytesInUse error: $e');
          return {'__dsAndroidStorageError': true, 'error': 'storage-read-failed'};
        }
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'storageClear',
      callback: (args) async {
        if (!await _isCurrentUrlTrusted(controller) || !_foregroundBridge) return {'ok': false, 'error': 'foreground-tab-required'};
        try {
          await settingsService.storageClear();
          return {'ok': true};
        } catch (e) {
          debugPrint('[Bridge] storageClear error: $e');
          return {'ok': false};
        }
      },
    );

    controller.addJavaScriptHandler(
      handlerName: 'androidPrivateSyncVault',
      callback: (args) async {
        final token = args.length > 1 ? args[1].toString() : '';
        final nav = _navigationSequence, spa = _spaRouteSequence;
        bool current() => mounted && _foregroundBridge && !_optionsPageOpen &&
            _webController == controller && !_rendererExitBlocksCurrentWebView &&
            _lastInjectionVerified && token.isNotEmpty && token == _lastInjectedDocumentToken &&
            nav == _navigationSequence && spa == _spaRouteSequence && const {'0.3.32','0.3.33','0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}.contains(_documentQolVersion) &&
            Uri.tryParse(_lastKnownUrl) != null && AndroidPrivateStorage.trusted(Uri.parse(_lastKnownUrl));
        if (!current() || !await _isCurrentUrlTrusted(controller)) return {'ok':false};
        try {
          final observed = await controller.callAsyncJavaScript(functionBody:
            'return await window.DragonScriptQoL?.readPersonaHistoryAccount?.({cachedOnly:true});')
            .timeout(const Duration(seconds:4));
          final account = observed?.value;
          return await AndroidPrivateSyncVault.request(args.first, settingsService, account is String ? account : null, current);
        } catch (_) { return {'ok':false}; }
      },
    );

    // Handle chrome.runtime.sendMessage()
    controller.addJavaScriptHandler(
      handlerName: 'runtimeMessage',
      callback: (args) async {
        if (!await _isCurrentUrlTrusted(controller, allowBackground: true)) return jsonEncode({'ok': false});
        try {
          final message = jsonDecode(args[0].toString());
          // Android v0.2.49 HTTPS background image bridge: native HTTPS fetch
          // with per-host user consent; other runtime messages are untouched.
          final type = message is Map ? (message['type'] ?? '').toString() : '';
          if (!_foregroundBridge && (message is! Map ||
              !AndroidLiveTabPolicy.allowsBackgroundRuntime(type, message['action']))) {
            return jsonEncode({'ok': false, 'status': 'foreground-tab-required', 'error': 'foreground-tab-required'});
          }
          // DS_ANDROID_0315_REPORT_LINKS: foreground listing, document-bound.
          if (message is Map && AndroidReportLinks.types.contains(type)) {
            final key = _webViewKey, nav = _navigationSequence, spa = _spaRouteSequence;
            final token = args.length > 1 ? args[1].toString() : '';
            bool current() => mounted && _slotAlive && _foregroundBridge && !_optionsPageOpen &&
                key == _webViewKey && nav == _navigationSequence && spa == _spaRouteSequence &&
                controller == _webController && !_rendererExitBlocksCurrentWebView &&
                AndroidCompatibilityRegistry.reportLinks.contains(_documentQolVersion) && token.isNotEmpty &&
                ((_lastInjectionVerified && token == _lastInjectedDocumentToken) ||
                 token == _injectionInProgressToken);
            if (!current()) return jsonEncode({'ok':false,'error':'Document not ready'});
            final live = await controller.getUrl().timeout(const Duration(seconds: 3));
            final uri = Uri.tryParse(live?.toString() ?? '');
            if (!current() || uri == null || !AndroidReportLinks.permits(type, uri)) {
              return jsonEncode({'ok':false,'error':'Invalid report collector scope'});
            }
            if (!_lastInjectionVerified) {
              final liveToken = await controller.evaluateJavascript(source:
                  'String(window.__spicyChatQolAndroidDocumentToken || "")').timeout(const Duration(seconds: 3));
              if (liveToken != token || !current()) return jsonEncode({'ok':false});
            }
            final reply = await settingsService.androidReportLinks(
                Map<String,dynamic>.from(message), current: current);
            return jsonEncode(current() ? reply : {'ok':false,'error':'Document changed; verify saved links'});
          }
          // DS_ANDROID_NATIVE_BACKLOG: only exact reviewed QoL and foreground
          // top-level document token. No general network or collection-write API.
          if (message is Map && const {AndroidNativeEvidence.lookupType,AndroidNativeEvidence.journalType,
              AndroidNativeReaders.memoryType,AndroidNativeReaders.favoritesType,AndroidNativeReaders.personaImageType}.contains(type)) {
            final key=_webViewKey,nav=_navigationSequence,spa=_spaRouteSequence,epoch=_liveLifecycleEpoch;
            final token=args.length>1?args[1].toString():'';
            bool current()=>mounted&&_slotAlive&&_foregroundBridge&&!_optionsPageOpen&&_lastInjectionVerified&&
                key==_webViewKey&&nav==_navigationSequence&&spa==_spaRouteSequence&&epoch==_liveLifecycleEpoch&&
                controller==_webController&&!_rendererExitBlocksCurrentWebView&&const {'0.3.22','0.3.23','0.3.24','0.3.25','0.3.26','0.3.27','0.3.28','0.3.29','0.3.30','0.3.31','0.3.32','0.3.33','0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}.contains(_documentQolVersion)&&
                token.isNotEmpty&&token==_lastInjectedDocumentToken;
            if(!current())return jsonEncode(AndroidNativeEvidence.failure('document-not-ready'));
            final live=await controller.getUrl().timeout(const Duration(seconds:3));
            final uri=Uri.tryParse(live?.toString()??'');
            if(!current()||uri==null||!AndroidOpenedLifecycle.trusted(uri))return jsonEncode(AndroidNativeEvidence.failure('invalid-route'));
            final request=Map<String,dynamic>.from(message);
            final conversation=AndroidLocalFeatureStorage.conversation(uri);
            if(type==AndroidNativeEvidence.lookupType||type==AndroidNativeReaders.memoryType) {
              if(conversation==null||request['conversationId']!=conversation||!AndroidNativeEvidence.scope(request['accountScope']))return jsonEncode(AndroidNativeEvidence.failure('invalid-scope'));
            }else if(type==AndroidNativeReaders.personaImageType){
              if(!AndroidNativeReaders.personaRoute(uri))return jsonEncode(AndroidNativeEvidence.failure('invalid-route'));
            }else if(!AndroidNativeEvidence.favoritesRoute(uri)){
              return jsonEncode(AndroidNativeEvidence.failure('invalid-route'));
            }
            final observed=await controller.callAsyncJavaScript(functionBody:
                'const v=await window.DragonScriptQoL?.readObservedAccountScope?.();return v?{scope:v.scope,importedScope:v.importedScope||null}:null;')
                .timeout(const Duration(seconds:3));
            final identity=observed?.value;
            if(!current()||identity is! Map||!AndroidNativeEvidence.scope(identity['scope']))return jsonEncode(AndroidNativeEvidence.failure('account-unverified'));
            if(type==AndroidNativeEvidence.journalType&&request['scope']!=(identity['importedScope']??identity['scope']))return jsonEncode(AndroidNativeEvidence.failure('account-changed'));
            if((type==AndroidNativeEvidence.lookupType||type==AndroidNativeReaders.memoryType)&&request['accountScope']!=identity['scope'])return jsonEncode(AndroidNativeEvidence.failure('account-changed'));
            final permitted=await settingsService.androidNativeBacklogAllowed(memoryCount:type==AndroidNativeReaders.memoryType,
                memoryQuality:request['qualityRequested']==true,manual:request['manual']==true);
            if(!current()||!permitted)return jsonEncode(AndroidNativeEvidence.failure('disabled-or-stale'));
            final Map<String,dynamic> reply;
            if(type==AndroidNativeReaders.memoryType) {
              reply=await AndroidNativeReaders.instance.memory(request,current,(scope,conv,fingerprints) async {
                final observed=await controller.callAsyncJavaScript(functionBody:
                    'const v=await window.DragonScriptQoL?.readObservedAccountScope?.();return v?.scope||null;').timeout(const Duration(seconds:3));
                if(!current()||observed?.value!=scope)return AndroidNativeEvidence.failure('account-changed');
                return await settingsService.androidNativeMemoryCompare(scope,conv,fingerprints,current:current);
              });
            }else if(type==AndroidNativeReaders.favoritesType) {
              reply=await AndroidNativeReaders.instance.favorites(request,current);
            }else if(type==AndroidNativeReaders.personaImageType){
              reply=await AndroidNativeReaders.instance.personaAvatar(request,current);
            }else{
              reply=await settingsService.androidNativeEvidenceRequest(request,current:current);
            }
            if(!current())return jsonEncode(AndroidNativeEvidence.failure('document-changed'));
            final latest=await controller.callAsyncJavaScript(functionBody:
                'const v=await window.DragonScriptQoL?.readObservedAccountScope?.();return v?{scope:v.scope,importedScope:v.importedScope||null}:null;')
                .timeout(const Duration(seconds:3));
            final after=latest?.value;
            return jsonEncode(current()&&after is Map&&after['scope']==identity['scope']&&after['importedScope']==identity['importedScope']?reply:AndroidNativeEvidence.failure('account-changed'));
          }
          // DS_ANDROID_0314_LOCAL_FEATURES: only reviewed document-bound requests.
          if (message is Map && AndroidLocalFeatureStorage.types.contains(type)) {
            final key = _webViewKey, nav = _navigationSequence, spa = _spaRouteSequence;
            final token = args.length > 1 ? args[1].toString() : '';
            final metadata = type == AndroidLocalFeatureStorage.metadataType;
            bool current() => mounted && _slotAlive && key == _webViewKey &&
                nav == _navigationSequence && spa == _spaRouteSequence &&
                _webController == controller && !_rendererExitBlocksCurrentWebView &&
                AndroidCompatibilityRegistry.localFeatures.contains(_documentQolVersion) && token.isNotEmpty &&
                (_foregroundBridge || metadata) &&
                ((_lastInjectionVerified && token == _lastInjectedDocumentToken) ||
                 token == _injectionInProgressToken);
            if (!current()) return jsonEncode({'ok':false,'error':'Document not ready'});
            final live = await controller.getUrl().timeout(const Duration(seconds: 3));
            final uri = Uri.tryParse(live?.toString() ?? '');
            if (!current() || uri == null || !AndroidOpenedLifecycle.trusted(uri)) {
              return jsonEncode({'ok':false,'error':'Document changed'});
            }
            if (!_lastInjectionVerified) {
              final liveToken = await controller.evaluateJavascript(source:
                  'String(window.__spicyChatQolAndroidDocumentToken || "")').timeout(const Duration(seconds: 3));
              if (liveToken != token || !current()) return jsonEncode({'ok':false});
            }
            final request = Map<String,dynamic>.from(message);
            bool authorized() => current() && AndroidLocalFeatureStorage.permits(request, uri,
                foreground: _foregroundBridge);
            if (!authorized()) return jsonEncode({'ok':false,'code':'conversation-changed','error':'Invalid local feature scope'});
            request['androidExportModelEvidence'] = metadata && const {'0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}.contains(_documentQolVersion);
            final ledgerScope=request['androidLedgerScope'];
            final conversation=AndroidLocalFeatureStorage.conversation(uri);
            final ledgerRequired=metadata && const {'0.3.22','0.3.23','0.3.24','0.3.25','0.3.26','0.3.27','0.3.28','0.3.29','0.3.30','0.3.31','0.3.32','0.3.33','0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}.contains(_documentQolVersion)
                && AndroidNativeEvidence.ledgerRequested(request['rows'] as List)>0;
            String? ledgerAccount;
            var admission='scope-unverified';
            if(ledgerRequired && AndroidNativeEvidence.scope(ledgerScope) && conversation!=null){
              try {
                final observed=await controller.callAsyncJavaScript(functionBody:
                    'const v=await window.DragonScriptQoL?.readObservedAccountScope?.();return v?.scope||null;').timeout(const Duration(seconds:3));
                if(authorized() && observed?.value==ledgerScope) {
                  ledgerAccount=ledgerScope as String;
                  admission='admitted';
                } else {
                  admission=authorized()?'scope-mismatch':'document-changed';
                }
              } on TimeoutException {
                admission='scope-timeout';
              } catch (_) {
                admission='scope-unavailable';
              }
            }
            final reply = await settingsService.androidLocalFeature(request, current: authorized,
                ledgerAccount:ledgerAccount,ledgerConversation:conversation,
                requireLedger:ledgerRequired,ledgerAdmission:admission);
            if (!authorized()) return jsonEncode({'ok':false,'code':'conversation-changed','error':'Document changed; verify saved data'});
            if(ledgerRequired && reply['ledgerStatus']=='complete') {
              // A committed old-account row remains durable, but do not clear
              // the caller's outbox after account/document ownership changes.
              try {
                final latest=await controller.callAsyncJavaScript(functionBody:
                    'const v=await window.DragonScriptQoL?.readObservedAccountScope?.();return v?.scope||null;').timeout(const Duration(seconds:3));
                if(!authorized() || latest?.value!=ledgerAccount) {
                  settingsService.noteAndroidLedgerReply('post-commit-scope-changed');
                  return jsonEncode({'ok':false,'code':'account-changed'});
                }
              } catch (_) {
                settingsService.noteAndroidLedgerReply('post-commit-scope-unavailable');
                return jsonEncode({'ok':false,'code':'account-unverified'});
              }
            }
            return jsonEncode(reply);
          }
          // DS_ANDROID_0313_OPENED: native route/owner, not synthetic chrome.tabs.
          if (message is Map && const {'DSQ_OPENED_TEMP_REFRESH','DSQ_OPENED_PROMOTE'}.contains(type)) {
            final version = _documentQolVersion;
            final key = _webViewKey, nav = _navigationSequence, spa = _spaRouteSequence;
            final token = args.length > 1 ? args[1].toString() : '';
            final refresh = type == 'DSQ_OPENED_TEMP_REFRESH';
            bool current() => mounted && _slotAlive && key == _webViewKey && nav == _navigationSequence &&
                spa == _spaRouteSequence && _webController == controller && !_rendererExitBlocksCurrentWebView &&
                AndroidCompatibilityRegistry.openedLifecycle.contains(version) && _documentQolVersion == version && token.isNotEmpty &&
                ((_lastInjectionVerified && token == _lastInjectedDocumentToken) || token == _injectionInProgressToken);
            if (!current()) return jsonEncode({'ok':false,'error':'Opened document not ready'});
            if (refresh) {
              if (!_foregroundBridge) return jsonEncode({'ok':false});
              final ids = widget._host?._openedMembership();
              return jsonEncode(ids == null ? {'ok':false} : {'ok':true,'ids':ids});
            }
            final live = await controller.getUrl().timeout(const Duration(seconds: 3));
            final uri = Uri.tryParse(live?.toString() ?? '');
            if (!current() || uri == null || !AndroidOpenedLifecycle.permitsRows(message['rows'], uri,
                foreground: _foregroundBridge)) {
              return jsonEncode({'ok':false,'error':'Invalid Opened scope'});
            }
            if (!_lastInjectionVerified) {
              final liveToken = await controller.evaluateJavascript(source:
                  'String(window.__spicyChatQolAndroidDocumentToken || "")').timeout(const Duration(seconds: 3));
              if (liveToken != token || !current()) return jsonEncode({'ok':false});
            }
            final rows = message['rows'] as List<dynamic>;
            bool authorized() => current() && AndroidOpenedLifecycle.permitsRows(rows, uri, foreground: _foregroundBridge);
            final result = await settingsService.androidPromoteOpened(rows, current: authorized);
            if (!authorized()) return jsonEncode({'ok':false,'error':'Document changed; verify saved history'});
            return jsonEncode(result);
          }
          if (type == 'DSQ_PERSONA_LAST' || type == 'DSQ_OPENED_LIFECYCLE_SUMMARY') {
            return jsonEncode({'ok':false,'status':'unsupported-on-android'});
          }
          // DS_ANDROID_033_PRIVATE_ENGINE_V1: document-bound quota and chat capture.
          if (message is Map && const {'DS_GENERATION_QUOTA_RESEARCH', 'DS_CHAT_EXPORT_CHECKPOINT', 'DS_ANDROID_CHAT_EXPORT_STREAM', 'DS_ANDROID_CHAT_EXPORT_CAPTURE'}.contains(type)) {
            final host = widget._host;
            final slot = widget._slot;
            if (!_foregroundBridge && type == 'DS_CHAT_EXPORT_CHECKPOINT' &&
                message['action'] != 'release' && (host == null || slot == null || !slot.work.hasCheckpoint(host._now))) {
              return jsonEncode({'ok': false, 'error': 'foreground-tab-required'});
            }
            final version = _documentQolVersion ?? '';
            final reviewedStream = type == 'DS_ANDROID_CHAT_EXPORT_STREAM' && const {'0.3.32','0.3.33','0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}.contains(version);
            final reviewedCapture = type == 'DS_ANDROID_CHAT_EXPORT_CAPTURE' && const {'0.3.33','0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}.contains(version);
            if (!reviewedStream && !reviewedCapture && !AndroidPrivateStorage.supportsVersion(version)) {
              return jsonEncode({'ok': false, 'error': 'Private storage contract is not reviewed for this QoL version'});
            }
            final key = _webViewKey;
            final nav = _navigationSequence;
            final spa = _spaRouteSequence;
            final token = args.length > 1 ? args[1].toString() : '';
            final quota = type == 'DS_GENERATION_QUOTA_RESEARCH';
            bool current() => mounted && _slotAlive && key == _webViewKey && nav == _navigationSequence &&
                (quota || spa == _spaRouteSequence) && _webController == controller &&
                (_foregroundBridge || AndroidLiveTabPolicy.allowsBackgroundRuntime(type, message['action'])) &&
                !_rendererExitBlocksCurrentWebView && token.isNotEmpty &&
                ((_lastInjectionVerified && token == _lastInjectedDocumentToken) ||
                 (quota && token == _injectionInProgressToken));
            if (!current()) return jsonEncode({'ok': false, 'error': 'Current document is not ready'});
            final live = await controller.getUrl().timeout(const Duration(seconds: 3));
            final uri = Uri.tryParse(live?.toString() ?? '');
            if (!current() || uri == null || !AndroidPrivateStorage.trusted(uri) ||
                (!quota && !AndroidPrivateStorage.matchesChat(uri, message))) {
              return jsonEncode({'ok': false, 'error': 'Conversation or document changed; data retained'});
            }
            if (type == 'DS_ANDROID_CHAT_EXPORT_CAPTURE') {
              if (!_foregroundBridge || !reviewedCapture) {
                return jsonEncode({'ok': false, 'error': 'Foreground reviewed export required'});
              }
              final scope = message['scope'];
              final observed = await controller.callAsyncJavaScript(functionBody:
                  'const v=await window.DragonScriptQoL?.readObservedAccountScope?.();return v?.scope||null;')
                  .timeout(const Duration(seconds: 3));
              if (!current() || scope is! String || observed?.value != scope) {
                return jsonEncode({'ok': false, 'error': 'Verified native account required'});
              }
              final response = await AndroidPrivateStorage.instance.capture(message, scope, current);
              final again = await controller.callAsyncJavaScript(functionBody:
                  'const v=await window.DragonScriptQoL?.readObservedAccountScope?.();return v?.scope||null;')
                  .timeout(const Duration(seconds: 3));
              if (!current() || again?.value != scope) {
                return jsonEncode({'ok': false, 'error': 'Account or document changed; capture retained'});
              }
              return jsonEncode(response);
            }
            if (type == 'DS_ANDROID_CHAT_EXPORT_STREAM') {
              return jsonEncode(await AndroidPrivateStorage.instance.stream(message, '$token:${uri.path}', current));
            }
            // Hold an admitted capture through handoff even while the worker reply is pending.
            if (type == 'DS_CHAT_EXPORT_CHECKPOINT' && host != null && slot != null && message['action'] != 'release') {
              slot.work.checkpoint(host._now);
            }
            if (type == 'DS_GENERATION_QUOTA_RESEARCH' && host != null && slot != null &&
                message['action'] == 'pending' && message['evidence'] is Map) {
              slot.work.pending((message['evidence'] as Map)['id'], host._now);
            }
            final response = await AndroidPrivateStorage.request(message, url: uri.toString(), version: version,
                senderId: slot?.instanceId ?? 1);
            if (current()) widget._host?.recordWork(widget._slot, message, response);
            if (!current()) return jsonEncode({'ok': false, 'error': 'Document changed; reopen to verify saved data'});
            return response;
          }
          // DS_ANDROID_QOL_032_LARGE_PROTOCOL_V1: no monolithic fallback.
          if (type.startsWith('DS_SCT_') || type.startsWith('DSQ_STATS_') ||
              type.startsWith('DSQ_YOUR_STATS_')) {
            return jsonEncode({'ok': false, 'status': 'unsupported-on-android'});
          }
          if (message is Map) {
            if (type == 'DS_LARGE_STORAGE_GET') {
              final nav = _navigationSequence, epoch = _liveLifecycleEpoch;
              return await settingsService.storageLargeValuesJson(message['keys'], isCurrent: () =>
                  mounted && _slotAlive && _foregroundBridge && controller == _webController &&
                  nav == _navigationSequence && epoch == _liveLifecycleEpoch && !_rendererExitBlocksCurrentWebView);
            }
            if (type == 'DS_LARGE_STORAGE_SET') {
              return jsonEncode(await settingsService.storageLargeReplace(message['values']));
            }
            if (type == 'DS_LARGE_STORAGE_STATS') {
              return jsonEncode({'ok': true, 'stats': await settingsService.storageLargeRecordStats(message['keys'])});
            }
            if (type == 'DS_LARGE_STORAGE_REMOVE_RECORDS') {
              return jsonEncode(await settingsService.storageLargeRemoveRecords(message['key'], message['ids']));
            }
            if (type == 'DS_LARGE_STORAGE_REMOVE') {
              return jsonEncode(await settingsService.storageLargeClear(message['keys']));
            }
          }
          // DS_ANDROID_RECORD_MERGE_V2: native small-batch writes, same store.
          if (type == 'DS_LARGE_STORAGE_MERGE' && message is Map) {
            return jsonEncode(await settingsService.storageLargeMerge(
              message['key'], message['entries'],
            ));
          }
          if (type == 'DS_LARGE_STORAGE_GET_RECORDS' && message is Map) {
            final nav = _navigationSequence, epoch = _liveLifecycleEpoch;
            return await settingsService.storageLargeRecordsJson(
              message['key'], message['ids'], isCurrent: () => mounted && _slotAlive &&
                  _foregroundBridge && controller == _webController && nav == _navigationSequence &&
                  epoch == _liveLifecycleEpoch && !_rendererExitBlocksCurrentWebView,
            );
          }
          if (type == 'DS_LOREBOOK_IMPORT_JOB' && message is Map<String, dynamic>) {
            final key = _webViewKey;
            final nav = _navigationSequence;
            final spa = _spaRouteSequence;
            final token = args.length > 1 ? args[1].toString() : '';
            final readOnlyStartup = const ['peek', 'get'].contains(message['action']);
            bool current() => mounted && key == _webViewKey &&
                nav == _navigationSequence && spa == _spaRouteSequence &&
                _webController == controller && !_rendererExitBlocksCurrentWebView &&
                token.isNotEmpty && ((_lastInjectionVerified && token == _lastInjectedDocumentToken &&
                    _injectionInProgressToken == null) ||
                    (readOnlyStartup && token == _injectionInProgressToken));
            if (!current()) {
              return jsonEncode({'ok': false, 'error': 'Lorebook document is not ready. Reopen the editor.'});
            }
            final url = await controller.getUrl().timeout(const Duration(seconds: 3));
            if (url == null || !current()) {
              return jsonEncode({'ok': false, 'error': 'Lorebook document changed.'});
            }
            if (readOnlyStartup && !_lastInjectionVerified) {
              final liveToken = await controller.evaluateJavascript(
                source: 'String(window.__spicyChatQolAndroidDocumentToken || "")',
              ).timeout(const Duration(seconds: 3));
              if (liveToken != token || !current()) {
                return jsonEncode({'ok': false, 'error': 'Lorebook startup document changed.'});
              }
            }
            final result = await AndroidLorebookJobs.instance.handle(
              message, Uri.parse(url.toString()), token, stillCurrent: current,
            );
            if (!current()) {
              return jsonEncode({'ok': false, 'error': 'Document changed; reopen the saved job to verify its checkpoint.'});
            }
            return jsonEncode(result);
          }
          // DS_ANDROID_035_GUIDE: fixed public endpoint, no editor content.
          if (type == 'DS_CHARACTER_OPTIMIZATION_GUIDE_FETCH') {
            final key = _webViewKey;
            final nav = _navigationSequence;
            final spa = _spaRouteSequence;
            final token = args.length > 1 ? args[1].toString() : '';
            bool current() => mounted && key == _webViewKey &&
                nav == _navigationSequence && spa == _spaRouteSequence &&
                _webController == controller && !_rendererExitBlocksCurrentWebView &&
                _lastInjectionVerified && token.isNotEmpty &&
                token == _lastInjectedDocumentToken;
            if (!current() || message is! Map) {
              return jsonEncode({'ok': false, 'error': 'Open a supported editor first'});
            }
            final live = await controller.getUrl().timeout(const Duration(seconds: 3));
            final uri = Uri.tryParse(live?.toString() ?? '');
            if (!current() || uri == null || !AndroidOptimizationGuide.allows(uri, message)) {
              return jsonEncode({'ok': false, 'error': 'Guide request is not from a supported editor'});
            }
            final result = await AndroidOptimizationGuide.instance.fetch();
            if (!current()) {
              return jsonEncode({'ok': false, 'error': 'Editor changed; reopen the optimizer'});
            }
            return jsonEncode(result);
          }
          // DS_ANDROID_V145_287_ARCHIVE_PRESET_HANDLER: public, opt-in
          // title-only catalog; fetched and cached by native QoL update service.
          if (type == 'DS_ARCHIVE_BLOCK_PRESET_CATALOG') {
            if (message is! Map || message['enabled'] != true) {
              return jsonEncode({'ok': false, 'error': 'Archive preset feature disabled.'});
            }
            final result = await widget.bundleService.qolUpdates
                .fetchAndroidArchivePresetCatalog();
            if (!mounted || _webController != controller ||
                !await _isCurrentUrlTrusted(controller)) {
              return jsonEncode({'ok': false, 'error': 'WebView changed.'});
            }
            return jsonEncode(result);
          }
          if (type == 'DS_BG_FETCH_IMAGE_URL' ||
              type == 'DS_BG_REQUEST_IMAGE_PERMISSION') {
            return jsonEncode(await _androidBgRuntimeMessage(message));
          }
          return jsonEncode(_handleRuntimeMessage(message));
        } catch (e) {
          debugPrint('[Bridge] runtimeMessage error: $e');
          return jsonEncode({'ok': false});
        }
      },
    );

    // Android-only chat-header gear.
    controller.addJavaScriptHandler(
      handlerName: 'androidOpenQuickMenu',
      callback: (args) async {
        final bridgeReceivedAt = DateTime.now();
        DateTime? tappedAt;
        String reportedRoute = _normalizedSpicyChatPath(_lastKnownUrl);
        String reportedKind = _isChatUrl(_lastKnownUrl) ? 'chat' : 'other';

        if (args.isNotEmpty && args.first is Map) {
          final payload = Map<String, dynamic>.from(args.first as Map);
          final tappedAtRaw = payload['tappedAt'];
          final tappedAtMs = tappedAtRaw is num
              ? tappedAtRaw.toInt()
              : int.tryParse(tappedAtRaw?.toString() ?? '');

          if (tappedAtMs != null && tappedAtMs > 0) {
            tappedAt = DateTime.fromMillisecondsSinceEpoch(tappedAtMs);
          }

          final route = (payload['route'] ?? '').toString().trim();
          if (route.isNotEmpty) {
            reportedRoute = route;
          }

          final kind = (payload['kind'] ?? '').toString().trim();
          if (kind.isNotEmpty) {
            reportedKind = kind;
          }
        }

        if (!mounted || !await _isCurrentUrlTrusted(controller)) {
          return false;
        }

        final tapToBridgeMs = tappedAt == null
            ? null
            : bridgeReceivedAt.millisecondsSinceEpoch -
                tappedAt.millisecondsSinceEpoch;

        unawaited(
          _appLog.log(
            'QuickMenuTiming',
            'Native gear bridge received: '
                'route=$reportedRoute kind=$reportedKind '
                'tapToBridgeMs=${tapToBridgeMs ?? 'unknown'}',
          ),
        );

        // Do not wait for another Flutter frame before starting the native
        // route. The old post-frame hop was unnecessary and made a busy chat
        // page feel even slower.
        unawaited(
          _showQuickMenu(
            requestedAt: tappedAt ?? bridgeReceivedAt,
            bridgeReceivedAt: bridgeReceivedAt,
            source: 'header-gear',
          ),
        );
        return true;
      },
    );

    // Android-only Save & Stay history repair marker.
    controller.addJavaScriptHandler(
      handlerName: 'androidSaveStayStarted',
      callback: (args) async {
        if (!await _isCurrentUrlTrusted(controller) || !mounted) {
          return false;
        }
        _armAndroidSaveStayBackRepair();
        return true;
      },
    );

    // Handle opening options/settings page
    controller.addJavaScriptHandler(
      handlerName: 'openOptions',
      callback: (args) async {
        if (!await _isCurrentUrlTrusted(controller)) return null;
        _requestOpenOptionsPage();
        return null;
      },
    );

    // Handle chat export (file download)
    controller.addJavaScriptHandler(
      handlerName: 'exportChat',
      callback: (args) async {
        if (!await _isCurrentUrlTrusted(controller)) {
          return {'ok': false, 'error': 'untrusted URL'};
        }
        try {
          final data = jsonDecode(args[0].toString());
          final text = (data['text'] ?? data['content'] ?? '').toString();
          final filename = (data['filename'] ?? data['fileName'] ??
              'spicychat-chat.txt').toString();
          final supplied = (data['mimeType'] ?? '').toString().trim();
          return await _exportChatText(
            text, filename,
            mimeType: supplied.isNotEmpty ? supplied : _nativeTextMime(filename),
          );
        } catch (e) {
          debugPrint('[Bridge] exportChat error: $e');
          return {'ok': false, 'error': e.toString()};
        }
      },
    );

    // Generic Android file saver for extension features that normally use
    // browser-only <a download> / Blob downloads.
    controller.addJavaScriptHandler(
      handlerName: 'saveFile',
      callback: (args) async {
        if (!await _isCurrentUrlTrusted(controller)) {
          return {'ok': false, 'error': 'untrusted URL'};
        }
        try {
          final data = _decodeNativeFilePayload(args);
          if (data == null) {
            return {'ok': false, 'error': 'invalid payload'};
          }

          return await _saveNativeFile(
            bytes: data.bytes,
            filename: data.filename,
            dialogTitle: 'Save File',
            mimeType: 'application/octet-stream',
          );
        } catch (e) {
          debugPrint('[Bridge] saveFile error: $e');
          return {'ok': false, 'error': e.toString()};
        }
      },
    );

    // Native Android clipboard bridge. navigator.clipboard / execCommand can
    // silently fail in WebView even when the long-press action itself worked.
    controller.addJavaScriptHandler(
      handlerName: 'copyToClipboard',
      callback: (args) async {
        if (!await _isCurrentUrlTrusted(controller)) {
          return {'ok': false, 'error': 'untrusted URL'};
        }

        final text = args.isNotEmpty ? args.first.toString() : '';
        if (text.isEmpty) {
          return {'ok': false, 'error': 'empty text'};
        }

        try {
          await Clipboard.setData(ClipboardData(text: text));
          return {'ok': true};
        } catch (e) {
          debugPrint('[Bridge] native clipboard error: $e');
          return {'ok': false, 'error': e.toString()};
        }
      },
    );

    // Android-only long-hold message menu. The WebView script sends only the
    // available action labels; message text never crosses this handler.
    controller.addJavaScriptHandler(
      handlerName: 'androidMessageLongPress',
      callback: (args) async {
        if (!await _isCurrentUrlTrusted(controller) ||
            !mounted ||
            _messageLongPressMenuOpen) {
          return null;
        }

        try {
          final raw = args.isNotEmpty ? args[0].toString() : '{}';
          final decoded = jsonDecode(raw);
          if (decoded is! Map) return null;

          const allowedActions = <String>{
            'Copy',
            'Edit',
            'Report',
            'Resend',
            'Remove Image',
            'Select text',
          };

          final requested = decoded['actions'];
          if (requested is! List) return null;

          final actions = <String>[];
          for (final value in requested) {
            final action = value.toString();
            if (allowedActions.contains(action) && !actions.contains(action)) {
              actions.add(action);
            }
          }
          if (actions.isEmpty) return null;

          _messageLongPressMenuOpen = true;
          await HapticFeedback.mediumImpact();

          if (!mounted) return null;
          final selected = await showModalBottomSheet<String>(
            context: context,
            useRootNavigator: true,
            useSafeArea: true,
            showDragHandle: true,
            builder: (sheetContext) {
              IconData iconFor(String action) {
                switch (action) {
                  case 'Copy':
                    return Icons.copy_outlined;
                  case 'Edit':
                    return Icons.edit_outlined;
                  case 'Report':
                    return Icons.flag_outlined;
                  case 'Resend':
                    return Icons.replay_outlined;
                  case 'Remove Image':
                    return Icons.image_not_supported_outlined;
                  case 'Select text':
                    return Icons.text_fields_outlined;
                  default:
                    return Icons.more_horiz;
                }
              }

              return SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Message actions',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    for (final action in actions) ...[
                      if (action == 'Select text')
                        const Divider(height: 1),
                      ListTile(
                        leading: Icon(iconFor(action)),
                        title: Text(action),
                        onTap: () => Navigator.of(sheetContext).pop(action),
                      ),
                    ],
                    const SizedBox(height: 8),
                  ],
                ),
              );
            },
          );

          return selected;
        } catch (e, stackTrace) {
          unawaited(
            _appLog.log(
              'AndroidGesture',
              'Message long-press menu failed',
              level: 'ERROR',
              error: e,
              stackTrace: stackTrace,
            ),
          );
          return null;
        } finally {
          _messageLongPressMenuOpen = false;
        }
      },
    );
  }

  Map<String, dynamic> _handleRuntimeMessage(dynamic message) {
    if (message is! Map) return {'ok': false};

    final type = message['type'];

    switch (type) {
      case 'DS_OPEN_OPTIONS':
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _requestOpenOptionsPage();
        });
        return {'ok': true};

      case 'DS_LOAD_ALL_CHATS_START':
      case 'DS_LOAD_ALL_CHATS_STOP':
      case 'DS_LOAD_ALL_CHATS_RESCHEDULE':
      case 'DS_LOAD_ALL_CHATS_DONE':
        // These are handled by the JS-side loop in WebView
        return {'ok': true};

      // DS_ANDROID_V057_BINARY_RESOURCE_FIX: desktop writer actions fail closed.
      // Native Android has no extension service worker or hidden helper tabs.
      // Never claim a protected Lorebook/Archive write succeeded when the
      // authenticated desktop background writer did not actually run.
      case 'DS_PRIVATE_ARCHIVE_SETUP_WRITE':
      case 'DS_PRIVATE_LOREBOOK_ENTRY_CREATE':
      case 'DS_BOT_EXPORT_HELPER':
        return {
          'ok': false,
          'android': true,
          'status': 'android-background-writer-unavailable',
          'ambiguous': false,
          'error': 'This desktop background/helper-tab action is not '
              'implemented by the Android single-WebView bridge.',
        };

      case 'DS_LOREBOOK_EXPORT_HELPER':
        // The desktop exporter opens the opposite Lorebook page in a
        // background browser tab. Android intentionally owns one live WebView.
        // Return a useful capability error instead of pretending a hidden tab
        // exists or leaving the shared feature with "unknown message type".
        return {
          'ok': false,
          'android': true,
          'error': 'android-background-tabs-unavailable',
          'message':
              'Full Lorebook helper-tab export is not available in the '
              'single-WebView Android app.',
        };

      // Android receives available counts through its in-page SpicyChat
      // bridge; the desktop service-worker lookup is not available.
      case 'DS_EXACT_MESSAGE_COUNTS_FETCH':
        return {
          'ok': false,
          'android': true,
          'error': 'desktop-background-lookup-unavailable',
        };

      case 'DS_CLOSE_CURRENT_TAB':
        return {
          'ok': false,
          'android': true,
          'error': 'android-single-webview',
        };

      default:
        return {'ok': false, 'error': 'unknown message type'};
    }
  }

  Future<void> _logRecoveredRendererSnapshot(
    InAppWebViewController controller,
  ) async {
    // The WebView is responsive again; never evaluate JS on an unresponsive
    // renderer. Give it a short recovery window and avoid large DOM traversals.
    final key = _webViewKey, nav = _navigationSequence, spa = _spaRouteSequence;
    await Future<void>.delayed(Duration(milliseconds: _listingHealthRoute ? 3000 : 450));
    if (!mounted || !_ownsForeground || !_appIsResumed || key != _webViewKey || nav != _navigationSequence || spa != _spaRouteSequence || _rendererUnresponsiveSince != null) return;
    try {
      final result = await controller.evaluateJavascript(
        source: r'''(() => {
          try {
            const report = window.__dsAndroidChatPerformanceSnapshot?.();
            if (typeof report === "string" && report.length) return report;
            return JSON.stringify({
              available: false,
              reason: "QoL diagnostic hook not installed",
              path: location.pathname,
              pageHidden: document.hidden
            });
          } catch (_) {
            return JSON.stringify({ available: false, reason: "snapshot failed" });
          }
        })()''',
      );
      if (!mounted || key != _webViewKey || nav != _navigationSequence || spa != _spaRouteSequence || result is! String || result.trim().isEmpty) return;
      await _appLog.log(
        'RendererContext',
        'Post-freeze Android snapshot; instance=$_webViewInstance; nav=$nav; spa=$spa; $result',
      );
    } catch (_) {
      // The renderer may have navigated or exited during recovery; do not
      // turn this optional diagnostic into another failure or log storm.
    }
  }
  Future<void> _installAndroidViewportWidthGuard(
    InAppWebViewController controller,
  ) async {
    try {
      await controller.evaluateJavascript(
        source: r'''(() => {
  const STYLE_ID = "ds-android-viewport-width-guard";

  const ensureStyle = () => {
    let style = document.getElementById(STYLE_ID);
    if (!style) {
      style = document.createElement("style");
      style.id = STYLE_ID;
      (document.head || document.documentElement).appendChild(style);
    }

    style.textContent = `
      html, body {
        width: 100% !important;
        max-width: 100vw !important;
        overflow-x: hidden !important;
        overscroll-behavior-x: none !important;
      }
    `;
  };

  const clampOuterX = () => {
    const root = document.scrollingElement || document.documentElement;
    if (root && root.scrollLeft !== 0) root.scrollLeft = 0;
    if (document.documentElement && document.documentElement.scrollLeft !== 0) {
      document.documentElement.scrollLeft = 0;
    }
    if (document.body && document.body.scrollLeft !== 0) {
      document.body.scrollLeft = 0;
    }
  };

  ensureStyle();
  clampOuterX();

  if (!window.__dsAndroidViewportWidthGuardInstalled) {
    window.__dsAndroidViewportWidthGuardInstalled = true;
    window.addEventListener("scroll", clampOuterX, { passive: true });
    window.addEventListener("resize", clampOuterX, { passive: true });
    window.visualViewport?.addEventListener(
      "resize",
      clampOuterX,
      { passive: true }
    );
  }
})()''',
      );
    } catch (e, stackTrace) {
      if (_shouldPersistDiagnostic('android-viewport-width-guard')) {
        unawaited(
          _appLog.log(
            'AndroidLayout',
            'Could not install Android viewport width guard',
            level: 'WARN',
            error: e,
            stackTrace: stackTrace,
          ),
        );
      }
    }
  }
  Future<void> _installAndroidListingIdentityHelper(
    InAppWebViewController controller,
  ) async {
    try {
      await controller.evaluateJavascript(
        source: r'''(() => {
  const STATE_KEY = "__dsAndroidListingIdentityState";
  const LINK_SELECTOR = 'a[href*="/chat/"], a[href*="/chatbot/"]';

  if (window[STATE_KEY]?.fullSweep) {
    window[STATE_KEY].fullSweep("recheck");
    return;
  }

  window.__dsAndroidListingIdentityInstalled = true;

  const UUID_RE =
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

  const normalizeId = value => {
    const text = String(value || "").trim();
    return UUID_RE.test(text) ? text.toLowerCase() : "";
  };

  const idFromHref = href => {
    try {
      const url = new URL(href, location.href);
      if (!/(^|\.)spicychat\.ai$/i.test(url.hostname)) return "";

      const parts = url.pathname
        .split("/")
        .map(part => decodeURIComponent(part || "").trim())
        .filter(Boolean);

      if (parts[0] === "chatbot" && parts[1]) return normalizeId(parts[1]);
      if (parts[0] === "chat" && parts[1]) return normalizeId(parts[1]);
    } catch {}
    return "";
  };

  const likelyCardRoot = anchor => {
    const selectors = [
      '[data-testid*="Chatbot"]',
      '[data-testid*="chatbot"]',
      '[data-chatbot-id]',
      '[data-bot-id]',
      'article',
      'li',
      '[class*="chatbot-card"]',
      '[class*="ChatbotCard"]',
      '[class*="character-card"]',
      '[class*="CharacterCard"]'
    ];

    for (const selector of selectors) {
      const node = anchor.closest?.(selector);
      if (node) return node;
    }

    let node = anchor.parentElement;
    for (let depth = 0; node && depth < 4; depth++, node = node.parentElement) {
      const linkCount = node.querySelectorAll?.(LINK_SELECTOR).length || 0;
      const imageCount = node.querySelectorAll?.("img").length || 0;
      if (linkCount >= 1 && imageCount >= 1) return node;
    }
    return null;
  };

  const normalizedPath = () =>
    String(location.pathname || "/").replace(/^\/[a-z]{2}(?=\/)/i, "");

  const isSingleChatRoute = () =>
    /^\/chat\/[0-9a-f-]{20,}(?:\/|$)/i.test(normalizedPath());

  const stats = {
    fullSweeps: 0,
    incrementalBatches: 0,
    anchorsVisited: 0,
    normalizedAnchors: 0,
    normalizedRoots: 0,
    lastReason: "",
    lastAt: 0
  };

  let scheduled = false;
  let pendingReason = "mutation";
  const pendingRoots = new Set();

  const normalizeAnchor = anchor => {
    if (!(anchor instanceof HTMLAnchorElement)) {
      return { usable: false, anchorChanged: false, rootChanged: false };
    }

    const id =
      normalizeId(anchor.dataset?.chatbotId) ||
      normalizeId(anchor.dataset?.botId) ||
      normalizeId(anchor.getAttribute?.("data-chatbot-id")) ||
      normalizeId(anchor.getAttribute?.("data-bot-id")) ||
      idFromHref(anchor.href);

    if (!id) {
      return { usable: false, anchorChanged: false, rootChanged: false };
    }

    let anchorChanged = false;
    if (!anchor.getAttribute("data-chatbot-id")) {
      anchor.setAttribute("data-chatbot-id", id);
      anchorChanged = true;
    }
    if (!anchor.getAttribute("data-bot-id")) {
      anchor.setAttribute("data-bot-id", id);
    }
    if (anchor.getAttribute("data-ds-android-chatbot-id") !== id) {
      anchor.setAttribute("data-ds-android-chatbot-id", id);
      anchorChanged = true;
    }

    let rootChanged = false;
    const root = likelyCardRoot(anchor);
    if (root) {
      const before =
        root.getAttribute("data-chatbot-id") ||
        root.getAttribute("data-bot-id");

      if (!root.getAttribute("data-chatbot-id")) {
        root.setAttribute("data-chatbot-id", id);
      }
      if (!root.getAttribute("data-bot-id")) {
        root.setAttribute("data-bot-id", id);
      }
      if (root.getAttribute("data-ds-android-chatbot-id") !== id) {
        root.setAttribute("data-ds-android-chatbot-id", id);
      }
      if (!before) rootChanged = true;
    }

    return { usable: true, anchorChanged, rootChanged };
  };

  const emitReady = (reason, uniqueIds) => {
    try {
      window.dispatchEvent(
        new CustomEvent("spicychat-qol:android-identities-ready", {
          detail: { reason, uniqueIds }
        })
      );
    } catch {}
  };

  const processAnchors = (anchors, reason, full) => {
    let usableAnchors = 0;
    let normalizedAnchors = 0;
    let normalizedRoots = 0;
    const uniqueIds = new Set();

    for (const anchor of anchors) {
      const result = normalizeAnchor(anchor);
      if (!result.usable) continue;
      usableAnchors++;
      const id =
        normalizeId(anchor.getAttribute("data-chatbot-id")) ||
        normalizeId(anchor.getAttribute("data-bot-id"));
      if (id) uniqueIds.add(id);
      if (result.anchorChanged) normalizedAnchors++;
      if (result.rootChanged) normalizedRoots++;
    }

    if (full) stats.fullSweeps++;
    else stats.incrementalBatches++;
    stats.anchorsVisited += anchors.length;
    stats.normalizedAnchors += normalizedAnchors;
    stats.normalizedRoots += normalizedRoots;
    stats.lastReason = reason;
    stats.lastAt = Date.now();

    if (normalizedAnchors || normalizedRoots) emitReady(reason, uniqueIds.size);

    // Full route/install checks are useful breadcrumbs. Virtualized DOM churn
    // is intentionally silent so it does not become native log/file I/O.
    if (full) {
      console.log(
        "[DS Android Identity] " +
        JSON.stringify({
          path: location.pathname,
          anchors: anchors.length,
          usableAnchors,
          uniqueIds: uniqueIds.size,
          normalizedAnchors,
          normalizedRoots,
          incrementalBatches: stats.incrementalBatches
        })
      );
    }
  };

  const fullSweep = reason => {
    syncObserver();
    pendingRoots.clear();
    scheduled = false;
    let anchors = Array.from(document.querySelectorAll(LINK_SELECTOR));

    // One chat can contain dozens/hundreds of repeated bot links. Identity
    // normalization is a listing helper, so one anchor is enough there.
    if (isSingleChatRoute() && anchors.length > 1) anchors = anchors.slice(0, 1);
    processAnchors(anchors, reason, true);
  };

  const collectFromRoot = (root, seen, anchors) => {
    if (!(root instanceof Element)) return;
    if (root.matches?.(LINK_SELECTOR) && !seen.has(root)) {
      seen.add(root);
      anchors.push(root);
    }
    root.querySelectorAll?.(LINK_SELECTOR).forEach(anchor => {
      if (seen.has(anchor)) return;
      seen.add(anchor);
      anchors.push(anchor);
    });
  };

  const flushIncremental = () => {
    scheduled = false;
    if (isSingleChatRoute()) {
      pendingRoots.clear();
      return;
    }

    const roots = Array.from(pendingRoots);
    pendingRoots.clear();
    if (!roots.length) return;

    const seen = new Set();
    const anchors = [];
    for (const root of roots) collectFromRoot(root, seen, anchors);
    if (anchors.length) processAnchors(anchors, pendingReason, false);
  };

  const schedule = (reason, root = null) => {
    pendingReason = reason || pendingReason;
    if (root instanceof Element) pendingRoots.add(root);
    if (scheduled) return;
    scheduled = true;
    requestAnimationFrame(flushIncremental);
  };

  window.__dsAndroidListingIdentityRun = fullSweep;
  window.__dsAndroidListingIdentitySchedule = reason => {
    syncObserver();
    if (reason === "load-stop" || reason === "spa-route" || reason === "recheck") {
      fullSweep(reason);
      return;
    }
    schedule(reason);
  };

  const observer = new MutationObserver(records => {
    if (isSingleChatRoute()) return;

    let added = false;
    for (const record of records) {
      if (record.type !== "childList") continue;
      for (const node of record.addedNodes || []) {
        if (!(node instanceof Element)) continue;
        pendingRoots.add(node);
        added = true;
      }
    }
    if (added) schedule("mutation");
  });

  // DS_ANDROID_V072_LISTING_OBSERVER_SCOPE: no subtree observer on
  // active chats. Native React message churn otherwise wakes it constantly.
  // SPA route callbacks already call fullSweep(), which reconnects it when
  // returning to listings. No new polling, observer or background timer.
  let observerActive = false;
  const syncObserver = () => {
    const shouldWatch = !isSingleChatRoute();
    if (!shouldWatch && observerActive) {
      observer.disconnect();
      observerActive = false;
      pendingRoots.clear();
    } else if (shouldWatch && !observerActive) {
      const root = document.documentElement || document.body;
      if (root) {
        observer.observe(root, { childList: true, subtree: true });
        observerActive = true;
      }
    }
  };
  syncObserver();

  window[STATE_KEY] = {
    stats,
    fullSweep,
    disconnect() {
      observer.disconnect();
      pendingRoots.clear();
      delete window[STATE_KEY];
      delete window.__dsAndroidListingIdentityRun;
      delete window.__dsAndroidListingIdentitySchedule;
      delete window.__dsAndroidListingIdentityInstalled;
    }
  };

  fullSweep("install");
})()''',
      );
    } catch (e, stackTrace) {
      if (_shouldPersistDiagnostic('android-listing-identity-helper')) {
        unawaited(
          _appLog.log(
            'AndroidIdentity',
            'Could not install Android listing identity helper',
            level: 'WARN',
            error: e,
            stackTrace: stackTrace,
          ),
        );
      }
    }
  }
  Future<void> _installAndroidEditableClipboardBridge(
    InAppWebViewController controller,
  ) async {
    if (!mounted || !await _isCurrentUrlTrusted(controller) || !mounted) return;
    final showExtra = context.read<AndroidUiService>().extraSelectionCopy;
    try {
      await controller.evaluateJavascript(
        source: r'''(() => {
  const showExtra = __ANDROID_EXTRA_COPY__;
  const STATE_KEY = "__dsAndroidEditableClipboard";
  const STYLE_ID = "ds-android-editable-selection-style";
  const BUTTON_ID = "ds-android-editable-copy-button";

  if (window[STATE_KEY]?.setEnabled) {
    window[STATE_KEY].setEnabled(showExtra);
    return;
  }

  const isEditable = element => {
    if (!(element instanceof Element)) return false;
    if (element instanceof HTMLTextAreaElement) return true;
    if (element instanceof HTMLInputElement) {
      const type = String(element.type || "text").toLowerCase();
      return ["", "text", "search", "url", "email", "tel"].includes(type);
    }
    return element.isContentEditable ||
      element.getAttribute("contenteditable") === "true" ||
      element.getAttribute("contenteditable") === "plaintext-only";
  };

  const selectedText = element => {
    if (!isEditable(element)) return "";

    if (
      element instanceof HTMLTextAreaElement ||
      element instanceof HTMLInputElement
    ) {
      const start = Number(element.selectionStart);
      const end = Number(element.selectionEnd);
      if (!Number.isFinite(start) || !Number.isFinite(end) || end <= start) {
        return "";
      }
      return String(element.value || "").slice(start, end);
    }

    try {
      const selection = window.getSelection();
      if (!selection || selection.rangeCount < 1 || selection.isCollapsed) {
        return "";
      }
      const range = selection.getRangeAt(0);
      if (!element.contains(range.commonAncestorContainer)) return "";
      return String(selection.toString() || "");
    } catch {
      return "";
    }
  };

  const nativeCopy = async text => {
    const value = String(text || "");
    if (!value) return false;

    try {
      const result = await window.flutter_inappwebview?.callHandler(
        "copyToClipboard",
        value
      );
      if (result === true || result?.ok === true) return true;
    } catch {}

    try {
      await navigator.clipboard.writeText(value);
      return true;
    } catch {}

    return false;
  };

  const ensureStyle = () => {
    if (document.getElementById(STYLE_ID)) return;
    const style = document.createElement("style");
    style.id = STYLE_ID;
    style.textContent = `
      textarea,
      input[type="text"],
      input[type="search"],
      input[type="url"],
      input[type="email"],
      input[type="tel"],
      input:not([type]),
      [contenteditable="true"],
      [contenteditable="plaintext-only"] {
        -webkit-user-select: text !important;
        user-select: text !important;
      }

      #${BUTTON_ID} {
        position: fixed !important;
        right: auto !important;
        bottom: auto !important;
        z-index: 2147483647 !important;
        min-height: 38px !important;
        padding: 7px 13px !important;
        border: 1px solid rgba(255,255,255,.30) !important;
        border-radius: 999px !important;
        background: rgba(35,35,42,.96) !important;
        color: white !important;
        box-shadow: 0 4px 16px rgba(0,0,0,.38) !important;
        font: 600 13px/1.2 system-ui, sans-serif !important;
        touch-action: manipulation !important;
      }
    `;
    (document.head || document.documentElement).appendChild(style);
  };

  const removeButton = () => {
    document.getElementById(BUTTON_ID)?.remove();
  };

  let hideTimer = 0;
  let enabled = showExtra;
  // Native selection handles/action mode are outside DOM geometry. Keep the
  // supplement far from the whole edited field; hide if no safe area exists.
  const position = active => {
    const r = active.getBoundingClientRect(), v = window.visualViewport;
    const top = v?.offsetTop || 0, left = v?.offsetLeft || 0;
    const width = v?.width || window.innerWidth, height = v?.height || window.innerHeight;
    if (width < 180 || height < 200) return null;
    const x = Math.round(left + width - 94);
    for (const y of [Math.round(top+70), Math.round(top+height-65)]) {
      if (y+40 > top+height-12 || !(y+40 < r.top-100 || y > r.bottom+100)) continue;
      const element = document.elementFromPoint(x+35,y+19);
      if (element?.closest?.('button,a,input,textarea,[contenteditable=true],[role=button]') && element.id !== BUTTON_ID) continue;
      return {x,y};
    }
    return null;
  };

  const refresh = () => {
    clearTimeout(hideTimer);
    const active = document.activeElement;
    const text = selectedText(active);

    const point = enabled && text ? position(active) : null;
    if (!point) {
      removeButton();
      return;
    }

    let button = document.getElementById(BUTTON_ID);
    if (!button) {
      button = document.createElement("button");
      button.id = BUTTON_ID;
      button.type = "button";
      button.textContent = "Copy";
      button.setAttribute("aria-label", "Copy selected text");

      button.addEventListener("pointerdown", event => {
        event.preventDefault();
        event.stopPropagation();
      }, true);

      button.addEventListener("click", async event => {
        event.preventDefault();
        event.stopPropagation();

        const value = selectedText(document.activeElement);
        if (!value) {
          removeButton();
          return;
        }

        if (await nativeCopy(value)) {
          button.textContent = "Copied";
          hideTimer = setTimeout(removeButton, 700);
        } else {
          button.textContent = "Copy failed";
          hideTimer = setTimeout(removeButton, 1100);
        }
      }, true);

      document.documentElement.appendChild(button);
    }

    button.style.setProperty("left", point.x+"px", "important");
    button.style.setProperty("top", point.y+"px", "important");
    hideTimer = setTimeout(removeButton, 10000);
  };

  const onCopy = event => {
    const active = document.activeElement;
    if (!isEditable(active)) return;

    const value = selectedText(active);
    if (!value) return;

    event.preventDefault();
    void nativeCopy(value);
    removeButton();
  };

  ensureStyle();

  document.addEventListener("copy", onCopy, true);
  document.addEventListener("selectionchange", refresh, true);
  document.addEventListener("select", refresh, true);
  document.addEventListener("pointerup", event => {
    if (isEditable(event.target) || isEditable(document.activeElement)) {
      setTimeout(refresh, 0);
    }
  }, true);
  document.addEventListener("keyup", event => {
    if (isEditable(event.target)) setTimeout(refresh, 0);
  }, true);

  window.visualViewport?.addEventListener("resize", refresh, {passive:true});
  window.visualViewport?.addEventListener("scroll", refresh, {passive:true});
  window[STATE_KEY] = {
    refresh,
    setEnabled(value) { enabled = value === true; refresh(); },
    copySelection() {
      const value = selectedText(document.activeElement);
      return value ? nativeCopy(value) : Promise.resolve(false);
    }
  };

  refresh();
})()'''.replaceFirst('__ANDROID_EXTRA_COPY__', showExtra.toString()),
      );
    } catch (e, stackTrace) {
      if (_shouldPersistDiagnostic('android-editable-clipboard-install')) {
        unawaited(
          _appLog.log(
            'AndroidClipboard',
            'Could not install Android editable clipboard bridge',
            level: 'WARN',
            error: e,
            stackTrace: stackTrace,
          ),
        );
      }
    }
  }
  Future<void> _installAndroidFocusSafetyGuard(
    InAppWebViewController controller,
  ) async {
    try {
      await controller.evaluateJavascript(
        source: r'''(() => {
  const STATE_KEY = "__dsAndroidFocusSafety";
  const SAFE_HIDE_CLASS = "ds-android-focus-safe-hide";
  const STYLE_ID = "ds-android-focus-safe-style";

  const ROOT_ACTIVE = "ds-focus-mode-active";
  const ROOT_HIDE_TOPBAR = "ds-focus-hide-topbar";
  const ROOT_HIDE_CHAT_HEADER = "ds-focus-hide-chat-header";

  const previous = window[STATE_KEY];
  if (previous?.refresh) {
    previous.refresh();
    return;
  }

  let applying = false;
  let observer = null;
  let nativeObserver = null;
  let refreshTimer = 0;

  const ensureStyle = () => {
    if (document.getElementById(STYLE_ID)) return;
    const style = document.createElement("style");
    style.id = STYLE_ID;
    style.textContent = `
      .${SAFE_HIDE_CLASS} {
        display: none !important;
      }
    `;
    (document.head || document.documentElement).appendChild(style);
  };

  const clearSafeTargets = () => {
    document
      .querySelectorAll(`.${SAFE_HIDE_CLASS}`)
      .forEach(element => element.classList.remove(SAFE_HIDE_CLASS));
  };

  const dangerSelector = [
    "textarea",
    "[contenteditable='true']",
    "[contenteditable='plaintext-only']",
    "button[aria-label='send-message']",
    "button[aria-label='message-dropdown']",
    "div[id^='message-']"
  ].join(",");

  const containsChatContent = element => {
    if (!(element instanceof Element)) return true;
    try { return !!element.querySelector(dangerSelector); }
    catch { return true; }
  };

  const visibleRect = element => {
    if (!(element instanceof HTMLElement)) return null;
    try {
      const style = getComputedStyle(element);
      if (style.display === "none" || style.visibility === "hidden") return null;
      const rect = element.getBoundingClientRect();
      if (rect.width < 20 || rect.height < 20) return null;
      return rect;
    } catch {
      return null;
    }
  };

  const safeHeaderAncestor = (start, requiredSelectors = []) => {
    if (!(start instanceof Element)) return null;

    let best = null;
    let bestScore = -1;
    const viewportWidth = Math.max(1, window.innerWidth || 1);

    for (
      let node = start;
      node && node !== document.body && node.id !== "root";
      node = node.parentElement
    ) {
      const rect = visibleRect(node);
      if (!rect) continue;

      if (
        rect.top < -8 ||
        rect.top > 190 ||
        rect.height > 150 ||
        rect.width > viewportWidth * 1.08 ||
        containsChatContent(node)
      ) {
        if (rect.height > 220 || containsChatContent(node)) break;
        continue;
      }

      let score = 0;
      for (const selector of requiredSelectors) {
        try { if (node.querySelector(selector)) score += 2; } catch {}
      }
      if (rect.width > viewportWidth * 0.45) score += 3;
      if (rect.height >= 36 && rect.height <= 110) score += 2;

      if (score > bestScore) {
        best = node;
        bestScore = score;
      }
    }

    return best;
  };

  const markSafeGroup = (starts, requiredSelectors) => {
    for (const selector of starts) {
      let start = null;
      try { start = document.querySelector(selector); } catch {}
      if (!start) continue;

      const target = safeHeaderAncestor(start, requiredSelectors);
      if (target) {
        target.classList.add(SAFE_HIDE_CLASS);
        return true;
      }
    }
    return false;
  };

  const markAll = selectors => {
    for (const selector of selectors) {
      try {
        document.querySelectorAll(selector).forEach(element => {
          if (!containsChatContent(element)) {
            element.classList.add(SAFE_HIDE_CLASS);
          }
        });
      } catch {}
    }
  };

  const refresh = () => {
    if (applying) return;
    applying = true;

    try {
      const root = document.documentElement;
      const DS = window.DragonScriptQoL;
      const settings = DS?.state?.settings || {};
      const active =
        root.classList.contains(ROOT_ACTIVE) &&
        !!DS?.isFocusModeActive?.();

      clearSafeTargets();
      if (!active) return;

      // Never let shared desktop ancestor targeting hide a mobile chat/page
      // container. Android supplies safe header targets below.
      root.classList.remove(ROOT_HIDE_TOPBAR, ROOT_HIDE_CHAT_HEADER);

      if (settings.focusHideTopBar !== false) {
        const grouped = markSafeGroup(
          [
            "a[aria-label='avatar']",
            "[data-testid='LocaleSelector']",
            "button[aria-label='notifications']"
          ],
          [
            "a[aria-label='avatar']",
            "[data-testid='LocaleSelector']"
          ]
        );

        if (!grouped) {
          markAll([
            "a[aria-label='avatar']",
            "[data-testid='LocaleSelector']",
            "button[aria-label='notifications']",
            "button[aria-label='theme']"
          ]);
        }
      }

      if (settings.focusHideChatHeader !== false) {
        const grouped = markSafeGroup(
          [
            "a[aria-label='chatbot-profile']",
            "button[aria-label='chat-dropdown']",
            "button[aria-label='ThumbsUp-button']"
          ],
          [
            "a[aria-label='chatbot-profile']",
            "button[aria-label='chat-dropdown']"
          ]
        );

        if (!grouped) {
          markAll([
            "a[aria-label='chatbot-profile']",
            "button[aria-label='chat-dropdown']",
            "button[aria-label='ThumbsUp-button']",
            "[data-testid='ChatModelTierCapabilityGate']"
          ]);
        }
      }
    } finally {
      applying = false;
    }
  };

  const scheduleRefresh = () => {
    clearTimeout(refreshTimer);
    refreshTimer = setTimeout(refresh, 80);
  };

  ensureStyle();

  observer = new MutationObserver(records => {
    if (records.some(record =>
      record.type === "attributes" &&
      record.attributeName === "class"
    )) {
      queueMicrotask(refresh);
    }
  });

  const focusClassRoot = document.documentElement;
  if (focusClassRoot instanceof Node) {
    observer.observe(focusClassRoot, {
      attributes: true,
      attributeFilter: ["class"]
    });
  }

  nativeObserver = new MutationObserver(records => {
    const DS = window.DragonScriptQoL;
    if (!DS?.isFocusModeActive?.()) return;
    if (!records.some(record =>
      record.addedNodes?.length || record.removedNodes?.length
    )) return;
    scheduleRefresh();
  });

  if (document.body) {
    nativeObserver.observe(document.body, {
      childList: true,
      subtree: true
    });
  }

  window[STATE_KEY] = {
    refresh,
    disconnect() {
      observer?.disconnect();
      nativeObserver?.disconnect();
      observer = null;
      nativeObserver = null;
      clearTimeout(refreshTimer);
      clearSafeTargets();
      document.getElementById(STYLE_ID)?.remove();
      delete window[STATE_KEY];
    }
  };

  refresh();
})()''',
      );
    } catch (e, stackTrace) {
      if (_shouldPersistDiagnostic('android-focus-safety-install')) {
        unawaited(
          _appLog.log(
            'AndroidFocusMode',
            'Could not install Android Focus Mode safety guard',
            level: 'WARN',
            error: e,
            stackTrace: stackTrace,
          ),
        );
      }
    }
  }
  // DS_ANDROID_STARTUP_INJECTION_RECOVERY_V1: a successful JS evaluation
  // is not evidence that the QoL runtime, main scheduler and bridge started.
  // Only bounded settling checks; no interval, DOM scan, or reinjection.
  Future<bool> _verifyQolReadiness(
    InAppWebViewController controller,
    String token, {
    bool allowSettling = false,
  }) async {
    final key = _webViewKey;
    final nav = _navigationSequence;
    bool current() => mounted && key == _webViewKey && nav == _navigationSequence &&
        _ownsForeground && _appIsResumed && controller == _webController && !_rendererExitBlocksCurrentWebView;
    final attempts = allowSettling ? 3 : 1;
    for (var attempt = 0; attempt < attempts; attempt++) {
      if (!current()) return false;
      try {
        final raw = await controller.evaluateJavascript(source: r'''(() => JSON.stringify({
          token: String(window.__spicyChatQolAndroidDocumentToken || ''),
          injected: window.__spicyChatQolAndroidInjected ===
            window.__spicyChatQolAndroidDocumentToken,
          bridge: typeof window.__dsAndroidDispatchRuntimeMessage === 'function',
          qol: !!window.DragonScriptQoL,
          diagnostic: window.DragonScriptQoL?.__diagnosticProtocolInstalled === true,
          main: typeof window.DragonScriptQoL?.getLoadedChatMessageCount === 'function',
          // v0.2.94 exposes a reliable end-to-end startup stage. Older
          // v0.2.93 falls back to the diagnostic + main-runtime check.
          startupStage: String(window.DragonScriptQoL?.runtimeStartup?.stage || ''),
          hasStartup: typeof window.DragonScriptQoL?.getRuntimeStartup === 'function'
        }))()''').timeout(const Duration(seconds: 3));
        final decoded = raw is String ? jsonDecode(raw) : raw;
        if (!current()) return false;
        if (decoded is Map && decoded['token'] == token) {
          _lastStartupStage = const {'core-loaded','waiting-for-modules','main-registered','loading-state','state-loaded','ready','loading','disabled','worker','missing-modules','error'}.contains(decoded['startupStage']) ? decoded['startupStage'].toString() : 'unknown';
          _lastInjectionBridgeReady = decoded['bridge'] == true;
          _lastInjectionQolPresent = decoded['qol'] == true;
          final runtimeReady = decoded['hasStartup'] == true
              ? decoded['startupStage'] == 'ready'
              : decoded['diagnostic'] == true && decoded['main'] == true;
          if (decoded['injected'] == true &&
              _lastInjectionBridgeReady == true &&
              _lastInjectionQolPresent == true && runtimeReady) {
            _lastInjectionVerified = true;
            unawaited(_prepareDraftRestoration(controller));
            unawaited(_resumePendingCloudSync(controller));
            widget._host?._scheduleOpenedMembership();
            final host = widget._host;
            if (host != null) {
              widget._slot?.seenStorageRevision = host._storageRevision;
              if (host._incomingLink != null && _foregroundBridge) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _foregroundBridge) unawaited(host._receiveIncomingLink());
                });
              }
            }
            return true;
          }
        } else {
          _lastInjectionBridgeReady = false;
          _lastInjectionQolPresent = false;
        }
      } catch (_) {
        if (!current()) return false;
        _lastInjectionBridgeReady = null;
        _lastInjectionQolPresent = null;
      }
      if (attempt + 1 < attempts) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
    if (current()) _lastInjectionVerified = false;
    return false;
  }

  Future<bool> _injectScripts(InAppWebViewController controller, {bool forceVerify = false}) async {
    if (!widget.bundleService.runtimeEnabled) {
      if (!mounted || !_ownsForeground || !_slotAlive || _rendererExitBlocksCurrentWebView) return false;
      final url = await controller.getUrl().timeout(const Duration(seconds: 3));
      if (!mounted || url == null || !_isSpicyChat(url)) return false;
      _lastStartupStage = 'disabled';
      // Native features are independent of extension injection.
      await _installAndroidEditableClipboardBridge(controller);
      return true;
    }
    if (!_ownsForeground || !_slotAlive) return false;
    final key = _webViewKey;
    final nav = _navigationSequence;
    bool current() => mounted && key == _webViewKey && nav == _navigationSequence &&
        !_rendererExitBlocksCurrentWebView;
    final url = await controller.getUrl().timeout(const Duration(seconds: 3));
    if (!current()) return false;
    if (url == null || !_isSpicyChat(url)) return false;

    // A page-global document token survives SPA navigation but disappears on
    // a true reload/new document. This prevents repeated evaluation of the
    // full 80+ script bundle when Android fires duplicate onLoadStop events.
    final rawToken = await controller.evaluateJavascript(
      source: r'''(() => {
        if (!window.__spicyChatQolAndroidDocumentToken) {
          const origin = Math.round(
            performance.timeOrigin ||
            performance.timing?.navigationStart ||
            Date.now()
          );
          window.__spicyChatQolAndroidDocumentToken =
            String(origin) + '-' + Math.random().toString(36).slice(2, 9);
        }
        const token = window.__spicyChatQolAndroidDocumentToken;
        return JSON.stringify({
          token,
          alreadyInjected: window.__spicyChatQolAndroidInjected === token,
          attemptStarted: window.__spicyChatQolAndroidInjectionAttempted === token
        });
      })()''',
    );

    Map<String, dynamic>? tokenInfo;
    if (rawToken is String && rawToken.isNotEmpty) {
      final decoded = jsonDecode(rawToken);
      if (decoded is Map) tokenInfo = Map<String, dynamic>.from(decoded);
    } else if (rawToken is Map) {
      tokenInfo = Map<String, dynamic>.from(rawToken);
    }

    if (!current()) return false;
    final token = tokenInfo?['token']?.toString() ?? '';
    if (token.isEmpty) {
      throw StateError('Could not determine WebView document token');
    }

    if (_injectionInProgressToken == token) return false;
    if (!forceVerify && tokenInfo?['alreadyInjected'] == true &&
        _lastInjectedDocumentToken == token && _lastInjectionVerified) {
      return true;
    }
    if (tokenInfo?['alreadyInjected'] == true ||
        tokenInfo?['attemptStarted'] == true ||
        _lastInjectedDocumentToken == token) {
      // A partial bundle attempt may already have installed observers.
      // Never run it twice in one document, even when readiness failed.
      return _verifyQolReadiness(controller, token, allowSettling: true);
    }
    _injectionInProgressToken = token;
    _documentQolVersion = widget.bundleService.extensionVersion;
    _startupNativeAdmissionRetries = 0;
    _exportModalVisible = false;
    _exportModalSequence = 0;
    _lastInjectionVerified = false;
    final started = DateTime.now();
    final bridgeClock = Stopwatch()..start();
    try {
      // Publish Android wrapper identity/capabilities before any normal QoL
      // script executes. The real WebView UA is also left intact.
      await controller.evaluateJavascript(
        source: r'''(() => {
          window.__spicyChatQolAndroidApp = true;
          window.__spicyChatQolAndroidWebView = true;
          window.__spicyChatQolAndroidCapabilities = Object.freeze({
            dedicatedApp: true,
            singleWebView: true, // legacy desktop-helper compatibility flag
            retainedChatWebViews: true,
            browserTabs: false,
            backgroundTabs: false,
            backgroundAlarms: false,
            nativeFileSave: true,
            nativeFilePicker: true,
            creatorToolsIntegration: false,
            lorebookImportCheckpoints: true,
            lorebookCaptureCheckpoints: true,
            chatExportCheckpoints: false,
            androidChatTabs: true,
            listingIdentityNormalization: true
          });
          try {
            document.documentElement?.setAttribute(
              "data-spicychat-qol-android",
              "1"
            );
          } catch {}
        })();''',
      );
      await _publishLiveLifecycle();
      // A document recreated while Options is open must not start main sync.
      await controller.evaluateJavascript(source: 'window.__dsAndroidOptionsSyncPaused = $_optionsPageOpen;');
      _lastInjectionBridgeMs = bridgeClock.elapsedMilliseconds;
      final preflightClock = Stopwatch()..start();
      await _installAndroidViewportWidthGuard(controller);
      await _installAndroidListingIdentityHelper(controller);
      _lastInjectionPreflightMs = preflightClock.elapsedMilliseconds;

      // Mark the injection ATTEMPT before evaluating QoL scripts.
      // If evaluation fails midway, never repeat this bundle on a live chat.
      final attemptMark = await controller.evaluateJavascript(source: r'''(() => {
        const expected = __EXPECTED__;
        if (window.__spicyChatQolAndroidDocumentToken !== expected) return false;
        window.__spicyChatQolAndroidInjectionAttempted = expected;
        return true;
      })()'''.replaceFirst('__EXPECTED__', jsonEncode(token)));
      if (attemptMark != true && attemptMark != 'true') {
        throw StateError('WebView document changed before QoL injection');
      }

      // Timing only. Preserve the extension's original script order.
      if (!current()) return false;
      final cssStart = DateTime.now();
      await controller.evaluateJavascript(
        source: widget.bundleService.cssInjectionScript,
      );
      final cssMs = DateTime.now().difference(cssStart).inMilliseconds;
      if (!current()) return false;
      final jsStart = DateTime.now();
      if (_documentQolVersion != widget.bundleService.extensionVersion) return false;
      await controller.evaluateJavascript(source: widget.bundleService.jsBundle);
      if (!current()) return false;
      await _installAndroidListingLongTaskMetrics(controller);
      final jsMs = DateTime.now().difference(jsStart).inMilliseconds;

      // Shared Focus Mode uses desktop-oriented ancestor targeting. Install a
      // lightweight Android guard after the shared bundle exists so mobile
      // Focus Mode cannot hide the entire chat/composer container.
      await _installAndroidFocusSafetyGuard(controller);

      // Keep normal Android selection UI, but make the final copy operation
      // use Flutter's native clipboard when System WebView refuses to copy.
      await _installAndroidEditableClipboardBridge(controller);

      // Android-only Save & Stay marker. Delegated click handling keeps
      // working when QoL recreates the editor toolbar dynamically.
      await controller.evaluateJavascript(
        source: r'''(() => {
          if (window.__dsAndroidSaveStayHistoryHookInstalled) return;
          window.__dsAndroidSaveStayHistoryHookInstalled = true;

          document.addEventListener("click", event => {
            const target =
              event.target instanceof Element
                ? event.target
                : event.target?.parentElement;
            const button = target?.closest?.(
              ".ds-bot-editor-save-actions button"
            );
            if (!button) return;

            const text = String(button.textContent || "")
              .replace(/\s+/g, " ")
              .trim();

            if (!/^Save\s*&\s*Stay$/i.test(text)) return;

            window.flutter_inappwebview
              ?.callHandler("androidSaveStayStarted")
              .catch(() => {});
          }, true);
        })()''',
      );

      // Android-owned gesture layer. This stays outside the extension bundle
      // so desktop releases never need Android-specific touch handling.
      try {
        _androidMessageLongPressSource ??= await rootBundle.loadString(
          'assets/js/android-message-longpress.js',
        );
        await controller.evaluateJavascript(
          source: _androidMessageLongPressSource!,
        );
      } catch (e, stackTrace) {
        unawaited(
          _appLog.log(
            'AndroidGesture',
            'Could not inject Android message long-press support',
            level: 'ERROR',
            error: e,
            stackTrace: stackTrace,
          ),
        );
      }

      // Refuse to mark another document injected if navigation changed while
      // the long bundle was being evaluated.
      if (!current()) return false;
      final mark = await controller.evaluateJavascript(source: r'''(() => {
        const expected = __EXPECTED__;
        if (window.__spicyChatQolAndroidDocumentToken !== expected) return false;
        window.__spicyChatQolAndroidInjected = expected;
        return true;
      })()'''.replaceFirst('__EXPECTED__', jsonEncode(token)));
      if (mark != true && mark != 'true') {
        throw StateError('WebView document changed during QoL injection');
      }
      if (!current()) return false;
      _lastInjectedDocumentToken = token;
      final readinessClock = Stopwatch()..start();
      final verified = await _verifyQolReadiness(controller, token,
          allowSettling: true);
      if (!current()) return false;
      _lastInjectionReadyMs = readinessClock.elapsedMilliseconds;
      final elapsed = DateTime.now().difference(started).inMilliseconds;
      // This value is diagnostic-only and is never persisted in website storage.
      final timing = <String, dynamic>{
        'totalMs': elapsed,
        'cssMs': cssMs,
        'jsMs': jsMs,
        'bridgeMs': _lastInjectionBridgeMs,
        'preflightMs': _lastInjectionPreflightMs,
        'readinessMs': _lastInjectionReadyMs,
        'bridgeReady': _lastInjectionBridgeReady,
        'qolPresent': _lastInjectionQolPresent,
        'sourceChars': widget.bundleService.jsBundle.length,
        'version': widget.bundleService.extensionVersion,
      };
      try {
        await controller.evaluateJavascript(
          source: 'window.__dsAndroidQolInjectionMetrics = ${jsonEncode(timing)};',
        );
      } catch (_) {
        // A failed metrics write must never break an otherwise healthy chat.
      }
      unawaited(
        _appLog.log(
          'Injection',
          'QoL bundle ${verified ? "ready" : "evaluated but NOT READY"} '
          'for document=$token in ${elapsed}ms '
          '(bridge=${_lastInjectionBridgeMs ?? -1}ms, '
          'preflight=${_lastInjectionPreflightMs ?? -1}ms, '
          'css=${cssMs}ms, js=${jsMs}ms, '
          'readiness=${_lastInjectionReadyMs ?? -1}ms, '
          'bridgeReady=${_lastInjectionBridgeReady ?? "unknown"}, '
          'qolPresent=${_lastInjectionQolPresent ?? "unknown"}); '
          'route=${_isChatUrl(_lastKnownUrl) ? "chat" : "other"}',
          level: verified ? 'INFO' : 'WARN',
        ),
      );
      return verified;
    } finally {
      if (_injectionInProgressToken == token) {
        _injectionInProgressToken = null;
      }
    }
  }


  // DS_ANDROID_20261116_FAVORITES_GEOMETRY: read-only, route-scoped, one-shot.
  // No polling, DOM writes, bot names, account IDs or screenshot capture.
  int _favoritesLayoutDiagnosticGeneration = 0;

  void _scheduleFavoritesLayoutDiagnostic(String trigger) {
    if (!_appIsResumed || !_lastKnownUrl.contains('/favorite-bots')) {
      return;
    }
    final generation = ++_favoritesLayoutDiagnosticGeneration;
    Future<void>.delayed(const Duration(milliseconds: 1600), () async {
      if (!mounted || !_appIsResumed ||
          generation != _favoritesLayoutDiagnosticGeneration ||
          !_lastKnownUrl.contains('/favorite-bots')) {
        return;
      }
      final controller = _webController;
      if (controller == null) {
        return;
      }
      try {
        final raw = await controller.evaluateJavascript(source: r'''(() => {
          if (!/^\/favorite-bots(?:\/|$)/.test(location.pathname)) return '{}';
          const root = document.querySelector('[data-testid="SearchClientCharacterListing"]');
          if (!root) return JSON.stringify({offscreen:false, listingMounted:false});
          const vw = Math.max(1, document.documentElement.clientWidth || innerWidth);
          const rect = el => {
            const r = el.getBoundingClientRect();
            return {left:Math.round(r.left),right:Math.round(r.right),
              width:Math.round(r.width),height:Math.round(r.height)};
          };
          const cardLinks = Array.from(root.querySelectorAll(
            '[data-testid="CharacterCard"],a[href*="/chatbot/"],a[href*="/chat/"]'
          )).slice(0, 48).map(el => el.getBoundingClientRect())
            .filter(r => r.width > 12 && r.height > 12);
          const left = cardLinks.length ? Math.min(...cardLinks.map(r => r.left)) : -1;
          const right = cardLinks.length ? Math.max(...cardLinks.map(r => r.right)) : -1;
          const listingRect = rect(root);
          const overflowing = root.scrollWidth > root.clientWidth + 36 || right > vw + 36;
          const offscreen = cardLinks.length > 0 && overflowing &&
            (left > vw * .56 || (right > vw * 1.55 && left > vw * .30));
          return JSON.stringify({offscreen, listingMounted:true, viewport:vw,
            root:listingRect, visibleCardsMeasured:cardLinks.length,
            cardsLeft:Math.round(left), cardsRight:Math.round(right),
            rootScrollWidth:root.scrollWidth,rootClientWidth:root.clientWidth,
            nativeMobileCorrection:!!root.querySelector('[data-ds-mobile-listing-fix="1"]') ||
              root.hasAttribute('data-ds-mobile-listing-fix'),
            nativeBodyFound:!!root.querySelector('[data-testid="SearchClientCharacterListingBody"]')});
        })()''');
        final parsed = raw is String ? jsonDecode(raw) : raw;
        if (parsed is! Map) {
          return;
        }
        final details = Map<String, dynamic>.from(parsed);
        if (details['offscreen'] != true) {
          return;
        }
        if (!_shouldPersistDiagnostic('favorites-layout-offscreen')) {
          return;
        }
        unawaited(_appLog.log('FavoritesLayout',
          'Off-screen Favorites detected ($trigger): ${jsonEncode(details)}',
          level: 'WARN'));
      } catch (error, stackTrace) {
        if (_shouldPersistDiagnostic('favorites-layout-check-failed')) {
          unawaited(_appLog.log('FavoritesLayout',
            'Read-only Favorites geometry check failed', level: 'WARN',
            error: error, stackTrace: stackTrace));
        }
      }
    });
  }

  void _scheduleVisualGuardForCurrentPage(String trigger) {
    if (!_appIsResumed || !_isChatUrl(_lastKnownUrl)) return;

    final now = DateTime.now();
    if (_lastVisualGuardAt != null &&
        now.difference(_lastVisualGuardAt!) <
            const Duration(milliseconds: 900)) {
      return;
    }
    _lastVisualGuardAt = now;

    final generation = ++_visualGuardGeneration;
    for (final delay in const [
      Duration(milliseconds: 900),
      Duration(seconds: 3),
    ]) {
      Future<void>.delayed(delay, () async {
        if (!mounted ||
            !_appIsResumed ||
            generation != _visualGuardGeneration ||
            !_isChatUrl(_lastKnownUrl)) {
          return;
        }
        await _runVisualGuard(trigger: '$trigger-${delay.inMilliseconds}ms');
      });
    }
  }

  Future<void> _runVisualGuard({required String trigger}) async {
    final controller = _webController;
    if (controller == null) return;

    try {
      final raw = await controller.evaluateJavascript(
        source: r'''(() => {
          const vw = Math.max(1, window.innerWidth || 1);
          const vh = Math.max(1, window.innerHeight || 1);
          const all = Array.from(document.querySelectorAll('img[src*="/avatars/"]'));
          const visible = all.filter(img => {
            const r = img.getBoundingClientRect();
            return r.width > 1 && r.height > 1;
          });

          const suspicious = visible.filter(img => {
            const r = img.getBoundingClientRect();
            return r.width > vw * 1.15 ||
              r.height > Math.max(700, vh * 0.9);
          });

          const rows = suspicious.slice(0, 6).map(img => {
            const before = img.getBoundingClientRect();
            let path = '';
            try {
              path = new URL(img.currentSrc || img.src, location.href).pathname;
            } catch (_) {
              path = String(img.currentSrc || img.src || '').slice(0, 180);
            }

            const sameLargeSourceCount = suspicious.filter(other =>
              (other.currentSrc || other.src) === (img.currentSrc || img.src)
            ).length;

            // Only clamp clearly impossible avatar geometry. Normal profile
            // heroes/cards stay untouched.
            img.dataset.dsAndroidVisualGuard = '1';
            img.style.setProperty('max-width', 'min(100%, 420px)', 'important');
            img.style.setProperty('max-height', '55vh', 'important');
            img.style.setProperty('width', 'auto', 'important');
            img.style.setProperty('height', 'auto', 'important');
            img.style.setProperty('object-fit', 'cover', 'important');

            const after = img.getBoundingClientRect();
            return {
              path: path.slice(0, 180),
              beforeWidth: Math.round(before.width),
              beforeHeight: Math.round(before.height),
              afterWidth: Math.round(after.width),
              afterHeight: Math.round(after.height),
              sameLargeSourceCount
            };
          });

          return JSON.stringify({
            href: location.href,
            viewportWidth: Math.round(vw),
            viewportHeight: Math.round(vh),
            avatarCount: all.length,
            suspiciousCount: suspicious.length,
            rows
          });
        })()''',
      );

      Map<String, dynamic>? result;
      if (raw is String && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) result = Map<String, dynamic>.from(decoded);
      } else if (raw is Map) {
        result = Map<String, dynamic>.from(raw);
      }

      if (result == null) return;
      final count = result['suspiciousCount'];
      if (count is num && count > 0) {
        unawaited(
          _appLog.log(
            'VisualGuard',
            'Oversized avatar geometry detected/fixed ($trigger): ${jsonEncode(result)}',
            level: 'WARN',
          ),
        );
      }
    } catch (e, stackTrace) {
      if (_shouldPersistDiagnostic('visual-guard-error')) {
        unawaited(
          _appLog.log(
            'VisualGuard',
            'Visual guard check failed ($trigger)',
            level: 'WARN',
            error: e,
            stackTrace: stackTrace,
          ),
        );
      }
    }
  }

  Future<bool> _pushSettingsToWebView() async {
    final slot = widget._slot;
    final host = widget._host;
    if (slot != null) slot.needsFullStorageRefresh = true;
    if (_storageRefreshRunning) {
      _storageRefreshAgain = true;
      return false;
    }
    _storageRefreshRunning = true;
    var verified = false;
    try {
      // One follow-up when new commits overlap the refresh. Keep the pending
      // fallback after any unconfirmed read instead of silently losing it.
      for (var attempt = 0; attempt < 2; attempt++) {
        _storageRefreshAgain = false;
        final controller = _webController;
        final id = _liveDocumentId;
        final nav = _navigationSequence, epoch = _liveLifecycleEpoch;
        final revision = host?._storageRevision ?? 0;
        bool current() => mounted && _slotAlive && _foregroundBridge &&
            !_rendererExitBlocksCurrentWebView && controller == _webController &&
            nav == _navigationSequence && epoch == _liveLifecycleEpoch && id == _liveDocumentId;
        if (controller == null || id == null || !current()) break;
        var acknowledged = false;
        try {
          final result = await controller.callAsyncJavaScript(functionBody: '''
            const id = ${jsonEncode(id)}, epoch = $epoch;
            const current = () => {
              const state = window.__dsAndroidTabLifecycle;
              return state?.instanceId === id && state.epoch === epoch &&
                state.foreground && state.appVisible && !state.handoff;
            };
            if (!current()) return false;
            const DS = window.DragonScriptQoL;
            if (typeof DS?.loadState !== "function") return false;
            try {
              await DS.loadState();
              if (!current()) return false;
              DS.setForegroundChecksSuspended?.(false);
              DS.state.openedImportRevision = -1;
              DS.scheduleAutomaticPersonaAssignment?.();
              DS.scheduleRun?.({immediate:true, priority:"critical", source:"android-native-storage-sync"});
              window.__dsQolAndroidRecheckSyncSchedule?.();
              return true;
            } catch (_) { return false; }
          ''').timeout(const Duration(seconds: 15));
          acknowledged = result?.error == null && result?.value == true;
        } catch (_) { /* A timeout is not a successful refresh. */ }
        verified = acceptsAndroidRestore(acknowledged: acknowledged, current: current(),
            requestedRevision: revision, actualRevision: host?._storageRevision ?? 0);
        if (verified && !_storageRefreshAgain) {
          if (slot != null) {
            slot.needsFullStorageRefresh = false;
            slot.dirtyStorageKeys.clear();
            slot.seenStorageRevision = revision;
          }
          break;
        }
        verified = false;
        if (!current() || (!_storageRefreshAgain && revision == (host?._storageRevision ?? 0))) break;
      }
    } finally {
      _storageRefreshRunning = false;
      if (!verified && slot != null && _slotAlive) slot.needsFullStorageRefresh = true;
    }
    if (!verified && mounted) {
      unawaited(_appLog.log('AndroidStorageSync', 'Full shared-state refresh unconfirmed; fallback retained', level: 'WARN'));
    }
    return verified;
  }

  _NativeFilePayload? _decodeNativeFilePayload(List<dynamic> args) {
    if (args.isEmpty) return null;

    dynamic raw = args.first;
    if (raw is String) {
      try {
        raw = jsonDecode(raw);
      } catch (_) {
        return null;
      }
    }
    if (raw is! Map) return null;

    final data = Map<String, dynamic>.from(raw);
    final filename = _safeNativeFilename(
      data['filename'] ?? data['fileName'],
      fallback: 'spicychat-qol-export.txt',
    );

    Uint8List bytes;
    final encoded = data['base64'];
    if (encoded is String && encoded.trim().isNotEmpty) {
      try {
        final clean = encoded.contains(',')
            ? encoded.substring(encoded.indexOf(',') + 1)
            : encoded;
        bytes = Uint8List.fromList(base64Decode(clean));
      } catch (_) {
        // DS_ANDROID_20261116_BINARY_EXPORT_FAIL_CLOSED:
        // Never write fallback text bytes under a corrupt binary filename.
        return null;
      }
    } else {
      bytes = Uint8List.fromList(
        utf8.encode('${data['text'] ?? data['content'] ?? ''}'),
      );
    }

    return _NativeFilePayload(filename: filename, bytes: bytes);
  }

  String _safeNativeFilename(dynamic value, {required String fallback}) {
    var filename = (value ?? '').toString().trim();
    if (filename.isEmpty) filename = fallback;

    filename = filename
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '-')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (filename.isEmpty) return fallback;
    if (filename.length > 140) {
      final dot = filename.lastIndexOf('.');
      final suffix = dot > 0 && filename.length - dot <= 12
          ? filename.substring(dot)
          : '';
      final keep = 140 - suffix.length;
      filename = '${filename.substring(0, keep)}$suffix';
    }
    return filename;
  }

  // DS_ANDROID_V062_VERIFIED_EXPORT: same SAF readback path as verified App Logs.
  Future<Map<String, dynamic>> _saveNativeFile({
    required Uint8List bytes,
    required String filename,
    required String dialogTitle,
    String mimeType = 'application/octet-stream',
  }) async {
    if (!_foregroundBridge) return {'ok': false, 'error': 'foreground-tab-required'};
    if (_nativeSaveBusy) return {'ok': false, 'error': 'save-busy'};
    if (bytes.isEmpty) return {'ok': false, 'error': 'empty-file', 'bytes': 0};
    _nativeSaveBusy = true;
    try {
      final safe = _safeNativeFilename(filename, fallback: 'spicychat-qol-export.txt');
      final lower = safe.toLowerCase();
      final inferredMime = lower.endsWith('.zip')
          ? 'application/zip'
          : lower.endsWith('.gz')
          ? 'application/gzip'
          : lower.endsWith('.txt') ? 'text/plain'
          : lower.endsWith('.json') ? 'application/json'
          : 'application/octet-stream';
      final mime = mimeType == 'application/octet-stream'
          ? inferredMime : mimeType;
      final encodedBytes = bytes.length > 256 * 1024
          ? await compute(base64Encode, bytes)
          : base64Encode(bytes);
      final native = await const MethodChannel('uk.drache.spicychatqol/app_info')
          .invokeMapMethod<String, dynamic>('saveVerifiedFile', {
        'filename': safe,
        'mimeType': mime,
        'base64': encodedBytes,
      });
      if (native?['canceled'] == true) return {'ok': false, 'canceled': true};
      if (native?['ok'] != true || native?['verified'] != true ||
          native?['bytes'] != bytes.length) {
        return {'ok': false, 'error': native?['error'] ?? 'save-unverified',
            'bytes': native?['bytes'] ?? 0};
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved $safe (${bytes.length} bytes)')),
        );
      }
      return {
        'ok': true, 'success': true, 'verified': true,
        'bytes': bytes.length, 'bytesWritten': bytes.length,
        'savedBytes': bytes.length, 'fileSize': bytes.length,
        'filename': safe, 'name': safe,
        if (native?['uri'] is String) 'uri': native?['uri'],
      };
    } catch (e) {
      debugPrint('[Native Save] Error: $e');
      return {'ok': false, 'error': e.toString()};
    } finally {
      _nativeSaveBusy = false;
    }
  }

  // DS_ANDROID_V066_VERIFIED_RESULT: preserve text file MIME for Support,
  // JSON, HTML, Markdown, and ordinary TXT exports.
  String _nativeTextMime(String filename) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('.json')) return 'application/json;charset=utf-8';
    if (lower.endsWith('.html') || lower.endsWith('.htm')) {
      return 'text/html;charset=utf-8';
    }
    if (lower.endsWith('.md')) return 'text/markdown;charset=utf-8';
    return 'text/plain;charset=utf-8';
  }

  Future<Map<String, dynamic>> _exportChatText(
    String text, String filename, {String? mimeType}
  ) async {
    return _saveNativeFile(
      bytes: Uint8List.fromList(utf8.encode(text)),
      filename: filename,
      dialogTitle: 'Save Export',
      mimeType: mimeType ?? _nativeTextMime(filename),
    );
  }

  // ── Backup Import ──────────────────────────────────────────

  Future<void> _restoreBackupText(String content, {required String source}) async {
    try {
      final decoded = jsonDecode(content.trim());
      if (decoded is! Map) {
        throw const FormatException('The backup must be a JSON object.');
      }

      final backup = Map<String, dynamic>.from(decoded);
      final settingsService = Provider.of<SettingsService>(
        context,
        listen: false,
      );
      await settingsService.importFullBackup(backup);
      await _pushSettingsToWebView();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Backup restored from $source (${backup.keys.length} keys imported)',
            ),
          ),
        );
      }
    } catch (e) {
      debugPrint('[Import] Error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Import failed: $e')),
        );
      }
    }
  }

  // Kept for native file backup import; currently not called by the screen.
  // ignore: unused_element
  Future<void> _importBackup() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json', 'txt', 'qol', 'backup'],
        withData: true,
      );

      if (result == null || result.files.isEmpty) return;

      final picked = result.files.single;
      String content;
      if (picked.bytes != null) {
        content = utf8.decode(picked.bytes!);
      } else if (picked.path != null) {
        content = await File(picked.path!).readAsString();
      } else {
        throw const FileSystemException('The selected file could not be read.');
      }

      await _restoreBackupText(content, source: 'file');
    } catch (e) {
      debugPrint('[File Import] Error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('File import failed: $e')),
        );
      }
    }
  }

  // Kept for native clipboard backup import; currently not called by the screen.
  // ignore: unused_element
  Future<void> _pasteBackup() async {
    final clipboard = await Clipboard.getData(Clipboard.kTextPlain);
    final controller = TextEditingController(text: clipboard?.text ?? '');

    if (!mounted) return;
    final pasted = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Paste Backup JSON'),
        content: SizedBox(
          width: double.maxFinite,
          child: TextField(
            controller: controller,
            minLines: 8,
            maxLines: 16,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              hintText: 'Paste the full backup JSON here',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('Import'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (pasted == null || pasted.trim().isEmpty) return;
    await _restoreBackupText(pasted, source: 'pasted text');
  }

  // Kept for native backup clipboard export; currently not called by the screen.
  // ignore: unused_element
  Future<void> _copyFullBackup() async {
    try {
      final settingsService = Provider.of<SettingsService>(
        context,
        listen: false,
      );
      await Clipboard.setData(
        ClipboardData(text: settingsService.exportFullBackup()),
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Full backup copied to clipboard')),
        );
      }
    } catch (e) {
      debugPrint('[Backup Copy] Error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Copy failed: $e')),
        );
      }
    }
  }

  // ── Backup Export ──────────────────────────────────────────

  // Kept for native backup file export; currently not called by the screen.
  // ignore: unused_element
  Future<void> _exportFullBackup() async {
    try {
      final settingsService = Provider.of<SettingsService>(
        context,
        listen: false,
      );
      final jsonStr = settingsService.exportFullBackup();

      final timestamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .split('.')
          .first;
      final defaultFilename = 'spicychat-qol-backup-$timestamp.json';

      final outputFile = await FilePicker.platform.saveFile(
        dialogTitle: 'Save Full Backup',
        fileName: defaultFilename,
        type: FileType.custom,
        allowedExtensions: ['json'],
        bytes: Uint8List.fromList(utf8.encode(jsonStr)),
      );

      if (outputFile == null) return; // User canceled

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Backup saved to ${outputFile.split("/").last}')),
        );
      }
    } catch (e) {
      debugPrint('[Backup Export] Error: $e');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Backup export failed: $e')));
      }
    }
  }

  bool get _listingHealthRoute {
    final route = _safeRouteCategory(_lastKnownUrl);
    final path = Uri.tryParse(_lastKnownUrl)?.path ?? '';
    return const {'home','favorites','recommendations','my-creations','chat-list'}.contains(route) ||
        path.startsWith('/discover') || path.startsWith('/creator/');
  }

  Future<Map<String, dynamic>?> _probeWebView({bool lightweight = false}) async {
    final controller = _webController;
    if (controller == null) return null;

    final raw = await controller.evaluateJavascript(
      source: lightweight ? r'''(() => JSON.stringify({href:location.href,readyState:document.readyState,meaningful:!!document.body&&document.body.children.length>0,lightweight:true}))()''' : r'''(() => {
        const body = document.body;
        const html = document.documentElement;
        const style = body ? getComputedStyle(body) : null;
        const bodyRect = body ? body.getBoundingClientRect() : null;
        const bodyChildren = body ? body.children.length : -1;
        const meaningful = !!body && bodyChildren > 0;
        return JSON.stringify({
          href: location.href,
          readyState: document.readyState,
          viewportWidth: Math.round(innerWidth || 0),
          viewportHeight: Math.round(innerHeight || 0),
          visualViewportWidth: Math.round(window.visualViewport?.width || 0),
          visualViewportHeight: Math.round(window.visualViewport?.height || 0),
          bridgeReady: typeof window.__dsAndroidDispatchRuntimeMessage === 'function',
          qolPresent: !!window.DragonScriptQoL,
          documentMatches: !!window.__spicyChatQolAndroidDocumentToken &&
            window.__spicyChatQolAndroidInjected === window.__spicyChatQolAndroidDocumentToken,
          bodyChildren,
          display: style ? style.display : '',
          visibility: style ? style.visibility : '',
          opacity: style ? style.opacity : '',
          bodyWidth: bodyRect ? Math.round(bodyRect.width) : 0,
          bodyHeight: bodyRect ? Math.round(bodyRect.height) : 0,
          htmlWidth: html ? html.scrollWidth : 0,
          htmlHeight: html ? html.scrollHeight : 0,
          meaningful
        });
      })()''',
    ).timeout(const Duration(seconds: 3));

    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    }
    return null;
  }

  Future<void> _inspectNativeSurface({required String trigger, bool manual = false}) async {
    if (!mounted || !_ownsForeground || !_appIsResumed || _surfaceProbeBusy || _optionsPageOpen ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _surfaceProbeBusy = true;
    final key = _webViewKey;
    final nav = _navigationSequence;
    final spa = _spaRouteSequence;
    final instance = _webViewInstance;
    final dead = _rendererExitBlocksCurrentWebView;
    final layout = _webViewLayoutKey.currentContext?.findRenderObject();
    final size = layout is RenderBox && layout.hasSize ? layout.size : null;
    final insets = MediaQuery.maybeOf(context)?.viewInsets;
    final snapshot = <String, dynamic>{
      'trigger': trigger, 'instance': instance, 'nativeNav': nav, 'spa': spa,
      'route': _safeRouteCategory(_lastKnownUrl), 'loading': _isLoading,
      'progress': _progress, 'rendererExitConfirmed': dead,
      'rendererUnresponsive': _rendererUnresponsiveSince != null,
      'flutterWidth': size?.width, 'flutterHeight': size?.height,
      'keyboardInset': insets?.bottom, 'qolVerified': _lastInjectionVerified,
      'sinceLoadStopMs': _lastLoadStopAt == null ? null :
          DateTime.now().difference(_lastLoadStopAt!).inMilliseconds,
    };
    try {
      if (!dead) {
        try {
          final page = await _probeWebView();
          snapshot['javascriptResponsive'] = page != null;
          if (page != null) {
            page.remove('href');
            snapshot['document'] = page;
          }
        } catch (_) {
          snapshot['javascriptResponsive'] = false;
        }
      }
      if (!mounted || key != _webViewKey || nav != _navigationSequence ||
          spa != _spaRouteSequence || !_appIsResumed || _optionsPageOpen ||
          ModalRoute.of(context)?.isCurrent != true || dead != _rendererExitBlocksCurrentWebView) {
        return;
      }
      try {
        const channel = MethodChannel('uk.drache.spicychatqol/app_info');
        snapshot['native'] = await channel.invokeMapMethod<String, dynamic>(
          'sampleWebViewSurface', <String, dynamic>{'redraw': manual && !dead},
        ).timeout(const Duration(seconds: 3));
      } catch (_) {
        snapshot['native'] = <String, dynamic>{'available': false};
      }
      if (!mounted || key != _webViewKey || nav != _navigationSequence ||
          spa != _spaRouteSequence) {
        return;
      }
      unawaited(_appLog.log('NativeSurface', jsonEncode(snapshot), level: 'INFO'));
      if (manual) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(dead ? 'Renderer exit recorded. Use Recover Black Screen when ready.' :
              'Surface check completed; see App Log. No page reload was requested.'),
        ));
      }
    } finally {
      _surfaceProbeBusy = false;
    }
  }

  bool _healthProbeInFlight = false;
  Future<void> _runWebViewHealthCheck({String trigger = 'timer'}) async {
    if (_healthBackoffUntil?.isAfter(DateTime.now()) == true) return;
    if (_listingHealthRoute && _lastSpaRouteAt != null &&
        DateTime.now().difference(_lastSpaRouteAt!) < const Duration(seconds: 15)) {
      return;
    }
    if (_exportMakingProgress || AndroidPrivateStorage.instance.androidStreamBusy ||
        _healthProbeInFlight || _nativeBackBusy || _handoffInProgress ||
        _optionsPageOpen || _quickMenuOpen || _storageRefreshRunning ||
        _foregroundRestoreDepth > 0 ||
        (widget._slot?.work.busy(widget._host?._now ?? 0) ?? false)) {
      return;
    }
    _healthProbeInFlight = true;
    try {
      await _runSettledWebViewHealthCheck(trigger: trigger);
    } finally {
      _healthProbeInFlight = false;
    }
  }

  Future<void> _runSettledWebViewHealthCheck({required String trigger}) async {
    final controller = _webController;
    if (!mounted || !_ownsForeground ||
        !_appIsResumed ||
        _recoveringWebView ||
        _rendererExitBlocksCurrentWebView ||
        controller == null ||
        // A periodic probe should not compete with a confirmed stall or
        // the one-time full script injection on a freshly loaded document.
        _rendererUnresponsiveSince != null ||
        _injectionInProgressToken != null) {
      return;
    }

    final healthKey = _webViewKey;
    final healthNav = _navigationSequence;
    final healthSpa = _spaRouteSequence;
    bool current() => mounted && healthKey == _webViewKey &&
        healthNav == _navigationSequence && healthSpa == _spaRouteSequence &&
        !_rendererExitBlocksCurrentWebView && _appIsResumed && _ownsForeground;

    // Active chats are intentionally protected from destructive watchdog
    // recovery. Android keyboard/viewport changes, a busy renderer, or a
    // temporarily unanswered JS probe must never recreate a usable chat.
    var chatRoute = _isChatUrl(_lastKnownUrl);

    if (_isLoading) {
      final startedAt = _loadStartedAt;
      final grace = chatRoute
          ? const Duration(seconds: 30)
          : const Duration(seconds: 15);
      if (startedAt == null || DateTime.now().difference(startedAt) < grace) {
        return;
      }
      // A load that never reaches onLoadStop can still be probed after the
      // grace period. Chat routes remain non-destructive below.
    }

    try {
      final currentUrl = await controller.getUrl().timeout(const Duration(seconds: 3));
      if (!current()) return;
      if (currentUrl != null) {
        if (!_isSpicyChat(currentUrl)) {
          _blankHealthFailures = 0;
          return;
        }

        final currentText = currentUrl.toString();
        if (currentText.isNotEmpty) {
          _lastKnownUrl = currentText;
          chatRoute = _isChatUrl(currentText);
        }
      }
    } catch (_) {
      // A busy renderer can briefly fail getUrl(). Do not interpret that as a
      // dead active chat; the JS probe below may still answer normally.
    }

    final stoppedAt = _lastLoadStopAt;
    final postLoadGrace = chatRoute
        ? const Duration(seconds: 10)
        : const Duration(seconds: 5);
    if (stoppedAt != null &&
        DateTime.now().difference(stoppedAt) < postLoadGrace) {
      return;
    }

    try {
      if (!current()) return;
      if (_rendererUnresponsiveSince != null) return;
      final probe = await _probeWebView(lightweight: _listingHealthRoute);
      if (!current()) return;
      if (probe != null) _lastSuccessfulRendererProbeAt = DateTime.now();
      if (probe?['lightweight'] == true) {
        // Responsive document evidence, not a rendered-surface verification.
        _blankHealthFailures = 0;
        if (!_lastInjectionVerified && _startupAttemptsForNavigation < 3) {
          _armStartupInjectionFallback('responsive-document', delay: const Duration(seconds: 5));
        }
        return;
      }
      if (probe == null) {
        if (_listingHealthRoute) {
          _healthBackoffUntil = DateTime.now().add(const Duration(seconds: 30));
          _blankHealthFailures = 0;
          return;
        }
        if (_shouldPersistDiagnostic('native-surface-unresponsive',
            cooldown: const Duration(seconds: 60))) {
          unawaited(_inspectNativeSurface(trigger: trigger));
        }
        if (chatRoute) {
          _blankHealthFailures = 0;
          unawaited(
            _appLog.log(
              'Health',
              'Chat health probe returned no data ($trigger); destructive recovery suppressed; route=${_safeRouteCategory(_lastKnownUrl)}',
              level: 'WARN',
            ),
          );
          return;
        }

        _blankHealthFailures++;
        unawaited(
          _appLog.log(
            'Health',
            'WebView health probe returned no data ($trigger), failure=$_blankHealthFailures',
            level: 'WARN',
          ),
        );
      } else {
        final href = (probe['href'] ?? '').toString();
        if (href.isNotEmpty) {
          _lastKnownUrl = href;
          chatRoute = _isChatUrl(href);
        }

        final meaningful = probe['meaningful'] == true;
        final hidden = probe['display'] == 'none' ||
            probe['visibility'] == 'hidden' ||
            probe['opacity'] == '0';
        final width = probe['htmlWidth'];
        final height = probe['htmlHeight'];
        final tinyDocument = (width is num ? width : 0) <= 1 ||
            (height is num ? height : 0) <= 1;
        final blank = !meaningful || hidden || tinyDocument;

        if (blank) {
          // Read-only evidence after an existing settled health check. No reload.
          if (_shouldPersistDiagnostic('native-surface-$trigger',
              cooldown: const Duration(seconds: 60))) {
            unawaited(_inspectNativeSurface(trigger: trigger));
          }
          final safeProbe = Map<String, dynamic>.from(probe)..remove('href');
          if (chatRoute) {
            _blankHealthFailures = 0;
            unawaited(
              _appLog.log(
                'Health',
                'Possible blank active chat ($trigger); automatic WebView recreation suppressed, probe=${jsonEncode(safeProbe)}',
                level: 'WARN',
              ),
            );
            return;
          }

          _blankHealthFailures++;
          unawaited(
            _appLog.log(
              'Health',
              'Possible blank WebView ($trigger), failure=$_blankHealthFailures, probe=${jsonEncode(safeProbe)}',
              level: 'WARN',
            ),
          );
        } else {
          if (_blankHealthFailures > 0) {
            unawaited(
              _appLog.log(
                'Health',
                'WebView recovered/healthy after $_blankHealthFailures failed probe(s)',
              ),
            );
          }
          _blankHealthFailures = 0;
        }
      }
    } catch (e, stackTrace) {
      if (!current()) return;
      _healthBackoffUntil = DateTime.now().add(const Duration(seconds: 30));
      if (e is TimeoutException) {
        _blankHealthFailures = 0;
        unawaited(_appLog.log('Health', 'Probe timed out; no blank or renderer-exit inference; trigger=$trigger; route=${_safeRouteCategory(_lastKnownUrl)}; backoffMs=30000', level: 'WARN'));
        return;
      }
      if (chatRoute) {
        _blankHealthFailures = 0;
        unawaited(
          _appLog.log(
            'Health',
            'Chat health probe threw ($trigger); destructive recovery suppressed',
            level: 'WARN',
            error: e,
            stackTrace: stackTrace,
          ),
        );
        return;
      }

      _blankHealthFailures++;
      unawaited(
        _appLog.log(
          'Health',
          'WebView health probe threw ($trigger), failure=$_blankHealthFailures',
          level: 'WARN',
          error: e,
          stackTrace: stackTrace,
        ),
      );
    }

    // Repeated blank evidence is diagnostic only; it does not authorize a reload.
    if (_blankHealthFailures >= 3) {
      _blankHealthFailures = 0;
      unawaited(
        _appLog.log(
          'Health',
          'Automatic blank-screen recovery suppressed; trigger=$trigger; route=${_safeRouteCategory(_lastKnownUrl)}',
          level: 'WARN',
        ),
      );
    }
  }

  Future<void> _recoverWebView({
    required String reason,
    bool useController = true,
  }) async {
    if (!mounted || !_ownsForeground || !_appIsResumed || _recoveringWebView) return;
    _automaticDeadRecoveryEligible = false;
    final originalKey = _webViewKey;
    final originalNav = _navigationSequence;
    final originalSpa = _spaRouteSequence;
    bool current() => mounted && _ownsForeground && _appIsResumed &&
        originalKey == _webViewKey && originalNav == _navigationSequence &&
        originalSpa == _spaRouteSequence;

    final previousRecovery = _lastRecoveryAt;
    if (!_rendererExitNeedsManualRecovery && previousRecovery != null &&
        DateTime.now().difference(previousRecovery) <
            const Duration(seconds: 12)) {
      return;
    }

    // Do not clear a confirmed exit until a replacement actually responds.
    // The dead controller is not queried or stopped during manual recovery.
    _recoveringWebView = true;
    _nativeRecoveryRequests++;
    _lastRecoveryAt = DateTime.now();
    _routeHealthGeneration++;

    var target = _lastKnownUrl;
    final controller = useController && !_rendererExitNeedsManualRecovery
        ? _webController : null;
    if (controller != null) {
      // Save the exact live conversation and best-effort in-memory draft before
      // user-approved recreation, without reading a confirmed-dead renderer.
      try {
        await _saveActiveAndroidTabState(includeTitle: false, captureRecovery: true)
            .timeout(const Duration(seconds: 3));
        final actual = await controller.getUrl().timeout(const Duration(seconds: 3));
        if (actual != null && actual.toString().isNotEmpty) target = actual.toString();
      } catch (_) {}
    }

    if (!current()) { _recoveringWebView = false; return; }
    final recoveryUri = Uri.tryParse(target);
    if (recoveryUri == null || recoveryUri.scheme != 'https' ||
        (!_isSpicyChat(recoveryUri) && !_isAuthDomain(recoveryUri))) {
      target = 'https://spicychat.ai/';
    }

    unawaited(
      _appLog.log(
        'Recovery',
        'Recreating WebView because of $reason; '
        'route=${_isChatUrl(target) ? "chat" : "other"}',
        level: 'WARN',
      ),
    );

    try {
      try {
        await controller?.stopLoading().timeout(const Duration(seconds: 3));
      } catch (_) {}
      if (!current()) return;

      _cancelStartupInjectionFallback();
      _webController = null;
      _blankHealthFailures = 0;
      _loadStartedAt = null;
      _lastLoadStopAt = null;
      _lastInjectedDocumentToken = null;
      _injectionInProgressToken = null;
      _lastInjectionVerified = false;
      _lastProgressPercent = -1;
      _visualGuardGeneration++;
      _initialWebUri = WebUri(target);
      if (mounted) {
        final tabs = context.read<AndroidTabsService>();
        final tab = tabs.activeTab;
        if (!tabs.enabled && _singlePageCheckpoint?.route == target) {
          _pendingSinglePageRestore = _singlePageCheckpoint;
        }
        if (tabs.enabled && tab != null &&
            AndroidTabsService.matchesTargetRoute(tab.url, target)) {
          _androidTabSwitchTimer?.cancel();
          _androidTabSwitchEpoch++;
          _androidTabRestoreRunning = false;
          _pendingTabSwitchId = tab.id;
          _pendingTabRestoreScrollY = _scrollByUrl[target] ?? tab.scrollY;
        }
      }

      if (mounted) {
        setState(() {
          _webViewKey = UniqueKey();
          _recoveryCreatedKey = _webViewKey;
          _rendererReplacementProbeKey = null;
          _isLoading = true;
          _progress = 0;
        });
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('WebView recovery started'),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } catch (e, stackTrace) {
      unawaited(
        _appLog.log(
          'Recovery',
          'Could not recreate WebView',
          level: 'ERROR',
          error: e,
          stackTrace: stackTrace,
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('WebView recovery failed: $e')),
        );
      }
    } finally {
      _recoveringWebView = false;
    }
  }

  // DS_ANDROID_V289_COMPAT_REPORT: run only for user-initiated App Log
  // copy/export. No observers, timers, network calls or chat content.
  Future<void> _logAndroidCompatibilitySnapshot() async {
    final updates = widget.bundleService.qolUpdates;
    String loader = 'not-available';
    final controller = _webController;
    try {
      if (controller != null && mounted &&
          await _isCurrentUrlTrusted(controller)) {
        final raw = await controller.evaluateJavascript(source: r'''(() => {
  const optional = window.DragonScriptQoL?.optionalModuleLoader;
  const status = optional?.getStatus?.() || {};
  return JSON.stringify({
    inspectorLite: (()=>{
      if(window.__dsAndroidInspectorLiteEnabled!==true)return {schemaVersion:1,enabled:false};
      const sampleStart=performance.now();
      const DS=window.DragonScriptQoL,p=DS?.state?.runtimePerformance||{};
      const startup=DS?.runtimeStartup||{};
      const safeEnum=(value,allowed)=>allowed.includes(value)?value:null;
      const startupDetails={failedPhase:safeEnum(startup.failedPhase,['loading-state','state-loaded','foreground-checks','page-observer','critical-pass','update-toast']),errorType:/^[A-Za-z][A-Za-z0-9]{0,63}$/.test(startup.errorType||'')?startup.errorType:null,failureKind:safeEnum(startup.failureKind,['storage-busy','storage-unavailable','storage-timeout','settings-projection-incomplete','foreground-required','other']),qolReadRetries:Number.isSafeInteger(p.androidStartupStorageRetries)&&p.androidStartupStorageRetries>=0?p.androidStartupStorageRetries:null};
      const numbers=(source,keys)=>Object.fromEntries(keys.filter(k=>typeof source[k]==='number'&&Number.isFinite(source[k])&&source[k]>=0).map(k=>[k,source[k]]));
      const models=window.__DSQ_MODEL_STORAGE_METRICS__||{};
      const entries=performance.getEntriesByType?.('resource')||[],byEndpoint=Object.create(null);
      let observed=0,statusUnknown=0,rateLimited=0;
      for(const entry of entries.slice(-200)){
        try{
          const u=new URL(entry.name),host=u.hostname;
          if(!['prod.nd-api.com','ts-lb.nd-api.com','spicychat.ai','www.spicychat.ai','cdn.nd-api.com'].includes(host))continue;
          const endpoint=host==='cdn.nd-api.com'?'media':host==='spicychat.ai'||host==='www.spicychat.ai'?'frontend':(/\/memories(?:\/|$)/.test(u.pathname)?'memory':/\/conversations?(?:\/|$)/.test(u.pathname)?'conversation':/\/users(?:\/|$)/.test(u.pathname)?'users':/\/characters(?:\/|$)/.test(u.pathname)?'characters':/\/lorebooks(?:\/|$)/.test(u.pathname)?'lorebooks':/\/rulebooks(?:\/|$)/.test(u.pathname)?'rulebooks':'other-api');
          const r=byEndpoint[endpoint]||=( {count:0,totalMs:0,maxMs:0,status2xx:0,status4xx:0,status5xx:0,statusOther:0,statusUnknown:0,rateLimited:0} );
          observed++;r.count++;const ms=Number.isFinite(entry.duration)?Math.max(0,Math.round(entry.duration)):0;r.totalMs+=ms;r.maxMs=Math.max(r.maxMs,ms);
          const status=Number(entry.responseStatus||0);
          if(status>=200&&status<300)r.status2xx++;
          else if(status>=400&&status<500){r.status4xx++;if(status===429){r.rateLimited++;rateLimited++;}}
          else if(status>=500&&status<600)r.status5xx++;
          else if(!status){r.statusUnknown++;statusUnknown++;}else r.statusOther++;
        }catch{}
      }
      const version=document.querySelector('meta[name="app-version"]')?.content||'';
      const generation=window.__dsAndroidInspectorLiteGeneration?.()||null;
      const scanner=numbers(window.__dsAndroidScannerMetrics?.()||{},['requests','success','failed','requestMs','maxRequestMs','checkpointPages','checkpointRecords','checkpointMs','restoredPages','cacheHits','slices','sliceMs']);
      const network={source:'retained-resource-timing-tail',retainedEntries:entries.length,sampledEntries:Math.min(200,entries.length),observed,statusUnknown,rateLimited,byEndpoint,complete:false,apiVersion:'not-observed',frontendVersion:/^\d+\.\d+\.\d+(?:[-+][a-z0-9.]{1,24})?$/i.test(version)?version:null};
      return {schemaVersion:1,scope:'document-counters-and-resource-tail',network,generation,scanner,collectionMs:Math.round((performance.now()-sampleStart)*10)/10,startupStage:['core-loaded','waiting-for-modules','main-registered','loading-state','state-loaded','ready','disabled','worker','missing-modules','error'].includes(DS?.runtimeStartup?.stage)?DS.runtimeStartup.stage:'unknown',
        startup:startupDetails,runtime:startup.stage==='ready'?numbers(p,['mutations','schedules','criticalSchedules','slowSchedules','messageLaneRuns','hiddenSkips','chatExportApiRuns','chatExportApiLastMessages','chatExportApiLastExpected','chatExportApiLastPages','chatExportApiLastMs','chatExportApiLastNetworkMs','chatExportApiLastRequestMs','chatExportApiLastProcessingMs','chatExportApiLastRetries','adaptiveGenerationObservedStarts','adaptiveGenerationObservedEnds']):null,
        modelStorage:startup.stage==='ready'?numbers(models,['generationMetadataWriteAttempts','generationMetadataSubmitted','generationMetadataAccepted','generationMetadataLedgerSaved','generationMetadataSaveFailures','generationMetadataLedgerFailures','generationMetadataRoundTripMs','generationMetadataMaxWriteMs','inspectorLiteRequestedModel','inspectorLiteResponseEngine','inspectorLiteActualModel','inspectorLiteServerModel','inspectorLiteElapsedSamples','inspectorLiteElapsedTotalMs','generationMetadataRetries','generationMetadataTerminalFailures','generationMetadataTransportFailures','generationMetadataRejectedReplies','generationMetadataRetentionUnconfirmed','generationMetadataLedgerAckRejected','generationMetadataCacheOnlyReplies','generationMetadataLedgerAckMissing','generationMetadataRecoveryQueued','generationMetadataRecoveryCommitted','generationMetadataRecoveryQueueFailures','generationMetadataRecoveryReadFailures','generationMetadataRecoveryNoticesSuppressed','generationMetadataLiveCaptured','generationMetadataLiveUnscoped','generationMetadataPendingDropped']):null,
        coverage:'Resource timing is incomplete; generation end is request terminal, not verified reply success; model counters are observed fields; correlation is not attribution'};
    })(),
    chatFill: (() => {
      try {
        const row = window.__dsAndroidChatFillMetrics?.();
        if (!row) return null;
        const safe = {};
        for (const key of ['attempted','completed','interrupted','sessions','durationMs','lastVisible','lastLoaded']) {
          const v = row[key]; safe[key] = Number.isSafeInteger(v) && v >= 0 && v <= 1000000000 ? v : null;
        }
        safe.inFlight = row.inFlight === true;
        return safe;
      } catch (_) { return null; }
    })(),
    present: !!optional,
    loaded: Array.isArray(status.loaded) ? status.loaded.slice(0, 48) : [],
    failed: Array.isArray(status.failed) ? status.failed.slice(0, 48) : []
  });
})()''').timeout(const Duration(seconds: 2));
        if (raw is String && raw.isNotEmpty) {
          loader = raw.length > 12000 ? 'summary-exceeds-limit' : raw;
        }
      }
    } catch (_) {
      loader = 'probe-unavailable';
    }
    await _appLog.log('QolCompatibility',
        '${updates.androidCompatibilityReport}; loader=$loader; '
        'diagnosticSchema=2; instance=$_webViewInstance; nativeNav=$_navigationSequence; spa=$_spaRouteSequence; route=${_safeRouteCategory(_lastKnownUrl)}; '
        'assetLoad=${widget.bundleService.lastAssetLoadTiming}; '
        'hashVerification=${updates.lastHashVerificationTiming}');
    await _appLog.log('NativeStorage', 'Session read summary: ${AndroidReadDiagnostics.instance.summary}');
    final host = widget._host;
    if (host != null) {
      await _appLog.log('NativeStorage', host._settings.androidProjectionSummary);
      await host._sampleAppMemory('support-export', force: true);
    }
    await _appLog.log('NativeLifecycle',
        'webViewsCreated=$_nativeWebViewsCreated; '
        'rendererExits=$_nativeRendererExits; '
        'backgroundRendererExits=$_nativeBackgroundRendererExits; '
        'confirmedCrashes=$_nativeConfirmedCrashes; counterScope=webview-instance-session; '
        'liveTabPool=${widget._host?.summary ?? "legacy"}; '
        'startupFallbackAttempts=$_startupFallbackAttempts; startupFallbackVerified=$_startupFallbackVerified; '
        'startupDocumentRecoveries=$_startupDocumentRecoveries; startupDeferredBusy=$_startupDeferredBusy; startupStage=$_lastStartupStage; startupNativeAdmissionRetries=$_startupNativeAdmissionRetries; '
        'recoveryAttempts=$_nativeRecoveryRequests; '
        'bridgeUnready=$_nativeBridgeUnready; '
        'bridgeStale=$_nativeBridgeStale; '
        'bridgeTimeouts=$_nativeBridgeTimeouts; '
        'networkFailures=$_nativeNetworkFailures; dnsFailures=$_nativeDnsFailures; '
        'resizeObserverWarnings=$_nativeResizeObserverWarnings; '
        'lastInjectionBridgeMs=${_lastInjectionBridgeMs?.toString() ?? "not-measured"}; '
        'lastInjectionPreflightMs=${_lastInjectionPreflightMs?.toString() ?? "not-measured"}; '
        'lastInjectionReadyMs=${_lastInjectionReadyMs?.toString() ?? "not-measured"}; '
        'bridgeReady=${_lastInjectionBridgeReady?.toString() ?? "not-measured"}; '
        'qolPresent=${_lastInjectionQolPresent?.toString() ?? "not-measured"}');
  }

  Future<void> _copyDiagnosticLog() async {
    try {
      await _logAndroidCompatibilitySnapshot();
      final log = await _appLog.readAll();
      await Clipboard.setData(
        ClipboardData(text: log.isEmpty ? 'No app log entries yet.' : log),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('App diagnostic log copied')),
        );
      }
    } catch (e, stackTrace) {
      unawaited(
        _appLog.log(
          'Diagnostics',
          'Copy log failed',
          level: 'ERROR',
          error: e,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  // The Android Storage Access Framework is used directly. file_picker 8.x can
  // report a chosen filename even if zero bytes were saved by the provider.
  bool _diagnosticExportBusy = false;
  Future<void> _exportDiagnosticLog() async {
    if (_diagnosticExportBusy) return;
    _diagnosticExportBusy = true;
    String? stagePath;
    final exportClock = Stopwatch()..start();
    try {
      await _logAndroidCompatibilitySnapshot();
      final stage = await _appLog.stageDiagnosticExport();
      if (stage == null) return;
      stagePath = stage['path'] as String;
      final timestamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
      final compressed = stage['gzip'] == true;
      final filename = 'spicychat-qol-android-log-$timestamp.txt${compressed ? ".gz" : ""}';
      final expectedBytes = stage['bytes'] as int;
      final result = await const MethodChannel('uk.drache.spicychatqol/app_info')
          .invokeMapMethod<String, dynamic>('saveStagedChatExport', {
        'filename': filename, 'stageName': stage['name'], 'bytes': expectedBytes,
        'sha256': stage['sha256'], 'mimeType': compressed ? 'application/gzip' : 'text/plain',
      });
      if (result?['canceled'] == true || result?['cancelled'] == true) return;
      if (result?['ok'] != true || result?['verified'] != true || result?['bytes'] != expectedBytes) {
        throw StateError('App Log export was not byte-verified (expected $expectedBytes bytes).');
      }
      await _appLog.log('DiagnosticExport', 'verified=true; schema=2; gzip=$compressed; originalBytes=${stage['originalBytes']}; deliveredBytes=$expectedBytes; durationMs=${exportClock.elapsedMilliseconds}');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('App Log exported and verified ($expectedBytes bytes).')),
        );
      }
    } catch (e, stackTrace) {
      unawaited(
        _appLog.log(
          'Diagnostics',
          'Native App Log export failed; log remains available via Copy App Log',
          level: 'ERROR',
          error: e,
          stackTrace: stackTrace,
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('App Log export failed: $e. Try Copy App Log instead.')),
        );
      }
    } finally {
      _diagnosticExportBusy = false;
      if (stagePath != null) {
        try {
          final file = File(stagePath);
          if (await file.exists()) await file.delete();
        } catch (_) { /* App-private stage cleanup only. */ }
      }
    }
  }

  // DS_ANDROID_COG_CONFIRM_CLEAR_V1: confirm before deleting diagnostic history.
  Future<void> _clearDiagnosticLog() async {
    if (!mounted) return;
    final androidUi = Provider.of<AndroidUiService>(context, listen: false);
    if (androidUi.confirmClearAppLog) {
      final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('Clear App Log?'),
              content: const Text(
                'This permanently removes the app diagnostic log stored '
                'on this device. If you need it for a bug report, copy or '
                'export it first. This does not delete chats, settings, '
                'or downloaded QoL backups.'
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('Clear App Log'),
                ),
              ],
            ),
          ) ??
          false;
      if (!confirmed || !mounted) return;
    }
    try {
      await _appLog.clear();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('App diagnostic log cleared')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not clear app log: $e')),
        );
      }
    }
  }

  // ── Quick Menu ─────────────────────────────────────────────

  // DS_ANDROID_V066_COG_GEOMETRY: log only positions/sizes, never chat text.
  // This is triggered solely when the user opens/changes the native cog position.
  Future<void> _logCogComposerGeometry(String phase) async {
    final controller = _webController;
    if (controller == null || !_isChatUrl(_lastKnownUrl)) return;
    try {
      final data = await controller.evaluateJavascript(source: r'''(() => {
        const rect = selector => {
          const el = document.querySelector(selector);
          if (!el) return null;
          const r = el.getBoundingClientRect();
          return [Math.round(r.x), Math.round(r.y),
            Math.round(r.width), Math.round(r.height)];
        };
        return JSON.stringify({
          viewport: [Math.round(window.innerWidth), Math.round(window.innerHeight)],
          visualViewport: window.visualViewport
            ? [Math.round(window.visualViewport.width), Math.round(window.visualViewport.height)]
            : null,
          textarea: rect('textarea[placeholder], textarea[aria-label]'),
          send: rect('button[type="submit"], button[aria-label*="send" i]'),
          ooc: rect('.ds-chat-ooc-shortcut'),
          attachment: rect('button[aria-label="Plus-button"], button[aria-label="generate-image"]'),
          visibleMessageEditors: document.querySelectorAll('div[id^="message-"] textarea').length
        });
      })()''');
      final value = data?.toString() ?? '';
      if (value.isNotEmpty) {
        await _appLog.log('AndroidUI',
          'Cog/composer geometry $phase: '
          '${value.length > 850 ? value.substring(0, 850) : value}');
      }
    } catch (_) {
      // Geometry logging is optional and must never affect the chat UI.
    }
  }

  Future<void> _showAndroidCogPositionPicker() async {
    if (!mounted) return;

    final androidUi = Provider.of<AndroidUiService>(
      context,
      listen: false,
    );

    unawaited(_logCogComposerGeometry('before-picker'));
    final selected = await showAndroidCogPositionPicker(
      context, selectedPosition: androidUi.controlsPosition,
    );

    if (!mounted || selected == null) return;

    await androidUi.setControlsPosition(selected);
    await _syncAndroidChatHeaderGear();
    _scheduleAndroidTopBarGearPosition(reason: 'settings');
    Future<void>.delayed(const Duration(milliseconds: 300), () {
      if (mounted) {
        unawaited(_logCogComposerGeometry('after-picker'));
      }
    });

    if (mounted) {
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Android cog: ${AndroidUiService.labelFor(selected)}',
          ),
          duration: const Duration(seconds: 1),
        ),
      );
    }
  }
  // v0.2.48: Android has no browser-action popup. Reuse the QoL content
  // script's existing BG dialog via the APK-owned runtime message dispatcher.
  // No polling, DOM scans, duplicate background controls or new JS observers.
  Future<void> _openAndroidChatBackgroundMenu() async {
    final controller = _webController;
    if (!mounted || controller == null || !_isChatUrl(_lastKnownUrl)) return;
    if (!await _isCurrentUrlTrusted(controller)) return;

    try {
      final raw = await controller.evaluateJavascript(
        source: r'''(async () => {
          try {
            const dispatch = window.__dsAndroidDispatchRuntimeMessage;
            if (typeof dispatch !== "function") {
              return JSON.stringify({ ok: false, reason: "bridge" });
            }
            const response = await dispatch({ type: "DS_OPEN_CHAT_BACKGROUND_MENU" });
            return JSON.stringify({
              ok: response?.ok === true,
              reason: response?.ok === true ? "" : "disabled"
            });
          } catch (error) {
            return JSON.stringify({ ok: false, reason: "error" });
          }
        })()''',
      );

      final data = raw is String ? jsonDecode(raw) : raw;
      if (data is Map && data['ok'] == true) return;
      if (!mounted) return;
      final reason = data is Map ? data['reason']?.toString() : null;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(reason == 'bridge'
              ? 'QoL has not loaded yet. Open a chat and retry.'
              : 'Enable a Custom Pictures feature in QoL Options to use this menu.'),
          duration: const Duration(seconds: 3),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not open Custom Pictures. Try reloading QoL.'),
          duration: Duration(seconds: 3),
        ),
      );
    }
  }


  // Android v0.2.49 HTTPS background image bridge.
  // Desktop uses optional host permissions in the extension service worker.
  // The dedicated Android WebView has no service worker, so the app asks the
  // user for session-only host consent before its native HTTPS image request.
  final Set<String> _androidBgApprovedHosts = <String>{};

  bool _androidBgIsPublicAddress(InternetAddress address) {
    if (address.isLoopback || address.isLinkLocal) return false;
    final text = address.address.toLowerCase();
    if (address.type == InternetAddressType.IPv6) {
      // Globally routable IPv6 unicast (2000::/3); no local/mapped addresses.
      return text.startsWith('2') || text.startsWith('3');
    }
    if (address.type != InternetAddressType.IPv4) return false;
    final parts = text.split('.').map(int.tryParse).toList();
    if (parts.length != 4 || parts.any((v) => v == null || v < 0 || v > 255)) {
      return false;
    }
    final a = parts[0]!, b = parts[1]!;
    return a != 0 && a != 10 && a != 127 && a < 224 &&
        !(a == 100 && b >= 64 && b <= 127) &&
        !(a == 169 && b == 254) &&
        !(a == 172 && b >= 16 && b <= 31) &&
        !(a == 192 && (b == 0 || b == 168)) &&
        !(a == 198 && (b == 18 || b == 19 || b == 51)) &&
        !(a == 203 && b == 0);
  }

  Future<Uri?> _androidBgPublicUrl(String raw) async {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty ||
        uri.host.isEmpty || uri.toString().length > 2048 ||
        (uri.hasPort && uri.port != 443)) {
      return null;
    }
    final host = uri.host.toLowerCase();
    // No numeric/local hosts, intranet names, or nonstandard hostnames.
    if (InternetAddress.tryParse(host) != null ||
        !RegExp(r'^[a-z0-9-]+(?:\.[a-z0-9-]+)+$').hasMatch(host) ||
        host.endsWith('.local') || host.endsWith('.internal') ||
        host.endsWith('.localhost') || host.endsWith('.test') ||
        host.endsWith('.example') || host.endsWith('.invalid')) {
      return null;
    }
    try {
      final addresses = await InternetAddress.lookup(host)
          .timeout(const Duration(seconds: 8));
      if (addresses.isEmpty || addresses.any((ip) => !_androidBgIsPublicAddress(ip))) {
        return null;
      }
      return uri;
    } catch (_) {
      return null;
    }
  }

  String? _androidBgImageType(Uint8List bytes) {
    if (bytes.length < 12) return null;
    if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4e &&
        bytes[3] == 0x47 && bytes[4] == 0x0d && bytes[5] == 0x0a) {
      return 'image/png';
    }
    if (bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff) return 'image/jpeg';
    if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 &&
        bytes[3] == 0x38 && (bytes[4] == 0x37 || bytes[4] == 0x39)) {
      return 'image/gif';
    }
    if (bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 &&
        bytes[3] == 0x46 && bytes[8] == 0x57 && bytes[9] == 0x45 &&
        bytes[10] == 0x42 && bytes[11] == 0x50) {
      return 'image/webp';
    }
    if (bytes[0] == 0x42 && bytes[1] == 0x4d) return 'image/bmp';
    if (bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 &&
        bytes[7] == 0x70 && bytes[8] == 0x61 && bytes[9] == 0x76 &&
        bytes[10] == 0x69 && (bytes[11] == 0x66 || bytes[11] == 0x73)) {
      return 'image/avif';
    }
    return null; // In particular never return HTML or SVG as image content.
  }

  Future<Map<String, dynamic>> _androidBgRuntimeMessage(dynamic message) async {
    const limit = 8 * 1024 * 1024;
    if (message is! Map) return {'ok': false, 'error': 'Invalid background request.'};
    final type = (message['type'] ?? '').toString();
    final uri = await _androidBgPublicUrl((message['url'] ?? '').toString());
    if (uri == null) {
      return {'ok': false, 'error': 'Use a public HTTPS image URL with a valid host.'};
    }
    final host = uri.host.toLowerCase();
    if (type == 'DS_BG_REQUEST_IMAGE_PERMISSION') {
      if (_androidBgApprovedHosts.contains(host)) return {'ok': true};
      if (!mounted) return {'ok': false, 'error': 'App is not ready.'};
      final allowed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Allow background image download?'),
          content: Text('Allow QoL to download an image from $host? '
              'Permission lasts until the app closes. No SpicyChat '
              'account details or cookies will be sent to this site.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Allow this host'),
            ),
          ],
        ),
      );
      if (allowed != true) return {'ok': false, 'error': 'Image host permission denied.'};
      _androidBgApprovedHosts.add(host);
      return {'ok': true};
    }
    if (type != 'DS_BG_FETCH_IMAGE_URL') {
      return {'ok': false, 'error': 'Unsupported background request.'};
    }
    if (!_androidBgApprovedHosts.contains(host)) {
      return {'ok': false, 'requiresPermission': true, 'origin': 'https://$host/*'};
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 12));
      request.followRedirects = false; // Redirects must not bypass host consent.
      request.headers.set(HttpHeaders.acceptHeader,
          'image/png,image/jpeg,image/webp,image/gif,image/avif,image/bmp');
      final response = await request.close().timeout(const Duration(seconds: 15));
      if (response.statusCode != HttpStatus.ok) {
        return {'ok': false, 'error': 'Image server returned HTTP ${response.statusCode}. Redirects are not followed on Android.'};
      }
      if (response.contentLength > limit) {
        return {'ok': false, 'error': 'Image exceeds the 8 MB limit.'};
      }
      final contentType = (response.headers.value(HttpHeaders.contentTypeHeader) ?? '')
          .split(';').first.trim().toLowerCase();
      if (contentType.isNotEmpty && contentType != 'application/octet-stream' &&
          !contentType.startsWith('image/')) {
        return {'ok': false, 'error': 'The URL did not return an image.'};
      }
      final buffer = await response.fold<BytesBuilder>(BytesBuilder(copy: false),
          (builder, chunk) {
        if (builder.length + chunk.length > limit) {
          throw const FormatException('Image exceeds the 8 MB limit.');
        }
        builder.add(chunk);
        return builder;
      }).timeout(const Duration(seconds: 30));
      final bytes = buffer.takeBytes();
      final mime = _androidBgImageType(bytes);
      if (mime == null) {
        return {'ok': false, 'error': 'Only PNG, JPG, GIF, WebP, AVIF, or BMP images are supported.'};
      }
      final lastPath = uri.pathSegments.isNotEmpty ? uri.pathSegments.last : '';
      final name = lastPath.replaceAll(RegExp(r'[^a-zA-Z0-9._ -]'), '_');
      return {
        'ok': true,
        'dataUrl': 'data:$mime;base64,${base64Encode(bytes)}',
        'name': name.isEmpty ? 'Background image' : name.substring(0, name.length > 90 ? 90 : name.length),
      };
    } on FormatException catch (error) {
      return {'ok': false, 'error': error.message};
    } catch (_) {
      return {'ok': false, 'error': 'Image download failed. Check the URL and connection.'};
    } finally {
      client.close(force: true);
    }
  }

  // DS_ANDROID_NOV08_SCROLL_CACHE: On-demand only. The floating native menu
  // remains clickable even when the page's scroll container is locked.
  // Never reload, recreate the WebView or modify a focused editor here.
  Future<void> _checkAndUnlockChatScroll() async {
    final controller = _webController;
    if (!mounted || controller == null || !_isChatUrl(_lastKnownUrl)) return;
    try {
      final raw = await controller.evaluateJavascript(
        source: r'''(() => {
          // No chat text, conversation ID, or private URL enters this report.
          if (!/^\/chat\/[^/]+/i.test(location.pathname)) {
            return JSON.stringify({ status: "not-chat" });
          }
          try { window.__dsAndroidCancelMessageLongPress?.(); } catch (_) {}
          const visible = element => {
            if (!(element instanceof Element)) return false;
            const style = getComputedStyle(element);
            if (style.display === "none" || style.visibility === "hidden" ||
                Number(style.opacity) === 0) return false;
            const rect = element.getBoundingClientRect();
            return rect.width > 2 && rect.height > 2;
          };
          // A real open dialog can legitimately lock background scrolling.
          const dialog = Array.from(document.querySelectorAll(
            'dialog[open], [role="dialog"], [aria-modal="true"]'
          )).slice(0, 20).some(visible);
          const scrollNodes = Array.from(document.querySelectorAll(
            'main, [role="main"], [class*="overflow-y-auto"], [class*="overflow-auto"]'
          )).slice(0, 16);
          const scrollable = scrollNodes.filter(node => {
            const style = getComputedStyle(node);
            return /auto|scroll/.test(style.overflowY) &&
                node.scrollHeight > node.clientHeight + 12;
          }).length;
          const changes = [];
          if (!dialog) {
            // Remove only obvious *inline* global gesture/overflow locks.
            // Do not rewrite CSS classes, internal chat containers, scroll
            // positions, event listeners, native React nodes or editor styles.
            for (const [name, element] of [
              ["html", document.documentElement], ["body", document.body]
            ]) {
              if (!element) continue;
              for (const property of ["touch-action", "overflow", "overflow-y"]) {
                const value = element.style.getPropertyValue(property).trim().toLowerCase();
                if ((property === "touch-action" && value === "none") ||
                    (property !== "touch-action" && value === "hidden")) {
                  element.style.removeProperty(property);
                  changes.push(name + ":" + property);
                }
              }
            }
          }
          const body = document.body;
          const html = document.documentElement;
          return JSON.stringify({
            status: dialog ? "dialog-open" : changes.length ? "inline-locks-cleared" : "no-inline-lock",
            changed: changes,
            scrollableCandidates: scrollable,
            documentCanScroll: !!html && html.scrollHeight > html.clientHeight + 12,
            bodyCanScroll: !!body && body.scrollHeight > body.clientHeight + 12,
            bodyOverflow: body ? getComputedStyle(body).overflowY : "unknown",
            htmlOverflow: html ? getComputedStyle(html).overflowY : "unknown",
            bodyTouchAction: body ? getComputedStyle(body).touchAction : "unknown"
          });
        })()''',
      ).timeout(const Duration(seconds: 3));
      dynamic result = raw;
      if (raw is String) result = jsonDecode(raw);
      if (result is! Map) throw StateError('scroll diagnosis unavailable');
      final report = Map<String, dynamic>.from(result);
      // Only structural flags, never message content or identifiers.
      unawaited(_appLog.log('ScrollDiagnostic',
          'Manual chat scroll check: ${jsonEncode(report)}'));
      if (!mounted) return;
      final status = report['status']?.toString() ?? '';
      final message = status == 'inline-locks-cleared'
          ? 'Removed possible stale page scroll locks. Try scrolling again.'
          : status == 'dialog-open'
              ? 'A web dialog is open. Close it before unlocking scrolling.'
              : status == 'no-inline-lock'
                  ? 'No inline scroll lock found. A snapshot is in App Log.'
                  : 'The chat scroll check did not reach a chat page.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 4)),
      );
    } catch (error) {
      if (_shouldPersistDiagnostic('android-scroll-manual-check-failed')) {
        unawaited(_appLog.log('ScrollDiagnostic',
            'Manual chat scroll check unavailable: $error', level: 'WARN'));
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('WebView did not answer the scroll check. No page changes made.'),
        duration: Duration(seconds: 4),
      ));
    }
  }


  // DS_ANDROID_20261108_SCROLL_RECOVERY: manual action; no reload or editor reset.
  Future<void> _checkUnlockChatScroll() async {
    final controller = _webController;
    if (controller == null || !mounted) return;
    try {
      final raw = await controller.evaluateJavascript(source: r'''(() => {
        const html = document.documentElement;
        const body = document.body;
        const visible = el => {
          if (!el) return false;
          const rect = el.getBoundingClientRect();
          const css = getComputedStyle(el);
          return rect.width > 0 && rect.height > 0 &&
            css.display !== "none" && css.visibility !== "hidden";
        };
        const hasModal = Array.from(document.querySelectorAll(
          'dialog[open], [role="dialog"][aria-modal="true"], [aria-modal="true"]'
        )).some(visible);
        const describe = el => {
          if (!el) return null;
          const css = getComputedStyle(el);
          return { overflow: css.overflow, overflowY: css.overflowY,
            touchAction: css.touchAction, position: css.position,
            scrollHeight: el.scrollHeight, clientHeight: el.clientHeight,
            inlineOverflow: el.style.getPropertyValue("overflow"),
            inlineOverflowY: el.style.getPropertyValue("overflow-y"),
            inlineTouchAction: el.style.getPropertyValue("touch-action") };
        };
        const before = { html: describe(html), body: describe(body) };
        const repairs = [];
        if (!hasModal) for (const [name, el] of [["html", html], ["body", body]]) {
          if (!el) continue;
          for (const prop of ["overflow", "overflow-y"]) {
            if (el.style.getPropertyValue(prop).trim().toLowerCase() === "hidden") {
              el.style.removeProperty(prop);
              repairs.push(name + "." + prop);
            }
          }
          if (el.style.getPropertyValue("touch-action").trim().toLowerCase() === "none") {
            el.style.removeProperty("touch-action");
            repairs.push(name + ".touch-action");
          }
        }
        const scrollables = [];
        for (const el of Array.from(document.querySelectorAll(
          "main, [role='main'], [role='log'], [class*='overflow-y-auto'], " +
          "[class*='overflow-auto'], [class*='overflow-y-scroll']"
        )).slice(0, 180)) {
          if (scrollables.length >= 8) break;
          if (!visible(el) || el.scrollHeight <= el.clientHeight + 24) continue;
          const css = getComputedStyle(el);
          scrollables.push({tag: el.tagName.toLowerCase(), overflowY: css.overflowY,
            touchAction: css.touchAction, scrollHeight: el.scrollHeight,
            clientHeight: el.clientHeight});
        }
        const hit = document.elementFromPoint(
          Math.floor(innerWidth / 2), Math.floor(innerHeight * 0.55));
        return JSON.stringify({chat: location.pathname.startsWith("/chat/"),
          hasModal, repairs, before, after: {html: describe(html), body: describe(body)},
          scrollables, hitTag: hit?.tagName?.toLowerCase() || "",
          viewport: [innerWidth, innerHeight],
          activeEditor: !!document.querySelector(
            "textarea:focus, input:focus, [contenteditable='true']:focus")});
      })()''');
      final result = raw?.toString() ?? '';
      await _appLog.log('ScrollRecovery',
        'Manual check: ${result.length > 3200 ? result.substring(0, 3200) : result}');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Scroll checked. Try swiping again; details in App Log.')));
    } catch (error, stackTrace) {
      unawaited(_appLog.log('ScrollRecovery', 'Manual check failed',
        level: 'WARN', error: error, stackTrace: stackTrace));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Scroll check failed; see App Log.')),
        );
      }
    }
  }

  Future<void> _showQuickMenu({
    DateTime? requestedAt,
    DateTime? bridgeReceivedAt,
    String source = 'native',
  }) async {
    if (!mounted || !_foregroundBridge || _quickMenuOpen) return;

    final route = _normalizedSpicyChatPath(_lastKnownUrl);
    final openStartedAt = DateTime.now();
    _quickMenuOpen = true;

    final requestToOpenMs = requestedAt == null
        ? null
        : openStartedAt.millisecondsSinceEpoch -
            requestedAt.millisecondsSinceEpoch;
    final bridgeToOpenMs = bridgeReceivedAt == null
        ? null
        : openStartedAt.millisecondsSinceEpoch -
            bridgeReceivedAt.millisecondsSinceEpoch;

    var quickMenuBuildLogged = false;

    try {
      await showModalBottomSheet<void>(
        context: context,
        backgroundColor: const Color(0xFF1A1A2E),
        isScrollControlled: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (sheetContext) {
        if (!quickMenuBuildLogged) {
          quickMenuBuildLogged = true;
          final sheetBuiltAt = DateTime.now();
          final openToBuildMs =
              sheetBuiltAt.millisecondsSinceEpoch -
              openStartedAt.millisecondsSinceEpoch;

          unawaited(
            _appLog.log(
              'QuickMenuTiming',
              'Native QoL menu built: '
                  'source=$source route=$route '
                  'requestToOpenMs=${requestToOpenMs ?? 'unknown'} '
                  'bridgeToOpenMs=${bridgeToOpenMs ?? 'unknown'} '
                  'openToBuildMs=$openToBuildMs',
            ),
          );
        }

        final tabsService = Provider.of<AndroidTabsService>(
          context,
          listen: false,
        );
        return _QuickMenuSheet(
          androidUi: Provider.of<AndroidUiService>(context, listen: false),
          tabsEnabled: tabsService.enabled,
          isChatPage: _isChatUrl(_lastKnownUrl),
          onAndroidSettings: () {
          Navigator.pop(sheetContext);
          _openAndroidSettingsPage();
        },
        onMoveCog: () {
          Navigator.pop(sheetContext);
          _showAndroidCogPositionPicker();
        },
        onChatTabs: () {
          Navigator.pop(sheetContext);
          _showAndroidTabs();
        },
        onCommandPalette: () {
          Navigator.pop(sheetContext);
          _openAndroidCommandPalette();
        },
        onFocusMode: () {
          Navigator.pop(sheetContext);
          _toggleAndroidFocusMode();
        },
        onSettings: () {
          Navigator.pop(sheetContext);
          _requestOpenOptionsPage();
        },
        onExportChat: () {
          Navigator.pop(sheetContext);
          _webController?.evaluateJavascript(
            source: 'window.DragonScriptQoL?.exportCurrentChat?.();',
          );
        },
        onBlockCurrentBot: () {
          Navigator.pop(sheetContext);
          _webController?.evaluateJavascript(
            source: 'window.DragonScriptQoL?.blockCurrentBot?.();',
          );
        },
        onChatBackground: () {
          Navigator.pop(sheetContext);
          unawaited(_openAndroidChatBackgroundMenu());
        },
        onForgetDraft: () {
          Navigator.pop(sheetContext);
          unawaited(_forgetDurableDraft());
        },
        onRestoreDraft: () {
          Navigator.pop(sheetContext);
          unawaited(_restoreAndroidTabDraft());
        },
        onReloadScripts: () async {
          final messenger = ScaffoldMessenger.of(context);
          Navigator.pop(sheetContext);
          final controller = _webController;
          if (controller == null || _rendererExitBlocksCurrentWebView) {
            messenger.showSnackBar(const SnackBar(
              content: Text('Scripts unavailable: WebView is not ready'),
            ));
            return;
          }
          try {
            final verified = await _injectScripts(controller, forceVerify: true);
            if (!mounted) return;
            messenger.showSnackBar(SnackBar(
              content: Text(verified
                  ? 'QoL scripts ready (verified)'
                  : 'QoL scripts not ready; see App Log for details'),
              duration: const Duration(seconds: 3),
            ));
          } catch (error, stackTrace) {
            unawaited(_appLog.log('Injection',
              'Manual QoL script verification failed',
              level: 'ERROR', error: error, stackTrace: stackTrace));
            if (mounted) {
              messenger.showSnackBar(const SnackBar(
                content: Text('QoL injection failed; see App Log'),
                duration: Duration(seconds: 3),
              ));
            }
          }
        },
        onCheckChatScroll: () {
          Navigator.pop(sheetContext);
          unawaited(_checkAndUnlockChatScroll());
        },
        onCheckUnlockScroll: () {
          Navigator.pop(sheetContext);
          unawaited(_checkUnlockChatScroll());
        },
        onInspectSurface: () {
          Navigator.pop(sheetContext);
          // Wait for the Quick Menu route to finish closing, then sample the
          // main WebView. The action requests only layout/invalidation.
          Future<void>.delayed(const Duration(milliseconds: 350), () async {
            await _inspectNativeSurface(trigger: 'manual', manual: true);
          });
        },
        onRecoverWebView: () {
          Navigator.pop(sheetContext);
          _recoverWebView(reason: 'manual quick-menu recovery');
        },
        onCopyLog: () {
          Navigator.pop(sheetContext);
          _copyDiagnosticLog();
        },
        onExportLog: () {
          Navigator.pop(sheetContext);
          _exportDiagnosticLog();
        },
        onClearLog: () {
          Navigator.pop(sheetContext);
          _clearDiagnosticLog();
        },
        onRefresh: () {
          Navigator.pop(sheetContext);
          if (_rendererExitNeedsManualRecovery) {
            unawaited(_recoverWebView(
              reason: 'manual refresh after renderer exit',
              useController: false,
            ));
          } else {
            _webController?.reload();
          }
        },
      );
        },
      );
    } finally {
      _quickMenuOpen = false;
      if (mounted) _scheduleDeadRendererRecovery();
    }
  }
}

class _QuickMenuSheet extends StatelessWidget {
  final AndroidUiService androidUi;
  final bool tabsEnabled;
  final bool isChatPage;
  final VoidCallback onAndroidSettings;
  final VoidCallback onMoveCog;
  final VoidCallback onChatTabs;
  final VoidCallback onCommandPalette;
  final VoidCallback onFocusMode;
  final VoidCallback onSettings;
  final VoidCallback onExportChat;
  final VoidCallback onBlockCurrentBot;
  final VoidCallback onChatBackground;
  final VoidCallback onRestoreDraft;
  final VoidCallback onForgetDraft;
  final VoidCallback onReloadScripts;
  final VoidCallback onCheckChatScroll;
  final VoidCallback onCheckUnlockScroll;
  final VoidCallback onInspectSurface;
  final VoidCallback onRecoverWebView;
  final VoidCallback onCopyLog;
  final VoidCallback onExportLog;
  final VoidCallback onClearLog;
  final VoidCallback onRefresh;

  const _QuickMenuSheet({
    required this.androidUi,
    required this.tabsEnabled,
    required this.isChatPage,
    required this.onAndroidSettings,
    required this.onMoveCog,
    required this.onChatTabs,
    required this.onCommandPalette,
    required this.onFocusMode,
    required this.onSettings,
    required this.onExportChat,
    required this.onBlockCurrentBot,
    required this.onChatBackground,
    required this.onRestoreDraft,
    required this.onForgetDraft,
    required this.onReloadScripts,
    required this.onCheckChatScroll,
    required this.onCheckUnlockScroll,
    required this.onInspectSurface,
    required this.onRecoverWebView,
    required this.onCopyLog,
    required this.onExportLog,
    required this.onClearLog,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
          // Drag handle
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'SpicyChat QOL',
            style: TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 16),

          _QuickMenuItem(
            icon: Icons.phone_android,
            label: 'Android Settings',
            onTap: onAndroidSettings,
          ),
          if (androidUi.isQuickMenuItemVisible('moveCog'))
          _QuickMenuItem(
            icon: Icons.open_with,
            label: 'Move Android cog',
            onTap: onMoveCog,
          ),
          if (tabsEnabled && androidUi.isQuickMenuItemVisible('chatTabs'))
            _QuickMenuItem(
              icon: Icons.tab,
            label: 'Android Chat Tabs',
              onTap: onChatTabs,
            ),
          if (androidUi.isQuickMenuItemVisible('commandPalette'))
          _QuickMenuItem(
            icon: Icons.search,
            label: 'Command Palette',
            onTap: onCommandPalette,
          ),
          if (isChatPage && androidUi.isQuickMenuItemVisible('focusMode'))
            _QuickMenuItem(
              icon: Icons.center_focus_strong,
            label: 'Focus / Immersive Mode',
              onTap: onFocusMode,
            ),
          _QuickMenuItem(
            icon: Icons.settings,
            label: 'QOL Options',
            onTap: onSettings,
          ),
          if (androidUi.isQuickMenuItemVisible('exportChat'))
          _QuickMenuItem(
            icon: Icons.download,
            label: 'Export Chat',
            onTap: onExportChat,
          ),
          if (androidUi.isQuickMenuItemVisible('blockBot'))
          _QuickMenuItem(
            icon: Icons.block,
            label: 'Block Current Bot',
            onTap: onBlockCurrentBot,
          ),
          if (isChatPage && androidUi.isQuickMenuItemVisible('customPictures'))
            _QuickMenuItem(
              icon: Icons.image_outlined,
            label: 'Custom Pictures',
              onTap: onChatBackground,
            ),
          if (isChatPage)
            _QuickMenuItem(icon: Icons.edit_note,label: 'Restore saved draft',onTap: onRestoreDraft),
          if (isChatPage && androidUi.persistChatDrafts)
            _QuickMenuItem(icon: Icons.delete_outline,label: 'Forget saved draft',onTap: onForgetDraft),
          if (androidUi.isQuickMenuItemVisible('reinjectScripts'))
          _QuickMenuItem(
            icon: Icons.code,
            label: 'Re-inject Scripts',
            onTap: onReloadScripts,
          ),
          if (isChatPage && androidUi.isQuickMenuItemVisible('scrollQuick'))
            _QuickMenuItem(
              icon: Icons.touch_app,
            label: 'Check chat scrolling (quick)',
              onTap: onCheckChatScroll,
            ),
          if (isChatPage && androidUi.isQuickMenuItemVisible('scrollDetailed'))
            _QuickMenuItem(
              icon: Icons.swap_vert,
            label: 'Check chat scrolling (detailed)',
              onTap: onCheckUnlockScroll,
            ),
          _QuickMenuItem(
            icon: Icons.visibility,
            label: 'Check / redraw WebView (no reload)',
            onTap: onInspectSurface,
          ),
          _QuickMenuItem(
            icon: Icons.healing,
            label: 'Recover Black Screen',
            onTap: onRecoverWebView,
          ),
          if (androidUi.isQuickMenuItemVisible('copyAppLog'))
          _QuickMenuItem(
            icon: Icons.copy,
            label: 'Copy App Log',
            onTap: onCopyLog,
          ),
          if (androidUi.isQuickMenuItemVisible('exportAppLog'))
          _QuickMenuItem(
            icon: Icons.description_outlined,
            label: 'Export App Log',
            onTap: onExportLog,
          ),
          if (androidUi.isQuickMenuItemVisible('clearAppLog'))
          _QuickMenuItem(
            icon: Icons.delete_sweep_outlined,
            label: 'Clear App Log',
            onTap: onClearLog,
          ),
          if (androidUi.isQuickMenuItemVisible('refreshPage'))
          _QuickMenuItem(
            icon: Icons.refresh,
            label: 'Refresh Page',
            onTap: onRefresh,
          ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickMenuItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _QuickMenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon, color: Colors.deepPurpleAccent),
      title: Text(label, style: const TextStyle(color: Colors.white)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      onTap: onTap,
    );
  }
}
