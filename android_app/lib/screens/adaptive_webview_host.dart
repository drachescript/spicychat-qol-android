part of 'webview_screen.dart';

class _AndroidLiveSlot {
  _AndroidLiveSlot(this.instanceId, this.tabId, this.startTabId);
  final int instanceId;
  String tabId;
  final String? startTabId;
  final key = GlobalKey<_WebViewScreenState>();
  final work = AndroidLiveTabWork();
  int hiddenAt = 0;
  int seenStorageRevision = -1;
  final Set<String> dirtyStorageKeys = <String>{};
  bool needsFullStorageRefresh = false;
  bool valid = true;
}

/// The pool keeps real Flutter platform views mounted. A hidden view is not a
/// helper browser tab; chrome.tabs.create and desktop actions stay unsupported.
class AndroidTabHost extends StatefulWidget {
  const AndroidTabHost({super.key, required this.bundleService});
  final JsBundleService bundleService;
  @override
  State<AndroidTabHost> createState() => _AndroidTabHostState();
}

class _AndroidTabHostState extends State<AndroidTabHost> with WidgetsBindingObserver {
  final List<_AndroidLiveSlot> _slots = [];
  final Map<String, String> drafts = {};
  final Map<String, bool> _readyWhileSleeping = {};
  final Stopwatch _clock = Stopwatch()..start();
  late AndroidTabsService _tabs;
  late SettingsService _settings;
  _AndroidLiveSlot? _active;
  bool _attached = false;
  bool _appVisible = true;
  bool _pruneQueued = false;
  int _serial = 0, _storageRevision = 0, _pressureUntil = 0;
  int _created = 0, _reused = 0, _slept = 0, _pressureEvents = 0, _rendererExits = 0;
  static const _linkChannel=MethodChannel('uk.drache.spicychatqol/links');
  Uri? _incomingLink;
  bool _linkPromptOpen=false;
  Future<void> _receiveIncomingLink() async {
    if(defaultTargetPlatform!=TargetPlatform.android||!mounted)return;
    try {
      _incomingLink=AndroidIncomingLink.parse(await _linkChannel.invokeMethod<String>('takePendingLink'))??_incomingLink;
    }catch(_){return;}
    if(!mounted||!_appVisible||_linkPromptOpen||_incomingLink==null)return;
    final state=_active?.key.currentState;
    if(state==null||state._webController==null||state._optionsPageOpen||state._nativeSaveBusy||state._recoveringWebView)return;
    _linkPromptOpen=true;
    final uri=_incomingLink!;
    try {
      final open=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
        title:const Text('Open SpicyChat link?'),
        content:const Text('Open the shared page in the current browser session? Existing saved chat tabs are retained.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Open'))],
      ));
      if(!mounted||!identical(state,_active?.key.currentState))return;
      if(open==true&&!state._optionsPageOpen&&!state._nativeSaveBusy&&!state._recoveringWebView&&!(_active?.work.busy(_now)??true)){
        await state._saveActiveAndroidTabState();
        if(mounted&&identical(state,_active?.key.currentState))await state._webController?.loadUrl(urlRequest:URLRequest(url:WebUri(uri.toString())));
      }else if(open==true&&mounted){
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content:Text('Current operation is busy. Share the link again when ready.')));
      }
      if(_incomingLink==uri)_incomingLink=null;
    }finally{_linkPromptOpen=false;}
  }
  Timer? _idleTimer;
  Timer? _storageNoticeTimer;
  Timer? _openedMembershipTimer;
  int _openedHistoryRevision = 0;
  List<String>? _openedMembership() {
    final tracking = _settings.androidOpenedTracking();
    if (tracking == null) return null;
    if (!tracking) return <String>[];
    final activeUrl = _active?.key.currentState?._lastKnownUrl ?? _tabs.activeTab?.url;
    return AndroidOpenedLifecycle.membership([
      ?activeUrl,
      if (_tabs.enabled) for (final tab in _tabs.tabs)
        if (!tab.isHome && tab.id != _tabs.activeTabId) tab.url,
    ]);
  }
  void _scheduleOpenedMembership() {
    if (!_appVisible || !AndroidCompatibilityRegistry.openedLifecycle.contains(widget.bundleService.extensionVersion) || _openedMembershipTimer != null) return;
    _openedMembershipTimer = Timer(const Duration(milliseconds: 90), () {
      _openedMembershipTimer = null;
      if (!mounted || !_appVisible) return;
      final state = _active?.key.currentState;
      if (state != null) unawaited(state._publishOpenedMembership());
    });
  }
  bool _memorySampleRunning = false;
  int _lastMemorySample = -30000;
  int _lastPressureSample = -10000;
  int _lastPressureCheckpoint = -10000;
  Future<void> _sampleAppMemory(String reason, {bool force = false}) async {
    if (!mounted || !_attached || _memorySampleRunning) return;
    final pressure = reason == 'pressure-after-trim';
    if (!force && (pressure ? _now - _lastPressureSample < 10000 : _now - _lastMemorySample < 30000)) return;
    _memorySampleRunning = true;
    _lastMemorySample = _now;
    if (pressure) _lastPressureSample = _now;
    final projections = _settings.androidProjectionSummary;
    final live = _slots.length;
    try {
      final snapshot = await const MethodChannel('uk.drache.spicychatqol/app_info')
          .invokeMapMethod<String, dynamic>('androidMemorySnapshot').timeout(const Duration(seconds: 4));
      if (!mounted) return;
      await AppLogService.instance.log('AndroidAppMemory', 'reason=$reason; liveViewsAtRequest=$live; '
          'snapshot=${jsonEncode(snapshot)}; $projections');
    } catch (_) {
      if (mounted) {
        await AppLogService.instance.log('AndroidAppMemory', 'reason=$reason; sample-unavailable; $projections');
      }
    } finally {
      _memorySampleRunning = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_attached) return;
    final visible = state == AppLifecycleState.resumed;
    _settings.setAndroidProjectionForeground(visible);
    if (visible == _appVisible) return;
    _appVisible = visible;
    if (!visible) {
      // No hidden-view maintenance dispatch or idle timer while the Activity
      // is backgrounded. Dirty keys stay in the existing revision journal.
      _idleTimer?.cancel();
      _storageNoticeTimer?.cancel();
      _openedMembershipTimer?.cancel();
      _openedMembershipTimer = null;
      return;
    }
    _armIdle();
    _scheduleOpenedMembership();
    unawaited(_receiveIncomingLink());
    unawaited(_sampleAppMemory('app-resume'));
  }
  int get _now => _clock.elapsedMilliseconds;
  int get _capacity => AndroidLiveTabPolicy.capacity(_tabs.liveMode,
      enabled: _tabs.enabled, reviewed: AndroidCompatibilityRegistry.multiWebView.contains(widget.bundleService.extensionVersion),
      now: _now, pressureUntil: _pressureUntil);
  String get summary => 'liveViews=${_slots.length}; budget=$_capacity; '
      'mode=${_tabs.liveMode.name}; created=$_created; reused=$_reused; '
      'slept=$_slept; memoryPressure=$_pressureEvents; rendererExits=$_rendererExits; scope=host-session';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_attached) return;
    _attached = true;
    _tabs = context.read<AndroidTabsService>();
    _settings = context.read<SettingsService>();
    _tabs.addListener(_onTabsChanged);
    _settings.addListener(_onStorageChanged);
    WidgetsBinding.instance.addObserver(this);
    _active = _create(_tabs.activeTabId, null);
    if(defaultTargetPlatform==TargetPlatform.android){
      _linkChannel.setMethodCallHandler((call) async {if(call.method=='linkAvailable')await _receiveIncomingLink();});
      // Cold-start intent may arrive before WebView initialization.
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await Future<void>.delayed(const Duration(seconds:2));
        if(mounted)await _receiveIncomingLink();
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_sampleAppMemory('startup'));
    });
  }

  _AndroidLiveSlot _create(String tabId, String? start) {
    final slot = _AndroidLiveSlot(++_serial, tabId, start);
    _slots.add(slot);
    _created++;
    return slot;
  }

  bool owns(_AndroidLiveSlot? slot) => mounted && slot != null && slot.valid &&
      identical(_active, slot);
  bool alive(_AndroidLiveSlot? slot) => mounted && slot != null && slot.valid;
  bool get retainedEnabled => _capacity > 1;
  void _log(String event) => unawaited(AppLogService.instance.log('AndroidLiveTabs', '$event; $summary'));
  void _onStorageChanged() {
    _storageRevision++;
    final keys = _settings.takeAndroidChangedKeys();
    final removed = _settings.takeAndroidStorageRemoval();
    if (keys.contains(AndroidOpenedLifecycle.historyKey) || keys.contains(AndroidOpenedLifecycle.metadataKey)) {
      _openedHistoryRevision++;
      _scheduleOpenedMembership();
    }
    if (keys.any(AndroidOpenedLifecycle.preferenceKeys.contains)) _scheduleOpenedMembership();
    if (keys.isEmpty && !removed) return;
    for (final slot in _slots) {
      final state = slot.key.currentState;
      final foreground = owns(slot) && state?._foregroundBridge == true;
      if (!foreground || state?._receivingRestoreChanges == true) {
        slot.dirtyStorageKeys.addAll(keys);
        if (removed || foreground) slot.needsFullStorageRefresh = true;
      }
    }
    _storageNoticeTimer?.cancel();
    if (!_appVisible) return;
    _storageNoticeTimer = Timer(const Duration(milliseconds: 250), () {
      if (!mounted || !_appVisible) return;
      for (final slot in _slots.toList()) {
        if (!owns(slot)) {
          unawaited(slot.key.currentState?._flushRetainedKeys() ?? Future<void>.value());
        }
      }
    });
  }
  void _onTabsChanged() {
    _scheduleOpenedMembership();
    if (_pruneQueued) return;
    _pruneQueued = true;
    scheduleMicrotask(() {
      _pruneQueued = false;
      if (!mounted) return;
      if (!_tabs.enabled) {
        drafts.clear();
        _readyWhileSleeping.clear();
        _active?.tabId = AndroidTabsService.homeId;
      }
      _readyWhileSleeping.removeWhere((id, _) => _tabs.tabById(id) == null);
      var changed = false;
      for (final slot in _slots.toList()) {
        if (!identical(slot, _active) && (!_tabs.enabled || _tabs.tabById(slot.tabId) == null)) {
          _drop(slot, 'closed-or-disabled'); changed = true;
        }
      }
      changed = _trim('mode-budget') || changed;
      if (changed) setState(() {});
      _armIdle();
    });
  }

  void _drop(_AndroidLiveSlot slot, String reason) {
    if (identical(slot, _active) || !_slots.contains(slot)) return;
    // Invalidate authorization synchronously, before Flutter disposes the view.
    slot.valid = false;
    if (slot.work.responseReady) _readyWhileSleeping[slot.tabId] = true;
    final hadWork = slot.work.busy(_now);
    _slots.remove(slot);
    _slept++;
    _log('slot=${slot.instanceId} slept reason=$reason trackedWorkInterrupted=$hadWork');
  }

  bool _conversationProtected(_AndroidLiveSlot slot) {
    final tab = _tabs.tabById(slot.tabId);
    return tab != null && _tabs.isProtected(tab);
  }

  bool _trim(String reason) {
    var changed = false;
    while (_slots.length > _capacity) {
      final emergency = reason == 'android-memory-pressure';
      final explicitLightweight = !_tabs.enabled || _tabs.liveMode == AndroidLiveTabMode.lightweight;
      final candidates = _slots.where((slot) => !identical(slot, _active) &&
          AndroidConversationProtection.permitsAutomaticSleep(
              protected: _conversationProtected(slot), busy: slot.work.busy(_now),
              emergency: emergency, explicitLightweight: explicitLightweight)).toList()
        ..sort((a, b) {
          final busyOrder = (a.work.busy(_now) ? 1 : 0).compareTo(b.work.busy(_now) ? 1 : 0);
          if (busyOrder != 0) return busyOrder;
          final protectedOrder = (_conversationProtected(a) ? 1 : 0).compareTo(_conversationProtected(b) ? 1 : 0);
          return protectedOrder != 0 ? protectedOrder : a.hiddenAt.compareTo(b.hiddenAt);
        });
      if (candidates.isEmpty) break;
      _drop(candidates.first, reason); changed = true;
    }
    return changed;
  }

  void _armIdle() {
    _idleTimer?.cancel();
    if (_slots.length < 2 || !mounted || !_appVisible) return;
    _idleTimer = Timer(const Duration(seconds: 30), () {
      if (!mounted) return;
      var changed = false;
      for (final slot in _slots.toList()) {
        if (!identical(slot, _active) && !slot.work.busy(_now) && !_conversationProtected(slot) &&
            _now - slot.hiddenAt >= AndroidLiveTabPolicy.idleMs) {
          _drop(slot, 'idle'); changed = true;
        }
      }
      changed = _trim('idle-budget') || changed;
      if (changed) setState(() {});
      _armIdle();
    });
  }

  @override
  void didHaveMemoryPressure() {
    if (!mounted || !_attached) return;
    _pressureEvents++;
    _settings.noteAndroidMemoryPressure();
    _pressureUntil = _now + AndroidLiveTabPolicy.pressureCooldownMs;
    if (_trim('android-memory-pressure')) setState(() {});
    _log('memory-pressure');
    if (_now - _lastPressureCheckpoint >= 10000) {
      _lastPressureCheckpoint = _now;
      unawaited(AppLogService.instance.flush());
    }
    unawaited(_sampleAppMemory('pressure-after-trim'));
    _armIdle();
  }

  void bindForeground(_AndroidLiveSlot? slot, String tabId) {
    if (!owns(slot)) return;
    final own = slot!;
    if (own.tabId == tabId) return;
    own.tabId = tabId;
    // A same-document SPA route change does not prove a generation completed.
    _readyWhileSleeping.remove(tabId);
    for (final other in _slots.toList()) {
      if (!identical(other, own) && other.tabId == tabId) {
        // A native SPA navigation is authoritative. Do not allow two live
        // documents to claim the same chat. Explicit tab switching reuses it.
        _drop(other, 'duplicate-native-navigation');
      }
    }
    setState(() {});
    unawaited(own.key.currentState?._publishLiveLifecycle() ?? Future<void>.value());
  }

  void invalidateHidden(_AndroidLiveSlot? slot, String reason) {
    if (slot == null || !alive(slot) || owns(slot)) return;
    _drop(slot, reason);
    setState(() {});
    _armIdle();
  }

  void authenticationBoundary(_AndroidLiveSlot? slot) {
    if (!alive(slot)) return;
    if (!owns(slot)) {
      invalidateHidden(slot, 'authentication-storage-changed');
      final activeState = _active?.key.currentState;
      if (activeState != null) unawaited(activeState._relayAuthBoundary());
      return;
    }
    var changed = false;
    drafts.clear();
    _readyWhileSleeping.clear();
    for (final other in _slots.toList()) {
      if (!identical(other, _active)) { _drop(other, 'authentication-boundary'); changed = true; }
    }
    _readyWhileSleeping.clear();
    slot?.work.reset();
    final state = slot?.key.currentState;
    if (state != null) unawaited(state._relayAuthBoundary());
    if (changed) setState(() {});
    _armIdle();
  }

  void rendererGone(_AndroidLiveSlot? slot) {
    _rendererExits++;
    if (slot != null) slot.work.reset();
    _log('renderer-exit slot=${slot?.instanceId ?? 0}');
    // All views in a shared Chromium renderer can receive this callback. Only
    // the affected hidden surface is removed; the active screen retains its
    // existing manual recovery flow, with no automatic reload of healthy views.
    invalidateHidden(slot, 'renderer-exit');
  }

  bool _reusable(_AndroidLiveSlot slot, AndroidChatTab tab) {
    final state = slot.key.currentState;
    return slot.valid && state != null && state.mounted &&
        state._lastInjectionVerified && !state._rendererExitBlocksCurrentWebView &&
        !state._isLoading && state._documentQolVersion == widget.bundleService.extensionVersion &&
        AndroidTabsService.normalizedRoute(state._lastKnownUrl) == AndroidTabsService.normalizedRoute(tab.url);
  }

  // Called before tab selection changes. Ordinary evictions never sacrifice
  // observed generation/checkpoint work to open another live surface.
  bool canSwitch(_AndroidLiveSlot? source, AndroidChatTab target) {
    if (!owns(source) || !retainedEnabled) return true;
    if (_slots.any((s) => !identical(s, source) && s.tabId == target.id && _reusable(s, target))) return true;
    if (_slots.length < _capacity) return true;
    return _slots.any((s) => !s.work.busy(_now) && !_conversationProtected(s));
  }

  bool switchTo(_AndroidLiveSlot? source, AndroidChatTab target) {
    if (!owns(source) || !retainedEnabled) return false;
    final old = source!;
    final oldState = old.key.currentState;
    _AndroidLiveSlot? next;
    for (final slot in _slots.toList()) {
      if (identical(slot, old) || slot.tabId != target.id) continue;
      if (_reusable(slot, target)) { next = slot; break; }
      _drop(slot, 'stale-retained-document');
    }
    final reused = next != null;
    next ??= _create(target.id, target.id);
    final destination = next;
    final oldTab = _tabs.tabById(old.tabId);
    old.hiddenAt = _now;
    _active = destination;
    final keepSource = oldTab != null && !oldTab.isHome &&
        AndroidTabsService.isResolvedChat(oldTab.url) && oldState != null &&
        _reusable(old, oldTab);
    if (!keepSource) _drop(old, 'source-not-retainable');
    if (reused) _reused++;
    destination.work.responseReady = false;
    _readyWhileSleeping.remove(target.id);
    _trim('live-budget');
    setState(() {});
    _log('switch slot=${destination.instanceId} reused=$reused');
    if (old.valid) unawaited(oldState?._publishLiveLifecycle() ?? Future<void>.value());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (owns(destination)) unawaited(destination.key.currentState?._onRetainedForeground() ?? Future<void>.value());
    });
    _armIdle();
    return true;
  }

  String label(String id) {
    for (final slot in _slots) {
      if (slot.tabId != id || !slot.valid) continue;
      if (owns(slot)) return 'Active';
      if (slot.work.busy(_now)) return 'Retained · observed work';
      if (slot.work.responseReady) return 'Retained · response observed';
      return 'Retained';
    }
    return _readyWhileSleeping[id] == true ? 'Sleeping · response observed' : 'Sleeping';
  }

  bool canSleep(String id) => _slots.any((s) => s.tabId == id && !owns(s) && s.valid);
  void sleep(String id) {
    for (final slot in _slots.toList()) {
      if (slot.tabId == id && !owns(slot)) _drop(slot, 'manual-sleep');
    }
    setState(() {});
    _armIdle();
  }

  void recordWork(_AndroidLiveSlot? slot, Map<dynamic, dynamic> message, String response) {
    if (slot == null || !alive(slot)) return;
    try {
      final result = jsonDecode(response);
      if (result is! Map || result['ok'] != true) return;
      if (message['type'] == 'DS_CHAT_EXPORT_CHECKPOINT') {
        if (const {'get', 'page', 'commit', 'append', 'replace-short'}.contains(message['action'])) slot.work.checkpoint(_now);
        if (message['action'] == 'release') slot.work.releaseCheckpoint();
        return;
      }
      if (message['type'] != 'DS_GENERATION_QUOTA_RESEARCH') return;
      if (message['action'] == 'pending' && message['evidence'] is Map) {
        slot.work.pending((message['evidence'] as Map)['id'], _now);
      } else if (message['action'] == 'record' && message['event'] is Map) {
        final row = message['event'] as Map;
        if (AndroidLiveTabPolicy.terminalGeneration(row)) {
          slot.work.terminal(row['id'], success: row['outcome'] == 'success' && result['inserted'] == true,
              hidden: !owns(slot));
        }
      }
      // Rebuild only on observed work transitions, not summary polling.
      if (message['action'] == 'pending' || message['action'] == 'record') setState(() {});
    } catch (_) { /* An unverified response is not completion evidence. */ }
  }

  @override
  void dispose() {
    if(defaultTargetPlatform==TargetPlatform.android)_linkChannel.setMethodCallHandler(null);
    _idleTimer?.cancel();
    _storageNoticeTimer?.cancel();
    _openedMembershipTimer?.cancel();
    if (_attached) {
      _tabs.removeListener(_onTabsChanged);
      _settings.removeListener(_onStorageChanged);
      WidgetsBinding.instance.removeObserver(this);
    }
    for (final slot in _slots) { slot.valid = false; }
    drafts.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(fit: StackFit.expand, children: [
      for (final slot in _slots)
        Offstage(key: ValueKey(slot.instanceId), offstage: !owns(slot),
          child: TickerMode(enabled: owns(slot),
            child: ExcludeFocus(excluding: !owns(slot),
              child: HeroMode(enabled: owns(slot), child: WebViewScreen._retained(
                key: slot.key, bundleService: widget.bundleService, host: this, slot: slot,
              )),
            ),
          ),
        ),
    ]);
  }
}
