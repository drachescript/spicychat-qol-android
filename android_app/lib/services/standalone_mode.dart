import 'package:shared_preferences/shared_preferences.dart';

/// Development-only opt-in. Read once at process startup; never change the
/// current WebView runtime or migrate/delete a legacy installation.
class StandaloneMode {
  static const preferenceKey = 'android.dev.standalonePreview';

  static Future<bool> selected() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(preferenceKey) ?? false;
  }

  static Future<void> select(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(preferenceKey, enabled)) {
      throw StateError('Could not save next-startup runtime selection');
    }
  }
}
