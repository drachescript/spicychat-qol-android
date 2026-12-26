import 'dart:convert';

import 'android_opened_lifecycle.dart';

/// Local-only QoL 0.3.14 storage contracts. No network or browser-tab emulation.
class AndroidLocalFeatureStorage {
  static const metadataType = 'DSQ_MESSAGE_METADATA_PATCH';
  static const foldersType = 'DSQ_NATIVE_MEMORY_FOLDERS';
  static const keeperType = 'DS_CONTEXT_KEEPER_MUTATE';
  static const types = {metadataType, foldersType, keeperType};
  static const metadataPreferences = ['dailyMessageLimitTrackerEnabled', 'showGenerationMetadata',
    'showMessageTimestamps', 'showGenerationModel', 'showGenerationElapsed', 'showGenerationSettings',
    'enableContextWindowWarning', 'contextWarningShowMeter', 'nativeMemoryQualityProbe', 'chatExportIncludeGenerationDetails'];
  static const models = ['requestedModel','actualModel','responseEngine','serverModel'];
  static const numeric = ['elapsedMs','estimatedTokens','promptTokens','contextLimit'];
  static const settingFields = ['maxTokens','temperature','topP','topK','repetitionPenalty','presencePenalty','frequencyPenalty'];
  static const uuid = r'[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}';
  static final _chat = RegExp('^/(?:[a-z]{2}(?:-[a-z]{4})?(?:-(?:[a-z]{2}|[0-9]{3}))?/)?chat/($uuid)/($uuid)/?\$',caseSensitive:false);
  static final _memory = RegExp('^MemoryManagerCard-($uuid)(?:\\.($uuid))?\$',caseSensitive:false);
  static final _model = RegExp(r'^[a-z0-9][a-z0-9 ._:/+()\-]{0,159}$',caseSensitive:false);
  static String? conversation(Uri uri) => AndroidOpenedLifecycle.trusted(uri) ? _chat.firstMatch(uri.path)?.group(2)?.toLowerCase() : null;
  static bool id(Object? v) => AndroidOpenedLifecycle.validId(v);
  static bool accountScope(Object? v) => v is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(v);
  static String storageKey(Map<String,dynamic> request) {
    switch (request['type']) {
      case metadataType: return 'messageGenerationMetadata';
      case keeperType: return 'contextKeeperData';
      case foldersType:
        final scope = request['conversationId'];
        if (!id(scope)) throw const FormatException('Invalid conversation');
        return 'dsqNativeMemoryFoldersV1:${(scope as String).toLowerCase()}';
      default: throw const FormatException('Unknown feature');
    }
  }
  static bool permits(Map<String,dynamic> request, Uri uri, {required bool foreground}) {
    if (!AndroidOpenedLifecycle.trusted(uri)) return false;
    final scope = conversation(uri);
    switch (request['type']) {
      case metadataType:
        final rows = request['rows'];
        if (rows is! List || rows.isEmpty || rows.length > 200 || jsonEncode(rows).length > 2000000) return false;
        return foreground || (scope != null && rows.every((row) => row is Map &&
          id(row['conversationId']) && (row['conversationId'] as String).toLowerCase() == scope));
      case foldersType:
        return foreground && scope != null && id(request['conversationId']) &&
            (request['conversationId'] as String).toLowerCase() == scope &&
            const {'read','assign'}.contains(request['action']);
      case keeperType:
        final patches = request['patches'];
        return foreground && scope != null && patches is List && patches.length == 1 &&
            patches.first is Map && (patches.first as Map)['chatId'] == 'conversation:$scope' &&
            jsonEncode(patches).length <= 2500000;
      default: return false;
    }
  }
  static Map<String,dynamic> map(Object? value) {
    if (value == null) return <String,dynamic>{};
    if (value is! Map || value.keys.any((key) => key is! String)) throw const FormatException('Invalid saved map');
    return Map<String,dynamic>.from(value);
  }
  static Object? decode(Object? value) {
    if (value is String) {
      try { return jsonDecode(value); } catch (_) { throw const FormatException('Invalid saved JSON'); }
    }
    return value;
  }
  static num? time(Object? value) {
    final n = value is num ? value : value is String ? DateTime.tryParse(value)?.millisecondsSinceEpoch : null;
    return n != null && n.isFinite && n > 0 ? n : null;
  }
  static bool bounded(Object? value, num min, num max) => value is num && value.isFinite && value >= min && value <= max;
  static bool modelBearing(Map row) => models.any((k) => row[k] is String && (row[k] as String).isNotEmpty);
  static bool useful(Map row) => row['role'] == 'bot' && (row['modelResponseObserved'] == true || modelBearing(row) ||
    (row['settings'] is Map && settingFields.any((k) => bounded((row['settings'] as Map)[k],-1000000,1000000))) ||
    ['elapsedMs','promptTokens','contextLimit'].any((k) => row[k] is num && (row[k] as num) > 0));
  static bool same(Object? a, Object? b) {
    if (a is Map && b is Map) return a.length == b.length && a.keys.every((key) => b.containsKey(key) && same(a[key],b[key]));
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i=0; i<a.length; i++) { if (!same(a[i],b[i])) return false; }
      return true;
    }
    return a == b;
  }
  static Map<String,dynamic> fail(String code, String error) => {'ok':false,'code':code,'error':error};

  static Map<String,dynamic> mergeMetadata(Map<String,dynamic> records, List rows, int now) {
    var accepted = 0;
    for (final value in rows) {
      if (value is! Map || !id(value['id']) || !id(value['conversationId']) ||
          !const {'bot','user'}.contains(value['role']) || time(value['createdAt']) == null) {
        continue;
      }
      final mid = (value['id'] as String).toLowerCase();
      final scope = (value['conversationId'] as String).toLowerCase();
      final old = map(records[mid]);
      final incomingAccount = value['accountScope'];
      if (incomingAccount != null && !accountScope(incomingAccount)) continue;
      final oldAccount = old['accountScope'];
      if (oldAccount != null && (!accountScope(oldAccount) || oldAccount != incomingAccount)) continue;
      // Do not relabel legacy model evidence as belonging to a new account.
      if (incomingAccount != null && oldAccount == null && modelBearing(old) &&
          models.any((field) => old[field] is String && (old[field] as String).isNotEmpty && old[field] != value[field])) {
        continue;
      }
      if (old['conversationId'] != null && old['conversationId'].toString().toLowerCase() != scope) continue;
      final at = time(value['createdAt'])!;
      final oldAt = time(old['createdAt']);
      if (oldAt != null && oldAt > at) continue;
      final prior = oldAt == at && old['role'] == value['role'] ? old : <String,dynamic>{};
      final next = <String,dynamic>{'id':mid,'conversationId':scope,'createdAt':value['createdAt'],
        'role':value['role'],'updatedAt':now,'modelResponseObserved':prior['modelResponseObserved']==true || value['modelResponseObserved']==true};
      if (incomingAccount != null) next['accountScope'] = incomingAccount;
      var conflict = prior['conflictingModel']==true || value['conflictingModel']==true;
      for (final field in models) {
        final raw = value[field];
        final incoming = raw is String && _model.hasMatch(raw) ? raw : '';
        final oldModel = prior[field];
        final previous = oldModel is String && _model.hasMatch(oldModel) ? oldModel : '';
        next[field] = previous.isNotEmpty ? previous : incoming;
        if (previous.isNotEmpty && incoming.isNotEmpty && incoming != previous) conflict = true;
      }
      if (conflict) next['conflictingModel'] = true;
      for (final field in numeric) {
        if (bounded(value[field],0,100000000)) {
          next[field] = value[field];
        } else if (bounded(prior[field],0,100000000)) {
          next[field] = prior[field];
        }
      }
      final oldSettings = map(prior['settings']);
      final incomingSettings = value['settings'] is Map ? map(value['settings']) : <String,dynamic>{};
      final settings = <String,dynamic>{};
      for (final field in settingFields) {
        if (bounded(incomingSettings[field],-1000000,1000000)) {
          settings[field] = incomingSettings[field];
        } else if (bounded(oldSettings[field],-1000000,1000000)) {
          settings[field] = oldSettings[field];
        }
      }
      if (settings.isNotEmpty) next['settings'] = settings;
      final prev = value['previousId'] ?? prior['previousId'];
      if (id(prev)) next['previousId'] = (prev as String).toLowerCase();
      next['continued'] = value['continued']==true || prior['continued']==true;
      next['isAlternative'] = value['isAlternative']==true || prior['isAlternative']==true;
      final compareOld = {...old}..remove('updatedAt');
      final compareNext = {...next}..remove('updatedAt');
      if (!same(compareOld,compareNext)) { records[mid] = next; accepted++; }
    }
    // Count retention classes once. Only sort when a cap is exceeded.
    // Preserve model-bearing evidence ahead of ordinary history.
    var usefulCount = 0, ordinaryCount = 0, modelBearingCount = 0;
    for (final value in records.values) {
      if (value is! Map) throw const FormatException('Invalid metadata cache');
      if (useful(value)) {
        usefulCount++;
        if (modelBearing(value)) modelBearingCount++;
      } else {
        ordinaryCount++;
      }
    }
    var retained = records;
    if (usefulCount > 12000 || ordinaryCount > 3000) {
      final entries = records.entries.toList();
      num updated(MapEntry<String,dynamic> e) => time((e.value as Map)['updatedAt']) ?? 0;
      entries.sort((a,b) => updated(b).compareTo(updated(a)));
      final usefulRows = entries.where((e) => useful(e.value as Map)).toList();
      usefulRows.sort((a,b) {
        final order = (modelBearing(b.value as Map)?1:0).compareTo(modelBearing(a.value as Map)?1:0);
        return order != 0 ? order : updated(b).compareTo(updated(a));
      });
      final ordinary = entries.where((e) => !useful(e.value as Map));
      retained = Map<String,dynamic>.fromEntries([...usefulRows.take(12000),...ordinary.take(3000)]);
    }
    final confirmed = <String>{};
    for (final value in rows) {
      if (value is! Map || !id(value['id']) || !id(value['conversationId'])) continue;
      final mid = (value['id'] as String).toLowerCase();
      final row = map(retained[mid]);
      if (row['conversationId'] != (value['conversationId'] as String).toLowerCase() ||
          row['role'] != value['role'] || time(value['createdAt']) == null ||
          time(row['createdAt']) != time(value['createdAt'])) {
        continue;
      }
      if (value['accountScope'] != row['accountScope']) continue;
      if (value['modelResponseObserved'] == true && row['modelResponseObserved'] != true) continue;
      if (models.any((field) => value[field] is String &&
          (value[field] as String).isNotEmpty && row[field] != value[field])) {
        continue;
      }
      confirmed.add(mid);
    }
    final reply = <String,dynamic>{'ok':true,'accepted':accepted,'retained':confirmed.length,
      'ledgerSaved':0,
      'modelBearing':modelBearingCount,'evicted':records.length-retained.length};
    if (accepted > 0 || records.length != retained.length) reply['encoded'] = jsonEncode(retained);
    return reply;
  }

  static Map<String,dynamic> memoryFolders(Map<String,dynamic> current, Map<String,dynamic> request) {
    if (request['action'] == 'read') return {'ok':true,'folders':current};
    if (request['action'] != 'assign') return fail('invalid-patch','Invalid folder action');
    final ids = request['ids'];
    final scope = (request['conversationId'] as String).toLowerCase();
    final folderValue = request['folder'];
    if (folderValue != null && folderValue is! String) return fail('invalid-patch','Invalid folder name');
    var folder = (folderValue as String? ?? '').replaceAll(RegExp(r'\s+'),' ').trim();
    if (folder.length > 80) folder = folder.substring(0,80);
    if (ids is! List || ids.isEmpty || ids.length > 1000) return fail('invalid-patch','Unverified Memory card identity');
    for (final id in ids) {
      final match = id is String ? _memory.firstMatch(id) : null;
      if (match == null || (match.group(2) != null && match.group(1)!.toLowerCase() != scope)) {
        return fail('conversation-changed','Unverified Memory card identity or conversation');
      }
    }
    final next = {...current};
    for (final id in ids.cast<String>()) {
      if (folder.isEmpty) { next.remove(id); } else { next[id] = folder; }
    }
    if (next.length > 10000) return fail('invalid-patch','Folder limit reached');
    return {'ok':true,'folders':next,'encoded':jsonEncode(next)};
  }

  static Map<String,dynamic> keeper(Map<String,dynamic> current, Map<String,dynamic> request) {
    final patches = request['patches'];
    if (patches is! List || patches.length != 1 || patches.first is! Map || jsonEncode(patches).length > 2500000) {
      return fail('invalid-patch','Invalid Context Keeper patch');
    }
    final patch = patches.first as Map;
    final chatId = patch['chatId'];
    final previous = patch['previous'], value = patch['value'];
    if (chatId is! String || !chatId.startsWith('conversation:') || !id(chatId.substring(13)) ||
        (previous != null && previous is! Map) || (value != null && (value is! Map || value['details'] is! List || (value['details'] as List).length > 2000))) {
      return fail('invalid-patch','Invalid Context Keeper entry');
    }
    if (!same(current[chatId],previous)) return fail('conflict','This Context Keeper conversation changed in another tab. Refresh before saving.');
    final next = {...current};
    if (value == null) { next.remove(chatId); } else { next[chatId] = value; }
    return {'ok':true,'encoded':jsonEncode(next),if (request['recordChange']==true) 'before':current,if (request['recordChange']==true) 'after':next};
  }
}

Map<String,dynamic> androidLocalFeatureWorker(Map<String,dynamic> input) {
  final request = Map<String,dynamic>.from(input['request'] as Map);
  final raw = Map<String,dynamic>.from(input['raw'] as Map);
  final settings = AndroidLocalFeatureStorage.map(AndroidLocalFeatureStorage.decode(raw['settings']));
  Object? preference(String name) => AndroidLocalFeatureStorage.decode(raw['dsSettingV1:$name']) ?? settings[name];
  if (preference('enabled') == false) return AndroidLocalFeatureStorage.fail('disabled','QoL is disabled');
  final key = AndroidLocalFeatureStorage.storageKey(request);
  final current = AndroidLocalFeatureStorage.map(AndroidLocalFeatureStorage.decode(raw[key]));
  switch (request['type']) {
    case AndroidLocalFeatureStorage.metadataType:
      if (!AndroidLocalFeatureStorage.metadataPreferences.any((name) =>
          (name!='chatExportIncludeGenerationDetails'||request['androidExportModelEvidence']==true) &&
          (preference(name) ?? (name=='dailyMessageLimitTrackerEnabled'||name=='chatExportIncludeGenerationDetails'))==true)) {
        return AndroidLocalFeatureStorage.fail('disabled','Metadata capture is disabled');
      }
      return AndroidLocalFeatureStorage.mergeMetadata(current,request['rows'] as List,input['now'] as int);
    case AndroidLocalFeatureStorage.foldersType: return AndroidLocalFeatureStorage.memoryFolders(current,request);
    case AndroidLocalFeatureStorage.keeperType: return AndroidLocalFeatureStorage.keeper(current,request);
    default: return AndroidLocalFeatureStorage.fail('invalid-patch','Unknown local feature');
  }
}
