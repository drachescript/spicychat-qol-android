import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/android_release_channel.dart';

Map<String, dynamic> metadata({bool dev = true, int code = 161}) {
  final version = dev ? '0.2.0-dev.1' : '0.1.81';
  final tag = dev ? 'v$version' : 'v$version-return.1';
  return {
    'schemaVersion': 1, 'available': true,
    'channel': dev ? 'development' : 'stable',
    'packageId': 'uk.drache.spicychatqol',
    'versionName': version, 'versionCode': code, 'tag': tag,
    'deviceCompatibilityVerified': true, 'returnCompatible': !dev,
    if (!dev) 'verifiedReturnFromCodes': [if (code > 161) 161 else code - 1],
    'apkUrl': 'https://github.com/drachescript/spicychat-qol-android/releases/download/$tag/SpicyChat-QOL-Android-$tag.apk',
    'sha256': List.filled(64, 'a').join(),
  };
}
void main() {
  AndroidChannelArtifact dev(Map<String, dynamic> m) => AndroidChannelArtifact.parse(m,
      expected: AndroidReleaseChannel.development);
  AndroidChannelArtifact recovery(int code) => AndroidChannelArtifact.parse(metadata(dev: false, code: code),
      expected: AndroidReleaseChannel.stable, returnBuild: true);

  test('strict channel tags and source identity', () {
    expect(dev(metadata()).canInstallOver(160), isTrue);
    expect(dev(metadata()).canInstallOver(161), isFalse);
    expect(dev(metadata()).canInstallOver(162), isFalse);
    expect(dev(metadata()).canInstallOver(0), isFalse);
    for (final bad in [
      {'channel': 'stable'}, {'sha256': 'missing'}, {'versionCode': 161.5},
      {'versionCode': 0}, {'tag': 'v0.2.0'}, {'packageId': 'other.app'},
      {'apkUrl': 'https://example.org/evil.apk'},
      {'deviceCompatibilityVerified': false}, {'available': false},
    ]) {
      expect(() => dev({...metadata(), ...bad}), throwsFormatException);
    }
  });
  test('only a newer verified stable return build admits development', () {
    final candidate = dev(metadata());
    for (final code in [159, 160, 161]) {
      expect(() => AndroidChannelArtifact.requireSafeDevelopmentCandidate(
        candidate: candidate, recovery: recovery(code), installedCode: 160),
        throwsFormatException);
    }
    AndroidChannelArtifact.requireSafeDevelopmentCandidate(
      candidate: candidate, recovery: recovery(162), installedCode: 160);
    expect(() => AndroidChannelArtifact.parse(
      {...metadata(dev: false), 'returnCompatible': false},
      expected: AndroidReleaseChannel.stable, returnBuild: true), throwsFormatException);
  });
  test('return compatibility is bound to the tested development code', () {
    expect(recovery(162).canReturnFrom(161), isTrue);
    expect(recovery(162).canReturnFrom(160), isFalse);
    expect(() => AndroidChannelArtifact.parse(
      {...metadata(dev: false, code: 162), 'verifiedReturnFromCodes': []},
      expected: AndroidReleaseChannel.stable, returnBuild: true), throwsFormatException);
  });
  test('older development codes have independent verified return feed URLs', () {
    expect(AndroidChannelArtifact.returnManifestForCode(161),
      'https://spicychatqol.drache.uk/android/development-return/161/manifest.json');
    expect(() => AndroidChannelArtifact.returnManifestForCode(0), throwsArgumentError);
    expect(() => AndroidChannelArtifact.returnManifestForCode(2100000001), throwsArgumentError);
    final oldReturn = recovery(162);
    final newReturn = AndroidChannelArtifact.parse({
      ...metadata(dev: false, code: 164),
      'verifiedReturnFromCodes': [163],
    }, expected: AndroidReleaseChannel.stable, returnBuild: true);
    expect(oldReturn.canReturnFrom(161), isTrue);
    expect(newReturn.canReturnFrom(161), isFalse);
    expect(newReturn.canReturnFrom(163), isTrue);
  });
  test('verified reciprocal same-code pair can switch repeatedly', () {
    final d = dev({
      ...metadata(), 'schemaVersion': 2, 'sameCodeSwitchVerified': true,
      'switchPeerVersionName': '0.1.81',
    });
    final s = AndroidChannelArtifact.parse({
      ...metadata(dev: false, code: 161), 'schemaVersion': 2,
      'sameCodeSwitchVerified': true, 'switchPeerVersionName': '0.2.0-dev.1',
      'verifiedReturnFromCodes': [161],
    }, expected: AndroidReleaseChannel.stable, returnBuild: true);
    expect(d.isReciprocalSwitchPair(s), isTrue);
    AndroidChannelArtifact.requireSafeDevelopmentCandidate(
      candidate: d, recovery: s, installedCode: 161);
    expect(d.canInstallFrom(161, '0.1.81'), isTrue);
    expect(s.canReturnFrom(161, installedVersion: '0.2.0-dev.1'), isTrue);
    expect(d.canInstallFrom(161, '0.1.81'), isTrue);
    expect(d.canInstallFrom(161, '0.2.0-dev.1'), isFalse);
    expect(d.canInstallFrom(161, '0.1.80'), isFalse);
    expect(d.canInstallFrom(162, '0.1.81'), isFalse);
    expect(s.canReturnFrom(161, installedVersion: '0.2.0-dev.2'), isFalse);
    expect(s.canReturnFrom(161), isFalse);
    expect(dev(metadata()).canInstallFrom(161, '0.1.81'), isFalse);
    expect(() => dev({...metadata(), 'schemaVersion': 2,
      'sameCodeSwitchVerified': false, 'switchPeerVersionName': '0.1.81'}),
      throwsFormatException);
    expect(() => AndroidChannelArtifact.requireSafeDevelopmentCandidate(
      candidate: dev({...metadata(), 'schemaVersion': 2,
        'sameCodeSwitchVerified': true, 'switchPeerVersionName': '0.1.80'}),
      recovery: s, installedCode: 161), throwsFormatException);
  });
  test('ordinary stable release cannot impersonate return build', () {
    expect(() => AndroidChannelArtifact.parse(
      {...metadata(dev: false), 'tag': 'v0.1.81'},
      expected: AndroidReleaseChannel.stable, returnBuild: true), throwsFormatException);
    expect(AndroidChannelArtifact.installedChannel('0.1.81'), AndroidReleaseChannel.stable);
    expect(AndroidChannelArtifact.installedChannel('0.2.0-dev.1'), AndroidReleaseChannel.development);
    expect(AndroidChannelArtifact.installedChannel('unknown'), isNull);
  });
}
