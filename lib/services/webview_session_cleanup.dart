import 'package:shared_preferences/shared_preferences.dart';

/// WebView cookies are shared by the login screens on each platform.
/// This marker survives a closed route or a failed native cleanup.
class WebviewSessionCleanup {
  static const _key = 'login_webview_clear_on_next_open';

  static Future<bool> isPending() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs.getBool(_key) ?? false;
  }

  static Future<void> markPending() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_key, true)) {
      throw StateError('无法记录 WebView 会话清理状态');
    }
  }

  static Future<void> markComplete() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove(_key)) {
      throw StateError('无法更新 WebView 会话清理状态');
    }
  }
}
