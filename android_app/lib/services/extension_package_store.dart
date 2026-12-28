import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'extension_host_policy.dart';
import 'extension_inventory.dart';
import 'extension_inventory_store.dart';
import 'extension_package_staging.dart';
import 'official_extension_catalogue.dart';

/// Immutable package bytes are distinct from the inventory pointer. This
/// service changes that pointer only after successful file readback. It does
/// not register scripts, provide native permissions or execute packages.
class ExtensionPackageStore {
  final Directory root;
  final ExtensionInventoryStore inventory;
  ExtensionPackageStore(this.root) : inventory = ExtensionInventoryStore(root);

  Directory get stagingRoot => Directory('${root.path}/staging');

  Directory _packageDirectory(ExtensionRepositoryIdentity repository,
      ExtensionPackageIdentity identity) {
    final namespace = sha256.convert(utf8.encode(repository.source.identity));
    return Directory('${root.path}/packages/${repository.githubRepositoryId}-$namespace/'
        '${identity.commit}-${identity.sha256}');
  }

  static Future<void> _directory(Directory directory) async {
    if (await FileSystemEntity.type(directory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FormatException('Package directory unavailable or unsafe');
    }
  }

  Future<ExtensionPackageManifest> verifyPackage(Directory directory,
      ExtensionRepositoryIdentity repository, ExtensionPackageIdentity identity,
      {required int hostApi, required Set<String> supportedPermissions}) async {
    await _directory(directory);
    final manifestFile = File('${directory.path}/${ExtensionPackageManifest.manifestPath}');
    if (await FileSystemEntity.type(manifestFile.path, followLinks: false) !=
        FileSystemEntityType.file ||
        await manifestFile.length() > 256 * 1024) {
      throw const FormatException('Package manifest unavailable or oversized');
    }
    final manifest = ExtensionPackageManifest.parse(await manifestFile.readAsBytes(),
        repository: repository, commit: identity.commit,
        expectedManifestSha256: identity.sha256, supportedHostApi: hostApi,
        supportedPermissions: supportedPermissions);
    if (!manifest.identity.matches(identity)) {
      throw const FormatException('Package identity changed');
    }
    final expected = <String>{ExtensionPackageManifest.manifestPath,
      ...manifest.files.map((file) => file.path)};
    final directories = <String>{};
    for (final path in expected) {
      final parts = path.split('/');
      for (var i = 1; i < parts.length; i++) {
        directories.add(parts.take(i).join('/'));
      }
    }
    // Never traverse symbolic links or unexpected directories. This limits
    // enumeration to paths named by the bounded manifest.
    Future<void> verifyTree(Directory folder, String prefix) async {
      await for (final entity in folder.list(followLinks: false)) {
        final name = entity.path.substring(folder.path.length + 1);
        final relative = '$prefix$name';
        if (entity is Directory && directories.contains(relative)) {
          await verifyTree(entity, '$relative/');
        } else if (entity is File && expected.remove(relative)) {
          // The content is verified below.
        } else {
          throw const FormatException('Unexpected package file or link');
        }
      }
    }
    await verifyTree(directory, '');
    if (expected.isNotEmpty) throw const FormatException('Package files missing');
    for (final spec in manifest.files) {
      final file = File('${directory.path}/${spec.path}');
      if (await file.length() != spec.bytes ||
          (await sha256.bind(file.openRead()).first).toString() != spec.digest) {
        throw const FormatException('Stored package checksum mismatch');
      }
    }
    return manifest;
  }

  Future<ExtensionPackageManifest> verifyInstalled(
      ExtensionRepositoryIdentity repository, ExtensionPackageIdentity identity,
      {required int hostApi, required Set<String> supportedPermissions}) async {
    final directory = _packageDirectory(repository, identity);
    await _directory(Directory('${root.path}/packages'));
    await _directory(directory.parent);
    return verifyPackage(directory, repository, identity, hostApi: hostApi,
        supportedPermissions: supportedPermissions);
  }

  /// Read the exact verified files again immediately before admission. CSS is
  /// injected from the isolated world into the shared DOM, never evaluated as JS.
  Future<String> readRuntimeScript(ExtensionRepositoryIdentity repository,
      ExtensionPackageIdentity identity, {required int hostApi,
      required Set<String> supportedPermissions}) async {
    final manifest = await verifyInstalled(repository, identity,
        hostApi: hostApi, supportedPermissions: supportedPermissions);
    final directory = _packageDirectory(repository, identity);
    final parts = <String>[];
    var chars = 0;
    for (final path in [...manifest.styles, ...manifest.scripts]) {
      final spec = manifest.files.singleWhere((file) => file.path == path);
      if (spec.bytes > 1024 * 1024) {
        throw const FormatException('Runtime entry point too large');
      }
      final bytes = await File('${directory.path}/$path').readAsBytes();
      if (bytes.length != spec.bytes || sha256.convert(bytes).toString() != spec.digest) {
        throw const FormatException('Runtime entry point changed');
      }
      final text = utf8.decode(bytes);
      final source = manifest.styles.contains(path)
          ? '(()=>{const apply=()=>{const s=document.createElement("style");s.textContent=${jsonEncode(text)};(document.head||document.documentElement).appendChild(s);};if(document.head||document.documentElement)apply();else document.addEventListener("DOMContentLoaded",apply,{once:true});})();'
          : text;
      chars += source.length;
      if (chars > 1024 * 1024) {
        throw const FormatException('Package runtime script limit exceeded');
      }
      parts.add(source);
    }
    return parts.join('\n;\n');
  }

  Future<StoredExtensionInventory> setEnabled({
    required StoredExtensionInventory expected,
    required ExtensionRepositoryIdentity repository,
    required bool enabled,
  }) {
    final entry = _find(expected, repository);
    if (entry == null || entry.installed == null || !entry.sourceApproved) {
      throw StateError('No approved installed package');
    }
    return _replace(expected, ExtensionInventoryEntry(repository: repository,
      channel: entry.channel, enabled: enabled, automaticUpdates: entry.automaticUpdates,
      sourceApproved: entry.sourceApproved, approvedPermissions: entry.approvedPermissions,
      installed: entry.installed, previous: entry.previous,
      lastSuccessfulCheck: entry.lastSuccessfulCheck));
  }

  Future<StoredExtensionInventory> setAutomaticUpdates({
    required StoredExtensionInventory expected,
    required ExtensionRepositoryIdentity repository,
    required bool enabled,
  }) {
    final entry = _find(expected, repository);
    if (entry == null || entry.installed == null || !entry.sourceApproved) {
      throw StateError('No approved installed package');
    }
    return _replace(expected, ExtensionInventoryEntry(repository: repository,
      channel: entry.channel, enabled: entry.enabled, automaticUpdates: enabled,
      sourceApproved: entry.sourceApproved, approvedPermissions: entry.approvedPermissions,
      installed: entry.installed, previous: entry.previous,
      lastSuccessfulCheck: entry.lastSuccessfulCheck));
  }

  ExtensionInventoryEntry? _find(StoredExtensionInventory snapshot,
      ExtensionRepositoryIdentity repository) {
    for (final entry in snapshot.inventory.entries) {
      if (entry.repository.matches(repository)) return entry;
      if (entry.repository.githubRepositoryId == repository.githubRepositoryId ||
          entry.repository.source.identity == repository.source.identity) {
        throw StateError('Conflicting repository identity requires separate review');
      }
    }
    return null;
  }

  Future<StoredExtensionInventory> _replace(StoredExtensionInventory expected,
      ExtensionInventoryEntry entry) => inventory.save(ExtensionInventory([
        ...expected.inventory.entries.where((e) => !e.repository.matches(entry.repository)),
        entry,
      ]), expected: expected);

  /// A fresh catalogue and independently checked GitHub identity are supplied
  /// by trusted native callers; these inputs must never come from page JS.
  /// Exact candidate approval is required for every installation in this
  /// foundation, even for updates. New packages stay disabled.
  Future<StoredExtensionInventory> installDisabled({
    required StoredExtensionInventory expected,
    required StagedExtensionPackage staged,
    required ExtensionPackageIdentity approvedCandidate,
    required ExtensionRepositoryIdentity verifiedRepository,
    required ExtensionCatalogueSnapshot freshCatalogue,
    required ExtensionUpdateChannel channel,
    required int hostApi,
    required int androidSdk,
    required Set<String> supportedPermissions,
    required bool acknowledgedUnofficial,
    required DateTime now,
  }) async {
    final manifest = staged.manifest;
    final source = manifest.repository;
    final identity = manifest.identity;
    if (!source.matches(verifiedRepository) || !identity.matches(approvedCandidate)) {
      throw StateError('Exact package approval or source identity missing');
    }
    final age = now.difference(freshCatalogue.checkedAt);
    if (!freshCatalogue.fresh || age.isNegative || age > const Duration(minutes: 5)) {
      throw StateError('Fresh catalogue verification required');
    }
    final listed = freshCatalogue.registry.findExact(source);
    if (listed != null) {
      if (!listed.matchesManagedCompatibility(verifiedRepository: verifiedRepository,
          channel: channel, hostApi: hostApi, androidSdk: androidSdk,
          updating: _find(expected, source)?.installed != null)) {
        throw StateError('Listed extension is not approved for this host/channel');
      }
    } else {
      if (freshCatalogue.registry.entries.any((e) =>
          e.repository.githubRepositoryId == source.githubRepositoryId ||
          e.repository.source.identity == source.source.identity) ||
          !acknowledgedUnofficial) {
        throw StateError('Conflicting source or missing unofficial acknowledgement');
      }
    }
    final previous = _find(expected, source);
    if (previous?.installed?.matches(identity) == true) {
      throw StateError('This package is already installed');
    }
    // Ensure a stale snapshot cannot cause a move before an obvious conflict.
    if ((await inventory.load()).revision != expected.revision) {
      throw StateError('Inventory changed; reload before installing');
    }
    final staging = staged.directory.absolute;
    await _directory(stagingRoot);
    if (staging.parent.path != stagingRoot.absolute.path ||
        !staging.path.split(Platform.pathSeparator).last.startsWith('package-')) {
      throw StateError('Package is outside the host staging directory');
    }
    await verifyPackage(staging, source, identity, hostApi: hostApi,
        supportedPermissions: supportedPermissions);
    final destination = _packageDirectory(source, identity);
    await destination.parent.create(recursive: true);
    await _directory(Directory('${root.path}/packages'));
    await _directory(destination.parent);
    final type = await FileSystemEntity.type(destination.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      await staging.rename(destination.path);
    } else if (type != FileSystemEntityType.directory) {
      throw const FormatException('Unsafe package destination');
    }
    await verifyInstalled(source, identity, hostApi: hostApi,
        supportedPermissions: supportedPermissions);
    // If the inventory CAS fails, the verified directory remains an orphan,
    // never an installed or executable package. No uncertain-write replay.
    return _replace(expected, ExtensionInventoryEntry(repository: source,
        channel: channel, enabled: false,
        automaticUpdates: previous?.automaticUpdates ?? true,
        sourceApproved: true, approvedPermissions: identity.requestedPermissions,
        installed: identity, previous: previous?.installed));
  }

  Future<StoredExtensionInventory> rollbackDisabled({
    required StoredExtensionInventory expected,
    required ExtensionRepositoryIdentity repository,
    required ExtensionPackageIdentity approvedCandidate,
    required int hostApi,
    required Set<String> supportedPermissions,
  }) async {
    final entry = _find(expected, repository);
    final previous = entry?.previous;
    if (entry == null || previous == null || !previous.matches(approvedCandidate)) {
      throw StateError('Explicit approval of the exact rollback package required');
    }
    await verifyInstalled(repository, previous, hostApi: hostApi,
        supportedPermissions: supportedPermissions);
    return _replace(expected, ExtensionInventoryEntry(repository: repository,
        channel: entry.channel, enabled: false,
        automaticUpdates: entry.automaticUpdates, sourceApproved: true,
        approvedPermissions: previous.requestedPermissions, installed: previous,
        previous: entry.installed));
  }

  /// Forget the active package pointer and approval, not the user's data.
  /// Physical cleanup is separate and must reconcile all retained references.
  Future<StoredExtensionInventory> uninstall({
    required StoredExtensionInventory expected,
    required ExtensionRepositoryIdentity repository,
  }) async {
    final entry = _find(expected, repository);
    if (entry?.installed == null) throw StateError('Extension is not installed');
    return _replace(expected, ExtensionInventoryEntry(repository: repository,
        channel: entry!.channel, automaticUpdates: entry.automaticUpdates));
  }
}
