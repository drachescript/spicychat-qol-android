import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/verified_qol_assets.dart';

void main() {
  late Directory dir;
  setUp(() async { dir = await Directory.systemTemp.createTemp('verified-qol-test-'); });
  tearDown(() async { await dir.delete(recursive: true); });
  test('verifies all files and returns only selected verified text', () async {
    final files = <String, String>{};
    final hashes = <String, String>{};
    for (final entry in {'manifest.json': '{}', 'content/loader.js': 'const x=1;', 'other.js': 'const y=2;'}.entries) {
      final file = File('${dir.path}/${files.length}');
      final bytes = utf8.encode(entry.value);
      await file.writeAsBytes(bytes);
      files[entry.key] = file.path;
      hashes[entry.key] = sha256.convert(bytes).toString();
    }
    final input = <String, dynamic>{'files': files, 'hashes': hashes, 'verify': true, 'cachePriority': ['manifest.json', 'content/loader.js']};
    expect(await verifyQolAssetFiles(input), {'manifest.json': '{}', 'content/loader.js': 'const x=1;'});
    await File(files['other.js']!).writeAsString('const y=3;');
    await expectLater(verifyQolAssetFiles(input), throwsFormatException);
    await File(files['other.js']!).delete();
    await expectLater(verifyQolAssetFiles(input), throwsA(isA<FileSystemException>()));
  });
  test('bounded cache, legacy files never cached as verified', () async {
    final files = <String, String>{};
    final hashes = <String, String>{};
    final raw = List<int>.filled(verifiedAssetItemLimit, 97);
    for (var i = 0; i < 8; i++) {
      final file = File('${dir.path}/$i');
      await file.writeAsBytes(raw);
      files['$i.js'] = file.path;
      hashes['$i.js'] = sha256.convert(raw).toString();
    }
    final input = <String, dynamic>{'files': files, 'hashes': hashes, 'verify': true, 'cachePriority': files.keys.toList()};
    final cache = await verifyQolAssetFiles(input);
    expect(cache, isNotEmpty);
    expect(cache.length, lessThan(files.length));
    expect(cache.entries.fold<int>(0, (sum, e) => sum + e.value.length * 2 + e.key.length * 2 + 128), lessThanOrEqualTo(verifiedAssetCacheLimit));
    expect(await verifyQolAssetFiles({...input, 'verify': false}), isEmpty);
  });
}
