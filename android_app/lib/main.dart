import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:provider/provider.dart';

import 'services/settings_service.dart';
import 'services/js_bundle_service.dart';
import 'services/qol_update_service.dart';
import 'services/app_log_service.dart';
import 'services/android_read_diagnostics.dart';
import 'services/android_process_exit_history.dart';
import 'services/android_tabs_service.dart';
import 'services/android_ui_service.dart';
import 'services/android_update_service.dart';
import 'screens/webview_screen.dart';
import 'screens/standalone_host_screen.dart';
import 'services/standalone_mode.dart';
import 'services/standalone_features.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AndroidReadDiagnostics.instance.install();

  final appLog = AppLogService.instance;
  await appLog.init();
  unawaited(appLog.log('Startup', 'Application process starting'));
  // DS_ANDROID_STORAGE_PRESSURE_V1: Android's historical process-exit reason
  // is stronger evidence than inferring OOM from a new process ID.
  if (defaultTargetPlatform == TargetPlatform.android) {
    unawaited(() async {
      try {
        final rows = await const MethodChannel('uk.drache.spicychatqol/app_info')
            .invokeListMethod<dynamic>('getRecentAppExitReasons')
            .timeout(const Duration(seconds: 3));
        if (rows != null) {
          final history = await AndroidProcessExitHistory.record(rows);
          for (final row in history.added) {
            final reason = row['reason'] as int;
            await appLog.log('ProcessExit', 'historical application process exit '
                'reason=${AndroidProcessExitHistory.reasonLabel(reason)} '
                'confirmedCrash=${AndroidProcessExitHistory.confirmedCrash(reason)} $row');
          }
          final crashes = history.retained.where((row) =>
              AndroidProcessExitHistory.confirmedCrash(row['reason'] as int)).length;
          await appLog.log('ProcessExit', 'newHistoricalRecordsThisStartup=${history.added.length}; '
              'retainedUniqueApplicationExits=${history.retained.length}; '
              'retainedConfirmedApplicationCrashes=$crashes; '
              'historyBound=${AndroidProcessExitHistory.maxRetained}; not renderer exits');
        }
      } catch (_) {
        await appLog.log('ProcessExit', 'Android exit history unavailable');
      }
    }());
  }

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    unawaited(
      appLog.log(
        'FlutterError',
        details.exceptionAsString(),
        level: 'ERROR',
        error: details.exception,
        stackTrace: details.stack,
      ),
    );
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    unawaited(
      appLog.log(
        'PlatformError',
        'Unhandled platform/Dart error',
        level: 'ERROR',
        error: error,
        stackTrace: stack,
      ),
    );
    return true;
  };

  if (defaultTargetPlatform == TargetPlatform.android && kDebugMode) {
    try {
      await InAppWebViewController.setWebContentsDebuggingEnabled(true);
    } catch (e, stackTrace) {
      unawaited(
        appLog.log(
          'Startup',
          'Could not enable WebView debugging',
          level: 'WARN',
          error: e,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  // Select the independent host before allocating legacy QoL storage or
  // bundle services. Never migrate preferences merely by changing modes.
  var standalone = false;
  try {
    standalone = await StandaloneMode.selected();
  } catch (_) {
    unawaited(appLog.log('Standalone', 'Could not read runtime preference; using existing runtime', level: 'WARN'));
  }
  if (standalone) {
    final ui = AndroidUiService();
    final updates = AndroidUpdateService();
    await ui.init();
    try { await updates.init(); } catch (_) {
      unawaited(appLog.log('Standalone', 'APK updater initialization failed', level: 'WARN'));
    }
    unawaited(appLog.log('Standalone', 'Launching isolated host path; no optional bundle initialized'));
    var features = const StandaloneFeatures();
    try { features = await StandaloneFeatures.load(); } catch (_) {
      unawaited(appLog.log('Standalone', 'Website preferences unreadable; built-in modifications disabled', level: 'WARN'));
    }
    runApp(StandaloneHostApp(ui: ui, updates: updates, features: features));
    return;
  }

  final settingsService = SettingsService();
  try {
    await settingsService.init();
    unawaited(
      appLog.log(
        'Startup',
        settingsService.persistentStorageAvailable
            ? 'Settings service initialized'
            : 'Settings service running in temporary memory fallback mode',
        level: settingsService.persistentStorageAvailable ? 'INFO' : 'WARN',
      ),
    );
  } catch (e, stackTrace) {
    unawaited(
      appLog.log(
        'Startup',
        'Settings service initialization reported an error; continuing',
        level: 'ERROR',
        error: e,
        stackTrace: stackTrace,
      ),
    );
  }

  final tabsService = AndroidTabsService(conversationProtected: settingsService.isConversationProtected);
  try {
    await tabsService.init();
    unawaited(
      appLog.log(
        'Startup',
        tabsService.enabled
            ? 'Android chat tabs initialized (opt-in enabled)'
            : 'Android chat tabs disabled',
      ),
    );
  } catch (e, stackTrace) {
    unawaited(
      appLog.log(
        'Startup',
        'Android chat-tab service initialization failed; continuing disabled',
        level: 'ERROR',
        error: e,
        stackTrace: stackTrace,
      ),
    );
  }

  final androidUiService = AndroidUiService();
  try {
    await androidUiService.init();
    unawaited(
      appLog.log(
        'Startup',
        'Android UI preferences initialized',
      ),
    );
  } catch (e, stackTrace) {
    unawaited(
      appLog.log(
        'Startup',
        'Android UI preference initialization failed; using defaults',
        level: 'WARN',
        error: e,
        stackTrace: stackTrace,
      ),
    );
  }

  final androidUpdateService = AndroidUpdateService();
  try {
    await androidUpdateService.init();
    unawaited(
      appLog.log(
        'Startup',
        'Android update service initialized',
      ),
    );
  } catch (e, stackTrace) {
    unawaited(
      appLog.log(
        'Startup',
        'Android update service initialization failed; manual checks may retry',
        level: 'WARN',
        error: e,
        stackTrace: stackTrace,
      ),
    );
  }

  final qolUpdateService = QolUpdateService();
  try {
    await qolUpdateService.init();
    unawaited(
      appLog.log(
        'Startup',
        qolUpdateService.hasDownloadedBundle
            ? 'QoL updater initialized with downloaded '
                'v${qolUpdateService.activeVersion}'
            : 'QoL updater initialized; bundled fallback active',
      ),
    );
  } catch (e, stackTrace) {
    unawaited(
      appLog.log(
        'Startup',
        'QoL updater initialization failed; bundled fallback will be used',
        level: 'WARN',
        error: e,
        stackTrace: stackTrace,
      ),
    );
  }

  final bundleService = JsBundleService(qolUpdates: qolUpdateService);
  qolUpdateService.onBundleActivated = bundleService.reloadAfterQolUpdate;
  try {
    await bundleService.loadAssets().timeout(const Duration(seconds: 15));
    unawaited(appLog.log('Startup', 'QoL bundle assets loaded'));
  } catch (e, stackTrace) {
    // A damaged remote bundle must not leave QoL unavailable at launch.
    // Try the last downloaded version, then the APK's bundled assets.
    try {
      final recovered = await qolUpdateService.rollbackToPrevious();
      if (!recovered) await qolUpdateService.disableDownloadedBundle();
      await bundleService.loadAssets().timeout(const Duration(seconds: 15));
      unawaited(appLog.log('Startup',
          recovered ? 'Recovered previous QoL bundle'
              : 'Recovered APK-bundled QoL fallback', level: 'WARN'));
    } catch (recoveryError, recoveryTrace) {
      unawaited(appLog.log('Startup', 'QoL fallback recovery failed',
          level: 'ERROR', error: recoveryError, stackTrace: recoveryTrace));
    }
    unawaited(
      appLog.log(
        'Startup',
        'QoL bundle load failed or timed out; continuing without blocking startup',
        level: 'ERROR',
        error: e,
        stackTrace: stackTrace,
      ),
    );
  }

  unawaited(appLog.log('Startup', 'Launching Flutter UI'));

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settingsService),
        ChangeNotifierProvider.value(value: tabsService),
        ChangeNotifierProvider.value(value: androidUiService),
        ChangeNotifierProvider.value(value: androidUpdateService),
        ChangeNotifierProvider.value(value: qolUpdateService),
      ],
      child: SpicyChatQolApp(bundleService: bundleService),
    ),
  );
}

class SpicyChatQolApp extends StatefulWidget {
  final JsBundleService bundleService;

  const SpicyChatQolApp({super.key, required this.bundleService});

  @override
  State<SpicyChatQolApp> createState() => _SpicyChatQolAppState();
}

class _SpicyChatQolAppState extends State<SpicyChatQolApp> {
  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  bool _automaticUpdateCheckStarted = false;
  Timer? _periodicUpdateTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    if (_automaticUpdateCheckStarted) return;
    _automaticUpdateCheckStarted = true;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_runAutomaticAndroidUpdateCheck());
      unawaited(_runAutomaticQolUpdateCheck());
    });

    _periodicUpdateTimer ??= Timer.periodic(
      const Duration(hours: 12),
      (_) {
        unawaited(_runAutomaticAndroidUpdateCheck());
        unawaited(_runAutomaticQolUpdateCheck());
      },
    );
  }

  Future<void> _runAutomaticAndroidUpdateCheck() async {
    final updates = Provider.of<AndroidUpdateService>(
      context,
      listen: false,
    );

    final didCheck = await updates.maybeCheckAutomatically();

    if (!mounted || !didCheck || !updates.updateAvailable) {
      return;
    }

    final latest = updates.latest;
    if (latest == null) return;

    _messengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text(
          'Android update available: v${latest.versionName}',
        ),
        duration: const Duration(seconds: 10),
        action: SnackBarAction(
          label: 'UPDATE',
          onPressed: () {
            unawaited(updates.openLatestUpdatePage());
          },
        ),
      ),
    );
  }

  Future<void> _runAutomaticQolUpdateCheck() async {
    final updates = Provider.of<QolUpdateService>(
      context,
      listen: false,
    );

    final didCheck = await updates.maybeCheckAutomatically();

    if (!mounted || !didCheck) return;

    if (updates.status == QolUpdateStatus.updated) {
      _messengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text(
            'QoL updated to v${updates.activeVersion}. '
            'New files will be used on the next full SpicyChat page load.',
          ),
          duration: const Duration(seconds: 8),
        ),
      );
    }
  }

  @override
  void dispose() {
    _periodicUpdateTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SpicyChat QOL',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _messengerKey,
      theme: ThemeData(
        brightness: Brightness.dark,
        primarySwatch: Colors.deepPurple,
        scaffoldBackgroundColor: const Color(0xFF0F0F1A),
        colorScheme: const ColorScheme.dark(
          primary: Colors.deepPurpleAccent,
          surface: Color(0xFF1A1A2E),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF1A1A2E),
          foregroundColor: Colors.white,
          elevation: 0,
        ),
      ),
      home: AndroidTabHost(bundleService: widget.bundleService),
    );
  }
}
