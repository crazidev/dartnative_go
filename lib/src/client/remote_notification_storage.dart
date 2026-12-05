import 'package:dartnative_shared_preferences/dartnative_shared_preferences.dart';

/// Whether dev-server pushes also raise a native OS notification.
///
/// Off by default so the first launch never shows a permission prompt. Turning
/// it on asks for notification permission; the in-app banner still shows
/// regardless, so a denied permission does not hide pushes while foregrounded.
class RemoteNotificationStorage {
  static const String kStorageKey = 'dartnative_go_remote_notifications';

  static SharedPreferences? _prefs;
  static bool? _memoryEnabled;

  static Future<bool> loadEnabled() async {
    final cached = _memoryEnabled;
    if (cached != null) return cached;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final enabled = prefs.getBool(kStorageKey) ?? false;
      _memoryEnabled = enabled;
      return enabled;
    } catch (_) {
      return _memoryEnabled ?? false;
    }
  }

  static bool get currentEnabled => _memoryEnabled ?? false;

  static Future<void> saveEnabled(bool enabled) async {
    _memoryEnabled = enabled;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      await prefs.setBool(kStorageKey, enabled);
    } catch (_) {}
  }

  static void resetForTesting([bool? initialEnabled]) {
    _memoryEnabled = initialEnabled;
    _prefs = null;
  }
}
