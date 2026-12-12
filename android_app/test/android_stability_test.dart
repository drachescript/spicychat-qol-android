import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/android_storage_coordination.dart';
import 'package:spicychat_qol_app/services/app_log_service.dart';

void main() {
  test('bounded projection reuse, pressure and stale epoch', () {
    final c = AndroidProjectionReuse(maxChars: 8, maxEntries: 2);
    final epoch = c.epoch;
    c.put('a','1234',epoch);
    expect(c.lookup('a'),'1234');
    c.put('b','5678',epoch);
    c.put('c','9999',epoch);
    expect(c.lookup('a'),isNull);
    expect(c.chars,8);
    c.clear();
    c.put('old','late',epoch);
    expect(c.chars,0);
    expect(c.lookup('old'),isNull);
    c.put('big','123456789',c.epoch);
    expect(c.chars,0);
  });
  test('small text and large GZIP preserve redacted chronological lines', () async {
    final d = await Directory.systemTemp.createTemp('android-log-v178');
    try {
      final path='${d.path}/log';
      final stage='${d.path}/stage';
      await File('$path.1').writeAsString('old\n');
      await File(path).writeAsString('new Bearer private-token\n');
      final small=(await stageRedactedAndroidLog({'path':path,'stage':stage}))!;
      expect(small['gzip'],isFalse);
      expect(await File(stage).readAsString(),'old\nnew Bearer [redacted]\n');
      await File(stage).delete();
      final line=List.filled(1024,'x').join();
      final text=List.filled(1100,'$line\n').join();
      await File(path).writeAsString(text);
      final large=(await stageRedactedAndroidLog({'path':path,'stage':stage}))!;
      expect(large['gzip'],isTrue);
      final bytes=await File(stage).readAsBytes();
      expect(utf8.decode(gzip.decode(bytes)),'old\n$text');
      expect(large['bytes'],bytes.length);
    } finally { await d.delete(recursive:true); }
  });
}
