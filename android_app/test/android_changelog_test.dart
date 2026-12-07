import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/screens/android_changelog_screen.dart';
void main() {
  test('Android notes preserve version order and searchable history', () {
    final rows = AndroidReleaseNote.parse('# Android\n## v0.1.72+150\n### Performance\n- Deferred panels\n## 0.1.70\n- Storage safety\n## 0.1.0\n- First release');
    expect(rows.length,3);
    expect(rows.first.title,'v0.1.72+150');
    expect(rows[1].title,'0.1.70');
    expect(rows.first.matches('deferred'),isTrue);
    expect(rows[1].matches('storage safety'),isTrue);
    expect(rows.last.matches('first release'),isTrue);
  });
}
