import 'package:dartnative_shared_preferences/dartnative_shared_preferences.dart';

import 'keep_alive_storage.dart';

/// Persists the master "Agentic remote control" toggle.
///
/// Off by default on a fresh install. If an existing user already had a
/// non-off [KeepAliveMode] persisted before this setting existed, [loadEnabled]
/// treats it as enabled so their existing setup keeps working.
class AgenticRemoteControlStorage {
  static const String kStorageKey = 'dartnative_go_agentic_remote_control';

  static SharedPreferences? _prefs;
  static bool? _memoryEnabled;

  static Future<bool> loadEnabled({KeepAliveMode? fallbackKeepAliveMode}) async {
    final cached = _memoryEnabled;
    if (cached != null) return cached;
    final defaultValue =
        fallbackKeepAliveMode != null &&
        fallbackKeepAliveMode != KeepAliveMode.off;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final stored = prefs.getBool(kStorageKey);
      final enabled = stored ?? defaultValue;
      _memoryEnabled = enabled;
      return enabled;
    } catch (_) {
      return _memoryEnabled ??= defaultValue;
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

/// Persists whether remote agents may capture a screenshot of the current app
/// window over the dev-server WebSocket.
///
/// Off by default for privacy.
class AllowScreenshotStorage {
  static const String kStorageKey = 'dartnative_go_allow_screenshot';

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

/// Persists whether runtime/console logs are forwarded to the dev server over
/// the live WebSocket.
///
/// Off by default; requires Agentic remote control to be enabled in Settings.
class ReadRuntimeLogsStorage {
  static const String kStorageKey = 'dartnative_go_read_runtime_logs';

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
