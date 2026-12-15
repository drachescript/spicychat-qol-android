import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/extension_host_policy.dart';
import 'package:spicychat_qol_app/services/extension_inventory.dart';
import 'package:spicychat_qol_app/services/extension_inventory_store.dart';
import 'package:spicychat_qol_app/services/extension_update_discovery.dart';
import 'package:spicychat_qol_app/services/official_extension_catalogue.dart';
import 'package:spicychat_qol_app/services/official_extension_registry.dart';

void main() {
  final repository = ExtensionRepositoryIdentity(
      ExtensionSource.fromGitHub('https://github.com/test/package'),42);
  final commit = List.filled(40,'b').join();
  final installed = ExtensionPackageIdentity(version:'1.0.0',commit:List.filled(40,'a').join(),
      sha256:List.filled(64,'a').join(),hostApi:1,requestedPermissions:{'storage.local'});
  ExtensionInventoryEntry entry({bool auto = true}) => ExtensionInventoryEntry(
      repository:repository,sourceApproved:true,automaticUpdates:auto,
      approvedPermissions:{'storage.local'},installed:installed);
  final code = utf8.encode('console.log("test");');
  final manifest = utf8.encode(jsonEncode({
    'schemaVersion':1,'repository':'test/package','repositoryId':42,
    'version':'1.1.0','hostApi':1,'permissions':['storage.local'],
    'files':[{'path':'main.js','bytes':code.length,'sha256':sha256.convert(code).toString()}],
    'contentScripts':['main.js'],'styles':[],
  }));
  final registry = OfficialExtensionRegistry.parse(
      File('test/fixtures/official_extension_registry.json').readAsBytesSync());

  test('stable discovery pins exact tag and manifest, rejects changed ref', () async {
    var references = 0;
    var mutate = false;
    final service = ExtensionUpdateDiscovery(verifier:(_) async => repository,
        reader:(uri,{required maxBytes}) async {
          if (uri.host == 'raw.githubusercontent.com') {
            expect(uri.path,'/test/package/$commit/android-extension.json');
            return manifest;
          }
          if (uri.path.endsWith('/releases/latest')) {
            return utf8.encode(jsonEncode({'draft':false,'prerelease':false,'tag_name':'v1.1.0'}));
          }
          expect(uri.path.endsWith('/git/ref/tags/v1.1.0'),isTrue);
          references++;
          return utf8.encode(jsonEncode({'ref':'refs/tags/v1.1.0','object':{
            'type':'commit','sha':mutate && references.isEven ? installed.commit : commit}}));
        });
    Future<ExtensionDiscoveredUpdate?> discover() => service.discover(entry:entry(),
        catalogue:ExtensionCatalogueSnapshot(registry,DateTime.now().toUtc(),fresh:true),
        hostApi:1,androidSdk:34,supportedPermissions:{'storage.local'},isCurrent:()=>true);
    final candidate = await discover();
    expect(candidate?.manifest.identity.commit,commit);
    expect(candidate?.requiresPermissionReview,false);
    mutate = true;
    await expectLater(discover(),throwsStateError);
  });

  test('installed disabled entries check on foreground; failure does not mark success', () async {
    final root = await Directory.systemTemp.createTemp('extension-update-');
    try {
      final store = ExtensionInventoryStore(root);
      var time = DateTime.utc(2026,12,15);
      var calls = 0;
      var fails = true;
      final scheduler = ExtensionUpdateCoordinator(store, (entry,current) async {
        calls++;
        if(fails) throw StateError('offline');
        return null;
      },clock:()=>time);
      Future<ExtensionCheckOutcome?> run({bool visible=true,bool safe=false}) =>
          scheduler.checkNext(foreground:()=>visible,safeMode:()=>safe);
      final empty=await store.load();
      expect(await run(),isNull);
      await store.save(ExtensionInventory([entry()]),expected:empty);
      expect(await run(visible:false),isNull);
      expect(await run(safe:true),isNull);
      expect(calls,0);
      expect((await run())?.successful,false);
      expect((await store.load()).inventory.entries.single.lastSuccessfulCheck,isNull);
      expect(await run(),isNull);
      time=time.add(const Duration(minutes:31));
      fails=false;
      expect((await run())?.successful,true);
      expect((await store.load()).inventory.entries.single.lastSuccessfulCheck,time);
      expect(await run(),isNull);
      time=time.add(const Duration(hours:12));
      expect((await run())?.successful,true);
      final old=await store.load();
      await store.save(ExtensionInventory([entry(auto:false)]),expected:old);
      expect(await run(),isNull);
      expect(calls,3);
    } finally { await root.delete(recursive:true); }
  });
}
