import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/android_native_evidence.dart';
import 'package:spicychat_qol_app/services/android_native_readers.dart';

void main() {
  final account=List.filled(64,'a').join(),other=List.filled(64,'b').join();
  const conv='abcdef12-1234-1234-1234-123456789abc';
  const mid='12345678-1234-1234-1234-123456789abc';
  const scan='98765432-1234-1234-1234-123456789abc';
  const at=1796688000000;
  final now=DateTime.now().millisecondsSinceEpoch;
  final observation=now-1000;
  bool current()=>true;
  Map<String,dynamic> record({String? scope,String? model,int time=at})=>{
    'id':mid,'conversationId':conv,'createdAt':time,'accountScope':scope??account,
    'role':'bot','actualModel':model??'Engine A','requestedModel':'Requested A','modelResponseObserved':true};
  Map<String,dynamic> lookup(String scope,{int time=at})=>{'accountScope':scope,'conversationId':conv,'refs':[{'id':mid,'createdAt':time}]};
  late Directory root;
  late AndroidNativeEvidence store;
  setUp(() async {root=await Directory.systemTemp.createTemp('native-evidence-fixture-');store=AndroidNativeEvidence(root);});
  tearDown(() async {await root.delete(recursive:true);});
  test('ledger persists across restart and separates scope, time, labels and conflicts',() async {
    expect(await store.retainModels([record()],current),1);
    expect(await store.retainModels([record(model:'Engine B')],current),1);
    expect(await store.retainModels([record(scope:other,model:'Engine C')],current),1);
    expect(await store.retainModels([record(time:at+1,model:'Engine D')],current),1);
    store=AndroidNativeEvidence(root);
    final r=await store.lookup(lookup(account),current),row=(r['rows'] as List).single as Map;
    expect(row['actualModel'],'Engine A');expect(row['requestedModel'],'Requested A');expect(row['conflictingModel'],true);
    expect(row.containsKey('alternatives'),false);
    expect(((await store.lookup(lookup(other),current))['rows'] as List).single['actualModel'],'Engine C');
    expect(((await store.lookup(lookup(account,time:at+1),current))['rows'] as List).single['actualModel'],'Engine D');
    expect((await store.lookup(lookup(account,time:at+2),current))['rows'],isEmpty);
  });
  test('ledger rejects unscoped, user, guessed and invalid rows; canceled lookup returns no data',() async {
    expect(await store.retainModels([{...record(),'accountScope':null},{...record(),'role':'user'},
      {...record(),'modelResponseObserved':false},{...record(),'createdAt':0}],current),0);
    expect((await store.lookup(lookup(account),current))['rows'],isEmpty);
    expect((await store.lookup(lookup(account),()=>false))['ok'],false);
    expect((await store.lookup({...lookup(account),'refs':[{'id':'invalid','createdAt':at}]},current))['ok'],false);
  });
  test('scoped ledger receipts require every requested row and survive retry',() async {
    final denied=await store.retainScopedModels([record()],null,conv,current,admission:'scope-timeout');
    expect(denied['ledgerStatus'],'scope-timeout');
    expect(denied['ledgerAck'],{'schemaVersion':1,'requested':1,'committed':0,'complete':false});
    final mismatch=await store.retainScopedModels([record(),record(scope:other)],account,conv,current);
    expect(mismatch['ledgerStatus'],'scope-mismatch');
    expect((mismatch['ledgerAck'] as Map)['requested'],2);
    expect((await store.lookup(lookup(account),current))['rows'],isEmpty);
    final malformed=await store.retainScopedModels([{...record(),'actualModel':'!','requestedModel':'!'}],account,conv,current);
    expect(malformed['ledgerStatus'],'invalid-evidence');
    final canceled=await store.retainScopedModels([record()],account,conv,()=>false);
    expect(canceled['ledgerStatus'],'document-changed');
    final complete=await store.retainScopedModels([record()],account,conv,current);
    expect(complete['ledgerAck'],{'schemaVersion':1,'requested':1,'committed':1,'complete':true});
    store=AndroidNativeEvidence(root);
    expect((await store.lookup(lookup(account),current))['rows'],hasLength(1));
    expect((await store.retainScopedModels([record()],account,conv,current))['ledgerAck'],complete['ledgerAck']);
  });
  test('scoped ledger failure retains prior bytes and never confirms cache-only success',() async {
    await store.retainModels([record()],current);
    final file=File('${root.path}/model/$account/$conv/12.json');
    await file.writeAsString('{broken');
    final failed=await store.retainScopedModels([record()],account,conv,current);
    expect(failed['ledgerStatus'],'ledger-unavailable');
    expect(failed['ledgerError'],true);
    expect((failed['ledgerAck'] as Map)['complete'],false);
    expect(await file.readAsString(),'{broken');
  });
  test('corrupted ledger is not silently replaced',() async {
    await store.retainModels([record()],current);
    final file=File('${root.path}/model/$account/$conv/12.json');
    await file.writeAsString('{broken');
    await expectLater(store.retainModels([record(model:'Engine B')],current),throwsFormatException);
    expect(await file.readAsString(),'{broken');
  });
  Map<String,dynamic> j(String action,{String? scope,Map<String,dynamic> extra=const {}})=>{'scope':scope??account,'action':action,...extra};
  Map<String,dynamic> favorite(String id,int time)=>{'id':id,'name':'Bot','tags':['Tag'],'observationAt':time};
  test('journal persists, scopes and clears only verified committed history',() async {
    final rows=[favorite(mid,observation)];
    expect((await store.journal(j('append',extra:{'scan':scan,'rows':rows}),current))['count'],1);
    store=AndroidNativeEvidence(root);
    expect((await store.journal(j('ready'),current))['count'],1);
    expect((await store.journal(j('ready',scope:other),current))['count'],0);
    final result=await store.journal(j('read'),current);
    expect((result['rows'] as List).single['meta']['id'],mid);
    expect((await store.journal(j('clear',extra:{'scan':scan}),current,history:{'ids':[],'meta':{}}))['ok'],false);
    expect((await store.journal(j('ready'),current))['count'],1);
    expect((await store.journal(j('clear',extra:{'scan':scan}),current,history:{'ids':[mid],'meta':{mid:{'lastConfirmedFavoriteAt':observation}}}))['ok'],true);
    expect((await store.journal(j('ready'),current))['count'],0);
  });
  test('journal pagination is exclusive, deterministic, and preserves historical rows',() async {
    String makeId(int n)=>'${n.toRadixString(16).padLeft(8,'0')}-1234-1234-1234-123456789abc';
    for(var offset=0;offset<610;offset+=200) {
      final end=offset+200>610?610:offset+200;
      final rows=[for(var i=offset;i<end;i++)favorite(makeId(i),observation)];
      expect((await store.journal(j('append',extra:{'scan':scan,'rows':rows}),current))['ok'],true);
    }
    final first=await store.journal(j('read'),current);
    expect((first['rows'] as List).length,500);expect(first['next'],isNotNull);
    final second=await store.journal(j('read',extra:{'after':first['next']}),current);
    expect((second['rows'] as List).length,110);expect(second['next'],isNull);
    await expectLater(store.journal(j('append',extra:{'scan':scan,'rows':[favorite(mid,now+999999999999)]}),current),throwsFormatException);
  });
  test('memory reader completes only on verified short page, estimates text without returning content',() async {
    final r=await AndroidNativeReaders.readMemoryPages(conv,(_) async=>{'ok':true,'items':[{'id':'$conv.$mid','content':'Four words in text'}]},current);
    expect(r['ok'],true);expect(r['count'],1);expect(r['paginationComplete'],true);expect(r['savedTokenEstimate'],greaterThan(0));
    expect(r.containsKey('items'),false);expect(jsonEncode(r).contains('Four words'),false);
    final partial=await AndroidNativeReaders.readMemoryPages(conv,(_) async=>{'ok':true,'items':[{'id':'$conv.$mid','content':'abc'}],'more':true},current);
    expect(partial['ok'],false);expect(partial['observedCount'],1);expect(partial['paginationComplete'],false);
  });
  test('memory pagination rejects duplicates, wrong conversation and cancellation',() async {
    final row={'id':'$conv.$mid','text':'abc'};
    for(final items in [[row,row],[{'id':'$mid.$mid','text':'abc'}]]) {
      final r=await AndroidNativeReaders.readMemoryPages(conv,(_) async=>{'ok':true,'items':items},current);
      expect(r['ok'],false);expect(r['paginationComplete'],false);
    }
    expect((await AndroidNativeReaders.readMemoryPages(conv,(_) async=>{'ok':true,'items':[]},()=>false))['ok'],false);
  });
  test('memory full page cursor, partial network failure and empty completion',() async {
    String makeId(int n)=>'${n.toRadixString(16).padLeft(8,'0')}-1234-1234-1234-123456789abc';
    final rows=[for(var i=0;i<50;i++){'id':'$conv.${makeId(i)}','text':'abc'}];
    final cursors=<String>[];
    final complete=await AndroidNativeReaders.readMemoryPages(conv,(cursor)async{cursors.add(cursor);return {'ok':true,'items':cursor.isEmpty?rows:[]};},current,pause:()async{});
    expect(cursors,['','$conv.${makeId(49)}']);expect(complete['count'],50);
    final partial=await AndroidNativeReaders.readMemoryPages(conv,(cursor)async{if(cursor.isNotEmpty)throw StateError('fixture');return {'ok':true,'items':rows};},current,pause:()async{});
    expect(partial['ok'],false);expect(partial['observedCount'],50);
    expect((await AndroidNativeReaders.readMemoryPages(conv,(_)async=>{'ok':true,'items':[]},current))['count'],0);
  });
  test('public-index responses are exact and incomplete data fails without inferring deletion',() {
    final allowed={mid,conv};
    final hit={'document':{'character_id':mid,'name':'Name','title':'Title','tags':['Tag']}};
    final r=AndroidNativeReaders.normalizeFavoriteResult({'results':[{'found':1,'hits':[hit]}]},allowed);
    expect(r['ok'],true);expect((r['bots'] as List).single['title'],'Title');
    expect(AndroidNativeReaders.normalizeFavoriteResult({'results':[{'found':2,'hits':[hit]}]},allowed)['ok'],false);
    expect(AndroidNativeReaders.normalizeFavoriteResult({'results':[{'found':1,'hits':[hit]}]},{conv})['ok'],false);
    expect(AndroidNativeReaders.normalizeFavoriteResult({'results':[{'found':0,'hits':[]}]},allowed)['bots'],isEmpty);
  });
  test('exact cache migration excludes unscoped and mismatched records',() async {
    final cache=<String,dynamic>{mid:record()};
    final candidates=AndroidNativeEvidence.cacheCandidates(cache,lookup(account));
    expect(candidates.length,1);
    expect(AndroidNativeEvidence.cacheCandidates(cache,lookup(other)),isEmpty);
    expect(AndroidNativeEvidence.cacheCandidates(cache,lookup(account,time:at+1)),isEmpty);
    expect(AndroidNativeEvidence.cacheCandidates({mid:{...record(),'accountScope':null}},lookup(account)),isEmpty);
    expect(await store.retainModels(candidates,current),1);
    expect((await store.lookup(lookup(account),current))['rows'],hasLength(1));
  });
  test('model settings retain prior values and mark conflicts',() async {
    await store.retainModels([{...record(),'settings':{'temperature':0.5,'topP':0.9}}],current);
    await store.retainModels([{...record(),'settings':{'temperature':0.8,'maxTokens':120}}],current);
    final row=((await store.lookup(lookup(account),current))['rows'] as List).single as Map;
    expect(row['settings'],{'temperature':0.5,'topP':0.9,'maxTokens':120});
    expect(row['conflictingSettings'],true);
    expect(row['settingsEvidence'],'retained-record-settings');
  });
  test('memory comparison persists hashes and distinguishes additions, changes, removals',() async {
    final a=List.filled(64,'1').join(),b=List.filled(64,'2').join(),c=List.filled(64,'3').join();
    final first=await store.compareMemory(account,conv,{a:a,b:b},current);
    expect(first['baseline'],true);expect(first['removed'],0);
    store=AndroidNativeEvidence(root);
    final same=await store.compareMemory(account,conv,{a:a,b:b},current);
    expect(same['changed'],false);
    final changed=await store.compareMemory(account,conv,{a:c,c:c},current);
    expect(changed['added'],1);expect(changed['removed'],1);expect(changed['updated'],1);
    expect((await store.compareMemory(other,conv,{a:a},current))['baseline'],true);
    expect((await store.compareMemory(account,conv,{},()=>false))['ok'],false);
    expect((await store.compareMemory(account,conv,{a:c,c:c},current))['changed'],false);
  });
  test('only complete pages call comparison; no raw text or ID returned',() async {
    var compared=0;
    Future<Map<String,dynamic>> compare(List<Map<String,dynamic>> rows) async {
      compared++;
      final hashed=AndroidNativeReaders.memoryFingerprints(account,rows)!;
      return store.compareMemory(account,conv,hashed,current);
    }
    final item={'id':'$conv.$mid','text':'Maybe this is a secret memory.'};
    final partial=await AndroidNativeReaders.readMemoryPages(conv,(_) async=>{'ok':true,'items':[item],'more':true},current,compare:compare);
    expect(partial['ok'],false);expect(compared,0);
    final complete=await AndroidNativeReaders.readMemoryPages(conv,(_) async=>{'ok':true,'items':[item]},current,compare:compare);
    expect(compared,1);expect(complete['baseline'],true);
    expect(jsonEncode(complete).contains('secret'),false);
    expect(await File('${root.path}/memory/$account/$conv.json').readAsString(),isNot(contains('secret')));
    expect(AndroidNativeReaders.memoryQuality([item])['uncertain'],1);
  });
  test('bearer scope is issuer-and-subject scoped and expired tokens are rejected',() {
    String token(String issuer,String subject,int expires)=>'a.${base64Url.encode(utf8.encode(jsonEncode({'iss':issuer,'sub':subject,'exp':expires}))).replaceAll('=','')}.b';
    final future=now~/1000+600;
    final first=AndroidNativeReaders.bearerScope(token('issuer','person',future),now);
    expect(first,hasLength(64));
    expect(AndroidNativeReaders.bearerScope(token('another','person',future),now),isNot(first));
    expect(AndroidNativeReaders.bearerScope(token('issuer','person',now~/1000),now),isNull);
  });

  test('Persona avatar fallback allows only exact reviewed routes, hosts, paths and image signatures',() {
    expect(AndroidNativeReaders.personaRoute(Uri.parse('https://spicychat.ai/personas/edit/$mid')),true);
    expect(AndroidNativeReaders.personaRoute(Uri.parse('https://spicychat.ai/personas/edit/$mid?dsPersonaRefresh=1')),false);
    expect(AndroidNativeReaders.personaAvatarUri('https://cdn.nd-api.com/avatars/example.png?class=avatar256x256'),isNotNull);
    for(final url in ['http://cdn.nd-api.com/avatars/example.png','https://evil.test/avatars/example.png','https://cdn.nd-api.com:8443/avatars/example.png','https://cdn.nd-api.com/avatars/../example.png','https://cdn.nd-api.com/avatars/example.svg','https://cdn.nd-api.com/avatars/example.png?token=x','https://cdn.nd-api.com/avatars/example.png#x']) {
      expect(AndroidNativeReaders.personaAvatarUri(url),isNull);
    }
    expect(AndroidNativeReaders.personaAvatarMagic('image/png',[137,80,78,71,13,10,26,10]),true);
    expect(AndroidNativeReaders.personaAvatarMagic('image/png',[255,216,255,0]),false);
    expect(AndroidNativeReaders.personaAvatarMagic('image/svg+xml',[137,80,78,71,13,10,26,10]),false);
  });

}
