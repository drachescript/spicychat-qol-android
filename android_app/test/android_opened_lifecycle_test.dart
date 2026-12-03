import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/android_opened_lifecycle.dart';
import 'package:spicychat_qol_app/services/android_live_tab_policy.dart';

void main() {
  const a = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  const b = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
  const c = 'cccccccc-cccc-cccc-cccc-cccccccccccc';
  const chat = 'https://spicychat.ai/chat/$a/$c';
  const list = 'https://spicychat.ai/chats';
  Map<String,dynamic> settings() => {'settings':{'enabled':true,'trackOpenedChats':true}};
  Map<String,dynamic> row(String id, String evidence, [Map<String,dynamic>? meta]) =>
      {'id':id,'evidence':evidence,'meta': ?meta};
  test('temporary membership deduplicates native routes; closing last tab removes it', () {
    expect(AndroidOpenedLifecycle.membership([chat,'https://spicychat.ai/chat/$a',
      'https://www.spicychat.ai/en/chat/$b', 'https://example.com/chat/$c',
      'https://spicychat.ai/chat/$c?dsQol=1','https://spicychat.ai/chat/$c/invalid',
      'https://user@spicychat.ai/chat/$c','https://spicychat.ai:444/chat/$c']), [a,b]);
    expect(AndroidOpenedLifecycle.membership(['https://spicychat.ai/chat/$a']), [a]);
    expect(AndroidOpenedLifecycle.membership([list]), isEmpty);
  });
  test('native scope allows observed evidence but not arbitrary background/manual writes', () {
    final uri=Uri.parse(chat);
    bool allows(String id,String evidence,{bool fg=true}) =>
        AndroidOpenedLifecycle.permitsRows([row(id,evidence)],uri,foreground:fg);
    expect(allows(a,'user-message',fg:false), isTrue);
    expect(allows(a,'greeting-save',fg:false), isTrue);
    expect(allows(b,'history'), isFalse);
    expect(allows(a,'manual',fg:false), isFalse);
    expect(allows(a,'history'), isTrue);
    expect(allows(a,'stats'), isFalse);
    expect(AndroidOpenedLifecycle.permitsRows([row(b,'history')],Uri.parse(list),foreground:true),isTrue);
    expect(AndroidOpenedLifecycle.permitsRows([row(b,'history')],Uri.parse(list),foreground:false),isFalse);
    expect(AndroidOpenedLifecycle.permitsRows([row(b,'manual')],Uri.parse(list),foreground:true),isFalse);
    expect(AndroidLiveTabPolicy.allowsBackgroundRuntime('DSQ_OPENED_PROMOTE',null),isTrue);
    expect(AndroidLiveTabPolicy.allowsBackgroundRuntime('DSQ_OPENED_TEMP_REFRESH',null),isFalse);
  });
  test('greeting evidence does not invent a user message; confirmed evidence preserves first metadata', () {
    final first=AndroidOpenedLifecycle.promote(settings(),[row(a,'greeting-save',{'name':'Original','userMessageCount':5})],100);
    final meta=first['openedChatMeta'] as Map;
    expect(first['openedChats'],[a]);
    expect(meta[a]['hasConfirmedGreetingSave'],isTrue);
    expect(meta[a]['hasConfirmedUserMessage'],isNull);
    expect(meta[a]['userMessageCount'],isNull);
    final raw={...settings(),'openedChats':first['openedChats'],'openedChatMeta':meta};
    final next=AndroidOpenedLifecycle.promote(raw,[row(a,'history',{'name':'Changed','userMessageCount':2})],200);
    final updated=(next['openedChatMeta'] as Map)[a] as Map;
    expect(next['added'],0);
    expect(updated['openedConfirmedAt'],100);
    expect(updated['openedEvidence'],'greeting-save');
    expect(updated['name'],'Original');
    expect(updated['hasConfirmedUserMessage'],isTrue);
    expect(updated['userMessageCount'],2);
    final again=AndroidOpenedLifecycle.promote({...raw,'openedChatMeta':next['openedChatMeta']},[row(a,'history')],300);
    expect(again['updated'],0);
    expect(again.containsKey('openedChats'),isFalse);
    expect(again.containsKey('openedChatMeta'),isFalse);
  });
  test('block and ignore priority, disabled setting, malformed source all fail safely', () {
    final excluded=AndroidOpenedLifecycle.promote({...settings(),'blockedBots':{'ids':[a]},'botStatusIgnoredIdsV1':[b]},
      [row(a,'history'),row(b,'manual'),row(c,'history')],100);
    expect(excluded['accepted'],[c]);
    expect(excluded['openedChats'],[c]);
    expect(AndroidOpenedLifecycle.promote({...settings(),'dsSettingV1:trackOpenedChats':false},[row(a,'history')],100)['ok'],isFalse);
    expect(()=>AndroidOpenedLifecycle.promote({...settings(),'openedChats':{}},[row(a,'history')],100),throwsFormatException);
    expect(()=>AndroidOpenedLifecycle.promote({...settings(),'openedChatMeta':[]},[row(a,'history')],100),throwsFormatException);
  });
}
