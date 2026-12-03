import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spicychat_qol_app/services/android_live_tab_policy.dart';
import 'package:spicychat_qol_app/services/android_tabs_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const bot = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  const conv = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
  const url = 'https://spicychat.ai/chat/$bot/$conv';
  test('exact conversation identity and fail-closed preference validation', () {
    final ids = AndroidConversationProtection.parse([conv.toUpperCase()]);
    expect(ids, {conv});
    expect(AndroidConversationProtection.matches(url, ids), isTrue);
    expect(AndroidConversationProtection.matches('https://www.spicychat.ai/de-ch/chat/$bot/$conv?x=1', ids), isTrue);
    for (final bad in ['https://example.com/chat/$bot/$conv',
      'https://evil@spicychat.ai/chat/$bot/$conv', 'http://spicychat.ai/chat/$bot/$conv',
      'https://spicychat.ai:444/chat/$bot/$conv', 'https://spicychat.ai/chat/$bot', '$url/extra']) {
      expect(AndroidConversationProtection.matches(bad, ids), isFalse);
    }
    expect(AndroidConversationProtection.parse(null), isNull);
    expect(AndroidConversationProtection.parse([conv, 'bad']), isNull);
    expect(AndroidConversationProtection.parse(List.filled(1001, conv)), isNull);
    expect(AndroidConversationProtection.matches(url, null), isTrue);
    expect(AndroidConversationProtection.matches(url, <String>{}), isFalse);
  });
  test('ordinary sleep protects conversation and work; pressure may evict', () {
    bool allowed(bool protected, bool busy, {bool emergency = false, bool lightweight = false}) =>
        AndroidConversationProtection.permitsAutomaticSleep(protected: protected, busy: busy,
            emergency: emergency, explicitLightweight: lightweight);
    expect(allowed(false, false), isTrue);
    expect(allowed(true, false), isFalse);
    expect(allowed(false, true), isFalse);
    expect(allowed(true, true, emergency: true), isTrue);
    expect(allowed(true, false, lightweight: true), isTrue);
  });
  test('saved tab budget and bulk close preserve protected conversation, manual close works', () async {
    SharedPreferences.setMockInitialValues({'android.chatTabs.enabled': true,
      'android.chatTabs.restoreAfterRestart': false});
    final tabs = AndroidTabsService(conversationProtected: (value) =>
        AndroidConversationProtection.matches(value, {conv}));
    await tabs.init();
    await tabs.setMaxChatTabs(3);
    tabs.adoptCurrentPage(url: url, scrollY: 0);
    final protectedId = tabs.activeTabId;
    for (var i = 1; i <= 4; i++) {
      final id = '00000000-0000-0000-0000-${i.toString().padLeft(12, '0')}';
      tabs.adoptCurrentPage(url: 'https://spicychat.ai/chat/$bot/$id', scrollY: 0);
    }
    expect(tabs.tabById(protectedId), isNotNull);
    tabs.closeOtherChatTabs(tabs.activeTabId);
    expect(tabs.tabById(protectedId), isNotNull);
    tabs.closeTab(protectedId);
    expect(tabs.tabById(protectedId), isNull);
    await tabs.clearTabs();
    tabs.dispose();
  });
}
