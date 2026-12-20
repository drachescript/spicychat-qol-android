import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spicychat_qol_app/services/android_tabs_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const home = 'https://spicychat.ai/';
  const a = 'https://spicychat.ai/chat/bot/conversation-a';
  const b = 'https://spicychat.ai/chat/bot/conversation-b';
  const temporary = 'https://spicychat.ai/chat/bot';
  test('trusted chat identity and directed temporary resolution', () {
    expect(AndroidTabsService.isChatUrl('https://www.spicychat.ai/en/chat/bot/conversation-a'), isTrue);
    expect(AndroidTabsService.isChatUrl('http://spicychat.ai/chat/bot'), isFalse);
    expect(AndroidTabsService.isChatUrl('https://spicychat.ai.evil.test/chat/bot'), isFalse);
    expect(AndroidTabsService.isChatUrl('https://user@spicychat.ai/chat/bot'), isFalse);
    expect(AndroidTabsService.isChatUrl('https://spicychat.ai:8443/chat/bot'), isFalse);
    expect(AndroidTabsService.matchesTargetRoute(a, b), isFalse);
    expect(AndroidTabsService.matchesTargetRoute(temporary, a), isTrue);
    expect(AndroidTabsService.matchesTargetRoute(a, temporary), isFalse);
    expect(AndroidTabsService.matchesTargetRoute(a, '$a?x=1'), isTrue);
  });
  test('new and cloned chats keep separate saved identities and reject stale callbacks', () async {
    SharedPreferences.setMockInitialValues({'android.chatTabs.enabled':true});
    final service = AndroidTabsService();
    await service.init();
    service.adoptCurrentPage(url:a,scrollY:12,title:'Original');
    final oldId=service.activeTabId;
    service.handleRouteChange(previousUrl:a,newUrl:temporary,previousScrollY:12);
    service.handleRouteChange(previousUrl:temporary,newUrl:b,previousScrollY:0);
    final cloneId=service.activeTabId;
    expect(cloneId,isNot(oldId));
    expect(service.tabById(oldId)?.url,a);
    expect(service.tabById(cloneId)?.url,b);
    await service.updateActiveState(url:a,scrollY:999,title:'Stale',expectedTabId:cloneId);
    expect(service.tabById(cloneId)?.url,b);
    service.handleRouteChange(previousUrl:b,newUrl:temporary,previousScrollY:0);
    service.handleRouteChange(previousUrl:temporary,newUrl:a,previousScrollY:0);
    expect(service.activeTabId,oldId);
    expect(service.chatTabCount,2);
    expect(AndroidTabsService.sameChat(temporary,a),isFalse);
    service.dispose();
  });
  test('legacy migration, stale title guard, atomic restore and opt-out', () async {
    SharedPreferences.setMockInitialValues({
      'android.chatTabs.enabled': true,
      'android.chatTabs.restoreAfterRestart': true,
      'android.chatTabs.savedTabs': jsonEncode([
        {'id':'home','url':home,'title':'Home','isHome':true,'scrollY':0},
        {'id':'a','url':a,'title':'A','scrollY':10},
        {'id':'b','url':b,'title':'B','scrollY':20},
      ]),
      'android.chatTabs.activeTabId':'a',
    });
    final service = AndroidTabsService();
    await service.init();
    expect(service.activeTabId, 'a');
    service.activateTab('b');
    await service.updateActiveState(url: a, scrollY: 999, title: 'wrong', expectedTabId: 'a');
    expect(service.tabById('b')!.title, 'B');
    expect(service.tabById('b')!.url, b);
    await service.updateActiveState(url: b, scrollY: 45, expectedTabId: 'b');
    final reopened = AndroidTabsService();
    await reopened.init();
    expect(reopened.activeTabId, 'b');
    expect(reopened.previousTab?.id, 'a');
    expect(reopened.activeTab?.scrollY, 45);
    reopened.activateTab('a');
    await reopened.setRestoreAfterRestart(false);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('android.chatTabs.stateV2'), isNull);
    expect(prefs.getString('android.chatTabs.savedTabs'), isNull);
    expect(prefs.getString('android.chatTabs.activeTabId'), isNull);
    final fresh = AndroidTabsService();
    await fresh.init();
    expect(fresh.chatTabCount, 0);
    service.dispose(); reopened.dispose(); fresh.dispose();
  });
  test('restart preserves selected tab when applying saved limit', () async {
    final rows = List.generate(4, (i) => {
      'id':'tab-$i','url':'https://spicychat.ai/chat/bot/conv-$i',
      'title':'Tab $i','scrollY':0,'lastUsedAtMs':i,
    });
    SharedPreferences.setMockInitialValues({
      'android.chatTabs.enabled':true, 'android.chatTabs.maxChatTabs':3,
      'android.chatTabs.stateV2':jsonEncode({'tabs':rows,'activeTabId':'tab-0'}),
    });
    final service = AndroidTabsService();
    await service.init();
    expect(service.activeTabId,'tab-0');
    expect(service.chatTabCount,3);
    expect(service.tabById('tab-0'),isNotNull);
    service.dispose();
  });
}
