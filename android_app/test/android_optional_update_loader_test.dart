import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/qol_update_service.dart';

void main() {
  test('download verifier accepts exact bundled loader and rejects altered source', () {
    final source = File('assets/js/on-demand-modules.js').readAsStringSync();
    final block = RegExp(r'const MODULES\s*=\s*Object\.freeze\(\{([\s\S]*?)\}\);')
        .firstMatch(source)!.group(1)!;
    final paths = RegExp(r'"[^"]+"\s*:\s*"(content/[A-Za-z0-9_./-]+\.js)"')
        .allMatches(block).map((m) => m.group(1)!).toList();
    expect(paths, isNotEmpty);
    Map<String, dynamic> manifest(List<String> resources) => {
      'content_scripts': [{'js': ['content/on-demand-modules.js']}],
      'web_accessible_resources': [{'resources': resources}],
    };
    expect(QolUpdateService.checkOptionalLoaderCompatibility(manifest(paths), source),
        paths.toSet());
    expect(() => QolUpdateService.checkOptionalLoaderCompatibility(
        manifest(paths), '$source\n// unreviewed modification'), throwsStateError);
    expect(() => QolUpdateService.checkOptionalLoaderCompatibility(
        manifest(paths.skip(1).toList()), source), throwsStateError);
  });
}
