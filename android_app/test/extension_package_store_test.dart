import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/extension_host_policy.dart';
import 'package:spicychat_qol_app/services/extension_inventory.dart';
import 'package:spicychat_qol_app/services/extension_inventory_store.dart';
import 'package:spicychat_qol_app/services/extension_package_staging.dart';
import 'package:spicychat_qol_app/services/extension_package_store.dart';
import 'package:spicychat_qol_app/services/extension_scoped_storage.dart';
import 'package:spicychat_qol_app/services/extension_storage_session.dart';
import 'package:spicychat_qol_app/services/official_extension_catalogue.dart';
import 'package:spicychat_qol_app/services/official_extension_registry.dart';

void main() {
  test('disabled install, rollback, stale writes and uninstall retain isolated data', () async {
    final root = await Directory.systemTemp.createTemp('package-store-');
    try {
      final store = ExtensionPackageStore(root);
      final repo = ExtensionRepositoryIdentity(
          ExtensionSource.fromGitHub('https://github.com/test/package'), 42);
      final now = DateTime.utc(2026,12,15);
      final registry = OfficialExtensionRegistry.parse(
          File('test/fixtures/official_extension_registry.json').readAsBytesSync());
      final fresh = ExtensionCatalogueSnapshot(registry, now, fresh: true);
      Future<StagedExtensionPackage> stage(String version, String letter, {List<String> permissions = const ['storage.local']}) async {
        final code = utf8.encode('console.log("$version");');
        final raw = utf8.encode(jsonEncode({
          'schemaVersion':1,'repository':'test/package','repositoryId':42,
          'version':version,'hostApi':1,'permissions':permissions,
          'files':[{'path':'main.js','bytes':code.length,'sha256':sha256.convert(code).toString()}],
          'contentScripts':['main.js'],'styles':[],
        }));
        return ExtensionPackageStager(store.stagingRoot).stage(
            rawManifest:raw,repository:repo,commit:List.filled(40,letter).join(),
            manifestSha256:sha256.convert(raw).toString(),hostApi:1,
            supportedPermissions:{'storage.local'},readFile:(_,_) async=>code,
            verifyIdentity:() async=>repo);
      }
      final empty = await store.inventory.load();
      final a = await stage('1.0.0','a');
      Future<StoredExtensionInventory> install(StoredExtensionInventory expected, StagedExtensionPackage pkg,
          {bool acknowledgement = true}) => store.installDisabled(
          expected:expected,staged:pkg,approvedCandidate:pkg.manifest.identity,
          verifiedRepository:repo,freshCatalogue:fresh,
          channel:ExtensionUpdateChannel.stable,hostApi:1,androidSdk:34,
          supportedPermissions:{'storage.local'},acknowledgedUnofficial:acknowledgement,now:now);
      await expectLater(install(empty,a,acknowledgement:false),throwsStateError);
      final first = await install(empty,a);
      expect(first.inventory.entries.single.enabled,false);
      var live = true;
      var safe = false;
      Future<ExtensionStorageSession> open() => ExtensionStorageSession.open(
          packages:store,repository:repo,identity:a.manifest.identity,
          hostApi:1,supportedPermissions:{'storage.local'},
          authenticatedContextCurrent:()=>live,safeMode:()=>safe);
      await expectLater(open(),throwsStateError);
      // Fixture-only activation: production runtime is not yet wired.
      final enabled = await store.inventory.save(ExtensionInventory([
        ExtensionInventoryEntry(repository:repo,sourceApproved:true,
            enabled:true,approvedPermissions:{'storage.local'},
            installed:a.manifest.identity),
      ]),expected:first);
      final session = await open();
      final initialData = await session.read();
      await session.replace({'session-data':true},expected:initialData);
      safe = true;
      await expectLater(session.read(),throwsStateError);
      safe = false;
      live = false;
      await expectLater(session.read(),throwsStateError);
      live = true;
      session.revoke();
      await expectLater(session.read(),throwsStateError);
      final ready = await store.inventory.save(first.inventory,expected:enabled);
      await expectLater(open(),throwsStateError);
      final b = await stage('1.1.0','b');
      await expectLater(install(empty,b),throwsStateError);
      final second = await install(ready,b);
      expect(second.inventory.entries.single.previous?.version,'1.0.0');
      final rolled = await store.rollbackDisabled(expected:second,repository:repo,
          approvedCandidate:a.manifest.identity,hostApi:1,supportedPermissions:{'storage.local'});
      expect(rolled.inventory.entries.single.installed?.version,'1.0.0');
      final data = ExtensionScopedStorage(root,repo);
      await data.replace({'preserve':true},expected:await data.load());
      final removed = await store.uninstall(expected:rolled,repository:repo);
      expect(removed.inventory.entries.single.installed,isNull);
      expect(removed.inventory.entries.single.sourceApproved,false);
      expect(removed.inventory.due(now),isEmpty);
      expect((await data.load()).values['preserve'],true);
      final noGrants = await stage('1.2.0','c',permissions: const []);
      final installed = await install(removed,noGrants);
      expect(installed.inventory.entries.single.enabled,false);
      final runtime = await store.readRuntimeScript(repo,noGrants.manifest.identity,
          hostApi:1,supportedPermissions:const {});
      expect(runtime,contains('console.log("1.2.0")'));
      final active = await store.setEnabled(expected:installed,repository:repo,enabled:true);
      expect(active.inventory.entries.single.enabled,true);
      await expectLater(store.setEnabled(expected:installed,repository:repo,enabled:false),
          throwsStateError);
      final inactive = await store.setEnabled(expected:active,repository:repo,enabled:false);
      expect(inactive.inventory.entries.single.enabled,false);
      await expectLater(store.readRuntimeScript(repo,a.manifest.identity,
          hostApi:1,supportedPermissions:const {}),throwsFormatException);
    } finally { await root.delete(recursive:true); }
  });
}
