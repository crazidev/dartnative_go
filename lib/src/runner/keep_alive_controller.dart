import 'dart:ffi';
import 'dart:io';

import 'package:dartnative_audio/dartnative_audio.dart';
import 'package:dartnative_permissions/dartnative_permissions.dart';

import '../client/keep_alive_storage.dart';

/// Raised when a keep-alive mode cannot start on this platform/build.
class KeepAliveUnavailable implements Exception {
  final String message;

  const KeepAliveUnavailable(this.message);

  @override
  String toString() => message;
}

typedef _KeepAliveNative = Int32 Function();
typedef _KeepAliveNativeDart = int Function();

/// Keeps the host app alive in the background so the dev server can still
/// reach it (screenshots, pushes, reloads).
///
/// Two strategies:
/// * [KeepAliveMode.silentAudio] loops a silent track in an `ambient` audio
///   session. That session category mixes with other apps (music keeps
///   playing) and the `audio` background mode keeps the process alive.
/// * [KeepAliveMode.location] requests always-location permission and starts
///   background location updates through native functions exported by the iOS
///   Runner. Android reports unsupported (the OS keeps apps alive far longer).
class KeepAliveController {
  AudioPlayer? _player;
  bool _locationStarted = false;
  KeepAliveMode _mode = KeepAliveMode.off;

  KeepAliveMode get mode => _mode;
  bool get isActive => _mode != KeepAliveMode.off;

  /// Applies [mode], stopping any previous strategy first.
  Future<void> apply(KeepAliveMode mode) async {
    if (mode == _mode && _isRunning) return;
    await stop();
    _mode = mode;
    try {
      switch (mode) {
        case KeepAliveMode.off:
          return;
        case KeepAliveMode.silentAudio:
          await _startSilentAudio();
        case KeepAliveMode.location:
          await _startLocation();
      }
    } catch (_) {
      await stop();
      rethrow;
    }
  }

  bool get _isRunning => _player != null || _locationStarted;

  Future<void> _startSilentAudio() async {
    try {
      // `ambient` mixes with other audio and never pauses the user's music.
      AudioSession.setCategory(AudioSessionCategory.ambient);
      final player = AudioPlayer();
      player.setAsset('assets/keepalive_silence.wav');
      player.setLooping(true);
      player.play();
      _player = player;
    } catch (e) {
      throw KeepAliveUnavailable('Silent audio keep-alive failed: $e');
    }
  }

  Future<void> _startLocation() async {
    if (!Platform.isIOS) {
      throw const KeepAliveUnavailable(
        'Background location keep-alive is only available on iOS. '
        'Use silent audio on Android.',
      );
    }
    final status = await Permission.location.request();
    if (!status.isGranted) {
      throw const KeepAliveUnavailable(
        'Location permission was not granted. Enable "Always" location in '
        'Settings, or use silent audio.',
      );
    }
    try {
      final library = DynamicLibrary.process();
      final start = library
          .lookupFunction<_KeepAliveNative, _KeepAliveNativeDart>(
            'dn_keepalive_location_start',
          );
      final ok = start();
      if (ok != 1) {
        throw const KeepAliveUnavailable(
          'Background location could not start. This build may be missing '
          'the Runner keep-alive symbol.',
        );
      }
      _locationStarted = true;
    } on KeepAliveUnavailable {
      rethrow;
    } catch (e) {
      throw KeepAliveUnavailable(
        'Background location is unavailable in this build: $e',
      );
    }
  }

  /// Stops whichever strategy is running.
  Future<void> stop() async {
    final player = _player;
    _player = null;
    if (player != null) {
      try {
        player.stop();
        player.dispose();
      } catch (_) {}
    }
    if (_locationStarted) {
      _locationStarted = false;
      try {
        final library = DynamicLibrary.process();
        final stop = library
            .lookupFunction<_KeepAliveNative, _KeepAliveNativeDart>(
              'dn_keepalive_location_stop',
            );
        stop();
      } catch (_) {}
    }
    _mode = KeepAliveMode.off;
  }
}
