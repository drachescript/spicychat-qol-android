import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spicychat_qol_app/services/standalone_blocking.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'standalone rules are optional, durable and not legacy settings',
    () async {
      SharedPreferences.setMockInitialValues({
        'blockedBots': '{"ids":["existing"]}',
      });
      final old = await StandaloneBlocking.load();
      expect(old.enabled, false);
      const id = '12345678-1234-1234-1234-123456789abc';
      await const StandaloneBlocking(
        enabled: true,
        dim: true,
        inherit: false,
        rules: {
          'ids': [id],
          'words': [' Word ', 'word'],
        },
      ).save();
      final reopened = await StandaloneBlocking.load();
      expect(reopened.enabled, true);
      expect(reopened.dim, true);
      expect(reopened.rules['ids'], [id]);
      expect(reopened.rules['words'], ['word']);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('blockedBots'), '{"ids":["existing"]}');
      await expectLater(
        const StandaloneBlocking(
          rules: {
            'ids': ['bad'],
          },
        ).save(),
        throwsFormatException,
      );
      expect((await StandaloneBlocking.load()).rules['ids'], [id]);
    },
  );
}
