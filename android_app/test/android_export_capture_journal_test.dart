import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/android_private_storage.dart';

void main() {
  test('local export pages survive calls and isolate clone and account', () async {
    final root = await Directory.systemTemp.createTemp('ds_export_capture_test');
    try {
      final journal = AndroidPrivateStorage.instance;
      final scope = List.filled(64, 'a').join();
      final otherScope = List.filled(64, 'b').join();
      final head = List.filled(64, 'c').join();
      const bot = '12345678-1234-1234-1234-123456789abc';
      const chat = 'abcdef12-1234-1234-1234-123456789abc';
      const clone = 'abcdef12-1234-1234-1234-123456789abd';
      Future<Map<String, dynamic>> call(String action, {
        String? account, String conversation = chat,
        Map<String, dynamic> extra = const {}, bool active = true,
      }) => journal.capture({
        'head': head, 'characterId': bot, 'conversationId': conversation,
        'action': action, ...extra,
      }, account ?? scope, () => active, storageDirectoryForTests: root);
      expect((await call('open'))['count'], 0);
      expect((await call('append', extra: {'index': 1, 'cursor': 'a', 'data': '{}'}))['ok'], false);
      expect((await call('append', extra: {'index': 0, 'cursor': '', 'data': '{"messages":[]}'}))['ok'], true);
      expect((await call('append', extra: {'index': 0, 'cursor': '', 'data': '{"messages":[]}'}))['ok'], true);
      expect((await call('append', extra: {'index': 0, 'cursor': '', 'data': 'changed'}))['ok'], false);
      expect((await call('read', extra: {'index': 0}))['data'], '{"messages":[]}');
      expect((await call('read', extra: {'index': 0}, active: false))['ok'], false);
      expect((await call('open', conversation: clone))['count'], 0);
      expect((await call('open', account: otherScope))['count'], 0);
      expect((await call('clear-conversation'))['ok'], false);
      expect((await call('open'))['count'], 1);
      expect((await call('clear-conversation', extra: {'confirmed': true}))['ok'], true);
      expect((await call('open'))['count'], 0);
    } finally {
      await root.delete(recursive: true);
    }
  });
}
