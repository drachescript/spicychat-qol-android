import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/extension_host_policy.dart';
import 'package:spicychat_qol_app/services/extension_inventory.dart';
import 'package:spicychat_qol_app/services/extension_package_staging.dart';

void main() {
  final repository = ExtensionRepositoryIdentity(
      ExtensionSource.fromGitHub('https://github.com/test/package'), 42);
  final content = utf8.encode('console.log("test");');
  Map<String, dynamic> manifest() => {
    'schemaVersion':1, 'repository':'test/package', 'repositoryId':42,
    'version':'1.0.0', 'hostApi':1, 'permissions':['storage.local'],
    'files':[{'path':'src/main.js','bytes':content.length,
        'sha256':sha256.convert(content).toString()}],
    'contentScripts':['src/main.js'], 'styles':[],
  };
  ExtensionPackageManifest parse(Map<String,dynamic> value) {
    final bytes = utf8.encode(jsonEncode(value));
    return ExtensionPackageManifest.parse(bytes, repository:repository,
        commit:List.filled(40,'a').join(), expectedManifestSha256:sha256.convert(bytes).toString(),
        supportedHostApi:1, supportedPermissions:{'storage.local'});
  }
  test('reject unsafe paths and mismatched native permissions', () {
    expect(parse(manifest()).scripts,['src/main.js']);
    for(final path in ['../escape.js','/root.js','src//main.js','src/../../a.js','src/CON.js','src/.hidden.js','src\\main.js']){
      final value=manifest();
      (value['files'] as List).first['path']=path;
      value['contentScripts']=[path];
      expect(()=>parse(value),throwsFormatException);
    }
    expect(()=>parse(manifest()..['permissions']=['identity.oauth']),throwsFormatException);
    expect(()=>parse(manifest()..['repositoryId']=43),throwsFormatException);
    expect(()=>parse(manifest()..['contentScripts']=['unknown.js']),throwsFormatException);
  });

  test('staging verifies bytes, never activates and removes failed staging', () async {
    final root=await Directory.systemTemp.createTemp('extension-stage-');
    try {
      final raw=utf8.encode(jsonEncode(manifest()));
      final stager=ExtensionPackageStager(root);
      Future<StagedExtensionPackage> stage(List<int> bytes) => stager.stage(
          rawManifest:raw,repository:repository,commit:List.filled(40,'a').join(),
          manifestSha256:sha256.convert(raw).toString(),hostApi:1,
          supportedPermissions:{'storage.local'},readFile:(_,_) async=>bytes,
          verifyIdentity:() async=>repository);
      await expectLater(stage([1,2,3]),throwsFormatException);
      expect(await root.list().length,0);
      final staged=await stage(content);
      expect(await File('${staged.directory.path}/src/main.js').readAsBytes(),content);
      expect(await root.list().length,1);
    } finally { await root.delete(recursive:true); }
  });
}
