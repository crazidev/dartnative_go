import 'package:dartnative_shared_preferences/dartnative_shared_preferences.dart';

/// Whether dev-server pushes are delivered as native local notifications.
///
/// On by default: pushes from `POST /agent/notify` have no in-app fallback, so
/// leaving this off would silently drop them. Permission is requested the
/// first time a push arrives (or when the DevTools switch is turned back on).
class RemoteNotificationStorage {
  static const String kStorageKey = 'dartnative_go_remote_notifications';

  static SharedPreferences? _prefs;
  static bool? _memoryEnabled;

  static Future<bool> loadEnabled() async {
    final cached = _memoryEnabled;
    if (cached != null) return cached;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final enabled = prefs.getBool(kStorageKey) ?? true;
      _memoryEnabled = enabled;
      return enabled;
    } catch (_) {
      return _memoryEnabled ?? true;
    }
  }

  static bool get currentEnabled => _memoryEnabled ?? true;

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
