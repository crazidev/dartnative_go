import 'package:dartnative_shared_preferences/dartnative_shared_preferences.dart';

/// Persists whether the in-app "Agent is working" banner is shown.
///
/// The dev server keeps deferring reloads while an agent task is active; this
/// setting only controls the on-device notice. Mirrors [RuntimeModeStorage]:
/// survives restarts and relaunches, falls back to enabled when storage is
/// unavailable (e.g. headless host tests).
class AgentBannerStorage {
  static const String kStorageKey = 'dartnative_go_agent_banner_enabled';

  static SharedPreferences? _prefs;
  static bool? _memoryEnabled;

  /// Loads the persisted setting, defaulting to enabled.
  static Future<bool> loadEnabled() async {
    final cached = _memoryEnabled;
    if (cached != null) return cached;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final saved = prefs.getBool(kStorageKey);
      final enabled = saved ?? true;
      _memoryEnabled = enabled;
      return enabled;
    } catch (_) {
      return _memoryEnabled ?? true;
    }
  }

  /// Synchronous getter for the currently known setting, or enabled.
  static bool get currentEnabled => _memoryEnabled ?? true;

  /// Persists [enabled] and updates the in-memory cache immediately.
  static Future<void> saveEnabled(bool enabled) async {
    _memoryEnabled = enabled;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      await prefs.setBool(kStorageKey, enabled);
    } catch (_) {}
  }

  /// Reset in-memory cache and prefs (for test isolation).
  static void resetForTesting([bool? initialEnabled]) {
    _memoryEnabled = initialEnabled;
    _prefs = null;
  }
}
