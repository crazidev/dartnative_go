import 'package:dartnative_shared_preferences/dartnative_shared_preferences.dart';

/// Per-project visibility of the floating DevTools pill.
///
/// Hiding the pill for one project must not hide it for every project, so the
/// choice is stored as a set of project keys (the normalized dev-server URL).
/// A project is visible by default.
class DevtoolVisibilityStorage {
  static const String kStorageKey = 'dartnative_go_hidden_devtool_projects';

  static SharedPreferences? _prefs;
  static Set<String>? _hidden;

  /// Normalized key for [projectUrl] (no trailing slashes, no whitespace).
  static String keyFor(String projectUrl) {
    var key = projectUrl.trim();
    while (key.endsWith('/')) {
      key = key.substring(0, key.length - 1);
    }
    return key;
  }

  /// Loads the persisted hidden-project set into memory.
  static Future<Set<String>> loadHidden() async {
    final cached = _hidden;
    if (cached != null) return cached;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final hidden = Set<String>.of(
        (prefs.getStringList(kStorageKey) ?? const <String>[]).map(keyFor),
      );
      _hidden = hidden;
      return hidden;
    } catch (_) {
      return _hidden ?? <String>{};
    }
  }

  /// Whether the pill is hidden for [projectUrl]. False until [loadHidden]
  /// completes, so a project is visible by default.
  static bool isHidden(String projectUrl) {
    final key = keyFor(projectUrl);
    if (key.isEmpty) return false;
    return _hidden?.contains(key) ?? false;
  }

  /// Whether the pill is shown for [projectUrl].
  static bool isVisible(String projectUrl) => !isHidden(projectUrl);

  /// Sets the pill's visibility for [projectUrl], persisting the choice.
  static Future<void> setHidden(String projectUrl, bool hidden) async {
    final key = keyFor(projectUrl);
    if (key.isEmpty) return;
    final set = Set<String>.of(_hidden ?? await loadHidden());
    if (hidden) {
      set.add(key);
    } else {
      set.remove(key);
    }
    _hidden = set;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      await prefs.setStringList(kStorageKey, set.toList()..sort());
    } catch (_) {}
  }

  /// Reset in-memory cache and prefs (for test isolation).
  static void resetForTesting([Set<String>? initial]) {
    _hidden = initial;
    _prefs = null;
  }
}

/// Global preference for shaking the physical device to open DevTools.
///
/// Defaults to `true` so shake-to-open works out of the box (including when the
/// floating DevTools pill is hidden).
class ShakeToShowDevtoolsStorage {
  static const String kStorageKey = 'dartnative_go_shake_to_show_devtools';

  static SharedPreferences? _prefs;
  static bool _enabled = true;

  static bool get current => _enabled;

  static Future<bool> loadEnabled() async {
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final value = prefs.getBool(kStorageKey);
      if (value != null) {
        _enabled = value;
      }
    } catch (_) {}
    return _enabled;
  }

  static Future<void> saveEnabled(bool enabled) async {
    _enabled = enabled;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      await prefs.setBool(kStorageKey, enabled);
    } catch (_) {}
  }

  static void resetForTesting([bool initial = true]) {
    _enabled = initial;
    _prefs = null;
  }
}
