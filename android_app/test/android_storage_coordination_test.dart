import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spicychat_qol_app/services/android_read_diagnostics.dart';
import 'package:spicychat_qol_app/services/android_storage_coordination.dart';
import 'package:spicychat_qol_app/services/settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('identical pending reads share one projection, not a completed cache', () async {
    final flights = AndroidProjectionFlights<String>();
    final completion = Completer<String>();
    var runs = 0;
    Future<String> project(bool Function() wanted) async {
      runs++;
      expect(wanted(), isTrue);
      return completion.future;
    }
    final first = flights.run(key: 'r1:list', current: () => true, project: project);
    final second = flights.run(key: 'r1:list', current: () => true, project: project);
    completion.complete('fixture');
    expect((await first).shared, isFalse);
    expect((await second).shared, isTrue);
    expect(runs, 1);
    expect(flights.active, 0);
    expect((await flights.run(key: 'r1:list', current: () => true, project: project)).shared, isFalse);
    expect(runs, 2);
  });
  test('stale consumer cannot cancel a still-current consumer', () async {
    final flights = AndroidProjectionFlights<String>();
    final completion = Completer<String>();
    var foreground = true;
    final first = flights.run(key: 'same', current: () => foreground, project: (_) => completion.future);
    final second = flights.run(key: 'same', current: () => true, project: (_) => completion.future);
    final rejected = expectLater(first, throwsA(isA<AndroidReadCanceled>()));
    foreground = false;
    completion.complete('retained');
    await rejected;
    expect((await second).value, 'retained');
    expect(flights.pendingWaiters, 0);
  });
  test('mutation admission fences old read; memory pressure does not release worker', () async {
    final revision = AndroidStorageRevision();
    final flights = AndroidProjectionFlights<String>();
    final pending = Completer<String>();
    final captured = revision.current;
    final first = flights.run(key: '$captured:old', current: () => revision.matches(captured),
        project: (_) => pending.future, maxFlights: 1);
    final rejected = expectLater(first, throwsA(isA<AndroidReadCanceled>()));
    // Allow the original worker to start, then invalidate its result.
    await Future<void>.delayed(Duration.zero);
    revision.mutationAdmitted();
    await expectLater(flights.run(key: 'new', current: () => true,
        project: (_) async => 'new', maxFlights: 1), throwsA(isA<AndroidReadCanceled>()));
    pending.complete('old');
    await rejected;
    expect((await flights.run(key: 'new', current: () => true, project: (_) async => 'new')).value, 'new');
  });
  test('failed worker is not cached or returned as absence', () async {
    final flights = AndroidProjectionFlights<String>();
    await expectLater(flights.run(key: 'x', current: () => true,
        project: (_) async => throw StateError('read failed')), throwsStateError);
    expect(flights.active, 0);
    expect((await flights.run(key: 'x', current: () => true, project: (_) async => '{}')).value, '{}');
  });
  test('fallback acknowledgement requires current owner and exact revision', () {
    expect(acceptsAndroidRestore(acknowledged: true, current: true, requestedRevision: 3, actualRevision: 3), isTrue);
    expect(acceptsAndroidRestore(acknowledged: false, current: true, requestedRevision: 3, actualRevision: 3), isFalse);
    expect(acceptsAndroidRestore(acknowledged: true, current: false, requestedRevision: 3, actualRevision: 3), isFalse);
    expect(acceptsAndroidRestore(acknowledged: true, current: true, requestedRevision: 3, actualRevision: 4), isFalse);
  });
  test('confirmed deletion, defaults and malformed native backing store', () async {
    final dir = await Directory.systemTemp.createTemp('qol-storage-fixture-');
    final settings = SettingsService(storageDirectoryForTests: dir);
    try {
      SharedPreferences.setMockInitialValues({});
      await settings.init();
      await settings.storageSet({'personaFixture': {'name': 'fixture'}, 'legacyFixture': [1]});
      expect(jsonDecode((await settings.storageGetJson(['personaFixture', 'legacyFixture'])).response),
          {'personaFixture': {'name': 'fixture'}, 'legacyFixture': [1]});
      settings.takeAndroidChangedKeys();
      await settings.storageRemove(['personaFixture']);
      expect(settings.takeAndroidStorageRemoval(), isTrue);
      expect(settings.takeAndroidChangedKeys(), contains('personaFixture'));
      expect(jsonDecode((await settings.storageGetJson(['personaFixture', 'legacyFixture'])).response), {'legacyFixture': [1]});
      expect(jsonDecode((await settings.storageGetJson({'personaFixture': 7})).response), {'personaFixture': 7});
      final large = List<String>.filled(150000, 'x').join();
      await settings.storageSet({'largeFixture': {'value': large}});
      final read = await settings.storageGetJson(['largeFixture']);
      expect(jsonDecode(read.response), {'largeFixture': {'value': large}});
      await settings.storageRemove(['largeFixture']);
      expect(jsonDecode((await settings.storageGetJson(['largeFixture'])).response), {});
      await expectLater(settings.storageGetJson(['legacyFixture'], isCurrent: () => false), throwsA(isA<AndroidReadCanceled>()));
    } finally {
      settings.dispose();
      await dir.delete(recursive: true);
    }
  });
  test('unreadable saved file must not become a successful missing key', () async {
    final dir = await Directory.systemTemp.createTemp('qol-unreadable-fixture-');
    final settings = SettingsService(storageDirectoryForTests: dir);
    try {
      SharedPreferences.setMockInitialValues({});
      final backing = Directory('${dir.path}/qol_large_storage_v1');
      await backing.create();
      final name = base64Url.encode(utf8.encode('personaFixture')).replaceAll('=', '');
      await File('${backing.path}/$name.json').writeAsString('{broken');
      await settings.init();
      await expectLater(settings.storageGetJson(['personaFixture']), throwsStateError);
      await expectLater(settings.storageGetJson(null), throwsStateError);
      // No failed lookup is allowed to erase or replace the corrupt file.
      expect(await File('${backing.path}/$name.json').readAsString(), '{broken');
    } finally {
      settings.dispose();
      await dir.delete(recursive: true);
    }
  });
}
