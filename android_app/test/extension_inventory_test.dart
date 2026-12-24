import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/extension_host_policy.dart';
import 'package:spicychat_qol_app/services/extension_inventory.dart';

ExtensionRepositoryIdentity source(String name, int id) =>
    ExtensionRepositoryIdentity(ExtensionSource.fromGitHub('https://github.com/$name'), id);

ExtensionPackageIdentity package({Set<String> permissions = const {'storage'}, String version = '1.0.0'}) =>
    ExtensionPackageIdentity(version: version, commit: List.filled(40, 'a').join(),
      sha256: List.filled(64, 'b').join(), hostApi: 1, requestedPermissions: permissions);

void main() {
  final qol = source('drachescript/spicychat-qol-extension', 1);
  final toolkit = source('OnyxMizuna/SAI-Toolkit', 2);
  final now = DateTime.utc(2026, 12, 14);

  test('independent update schedule; disabled installs remain eligible', () {
    final inventory = ExtensionInventory([
      ExtensionInventoryEntry(repository: qol, sourceApproved: true,
        installed: package(), approvedPermissions: {'storage'},
        enabled: false, lastSuccessfulCheck: now.subtract(const Duration(hours: 12))),
      ExtensionInventoryEntry(repository: toolkit),
      ExtensionInventoryEntry(repository: source('example/other', 3),
        sourceApproved: true, installed: package(), approvedPermissions: {'storage'},
        enabled: true, automaticUpdates: false),
    ]);
    expect(inventory.due(now).map((e) => e.repository.key), ['github:1']);
    final restored = ExtensionInventory.fromJson(
      jsonDecode(jsonEncode(inventory.toJson())) as Map<String, dynamic>,
    );
    expect(restored.toJson(), inventory.toJson());
  });

  test('new source identity or permission requires fresh approval', () {
    final entry = ExtensionInventoryEntry(repository: qol, sourceApproved: true,
      approvedPermissions: {'storage'}, installed: package(), enabled: true);
    expect(entry.needsApproval(qol, package()), isFalse);
    expect(entry.needsApproval(source('drachescript/spicychat-qol-extension', 99), package()), isTrue);
    expect(entry.needsApproval(source('example/renamed', 1), package()), isTrue);
    expect(entry.needsApproval(qol, package(permissions: {'storage','downloads'})), isTrue);
    expect(entry.eligibleForRuntime(safeMode: false, supportedHostApi: 1), isTrue);
    expect(entry.eligibleForRuntime(safeMode: true, supportedHostApi: 1), isFalse);
    expect(entry.eligibleForRuntime(safeMode: false, supportedHostApi: 2), isFalse);
    expect(entry.enabled, isTrue);
  });

  test('invalid states and duplicate identities fail closed', () {
    expect(() => ExtensionInventoryEntry(repository: qol, enabled: true), throwsFormatException);
    expect(() => ExtensionInventoryEntry(repository: qol, installed: package()), throwsFormatException);
    expect(() => ExtensionInventoryEntry(repository: qol, sourceApproved: true,
      installed: package(permissions: {'downloads'}), approvedPermissions: {'storage'}), throwsFormatException);
    expect(() => ExtensionInventory([
      ExtensionInventoryEntry(repository: qol),
      ExtensionInventoryEntry(repository: source('example/renamed', 1)),
    ]), throwsFormatException);
    expect(() => ExtensionInventory([
      ExtensionInventoryEntry(repository: qol),
      ExtensionInventoryEntry(repository: source('drachescript/spicychat-qol-extension', 42)),
    ]), throwsFormatException);
  });

  test('rollback does not silently regain removed permissions', () {
    final entry = ExtensionInventoryEntry(repository: qol, sourceApproved: true,
      installed: package(version: '2.0.0'), approvedPermissions: {'storage'},
      previous: package(permissions: {'storage','downloads'}));
    expect(entry.rollbackRequiresPermissionReview, isTrue);
  });
}
