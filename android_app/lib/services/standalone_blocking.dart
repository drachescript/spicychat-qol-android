import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Native preferences for the standalone blocker. Legacy QoL rules are read
/// on demand, never copied, edited, uploaded, or reconciled by this host.
class StandaloneBlocking {
  static const key = 'android.dev.standaloneBlocking';
  static const fields = [
    'ids',
    'names',
    'words',
    'creators',
    'tags',
    'notInterested',
  ];
  static final botId = RegExp(
    r'^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$',
    caseSensitive: false,
  );
  final bool enabled;
  final bool dim;
  final bool inherit;
  final Map<String, List<String>> rules;
  const StandaloneBlocking({
    this.enabled = false,
    this.dim = false,
    this.inherit = true,
    this.rules = const {},
  });

  static List<String> entries(dynamic raw, {bool ids = false}) {
    if (raw == null) return const [];
    if (raw is! List ||
        raw.length > 30000 ||
        raw.any((v) => v is! String || v.length > 256)) {
      throw const FormatException('Invalid blocking rules');
    }
    final result = raw
        .cast<String>()
        .map((v) => v.trim().toLowerCase())
        .where((v) => v.isNotEmpty)
        .toSet();
    if (ids && result.any((v) => !botId.hasMatch(v))) {
      throw const FormatException('Invalid chatbot ID');
    }
    return result.toList()..sort();
  }

  static Future<StandaloneBlocking> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null) return const StandaloneBlocking();
    final data = jsonDecode(raw);
    if (data is! Map ||
        data['schema'] != 1 ||
        data['enabled'] is! bool ||
        data['dim'] is! bool ||
        data['inherit'] is! bool ||
        data['rules'] is! Map) {
      throw const FormatException('Invalid standalone blocker preferences');
    }
    return StandaloneBlocking(
      enabled: data['enabled'] as bool,
      dim: data['dim'] as bool,
      inherit: data['inherit'] as bool,
      rules: {
        for (final field in fields)
          field: entries(
            data['rules'][field],
            ids: field == 'ids' || field == 'notInterested',
          ),
      },
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    final normalized = {
      for (final field in fields)
        field: entries(
          rules[field],
          ids: field == 'ids' || field == 'notInterested',
        ),
    };
    if (!await prefs.setString(
      key,
      jsonEncode({
        'schema': 1,
        'enabled': enabled,
        'dim': dim,
        'inherit': inherit,
        'rules': normalized,
      }),
    )) {
      throw StateError('Blocking preferences not saved');
    }
  }

  static dynamic _decode(dynamic value) =>
      value is String ? jsonDecode(value) : value;

  static Future<Map<String, List<String>>> inheritedRules() async {
    final root = await getApplicationSupportDirectory();
    final journal = File('${root.path}/qol_android_cloud_transaction_v1.json');
    // Never treat an incomplete critical list transaction as an empty list.
    if (await journal.exists()) throw StateError('QoL list recovery pending');
    final prefs = await SharedPreferences.getInstance();
    Future<dynamic> read(String name) async {
      final encoded = base64Url.encode(utf8.encode(name)).replaceAll('=', '');
      final path = '${root.path}/qol_large_storage_v1/$encoded.json';
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        return _decode(prefs.get(name));
      }
      final file = File(path);
      if (type != FileSystemEntityType.file ||
          await file.length() > 8 * 1024 * 1024) {
        throw StateError('QoL rule storage is unavailable');
      }
      final envelope = jsonDecode(await file.readAsString());
      if (envelope is! Map ||
          envelope['key'] != name ||
          envelope['value'] is! String) {
        throw StateError('QoL rule storage identity mismatch');
      }
      return _decode(envelope['value']);
    }

    final blocked = await read('blockedBots');
    final uninterested = await read('notInterestedBots');
    final settings = await read('settings');
    if ((blocked != null && blocked is! Map) ||
        (uninterested != null && uninterested is! Map) ||
        (settings != null && settings is! Map)) {
      throw StateError('QoL rule storage invalid');
    }
    Future<List<String>> setting(String name, {bool ids = false}) async =>
        entries(
          await read('dsSettingV1:$name') ?? (settings as Map?)?[name],
          ids: ids,
        );
    final result = <String, List<String>>{
      'ids': [
        ...entries((blocked as Map?)?['ids'], ids: true),
        ...await setting('blockedBotIds', ids: true),
      ],
      'names': [
        ...entries(blocked?['names']),
        ...await setting('blockedBotNames'),
      ],
      'words': await setting('blockedWords'),
      'creators': await setting('blockedCreators'),
      'tags': await setting('blockedTags'),
      'notInterested': entries((uninterested as Map?)?['ids'], ids: true),
    };
    if (await journal.exists()) throw StateError('QoL list recovery pending');
    return result;
  }

  Future<String?> script() async {
    if (!enabled) return null;
    final inherited = inherit
        ? await inheritedRules()
        : <String, List<String>>{};
    final effective = {
      for (final field in fields)
        field: {...?rules[field], ...?inherited[field]}.toList(),
      'dim': dim,
    };
    final source = await rootBundle.loadString(
      'assets/native/standalone-blocking.js',
    );
    return '$source(${jsonEncode(effective)});';
  }
}
