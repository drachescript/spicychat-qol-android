import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spicychat_qol_app/services/settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('stale cloud compare-and-set preserves 7666 blocks and 145 Later entries', () async {
    final dir = await Directory.systemTemp.createTemp('qol-list-integrity-');
    final settings = SettingsService(storageDirectoryForTests: dir);
    try {
      SharedPreferences.setMockInitialValues({});
      await settings.init();
      final ids = List<String>.generate(7666, (i) => 'fixture-$i');
      final before = {'ids': ids, 'names': <String>[], 'meta': <String,dynamic>{}};
      final later = {'ids': List<String>.generate(145, (i) => 'later-$i')};
      await settings.storageSet({'blockedBots': before, 'laterBots': later});
      final initial = await settings.androidStorageChangesSince(null);
      final revision = initial['revision'] as int;
      expect((await settings.androidStorageChangesSince(revision))['keys'], isEmpty);
      final nine = {'ids': ids.take(9).toList(), 'names': <String>[]};
      await expectLater(settings.androidCompareCloudStorage({'blockedBots': nine},
          {'blockedBots': nine}, isCurrent: () => true), throwsStateError);
      await expectLater(settings.androidCompareCloudStorage({'laterBots': later},
          {'laterBots': {'ids': <String>[]}}, isCurrent: () => false), throwsStateError);
      await expectLater(settings.storageSet({'blockedBots': 'null'}), throwsStateError);
      expect(jsonDecode((await settings.storageGetJson(['blockedBots','laterBots'])).response),
          {'blockedBots': before, 'laterBots': later});
      final next = {'ids': ids.skip(1).toList(), 'names': <String>[], 'meta': <String,dynamic>{}};
      await settings.androidCompareCloudStorage({'blockedBots': before},
          {'blockedBots': next}, isCurrent: () => true);
      final changes = await settings.androidStorageChangesSince(revision);
      expect(changes['complete'], isTrue);
      expect(changes['keys'], contains('blockedBots'));
      final recovery = Directory('${dir.path}/qol_android_list_recovery_v1');
      final files = await recovery.list().where((file) => file is File).toList();
      expect(files, hasLength(1));
      final original = await (files.single as File).readAsString();
      // Reject unexplained mass shrink at the native boundary as well.
      await settings.storageSet({'unrelatedFixture': 'original'});
      await expectLater(settings.storageSet({'unrelatedFixture': 'replacement', 'blockedBots': nine}), throwsStateError);
      expect(jsonDecode((await settings.storageGetJson(['unrelatedFixture'])).response), {'unrelatedFixture': 'original'});
      expect(await (files.single as File).readAsString(), original);
      expect(jsonDecode((await settings.storageGetJson(['blockedBots'])).response), {'blockedBots': next});
      await expectLater(settings.androidCompareCloudStorage({'laterBots': later},
          {'laterBots': {'ids': <String>[]}}, isCurrent: () => true), throwsStateError);
      expect(jsonDecode((await settings.storageGetJson(['laterBots'])).response), {'laterBots': later});
      await expectLater(settings.storageSet({'laterBots': {'ids': [null, 7]}}), throwsStateError);
      expect(jsonDecode((await settings.storageGetJson(['laterBots'])).response), {'laterBots': later});
      final delta = await settings.storageSetWithChanges({'laterBots': {'ids': [...later['ids']!, 'new-later']}});
      expect(delta['laterBots']['oldValue'], later);
      expect((delta['laterBots']['newValue']['ids'] as List).last, 'new-later');
      final removed = await settings.storageRemoveWithChanges(['laterBots', 'missingFixture']);
      expect(removed['laterBots'], {'oldValue': delta['laterBots']['newValue']});
      expect(removed.containsKey('missingFixture'), isFalse);
      expect(jsonDecode((await settings.storageGetJson(['laterBots'])).response), {});
      expect(await settings.storageRemoveWithChanges(['laterBots']), isEmpty);
      expect(await recovery.list().where((file) => file is File).length, 2);
    } finally {
      settings.dispose();
      await dir.delete(recursive: true);
    }
  });
  test('ordinary cloud settings require an exact native revision and value', () async {
    final dir = await Directory.systemTemp.createTemp('qol-setting-cas-');
    final settings = SettingsService(storageDirectoryForTests: dir);
    try {
      SharedPreferences.setMockInitialValues({});
      await settings.init();
      await settings.storageSet({'dsSettingsRevisionV1': 7,
        'dsSettingsIndexV1': ['fixtureColor'], 'dsSettingV1:fixtureColor': 'red'});
      final expected = {'dsSettingsRevisionV1': 7,
        'dsSettingsIndexV1': ['fixtureColor'], 'dsSettingV1:fixtureColor': 'red'};
      final update = {'dsSettingsIndexV1': ['fixtureColor'],
        'dsSettingV1:fixtureColor': 'blue'};
      await settings.storageSet({'dsSettingV1:fixtureColor': 'green'});
      await expectLater(settings.androidCompareCloudStorage(expected, update,
          isCurrent: () => true), throwsStateError);
      expected['dsSettingV1:fixtureColor'] = 'green';
      await expectLater(settings.androidCompareCloudStorage(expected, update,
          isCurrent: () => false), throwsStateError);
      await settings.androidCompareCloudStorage(expected, update, isCurrent: () => true);
      expect(jsonDecode((await settings.storageGetJson(['dsSettingV1:fixtureColor'])).response),
          {'dsSettingV1:fixtureColor': 'blue'});
    } finally {
      settings.dispose();
      await dir.delete(recursive: true);
    }
  });

}
