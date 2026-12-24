import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/android_ui_service.dart';
import '../services/android_update_service.dart';
import '../services/android_release_channel.dart';
import '../services/app_log_service.dart';
import '../services/standalone_mode.dart';
import '../services/standalone_features.dart';
import '../services/extension_runtime.dart';
import '../services/extension_update_discovery.dart';
import '../services/standalone_blocking.dart';
import 'extension_manager_screen.dart';

/// A separate host path; legacy QoL services and background views stay off.
/// Optional packages use only the native isolated-world view.
class StandaloneHostApp extends StatefulWidget {
  final AndroidUiService ui;
  final AndroidUpdateService updates;
  final StandaloneFeatures features;
  const StandaloneHostApp({super.key, required this.ui, required this.updates, required this.features});

  @override
  State<StandaloneHostApp> createState() => _StandaloneHostAppState();
}

class _StandaloneHostAppState extends State<StandaloneHostApp>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _checking = false;
  bool _foreground = false;
  ExtensionUpdateCoordinator? _extensionUpdates;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground = WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (_foreground) _arm();
  }

  void _arm() {
    _timer?.cancel();
    unawaited(_check());
    _timer = Timer.periodic(const Duration(hours: 12), (_) => unawaited(_check()));
  }

  Future<void> _check() async {
    if (!_foreground || _checking || widget.updates.busy) return;
    _checking = true;
    try {
      await widget.updates.maybeCheckAutomatically();
      if (_foreground && !await ExtensionRuntime.safeMode()) {
        _extensionUpdates ??= await ExtensionRuntime.coordinator();
        await _extensionUpdates!.checkNext(foreground: () => mounted && _foreground,
            safeMode: () => ExtensionRuntime.safeModeActive);
      }
    } catch (_) {
      unawaited(AppLogService.instance.log('Standalone', 'Foreground update check failed', level: 'WARN'));
    } finally { _checking = false; }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (_foreground == active) return;
    _foreground = active;
    if (active) {
      _arm();
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'SpicyChat QOL',
    debugShowCheckedModeBanner: false,
    theme: ThemeData.dark().copyWith(colorScheme: const ColorScheme.dark(
      primary: Colors.deepPurpleAccent, surface: Color(0xFF1A1A2E))),
    home: _StandalonePage(ui: widget.ui, updates: widget.updates, features: widget.features),
  );
}

class _StandalonePage extends StatefulWidget {
  final AndroidUiService ui;
  final AndroidUpdateService updates;
  final StandaloneFeatures features;
  const _StandalonePage({required this.ui, required this.updates, required this.features});

  @override
  State<_StandalonePage> createState() => _StandalonePageState();
}

class _StandalonePageState extends State<_StandalonePage> {
  Key _viewKey = UniqueKey();
  List<String>? _extensionScripts;
  String? _blockingScript;
  String? _extensionFingerprint;
  MethodChannel? _extensionView;
  String? _runtimeNotice;
  bool _restartRequired = false;

  @override
  void initState() {
    super.initState();
    unawaited(_prepareExtensions());
  }

  Future<void> _prepareExtensions() async {
    String? blocker;
    if (widget.features.enabled) {
      try {
        blocker = await (await StandaloneBlocking.load()).script();
      } catch (_) {
        _runtimeNotice = 'Blocking rules unavailable; no existing data was changed.';
      }
    }
    try {
      final fingerprint = await ExtensionRuntime.stateFingerprint();
      final scripts = await ExtensionRuntime.prepare();
      if (mounted) {
        setState(() {
          _blockingScript = blocker;
          _extensionScripts = scripts;
          _extensionFingerprint = fingerprint;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _blockingScript = blocker;
          _extensionScripts = const [];
          _runtimeNotice = 'Optional extensions could not be admitted. None were injected.';
        });
      }
    }
  }

  Future<void> _nativeCreated(int id, Key key) async {
    if (!_current(key)) return;
    final channel = MethodChannel('uk.drache.spicychatqol/extension_view/$id');
    _extensionView = channel;
    channel.setMethodCallHandler((call) async {
      if (!_current(key)) return;
      if (call.method == 'route') {
        final uri = Uri.tryParse(call.arguments as String? ?? '');
        _currentRoute = uri != null && _site(uri) ? uri : null;
        if (_currentRoute != null) _lastTrusted = _currentRoute;
      } else if (call.method == 'rendererGone') {
        setState(() => _rendererGone = true);
      }
    });
    try {
      if (await channel.invokeMethod<bool>('ready') != true && _current(key)) {
        setState(() {
          _runtimeNotice = 'Isolated WebView failed to initialize. Restart in extension safe mode.';
          _restartRequired = true;
        });
      }
    } catch (_) {
      if (_current(key)) setState(() => _restartRequired = true);
    }
  }

  Future<void> _settings() async {
    final native = _extensionView;
    try { await native?.invokeMethod<void>('pause'); } catch (_) {}
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => _StandaloneSettings(updates: widget.updates, ui: widget.ui, features: widget.features),
    ));
    if (!mounted) return;
    if (native != null) {
      var unchanged = false;
      try { unchanged = await ExtensionRuntime.stateFingerprint() == _extensionFingerprint; } catch (_) {}
      if (!mounted) return;
      if (unchanged) {
        try { await native.invokeMethod<void>('resume'); } catch (_) {}
      } else {
        native.setMethodCallHandler(null);
        _extensionView = null;
        setState(() {
          _restartRequired = true;
          _runtimeNotice = 'Extension inventory changed. Restart the app to resume.';
        });
      }
    }
  }

  @override
  void dispose() {
    _extensionView?.setMethodCallHandler(null);
    super.dispose();
  }

  InAppWebViewController? _controller;
  bool _rendererGone = false;
  bool _backBusy = false;
  late Uri _start = Uri.parse(widget.ui.defaultStartUrl);
  Uri? _lastTrusted;
  Uri? _currentRoute;

  static bool _web(Uri uri) => uri.scheme == 'https' && uri.userInfo.isEmpty &&
      (!uri.hasPort || uri.port == 443);

  static bool _site(Uri uri) => _web(uri) &&
      (uri.host == 'spicychat.ai' || uri.host.endsWith('.spicychat.ai'));

  static bool _allowed(Uri uri) {
    if (!_web(uri)) return false;
    bool domain(String name) => uri.host == name || uri.host.endsWith('.$name');
    return _site(uri) || domain('kinde.com') || domain('accounts.google.com') ||
        domain('apple.com') || (domain('discord.com') && uri.path.contains('oauth2'));
  }

  bool _current(Key key) => mounted && key == _viewKey && !_rendererGone;

  Future<void> _syncQuickEdit(Key key, InAppWebViewController controller, Uri uri) async {
    final script = widget.features.quickEditScript;
    if (script == null || !_current(key) || !_site(uri) ||
        uri.host != 'spicychat.ai' ||
        uri.path.replaceFirst(RegExp(r'^/[a-z]{2}(?=/)', caseSensitive:false), '')
            .replaceFirst(RegExp(r'/+$'), '') != '/my-creations/chatbots') { return; }
    try {
      await controller.evaluateJavascript(source: script);
    } catch (_) {
      // A missing shortcut is not grounds to reload or retry a renderer.
    }
  }

  Future<void> _syncChatEssentials(Key key, InAppWebViewController controller, Uri uri) async {
    final script = widget.features.chatEssentialsScript;
    if (script == null || !_current(key) || !_site(uri) ||
        uri.host != 'spicychat.ai') { return; }
    try { await controller.evaluateJavascript(source: script); }
    catch (_) { /* No automatic reload or retry. */ }
  }

  Future<void> _quickBlock() async {
    final uri = _currentRoute;
    final parts = uri?.pathSegments ?? const <String>[];
    final route = parts.isNotEmpty && RegExp(r'^[a-z]{2}$').hasMatch(parts.first)
        ? parts.skip(1).toList() : parts;
    if (uri == null || uri.host != 'spicychat.ai' || route.length < 2 ||
        !const {'chat', 'chatbot'}.contains(route.first) ||
        !StandaloneBlocking.botId.hasMatch(route[1])) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Open an exact chatbot or conversation first.')));
      }
      return;
    }
    final id = route[1].toLowerCase();
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Block this chatbot locally?'),
      content: Text('$id\nChanges apply after restart. No native rating or cloud removal is sent.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Block')),
      ],
    ));
    if (accepted != true || !mounted) return;
    try {
      final old = await StandaloneBlocking.load();
      await StandaloneBlocking(enabled: true, dim: old.dim, inherit: old.inherit,
          rules: {...old.rules, 'ids': {...?old.rules['ids'], id}.toList()}).save();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved local block. Restart to apply.')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Block could not be saved.')));
      }
    }
  }

  Future<void> _back() async {
    final native = _extensionView;
    if (native != null) {
      try { await native.invokeMethod<void>('back'); } catch (_) {}
      return;
    }
    final controller = _controller;
    final key = _viewKey;
    if (_backBusy || controller == null || !_current(key)) return;
    _backBusy = true;
    try {
      final can = await controller.canGoBack().timeout(const Duration(seconds: 2));
      if (can && _current(key)) await controller.goBack();
    } catch (_) {
      // A busy renderer is not permission to reload.
    } finally { _backBusy = false; }
  }

  void _recover() {
    if (!_rendererGone) return;
    _extensionView?.setMethodCallHandler(null);
    _extensionView = null;
    setState(() {
      _start = _lastTrusted ?? Uri.parse(widget.ui.defaultStartUrl);
      _viewKey = UniqueKey();
      _controller = null;
      _rendererGone = false;
      _currentRoute = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final key = _viewKey;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) { if (!didPop) unawaited(_back()); },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('SpicyChat · Standalone'),
          leading: IconButton(onPressed: _rendererGone ? null : _back,
              icon: const Icon(Icons.arrow_back)),
          actions: [
            if (_runtimeNotice != null) IconButton(icon: const Icon(Icons.info_outline),
              tooltip: _runtimeNotice, onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(_runtimeNotice!)))),
            if (widget.features.enabled) IconButton(tooltip: 'Block current chatbot',
              icon: const Icon(Icons.block), onPressed: _quickBlock),
            IconButton(
            tooltip: 'Android Settings',
            icon: const Icon(Icons.settings),
            onPressed: _settings,
          )],
        ),
        body: SafeArea(
          child: _restartRequired
              ? Center(child: Padding(padding: const EdgeInsets.all(24),
                  child: Text(_runtimeNotice ?? 'Restart the app to resume.')))
              : _extensionScripts == null
              ? const Center(child: CircularProgressIndicator())
              : _rendererGone
              ? Center(child: Padding(padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text('Android stopped the renderer. The previous page will not reload without approval. Unsaved page state may be lost.'),
                    const SizedBox(height: 12),
                    FilledButton(onPressed: _recover, child: const Text('Recover WebView')),
                  ])))
              : _extensionScripts!.isNotEmpty
              ? AndroidView(
                  key: key,
                  viewType: 'uk.drache.spicychatqol/extension_view',
                  creationParamsCodec: const StandardMessageCodec(),
                  creationParams: {
                    'url': _start.toString(),
                    'zoom': widget.ui.zoomEnabled,
                    'scripts': [
                      if (widget.features.documentScript != null || _blockingScript != null)
                        [?widget.features.documentScript, ?_blockingScript].join('\n;\n'),
                      ..._extensionScripts!,
                    ],
                  },
                  onPlatformViewCreated: (id) => unawaited(_nativeCreated(id, key)),
                )
              : InAppWebView(
                  key: key,
                  initialUrlRequest: URLRequest(url: WebUri(_start.toString())),
                  initialUserScripts: UnmodifiableListView<UserScript>([
                    if (widget.features.documentScript case final script?)
                      UserScript(source: script, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                          forMainFrameOnly: true),
                    if (_blockingScript case final script?)
                      UserScript(source: script, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                          forMainFrameOnly: true),
                  ]),
                  initialSettings: InAppWebViewSettings(
                    javaScriptEnabled: true, domStorageEnabled: true,
                    databaseEnabled: true, useShouldOverrideUrlLoading: true,
                    supportMultipleWindows: true, javaScriptCanOpenWindowsAutomatically: false,
                    mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
                    allowFileAccess: false, allowContentAccess: false,
                    mediaPlaybackRequiresUserGesture: false,
                    supportZoom: widget.ui.zoomEnabled,
                    builtInZoomControls: widget.ui.zoomEnabled,
                    displayZoomControls: false,
                  ),
                  onWebViewCreated: (controller) {
                    if (_current(key)) _controller = controller;
                  },
                  onLoadStart: (_, _) { _currentRoute = null; },
                  onUpdateVisitedHistory: (controller, url, _) {
                    final uri = Uri.tryParse(url?.toString() ?? '');
                    if (!_current(key)) return;
                    _currentRoute = uri != null && _site(uri) ? uri : null;
                    if (_currentRoute != null && uri != null) {
                      _lastTrusted = uri;
                      unawaited(_syncQuickEdit(key, controller, uri));
                      unawaited(_syncChatEssentials(key, controller, uri));
                    }
                  },
                  onRenderProcessGone: (_, detail) {
                    if (!_current(key)) return;
                    _controller = null;
                    setState(() => _rendererGone = true);
                    unawaited(AppLogService.instance.log('StandaloneRenderer',
                        'Renderer stopped; didCrash=${detail.didCrash}; explicit recovery required',
                        level: detail.didCrash ? 'ERROR' : 'WARN'));
                  },
                  shouldOverrideUrlLoading: (_, action) async {
                    if (!_current(key)) return NavigationActionPolicy.CANCEL;
                    final uri = Uri.tryParse(action.request.url?.toString() ?? '');
                    if (uri != null && _allowed(uri)) return NavigationActionPolicy.ALLOW;
                    if (uri != null && _web(uri) && action.isForMainFrame) {
                      try { await launchUrl(uri, mode: LaunchMode.externalApplication); } catch (_) {}
                    }
                    return NavigationActionPolicy.CANCEL;
                  },
                  onCreateWindow: (controller, action) async {
                    if (!_current(key)) return false;
                    final uri = Uri.tryParse(action.request.url?.toString() ?? '');
                    if (uri == null || !_web(uri)) return false;
                    try {
                      if (_site(uri)) {
                        await controller.loadUrl(urlRequest: URLRequest(url: WebUri(uri.toString())));
                      } else {
                        await launchUrl(uri, mode: LaunchMode.externalApplication);
                      }
                    } catch (_) {}
                    return false;
                  },
                ),
        ),
      ),
    );
  }
}

class _StandaloneSettings extends StatefulWidget {
  final AndroidUpdateService updates;
  final AndroidUiService ui;
  final StandaloneFeatures features;
  const _StandaloneSettings({required this.updates, required this.ui, required this.features});
  @override
  State<_StandaloneSettings> createState() => _StandaloneSettingsState();
}

class _StandaloneSettingsState extends State<_StandaloneSettings> {
  bool _saving = false;
  String? _notice;
  late StandaloneFeatures _features = widget.features;
  bool _featureSaving = false;
  bool _featurePreferencesReady = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadFeaturePreferences());
  }

  Future<void> _loadFeaturePreferences() async {
    try {
      final value=await StandaloneFeatures.load();
      if(mounted)setState((){_features=value;_featurePreferencesReady=true;});
    } catch (_) {
      if(mounted)setState(()=>_notice='Could not read standalone preferences.');
    }
  }

  Future<void> _saveFeatures(StandaloneFeatures value) async {
    if(_featureSaving || !_featurePreferencesReady)return;
    setState(()=>_featureSaving=true);
    try {
      await value.save();
      if(mounted)setState((){_features=value;_notice='Saved. Website changes apply on the next app restart.';});
    } catch (_) {
      if(mounted)setState(()=>_notice='Could not save website preferences.');
    } finally {
      if(mounted)setState(()=>_featureSaving=false);
    }
  }


  Future<void> _restore() async {
    final accepted = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Use existing QoL on next start?'),
      content: const Text('Your previous installation, settings and saved data will be reused. Finish any current chat work and restart the app yourself. This will not reload the current page.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Use QoL next start')),
      ],
    ));
    if (!mounted || accepted != true) return;
    setState(() => _saving = true);
    try {
      await StandaloneMode.select(false);
      if (mounted) setState(() => _notice = 'Saved. Restart the app when ready.');
    } catch (_) {
      if (mounted) setState(() => _notice = 'Runtime preference could not be saved.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _channel(AndroidReleaseChannel? channel) async {
    if (channel == null || channel == widget.updates.channel) return;
    final accepted = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Choose APK release channel'),
      content: const Text('Back up important data first. Only newer verified APKs can be installed. Development and stable-return availability are gated by compatibility verification.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Choose channel')),
      ],
    ));
    if (!mounted || accepted != true) return;
    try { await widget.updates.setChannel(channel); }
    catch (_) {
      if (mounted) setState(() => _notice = 'Could not select APK channel.');
    }
  }

  Future<void> _update({required bool install}) async {
    try {
      if (install) {
        final ok = widget.updates.hasDownloadedApk
            ? await widget.updates.installDownloadedUpdate()
            : await widget.updates.downloadAndInstallLatestApk();
        if (mounted && ok) setState(() => _notice = 'Confirm the Android installer to finish.');
      } else {
        await widget.updates.checkForUpdates(manual: true);
      }
    } catch (_) {
      if (mounted) setState(() => _notice = 'APK update operation failed.');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Android Settings')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      const Text('Standalone mode: one WebView, no legacy QoL or Toolkit. Optional packages use isolated execution worlds. Legacy data remains untouched.'),
      const SizedBox(height: 12),
      FilledButton(onPressed: _saving ? null : _restore, child: const Text('Use existing QoL on next restart')),
      ListTile(title: const Text('Extensions & Add-ons'),
          subtitle: const Text('Manage verified optional packages; applies on restart'),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => const ExtensionManagerScreen()))),
      ListTile(title: const Text('Bot blocking'),
        subtitle: const Text('Local filters and read-only existing QoL lists'),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => const _BlockingSettings()))),
      const Divider(),
      SwitchListTile(title: const Text('Website modifications'),
          subtitle: const Text('Opt-in master switch; applies on next restart.'),
          value: _features.enabled,
          onChanged: !_featurePreferencesReady || _featureSaving ? null : (v)=>_saveFeatures(_features.copyWith(enabled:v))),
      SwitchListTile(title: const Text('Hide Playing as Persona'),
          value: _features.hidePersonaPill,
          onChanged: !_featurePreferencesReady || _featureSaving || !_features.enabled ? null :
              (v)=>_saveFeatures(_features.copyWith(hidePersonaPill:v))),
      SwitchListTile(title: const Text('Hide reply rating button'),
          value: _features.hideReplyRating,
          onChanged: !_featurePreferencesReady || _featureSaving || !_features.enabled ? null :
              (v)=>_saveFeatures(_features.copyWith(hideReplyRating:v))),
      SwitchListTile(title: const Text('Quick edit buttons on My Chatbots'),
          subtitle: const Text('Owner-page shortcut; applies on next restart.'),
          value: _features.showMyChatbotEdit,
          onChanged: !_featurePreferencesReady || _featureSaving || !_features.enabled ? null :
              (v)=>_saveFeatures(_features.copyWith(showMyChatbotEdit:v))),
      SwitchListTile(title: const Text('Quick edit buttons in chats'),
          subtitle: const Text('Native message edit and saved conversation title actions.'),
          value: _features.showChatEdit,
          onChanged: !_featurePreferencesReady || _featureSaving || !_features.enabled ? null :
              (v)=>_saveFeatures(_features.copyWith(showChatEdit:v))),
      SwitchListTile(title: const Text('Manual draft and last-send recovery'),
          subtitle: const Text('Session-only saved text; never automatically sends or restores.'),
          value: _features.manualChatRecovery,
          onChanged: !_featurePreferencesReady || _featureSaving || !_features.enabled ? null :
              (v)=>_saveFeatures(_features.copyWith(manualChatRecovery:v))),
      const Divider(),
      AnimatedBuilder(animation: widget.ui, builder: (context, _) => SwitchListTile(
        title: const Text('Pinch-to-zoom'),
        subtitle: const Text('Applied on the next app start or approved renderer recovery.'),
        value: widget.ui.zoomEnabled,
        onChanged: widget.ui.setZoomEnabled,
      )),
      const Divider(),
      AnimatedBuilder(animation: widget.updates, builder: (context, _) {
        final updates = widget.updates;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Android app v${updates.currentVersionName}+${updates.currentVersionCode}'),
          DropdownButton<AndroidReleaseChannel>(
            isExpanded: true, value: updates.channel,
            onChanged: updates.busy ? null : _channel,
            items: const [
              DropdownMenuItem(value: AndroidReleaseChannel.stable, child: Text('Stable (Default)')),
              DropdownMenuItem(value: AndroidReleaseChannel.development, child: Text('Development (Experimental)')),
            ],
          ),
          if (updates.busy) LinearProgressIndicator(value: updates.downloadProgress),
          if (updates.latest != null) Text('Candidate: v${updates.latest!.versionName}'),
          if (updates.errorMessage != null) Text(updates.errorMessage!),
          if (updates.installMessage != null) Text(updates.installMessage!),
          Wrap(spacing: 8, children: [
            FilledButton(onPressed: updates.busy ? null : () => _update(install: false),
                child: const Text('Check for updates')),
            if (updates.updateAvailable || updates.hasDownloadedApk)
              OutlinedButton(onPressed: updates.busy ? null : () => _update(install: true),
                  child: const Text('Download & install')),
          ]),
        ]);
      }),
      if (_notice != null) Text(_notice!),
    ]),
  );
}

class _BlockingSettings extends StatefulWidget {
  const _BlockingSettings();
  @override
  State<_BlockingSettings> createState() => _BlockingSettingsState();
}

class _BlockingSettingsState extends State<_BlockingSettings> {
  StandaloneBlocking? _value;
  String? _notice;
  bool _busy = false;
  final _fields = {for (final name in StandaloneBlocking.fields) name: TextEditingController()};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final rules = await StandaloneBlocking.load();
      if (!mounted) return;
      for (final name in _fields.keys) {
        _fields[name]!.text = (rules.rules[name] ?? []).join('\n');
      }
      setState(() => _value = rules);
    } catch (_) {
      if (mounted) setState(() => _notice = 'Existing preferences could not be read; editing disabled.');
    }
  }

  void _change({bool? enabled, bool? dim, bool? inherit}) {
    final current = _value!;
    setState(() => _value = StandaloneBlocking(enabled: enabled ?? current.enabled,
      dim: dim ?? current.dim, inherit: inherit ?? current.inherit, rules: current.rules));
  }

  Future<void> _save() async {
    final current = _value;
    if (current == null || _busy) return;
    setState(() => _busy = true);
    try {
      final rules = {for (final entry in _fields.entries) entry.key: entry.value.text.split('\n')};
      await StandaloneBlocking(enabled: current.enabled, dim: current.dim,
          inherit: current.inherit, rules: rules).save();
      if (mounted) setState(() => _notice = 'Saved. Enable Website modifications and restart to apply.');
    } catch (_) {
      if (mounted) setState(() => _notice = 'Invalid rule or storage unavailable. Correct IDs or shorten rules.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    for (final field in _fields.values) { field.dispose(); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final value = _value;
    return Scaffold(appBar: AppBar(title: const Text('Bot blocking')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const Text('Local filtering only. Existing QoL lists can be read without copying or modifying them. No automated ratings or cloud operations.'),
        if (_notice != null) Text(_notice!),
        if (value != null) ...[
          SwitchListTile(title: const Text('Enable blocking'), value: value.enabled,
            onChanged: _busy ? null : (v) => _change(enabled: v)),
          SwitchListTile(title: const Text('Dim rather than hide'), value: value.dim,
            onChanged: _busy ? null : (v) => _change(dim: v)),
          SwitchListTile(title: const Text('Use existing QoL blocked lists'), value: value.inherit,
            onChanged: _busy ? null : (v) => _change(inherit: v)),
          const Text('One rule per line. Edit or remove entries to unblock locally; inherited entries must be managed in QoL.'),
          for (final entry in _fields.entries)
            Padding(padding: const EdgeInsets.only(top: 12),
              child: TextField(controller: entry.value, enabled: !_busy, maxLines: 4,
                decoration: InputDecoration(border: const OutlineInputBorder(),
                  labelText: switch (entry.key) {
                    'ids' => 'Blocked chatbot UUIDs', 'names' => 'Exact names',
                    'words' => 'Words or phrases', 'creators' => 'Creator handles',
                    'tags' => 'Exact tags', _ => 'Not interested chatbot UUIDs',
                  }))),
          const SizedBox(height: 12),
          FilledButton(onPressed: _busy ? null : _save, child: const Text('Save local rules')),
        ],
      ]));
  }
}
