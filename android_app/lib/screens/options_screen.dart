import '../services/android_compatibility_registry.dart';
import '../services/android_private_sync_vault.dart';
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/settings_service.dart';
import '../services/android_read_diagnostics.dart';
import '../services/android_private_storage.dart';
import '../services/android_report_links.dart';
import '../services/android_options_changes.dart';
import '../services/app_log_service.dart';
import '../services/js_bundle_service.dart';

/// Displays the extension's real options.html inside the Android app.
///
/// This intentionally uses the same HTML/CSS/JS as the desktop extension so
/// newly added QOL settings do not need to be recreated as Flutter widgets.
class OptionsScreen extends StatefulWidget {
  final AndroidOptionsChanges storageChanges;
  final String extensionVersion;
  final JsBundleService bundleService;
  final Future<Map<String, dynamic>?> Function() onQueryMainTab;
  final Future<dynamic> Function(dynamic message) onSendMainTabMessage;

  const OptionsScreen({
    super.key,
    required this.storageChanges,
    required this.extensionVersion,
    required this.bundleService,
    required this.onQueryMainTab,
    required this.onSendMainTabMessage,
  });

  @override
  State<OptionsScreen> createState() => _OptionsScreenState();
}

class _OptionsScreenState extends State<OptionsScreen> {
  bool _rendererGone = false;
  bool get _documentCurrent => mounted && !_rendererGone;
  bool _isLoading = true;
  late final String _optionsHtml;
  late final Map<String, String?> _optionsSupport;

  @override
  void initState() {
    super.initState();
    _optionsHtml = widget.bundleService.optionsHtml;
    _optionsSupport = {for (final name in const ['CHANGELOG.md', 'CHANGELOG-LEGACY.md', 'features.md']) name: widget.bundleService.optionsSupportText(name)};
    unawaited(AppLogService.instance.log('AndroidOptions', 'Options route created'));
  }

  @override
  void dispose() {
    unawaited(AppLogService.instance.log('AndroidOptions',
        'Options route disposed; rendererGone=$_rendererGone; nativeSaveBusy=$_nativeSaveBusy'));
    super.dispose();
  }
  double _progress = 0;
  // DS_ANDROID_034_OPTIONS_REFRESH: owned by the route.
  bool _nativeSaveBusy = false;
  DateTime? _lastNativeStorageSample;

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

  Map<String, dynamic>? _decodeNativeSaveArgs(List<dynamic> args) {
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
    return Map<String, dynamic>.from(raw);
  }

  Uint8List _nativeSaveBytes(Map<String, dynamic> data) {
    final encoded = data['base64'];
    if (encoded is String && encoded.trim().isNotEmpty) {
      try {
        final clean = encoded.contains(',')
            ? encoded.substring(encoded.indexOf(',') + 1)
            : encoded;
        return Uint8List.fromList(base64Decode(clean));
      } catch (_) {
        // Fall through to textual payload.
      }
    }

    return Uint8List.fromList(
      utf8.encode('${data['text'] ?? data['content'] ?? ''}'),
    );
  }

  // DS_ANDROID_V062_VERIFIED_EXPORT: do not trust a file-picker filename as proof.
  Future<Map<String, dynamic>> _saveFromOptionsBridge(
    List<dynamic> args, {
    String dialogTitle = 'Save File',
  }) async {
    if (_nativeSaveBusy) return {'ok': false, 'error': 'save-busy'};
    _nativeSaveBusy = true;
    try {
      final data = _decodeNativeSaveArgs(args);
      if (data == null) return {'ok': false, 'error': 'invalid payload'};
      final bytes = _nativeSaveBytes(data);
      if (bytes.isEmpty) return {'ok': false, 'error': 'empty file', 'bytes': 0};
      final filename = _safeNativeFilename(
        data['filename'] ?? data['fileName'],
        fallback: 'spicychat-qol-export.txt',
      );
      final lower = filename.toLowerCase();
      final inferredMime = lower.endsWith('.gz')
          ? 'application/gzip'
          : lower.endsWith('.txt') ? 'text/plain;charset=utf-8'
          : lower.endsWith('.json') ? 'application/json;charset=utf-8'
          : lower.endsWith('.html') || lower.endsWith('.htm')
              ? 'text/html;charset=utf-8'
          : lower.endsWith('.md') ? 'text/markdown;charset=utf-8'
          : 'application/octet-stream';
      final requestedMime = (data['mimeType'] ?? '').toString().trim();
      final mime = requestedMime.isEmpty || requestedMime == 'application/octet-stream'
          ? inferredMime : requestedMime;
      final encodedBytes = bytes.length > 256 * 1024
          ? await compute(base64Encode, bytes)
          : base64Encode(bytes);
      // Persist the attempt before opening SAF, so a process death while the
      // picker is open is distinguishable from an ordinary export failure.
      await AppLogService.instance.log('NativeExport',
          'Options export picker requested; expectedBytes=${bytes.length}');
      await AppLogService.instance.flush();
      final native = await const MethodChannel('uk.drache.spicychatqol/app_info')
          .invokeMapMethod<String, dynamic>('saveVerifiedFile', {
        'filename': filename,
        'mimeType': mime,
        'base64': encodedBytes,
      });
      unawaited(AppLogService.instance.log('NativeExport',
          'Options export result: verified=${native?['verified'] == true}; '
          'canceled=${native?['canceled'] == true}; '
          'bytes=${native?['bytes'] ?? 0}; '
          'expectedBytes=${bytes.length}'));
      if (native?['canceled'] == true) return {'ok': false, 'canceled': true};
      final verified = native?['ok'] == true && native?['verified'] == true &&
          native?['bytes'] == bytes.length;
      if (!verified) {
        return {
        'ok': false,
        'error': native?['error'] ?? 'save-unverified',
        'bytes': native?['bytes'] ?? 0,
      };
      }
      if (mounted && !_rendererGone) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved $filename (${bytes.length} bytes)')),
        );
      }
      // DS_ANDROID_V066_VERIFIED_RESULT: shared QoL 0.2.66 requires byte aliases.
      return {
        'ok': true, 'success': true, 'verified': true,
        'bytes': bytes.length, 'bytesWritten': bytes.length,
        'savedBytes': bytes.length, 'fileSize': bytes.length,
        'filename': filename, 'name': filename,
        if (native?['uri'] is String) 'uri': native?['uri'],
      };
    } catch (error) {
      debugPrint('[Options] verified native save failed: $error');
      return {'ok': false, 'error': error.toString()};
    } finally {
      _nativeSaveBusy = false;
    }
  }

  Future<Map<String, dynamic>?> _pickFileForOptionsBridge(
    List<dynamic> args,
  ) async {
    try {
      dynamic raw;
      if (args.isNotEmpty) raw = args.first;
      if (raw is String && raw.trim().isNotEmpty) {
        try {
          raw = jsonDecode(raw);
        } catch (_) {
          raw = null;
        }
      }

      final data = raw is Map
          ? Map<String, dynamic>.from(raw)
          : const <String, dynamic>{};
      final requested = data['allowedExtensions'];
      final allowedExtensions = requested is List
          ? requested
              .map((value) => value.toString().toLowerCase().trim())
              .where((value) => RegExp(r'^[a-z0-9]{1,12}$').hasMatch(value))
              .toSet()
              .toList()
          : <String>[];

      final result = await FilePicker.platform.pickFiles(
        type: allowedExtensions.isEmpty ? FileType.any : FileType.custom,
        allowedExtensions:
            allowedExtensions.isEmpty ? null : allowedExtensions,
        allowMultiple: false,
        withData: true,
      );
      if (result == null || result.files.isEmpty) return null;

      final picked = result.files.first;
      Uint8List? bytes = picked.bytes;
      if (bytes == null && picked.path != null) {
        bytes = await File(picked.path!).readAsBytes();
      }
      if (bytes == null) return null;

      return {
        'name': picked.name,
        'fileName': picked.name,
        'filename': picked.name,
        'text': utf8.decode(bytes, allowMalformed: true),
        'base64': base64Encode(bytes),
      };
    } catch (e) {
      debugPrint('[Options] native picker error: $e');
      return null;
    }
  }

  bool _isSpicyChatUrl(Uri uri) {
    final host = uri.host.toLowerCase();
    return (uri.scheme == 'http' || uri.scheme == 'https') &&
        (host == 'spicychat.ai' || host.endsWith('.spicychat.ai'));
  }

  void _openSpicyChatInMainWebView(Uri uri) {
    if (!_documentCurrent) return;
    Navigator.of(context).pop(uri.toString());
  }

  void _registerHandlers(InAppWebViewController controller) {
    final settingsService = Provider.of<SettingsService>(
      context,
      listen: false,
    );

    // Every newly admitted callback must belong to a live Options document.
    // Already admitted native transactions retain their existing completion
    // semantics; renderer loss is not permission to retry or cancel a write.
    void register({
      required String handlerName,
      required dynamic Function(List<dynamic>) callback,
    }) {
      controller.addJavaScriptHandler(
        handlerName: handlerName,
        callback: (args) {
          if (!_documentCurrent) {
            final error = {'ok': false, '__dsAndroidStorageError': true, 'error': 'document-stale'};
            return handlerName == 'optionsStorageGet' ? jsonEncode(error) : error;
          }
          return callback(args);
        },
      );
    }

    register(
      handlerName: 'androidPrivateSyncVault',
      callback: (args) async {
        if (!_documentCurrent || !const {'0.3.32','0.3.33','0.3.34','0.3.35','0.3.36','0.3.37','0.3.38'}.contains(widget.extensionVersion) || args.isEmpty) return {'ok':false};
        try {
          final account = await widget.onSendMainTabMessage({'type':'DSQ_ANDROID_PRIVATE_SCOPE'});
          return await AndroidPrivateSyncVault.request(args.first, settingsService, account is String ? account : null, () => _documentCurrent);
        } catch (_) { return {'ok':false}; }
      },
    );

    register(
      handlerName: 'optionsStorageGet',
      callback: (args) async {
        // DS_ANDROID_031_RELIABILITY_V1: measure native execution, not JS wait.
        final clock = Stopwatch()..start();
        final diagnostics = AndroidReadDiagnostics.instance;
        final stamp = diagnostics.start();
        try {
          final rawKeys = args.isNotEmpty ? args.first?.toString() : null;
          final keys = rawKeys == null || rawKeys.isEmpty
              ? null
              : jsonDecode(rawKeys);
          final readStart = clock.elapsedMilliseconds;
          // DS_ANDROID_STORAGE_PRESSURE_V1: avoid large decode/encode on UI.
          final result = await settingsService.storageGetJson(keys, isCurrent: () => _documentCurrent);
          final response = result.response;
          final total = clock.elapsedMilliseconds;
          final now = DateTime.now();
          final previous = _lastNativeStorageSample;
          final sample = diagnostics.finish(stamp, stale: !_documentCurrent);
          if (!sample.eligible || (total >= 100 && (previous == null || now.difference(previous) >= const Duration(seconds: 15)))) {
            _lastNativeStorageSample = now;
            unawaited(AppLogService.instance.log('NativeStorage', 'Options read total=${total}ms '
                'decodeKeys=${readStart}ms projection=${total - readStart}ms '
                'mutationWaitMs=${result.mutationWaitMs} snapshotMs=${result.snapshotMs} queueMs=${result.queueMs} '
                'workerElapsedMs=${result.workerMs} dispatchWaitMs=${result.dispatchMs} sharedProjection=${result.sharedProjection} '
                '${sample.fields} keys=${result.keyCount} chars=${response.length}'));
          }
          return _documentCurrent ? response : jsonEncode({'__dsAndroidStorageError': true, 'error': 'document-stale'});
        } on AndroidReadCanceled catch (e) {
          final sample = diagnostics.finish(stamp, canceled: true);
          unawaited(AppLogService.instance.log('NativeStorage', 'Options read canceled reason=${e.reason} ${sample.fields}'));
          return jsonEncode({'__dsAndroidStorageError': true, 'error': e.reason});
        } catch (e) {
          diagnostics.finish(stamp, canceled: true);
          debugPrint('[Options] storageGet error: $e');
          return jsonEncode({'__dsAndroidStorageError': true, 'error': 'storage-read-failed'});
        }
      },
    );

    // DS_ANDROID_V061_KEYLIST: Options can list storage names without decoding backups.
    register(
      handlerName: 'optionsStorageGetKeys',
      callback: (args) async {
        try {
          return await settingsService.storageGetKeys();
        } catch (e) {
          debugPrint('[Options] storageGetKeys error: $e');
          return {'__dsAndroidStorageError': true, 'error': 'storage-read-failed'};
        }
      },
    );

    register(
      handlerName: 'optionsStorageSet',
      callback: (args) async {
        try {
          if (!_documentCurrent || args.isEmpty) return {'ok': false, 'error': 'invalid-write'};
          final decoded = jsonDecode(args.first.toString());
          if (decoded is! Map) return {'ok': false, 'error': 'invalid-write'};
          await widget.storageChanges.track(() => settingsService.storageSet(
            Map<String, dynamic>.from(decoded),
          ));
          return {'ok': true};
        } catch (e) {
          debugPrint('[Options] storageSet error: $e');
          return {'ok': false, 'error': 'storage-write-unconfirmed'};
        }
      },
    );

    // A single native storage mutation returns the committed old/new delta.
    // Keep the legacy optionsStorageSet handler for older callers.
    register(
      handlerName: 'optionsStorageSetWithChanges',
      callback: (args) async {
        try {
          if (!_documentCurrent || args.length != 1) return {'ok': false, 'error': 'invalid-write'};
          final decoded = jsonDecode(args.first.toString());
          if (decoded is! Map) return {'ok': false, 'error': 'invalid-write'};
          final changes = await widget.storageChanges.track(() => settingsService.storageSetWithChanges(
            Map<String, dynamic>.from(decoded),
          ));
          return {'ok': true, 'changes': changes};
        } catch (_) {
          return {'ok': false, 'error': 'storage-write-unconfirmed'};
        }
      },
    );
    register(
      handlerName: 'optionsConfirmLocalBulkRemoval',
      callback: (args) async {
        try {
          if (!_documentCurrent || args.length != 2) return {'ok':false,'error':'Invalid selection'};
          final key = args[0].toString();
          final raw = jsonDecode(args[1].toString());
          if (raw is! List || raw.any((value) => value is! String)) {
            return {'ok':false,'error':'Invalid selected IDs'};
          }
          final ids = raw.cast<String>().toSet();
          final plan = await settingsService.androidPrepareLocalBulkRemoval(key, ids);
          if (!mounted || _rendererGone) return {'ok':false,'error':'Settings closed'};
          final label = {'blockedBots':'Blocked bots','favoriteBots':'Favorite history','laterBots':'Later'}[key]!;
          final approved = await showDialog<bool>(context:context,builder:(dialogContext)=>AlertDialog(
            title:Text('Remove ${ids.length} selected bots?'),
            content:Text('$label: only the selected IDs will be removed. This is local to Android. Cloud Sync for this list must be off; enabling it again may bring back cloud entries. A recovery copy is retained.'),
            actions:[TextButton(onPressed:()=>Navigator.of(dialogContext).pop(false),child:const Text('Cancel')),
              FilledButton(onPressed:()=>Navigator.of(dialogContext).pop(true),child:const Text('Remove selected'))],
          ));
          if (approved != true || !_documentCurrent) return {'ok':false,'cancelled':true};
          final changes = await widget.storageChanges.track(()=>settingsService.androidCompareCloudStorage(
            plan.expected,plan.payload,isCurrent:()=>_documentCurrent,confirmedRemovalKey:key,confirmedRemovalIds:ids,
          ));
          return {'ok':true,'changes':changes};
        } catch (error) {
          // These errors contain only safe local validation status, not values.
          return {'ok':false,'error':error is StateError ? error.message : 'Bulk removal not confirmed; refresh the saved list.'};
        }
      },
    );
    register(
      handlerName: 'optionsCompareCloudStorage',
      callback: (args) async {
        try {
          if (!_documentCurrent || args.length != 2) return {'ok': false};
          final expected = jsonDecode(args[0].toString()) as Map<String, dynamic>;
          final payload = jsonDecode(args[1].toString()) as Map<String, dynamic>;
          final changes = await widget.storageChanges.track(() => settingsService.androidCompareCloudStorage(
            expected, payload, isCurrent: () => _documentCurrent,
          ));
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
    register(
      handlerName: 'optionsStorageRemoveWithChanges',
      callback: (args) async {
        try {
          if (!_documentCurrent || args.length != 1) return {'ok': false, 'error': 'invalid-removal'};
          final decoded = jsonDecode(args.first.toString());
          if (decoded is! List || decoded.any((key) => key is! String)) {
            return {'ok': false, 'error': 'invalid-removal'};
          }
          final changes = await widget.storageChanges.track(() => settingsService.storageRemoveWithChanges(decoded));
          return {'ok': true, 'changes': changes};
        } catch (_) {
          return {'ok': false, 'error': 'storage-removal-unconfirmed'};
        }
      },
    );
    register(
      handlerName: 'optionsStorageRemove',
      callback: (args) async {
        try {
          final rawKeys = args.isNotEmpty ? args.first?.toString() : null;
          final keys = rawKeys == null || rawKeys.isEmpty
              ? const <dynamic>[]
              : jsonDecode(rawKeys);
          if (!_documentCurrent) return {'ok': false, 'error': 'document-stale'};
          await widget.storageChanges.track(() => settingsService.storageRemove(keys));
          return {'ok': true};
        } catch (e) {
          debugPrint('[Options] storageRemove error: $e');
          return {'ok': false, 'error': 'storage-removal-unconfirmed'};
        }
      },
    );

    register(
      handlerName: 'optionsStorageGetBytesInUse',
      callback: (args) async {
        try {
          final rawKeys = args.isNotEmpty ? args.first?.toString() : null;
          final keys = rawKeys == null || rawKeys.isEmpty
              ? null
              : jsonDecode(rawKeys);
          return await settingsService.storageGetBytesInUse(keys);
        } catch (e) {
          debugPrint('[Options] storageGetBytesInUse error: $e');
          return null;
        }
      },
    );

    register(
      handlerName: 'optionsStorageClear',
      callback: (args) async {
        try {
          if (!_documentCurrent) return {'ok': false, 'error': 'document-stale'};
          await widget.storageChanges.track(settingsService.storageClear);
          return {'ok': true};
        } catch (e) {
          debugPrint('[Options] storageClear error: $e');
          return {'ok': false, 'error': 'storage-clear-unconfirmed'};
        }
      },
    );

    register(
      handlerName: 'copyToClipboard',
      callback: (args) async {
        if (!_documentCurrent || args.length != 1 || args.first is! String ||
            (args.first as String).length > 2000000) {
          return {'ok':false};
        }
        try {
          await Clipboard.setData(ClipboardData(text: args.first as String));
          return {'ok':true};
        } catch (_) { return {'ok':false}; }
      },
    );
    // Browser extension downloads do not reliably work from a local
    // file:// options page inside Android WebView. Route them through the same
    // native file picker used by the app's cogwheel backup.
    register(
      handlerName: 'exportChat',
      callback: (args) => _saveFromOptionsBridge(
        args,
        dialogTitle: 'Save Export',
      ),
    );

    register(
      handlerName: 'saveFile',
      callback: (args) => _saveFromOptionsBridge(args),
    );

    register(
      handlerName: 'pickFiles',
      callback: (args) => _pickFileForOptionsBridge(args),
    );

    // Android Options is a separate local WebView, so normal extension
    // background/tabs messaging cannot discover the live SpicyChat page.
    // Expose only the one real main WebView as a synthetic active tab.
    register(
      handlerName: 'optionsMainTabQuery',
      callback: (args) async {
        try {
          return await widget.onQueryMainTab();
        } catch (e) {
          debugPrint('[Options] main tab query error: $e');
          return null;
        }
      },
    );

    register(
      handlerName: 'optionsMainTabMessage',
      callback: (args) async {
        if (args.isEmpty) return null;

        try {
          final decoded = jsonDecode(args.first.toString());
          // DS_ANDROID_QOL_032_LARGE_PROTOCOL_V1: native store operations do
          // not depend on the main WebView responding to Settings messages.
          if (decoded is Map) {
            final type = (decoded['type'] ?? '').toString();
            if (AndroidReportLinks.types.contains(type)) {
              if (!AndroidCompatibilityRegistry.reportSettings.contains(widget.extensionVersion) ||
                  !AndroidReportLinks.permitsOptions(type)) {
                return {'ok':false};
              }
              Future<Map<String,dynamic>> run() => settingsService.androidReportLinks(
                Map<String,dynamic>.from(decoded), current: () => _documentCurrent);
              return type == AndroidReportLinks.clearType
                  ? await widget.storageChanges.track(run) : await run();
            }
            // DS_ANDROID_033_PRIVATE_ENGINE_V1: explicit maintenance in Settings.
            if (type == 'DS_CHAT_EXPORT_CHECKPOINT') {
              return jsonDecode(await AndroidPrivateStorage.request(decoded,
                  url: '', version: widget.extensionVersion, settings: true));
            }
            if (type.startsWith('DS_SCT_')) {
              return {'ok': false, 'status': 'unsupported-on-android'};
            }
            if (type == 'DS_LARGE_STORAGE_GET') {
              return await settingsService.storageLargeValuesJson(decoded['keys'], isCurrent: () => _documentCurrent);
            }
            if (type == 'DS_LARGE_STORAGE_SET') {
              return await widget.storageChanges.track(() => settingsService.storageLargeReplace(decoded['values']));
            }
            if (type == 'DS_LARGE_STORAGE_REMOVE_RECORDS') {
              return await widget.storageChanges.track(() => settingsService.storageLargeRemoveRecords(decoded['key'], decoded['ids']));
            }
            if (type == 'DS_LARGE_STORAGE_REMOVE') {
              return await widget.storageChanges.track(() => settingsService.storageLargeClear(decoded['keys']));
            }
          }
          // DS_ANDROID_RECORD_MERGE_V2: no main WebView relay for native writes.
          if (decoded is Map && decoded['type'] == 'DS_LARGE_STORAGE_MERGE') {
            return await widget.storageChanges.track(() => settingsService.storageLargeMerge(
              decoded['key'], decoded['entries'],
            ));
          }
          if (decoded is Map && decoded['type'] == 'DS_LARGE_STORAGE_GET_RECORDS') {
            return jsonDecode(await settingsService.storageLargeRecordsJson(
              decoded['key'], decoded['ids'],
            ));
          }
          // DS_ANDROID_QOL_299_RECORD_COUNTS_V1: native storage overview.
          // Does not need a live content WebView or transfer any saved records.
          if (decoded is Map && decoded['type'] == 'DS_LARGE_STORAGE_STATS') {
            try {
              final stats = await settingsService.storageLargeRecordStats(
                decoded['keys'],
              );
              return <String, dynamic>{'ok': true, 'stats': stats};
            } catch (_) {
              return <String, dynamic>{
                'ok': false,
                'stats': <String, int>{},
                'error': 'Android saved-record counts unavailable',
              };
            }
          }
          return await widget.onSendMainTabMessage(decoded);
        } catch (e) {
          debugPrint('[Options] main runtime message error: $e');
          return null;
        }
      },
    );

    register(
      handlerName: 'optionsReadBundledText',
      callback: (args) async {
        if (args.isEmpty) return null;
        final name = args.first.toString();
        if (name != 'CHANGELOG.md' && name != 'CHANGELOG-LEGACY.md' && name != 'features.md') {
          return null;
        }

        try {
          return _optionsSupport[name] ??
              await rootBundle.loadString('assets/options/$name');
        } catch (e) {
          debugPrint('[Options] Could not read bundled $name: $e');
          return null;
        }
      },
    );

    register(
      handlerName: 'optionsOpenMainAction',
      callback: (args) async {
        if (args.isEmpty || !_documentCurrent) return false;

        final action = args.first.toString().trim();
        if (action == 'commandPalette') {
          Navigator.of(context).pop('ds-action:command-palette');
          return true;
        }

        return false;
      },
    );

    register(
      handlerName: 'optionsOpenExternal',
      callback: (args) async {
        if (args.isEmpty) return false;
        final uri = Uri.tryParse(args.first.toString());
        if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
          return false;
        }

        // The Options bridge sends every normal HTTP(S) link through this
        // handler. Keep SpicyChat destinations inside the APK; only genuinely
        // external destinations should leave for the system browser.
        if (_isSpicyChatUrl(uri)) {
          _openSpicyChatInMainWebView(uri);
          return true;
        }

        try {
          return await launchUrl(
            uri,
            mode: LaunchMode.externalApplication,
          );
        } catch (e) {
          debugPrint('[Options] Could not open $uri: $e');
          return false;
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('SpicyChat QOL Options'),
      ),
      body: Stack(
        children: [
          if (!_rendererGone)
          InAppWebView(
            initialData: InAppWebViewInitialData(
              data: _optionsHtml,
              mimeType: 'text/html',
              encoding: 'utf-8',
            ),
            initialUserScripts: UnmodifiableListView<UserScript>([
              UserScript(
                source:
                    'window.__spicyChatQolBundledVersion = ${jsonEncode(widget.extensionVersion)};',
                injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
              ),
            ]),
            initialSettings: InAppWebViewSettings(
              javaScriptEnabled: true,
              javaScriptCanOpenWindowsAutomatically: true,
              supportMultipleWindows: true,
              domStorageEnabled: true,
              allowFileAccess: true,
              allowContentAccess: true,
              allowFileAccessFromFileURLs: true,
              allowUniversalAccessFromFileURLs: false,
              useShouldOverrideUrlLoading: true,
              supportZoom: false,
              builtInZoomControls: false,
              displayZoomControls: false,
            ),
            onWebViewCreated: _registerHandlers,
            onRenderProcessGone: (_, detail) {
              if (!_documentCurrent) return;
              setState(() {
                _rendererGone = true;
                _isLoading = false;
              });
              unawaited(AppLogService.instance.log('AndroidOptions',
                  'Options renderer stopped; didCrash=${detail.didCrash}; explicit reopen required',
                  level: detail.didCrash ? 'ERROR' : 'WARN'));
            },
            onLoadStart: (_, _) {
              if (_documentCurrent) setState(() => _isLoading = true);
            },
            onLoadStop: (_, _) {
              if (_documentCurrent) setState(() => _isLoading = false);
            },
            onProgressChanged: (_, progress) {
              if (_documentCurrent) {
                setState(() => _progress = progress / 100);
              }
            },
            onCreateWindow: (_, action) async {
              final url = action.request.url;
              if (url == null) return false;

              if (_isSpicyChatUrl(url)) {
                _openSpicyChatInMainWebView(url);
                return false;
              }

              if (url.scheme == 'http' || url.scheme == 'https') {
                try {
                  await launchUrl(
                    url,
                    mode: LaunchMode.externalApplication,
                  );
                } catch (e) {
                  debugPrint('[Options] Could not open popup $url: $e');
                }
              }
              return false;
            },
            shouldOverrideUrlLoading: (_, action) async {
              final url = action.request.url;
              if (url == null || url.scheme == 'file') {
                return NavigationActionPolicy.ALLOW;
              }

              if (_isSpicyChatUrl(url)) {
                _openSpicyChatInMainWebView(url);
                return NavigationActionPolicy.CANCEL;
              }

              if (url.scheme == 'http' || url.scheme == 'https') {
                try {
                  await launchUrl(
                    url,
                    mode: LaunchMode.externalApplication,
                  );
                } catch (e) {
                  debugPrint('[Options] Could not open $url: $e');
                }
                return NavigationActionPolicy.CANCEL;
              }

              return NavigationActionPolicy.CANCEL;
            },
            onConsoleMessage: (_, message) {
              if (kDebugMode) {
                debugPrint('[Options Console] ${message.message}');
              }
            },
          ),
          if (_rendererGone)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Android stopped the Options renderer. Close Options and reopen it when ready. An interrupted write is not automatically retried.'),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Close Options'),
                    ),
                  ],
                ),
              ),
            ),
          if (_isLoading)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(
                value: _progress > 0 ? _progress : null,
                minHeight: 3,
              ),
            ),
        ],
      ),
    );
  }
}
