import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Only application-process history. Never combine with renderer callbacks.
class AndroidProcessExitHistory {
  static const maxRetained = 128;
  static String reasonLabel(int reason) => switch (reason) {
    0 => 'unknown', 1 => 'self-exit', 2 => 'signaled', 3 => 'low-memory',
    4 => 'managed-crash', 5 => 'native-crash', 6 => 'anr',
    7 => 'initialization-failure', 8 => 'permission-change',
    9 => 'excessive-resource-usage', 10 => 'user-requested-or-legacy-update',
    11 => 'user-stopped', 12 => 'dependency-died', 13 => 'other',
    14 => 'freezer', 15 => 'package-state-change', 16 => 'package-updated',
    _ => 'unmapped-$reason',
  };

  static String? identity(Map<dynamic, dynamic> row) {
    final process = row['processName'];
    final pid = row['pid'];
    final timestamp = row['timestampMs'];
    if (process is! String || process.isEmpty || process.length > 256 ||
        pid is! int || pid <= 0 || timestamp is! int || timestamp <= 0 ||
        row['reason'] is! int) {
      return null;
    }
    return jsonEncode([process, pid, timestamp]);
  }

  static bool confirmedCrash(int reason) => reason == 4 || reason == 5;

  static ({List<Map<String, dynamic>> retained, List<Map<String, dynamic>> added}) merge(
      List<dynamic> existing, List<dynamic> incoming) {
    final rows = <String, Map<String, dynamic>>{};
    final added = <Map<String, dynamic>>[];
    for (final item in existing) {
      if (item is! Map) continue;
      final key = identity(item);
      if (key != null) rows[key] = Map<String, dynamic>.from(item);
    }
    for (final item in incoming) {
      if (item is! Map) continue;
      final key = identity(item);
      if (key == null || rows.containsKey(key)) continue;
      final row = <String, dynamic>{
        for (final name in ['processName', 'pid', 'timestampMs', 'reason',
          'status', 'importance', 'pssKb', 'rssKb']) name: item[name],
      };
      rows[key] = row;
      added.add(row);
    }
    final ordered = rows.values.toList()..sort((a, b) =>
        (b['timestampMs'] as int).compareTo(a['timestampMs'] as int));
    return (retained: ordered.take(maxRetained).toList(), added: added);
  }

  static Future<({List<Map<String, dynamic>> retained, List<Map<String, dynamic>> added})>
      record(List<dynamic> incoming) async {
    final directory = await getApplicationSupportDirectory();
    final file = File('${directory.path}${Platform.pathSeparator}android-process-exits-v1.json');
    List<dynamic> existing = [];
    if (await file.exists()) {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) throw const FormatException('Invalid exit history');
      existing = decoded;
    }
    final result = merge(existing, incoming);
    if (result.added.isNotEmpty) {
      final temp = File('${file.path}.tmp');
      try {
        await temp.writeAsString(jsonEncode(result.retained), flush: true);
        await temp.rename(file.path);
      } finally {
        if (await temp.exists()) await temp.delete();
      }
    }
    return result;
  }
}
