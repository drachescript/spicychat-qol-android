import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/extension_host_policy.dart';
import 'package:spicychat_qol_app/services/extension_inventory.dart';
import 'package:spicychat_qol_app/services/official_extension_registry.dart';

void main() {
  final raw = File('test/fixtures/official_extension_registry.json').readAsStringSync();
  Map<String, dynamic> source() => jsonDecode(raw) as Map<String, dynamic>;
  OfficialExtensionRegistry parse(Map<String, dynamic> value) =>
      OfficialExtensionRegistry.parse(utf8.encode(jsonEncode(value)));
  Map<String, dynamic> first(Map<String, dynamic> value) =>
      (value['extensions'] as List).first as Map<String, dynamic>;

  test('actual website catalogue remains planned, with exact identities', () {
    final registry = OfficialExtensionRegistry.parse(utf8.encode(raw));
    expect(registry.revision, 1);
    expect(registry.entries.length, 2);
    final qol = registry.entries.first;
    final toolkit = registry.entries.last;
    expect(qol.repository.githubRepositoryId, 1293013876);
    expect(toolkit.repository.githubRepositoryId, 1091065264);
    expect(toolkit.support, OfficialExtensionSupport.approvedCollaborator);
    expect(toolkit.repository.source.identity, 'onyxmizuna/sai-toolkit');
    expect(registry.findExact(toolkit.repository), same(toolkit));
    for (final entry in registry.entries) {
      expect(entry.status, OfficialExtensionStatus.planned);
      expect(entry.matchesManagedCompatibility(verifiedRepository: entry.repository,
          channel: ExtensionUpdateChannel.stable, hostApi: 1, androidSdk: 34,
          updating: false), isFalse);
    }
  });

  test('supported requires exact source, host, SDK and selected channel', () {
    final data = source();
    final row = first(data);
    row['status'] = 'supported';
    expect(() => parse(data), throwsFormatException);
    row['androidHostCompatibility'] = {'validatedHostApis': [2], 'minimumAndroidSdk': 26};
    final entry = parse(data).entries.first;
    bool compatible({ExtensionRepositoryIdentity? identity, int api = 2,
        int sdk = 26, ExtensionUpdateChannel channel = ExtensionUpdateChannel.stable,
        bool updating = false}) => entry.matchesManagedCompatibility(
          verifiedRepository: identity ?? entry.repository, channel: channel,
          hostApi: api, androidSdk: sdk, updating: updating);
    expect(compatible(), isTrue);
    expect(compatible(updating: true), isTrue);
    expect(compatible(api: 3), isFalse);
    expect(compatible(sdk: 25), isFalse);
    expect(compatible(channel: ExtensionUpdateChannel.main), isFalse);
    expect(compatible(identity: ExtensionRepositoryIdentity(entry.repository.source, 7)), isFalse);
  });

  test('rejects duplicate identities, unknown fields and invalid compatibility', () {
    for (final change in <void Function(Map<String, dynamic>)>[
      (v) => v['schemaVersion'] = 2,
      (v) => v['registryRevision'] = 0,
      (v) => v['maintainer'] = 'Other',
      (v) => v['newField'] = true,
      (v) => first(v)['repositoryId'] = 1091065264,
      (v) => first(v)['sourceUrl'] = 'https://github.com/other/project',
      (v) => first(v)['optional'] = false,
      (v) => first(v)['status'] = 'enabled',
      (v) => first(v)['installationChannels'] = ['stable', 'stable'],
      (v) => first(v)['updateChannels'] = ['nightly'],
      (v) => first(v)['androidHostCompatibility'] = {
        'validatedHostApis': [1, 1], 'minimumAndroidSdk': 24},
      (v) => (v['extensions'] as List).add(first(v)),
    ]) {
      final data = source();
      change(data);
      expect(() => parse(data), throwsFormatException);
    }
  });

  test('rejects duplicate decoded JSON keys and oversized or malformed input', () {
    for (final value in [
      raw.replaceFirst('"schemaVersion": 1', '"schemaVersion": 1, "schemaVersion": 1'),
      raw.replaceFirst('"schemaVersion": 1', r'"schemaVersion": 1, "\u0073chemaVersion": 1'),
      raw.replaceFirst('"minimumAndroidSdk": null',
          '"minimumAndroidSdk": null, "minimumAndroidSdk": null'),
      '$raw true',
      '{"x":' + List.filled(18, '[').join() + '0' + List.filled(18, ']').join() + '}',
    ]) {
      expect(() => OfficialExtensionRegistry.parse(utf8.encode(value)), throwsFormatException);
    }
    expect(() => OfficialExtensionRegistry.parse([0xff]), throwsFormatException);
    expect(() => OfficialExtensionRegistry.parse(
        List.filled(OfficialExtensionRegistry.maxBytes + 1, 32)), throwsFormatException);
  });

  test('revision is monotonic and same revision requires identical bytes', () {
    final a = OfficialExtensionRegistry.parse(utf8.encode(raw));
    final equal = OfficialExtensionRegistry.parse(utf8.encode(raw));
    equal.requireNonConflictingSuccessor(a);
    final changed = OfficialExtensionRegistry.parse(utf8.encode('$raw '));
    expect(() => changed.requireNonConflictingSuccessor(a), throwsFormatException);
    final data = source()..['registryRevision'] = 2;
    final newer = parse(data);
    newer.requireNonConflictingSuccessor(a);
    expect(() => a.requireNonConflictingSuccessor(newer), throwsFormatException);
  });
}
