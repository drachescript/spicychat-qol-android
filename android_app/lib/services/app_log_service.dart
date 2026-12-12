import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Small persistent ring log for Android/WebView diagnostics.
///
/// The app intentionally does not send these logs anywhere. They stay on the
/// device until the user copies/exports/clears them from the quick menu.
class AppLogService {
  AppLogService._();

  static final AppLogService instance = AppLogService._();

  static const int _maxBytes = 1024 * 1024;
  static const int _maxBufferedEntries = 200;
  // DS_ANDROID_V144_QUIET_LOG: keep full logs on disk, but reduce
  // normal INFO writes and console chatter. WARN/ERROR/renderer/recovery
  // remain urgent; backgrounding explicitly flushes any pending entries.
  static const int _maxBatchEntries = 40;
  static const Duration _batchDelay = Duration(milliseconds: 850);

  final List<String> _batch = <String>[];
  Timer? _batchTimer;

  File? _file;
  bool _initializing = false;
  bool _ready = false;
  final List<String> _pending = <String>[];
  Future<void> _writeChain = Future<void>.value();

  // DS_ANDROID_031_RELIABILITY_V1: correlate native and QoL logs in UTC.
  final String _sessionId = '$pid-${DateTime.now().toUtc().millisecondsSinceEpoch}';
  String _stamp() => DateTime.now().toUtc().toIso8601String();

  String _line(String level, String area, String message) {
    final clean = message.replaceAll('\r', ' ').replaceAll('\n', r'\n');
    return '${_stamp()} [$level] [$area] [session=$_sessionId] $clean';
  }

  Future<void> init() async {
    if (_ready || _initializing) return;
    _initializing = true;

    try {
      final base = await getApplicationSupportDirectory();
      final logsDir = Directory('${base.path}${Platform.pathSeparator}logs');
      await logsDir.create(recursive: true);

      _file = File('${logsDir.path}${Platform.pathSeparator}spicychat-qol.log');
      await _rotateIfNeeded();
      _ready = true;

      final queued = List<String>.from(_pending);
      _pending.clear();
      for (final entry in queued) {
        await _append(entry);
      }
      await _append(_line('INFO', 'AppLog', 'Persistent diagnostics log ready; diagnosticSchema=2; retention=two-rotating-files; previous buffered events may be lost on abrupt exit'), urgent: true);
    } catch (e, stackTrace) {
      debugPrint('[AppLog] init failed: $e');
      debugPrintStack(stackTrace: stackTrace);
    } finally {
      _initializing = false;
    }
  }

  Future<void> _rotateIfNeeded() async {
    final file = _file;
    if (file == null || !await file.exists()) return;

    final length = await file.length();
    if (length <= _maxBytes) return;

    final rotated = File('${file.path}.1');
    if (await rotated.exists()) {
      await rotated.delete();
    }
    await file.rename(rotated.path);
    _file = File(file.path);
  }

  Future<void> _flushBatch({bool durable = false}) async {
    _batchTimer?.cancel();
    _batchTimer = null;
    if (_batch.isEmpty) {
      await _writeChain;
      return;
    }
    final entries = List<String>.from(_batch);
    _batch.clear();
    _writeChain = _writeChain.then((_) async {
      try {
        await _rotateIfNeeded();
        await _file!.writeAsString(
          '${entries.join('\n')}\n',
          mode: FileMode.append,
          flush: durable,
        );
      } catch (e) {
        debugPrint('[AppLog] write failed: $e');
      }
    });
    await _writeChain;
  }

  Future<void> _append(String entry, {bool urgent = false}) async {
    final file = _file;
    if (!_ready || file == null) {
      _pending.add(entry);
      if (_pending.length > _maxBufferedEntries) {
        _pending.removeRange(0, _pending.length - _maxBufferedEntries);
      }
      return;
    }

    _batch.add(entry);
    if (urgent || _batch.length >= _maxBatchEntries) {
      await _flushBatch(durable: urgent);
    } else {
      _batchTimer ??= Timer(
        _batchDelay,
        () => unawaited(_flushBatch()),
      );
    }
  }

  // Can be called before exporting logs or when entering the background.
  Future<void> flush() => _flushBatch(durable: true);

  Future<void> log(
    String area,
    String message, {
    String level = 'INFO',
    Object? error,
    StackTrace? stackTrace,
  }) async {
    final details = StringBuffer(message);
    if (error != null) details.write(' | error=$error');
    if (stackTrace != null) details.write(' | stack=$stackTrace');

    final entry = _line(level, area, details.toString());
    if (kDebugMode || level != 'INFO') {
      debugPrint(entry);
    }

    if (!_ready && !_initializing) {
      unawaited(init());
    }
    await _append(
      entry,
      urgent: level != 'INFO' ||
          area == 'Renderer' ||
          area == 'Recovery',
    );
  }

  Future<String> readAll() async {
    await init();
    await flush();

    final parts = <String>[];
    final file = _file;
    if (file == null) return '';

    final rotated = File('${file.path}.1');
    if (await rotated.exists()) {
      parts.add(await rotated.readAsString());
    }
    if (await file.exists()) {
      parts.add(await file.readAsString());
    }
    return redactAndroidLog(parts.join());
  }

  // The write chain is the snapshot fence: no rotation or append can modify
  // either source during the streaming worker. No full log allocation.
  Future<Map<String, dynamic>?> stageDiagnosticExport() async {
    await init();
    await flush();
    final file = _file;
    if (file == null) return null;
    final cache = await getTemporaryDirectory();
    final random = Random.secure();
    final id = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
    final stage = '${cache.path}/qol-export-stream-$id.pending';
    final result = Completer<Map<String, dynamic>?>();
    _writeChain = _writeChain.then((_) async {
      try {
        result.complete(await compute(stageRedactedAndroidLog, <String,String>{'path':file.path,'stage':stage}));
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  Future<void> clear() async {
    await init();
    await flush();

    final file = _file;
    if (file == null) return;
    final rotated = File('${file.path}.1');

    final cleared = Completer<void>();
    _writeChain = _writeChain.then((_) async {
      try {
        if (await file.exists()) await file.delete();
        if (await rotated.exists()) await rotated.delete();
        _file = File(file.path);
        cleared.complete();
      } catch (error, stack) {
        cleared.completeError(error, stack);
      }
    });
    await cleared.future;
    await _append(_line('INFO', 'AppLog', 'Diagnostics log cleared'));
  }

  Future<String?> filePath() async {
    await init();
    await flush();
    return _file?.path;
  }
}

String redactAndroidLog(String text) {
    var safe = text.replaceAllMapped(
      RegExp(r'https?://[^\s"<>]+', caseSensitive: false),
      (match) {
        final raw = match.group(0)!;
        final split = raw.indexOf(RegExp(r'[?#]'));
        return split < 0 ? raw : '${raw.substring(0, split)}?[redacted]';
      },
    );
    safe = safe.replaceAll(RegExp(r'\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b', caseSensitive: false), '[id]');
    safe = safe.replaceAll(RegExp(r'\bBearer\s+[^\s,;"}]+', caseSensitive: false), 'Bearer [redacted]');
    safe = safe.replaceAllMapped(
      RegExp(r'''(["']?(?:authorization|accessToken|refreshToken|deviceToken|accountId|conversationId|idToken|apiKey|token|password|cookie)["']?\s*[:=]\s*)(?:"[^"]*"|'[^']*'|[^\s,;}]+)''', caseSensitive: false),
      (match) => '${match.group(1)}[redacted]',
    );
    return safe;
  }



Future<Map<String, dynamic>?> stageRedactedAndroidLog(Map<String, String> input) async {
  final file = File(input['path']!);
  final stage = File(input['stage']!);
  final plain = File('${stage.path}.txt.tmp');
  var finished = false;
  try {
    final sink = plain.openWrite();
    try {
      for (final source in [File('${file.path}.1'), file]) {
        if (!await source.exists()) continue;
        var pending = '';
        await for (final chunk in source.openRead().transform(const Utf8Decoder(allowMalformed: true))) {
          pending += chunk;
          var start = 0;
          var end = pending.indexOf('\n', start);
          while (end >= 0) {
            sink.write(redactAndroidLog(pending.substring(start, end)));
            sink.write('\n');
            start = end + 1;
            end = pending.indexOf('\n', start);
          }
          pending = pending.substring(start);
          await sink.flush();
        }
        if (pending.isNotEmpty) {
          sink.write(redactAndroidLog(pending));
        }
      }
    } finally {
      await sink.close();
    }
    final size = await plain.length();
    if (size == 0) return null;
    final compressed = size >= 1024 * 1024;
    if (compressed) {
      await plain.openRead().transform(gzip.encoder).pipe(stage.openWrite());
    } else {
      await plain.rename(stage.path);
    }
    final digest = await sha256.bind(stage.openRead()).first;
    finished = true;
    return {'path':stage.path,'name':stage.uri.pathSegments.last,'bytes':await stage.length(),
      'originalBytes':size,'gzip':compressed,'sha256':digest.toString()};
  } finally {
    if (await plain.exists()) await plain.delete();
    if (!finished && await stage.exists()) await stage.delete();
  }
}
