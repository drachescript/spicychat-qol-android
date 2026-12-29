import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spicychat_qol_app/services/android_cloud_transaction.dart';
import 'package:spicychat_qol_app/services/settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final before = <String,dynamic>{'laterBots':{'ids':['old']},'favoriteBots':{'ids':['old']}};
  final after = <String,dynamic>{'laterBots':{'ids':['new']},'favoriteBots':{'ids':['new']}};
  test('journal accepts before/after mixtures only, never an unexplained third value', () {
    final t = AndroidCloudTransaction.decode(AndroidCloudTransaction(before,after).encode());
    expect(t.canRecover({'laterBots':after['laterBots'],'favoriteBots':before['favoriteBots']}),isTrue);
    expect(t.canRecover({'laterBots':{'ids':['unrelated']},'favoriteBots':before['favoriteBots']}),isFalse);
    expect(t.canRecover({'laterBots':before['laterBots']}),isFalse);
    expect(() => AndroidCloudTransaction({'settings':null},{'settings':{}}),throwsFormatException);
  });
  for (final conflict in [false,true]) {
    test('restart recovery: conflict=$conflict', () async {
      final directory = await Directory.systemTemp.createTemp('qol-cloud-journal-');
      final file = File('${directory.path}/qol_android_cloud_transaction_v1.json');
      SharedPreferences.setMockInitialValues({});
      final initial = SettingsService(storageDirectoryForTests:directory);
      try {
        await initial.init();
        await initial.storageSet({'laterBots':after['laterBots'],
          'favoriteBots':conflict ? {'ids':['unrelated']} : before['favoriteBots']});
        await file.writeAsString(jsonEncode({'key':AndroidCloudTransaction.key,
          'value':AndroidCloudTransaction(before,after).encode()}),flush:true);
      } finally { initial.dispose(); }
      final restarted = SettingsService(storageDirectoryForTests:directory);
      try {
        await restarted.init();
        if (conflict) {
          expect(await file.exists(),isTrue);
          await expectLater(restarted.storageGetJson(['favoriteBots']),throwsStateError);
          await expectLater(restarted.storageSet({'laterBots':{'ids':[]}}),throwsStateError);
        } else {
          expect(await file.exists(),isFalse);
          expect(jsonDecode((await restarted.storageGetJson(after.keys.toList())).response),after);
        }
      } finally { restarted.dispose(); await directory.delete(recursive:true); }
    });
  }
  test('successful compare-and-set publishes all values and removes journal', () async {
    final directory = await Directory.systemTemp.createTemp('qol-cloud-commit-');
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService(storageDirectoryForTests:directory);
    try {
      await settings.init();
      await settings.storageSet(before);
      final result = await settings.androidCompareCloudStorage(before,after,isCurrent:()=>true);
      expect(result.keys.toSet(),after.keys.toSet());
      expect(jsonDecode((await settings.storageGetJson(after.keys.toList())).response),after);
      expect(await File('${directory.path}/qol_android_cloud_transaction_v1.json').exists(),isFalse);
    } finally { settings.dispose(); await directory.delete(recursive:true); }
  });
  test('account-bound list journal requires matching authoritative account', () async {
    final directory = await Directory.systemTemp.createTemp('qol-cloud-account-');
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsService(storageDirectoryForTests:directory);
    const stateKey = 'qolSyncStateV1';
    const ledgerKey = 'qolSyncListLedgerV1';
    final account = <String,dynamic>{'accountId':'account-a'};
    final ledger = <String,dynamic>{'version':1,'local':{},'cloud':{},
      'lastIds':{},'dirty':{},'cloudAccount':'account-a'};
    try {
      await settings.init();
      await settings.storageSet({stateKey:account});
      await expectLater(settings.androidCompareCloudStorage({ledgerKey:null},
        {ledgerKey:ledger},isCurrent:()=>true),throwsStateError);
      await settings.androidCompareCloudStorage({ledgerKey:null,stateKey:account},
        {ledgerKey:ledger},isCurrent:()=>true);
      await settings.storageSet({stateKey:{'accountId':'account-b'}});
      await expectLater(settings.androidCompareCloudStorage({ledgerKey:ledger,stateKey:account},
        {ledgerKey:{...ledger,'dirty':{'blockedBots':true}}},isCurrent:()=>true),throwsStateError);
      expect(jsonDecode((await settings.storageGetJson([ledgerKey])).response)[ledgerKey],ledger);
    } finally { settings.dispose(); await directory.delete(recursive:true); }
  });

}
