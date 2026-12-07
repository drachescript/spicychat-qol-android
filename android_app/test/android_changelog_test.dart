import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/screens/android_changelog_screen.dart';
void main() {
  test('Android notes keep historical and development entries separate and searchable', () {
    final rows = AndroidReleaseNote.parse('# Android\n## Unreleased — v0.1.71+149\n### Performance\n- Deferred panels\n## 0.1.70\n- Storage safety\n## 0.1.0\n- First release');
    expect(rows.length,3);
    expect(rows.first.unreleased,isTrue);
    expect(rows[1].unreleased,isFalse);
    expect(rows.first.matches('deferred'),isTrue);
    expect(rows[1].matches('storage safety'),isTrue);
    expect(rows.last.matches('first release'),isTrue);
  });
}
