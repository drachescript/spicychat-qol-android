import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/settings.dart';
import 'android_read_diagnostics.dart';
import 'android_live_tab_policy.dart';
import 'android_opened_lifecycle.dart';
import 'android_local_feature_storage.dart';
import 'android_native_evidence.dart';
import 'android_cloud_transaction.dart';
import 'android_report_links.dart';
import 'android_storage_coordination.dart';

// Decode and merge once off the UI isolate. Return only changed encoded keys.
Map<String, dynamic> _androidOpenedPromotionWorker(Map<String, dynamic> input) {
  final raw = <String,dynamic>{};
  for (final entry in (input['raw'] as Map).entries) {
    final value = entry.value;
    raw[entry.key as String] = value is String ? jsonDecode(value) : value;
  }
  final result = AndroidOpenedLifecycle.promote(raw, input['rows'] as List<dynamic>, input['now'] as int);
  for (final key in [AndroidOpenedLifecycle.metadataKey, AndroidOpenedLifecycle.historyKey]) {
    if (result.containsKey(key)) result[key] = jsonEncode(result[key]);
  }
  return result;
}

// DS_ANDROID_QOL_299_RECORD_COUNTS_V1: worker-isolate count-only snapshot.
Map<String, int> _countQolRecords(Map<String, Object?> snapshots) {
  final result = <String, int>{};
  for (final entry in snapshots.entries) {
    final raw = entry.value;
    if (raw == null) {
      result[entry.key] = 0;
      continue;
    }
    final decoded = raw is String ? jsonDecode(raw) : raw;
    if (decoded is! Map) {
      throw const FormatException('Unsupported saved-record store');
    }
    final meta = decoded['meta'];
    final records = meta is Map ? meta : decoded;
    final ids = <String>{};
    for (final record in records.entries) {
      if (record.value is! Map) continue;
      final id = record.key.toString().trim();
      if (id.isNotEmpty) ids.add(id);
    }
    result[entry.key] = ids.length;
  }
  return result;
}

// DS_ANDROID_STORAGE_PRESSURE_V1: send only requested records. Do not cache
// an additional decoded archive or return an empty result on malformed data.
String projectNativeStorageRecords(Map<String, dynamic> input) {
  final raw = input['raw'];
  final decoded = raw is String ? jsonDecode(raw) : raw;
  if (decoded != null && decoded is! Map) {
    throw const FormatException('Invalid native record store');
  }
  final source = (decoded as Map?) ?? const <String, dynamic>{};
  final meta = source['meta'];
  final records = meta is Map ? meta : source;
  final result = <String, dynamic>{};
  for (final id in input['ids'] as List<String>) {
    final row = records[id];
    if (row is Map) result[id] = row;
  }
  return jsonEncode({'ok': true, 'records': result});
}

// Same decoding/default semantics as storageGet, with large conversions kept
// off the Flutter UI isolate. Only the serialized response crosses back.
String projectNativeStorageJson(Map<String, dynamic> input) {
  final result = <String, dynamic>{};
  for (final entry in (input['raw'] as Map<String, Object?>).entries) {
    final raw = entry.value;
    if (raw is String) {
      try {
        result[entry.key] = jsonDecode(raw);
      } catch (_) {
        result[entry.key] = raw;
      }
    } else {
      result[entry.key] = raw;
    }
  }
  result.addAll(input['defaults'] as Map<String, dynamic>);
  return jsonEncode(result);
}

// Isolate elapsed time includes OS scheduling and is not CPU time.
({String response, int workerMs}) projectNativeStorageTimed(Map<String, dynamic> input) {
  final clock = Stopwatch()..start();
  final response = projectNativeStorageJson(input);
  return (response: response, workerMs: clock.elapsedMilliseconds);
}

// DS_ANDROID_RECORD_MERGE_V2: preserve the existing JSON envelope and metadata.
// These top-level worker functions do not access Flutter services.
String? mergeNativeStorageRecords(Map<String, dynamic> input) {
  final raw = input['raw'];
  final decoded = raw is String ? jsonDecode(raw) : raw;
  if (decoded != null && decoded is! Map) {
    throw const FormatException('Invalid saved record store');
  }
  final source = Map<String, dynamic>.from((decoded as Map?) ?? {});
  if (source.containsKey('meta') && source['meta'] is! Map) {
    throw const FormatException('Invalid saved record metadata');
  }
  final hasMeta = source['meta'] is Map;
  final records = Map<String, dynamic>.from(hasMeta ? source['meta'] as Map : source);
  final updates = input['entries'] as Map;
  if (updates.length > 10000) throw const FormatException('Too many records');
  var changed = false;
  for (final entry in updates.entries) {
    final id = entry.key;
    if (id is! String || id.isEmpty || id.trim() != id || id.length > 256 ||
        const ['__proto__', 'prototype', 'constructor'].contains(id) || entry.value is! Map) {
      throw const FormatException('Invalid record update');
    }
    if (jsonEncode(records[id]) == jsonEncode(entry.value)) continue;
    records[id] = entry.value;
    changed = true;
  }
  if (!changed) return null;
  return jsonEncode(<String, dynamic>{if (hasMeta) ...source, 'meta': records});
}

// POSIX rename replaces the destination atomically on Android. Never unlink
// the last committed file before the new envelope has been flushed.
dynamic canonicalCloudValue(dynamic value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return <String,dynamic>{for (final key in keys) key: canonicalCloudValue(value[key])};
  }
  if (value is List) return value.map(canonicalCloudValue).toList();
  return value;
}

bool writeNativeLargeEnvelope(Map<String, String> input) {
  final target = File(input['path']!);
  final temp = File('${target.path}.tmp');
  try {
    temp.writeAsStringSync(jsonEncode(<String, String>{
      'key': input['key']!, 'value': input['value']!,
    }), flush: true);
    temp.renameSync(target.path);
    if (input['verify'] == 'true') {
      final committed = jsonDecode(target.readAsStringSync());
      if (committed is! Map || committed['key'] != input['key'] || committed['value'] != input['value']) {
        throw StateError('Native storage readback unconfirmed');
      }
    }
    return true;
  } finally {
    if (temp.existsSync()) temp.deleteSync();
  }
}

// Encode the complete write-ahead journal on the worker isolate, not the UI.
bool writeAndroidCloudJournal(Map<String,dynamic> input) {
  final transaction = AndroidCloudTransaction(Map<String,dynamic>.from(input['before'] as Map),
      Map<String,dynamic>.from(input['after'] as Map));
  return writeNativeLargeEnvelope(<String,String>{'path':input['path'] as String,
    'key':AndroidCloudTransaction.key,'value':transaction.encode()});
}

// Count UTF-8 without constructing a second full-size byte array. Match Dart's
// UTF-8 replacement behavior for unpaired UTF-16 surrogates.
int nativeUtf8Length(String text) {
  var count = 0;
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit < 0x80) {
      count++;
    } else if (unit < 0x800) {
      count += 2;
    } else if (unit >= 0xd800 && unit <= 0xdbff && i + 1 < text.length &&
        text.codeUnitAt(i + 1) >= 0xdc00 && text.codeUnitAt(i + 1) <= 0xdfff) {
      count += 4;
      i++;
    } else {
      count += 3;
    }
  }
  return count;
}

Map<String, int> countNativeStorageBytes(Map<String, Object?> values) {
  return <String, int>{
    for (final entry in values.entries)
      entry.key: nativeUtf8Length(entry.key) + nativeUtf8Length(
        entry.value is String ? entry.value as String : jsonEncode(entry.value)),
  };
}

// DS_ANDROID_QOL_032_LARGE_PROTOCOL_V1: explicit whole-store operations.
// Preserve the current file format; no desktop IndexedDB migration.
Map<String, dynamic> nativeLargeEnvelope(Object? raw) {
  final decoded = raw is String ? jsonDecode(raw) : raw;
  if (raw == null) return <String, dynamic>{'meta': <String, dynamic>{}};
  if (decoded is! Map || (decoded.containsKey('meta') && decoded['meta'] is! Map)) {
    throw const FormatException('Invalid native large store');
  }
  final source = Map<String, dynamic>.from(decoded);
  return source['meta'] is Map ? source : <String, dynamic>{'meta': source};
}

String readNativeLargeValues(Map<String, Object?> raw) => jsonEncode({
  'ok': true,
  'data': {for (final entry in raw.entries) entry.key: nativeLargeEnvelope(entry.value)},
});

Map<String, String> encodeNativeLargeReplacements(Map<String, dynamic> values) {
  final result = <String, String>{};
  for (final entry in values.entries) {
    if (entry.value is! Map) throw const FormatException('Invalid replacement');
    final envelope = nativeLargeEnvelope(entry.value);
    final records = envelope['meta'] as Map;
    if (records.entries.any((row) => row.key is! String ||
        (row.key as String).trim().isEmpty || row.value is! Map)) {
      throw const FormatException('Invalid replacement record');
    }
    result[entry.key] = jsonEncode(envelope);
  }
  return result;
}

({String? encoded, int removed, int count}) removeNativeLargeRecords(
    Map<String, dynamic> input) {
  final envelope = nativeLargeEnvelope(input['raw']);
  final records = Map<String, dynamic>.from(envelope['meta'] as Map);
  var removed = 0;
  for (final id in input['ids'] as List<String>) {
    if (records[id] is Map) {
      records.remove(id);
      removed++;
    }
  }
  return (encoded: removed == 0 ? null : jsonEncode({...envelope, 'meta': records}),
      removed: removed, count: records.values.whereType<Map>().length);
}

String _decodeColdScannerEnvelope(Map<String,String> input) {
  final envelope = jsonDecode(File(input['path']!).readAsStringSync());
  if (envelope is! Map || envelope['key'] != input['key'] || envelope['value'] is! String) {
    throw StateError('Saved scanner record unavailable');
  }
  return envelope['value'] as String;
}

/// Persistent storage backing the Android chrome.storage.local bridge.
///
/// Small values stay in SharedPreferences. Larger JSON/string values use one
/// private file per storage key so QoL features with revision history do not
/// force Android to rewrite a huge SharedPreferences XML file on every save.
/// This matters for QoL 9's Backup Manager (10+ revisions per bot, manual
/// checkpoints, profile snapshots), Lorebook backups, Storydate and RP State.
class SettingsService extends ChangeNotifier {
  SettingsService({Directory? storageDirectoryForTests}) : _storageDirectoryForTests = storageDirectoryForTests;
  final Directory? _storageDirectoryForTests;
  static const _settingsKey = 'settings';
  static const _largeValueThresholdBytes = 32 * 1024;
  static const _largeStorageFolder = 'qol_large_storage_v1';
  // Account/device credentials are intentionally device-local and must never
  // be copied into ordinary QoL backup files.
  static const _qolSyncPrivateBackupKeys = <String>{
    'qolSyncAuthV1',
    'qolSyncStateV1',
    'qolSyncSettingsBaselineV1',
    'dsqScannerSyncConfigV1',
    'dsqScannerVerifiedSessionV1',
    'dsqScannerCloudCacheV1',
    'dsqScannerSyncStatusV1',
    'dsqIdleReadConfigV1',
    'dsqSharedScannerJobV2',
    'dsqSharedScannerCommandV2',
    'dsqIdleReadStatusV1',
    'dsqAndroidScannerLastScanV1',
    'dsqPersonaCorrectionsCloudCacheV1',
    'dsqPersonaLibraryCloudCacheV1',
    'dsqPrivateFyCipherCacheV2',
    'qolSyncBlockedRemovalProofsV1',
    'qolSyncBlockProtectionV1',
  };

  static bool _localRpKey(String key) {
    final name = key.replaceFirst(RegExp(r'^(dsSettingV1:)+'), '');
    return const ['dsqRpConfigV1:', 'dsqRpEvidenceV1:', 'dsqRpStageV1:']
        .any((prefix) => name.startsWith(prefix));
  }

  static bool _durableScannerKey(String key) =>
      _localRpKey(key) ||
      const {'qolSyncBlockedRemovalProofsV1','qolSyncBlockProtectionV1','qolSyncStateV1','qolSyncDevicePrefsV1','qolSyncSettingsBaselineV1','dsqScannerSyncConfigV1','dsqScannerVerifiedSessionV1','dsqScannerSyncStatusV1','dsqIdleReadConfigV1','dsqSharedScannerJobV2','dsqSharedScannerCommandV2','dsqAndroidScannerLastScanV1'}.contains(key) ||
      const ['dsqScannerCausalAckV1:', 'dsqPersonaCorrectionFormatV1:', 'dsqScannerInventoryV2:', 'dsqScannerFavoritesWorkV2:', 'dsqScannerCollectionsWorkV2:', 'dsqScannerMetadataV2:', 'dsqIdleScanV1:', 'dsqNativeMemoryEvidenceV1:', 'dsqHistoryInvalidationsV1:', 'dsqForYouUsageV1:', 'dsqIdleFavoritesV1:', 'dsqScannerCollectionsV2:', 'dsqScannerImportedV1:', 'dsqCloneAncestryV1:', 'dsqPrivateForYouSyncConsentV1:', 'dsqPrivateForYouAutoV1:', 'dsqRecommendationPrefsV1:', 'dsqPrivateReviewsV1:', 'dsqPersonaLibraryV1:', 'dsqPersonaInboxV1:', 'dsqPersonaConsentV1:', 'dsqPersonaImageV1:'].any((prefix) => key.startsWith(prefix));

  SharedPreferences? _prefs;
  Directory? _largeStorageDir;
  final Map<String, String> _largeStringValues = <String, String>{};
  // Only durable scanner data and the explicitly supported record stores are
  // eligible. Keep saved lists, credentials and ordinary settings hot.
  final Set<String> _coldScannerKeys = <String>{};
  static bool _coldScannerKey(String key) => const [
    'dsqScannerInventoryV2:', 'dsqScannerMetadataV2:', 'dsqIdleScanV1:',
    'dsqScannerImportedV1:', 'dsqScannerCollectionsV2:', 'dsqIdleFavoritesV1:',
    'dsqForYouUsageV1:', 'dsqPersonaLibraryV1:', 'dsqPersonaInboxV1:',
    'dsqPersonaImageV1:', 'dsqNativeMemoryEvidenceV1:',
  ].any((prefix) => key.startsWith(prefix));
  static bool _coldRecordKey(String key) => _countableQolStores.contains(key);
  bool _hasLargeValue(String key) => _largeStringValues.containsKey(key) || _coldScannerKeys.contains(key);
  void _rememberLargeValue(String key, String value) {
    // Bound the combined hot scanner cache, not merely individual entries.
    var retainedScannerChars = 0;
    if (_coldScannerKey(key)) {
      for (final entry in _largeStringValues.entries) {
        if (entry.key != key && _coldScannerKey(entry.key)) retainedScannerChars += entry.value.length;
      }
    }
    if (_coldScannerKey(key) && (value.length >= 1024 * 1024 ||
        retainedScannerChars + value.length > 2 * 1024 * 1024 || !_canReuseProjection) ||
        _coldRecordKey(key) && (value.length >= 2 * 1024 * 1024 || !_canReuseProjection)) {
      _largeStringValues.remove(key);
      _coldScannerKeys.add(key);
    } else {
      _coldScannerKeys.remove(key);
      _largeStringValues[key] = value;
    }
  }
  void _evictScannerRawCache() {
    for (final key in _largeStringValues.keys.where((key) => _coldScannerKey(key) || _coldRecordKey(key)).toList()) {
      _largeStringValues.remove(key);
      _coldScannerKeys.add(key);
    }
  }
  String _decodeColdScanner(String key, String raw) {
    final envelope = jsonDecode(raw);
    if (envelope is! Map || envelope['key'] != key || envelope['value'] is! String) {
      throw StateError('Saved scanner record unavailable');
    }
    return envelope['value'] as String;
  }
  String _readColdScannerSync(String key) =>
      _decodeColdScanner(key, _largeFileForKey(key)!.readAsStringSync());
  Future<Object?> _readStorageRaw(String key) async {
    if (!_coldScannerKeys.contains(key)) return _authoritativeRaw(key);
    _requireCloudKeyAvailable(key);
    if (_uncertainRemovals.contains(key)) throw StateError('Storage removal unconfirmed');
    final file = _largeFileForKey(key);
    if (file == null) throw StateError('Saved scanner record unavailable');
    // No cache repopulation. A racing write is detected by the projection
    // revision guard; failed reads never become empty values.
    return compute(_decodeColdScannerEnvelope, <String,String>{'key':key,'path':file.path});
  }
  final Map<String, Object?> _memoryFallback = <String, Object?>{};
  bool _largeStorageReadIncomplete = false;
  final Set<String> _uncertainRemovals = <String>{};
  final _readRevision = AndroidStorageRevision();
  final _projectionReuse = AndroidProjectionReuse();
  bool _androidProjectionForeground = true;
  void setAndroidProjectionForeground(bool foreground) {
    if (_androidProjectionForeground == foreground) return;
    _androidProjectionForeground = foreground;
    _projectionReuse.clear();
    _countCacheEpoch++;
    if (!foreground) {
      _evictScannerRawCache();
      _qolCountCache.clear();
      _nativeByteCounts.clear();
    }
  }
  void releaseAndroidOptionsProjectionCache() {
    _projectionReuse.clear();
    _evictScannerRawCache();
  }
  bool get _canReuseProjection => _androidProjectionForeground &&
      _projectionClock.elapsedMilliseconds >= _projectionPressureUntil;

  final _readFlights = AndroidProjectionFlights<({String response, int queueMs,
      int workerMs, int dispatchMs, int keyCount, int snapshotMs})>();
  final Stopwatch _projectionClock = Stopwatch()..start();
  int _projectionPressureUntil = 0;
  final _androidLedgerReplies = <String,int>{};
  void noteAndroidLedgerReply(String status) {
    // Only fixed native outcome categories; no message/account identifiers.
    const allowed={'complete','scope-unverified','scope-mismatch','scope-timeout','scope-unavailable',
      'invalid-evidence','document-changed','incomplete','ledger-unavailable','preference-unavailable',
      'disabled','cache-unavailable','post-commit-scope-changed','post-commit-scope-unavailable',
      'pressure-at-admission'};
    if(allowed.contains(status)) {
      _androidLedgerReplies[status]=(_androidLedgerReplies[status]??0)+1;
    }
  }
  int _projectionInputChars = 0, _projectionOutputChars = 0;
  int _largestProjectionInput = 0, _largestProjectionOutput = 0;
  int get _readFlightLimit => !_androidProjectionForeground ||
      _projectionClock.elapsedMilliseconds < _projectionPressureUntil ? 1 : 4;
  void noteAndroidMemoryPressure() {
    _projectionPressureUntil = _projectionClock.elapsedMilliseconds + 120000;
    _evictScannerRawCache();
    _projectionReuse.clear();
    _countCacheEpoch++;
    _qolCountCache.clear();
    _nativeByteCounts.clear();
  }
  String get androidProjectionSummary => '${_readFlights.summary}; '
      'workerInputChars=$_projectionInputChars; workerOutputChars=$_projectionOutputChars; '
      'largestInputChars=$_largestProjectionInput; largestOutputChars=$_largestProjectionOutput; '
      'cachedRawLargeKeys=${_largeStringValues.length}; coldScannerKeys=${_coldScannerKeys.where(_coldScannerKey).length}; coldRecordKeys=${_coldScannerKeys.where(_coldRecordKey).length}; '
      'cachedRawLargeChars=${_largeStringValues.values.fold<int>(0, (n, value) => n + value.length)}; '
      'memoryFallbackKeys=${_memoryFallback.length}; countCacheKeys=${_qolCountCache.length}; readFlightLimit=$_readFlightLimit; '
      'completedProjectionHits=${_projectionReuse.hits}; completedProjectionChars=${_projectionReuse.chars}; '
      'completedProjectionEvictions=${_projectionReuse.evictions}; '
      'nativeLedgerOutcomes=$_androidLedgerReplies; rawCharsAreNotHeapBytes=true';

  void _recordProjection(int input, String output) {
    _projectionInputChars += input;
    _projectionOutputChars += output.length;
    if (input > _largestProjectionInput) _largestProjectionInput = input;
    if (output.length > _largestProjectionOutput) _largestProjectionOutput = output.length;
  }
  AppSettings _settings = AppSettings();
  // DS_ANDROID_QOL_299_RECORD_COUNTS_V1: cache only counts and current raw
  // references; writes/removals invalidate the affected key, never stored data.
  static const _countableQolStores = <String>{
    'botArchive', 'botAvailability', 'lorebookStatus',
  };
  final _qolCountCache = <String, (Object?, int)>{};
  int _countCacheEpoch = 0;

  AppSettings get settings => _settings;
  bool get persistentStorageAvailable => _prefs != null;
  bool get largeStorageAvailable => _largeStorageDir != null;
  int get largeStorageKeyCount => _largeStringValues.length + _coldScannerKeys.length;

  Future<void> init() async {
    try {
      _prefs = await SharedPreferences.getInstance();
    } catch (e, stackTrace) {
      debugPrint('[SettingsService] SharedPreferences init failed: $e');
      debugPrintStack(stackTrace: stackTrace);
      _prefs = null;
    }

    await _initLargeStorage();
    await _recoverCloudTransaction();
    if (!_cloudJournalBlocked && _cloudPendingKeys.isEmpty) {
      await _migrateExistingLargeStrings();
    }
    _loadSettings();
  }

  Future<void> _initLargeStorage() async {
    try {
      final support = _storageDirectoryForTests ?? await getApplicationSupportDirectory();
      final dir = Directory('${support.path}/$_largeStorageFolder');
      await dir.create(recursive: true);
      _largeStorageDir = dir;

      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        try {
          final raw = await entity.readAsString();
          final decoded = jsonDecode(raw);
          if (decoded is! Map) {
            _largeStorageReadIncomplete = true;
            continue;
          }
          final key = decoded['key']?.toString() ?? '';
          final value = decoded['value'];
          if (key.isEmpty || value is! String || _largeFilenameForKey(key) != entity.uri.pathSegments.last) {
            _largeStorageReadIncomplete = true;
            continue;
          }
          _rememberLargeValue(key, value);
        } catch (e) {
          _largeStorageReadIncomplete = true;
          debugPrint(
            '[SettingsService] Ignoring unreadable large-storage file '
            '${entity.path}: $e',
          );
        }
      }

      // Stale temp files are safe to discard after startup.
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File && entity.path.endsWith('.tmp')) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    } catch (e, stackTrace) {
      debugPrint('[SettingsService] Large-storage init failed: $e');
      debugPrintStack(stackTrace: stackTrace);
      _largeStorageReadIncomplete = true;
      _largeStorageDir = null;
      _largeStringValues.clear();
      _coldScannerKeys.clear();
    }
  }

  String _hashKey(String key) {
    var hash = 0x811c9dc5;
    for (final byte in utf8.encode(key)) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  String _largeFilenameForKey(String key) {
    final encoded = base64Url.encode(utf8.encode(key)).replaceAll('=', '');
    final safe = encoded.length <= 120
        ? encoded
        : '${encoded.substring(0, 96)}-${_hashKey(key)}';
    return '$safe.json';
  }

  File? _largeFileForKey(String key) {
    final dir = _largeStorageDir;
    if (dir == null) return null;
    return File('${dir.path}/${_largeFilenameForKey(key)}');
  }

  bool _shouldUseLargeStorage(Object? value) {
    return value is String &&
        (value.length >= _largeValueThresholdBytes ||
            (value.length * 3 >= _largeValueThresholdBytes &&
                nativeUtf8Length(value) >= _largeValueThresholdBytes));
  }

  Future<bool> _storeLargeString(String key, String value, {bool cloudTransaction = false}) async {
    if (!cloudTransaction) _requireCloudKeyAvailable(key);
    final file = _largeFileForKey(key);
    if (file == null) return false;

    try {
      await _projectInOrder(() => compute(writeNativeLargeEnvelope, <String, String>{
        'path': file.path, 'key': key, 'value': value,
        if (cloudTransaction || AndroidCloudTransaction.allowedKeys.contains(key) || _durableScannerKey(key) || _coldRecordKey(key)) 'verify': 'true',
      }));

      _rememberLargeValue(key, value);
      _markAndroidChanged(key);
      _memoryFallback.remove(key);
      try {
        await _prefs?.remove(key);
      } catch (_) {}
      return true;
    } catch (e) {
      debugPrint('[SettingsService] Large-storage write failed for "$key": $e');
      return false;
    }
  }

  Future<void> _removeLargeValue(String key) async {
    _largeStringValues.remove(key);
    _coldScannerKeys.remove(key);
    final file = _largeFileForKey(key);
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('[SettingsService] Could not delete large value "$key": $e');
    }
  }

  Future<void> _migrateExistingLargeStrings() async {
    final prefs = _prefs;
    if (prefs == null || _largeStorageDir == null) return;

    List<String> keys;
    try {
      keys = prefs.getKeys().toList(growable: false);
    } catch (_) {
      return;
    }

    var migrated = 0;
    for (final key in keys) {
      if (_hasLargeValue(key)) continue;
      Object? raw;
      try {
        raw = prefs.get(key);
      } catch (_) {
        continue;
      }
      if (!_shouldUseLargeStorage(raw)) continue;
      if (await _storeLargeString(key, raw as String)) migrated++;
    }

    if (migrated > 0) {
      debugPrint(
        '[SettingsService] Migrated $migrated large chrome.storage values '
        'out of SharedPreferences.',
      );
    }
  }

  Object? _rawGet(String key) {
    _requireCloudKeyAvailable(key);
    if (_coldScannerKeys.contains(key)) return _readColdScannerSync(key);
    if (_largeStringValues.containsKey(key)) {
      return _largeStringValues[key];
    }

    try {
      return _prefs?.get(key) ?? _memoryFallback[key];
    } catch (e) {
      debugPrint('[SettingsService] Could not read "$key": $e');
      return _memoryFallback[key];
    }
  }

  // Read only the small preference, using the same authoritative storage rules.
  // Do not rewrite malformed settings or treat a failed backing read as empty.
  Object? _protectedPreferenceRaw;
  Set<String>? _protectedPreferenceIds;
  bool _protectedPreferenceLoaded = false;
  bool isConversationProtected(String url) {
    if (AndroidConversationProtection.conversationId(url) == null) return false;
    try {
      final raw = _authoritativeRaw(AndroidConversationProtection.key);
      if (!_protectedPreferenceLoaded || raw != _protectedPreferenceRaw) {
        _protectedPreferenceIds = raw == null ? <String>{} :
            AndroidConversationProtection.parse(_decodeStoredValue(raw));
        _protectedPreferenceRaw = raw;
        _protectedPreferenceLoaded = true;
      }
      return AndroidConversationProtection.matches(url, _protectedPreferenceIds);
    } catch (_) {
      return true;
    }
  }

  Object? _authoritativeRaw(String key) {
    _requireCloudKeyAvailable(key);
    final prefs = _prefs;
    if (prefs == null || _largeStorageDir == null) {
      throw StateError('Native storage backing store unavailable');
    }
    if (_uncertainRemovals.contains(key)) throw StateError('Storage removal unconfirmed');
    if (_coldScannerKeys.contains(key)) return _readColdScannerSync(key);
    if (_largeStringValues.containsKey(key)) return _largeStringValues[key];
    if (_integrityListKeys.contains(key) && _memoryFallback.containsKey(key)) {
      throw StateError('Critical list storage not durable');
    }
    // A failed initial file load cannot be mistaken for a confirmed deletion.
    // On the normal path there is no disk stat per absent settings key.
    final raw = prefs.get(key) ?? _memoryFallback[key];
    if (_largeStorageReadIncomplete && (raw == null || _largeFileForKey(key)!.existsSync())) {
      throw StateError('Saved storage value unreadable or inventory incomplete');
    }
    return raw;
  }

  List<String> _authoritativeKeys() {
    if (_cloudJournalBlocked || _cloudPendingKeys.isNotEmpty) {
      throw StateError('Cloud list transaction recovery pending');
    }
    final prefs = _prefs;
    if (prefs == null || _largeStorageDir == null || _largeStorageReadIncomplete || _uncertainRemovals.isNotEmpty) {
      throw StateError('Complete storage key inventory unavailable');
    }
    return <String>{...prefs.getKeys(), ..._largeStringValues.keys, ..._coldScannerKeys,
      ..._memoryFallback.keys}.toList()..sort();
  }

  Future<int> _stableReadRevision() async {
    // Do not read a multi-key mutation halfway through. Timeout does not
    // cancel the write or release its serialized lane. Briefly absorb new
    // admissions without retaining obsolete snapshots.
    final clock = Stopwatch()..start();
    for (var attempt = 0; attempt < 3; attempt++) {
      final revision = _readRevision.current;
      final remaining = 8000 - clock.elapsedMilliseconds;
      if (remaining <= 0) break;
      await _pendingWebStorageDelta.timeout(Duration(milliseconds: remaining));
      if (_readRevision.matches(revision)) return revision;
    }
    throw const AndroidReadCanceled('storage-changed');
  }

  Set<String> _allKeys() {
    try {
      return <String>{
        ...?_prefs?.getKeys(),
        ..._largeStringValues.keys, ..._coldScannerKeys,
        ..._memoryFallback.keys,
      };
    } catch (_) {
      return <String>{
        ..._largeStringValues.keys, ..._coldScannerKeys,
        ..._memoryFallback.keys,
      };
    }
  }

  void _loadSettings() {
    if (_uncertainRemovals.contains(_settingsKey)) {
      notifyListeners();
      return;
    }
    try {
      final raw = _rawGet(_settingsKey);

      if (raw == null) {
        _settings = AppSettings();
      } else if (raw is String && raw.trim().isNotEmpty) {
        _settings = AppSettings.fromJsonString(raw);
      } else {
        debugPrint(
          '[SettingsService] Ignoring unsupported legacy settings value '
          'of type ${raw.runtimeType}. Raw value is preserved.',
        );
        _settings = AppSettings();
      }
    } catch (e, stackTrace) {
      debugPrint('[SettingsService] Could not parse native settings model: $e');
      debugPrintStack(stackTrace: stackTrace);
      _settings = AppSettings();
    }

    notifyListeners();
  }

  Future<void> _writePrefsValue(String key, Object? value) async {
    final prefs = _prefs;
    if (prefs == null) {
      _memoryFallback[key] = value;
      return;
    }

    if (value is String) {
      await prefs.setString(key, value);
    } else if (value is bool) {
      await prefs.setBool(key, value);
    } else if (value is int) {
      await prefs.setInt(key, value);
    } else if (value is double) {
      await prefs.setDouble(key, value);
    } else if (value is List<String>) {
      await prefs.setStringList(key, value);
    } else if (value == null) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, jsonEncode(value));
    }
    _memoryFallback.remove(key);
  }

  static const _integrityListKeys = <String>{
    'blockedBots', 'laterBots', 'favoriteBots', 'notInterestedBots', 'openedChats',
    'dsSettingV1:blockedBotIds', 'dsSettingV1:blockedBotNames',
    'qolSyncListLedgerV1',
  };

  Set<String> _integrityMembers(Object? raw) {
    final value = _decodeStoredValue(raw);
    if (value is List) return value.whereType<String>().toSet();
    if (value is Map && value['ids'] is List) {
      return <String>{...((value['ids'] as List).whereType<String>()),
        if (value['names'] is List) ...(value['names'] as List).whereType<String>().map((name) => 'name:$name')};
    }
    return <String>{};
  }

  void _validateIntegrityValue(String key, Object? raw) {
    if (!_integrityListKeys.contains(key)) return;
    final value = _decodeStoredValue(raw);
    bool validMembers(Object? members) => members is List &&
        members.every((member) => member is String && member.trim().isNotEmpty);
    if (key == 'openedChats' || key.startsWith('dsSettingV1:')) {
      if (!validMembers(value)) {
        throw StateError('Invalid critical list replacement');
      }
    } else if (key == 'qolSyncListLedgerV1') {
      if (value is! Map || value['version'] != 1 ||
          const ['local', 'cloud', 'lastIds', 'dirty'].any((name) => value[name] is! Map)) {
        throw StateError('Invalid Cloud Sync ledger replacement');
      }
    } else if (value is! Map || !validMembers(value['ids']) ||
        (key == 'blockedBots' && value.containsKey('names') && !validMembers(value['names']))) {
      throw StateError('Invalid critical list replacement');
    }
  }

  void _requireSafeListShrink(String key, Object? previous, Object? next) {
    if (!_integrityListKeys.contains(key) || key == 'qolSyncListLedgerV1') return;
    final before = _integrityMembers(previous);
    final removed = before.difference(_integrityMembers(next)).length;
    // An ordinary replacement carries no explicit bulk-deletion intent.
    // Keep large losses quarantined; explicit storage.remove remains valid.
    if (removed >= 25 && (removed >= 100 || removed * 5 >= before.length)) {
      throw StateError('Large saved-list shrink quarantined; explicit reconciliation required');
    }
  }

  Future<void> _preserveListBeforeShrink(String key, Object? previous, Object? next) async {
    if (!_integrityListKeys.contains(key) || key == 'qolSyncListLedgerV1' || previous == null) return;
    final members = _integrityMembers(previous);
    if (members.isEmpty || _integrityMembers(next).containsAll(members)) return;
    final directory = Directory('${_largeStorageDir!.parent.path}/qol_android_list_recovery_v1');
    final path = '${directory.path}/${_largeFilenameForKey(key)}';
    if (await File(path).exists()) return;
    await directory.create(recursive: true);
    await _projectInOrder(() => compute(writeNativeLargeEnvelope, <String, String>{
      'path': path, 'key': key, 'value': previous is String ? previous : jsonEncode(previous),
    }));
  }

  // DS_ANDROID_0317_CLOUD_JOURNAL: a durable intent lives outside the ordinary
  // extension storage namespace and the independent pre-shrink snapshots.
  final Set<String> _cloudPendingKeys = <String>{};
  bool _cloudJournalBlocked = false;
  File? get _cloudJournalFile {
    final directory = _largeStorageDir;
    return directory == null ? null : File('${directory.parent.path}/qol_android_cloud_transaction_v1.json');
  }
  void _requireCloudKeyAvailable(String key) {
    if (_cloudPendingKeys.contains(key) ||
        (_cloudJournalBlocked && AndroidCloudTransaction.allowedKeys.contains(key))) {
      throw StateError('Cloud list transaction recovery pending');
    }
  }
  Future<void> _publishCloudTransaction(AndroidCloudTransaction transaction, File file) async {
    _cloudPendingKeys.addAll(transaction.after.keys);
    for (final entry in transaction.after.entries) {
      // These exact values were validated before admission. Never cancel a
      // durable admitted operation midway through a foreground handover.
      if (!await _storeLargeString(entry.key, jsonEncode(entry.value), cloudTransaction:true)) {
        throw StateError('Cloud transaction write not durable; recovery pending');
      }
      _qolCountCache.remove(entry.key);
      _nativeByteCounts.remove(entry.key);
    }
    await file.delete();
    _cloudPendingKeys.clear();
  }
  Future<void> _recoverCloudTransaction() async {
    final file = _cloudJournalFile;
    if (file == null) return;
    try {
      if (!await file.exists()) return;
      if (await file.length() > AndroidCloudTransaction.maxChars * 4 + 4096) {
        throw const FormatException('Cloud transaction journal too large');
      }
      final envelope = jsonDecode(await file.readAsString());
      if (envelope is! Map || envelope['key'] != AndroidCloudTransaction.key ||
          envelope['value'] is! String) {
        throw const FormatException('Invalid cloud transaction envelope');
      }
      final transaction = AndroidCloudTransaction.decode(envelope['value'] as String);
      final current = <String,dynamic>{};
      for (final key in transaction.after.keys) {
        final raw = await _checkedNativeLargeRaw(key);
        if (_memoryFallback.containsKey(key)) throw StateError('Cloud storage not durable');
        current[key] = _decodeStoredValue(raw);
        _validateIntegrityValue(key, transaction.after[key]);
        if (key == 'dsSettingsIndexV1' &&
            (transaction.after[key] is! List || (transaction.after[key] as List).any((v) => v is! String))) {
          throw const FormatException('Invalid settings index in cloud journal');
        }
      }
      if (!transaction.canRecover(current)) throw StateError('Cloud transaction conflicts with stored data');
      await _publishCloudTransaction(transaction, file);
      debugPrint('[SettingsService] Recovered admitted Cloud Sync list transaction');
    } catch (_) {
      // Preserve the journal for recovery; do not initialize or migrate a
      // damaged list into an apparently authoritative empty store.
      _cloudJournalBlocked = true;
      debugPrint('[SettingsService] Cloud Sync transaction quarantined; saved journal retained');
    }
  }


  static const _bulkListKeys = {'blockedBots','favoriteBots','laterBots'};
  void _requireLocalBulkMode(String key) {
    if (!_bulkListKeys.contains(key)) throw StateError('Unsupported saved list');
    final raw = _decodeStoredValue(_authoritativeRaw('qolSyncDevicePrefsV1'));
    if (raw != null && (raw is! Map || (raw['listModes'] != null && raw['listModes'] is! Map))) {
      throw StateError('Cloud Sync preferences unavailable');
    }
    final mode = raw is Map && raw['listModes'] is Map ? (raw['listModes'] as Map)[key] : null;
    if (mode != null && mode != 'off') {
      throw StateError('Turn off Cloud Sync for this saved list before a local bulk removal.');
    }
  }

  Future<({Map<String,dynamic> expected, Map<String,dynamic> payload})> androidPrepareLocalBulkRemoval(String key, Set<String> selected) async {
    if (selected.isEmpty || selected.length > 20000 ||
        selected.any((id) => !RegExp(r'^[0-9a-f-]{20,80}$',caseSensitive:false).hasMatch(id))) {
      throw const FormatException('Invalid selected bot IDs');
    }
    final revision = await _stableReadRevision();
    _requireLocalBulkMode(key);
    final before = _decodeStoredValue(_authoritativeRaw(key));
    _validateIntegrityValue(key,before);
    if (before is! Map || before['ids'] is! List || !(before['ids'] as List).toSet().containsAll(selected)) {
      throw StateError('Selected saved bots changed; refresh the manager.');
    }
    final next = Map<String,dynamic>.from(before);
    next['ids'] = (before['ids'] as List).where((id) => !selected.contains(id)).toList();
    if (before['meta'] is Map) {
      final meta = Map<String,dynamic>.from(before['meta'] as Map);
      for (final id in selected) { meta.remove(id); }
      next['meta'] = meta;
    }
    final expected = <String,dynamic>{key:before};
    final payload = <String,dynamic>{key:next};
    if (key == 'blockedBots') {
      const mirrorKey = 'dsSettingV1:blockedBotIds';
      final mirror = _decodeStoredValue(_authoritativeRaw(mirrorKey));
      expected[mirrorKey] = mirror;
      if (mirror != null) {
        _validateIntegrityValue(mirrorKey,mirror);
        payload[mirrorKey] = (mirror as List).where((id) => !selected.contains(id)).toList();
      }
    }
    if (!_readRevision.matches(revision)) throw StateError('Storage changed; refresh the selection.');
    return (expected:expected,payload:payload);
  }

  void _validateConfirmedBulk(String key, Set<String> selected, Map<String,dynamic> before, Map<String,dynamic> after) {
    _requireLocalBulkMode(key);
    if (selected.isEmpty || !after.containsKey(key) ||
        after.keys.any((name) => name != key && (key != 'blockedBots' || name != 'dsSettingV1:blockedBotIds'))) {
      throw StateError('Invalid confirmed bulk removal');
    }
    for (final name in after.keys) {
      final prior = _integrityMembers(before[name]);
      final next = _integrityMembers(after[name]);
      if (next.difference(prior).isNotEmpty || prior.difference(next).any((id) => !selected.contains(id))) {
        throw StateError('Confirmed bulk removal does not match selection');
      }
      if (name == key && prior.difference(next).length != selected.length) {
        throw StateError('Confirmed selection changed');
      }
    }
  }

  // Cloud list reconciliation is a compare-and-set on the serialized native
  // lane. An old WebView cannot replace a more recent local list or journal.
  Future<Map<String, dynamic>> androidCompareCloudStorage(Map<String, dynamic> expected,
      Map<String, dynamic> payload, {required bool Function() isCurrent,
        String? confirmedRemovalKey, Set<String>? confirmedRemovalIds}) => _mutateInOrder(() async {
    if (expected.containsKey('dsSettingsRevisionV1')) {
      return _compareOrdinarySettings(expected, payload, isCurrent);
    }
    const permitted = AndroidCloudTransaction.allowedKeys;
    if (_cloudJournalBlocked || _cloudPendingKeys.isNotEmpty) {
      throw StateError('Cloud transaction recovery pending; reopen app');
    }
    if (!isCurrent() || payload.isEmpty || expected.isEmpty ||
        expected.keys.any((key) => !permitted.contains(key) && key != 'qolSyncStateV1') ||
        payload.keys.any((key) => !permitted.contains(key) || !expected.containsKey(key))) {
      throw StateError('Invalid or stale cloud list mutation');
    }
    final before = <String, dynamic>{};
    for (final entry in expected.entries) {
      final raw = await _checkedNativeLargeRaw(entry.key);
      if (_memoryFallback.containsKey(entry.key)) throw StateError('Cloud storage not durable');
      final value = _decodeStoredValue(raw);
      if (jsonEncode(canonicalCloudValue(value)) != jsonEncode(canonicalCloudValue(entry.value))) throw StateError('Cloud list changed; retry from authoritative storage');
      before[entry.key] = value;
    }
    if (!isCurrent()) throw StateError('Cloud document stale');
    final nextLedger = payload['qolSyncListLedgerV1'];
    if (nextLedger is Map && nextLedger['cloudAccount'] is String &&
        (nextLedger['cloudAccount'] as String).isNotEmpty) {
      final account = before['qolSyncStateV1'];
      if (account is! Map || account['accountId'] != nextLedger['cloudAccount']) {
        throw StateError('Cloud list changed; retry from authoritative storage');
      }
    }
    if (confirmedRemovalKey != null) {
      _validateConfirmedBulk(confirmedRemovalKey, confirmedRemovalIds ?? <String>{}, before, payload);
    }
    final changes = <String, dynamic>{};
    try {
      // Save every affected pre-shrink value before any replacement. The
      // primary list is written last, and no recovery copy is overwritten.
      for (final key in payload.keys) {
        _validateIntegrityValue(key, payload[key]);
        final previous = _authoritativeRaw(key);
        await _preserveListBeforeShrink(key, previous, payload[key]);
        if (confirmedRemovalKey == null) {
          _requireSafeListShrink(key, previous, payload[key]);
        }
      }
      if (!isCurrent()) throw StateError('Cloud document stale');
      final keys = payload.keys.toList()..sort((a,b) =>
          (_integrityListKeys.contains(a) && !a.startsWith('dsSettingV1:') ? 1 : 0)
          .compareTo(_integrityListKeys.contains(b) && !b.startsWith('dsSettingV1:') ? 1 : 0));
      final previousValues = <String,dynamic>{};
      final nextValues = <String,dynamic>{};
      for (final key in keys) {
        final value = payload[key];
        if (jsonEncode(before[key]) == jsonEncode(value)) continue;
        if (key == 'dsSettingsIndexV1' && (value is! List || value.any((v) => v is! String))) {
          throw const FormatException('Invalid cloud settings index');
        }
        previousValues[key] = before[key];
        nextValues[key] = value;
        changes[key] = <String, dynamic>{'oldValue': before[key], 'newValue': value};
      }
      if (nextValues.isEmpty) return changes;
      // A single native file already has atomic replacement semantics; do
      // not double every ledger-only shard checkpoint with a new journal.
      if (nextValues.length == 1) {
        if (!isCurrent()) throw StateError('Cloud document stale');
        final entry = nextValues.entries.single;
        if (!await _storeLargeString(entry.key, jsonEncode(entry.value))) {
          throw StateError('Cloud list write not durable');
        }
        _qolCountCache.remove(entry.key);
        _nativeByteCounts.remove(entry.key);
        return changes;
      }
      final journal = _cloudJournalFile;
      if (journal == null || await journal.exists()) {
        throw StateError('Cloud transaction journal unavailable');
      }
      final transaction = AndroidCloudTransaction(previousValues, nextValues);
      if (!isCurrent()) throw StateError('Cloud document stale');
      await _projectInOrder(() => compute(writeAndroidCloudJournal, <String,dynamic>{
        'path': journal.path, 'before': transaction.before, 'after': transaction.after,
      }));
      // The durable journal is the admission boundary. Any later error keeps
      // the affected keys unavailable until startup can finish recovery.
      await _publishCloudTransaction(transaction, journal);
      return changes;
    } finally {
      // No partial committed delta is returned. Read fences remain active if
      // a durable transaction has not yet finished publishing its members.
      notifyListeners();
    }
  });

  // Ordinary settings and saved-list transactions share the native writer.
  // The exact revision/index/value read must still hold when a cloud update is
  // admitted. Do not let this path write account credentials or list mirrors.
  Future<Map<String, dynamic>> _compareOrdinarySettings(
      Map<String, dynamic> expected, Map<String, dynamic> payload,
      bool Function() isCurrent) async {
    const revision = 'dsSettingsRevisionV1';
    const index = 'dsSettingsIndexV1';
    const migration = 'dsGranularSettingsV1';
    bool ordinary(String key) {
      if (!key.startsWith('dsSettingV1:') ||
          _integrityListKeys.contains(key) || _localRpKey(key)) {
        return false;
      }
      final name = key.substring('dsSettingV1:'.length);
      return RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,127}$').hasMatch(name) &&
          !name.startsWith('qolPrivate') &&
          !name.startsWith('dsq') &&
          !const {'constructor','prototype'}.contains(name);
    }
    if (!isCurrent() || !expected.containsKey(index) ||
        payload.length > 1024 || expected.length > 1026 ||
        expected.keys.any((key) => key != index && key != revision && !ordinary(key)) ||
        payload.keys.any((key) => key != index && key != migration &&
            (!ordinary(key) || !expected.containsKey(key))) ||
        payload[index] is! List || (payload[index] as List).any((v) => v is! String) ||
        (payload.containsKey(migration) && payload[migration] != true)) {
      throw StateError('Invalid or stale ordinary settings mutation');
    }
    for (final entry in expected.entries) {
      if (_memoryFallback.containsKey(entry.key) ||
          jsonEncode(canonicalCloudValue(_decodeStoredValue(await _readStorageRaw(entry.key)))) !=
          jsonEncode(canonicalCloudValue(entry.value))) {
        throw StateError('Cloud list changed; retry from authoritative storage');
      }
    }
    final oldIndex = expected[index];
    if (oldIndex != null && (oldIndex is! List || oldIndex.any((v) => v is! String))) {
      throw StateError('Invalid ordinary settings index');
    }
    final nextIndex = <String>{if (oldIndex is List) ...oldIndex.cast<String>()};
    for (final key in payload.keys.where(ordinary)) {
      final name = key.substring('dsSettingV1:'.length);
      if (payload[key] == null) {
        nextIndex.remove(name);
      } else {
        nextIndex.add(name);
      }
    }
    if (nextIndex.length != (payload[index] as List).length ||
        !nextIndex.containsAll(payload[index] as List)) {
      throw StateError('Invalid ordinary settings index mutation');
    }
    if (!isCurrent()) throw StateError('Cloud document stale');
    final changes = <String, dynamic>{};
    for (final key in [...payload.keys.where(ordinary), if (payload.containsKey(migration)) migration, index]) {
      final before = _decodeStoredValue(await _readStorageRaw(key));
      final value = payload[key];
      if (jsonEncode(before) == jsonEncode(value)) continue;
      await _setRaw(key, value == null ? null : jsonEncode(value));
      if (_memoryFallback.containsKey(key) ||
          jsonEncode(canonicalCloudValue(_decodeStoredValue(await _readStorageRaw(key)))) !=
          jsonEncode(canonicalCloudValue(value))) {
        throw StateError('Ordinary settings write not durable');
      }
      final change = <String, dynamic>{'oldValue': before};
      if (value != null) change['newValue'] = value;
      changes[key] = change;
    }
    if (changes.isNotEmpty) notifyListeners();
    return changes;
  }

  Future<void> _setRaw(String key, Object? value) async {
    _requireCloudKeyAvailable(key);
    _markAndroidChanged(key);
    _qolCountCache.remove(key);
    _nativeByteCounts.remove(key);
    if (value == null) {
      await _removeRaw(key);
      return;
    }

    if (_durableScannerKey(key)) {
      if (!await _storeLargeString(key, value is String ? value : jsonEncode(value))) {
        throw StateError('Scanner configuration or checkpoint not durable');
      }
      return;
    }
    if (_integrityListKeys.contains(key)) {
      _validateIntegrityValue(key, value);
      final previous = await _checkedNativeLargeRaw(key);
      await _preserveListBeforeShrink(key, previous, value);
      _requireSafeListShrink(key, previous, value);
      if (!await _storeLargeString(key, value is String ? value : jsonEncode(value))) {
        throw StateError('Critical list write not durable');
      }
      return;
    }
    if (_shouldUseLargeStorage(value)) {
      if (await _storeLargeString(key, value as String)) return;
      // Native file storage failed; keep the newest value in SharedPreferences
      // or memory rather than losing a backup/checkpoint write.
    }

    try {
      await _writePrefsValue(key, value);
      // Only discard the previous large copy after the replacement value has
      // been committed to the small-value backend.
      if (_hasLargeValue(key)) {
        await _removeLargeValue(key);
      }
    } catch (e) {
      debugPrint('[SettingsService] Falling back to memory for "$key": $e');
      _memoryFallback[key] = value;
    }
  }

  Future<void> _removeRaw(String key) async {
    _requireCloudKeyAvailable(key);
    final prefs = _prefs;
    final file = _largeFileForKey(key);
    if (prefs == null || file == null) {
      throw StateError('Native storage backing store unavailable');
    }
    if (_integrityListKeys.contains(key) && !_uncertainRemovals.contains(key)) {
      await _preserveListBeforeShrink(key, await _checkedNativeLargeRaw(key), null);
    }
    // Preferences first: a failed preference removal leaves the file/cache
    // untouched. Never announce an absent key while its durable file remains.
    if (_uncertainRemovals.contains(key)) await prefs.reload();
    _uncertainRemovals.add(key);
    if (!await prefs.remove(key)) {
      throw StateError('Storage removal not confirmed');
    }
    if (await file.exists()) await file.delete();
    if (await file.exists() || prefs.containsKey(key)) {
      throw StateError('Storage removal not confirmed');
    }
    _largeStringValues.remove(key);
    _coldScannerKeys.remove(key);
    _memoryFallback.remove(key);
    _qolCountCache.remove(key);
    _nativeByteCounts.remove(key);
    _uncertainRemovals.remove(key);
    _markAndroidChanged(key);
    _androidRemovedStorage = true;
  }

  dynamic _decodeStoredValue(Object? raw) {
    if (raw is! String) return raw;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return raw;
    }
  }

  List<String>? _requestedKeys(dynamic keys) {
    if (keys == null) return null;
    if (keys is String) return <String>[keys];
    if (keys is List) return keys.map((value) => value.toString()).toList();
    if (keys is Map) return keys.keys.map((value) => value.toString()).toList();
    return <String>[];
  }

  Future<void> saveSettings(AppSettings newSettings) => _mutateInOrder(() async {
    _settings = newSettings;
    await _setRaw(_settingsKey, newSettings.toJsonString());
    notifyListeners();
  });

  Future<Map<String, dynamic>> storageGet(dynamic keys) async {
    final result = <String, dynamic>{};
    final requested = _requestedKeys(keys);
    final keyList = requested ?? (_allKeys().toList()..sort());

    for (final key in keyList) {
      final raw = _coldScannerKeys.contains(key) ? await _readStorageRaw(key) :
          (_integrityListKeys.contains(key) ? _authoritativeRaw(key) : _rawGet(key));
      if (raw != null) {
        result[key] = _decodeStoredValue(raw);
      } else if (keys is Map && keys.containsKey(key)) {
        result[key] = keys[key];
      }
    }

    return result;
  }

  // Share a serial lane across Options and main WebView projections. A second
  // large decode must not compete for heap with the first. No cache or writes.
  Future<void> _projectionTail = Future<void>.value();

  Future<T> _projectInOrder<T>(Future<T> Function() task) {
    final result = Completer<T>();
    _projectionTail = _projectionTail.then((_) async {
      try {
        result.complete(await task());
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  Future<({String response, int keyCount, int mutationWaitMs, int snapshotMs, int queueMs,
      int workerMs, int dispatchMs, bool sharedProjection})>
      storageGetJson(dynamic keys, {bool Function()? isCurrent}) async {
    final clock = Stopwatch()..start();
    if (isCurrent?.call() == false) throw const AndroidReadCanceled('document-stale');
    final revision = await _stableReadRevision();
    bool current() => _readRevision.matches(revision) && (isCurrent?.call() ?? true);
    if (!current()) throw const AndroidReadCanceled('document-stale');
    final mutationWaitMs = clock.elapsedMilliseconds;
    final requested = _requestedKeys(keys);
    if ((keys != null && keys is! String && keys is! List && keys is! Map) ||
        (keys is List && keys.any((key) => key is! String)) ||
        (keys is Map && keys.keys.any((key) => key is! String))) {
      throw const FormatException('Invalid storage key selection');
    }
    final keyList = (requested ?? _authoritativeKeys()).toSet().toList()..sort();
    final flightKey = keys is Map ? null : '$revision:local:${jsonEncode(keyList)}';
    final reuseEpoch = _projectionReuse.epoch;
    final cached = flightKey != null && keys != null && _canReuseProjection ? _projectionReuse.lookup(flightKey) : null;
    if (cached != null) {
      if (!current()) throw const AndroidReadCanceled('storage-changed');
      return (response: cached, keyCount: -1, mutationWaitMs: mutationWaitMs, snapshotMs: 0,
          queueMs: 0, workerMs: 0, dispatchMs: 0, sharedProjection: true);
    }
    Future<({Map<String,dynamic> input, int chars, int count})> snapshot(bool Function() wanted) async {
      final raw = <String, Object?>{};
      final defaults = <String, dynamic>{};
      var chars = 0;
      for (final key in keyList) {
        if (!wanted()) throw const AndroidReadCanceled('storage-changed');
        final value = await _readStorageRaw(key);
        if (!wanted()) throw const AndroidReadCanceled('storage-changed');
        if (value != null) {
          raw[key] = value;
          if (value is String) chars += value.length;
        } else if (keys is Map && keys.containsKey(key)) {
          defaults[key] = keys[key];
        }
      }
      return (input: <String,dynamic>{'raw':raw,'defaults':defaults}, chars:chars,
          count:raw.length+defaults.length);
    }
    // Large or cold values are never materialized before admission. Identical
    // requests share the disk read as well as the serialization worker.
    final potentiallyLarge = keys == null || keys is Map ||
        keyList.any((key) => _coldScannerKeys.contains(key) || _largeStringValues.containsKey(key));
    if (!potentiallyLarge) {
      final snap = await snapshot(current);
      if (snap.chars < 128 * 1024) {
        final snapshotMs = clock.elapsedMilliseconds - mutationWaitMs;
        final result = projectNativeStorageTimed(snap.input);
        if (!current()) throw const AndroidReadCanceled('storage-changed');
        return (response: result.response, keyCount: snap.count, mutationWaitMs: mutationWaitMs,
            snapshotMs: snapshotMs, queueMs: 0, workerMs: result.workerMs, dispatchMs: 0, sharedProjection: false);
      }
    }
    final flight = await _readFlights.run(key: flightKey, current: current,
        maxFlights: _readFlightLimit, project: (wanted) => _projectInOrder(() async {
      if (!wanted()) throw const AndroidReadCanceled('storage-changed');
      final queueMs = clock.elapsedMilliseconds - mutationWaitMs;
      final beforeSnapshot = clock.elapsedMilliseconds;
      final snap = await snapshot(wanted);
      final snapshotMs = clock.elapsedMilliseconds - beforeSnapshot;
      final workerStart = clock.elapsedMilliseconds;
      final result = await compute(projectNativeStorageTimed, snap.input);
      final dispatchMs = (clock.elapsedMilliseconds - workerStart - result.workerMs)
          .clamp(0, clock.elapsedMilliseconds).toInt();
      _recordProjection(snap.chars, result.response);
      if (!wanted()) throw const AndroidReadCanceled('storage-changed');
      if (flightKey != null && keys != null && _canReuseProjection) {
        _projectionReuse.put(flightKey, result.response, reuseEpoch);
      }
      return (response: result.response, queueMs: queueMs,
          workerMs: result.workerMs, dispatchMs: dispatchMs, keyCount:snap.count, snapshotMs:snapshotMs);
    }));
    if (!current()) throw const AndroidReadCanceled('storage-changed');
    return (response: flight.value.response, keyCount: flight.value.keyCount,
        mutationWaitMs: mutationWaitMs, snapshotMs: flight.shared ? 0 : flight.value.snapshotMs, queueMs: flight.shared ? 0 : flight.value.queueMs,
        workerMs: flight.shared ? 0 : flight.value.workerMs,
        dispatchMs: flight.shared ? clock.elapsedMilliseconds - mutationWaitMs : flight.value.dispatchMs,
        sharedProjection: flight.shared);
  }

  Future<String> storageLargeRecordsJson(dynamic key, dynamic ids, {bool Function()? isCurrent}) async {
    if (key is! String || !_countableQolStores.contains(key) || ids is! List) {
      throw const FormatException('Invalid native record request');
    }
    final clean = ids.whereType<String>().map((id) => id.trim())
        .where((id) => id.isNotEmpty).toSet().toList()..sort();
    if (clean.length > 10000) {
      throw const FormatException('Record request too large');
    }
    final revision = await _stableReadRevision();
    bool current() => _readRevision.matches(revision) && (isCurrent?.call() ?? true);
    final flightKey = '$revision:records:${jsonEncode([key, clean])}';
    final reuseEpoch = _projectionReuse.epoch;
    final cached = _canReuseProjection ? _projectionReuse.lookup(flightKey) : null;
    if (cached != null) {
      if (!current()) throw const AndroidReadCanceled('storage-changed');
      return cached;
    }
    final flight = await _readFlights.run(
      key: flightKey, current: current,
      maxFlights: _readFlightLimit, project: (wanted) => _projectInOrder(() async {
        if (!wanted()) throw const AndroidReadCanceled('storage-changed');
        final raw = await _checkedNativeLargeRaw(key);
        if (!wanted()) throw const AndroidReadCanceled('storage-changed');
        final clock = Stopwatch()..start();
        final result = await compute(projectNativeStorageRecords, <String, dynamic>{'raw': raw, 'ids': clean});
        _recordProjection(raw is String ? raw.length : 0, result);
        if (!wanted()) throw const AndroidReadCanceled('storage-changed');
        if (_canReuseProjection) _projectionReuse.put(flightKey, result, reuseEpoch);
        return (response: result, queueMs: 0, workerMs: clock.elapsedMilliseconds, dispatchMs: 0, keyCount: 1, snapshotMs: 0);
      }));
    return flight.value.response;
  }

  // DS_ANDROID_QOL_299_RECORD_COUNTS_V1: no storage writes or migrations.
  // Read the raw native snapshot, count on a worker isolate and return numbers
  // only. Android stores JSON blobs, not the desktop IndexedDB record index.
  Future<Map<String, int>> storageLargeRecordStats(dynamic keys) async {
    final countEpoch = _countCacheEpoch;
    final revision = await _stableReadRevision();
    final requested = (_requestedKeys(keys) ?? _countableQolStores.toList())
        .where(_countableQolStores.contains).toSet();
    final counts = <String, int>{};
    final pending = <String, Object?>{};
    for (final key in requested) {
      // An unreadable/missing backing store must not be reported as empty.
      final prefs = _prefs;
      final dir = _largeStorageDir;
      if (prefs == null || dir == null) {
        throw StateError('Native record storage unavailable');
      }
      if (_coldScannerKeys.contains(key)) {
        final coldCount = await _projectInOrder(() async {
          final raw = await _checkedNativeLargeRaw(key);
          return compute(_countQolRecords, <String,Object?>{key:raw});
        });
        if (!_readRevision.matches(revision)) throw const AndroidReadCanceled('storage-changed');
        counts.addAll(coldCount);
        continue;
      }
      final Object? raw;
      if (_largeStringValues.containsKey(key)) {
        raw = _largeStringValues[key];
      } else {
        if (await _largeFileForKey(key)!.exists() &&
            !_largeStringValues.containsKey(key)) {
          throw StateError('Saved-record file unavailable');
        }
        raw = _largeStringValues[key] ?? prefs.get(key) ?? _memoryFallback[key];
      }
      final cached = _qolCountCache[key];
      if (cached != null && identical(cached.$1, raw)) {
        counts[key] = cached.$2;
      } else {
        pending[key] = raw;
      }
    }
    if (pending.isNotEmpty) {
      final fresh = await _projectInOrder(() => compute(_countQolRecords, pending));
      for (final entry in fresh.entries) {
        final raw = pending[entry.key];
        // Do not cache a count if the underlying value changed while counting.
        if (_canReuseProjection && countEpoch == _countCacheEpoch &&
            !_coldScannerKeys.contains(entry.key) && identical(_rawGet(entry.key), raw)) {
          _qolCountCache[entry.key] = (raw, entry.value);
        }
        counts[entry.key] = entry.value;
      }
    }
    if (!_readRevision.matches(revision)) throw const AndroidReadCanceled('storage-changed');
    return counts;
  }

  Future<List<String>> storageGetKeys() async {
    await _stableReadRevision();
    return _authoritativeKeys();
  }

  Future<void> storageSet(Map<String, dynamic> obj) =>
      _mutateInOrder(() => _storageSetUnlocked(obj));

  Future<void> _storageSetUnlocked(Map<String, dynamic> obj) async {
    // Reject an invalid critical-list batch before publishing any member.
    for (final entry in obj.entries) {
      if (!_integrityListKeys.contains(entry.key)) continue;
      _validateIntegrityValue(entry.key, entry.value);
      final previous = await _checkedNativeLargeRaw(entry.key);
      _requireSafeListShrink(entry.key, previous, entry.value);
    }
    for (final entry in obj.entries) {
      final value = entry.value;
      if (value is String) {
        await _setRaw(entry.key, value);
      } else {
        await _setRaw(entry.key, jsonEncode(value));
      }
    }

    if (obj.containsKey(_settingsKey)) {
      _loadSettings();
    } else {
      notifyListeners();
    }
  }

  // DS_ANDROID_STORAGE_FASTPATH_V060: the WebView needs the same onChanged
  // payload as Chrome, but it no longer needs a separate native read to get it.
  // Read the committed values back: large-value fallbacks and JSON decoding
  // remain handled by the existing storage backend.
  // DS_ANDROID_V061_STORAGE_ORDER: keep the read/write/read operation atomic
  // relative to other WebView fast-path writes. Overlapping updates could make
  // the reported oldValue/newValue pair refer to a different write. Every
  // operation stays asynchronous, and a rejected write cannot poison the queue.
  Future<void> _pendingWebStorageDelta = Future<void>.value();
  final Set<String> _androidChangedKeys = <String>{};
  bool _androidRemovedStorage = false;
  bool takeAndroidStorageRemoval() {
    final removed = _androidRemovedStorage;
    _androidRemovedStorage = false;
    return removed;
  }
  // Keys only, never values. The single native host drains at notification time.
  Set<String> takeAndroidChangedKeys() {
    final keys = Set<String>.of(_androidChangedKeys);
    _androidChangedKeys.clear();
    return keys;
  }
  final _androidKeyRevisions = <String, int>{};
  int _androidRevisionFloor = 0;
  void _markAndroidChanged(String key) {
    _androidChangedKeys.add(key);
    if (_androidKeyRevisions.length >= 4096 && !_androidKeyRevisions.containsKey(key)) {
      _androidKeyRevisions.clear();
      _androidRevisionFloor = _readRevision.current;
    }
    _androidKeyRevisions[key] = _readRevision.current;
  }

  Future<Map<String, dynamic>> androidStorageChangesSince(int? since) async {
    final revision = await _stableReadRevision();
    if (!_readRevision.matches(revision)) throw const AndroidReadCanceled('storage-changed');
    final previous = since ?? -1;
    final complete = since != null && previous >= _androidRevisionFloor && previous <= revision;
    return <String, dynamic>{'ok': true, 'revision': revision, 'complete': complete,
      'keys': complete ? _androidKeyRevisions.entries.where((entry) => entry.value > previous).map((entry) => entry.key).toList() : <String>[]};
  }

  // A foreground handover waits for admitted shared mutations, not projections
  // or unrelated reads. The caller bounds its wait without releasing the lane.
  Future<void> drainAndroidTabWrites() => _pendingWebStorageDelta;
  final _nativeByteCounts = <String, (Object, int)>{};

  // All ordinary storage mutations and record merges share the same lane.
  // A read-modify-write merge cannot overwrite a concurrent Options write.
  Future<T> _mutateInOrder<T>(Future<T> Function() task) {
    _projectionReuse.clear();
    _readRevision.mutationAdmitted();
    final result = Completer<T>();
    _pendingWebStorageDelta = _pendingWebStorageDelta.then((_) async {
      try {
        result.complete(await task());
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  // DS_ANDROID_0313_OPENED: read only authoritative preferences; unavailable
  // is distinct from disabled. Temporary membership is never stored on disk.
  bool? androidOpenedTracking() {
    try {
      return AndroidOpenedLifecycle.enabled({for (final key in AndroidOpenedLifecycle.preferenceKeys)
        key: _decodeStoredValue(_authoritativeRaw(key))});
    } catch (_) { return null; }
  }

  // Merge under the existing mutation lane. File commits never fall back to
  // volatile memory. Metadata first: a partial write cannot invent history.
  Future<Map<String, dynamic>> androidPromoteOpened(List<dynamic> rows,
      {required bool Function() current}) => _mutateInOrder(() async {
    if (!current()) return {'ok':false,'error':'Document changed'};
    final raw = <String, Object?>{};
    for (final key in AndroidOpenedLifecycle.readKeys) {
      if (_memoryFallback.containsKey(key)) throw StateError('Opened backing storage unavailable');
      raw[key] = await _checkedNativeLargeRaw(key);
    }
    if (!current()) return {'ok':false,'error':'Document changed'};
    final now = DateTime.now().millisecondsSinceEpoch;
    final result = await _projectInOrder(() => compute(_androidOpenedPromotionWorker,
        <String,dynamic>{'raw':raw,'rows':rows,'now':now}));
    if (!current()) return {'ok':false,'error':'Document changed'};
    var committed = false;
    try {
      for (final key in [AndroidOpenedLifecycle.metadataKey, AndroidOpenedLifecycle.historyKey]) {
        final encoded = result.remove(key);
        if (encoded == null) continue;
        if (!current()) return {'ok':false,'error':'Document changed; verify saved history'};
        if (!await _storeLargeString(key, encoded as String)) throw StateError('Opened history write failed');
        _qolCountCache.remove(key);
        _nativeByteCounts.remove(key);
        committed = true;
      }
      return result;
    } finally { if (committed) notifyListeners(); }
  });

  // All collector changes, including Options clear, share the native lane.
  Future<Map<String,dynamic>> androidReportLinks(Map<String,dynamic> request,
      {required bool Function() current}) => _mutateInOrder(() async {
    if (!current()) return {'ok':false,'error':'Document changed'};
    const key = AndroidReportLinks.key;
    try {
      if (_memoryFallback.containsKey(key)) throw StateError('Collector storage unavailable');
      if (request['type'] == AndroidReportLinks.addType) {
        final preferences = <String,Object?>{};
        for (final name in ['settings','dsSettingV1:enabled','dsSettingV1:enableReportLinkCollector']) {
          if (_memoryFallback.containsKey(name)) throw StateError('Collector preferences unavailable');
          preferences[name] = _decodeStoredValue(await _checkedNativeLargeRaw(name));
        }
        final saved = preferences['settings'];
        if (saved != null && saved is! Map) throw const FormatException('Invalid settings');
        final settings = saved is Map ? saved : const <String,dynamic>{};
        final enabled = preferences['dsSettingV1:enabled'] ?? settings['enabled'];
        final collect = preferences['dsSettingV1:enableReportLinkCollector'] ?? settings['enableReportLinkCollector'];
        if ((enabled != null && enabled != true) || collect != true) {
          return {'ok':false,'error':'Collector disabled'};
        }
      }
      final raw = await _checkedNativeLargeRaw(key);
      if (!current()) return {'ok':false,'error':'Document changed'};
      final result = AndroidReportLinks.apply(_decodeStoredValue(raw), request);
      final encoded = result.remove('encoded');
      if (encoded is String) {
        if (!current()) return {'ok':false,'error':'Document changed'};
        await _commitNativeLargeReplacement(key, encoded);
        notifyListeners();
      }
      return result;
    } catch (_) {
      return {'ok':false,'error':'Collector storage unavailable or invalid'};
    }
  });

  // DS_ANDROID_NATIVE_BACKLOG: evidence is private and excluded from generic
  // storage enumeration, cloud sync, backup imports and web-visible storage.
  AndroidNativeEvidence? _nativeEvidence;
  AndroidNativeEvidence _backlogEvidence() {
    if (_largeStorageDir == null) throw StateError('Native evidence storage unavailable');
    return _nativeEvidence ??= AndroidNativeEvidence(Directory('${_largeStorageDir!.parent.path}/qol_android_native_evidence_v1'));
  }
  Future<bool> _backlogAllowed({bool memoryCount=false,bool memoryQuality=false,bool manual=false}) async {
    for(final key in ['settings','dsSettingV1:enabled',if(memoryCount)...['dsSettingV1:showSavedMemoryIndicator','dsSettingV1:nativeMemoryQualityProbe']]) {
      if(_memoryFallback.containsKey(key)) throw StateError('Native preference unavailable');
    }
    final settings=AndroidLocalFeatureStorage.map(AndroidLocalFeatureStorage.decode(await _checkedNativeLargeRaw('settings')));
    final enabled=AndroidLocalFeatureStorage.decode(await _checkedNativeLargeRaw('dsSettingV1:enabled'))??settings['enabled'];
    if(enabled==false)return false;
    if(!memoryCount)return true;
    final count=AndroidLocalFeatureStorage.decode(await _checkedNativeLargeRaw('dsSettingV1:showSavedMemoryIndicator'))??settings['showSavedMemoryIndicator'];
    final quality=AndroidLocalFeatureStorage.decode(await _checkedNativeLargeRaw('dsSettingV1:nativeMemoryQualityProbe'))??settings['nativeMemoryQualityProbe'];
    return memoryQuality?quality==true:manual&&count==true;
  }
  Future<bool> androidNativeBacklogAllowed({bool memoryCount=false,bool memoryQuality=false,bool manual=false}) => _mutateInOrder(() async {
    try{return await _backlogAllowed(memoryCount:memoryCount,memoryQuality:memoryQuality,manual:manual);}catch(_){return false;}
  });
  Future<Map<String,dynamic>> androidNativeMemoryCompare(String scope,String conversation,
      Map<String,String> fingerprints,{required bool Function() current}) => _mutateInOrder(() async {
    try {
      if(!current()||!(await _backlogAllowed(memoryCount:true,memoryQuality:true))||!current())return AndroidNativeEvidence.failure('disabled-or-stale');
      return await _backlogEvidence().compareMemory(scope,conversation,fingerprints,current);
    }catch(_){return AndroidNativeEvidence.failure('baseline-storage-error');}
  });
  Future<Map<String,dynamic>> androidNativeEvidenceRequest(Map<String,dynamic> request,
      {required bool Function() current}) => _mutateInOrder(() async {
    try {
      if(!current()||!(await _backlogAllowed())||!current())return AndroidNativeEvidence.failure('disabled-or-stale');
      final store=_backlogEvidence();
      if(request['type']==AndroidNativeEvidence.lookupType) {
        final initial=await store.lookup(request,current);
        if(initial['ok']!=true||!current())return initial;
        final refs=request['refs'] as List;
        final known=(initial['rows'] as List).whereType<Map>().map((r)=>'${r['id']}:${r['createdAt']}').toSet();
        final missing=refs.where((r)=>r is Map&&!known.contains('${r['id']}:${AndroidNativeEvidence.timestamp(r['createdAt'])}')).toList();
        if(missing.isEmpty)return initial;
        try {
          const key='messageGenerationMetadata';
          if(_memoryFallback.containsKey(key))return initial;
          final raw=await _checkedNativeLargeRaw(key);
          final cache=AndroidLocalFeatureStorage.map(await _projectInOrder(()=>compute(AndroidLocalFeatureStorage.decode,raw)));
          if(!current())return AndroidNativeEvidence.failure('document-changed');
          final rows=AndroidNativeEvidence.cacheCandidates(cache,{...request,'refs':missing});
          if(rows.isEmpty)return initial;
          await store.retainModels(rows,current);
          return await store.lookup(request,current);
        }catch(_){return current()?initial:AndroidNativeEvidence.failure('document-changed');}
      }
      if(request['type']!=AndroidNativeEvidence.journalType)return AndroidNativeEvidence.failure('invalid-operation');
      Map<String,dynamic>? history;
      if(request['action']=='clear') {
        const key='favoriteBots';
        if(_memoryFallback.containsKey(key))return AndroidNativeEvidence.failure('history-unverified');
        final raw=await _checkedNativeLargeRaw(key);
        history=AndroidLocalFeatureStorage.map(await _projectInOrder(()=>compute(AndroidLocalFeatureStorage.decode,raw)));
      }
      return await store.journal(request,current,history:history);
    }catch(_){return AndroidNativeEvidence.failure('storage-unavailable');}
  });

  // One authoritative mutation lane for metadata, folders and Context Keeper.
  Future<Map<String,dynamic>> androidLocalFeature(Map<String,dynamic> request,
      {required bool Function() current,String? ledgerAccount,String? ledgerConversation,
      bool requireLedger=false,String ledgerAdmission='scope-unverified'}) => _mutateInOrder(() async {
    final rows=requireLedger ? request['rows'] as List : const [];
    final requested=AndroidNativeEvidence.ledgerRequested(rows);
    Map<String,dynamic>? ledger;
    Map<String,dynamic> failure(String code) {
      final saved=ledger;
      if(saved!=null && saved['ledgerStatus']=='complete' && current() && requested==rows.length) {
        // The exact scoped evidence is durable. The display cache is separate.
        noteAndroidLedgerReply('cache-unavailable');
        return {'ok':true,'retained':0,'accepted':0,'cacheStatus':'unavailable',...saved};
      }
      final reply=(saved!=null && saved['ledgerStatus']!='complete')?saved:AndroidNativeEvidence.ledgerReceipt(requested,0,code);
      if(requireLedger && saved==null) noteAndroidLedgerReply(code);
      return {'ok':false,'code':code,if(requireLedger) ...reply};
    }
    if (!current()) return failure('document-changed');
    final key = AndroidLocalFeatureStorage.storageKey(request);
    final raw = <String,Object?>{};
    try {
      for (final name in {'settings', 'dsSettingV1:enabled',
          ...AndroidLocalFeatureStorage.metadataPreferences.map((name) => 'dsSettingV1:$name')}) {
        if (_memoryFallback.containsKey(name)) throw StateError('Native feature preferences unavailable');
        raw[name] = await _checkedNativeLargeRaw(name);
      }
      if (!current()) return failure('document-changed');
      if(requireLedger) {
        final prefs=AndroidLocalFeatureStorage.map(AndroidLocalFeatureStorage.decode(raw['settings']));
        Object? preference(String name) => AndroidLocalFeatureStorage.decode(raw['dsSettingV1:$name'])??prefs[name];
        if(preference('enabled')==false || !AndroidLocalFeatureStorage.metadataPreferences.any((name)=>
            (name!='chatExportIncludeGenerationDetails'||request['androidExportModelEvidence']==true) &&
            (preference(name)??(name=='dailyMessageLimitTrackerEnabled'||name=='chatExportIncludeGenerationDetails'))==true)) {
          return failure('disabled');
        }
        if(_projectionClock.elapsedMilliseconds < _projectionPressureUntil) noteAndroidLedgerReply('pressure-at-admission');
        // The durable model ledger is independent from the bounded display
        // cache. Do not block a scoped commit on a corrupt/evicted cache.
        try {
          ledger=await _backlogEvidence().retainScopedModels(rows,ledgerAccount,ledgerConversation,current,admission:ledgerAdmission);
        } catch (_) {
          ledger=AndroidNativeEvidence.ledgerReceipt(requested,0,'ledger-unavailable');
        }
        final receipt=ledger;
        noteAndroidLedgerReply(receipt['ledgerStatus'] as String);
        if(receipt['ledgerStatus']!='complete') {
          return {'ok':false,'code':receipt['ledgerStatus'],...receipt};
        }
      }
    } catch (_) {
      return failure('preference-unavailable');
    }
    try {
      if (!current()) return failure('document-changed');
      if (_memoryFallback.containsKey(key)) throw StateError('Native feature storage unavailable');
      raw[key] = await _checkedNativeLargeRaw(key);
      final result = await _projectInOrder(() => compute(androidLocalFeatureWorker,
          <String,dynamic>{'raw':raw,'request':request,'now':DateTime.now().millisecondsSinceEpoch}));
      if (!current()) return failure('document-changed');
      if(result['ok']!=true && ledger!=null) return failure('cache-unavailable');
      final encoded = result.remove('encoded');
      if (encoded is String) {
        await _commitNativeLargeReplacement(key, encoded);
        notifyListeners();
      }
      if (!current()) return failure('document-changed');
      if(ledger!=null) result.addAll(ledger);
      return result;
    } catch (_) {
      return failure('cache-unavailable');
    }
  });

  // DS_ANDROID_QOL_032_LARGE_PROTOCOL_V1: all explicit large-store writes
  // share the existing mutation lane and committed-file replacement.
  List<String> _nativeLargeKeys(dynamic keys) {
    return (_requestedKeys(keys) ?? _countableQolStores.toList())
        .where(_countableQolStores.contains).toSet().toList()..sort();
  }

  Future<Object?> _checkedNativeLargeRaw(String key) async {
    if (_prefs == null || _largeStorageDir == null) {
      throw StateError('Native record storage unavailable');
    }
    if (!_hasLargeValue(key) && await _largeFileForKey(key)!.exists()) {
      throw StateError('Saved record file unavailable');
    }
    return _readStorageRaw(key);
  }

  Future<String> storageLargeValuesJson(dynamic keys, {bool Function()? isCurrent}) async {
    final revision = await _stableReadRevision();
    bool current() => _readRevision.matches(revision) && (isCurrent?.call() ?? true);
    final requested = _nativeLargeKeys(keys);
    final flightKey = '$revision:large:${jsonEncode(requested)}';
    final reuseEpoch = _projectionReuse.epoch;
    final cached = _canReuseProjection ? _projectionReuse.lookup(flightKey) : null;
    if (cached != null) {
      if (!current()) throw const AndroidReadCanceled('storage-changed');
      return cached;
    }
    final flight = await _readFlights.run(
      key: flightKey, current: current,
      maxFlights: _readFlightLimit, project: (wanted) => _projectInOrder(() async {
        if (!wanted()) throw const AndroidReadCanceled('storage-changed');
        final raw = <String, Object?>{};
        var chars = 0;
        for (final key in requested) {
          final value = await _checkedNativeLargeRaw(key);
          if (!wanted()) throw const AndroidReadCanceled('storage-changed');
          raw[key] = value;
          if (value is String) chars += value.length;
        }
        final clock = Stopwatch()..start();
        final result = await compute(readNativeLargeValues, raw);
        _recordProjection(chars, result);
        if (!wanted()) throw const AndroidReadCanceled('storage-changed');
        if (_canReuseProjection) _projectionReuse.put(flightKey, result, reuseEpoch);
        return (response: result, queueMs: 0, workerMs: clock.elapsedMilliseconds, dispatchMs: 0, keyCount: 1, snapshotMs: 0);
      }));
    return flight.value.response;
  }

  Future<void> _commitNativeLargeReplacement(String key, String encoded) async {
    final previous = await _checkedNativeLargeRaw(key);
    if (previous == encoded) return;
    if (!await _storeLargeString(key, encoded)) {
      throw StateError('Native large store commit failed');
    }
    _qolCountCache.remove(key);
    _nativeByteCounts.remove(key);
  }

  Future<Map<String, dynamic>> storageLargeReplace(dynamic values) =>
      _mutateInOrder(() async {
    if (values is! Map || values.keys.any((key) => !_countableQolStores.contains(key))) {
      throw const FormatException('Invalid native large store request');
    }
    final input = Map<String, dynamic>.from(values);
    // Validate every requested store before committing any replacement.
    for (final key in input.keys) {
      await _checkedNativeLargeRaw(key);
    }
    final encoded = await _projectInOrder(() => compute(encodeNativeLargeReplacements, input));
    final committed = <String>[];
    try {
      for (final entry in encoded.entries) {
        await _commitNativeLargeReplacement(entry.key, entry.value);
        committed.add(entry.key);
      }
    } catch (_) {
      if (committed.isNotEmpty) notifyListeners();
      return <String, dynamic>{'ok': false, 'keys': committed,
        'error': 'Native replacement incomplete; review committed stores before retrying'};
    }
    if (committed.isNotEmpty) notifyListeners();
    return <String, dynamic>{'ok': true, 'keys': committed};
  });

  Future<Map<String, dynamic>> storageLargeRemoveRecords(dynamic key, dynamic ids) =>
      _mutateInOrder(() async {
    if (key is! String || !_countableQolStores.contains(key) || ids is! List ||
        ids.length > 10000 || ids.any((id) => id is! String || id.trim().isEmpty)) {
      throw const FormatException('Invalid native record removal');
    }
    final clean = ids.cast<String>().map((id) => id.trim()).toSet().toList();
    final raw = await _checkedNativeLargeRaw(key);
    final result = await _projectInOrder(() => compute(removeNativeLargeRecords,
        <String, dynamic>{'raw': raw, 'ids': clean}));
    final encoded = result.encoded;
    if (encoded != null) {
      await _commitNativeLargeReplacement(key, encoded);
      notifyListeners();
    }
    return <String, dynamic>{'ok': true, 'key': key, 'removed': result.removed,
      'count': result.count};
  });

  Future<Map<String, dynamic>> storageLargeClear(dynamic keys) {
    // Unlike GET/STATS, an absent key list is not authorization to clear all.
    if (keys == null) throw const FormatException('Explicit store keys required');
    return storageLargeReplace({
      for (final key in _nativeLargeKeys(keys)) key: <String, dynamic>{'meta': <String, dynamic>{}},
    });
  }

  Future<Map<String, dynamic>> storageLargeMerge(dynamic key, dynamic entries) =>
      _mutateInOrder(() async {
    if (key is! String || !_countableQolStores.contains(key) || entries is! Map ||
        entries.length > 10000 || _prefs == null || _largeStorageDir == null) {
      throw const FormatException('Native record merge unavailable');
    }
    final raw = await _checkedNativeLargeRaw(key);
    final String? merged;
    try {
      merged = await _projectInOrder(() => compute(mergeNativeStorageRecords,
          <String, dynamic>{'raw': raw, 'entries': entries}));
    } catch (_) {
      throw const FormatException('Native record merge validation failed');
    }
    if (merged == null) return <String, dynamic>{'ok': true, 'changed': false};
    // A protected merge must not fall back to memory or SharedPreferences.
    if (!await _storeLargeString(key, merged)) {
      throw StateError('Native record merge could not be committed');
    }
    _qolCountCache.remove(key);
    _nativeByteCounts.remove(key);
    notifyListeners();
    return <String, dynamic>{'ok': true, 'changed': true};
  });

  Future<Map<String, dynamic>> storageSetWithChanges(
    Map<String, dynamic> obj,
  ) {
    if (obj.isEmpty) return Future<Map<String, dynamic>>.value(<String, dynamic>{});
    _projectionReuse.clear();
    _readRevision.mutationAdmitted();
    final result = Completer<Map<String, dynamic>>();
    _pendingWebStorageDelta = _pendingWebStorageDelta.then((_) async {
      try {
        final keys = obj.keys.toList(growable: false);
        // Compare committed raw values first. Unchanged large Favorites
        // projections need no decode, re-encode or JS old/new callback.
        Future<Object?> raw(String key) async => _coldScannerKeys.contains(key) ? _readStorageRaw(key) :
            (_integrityListKeys.contains(key) ? _authoritativeRaw(key) : _rawGet(key));
        final before = {for (final key in keys) key: await raw(key)};
        await _storageSetUnlocked(obj);
        final changes = <String, dynamic>{};
        for (final key in keys) {
          final committed = await raw(key);
          if (before[key] == committed) continue;
          final previous = _decodeStoredValue(before[key]);
          final current = _decodeStoredValue(committed);
          // Keep Chrome's semantic old/new behavior for legacy encodings.
          if (jsonEncode(previous) == jsonEncode(current)) continue;
          changes[key] = <String, dynamic>{
            'oldValue': previous,
            'newValue': current,
          };
        }
        result.complete(changes);
      } catch (error, stackTrace) {
        result.completeError(error, stackTrace);
      }
    });
    return result.future;
  }

  Future<Map<String, dynamic>> storageRemoveWithChanges(dynamic keys) => _mutateInOrder(() async {
    final keyList = _requestedKeys(keys) ?? const <String>[];
    final changes = <String, dynamic>{};
    // Preflight every requested key before any deletion; an unreadable value
    // is never treated as a missing key.
    for (final key in keyList.toSet()) {
      final raw = _authoritativeRaw(key);
      if (raw != null) {
        changes[key] = <String, dynamic>{'oldValue': _decodeStoredValue(raw)};
      }
    }
    try {
      for (final key in keyList.toSet()) {
        await _removeRaw(key);
      }
    } finally {
      if (keyList.contains(_settingsKey)) {
        _loadSettings();
      } else if (keyList.isNotEmpty) {
        notifyListeners();
      }
    }
    return changes;
  });

  Future<void> storageRemove(dynamic keys) => _mutateInOrder(() async {
    final keyList = _requestedKeys(keys) ?? const <String>[];
    try {
      for (final key in keyList) {
        await _removeRaw(key);
      }
    } finally {
      // Also deliver committed invalidations if a later key failed.
      if (keyList.contains(_settingsKey)) {
        _loadSettings();
      } else if (keyList.isNotEmpty) {
        notifyListeners();
      }
    }
  });

  Future<void> storageClear() => _mutateInOrder(() async {
    final keys = _authoritativeKeys();
    try {
      for (final key in keys) {
        await _removeRaw(key);
      }
    } finally {
      _loadSettings();
    }
  });

  Future<int> storageGetBytesInUse(dynamic keys) => _projectInOrder(() async {
    final requested = _requestedKeys(keys);
    final keyList = (requested ?? _allKeys().toList()).toSet();
    final pending = <String, Object?>{};
    final countEpoch = _countCacheEpoch;
    var total = 0;
    var chars = 0;
    for (final key in keyList) {
      if (_coldScannerKeys.contains(key)) {
        // Read and count one cold record at a time, off the UI isolate.
        // Never retain its decoded value in the byte-count identity cache.
        final raw = await _readStorageRaw(key);
        if (raw != null) {
          final counts = await compute(countNativeStorageBytes, <String, Object?>{key: raw});
          total += counts[key] ?? 0;
        }
        continue;
      }
      final raw = _rawGet(key);
      if (raw == null) continue;
      final cached = _nativeByteCounts[key];
      if (cached != null && identical(cached.$1, raw)) {
        total += cached.$2;
      } else {
        pending[key] = raw;
        chars += raw is String ? raw.length : 0;
      }
    }
    final fresh = chars >= 128 * 1024
        ? await compute(countNativeStorageBytes, pending)
        : countNativeStorageBytes(pending);
    for (final entry in fresh.entries) {
      final raw = pending[entry.key]!;
      if (_canReuseProjection && countEpoch == _countCacheEpoch &&
          !_coldScannerKeys.contains(entry.key) && identical(_rawGet(entry.key), raw)) {
        _nativeByteCounts[entry.key] = (raw, entry.value);
      }
      total += entry.value;
    }
    return total;
  });

  static bool _devicePrivateBackupKey(String key) =>
      _localRpKey(key) ||
      _qolSyncPrivateBackupKeys.contains(key) ||
      key.startsWith('dsqScannerCausalAckV1:') ||
      key.startsWith('dsqPersonaCorrectionFormatV1:') ||
      key.startsWith('dsqPrivateForYouAutoV1:') ||
      key.startsWith('dsqPrivateForYouSyncConsentV1:') ||
      const ['dsqPersonaLibraryV1:', 'dsqPersonaInboxV1:', 'dsqPersonaConsentV1:', 'dsqPersonaImageV1:', 'dsqPersonaAutoDevicesV1:'].any((prefix) => key.startsWith(prefix));

  Map<String, dynamic> getAllStorageAsJson({bool excludeDevicePrivate = false}) {
    final result = <String, dynamic>{};
    for (final key in _allKeys()) {
      if (excludeDevicePrivate && _devicePrivateBackupKey(key)) continue;
      final raw = _rawGet(key);
      if (raw != null) {
        result[key] = _decodeStoredValue(raw);
      }
    }
    return result;
  }

  String exportFullBackup() {
    final backup = getAllStorageAsJson(excludeDevicePrivate: true);
    return jsonEncode(backup);
  }

  Future<void> importFullBackup(Map<String, dynamic> backup) => _mutateInOrder(() async {
    // Import overlays existing settings; unrelated private records and scanner
    // checkpoints must never be read or rewritten just to roll back an import.
    final updates = <String, Object?>{};
    final before = <String, Object?>{};
    for (final entry in backup.entries) {
      if (_devicePrivateBackupKey(entry.key)) continue;
      final value = entry.value is String ? entry.value : jsonEncode(entry.value);
      if (_integrityListKeys.contains(entry.key)) {
        _validateIntegrityValue(entry.key, value);
      }
      updates[entry.key] = value;
      before[entry.key] = _integrityListKeys.contains(entry.key)
          ? await _checkedNativeLargeRaw(entry.key)
          : await _readStorageRaw(entry.key);
      if (_integrityListKeys.contains(entry.key)) {
        _requireSafeListShrink(entry.key, before[entry.key], value);
      }
    }
    final attempted = <String>[];
    try {
      for (final entry in updates.entries) {
        attempted.add(entry.key);
        await _setRaw(entry.key, entry.value);
      }
      _loadSettings();
    } catch (_) {
      for (final key in attempted.reversed) {
        // Do not touch keys outside the import, including private evidence.
        await _setRaw(key, before[key]);
      }
      _loadSettings();
      rethrow;
    }
  });
}
