import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spicychat_qol_app/services/android_report_links.dart';
import 'package:spicychat_qol_app/services/settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const a = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  const b = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
  test('only trusted listing routes and explicit Options actions', () {
    for (final route in ['/', '/discover', '/en/search-chatbot', '/de-ch/creator/test', '/recommended-bots']) {
      expect(AndroidReportLinks.permits(AndroidReportLinks.addType,Uri.parse('https://spicychat.ai$route')),isTrue);
    }
    for (final url in ['https://evil.test/discover','https://spicychat.ai/chat/$a','https://spicychat.ai/discover?dsQolBotStatusWorker=1']) {
      expect(AndroidReportLinks.permits(AndroidReportLinks.addType,Uri.parse(url)),isFalse);
    }
    expect(AndroidReportLinks.permitsOptions(AndroidReportLinks.addType),isFalse);
    expect(AndroidReportLinks.permitsOptions(AndroidReportLinks.clearType),isTrue);
  });
  test('dedupe, malformed store and no unsupported mutation', () {
    final first = AndroidReportLinks.apply(null,{'type':AndroidReportLinks.addType,'id':a.toUpperCase()});
    final rows = jsonDecode(first['encoded'] as String);
    expect(rows,['https://spicychat.ai/chatbot/$a']);
    expect(AndroidReportLinks.apply(rows,{'type':AndroidReportLinks.addType,'id':a})['added'],isFalse);
    expect(AndroidReportLinks.apply(rows,{'type':AndroidReportLinks.addType,'id':'bad'})['ok'],isFalse);
    expect(() => AndroidReportLinks.apply({'bad':1},{'type':AndroidReportLinks.clearType}),throwsFormatException);
  });
  test('concurrent adds, clear and ownership fences use one durable lane', () async {
    final dir = await Directory.systemTemp.createTemp('qol-report-links-');
    final settings = SettingsService(storageDirectoryForTests:dir);
    try {
      SharedPreferences.setMockInitialValues({});
      await settings.init();
      await settings.storageSet({'dsSettingV1:enableReportLinkCollector':true});
      final result = await Future.wait([a,b].map((id) => settings.androidReportLinks({'type':AndroidReportLinks.addType,'id':id},current:()=>true)));
      expect(result.every((r)=>r['ok']==true),isTrue);
      final read = await settings.androidReportLinks({'type':AndroidReportLinks.getType},current:()=>true);
      expect(read['count'],2);
      expect((await settings.androidReportLinks({'type':AndroidReportLinks.clearType},current:()=>false))['ok'],isFalse);
      expect((await settings.androidReportLinks({'type':AndroidReportLinks.clearType},current:()=>true))['ok'],isTrue);
      expect((await settings.androidReportLinks({'type':AndroidReportLinks.getType},current:()=>true))['count'],0);
    } finally { settings.dispose(); await dir.delete(recursive:true); }
  });
}
