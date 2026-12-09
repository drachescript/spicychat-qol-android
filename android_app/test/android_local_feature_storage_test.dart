import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/android_local_feature_storage.dart';

void main() {
  const bot = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  const conv = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
  const other = 'cccccccc-cccc-cccc-cccc-cccccccccccc';
  const msg = 'dddddddd-dddd-dddd-dddd-dddddddddddd';
  final uri = Uri.parse('https://spicychat.ai/de-CH/chat/$bot/$conv');
  Map<String,dynamic> row({String model='', int at=100, String conversation=conv}) =>
      {'id':msg,'conversationId':conversation,'createdAt':at,'role':'bot','actualModel':model};
  Map<String,dynamic> metadata(List rows) => {'type':AndroidLocalFeatureStorage.metadataType,'rows':rows};
  Map<String,dynamic> run(Map<String,dynamic> req, Map<String,dynamic> raw) =>
      androidLocalFeatureWorker({'request':req,'raw':raw,'now':200});
  test('metadata retains exact model evidence, refuses stale and cross-conversation rows', () {
    final first = run(metadata([row(model:'Model A')]),{});
    final raw = {'messageGenerationMetadata':first['encoded']};
    expect(first['accepted'],1);
    expect(run(metadata([row(at:99),row(conversation:other)]),raw)['accepted'],0);
    final merged = run(metadata([row(model:'Model B')]),raw);
    final record = (jsonDecode(merged['encoded'] as String) as Map)[msg] as Map;
    expect(record['actualModel'],'Model A');
    expect(record['conflictingModel'],isTrue);
    expect(run(metadata([row()]),{'messageGenerationMetadata':merged['encoded']})['accepted'],0);
    expect(run(metadata([row()]),{'dsSettingV1:enabled':false})['ok'],isFalse);
  });
  test('scoped cache retains account identity and rejects cross-account or unscoped replacement', () {
    final account = List.filled(64, 'a').join();
    final otherAccount = List.filled(64, 'b').join();
    final first = run(metadata([{...row(model:'Model A'), 'accountScope':account}]),{});
    final raw = {'messageGenerationMetadata':first['encoded']};
    expect((jsonDecode(first['encoded'] as String) as Map)[msg]['accountScope'],account);
    for (final invalid in [row(model:'Model B'), {...row(model:'Model B'),'accountScope':otherAccount}, {...row(model:'Model A'),'accountScope':'bad'}]) {
      final result=run(metadata([invalid]),raw);
      expect(result['accepted'],0);
      expect(result['retained'],0);
      expect(result.containsKey('encoded'),isFalse);
    }
    final same=run(metadata([{...row(model:'Model A'),'accountScope':account}]),raw);
    expect(same['retained'],1);
    expect(same['ledgerSaved'],0);
    final legacy=run(metadata([row(model:'Model A')]),{});
    final mismatched=run(metadata([{...row(model:'Model B'),'accountScope':account}]),{'messageGenerationMetadata':legacy['encoded']});
    expect(mismatched['retained'],0);
    expect(mismatched.containsKey('encoded'),isFalse);
  });
  test('metadata below caps skips persistence on unchanged input', () {
    final first = run(metadata([row(model:'Model A')]),{});
    final unchanged = run(metadata([row(model:'Model A')]),{'messageGenerationMetadata':first['encoded']});
    expect(unchanged['accepted'],0);
    expect(unchanged['evicted'],0);
    expect(unchanged['retained'],1);
    expect(unchanged.containsKey('encoded'),isFalse);
  });
  test('metadata persists required eviction even when no new row is accepted', () {
    String key(int i) => '00000000-0000-0000-0000-${i.toString().padLeft(12,'0')}';
    final records = <String,dynamic>{
      for (var i=0;i<3001;i++) key(i): {'id':key(i),'conversationId':conv,
        'role':'user','createdAt':100,'updatedAt':i+1},
      msg: {'id':msg,'conversationId':conv,'role':'bot','createdAt':100,
        'updatedAt':1,'requestedModel':'default','responseEngine':'Engine A'},
    };
    final result = AndroidLocalFeatureStorage.mergeMetadata(records,[
      {'id':key(0),'conversationId':conv,'role':'user','createdAt':99},
    ],5000);
    expect(result['accepted'],0);
    expect(result['evicted'],1);
    final retained = jsonDecode(result['encoded'] as String) as Map;
    expect(retained.length,3001);
    expect(retained.containsKey(key(0)),isFalse);
    expect(retained.containsKey(key(3000)),isTrue);
    expect(retained[msg]['requestedModel'],'default');
    expect(retained[msg]['responseEngine'],'Engine A');
    expect(retained[msg]['actualModel'],isNull);
  });
  test('metadata is scoped to same retained conversation and trusted host', () {
    expect(AndroidLocalFeatureStorage.permits(metadata([row()]),uri,foreground:false),isTrue);
    expect(AndroidLocalFeatureStorage.permits(metadata([row(conversation:other)]),uri,foreground:false),isFalse);
    expect(AndroidLocalFeatureStorage.permits(metadata([row()]),Uri.parse('https://example.com/chat/$bot/$conv'),foreground:true),isFalse);
  });
  test('folder assignment is local and validates the native card identity', () {
    final req = {'type':AndroidLocalFeatureStorage.foldersType,'conversationId':conv,'action':'assign',
      'ids':['MemoryManagerCard-$conv.$msg'],'folder':'  Plot   facts  '};
    expect(AndroidLocalFeatureStorage.permits(req,uri,foreground:true),isTrue);
    expect(AndroidLocalFeatureStorage.permits(req,uri,foreground:false),isFalse);
    final saved = run(req,{});
    expect(saved['folders'],{'MemoryManagerCard-$conv.$msg':'Plot facts'});
    expect(run({...req,'ids':['MemoryManagerCard-$other.$msg']},{})['ok'],isFalse);
    expect(run({...req,'folder':''},{'dsqNativeMemoryFoldersV1:$conv':saved['encoded']})['folders'],{});
  });
  test('Context Keeper compares snapshot and preserves other conversations', () {
    final previous = {'details':[{'text':'old'}]};
    final value = {'details':[{'text':'new'}]};
    final req = {'type':AndroidLocalFeatureStorage.keeperType,'recordChange':true,
      'patches':[{'chatId':'conversation:$conv','previous':previous,'value':value}]};
    final raw = {'contextKeeperData':jsonEncode({'conversation:$conv':previous,'conversation:$other':previous})};
    expect(AndroidLocalFeatureStorage.permits(req,uri,foreground:true),isTrue);
    expect(AndroidLocalFeatureStorage.permits(req,uri,foreground:false),isFalse);
    final saved = run(req,raw);
    expect(saved['after'],{'conversation:$conv':value,'conversation:$other':previous});
    expect(run(req,{'contextKeeperData':saved['encoded']})['code'],'conflict');
    expect(()=>run(req,{'contextKeeperData':'[]'}),throwsFormatException);
  });
}
