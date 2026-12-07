import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spicychat_qol_app/services/settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('explicit local bulk removal is exact, stale-safe, and does not bypass sync protection', () async {
    final directory = await Directory.systemTemp.createTemp('qol-confirmed-bulk-');
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService(storageDirectoryForTests: directory);
    final ids = List.generate(30,(i) => 'aaaaaaaa-aaaa-aaaa-aaaa-${i.toString().padLeft(12,'0')}');
    final selected = ids.take(25).toSet();
    try {
      await settings.init();
      await settings.storageSet({'laterBots':{'ids':ids},'qolSyncDevicePrefsV1':{'listModes':{'laterBots':'off'}}});
      final plan = await settings.androidPrepareLocalBulkRemoval('laterBots',selected);
      await expectLater(settings.androidCompareCloudStorage(plan.expected,plan.payload,isCurrent:()=>true),throwsStateError);
      expect((await settings.storageGet(['laterBots']))['laterBots']['ids'],ids);
      await settings.storageSet({'qolSyncDevicePrefsV1':{'listModes':{'laterBots':'two-way'}}});
      await expectLater(settings.androidCompareCloudStorage(plan.expected,plan.payload,isCurrent:()=>true,
        confirmedRemovalKey:'laterBots',confirmedRemovalIds:selected),throwsStateError);
      await expectLater(settings.androidPrepareLocalBulkRemoval('laterBots',selected),throwsStateError);
      await settings.storageSet({'qolSyncDevicePrefsV1':{'listModes':{'laterBots':'off'}}});
      await expectLater(settings.androidCompareCloudStorage(plan.expected,plan.payload,isCurrent:()=>true,
        confirmedRemovalKey:'laterBots',confirmedRemovalIds:{ids.first}),throwsStateError);
      final committed = await settings.androidCompareCloudStorage(plan.expected,plan.payload,isCurrent:()=>true,
        confirmedRemovalKey:'laterBots',confirmedRemovalIds:selected);
      expect(committed['laterBots']['newValue']['ids'],ids.skip(25).toList());
      expect((await settings.storageGet(['laterBots']))['laterBots']['ids'],ids.skip(25).toList());
      await expectLater(settings.androidCompareCloudStorage(plan.expected,plan.payload,isCurrent:()=>true,
        confirmedRemovalKey:'laterBots',confirmedRemovalIds:selected),throwsStateError);
      expect(await Directory('${directory.path}/qol_android_list_recovery_v1').exists(),isTrue);
    } finally { settings.dispose(); await directory.delete(recursive:true); }
  });
}
