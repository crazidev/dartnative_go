import 'package:dartnative_shared_preferences/dartnative_shared_preferences.dart';

/// How the shell keeps the app alive while it is in the background.
enum KeepAliveMode {
  /// Normal iOS/Android lifecycle; the OS may suspend or terminate the app.
  off,

  /// Loops a silent local audio track so iOS keeps the process alive. Uses an
  /// `ambient` audio session, so it mixes with (and never pauses) other apps'
  /// audio.
  silentAudio,

  /// Requests location permission and keeps location updates running in the
  /// background. Requires the native keep-alive symbol (iOS Runner build).
  location,
}

String keepAliveModeName(KeepAliveMode mode) => mode.name;

KeepAliveMode? keepAliveModeFromName(String? name) =>
    KeepAliveMode.values.asNameMap()[name];

const KeepAliveMode kDefaultKeepAliveMode = KeepAliveMode.off;

/// Display labels in selector order.
const List<KeepAliveMode> kSelectableKeepAliveModes = [
  KeepAliveMode.off,
  KeepAliveMode.silentAudio,
  KeepAliveMode.location,
];

String keepAliveModeLabel(KeepAliveMode mode) => switch (mode) {
  KeepAliveMode.off => 'Off',
  KeepAliveMode.silentAudio => 'Silent audio',
  KeepAliveMode.location => 'Background location',
};

/// Parses a display label (`Silent audio`, `Background location`, `Off`) or
/// short/enum name (`sound`, `silentAudio`, `location`, `off`) into a
/// [KeepAliveMode]. Returns null when unrecognized.
KeepAliveMode? keepAliveModeFromInput(String? input) {
  if (input == null) return null;
  final normalized = input.trim().toLowerCase();
  return switch (normalized) {
    'off' => KeepAliveMode.off,
    'sound' || 'silentaudio' || 'silent_audio' || 'silent audio' =>
      KeepAliveMode.silentAudio,
    'location' || 'background location' || 'background_location' =>
      KeepAliveMode.location,
    _ => null,
  };
}

/// Persists the selected [KeepAliveMode].
class KeepAliveStorage {
  static const String kStorageKey = 'dartnative_go_keep_alive_mode';

  static SharedPreferences? _prefs;
  static KeepAliveMode? _memoryMode;

  static Future<KeepAliveMode> loadMode() async {
    final cached = _memoryMode;
    if (cached != null) return cached;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final mode =
          keepAliveModeFromName(prefs.getString(kStorageKey)) ??
          kDefaultKeepAliveMode;
      _memoryMode = mode;
      return mode;
    } catch (_) {
      return _memoryMode ?? kDefaultKeepAliveMode;
    }
  }

  static KeepAliveMode get currentMode => _memoryMode ?? kDefaultKeepAliveMode;

  static Future<void> saveMode(KeepAliveMode mode) async {
    _memoryMode = mode;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      await prefs.setString(kStorageKey, mode.name);
    } catch (_) {}
  }

  static void resetForTesting([KeepAliveMode? initialMode]) {
    _memoryMode = initialMode;
    _prefs = null;
  }
}
