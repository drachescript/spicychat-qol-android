import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spicychat_qol_app/services/standalone_mode.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('standalone is opt-in and preserves unrelated legacy preferences', () async {
    SharedPreferences.setMockInitialValues({'legacy-qol-data':'keep'});
    expect(await StandaloneMode.selected(),isFalse);
    await StandaloneMode.select(true);
    expect(await StandaloneMode.selected(),isTrue);
    expect((await SharedPreferences.getInstance()).getString('legacy-qol-data'),'keep');
    await StandaloneMode.select(false);
    expect(await StandaloneMode.selected(),isFalse);
    expect((await SharedPreferences.getInstance()).getString('legacy-qol-data'),'keep');
  });
}
