import 'package:flutter_test/flutter_test.dart';
import 'package:spicychat_qol_app/services/qol_update_service.dart';

void main() {
  test('stable fallback never falls below bundled or active version', () {
    expect(QolUpdateService.meetsVersionFloor('0.3.33', '0.3.34', null), isFalse);
    expect(QolUpdateService.meetsVersionFloor('0.3.34', '0.3.34', null), isTrue);
    expect(QolUpdateService.meetsVersionFloor('0.3.35', '0.3.34', '0.3.36'), isFalse);
    expect(QolUpdateService.meetsVersionFloor('0.3.36', '0.3.34', '0.3.35'), isTrue);
    expect(QolUpdateService.meetsVersionFloor('unknown', '0.3.34', null), isFalse);
  });

  Map<String, dynamic> release(String tag, {bool draft = false,
      bool prerelease = false}) => {
    'tag_name': tag, 'draft': draft, 'prerelease': prerelease,
  };

  test('stable release ordering is numeric, unique and excludes previews', () {
    expect(QolUpdateService.stableReleaseTags([
      release('v0.3.9'), release('v0.3.36'), release('v0.3.35'),
      release('v0.3.36'), release('v0.4.0', draft: true),
      release('v0.5.0', prerelease: true), release('dev-build'),
      null, {'tag_name': 'v9.0.0'},
    ]), ['v0.3.36', 'v0.3.35', 'v0.3.9']);
  });

  test('empty stable release window returns no candidates', () {
    expect(QolUpdateService.stableReleaseTags([]), isEmpty);
    expect(QolUpdateService.stableReleaseTags([
      release('v0.4.0', prerelease: true),
    ]), isEmpty);
  });
}
