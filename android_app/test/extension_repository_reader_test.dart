import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/extension_host_policy.dart';
import 'package:spicychat_qol_app/services/extension_repository_reader.dart';

void main() {
  test('public repository identity is bound to name and numeric ID', () {
    final source = ExtensionSource.fromGitHub('https://github.com/OnyxMizuna/SAI-Toolkit');
    final base = <String, dynamic>{'id': 1091065264, 'full_name': 'OnyxMizuna/SAI-Toolkit',
        'private': false, 'disabled': false, 'html_url': 'https://github.com/OnyxMizuna/SAI-Toolkit'};
    expect(ExtensionRepositoryReader.parseIdentity(utf8.encode(jsonEncode(base)), source)
        .githubRepositoryId, 1091065264);
    for (final change in [
      {'private': true}, {'disabled': true}, {'id': '1091065264'},
      {'full_name': 'other/project'}, {'html_url': 'https://example.com/OnyxMizuna/SAI-Toolkit'},
    ]) {
      expect(() => ExtensionRepositoryReader.parseIdentity(
          utf8.encode(jsonEncode({...base, ...change})), source), throwsFormatException);
    }
  });
}
