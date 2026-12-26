import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spicychat_qol_app/services/settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('RP data remains durable and absent from full backups', () async {
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('ds_rp_local_test');
    final service = SettingsService(storageDirectoryForTests: root);
    try {
      await service.init();
      final scope = List.filled(64, 'a').join();
      final keys = [
        'dsqRpConfigV1:$scope',
        'dsqRpEvidenceV1:$scope',
        'dsqRpStageV1:$scope',
        'dsSettingV1:dsqRpConfigV1:$scope',
      ];
      final data = <String, dynamic>{
        for (final key in keys) key: {'fixture': key},
      };
      await service.storageSet({...data, 'ordinaryFixture': true});
      expect(await service.storageGet(keys), data);
      expect(jsonDecode(service.exportFullBackup()),
          containsPair('ordinaryFixture', true));
      for (final key in keys) {
        expect(jsonDecode(service.exportFullBackup()), isNot(contains(key)));
      }
      await service.importFullBackup({
        for (final key in keys) key: {'fixture': 'untrusted import'},
      });
      expect(await service.storageGet(keys), data);
      service.noteAndroidMemoryPressure();
      final reopened = SettingsService(storageDirectoryForTests: root);
      try {
        await reopened.init();
        expect(await reopened.storageGet(keys), data);
        await reopened.storageRemove(keys);
        expect(await reopened.storageGet(keys), isEmpty);
      } finally {
        reopened.dispose();
      }
    } finally {
      service.dispose();
      await root.delete(recursive: true);
    }
  });
}
