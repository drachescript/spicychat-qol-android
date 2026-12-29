import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spicychat_qol_app/services/settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('scanner raw eviction preserves native values, revisions and restart reads', () async {
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('ds_scanner_cold_test');
    final service = SettingsService(storageDirectoryForTests: root);
    try {
      await service.init();
      final key = 'dsqScannerInventoryV2:${List.filled(64, 'a').join()}';
      final value = {'rows': List.filled(5000, 'fixture-record')};
      await service.storageSet({key: value});
      final bytesBefore = await service.storageGetBytesInUse([key]);
      service.noteAndroidMemoryPressure();
      expect(service.androidProjectionSummary, contains('coldScannerKeys=1'));
      expect(await service.storageGetBytesInUse([key]), bytesBefore);
      expect((await service.storageGet([key]))[key], value);
      final projected = await service.storageGetJson([key]);
      expect(jsonDecode(projected.response)[key], value);
      final replacement = {'rows': ['new-record']};
      await service.storageSet({key: replacement});
      expect((await service.storageGet([key]))[key], replacement);
      final personaKey = 'dsqPersonaLibraryV1:${List.filled(64, 'a').join()}';
      final inboxKey = 'dsqPersonaInboxV1:${List.filled(64, 'a').join()}';
      await service.storageSet({personaKey: value, inboxKey: value});
      final personaBytes = await service.storageGetBytesInUse([personaKey, inboxKey]);
      service.noteAndroidMemoryPressure();
      expect(service.androidProjectionSummary, contains('coldScannerKeys=3'));
      expect(await service.storageGetBytesInUse([personaKey, inboxKey]), personaBytes);
      await service.importFullBackup({personaKey: {'invalid': true}, 'fixtureOrdinary': true});
      expect(await service.storageGet([personaKey, inboxKey]), {personaKey: value, inboxKey: value});
      final reopened = SettingsService(storageDirectoryForTests: root);
      try {
        await reopened.init();
        expect((await reopened.storageGet([key]))[key], replacement);
        expect(await reopened.storageGet([personaKey, inboxKey]), {personaKey: value, inboxKey: value});
        await reopened.storageRemove([key]);
        expect((await reopened.storageGet([key])).containsKey(key), false);
      } finally {
        reopened.dispose();
      }
    } finally {
      service.dispose();
      await root.delete(recursive: true);
    }
  });
  test('cold archive survives pressure, partial reads, merge and restart', () async {
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('ds_archive_cold_test');
    final service = SettingsService(storageDirectoryForTests: root);
    const key = 'botArchive';
    final meta = {for (var i=0;i<1000;i++) 'bot-$i': {'name':'fixture-$i', 'description': List.filled(200,'x').join()}};
    final initial = {'version':3,'meta':meta};
    try {
      await service.init();
      expect((await service.storageLargeReplace({key:initial}))['ok'],true);
      final bytes = await service.storageGetBytesInUse([key]);
      service.noteAndroidMemoryPressure();
      expect(service.androidProjectionSummary,contains('coldRecordKeys=1'));
      expect(await service.storageLargeRecordStats([key]),{key:1000});
      expect(await service.storageGetBytesInUse([key]),bytes);
      final selected = jsonDecode(await service.storageLargeRecordsJson(key,['bot-3']));
      expect(selected['records'],{'bot-3':meta['bot-3']});
      expect((await service.storageLargeMerge(key,{'new-bot':{'name':'new'}}))['ok'],true);
      expect(await service.storageLargeRecordStats([key]),{key:1001});
      final reopened = SettingsService(storageDirectoryForTests:root);
      try {
        await reopened.init();
        expect(await reopened.storageLargeRecordStats([key]),{key:1001});
        final data = (await reopened.storageGet([key]))[key] as Map;
        expect(data['meta']['bot-3'],meta['bot-3']);
        expect(data['meta']['new-bot']['name'],'new');
      } finally { reopened.dispose(); }
    } finally { service.dispose(); await root.delete(recursive:true); }
  });

}
