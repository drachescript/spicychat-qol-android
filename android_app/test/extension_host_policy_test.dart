import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/extension_host_policy.dart';

void main() {
  test('repository identity and explicit HTTPS source', () {
    expect(ExtensionSource.fromGitHub('https://github.com/OnyxMizuna/SAI-Toolkit.git').identity,
        'onyxmizuna/sai-toolkit');
    for (final source in [
      'http://github.com/a/b', 'https://github.com.evil.test/a/b',
      'https://evil@github.com/a/b', 'https://github.com/a/b/issues',
      'https://github.com/a/b?x=1', 'https://github.com/a/b#x',
      'https://github.com/a/b%2Fc',
    ]) {
      expect(() => ExtensionSource.fromGitHub(source), throwsFormatException);
    }
  });
  test('independent installed-only twelve hour checks', () {
    final now = DateTime.utc(2026, 12, 14);
    bool due(bool installed, bool auto, Duration elapsed) =>
      ExtensionHostPolicy.updateDue(installed: installed,
        automaticUpdates: auto, now: now,
        lastSuccessfulCheck: now.subtract(elapsed));
    expect(due(false, true, const Duration(days: 1)), isFalse);
    expect(due(true, false, const Duration(days: 1)), isFalse);
    expect(due(true, true, const Duration(hours: 11, minutes: 59)), isFalse);
    expect(due(true, true, const Duration(hours: 12)), isTrue);
    expect(due(true, true, const Duration(hours: -1)), isTrue);
  });
  test('source and permission changes require approval', () {
    expect(ExtensionHostPolicy.requiresApproval(previouslyApproved: true,
      sameSource: true, previousPermissions: {'storage'},
      requestedPermissions: {'storage'}), isFalse);
    expect(ExtensionHostPolicy.requiresApproval(previouslyApproved: true,
      sameSource: true, previousPermissions: {'storage'},
      requestedPermissions: {'storage', 'downloads'}), isTrue);
    expect(ExtensionHostPolicy.requiresApproval(previouslyApproved: true,
      sameSource: false, previousPermissions: {}, requestedPermissions: {}), isTrue);
  });
  test('one feature owner, explicit override, disabled fallback', () {
    expect(chooseFeatureOwner(availableOwners: {'builtin','qol'}, builtinOwner: 'builtin'), 'builtin');
    expect(chooseFeatureOwner(availableOwners: {'builtin','qol'}, builtinOwner: 'builtin', preferredOwner: 'qol'), 'qol');
    expect(chooseFeatureOwner(availableOwners: {'builtin'}, preferredOwner: 'qol'), 'builtin');
    expect(chooseFeatureOwner(availableOwners: {}), isNull);
  });
}
