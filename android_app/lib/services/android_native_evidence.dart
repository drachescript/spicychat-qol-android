import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:isolate';

import 'android_local_feature_storage.dart';

/// Private, scoped disk evidence. Never part of generic browser storage or
/// cloud-sync exports. All callers run on SettingsService's mutation lane.
class AndroidNativeEvidence {
  AndroidNativeEvidence(this.root);
  final Directory root;
  static const lookupType = 'DSQ_MESSAGE_METADATA_LOOKUP';
  static const journalType = 'DSQ_FAVORITES_SCAN_JOURNAL';
  static const fields = ['requestedModel','responseEngine','actualModel','serverModel'];
  static final _label = RegExp(r'^[a-z0-9][a-z0-9 ._:/+()\-]{0,159}$',caseSensitive:false);
  static final _hex = RegExp(r'^[0-9a-f]{64}$');
  static const _maxShard = 16 * 1024 * 1024;
  static const _journalCap = 100000;
  final _counts=<String,int>{};
  static bool scope(Object? value) => value is String && _hex.hasMatch(value);
  static bool id(Object? value) => AndroidLocalFeatureStorage.id(value);
  static String normalizedId(Object? value) {
    if (!id(value)) throw const FormatException('Invalid ID');
    return (value as String).toLowerCase();
  }
  static int? timestamp(Object? value) {
    final n = value is String && RegExp(r'^\d{13}$').hasMatch(value)
        ? int.tryParse(value) : AndroidLocalFeatureStorage.time(value);
    return n != null && n.isFinite && n == n.roundToDouble() && n >= 946684800000 &&
        n <= 8640000000000000 ? n.toInt() : null;
  }
  static bool favoritesRoute(Uri uri) => RegExp(r'^/(?:[a-z]{2}/)?favorite-bots/?$',caseSensitive:false).hasMatch(uri.path);
  static String clip(Object? value,int length) => value is String ? (value.length > length ? value.substring(0,length) : value) : '';
  static bool label(Object? value) => value is String && _label.hasMatch(value);
  static Map<String,dynamic> failure(String code) => {'ok':false,'code':code,'error':'Native evidence unavailable; existing data retained'};
  static bool eligible(Map row) => row['role']=='bot' && row['modelResponseObserved']==true &&
      scope(row['accountScope']) && id(row['conversationId']) && id(row['id']) &&
      timestamp(row['createdAt'])!=null && fields.any((field)=>label(row[field]));

  // Match the shared producer's durable requirement, including invalid
  // nonempty model labels. Invalid rows must not silently reduce requested.
  static bool requiresLedger(Map row) => row['role']=='bot' &&
      row['modelResponseObserved']==true && scope(row['accountScope']) &&
      fields.any((field)=>row[field] is String && (row[field] as String).isNotEmpty);

  static int ledgerRequested(List rows) => rows.where((row)=>row is Map && requiresLedger(row)).length;

  static Map<String,dynamic> ledgerReceipt(int requested, int committed, String status) => {
    'ledgerSaved':committed,
    'ledgerStatus':status,
    'ledgerError':status!='complete',
    'ledgerAck':{'schemaVersion':1,'requested':requested,'committed':committed,
      'complete':requested>0 && committed==requested && status=='complete'},
  };

  Future<Map<String,dynamic>> retainScopedModels(List rows, String? account,
      String? conversation, bool Function() current, {String admission='scope-unverified'}) async {
    final candidates=rows.where((row)=>row is Map && requiresLedger(row)).whereType<Map>().toList();
    final requested=candidates.length;
    if(requested==0) return ledgerReceipt(0,0,'not-required');
    if(!current()) return ledgerReceipt(requested,0,'document-changed');
    if(!scope(account)||!id(conversation)) return ledgerReceipt(requested,0,admission);
    if(candidates.any((row)=>row['accountScope']!=account ||
        !id(row['conversationId']) || normalizedId(row['conversationId'])!=normalizedId(conversation))) {
      return ledgerReceipt(requested,0,'scope-mismatch');
    }
    if(candidates.any((row)=>!eligible(row))) return ledgerReceipt(requested,0,'invalid-evidence');
    try {
      final committed=await retainModels(candidates,current);
      return ledgerReceipt(requested,committed,current() && committed==requested?'complete':'incomplete');
    } catch (_) {
      // A failed multi-shard write may have committed an earlier shard.
      // Report no confirmed count for the failed call; retry is idempotent.
      return ledgerReceipt(requested,0,current()?'ledger-unavailable':'document-changed');
    }
  }

  File _ledgerFile(String account,String conversation,String mid) => File('${root.path}/model/$account/$conversation/${mid.substring(0,2)}.json');
  Directory _journalDir(String account) => Directory('${root.path}/favorites/$account');
  Future<Map<String,dynamic>> _read(File file) async {
    if (!await file.exists()) return {};
    if (await file.length() > _maxShard) throw const FormatException('Evidence shard exceeds limit');
    final text=await file.readAsString();
    final raw=text.length>100000?await Isolate.run(()=>jsonDecode(text)):jsonDecode(text);
    if (raw is! Map<String,dynamic> || raw['version']!=1 || raw['rows'] is! Map<String,dynamic>) {
      throw const FormatException('Invalid evidence shard');
    }
    return Map<String,dynamic>.from(raw['rows'] as Map);
  }
  Future<void> _write(File file,Map<String,dynamic> rows,bool Function() current) async {
    final encoded = rows.length>200?await Isolate.run(()=>jsonEncode({'version':1,'rows':rows})):jsonEncode({'version':1,'rows':rows});
    if (utf8.encode(encoded).length > _maxShard) throw const FormatException('Evidence shard full');
    if (!current()) throw StateError('Document changed');
    await file.parent.create(recursive:true);
    final random = Random.secure();
    final temp = File('${file.path}.${List.generate(12,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join()}.pending');
    try {
      await temp.create(exclusive:true);
      await temp.writeAsString(encoded,flush:true);
      if (!current()) throw StateError('Document changed');
      // Replace only after a complete flushed write. Never delete the prior
      // shard before rename; a failed replacement leaves it recoverable.
      await temp.rename(file.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }
  static Map<String,dynamic> _record(Map row) {
    final out = <String,dynamic>{'id':normalizedId(row['id']),'conversationId':normalizedId(row['conversationId']),
      'createdAt':timestamp(row['createdAt']),'role':'bot','accountScope':row['accountScope'],'modelResponseObserved':true};
    for (final field in fields) { if (label(row[field])) out[field]=row[field]; }
    if (row['conflictingModel']==true) out['conflictingModel']=true;
    final settings=cleanSettings(row['settings']);
    if(settings.isNotEmpty) {
      out['settings']=settings;
      out['settingsEvidence']='retained-record-settings';
    }
    if(row['conflictingSettings']==true) out['conflictingSettings']=true;
    return out;
  }
  static Map<String,dynamic> cleanSettings(Object? raw) {
    if(raw is! Map) return {};
    return {for(final field in AndroidLocalFeatureStorage.settingFields)
      if(AndroidLocalFeatureStorage.bounded(raw[field],-1000000,1000000)) field:raw[field]};
  }
  // Recover only exact, already account-scoped native records. Never assign a
  // legacy unscoped row to the currently logged-in account.
  static List<Map<String,dynamic>> cacheCandidates(Map<String,dynamic> cache,Map<String,dynamic> request) {
    final account=request['accountScope'],conv=request['conversationId'],refs=request['refs'];
    if(!scope(account)||!id(conv)||refs is! List||refs.length>200) return [];
    final out=<Map<String,dynamic>>[],seen=<String>{};
    for(final ref in refs) {
      if(ref is! Map||!id(ref['id'])||timestamp(ref['createdAt'])==null) continue;
      final mid=normalizedId(ref['id']),at=timestamp(ref['createdAt'])!,row=cache[mid];
      if(!seen.add('$mid:$at')) continue;
      if(row is Map&&eligible(row)&&_exact(row,account as String,normalizedId(conv),mid,at)) {
        out.add(Map<String,dynamic>.from(row));
      }
    }
    return out;
  }
  static bool _exact(Map row,String account,String conversation,String mid,int at) =>
      row['accountScope']==account && row['conversationId']==conversation && row['id']==mid &&
      row['role']=='bot' && row['modelResponseObserved']==true && timestamp(row['createdAt'])==at;
  static Map<String,dynamic> mergeModel(Map<String,dynamic> prior,Map<String,dynamic> incoming) {
    if (prior.isEmpty) return Map<String,dynamic>.from(incoming);
    final merged = Map<String,dynamic>.from(prior);
    final alternatives = <String,dynamic>{};
    final oldAlternatives = prior['alternatives'];
    if (oldAlternatives != null) {
      if (oldAlternatives is! Map) throw const FormatException('Invalid alternatives');
      for (final entry in oldAlternatives.entries) {
        if (!fields.contains(entry.key) || entry.value is! List || (entry.value as List).any((v)=>!label(v))) {
          throw const FormatException('Invalid alternatives');
        }
        alternatives[entry.key as String]=List<String>.from(entry.value as List);
      }
    }
    for (final field in fields) {
      final value=incoming[field], old=prior[field];
      if (!label(value)) continue;
      if (old==null || old=='') { merged[field]=value; continue; }
      if (!label(old)) throw const FormatException('Invalid stored label');
      if (old!=value) {
        final values=List<String>.from(alternatives[field] as List? ?? const []);
        if (!values.contains(value)) values.add(value as String);
        if (values.length>8) throw const FormatException('Conflict evidence limit reached');
        alternatives[field]=values;
        merged['conflictingModel']=true;
      }
    }
    final settings=cleanSettings(prior['settings']),incomingSettings=cleanSettings(incoming['settings']);
    for(final field in incomingSettings.keys) {
      if(settings.containsKey(field)&&settings[field]!=incomingSettings[field]) {
        merged['conflictingSettings']=true;
      } else {
        settings[field]=incomingSettings[field];
      }
    }
    if(settings.isNotEmpty) {
      merged['settings']=settings;
      merged['settingsEvidence']='retained-record-settings';
    }
    if(incoming['conflictingSettings']==true) merged['conflictingSettings']=true;
    if (incoming['conflictingModel']==true) merged['conflictingModel']=true;
    if (alternatives.isNotEmpty) merged['alternatives']=alternatives;
    return merged;
  }
  /// Only newly observed, scoped evidence is admitted; no cache-wide relabeling.
  /// Acknowledgement occurs after every relevant shard has been flushed.
  Future<int> retainModels(List rows,bool Function() current) async {
    final byPath=<String,List<Map<String,dynamic>>>{};
    for(final value in rows) {
      if(value is! Map || !eligible(value)) continue;
      final record=_record(value);
      final file=_ledgerFile(record['accountScope'] as String,record['conversationId'] as String,record['id'] as String);
      byPath.putIfAbsent(file.path,()=>[]).add(record);
    }
    var saved=0;
    for(final entry in byPath.entries) {
      if(!current()) throw StateError('Document changed');
      final file=File(entry.key),stored=await _read(file);
      var changed=false;
      for(final row in entry.value) {
        final key='${row['id']}:${row['createdAt']}';
        final old=stored[key];
        if(old!=null && (old is! Map || !_exact(old,row['accountScope'] as String,row['conversationId'] as String,row['id'] as String,row['createdAt'] as int))) {
          throw const FormatException('Evidence identity conflict');
        }
        final next=mergeModel(old==null?{}:Map<String,dynamic>.from(old),row);
        if(!AndroidLocalFeatureStorage.same(old,next)) { stored[key]=next;changed=true; }
      }
      if(changed) await _write(file,stored,current);
      saved+=entry.value.length;
    }
    if(!current()) throw StateError('Document changed');
    return saved;
  }
  Future<Map<String,dynamic>> lookup(Map<String,dynamic> request,bool Function() current) async {
    final account=request['accountScope'],conversation=normalizedId(request['conversationId']),refs=request['refs'];
    if(!scope(account) || refs is! List || refs.length>200) return failure('invalid-reference');
    final loaded=<String,Map<String,dynamic>>{},result=<Map<String,dynamic>>[],seen=<String>{};
    for(final ref in refs) {
      if(!current()) return failure('document-changed');
      if(ref is! Map || !id(ref['id']) || timestamp(ref['createdAt'])==null) return failure('invalid-reference');
      final mid=normalizedId(ref['id']),at=timestamp(ref['createdAt'])!,key='$mid:$at';
      if(!seen.add(key)) continue;
      final file=_ledgerFile(account as String,conversation,mid);
      final stored=loaded[file.path]??=await _read(file);
      final row=stored[key];
      if(row==null) continue;
      if(row is! Map || !_exact(row,account,conversation,mid,at)) return failure('identity-conflict');
      // Internal conflict alternatives never leave the native store.
      result.add(_record(row));
    }
    return current()?{'ok':true,'rows':result}:failure('document-changed');
  }

  Future<Map<String,dynamic>> compareMemory(String account,String conversation,
      Map<String,String> fingerprints,bool Function() current) async {
    if(!scope(account)||!id(conversation)||fingerprints.length>500||
        fingerprints.entries.any((e)=>!scope(e.key)||!scope(e.value))) {
      return failure('invalid-memory-baseline');
    }
    if(!current()) return failure('document-changed');
    final file=File('${root.path}/memory/$account/$conversation.json');
    final existed=await file.exists(),prior=await _read(file);
    if(prior.length>500||prior.entries.any((e)=>!scope(e.key)||!scope(e.value))) {
      return failure('invalid-memory-baseline');
    }
    final added=existed?fingerprints.keys.where((k)=>!prior.containsKey(k)).length:0;
    final removed=existed?prior.keys.where((k)=>!fingerprints.containsKey(k)).length:0;
    final updated=existed?fingerprints.entries.where((e)=>prior.containsKey(e.key)&&prior[e.key]!=e.value).length:0;
    if(!existed||added+removed+updated>0) await _write(file,fingerprints,current);
    return current()?{'ok':true,'baseline':!existed,'changed':existed&&added+removed+updated>0,
      'added':added,'removed':removed,'updated':updated}:failure('document-changed');
  }

  // Each scan has 16 independently committed shards. No repeated whole-library
  // Favorite History writes. An interrupted multi-shard append remains readable.
  static final _journalName=RegExp(r'^([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})-([0-9a-f])\.json$');
  File _journalFile(String account,String scan,String prefix) => File('${_journalDir(account).path}/$scan-$prefix.json');
  Future<List<File>> _journalFiles(String account) async {
    final dir=_journalDir(account);
    if(!await dir.exists()) return [];
    final files=<File>[];
    await for(final file in dir.list(followLinks:false)) {
      if(file is File && _journalName.hasMatch(file.uri.pathSegments.last)) files.add(file);
    }
    files.sort((a,b)=>a.path.compareTo(b.path));
    return files;
  }
  static Map<String,dynamic> _journalRow(Map raw,int now) {
    final mid=normalizedId(raw['id']),at=timestamp(raw['observationAt']);
    if(at==null || at>now+60000) throw const FormatException('Invalid observation time');
    final tags=raw['tags'];
    return {'id':mid,'name':clip(raw['name'],240),'creator':clip(raw['creator'],240),
      'description':clip(raw['description'],2000),'image':clip(raw['image'],2000),
      'tags':tags is List?tags.whereType<String>().where((v)=>v.length<=120).toSet().take(45).toList():<String>[],
      'chatUrl':'https://spicychat.ai/chat/$mid','profileUrl':'https://spicychat.ai/chatbot/$mid',
      'cardMetaCaptured':true,'observationAt':at};
  }
  Future<int> _journalCount(String account,bool Function() current) async {
    var count=0;
    for(final file in await _journalFiles(account)) {
      if(!current()) throw StateError('Document changed');
      count+=(await _read(file)).length;
      if(count>_journalCap) throw const FormatException('Journal exceeds capacity');
    }
    return count;
  }
  Future<Map<String,dynamic>> journal(Map<String,dynamic> request,bool Function() current,
      {Map<String,dynamic>? history}) async {
    final account=request['scope'];
    if(!scope(account)) return failure('invalid-scope');
    final scoped=account as String,action=request['action'];
    if(!current()) return failure('document-changed');
    if(action=='ready') {
      final count=await _journalCount(scoped,current);_counts[scoped]=count;while(_counts.length>8){_counts.remove(_counts.keys.first);}return {'ok':true,'count':count};
    }
    if(action=='append') {
      final scan=normalizedId(request['scan']),raw=request['rows'];
      if(raw is! List || raw.isEmpty || raw.length>300 || jsonEncode(raw).length>2500000) return failure('invalid-batch');
      final grouped=<String,Map<String,dynamic>>{};
      final now=DateTime.now().millisecondsSinceEpoch;
      for(final value in raw) {
        if(value is! Map) return failure('invalid-batch');
        final row=_journalRow(value,now),mid=row['id'] as String;
        final group=grouped.putIfAbsent(mid.substring(0,1),()=>{});
        final previous=group[mid];
        if(previous==null || (previous['observationAt'] as int)<(row['observationAt'] as int)) group[mid]=row;
      }
      // Conservative capacity check. Existing observations are never evicted.
      final oldCount=_counts.remove(scoped)??(await _journalCount(scoped,current));
      if(oldCount+raw.length>_journalCap) return failure('journal-full');
      var newCount=oldCount;
      for(final entry in grouped.entries) {
        final file=_journalFile(scoped,scan,entry.key),stored=await _read(file);
        var changed=false;
        for(final row in entry.value.entries) {
          final previous=stored[row.key];
          if(previous!=null && (previous is! Map || previous['id']!=row.key || timestamp(previous['observationAt'])==null)) return failure('invalid-saved-row');
          if(previous==null || timestamp(previous['observationAt'])!<timestamp((row.value as Map)['observationAt'])!) { if(previous==null)newCount++;stored[row.key]=row.value;changed=true; }
        }
        if(changed) await _write(file,stored,current);
      }
      _counts[scoped]=newCount;
      return current()?{'ok':true,'count':raw.length}:failure('document-changed');
    }
    if(action=='read') {
      final after=request['after'];
      String? afterScan,afterId;
      if(after!=null) {
        if(after is! List || after.length!=2 || after.any((v)=>!id(v))) return failure('invalid-cursor');
        afterScan=normalizedId(after[0]);afterId=normalizedId(after[1]);
      }
      final rows=<Map<String,dynamic>>[];
      for(final file in await _journalFiles(scoped)) {
        if(!current()) return failure('document-changed');
        final match=_journalName.firstMatch(file.uri.pathSegments.last)!,scan=match.group(1)!,prefix=match.group(2)!;
        if(afterScan!=null && (scan.compareTo(afterScan)<0 || (scan==afterScan && prefix.compareTo(afterId!.substring(0,1))<0))) continue;
        final stored=await _read(file),ids=stored.keys.toList()..sort();
        for(final mid in ids) {
          if(afterScan==scan && afterId!=null && mid.compareTo(afterId)<=0) continue;
          final row=stored[mid];
          if(!id(mid)||row is! Map||row['id']!=mid||timestamp(row['observationAt'])==null) return failure('invalid-saved-row');
          rows.add({'scan':scan,'meta':row});
          if(rows.length==501) break;
        }
        if(rows.length==501) break;
      }
      final page=rows.take(500).toList();
      final next=rows.length>500?[page.last['scan'],(page.last['meta'] as Map)['id']]:null;
      return current()?{'ok':true,'rows':page,'next':next}:failure('document-changed');
    }
    if(action=='clear') {
      _counts.remove(scoped);
      final scan=normalizedId(request['scan']);
      // Native verification against the committed History before deleting any
      // checkpoint, even when a different WebView bypasses a browser lock.
      final ids=history?['ids'],meta=history?['meta'];
      if(ids is! List || meta is! Map) return failure('history-unverified');
      final known=ids.whereType<String>().toSet();
      final files=(await _journalFiles(scoped)).where((file)=>file.uri.pathSegments.last.startsWith('$scan-')).toList();
      for(final file in files) {
        final stored=await _read(file);
        for(final entry in stored.entries) {
          final row=entry.value,existing=meta[entry.key];
          if(row is! Map || existing is! Map || !known.contains(entry.key) ||
              timestamp(row['observationAt'])==null ||
              ((timestamp(existing['lastConfirmedFavoriteAt'])??0)<timestamp(row['observationAt'])! &&
               (timestamp(existing['removedAt'])??0)<timestamp(row['observationAt'])! &&
               !(existing['cardMetaCaptured']==true && ['name','creator','description','image','tags'].every((key)=>AndroidLocalFeatureStorage.same(existing[key],row[key]))))) {
            return failure('history-unverified');
          }
        }
      }
      if(!current()) return failure('document-changed');
      for(final file in files) { if(!current()) return failure('document-changed');await file.delete(); }
      return {'ok':true};
    }
    return failure('invalid-operation');
  }
}
