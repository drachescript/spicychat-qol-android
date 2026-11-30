import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spicychat_qol_app/models/android_chat_tab.dart';
import 'package:spicychat_qol_app/services/android_process_exit_history.dart';
import 'package:spicychat_qol_app/services/android_read_diagnostics.dart';
import 'package:spicychat_qol_app/services/android_tabs_service.dart';
import 'package:spicychat_qol_app/services/settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> exit(int pid, int stamp, int reason) => {
    'processName': 'uk.drache.spicychatqol', 'pid': pid,
    'timestampMs': stamp, 'reason': reason,
  };

  test('exit history deduplicates across startups but not PID reuse', () {
    final first = AndroidProcessExitHistory.merge([], [exit(1, 100, 3), exit(1, 100, 3)]);
    expect(first.added.length, 1);
    final second = AndroidProcessExitHistory.merge(first.retained, [exit(1, 100, 3), exit(1, 101, 4)]);
    expect(second.added.length, 1);
    expect(second.retained.length, 2);
    expect(AndroidProcessExitHistory.confirmedCrash(3), isFalse);
    expect(AndroidProcessExitHistory.confirmedCrash(4), isTrue);
    expect(AndroidProcessExitHistory.confirmedCrash(6), isFalse);
    expect(AndroidProcessExitHistory.reasonLabel(16), 'package-updated');
  });
  test('exit history is bounded and rejects malformed identities', () {
    final result = AndroidProcessExitHistory.merge([], [
      for (var i = 1; i <= 150; i++) exit(i, i, 10), {'pid': 0},
    ]);
    expect(result.retained.length, 128);
    expect(result.retained.first['timestampMs'], 150);
    expect(result.retained.last['timestampMs'], 23);
  });
  test('foreground sample vs interrupted/canceled reads', () {
    final d = AndroidReadDiagnostics.instance;
    d.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(d.finish(d.start()).eligible, isTrue);
    final stamp = d.start();
    d.didChangeAppLifecycleState(AppLifecycleState.paused);
    d.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(d.finish(stamp).reason, 'lifecycle-interrupted');
    expect(d.finish(d.start(), canceled: true).eligible, isFalse);
    expect(d.finish(d.start(), stale: true).reason, 'stale-document');
  });
  test('timed projection preserves original output and rejects stale reads', () async {
    final input = <String, dynamic>{'raw': <String, Object?>{'a':'{"b":1}'},
      'defaults': <String, dynamic>{'fallback': 3}};
    expect(projectNativeStorageTimed(input).response, projectNativeStorageJson(input));
    final settings = SettingsService();
    await expectLater(settings.storageGetJson(null, isCurrent: () => false),
        throwsA(isA<AndroidReadCanceled>()));
    settings.dispose();
  });
  test('tab anchor round trip and validation', () {
    final tab = AndroidChatTab(id: 'a', title: 'A', url: 'https://spicychat.ai/chat/bot/conv',
        messageAnchor: 'message-abc', anchorOffset: -52);
    final copy = AndroidChatTab.fromJson(tab.toJson());
    expect(copy.messageAnchor, 'message-abc');
    expect(copy.anchorOffset, -52);
    expect(AndroidChatTab.validAnchor('other-element'), isNull);
    expect(AndroidChatTab.safeOffset(double.nan), 0);
  });
  test('closed chat can be reopened without activating it prematurely', () async {
    const a = 'https://spicychat.ai/chat/bot/conv-a';
    const b = 'https://spicychat.ai/chat/bot/conv-b';
    SharedPreferences.setMockInitialValues({
      'android.chatTabs.enabled':true,
      'android.chatTabs.restoreAfterRestart':false,
    });
    final tabs = AndroidTabsService();
    await tabs.init();
    await tabs.setMaxChatTabs(32);
    tabs.adoptCurrentPage(url:a, scrollY:10);
    final id = tabs.activeTabId;
    await tabs.updateActiveState(url:a, scrollY:10, expectedTabId:id,
        anchorObserved:true, messageAnchor:'message-a', anchorOffset:25);
    tabs.adoptCurrentPage(url:b, scrollY:20);
    final active = tabs.activeTabId;
    tabs.closeTab(id);
    expect(tabs.recentlyClosed.first.id, id);
    final restored = tabs.reopenLastClosed();
    expect(restored?.messageAnchor, 'message-a');
    expect(tabs.activeTabId, active);
    expect(tabs.recentlyClosed, isEmpty);
    final snapshot = jsonDecode(jsonEncode(restored?.toJson()));
    expect(snapshot['anchorOffset'], 25);
    await tabs.clearTabs();
    expect(tabs.recentlyClosed, isEmpty);
    tabs.dispose();
  });
}
