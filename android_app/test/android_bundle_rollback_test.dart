import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spicychat_qol_app/services/qol_update_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel=MethodChannel('plugins.flutter.io/path_provider');
  late Directory support;
  late Directory root;
  setUp(() async {
    support=await Directory.systemTemp.createTemp('qol-integration-');
    root=Directory('${support.path}/qol_updates');
    await root.create();
    SharedPreferences.setMockInitialValues({'fixture.user.preference':'keep'});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel,(call) async=>support.path);
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel,null);
    await support.delete(recursive:true);
  });
  Future<void> bundle(String name,String version,{bool corrupt=false}) async {
    final d=Directory('${root.path}/$name');
    await d.create(recursive:true);
    final contents=<String,String>{
      'manifest.json':jsonEncode({'version':version,'content_scripts':[{'js':['content/fixture.js']}]}),
      'options.html':'<!doctype html><title>fixture</title>',
      'content/fixture.js':'// fixture $version',
    };
    final hashes=<String,String>{};
    for(final entry in contents.entries){
      final file=File('${d.path}/${entry.key}');
      await file.parent.create(recursive:true);
      await file.writeAsString(entry.value);
      hashes[entry.key]=sha256.convert(utf8.encode(entry.value)).toString();
    }
    if(corrupt) await File('${d.path}/content/fixture.js').writeAsString('tampered');
    await File('${d.path}/metadata.json').writeAsString(jsonEncode({
      'schemaVersion':2,'version':version,'sha':version=='0.3.19'?List.filled(40,'a').join():List.filled(40,'b').join(),
      'runtimeJs':['content/fixture.js'],'runtimeCss':[],'webResources':[],
      'optionsFiles':['options.html'],'fileHashes':hashes,
    }));
  }
  test('corrupt active bundle recovers verified previous at startup',() async {
    await bundle('previous','0.3.19');
    await bundle('current','0.3.20',corrupt:true);
    final s=QolUpdateService();addTearDown(s.dispose);
    await s.init();
    expect(s.hasDownloadedBundle,isTrue);expect(s.activeVersion,'0.3.19');
    expect(await s.readDownloadedText('content/fixture.js'),'// fixture 0.3.19');
    expect((await SharedPreferences.getInstance()).getString('fixture.user.preference'),'keep');
  });
  test('explicit rollback restores previous and retains preferences',() async {
    await bundle('previous','0.3.19');
    await bundle('current','0.3.20');
    final s=QolUpdateService();addTearDown(s.dispose);await s.init();
    expect(s.activeVersion,'0.3.20');
    expect(await s.rollbackToPrevious(),isTrue);
    expect(s.activeVersion,'0.3.19');
    expect(await s.readDownloadedText('content/fixture.js'),'// fixture 0.3.19');
    expect((await SharedPreferences.getInstance()).getString('fixture.user.preference'),'keep');
  });
  test('repeated recovery retains a verified downloaded bundle',() async {
    await bundle('previous','0.3.19');
    await bundle('current','0.3.20');
    final s=QolUpdateService();addTearDown(s.dispose);await s.init();
    final first=s.restoreWorkingBundle();
    await expectLater(s.restoreWorkingBundle(), throwsStateError);
    expect(await first,isTrue);
    expect(await s.restoreWorkingBundle(),isTrue);
    expect(s.activeVersion,'0.3.19');
    expect(await s.readDownloadedText('content/fixture.js'),'// fixture 0.3.19');
  });
  test('corrupt previous and current fail closed to immutable APK bundle',() async {
    await bundle('previous','0.3.19',corrupt:true);
    await bundle('current','0.3.20',corrupt:true);
    final s=QolUpdateService();addTearDown(s.dispose);await s.init();
    expect(s.hasDownloadedBundle,isFalse);expect(s.activeSha,isEmpty);
    expect(await s.readDownloadedText('content/fixture.js'),isNull);
    expect((await SharedPreferences.getInstance()).getString('fixture.user.preference'),'keep');
  });
}
