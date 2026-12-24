import 'dart:io';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'extension_package_store.dart';
import 'extension_inventory.dart';
import 'extension_inventory_store.dart';
import 'extension_update_discovery.dart';
import 'official_extension_catalogue.dart';

/// Only native isolated-world content scripts and styles are enabled in API 1.
/// Privileged permissions are rejected rather than emulated in the page world.
class ExtensionRuntime {
  static const hostApi = 1;
  static const supportedPermissions = <String>{};
  static const safeModeKey = 'android.dev.extensionSafeMode';
  static const channel = MethodChannel('uk.drache.spicychatqol/extension_host');

  static Future<ExtensionPackageStore> packages() async {
    final root = await getApplicationSupportDirectory();
    return ExtensionPackageStore(Directory('${root.path}/optional-extensions'));
  }

  static bool _safeModeActive = false;
  static bool get safeModeActive => _safeModeActive;

  static Future<bool> safeMode() async {
    _safeModeActive = (await SharedPreferences.getInstance()).getBool(safeModeKey) ?? false;
    return _safeModeActive;
  }

  static Future<void> setSafeMode(bool value) async {
    if (!await (await SharedPreferences.getInstance()).setBool(
      safeModeKey,
      value,
    )) {
      throw StateError('Safe mode preference not saved');
    }
    _safeModeActive = value;
  }

  static Future<int> androidSdk() async =>
      await channel.invokeMethod<int>('sdk') ?? 0;

  static Future<bool> isolatedWorldAvailable() async =>
      await channel.invokeMethod<bool>('supported') ?? false;

  static Future<String> stateFingerprint() async {
    final store = await packages();
    final snapshot = await store.inventory.load();
    return _fingerprint(snapshot, await safeMode());
  }

  static String _fingerprint(StoredExtensionInventory snapshot, bool safe) =>
      jsonEncode([
        safe,
        for (final entry in snapshot.inventory.entries)
          if (entry.eligibleForRuntime(
            safeMode: safe,
            supportedHostApi: hostApi,
          ))
            {
              'repository': entry.repository.source.identity,
              'id': entry.repository.githubRepositoryId,
              'package': entry.installed!.toJson(),
            },
      ]);

  static Future<ExtensionUpdateCoordinator> coordinator() async {
    final store = await packages();
    final catalogue = OfficialExtensionCatalogue(store.root);
    final discovery = ExtensionUpdateDiscovery();
    return ExtensionUpdateCoordinator(store.inventory, (entry, current) async {
      if (!current() || await safeMode()) {
        throw StateError('Extension check paused');
      }
      return discovery.discover(
        entry: entry,
        catalogue: await catalogue.refresh(),
        hostApi: hostApi,
        androidSdk: await androidSdk(),
        supportedPermissions: supportedPermissions,
        isCurrent: current,
      );
    });
  }

  /// A failure prevents all optional injection, not a page-world fallback.
  static Future<List<String>> prepare() async {
    if (await safeMode()) return const [];
    final store = await packages();
    final snapshot = await store.inventory.load();
    final active = snapshot.inventory.entries
        .where(
          (entry) => entry.eligibleForRuntime(
            safeMode: false,
            supportedHostApi: hostApi,
          ),
        )
        .toList();
    if (active.isEmpty) return const [];
    if (active.length > 8 || !await isolatedWorldAvailable()) {
      throw StateError('Isolated extension runtime unavailable');
    }
    final scripts = <String>[];
    var chars = 0;
    for (final entry in active) {
      final script = await store.readRuntimeScript(
        entry.repository,
        entry.installed!,
        hostApi: hostApi,
        supportedPermissions: supportedPermissions,
      );
      chars += script.length;
      if (chars > 2 * 1024 * 1024) {
        throw StateError('Combined extension script limit exceeded');
      }
      scripts.add(script);
    }
    if (_fingerprint(await store.inventory.load(), await safeMode()) !=
        _fingerprint(snapshot, false)) {
      throw StateError('Extension inventory changed during startup');
    }
    return List.unmodifiable(scripts);
  }

  static Future<StoredExtensionInventory> enable(
    ExtensionPackageStore store,
    StoredExtensionInventory expected,
    ExtensionInventoryEntry entry,
    bool enabled,
  ) async {
    if (enabled) {
      if (await safeMode() || !await isolatedWorldAvailable()) {
        throw StateError('Disable safe mode and use a supported WebView first');
      }
      final identity = entry.installed;
      if (identity == null ||
          !entry.sourceApproved ||
          !entry.approvedPermissions.containsAll(
            identity.requestedPermissions,
          )) {
        throw StateError('Package is not approved');
      }
      await store.readRuntimeScript(
        entry.repository,
        identity,
        hostApi: hostApi,
        supportedPermissions: supportedPermissions,
      );
    }
    return store.setEnabled(
      expected: expected,
      repository: entry.repository,
      enabled: enabled,
    );
  }
}
