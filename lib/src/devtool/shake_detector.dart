import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:dartnative/dartnative.dart';

typedef _ShakeCountNative = Int32 Function();
typedef _ShakeCountDart = int Function();
typedef _ShakeLifecycleNative = Int32 Function();
typedef _ShakeLifecycleDart = int Function();

typedef _MallocNative = Pointer<Void> Function(IntPtr size);
typedef _MallocDart = Pointer<Void> Function(int size);
typedef _FreeNative = Void Function(Pointer<Void> ptr);
typedef _FreeDart = void Function(Pointer<Void> ptr);

// Android NDK <android/sensor.h> + <android/looper.h> FFI signatures.
typedef _ASensorManagerGetInstanceNative = Pointer<Void> Function();
typedef _ASensorManagerGetInstanceDart = Pointer<Void> Function();
typedef _ASensorManagerGetDefaultSensorNative =
    Pointer<Void> Function(Pointer<Void> manager, Int32 type);
typedef _ASensorManagerGetDefaultSensorDart =
    Pointer<Void> Function(Pointer<Void> manager, int type);
typedef _ALooperPrepareNative = Pointer<Void> Function(Int32 opts);
typedef _ALooperPrepareDart = Pointer<Void> Function(int opts);
typedef _ASensorManagerCreateEventQueueNative =
    Pointer<Void> Function(
      Pointer<Void> manager,
      Pointer<Void> looper,
      Int32 ident,
      Pointer<Void> callback,
      Pointer<Void> data,
    );
typedef _ASensorManagerCreateEventQueueDart =
    Pointer<Void> Function(
      Pointer<Void> manager,
      Pointer<Void> looper,
      int ident,
      Pointer<Void> callback,
      Pointer<Void> data,
    );
typedef _ASensorManagerDestroyEventQueueNative =
    Int32 Function(Pointer<Void> manager, Pointer<Void> queue);
typedef _ASensorManagerDestroyEventQueueDart =
    int Function(Pointer<Void> manager, Pointer<Void> queue);
typedef _ASensorEventQueueEnableSensorNative =
    Int32 Function(Pointer<Void> queue, Pointer<Void> sensor);
typedef _ASensorEventQueueEnableSensorDart =
    int Function(Pointer<Void> queue, Pointer<Void> sensor);
typedef _ASensorEventQueueDisableSensorNative =
    Int32 Function(Pointer<Void> queue, Pointer<Void> sensor);
typedef _ASensorEventQueueDisableSensorDart =
    int Function(Pointer<Void> queue, Pointer<Void> sensor);
typedef _ASensorEventQueueSetEventRateNative =
    Int32 Function(Pointer<Void> queue, Pointer<Void> sensor, Int32 usec);
typedef _ASensorEventQueueSetEventRateDart =
    int Function(Pointer<Void> queue, Pointer<Void> sensor, int usec);
typedef _ASensorEventQueueGetEventsNative =
    IntPtr Function(Pointer<Void> queue, Pointer<Void> events, IntPtr count);
typedef _ASensorEventQueueGetEventsDart =
    int Function(Pointer<Void> queue, Pointer<Void> events, int count);

/// Pure-Dart port of Expo Go's Android accelerometer shake detector
/// (`apps/expo-go/android/expoview/src/main/java/host/exp/exponent/utils/ShakeDetector.kt`).
///
/// Counts alternating directional spikes exceeding `1.33 * GRAVITY_EARTH` on
/// any axis (with gravity subtracted from Z). Fires once [minRecordedShakes]
/// reversals are observed within [shakeWindow], then enforces a [cooldown]
/// before accepting the next shake gesture.
class ExpoShakeFilter {
  static const double gravityEarth = 9.80665;
  static const double defaultRequiredForce = gravityEarth * 1.33;

  final double requiredForce;
  final int minRecordedShakes;
  final Duration cooldown;
  final Duration shakeWindow;

  double _accelerationX = 0;
  double _accelerationY = 0;
  double _accelerationZ = 0;
  int _numShakes = 0;
  int _lastDispatchedShakeTimestampNs = 0;
  int _lastShakeSampleTimestampNs = 0;

  ExpoShakeFilter({
    this.requiredForce = defaultRequiredForce,
    this.minRecordedShakes = 3,
    this.cooldown = const Duration(milliseconds: 600),
    this.shakeWindow = const Duration(milliseconds: 1500),
  });

  /// Feeds one accelerometer reading (`m/s²`, monotonic nanosecond timestamp).
  /// Returns `true` if this sample completes a shake gesture.
  bool addSample({
    required double x,
    required double y,
    required double z,
    required int timestampNs,
  }) {
    final cooldownNs = cooldown.inMicroseconds * 1000;
    if (_lastDispatchedShakeTimestampNs != 0 &&
        timestampNs - _lastDispatchedShakeTimestampNs < cooldownNs) {
      return false;
    }

    final windowNs = shakeWindow.inMicroseconds * 1000;
    if (_numShakes > 0 &&
        _lastShakeSampleTimestampNs != 0 &&
        timestampNs - _lastShakeSampleTimestampNs > windowNs) {
      reset();
    }

    final ax = x;
    final ay = y;
    final az = z - gravityEarth;

    if (_atLeastRequiredForce(ax) && ax * _accelerationX <= 0) {
      _numShakes++;
      _accelerationX = ax;
      _lastShakeSampleTimestampNs = timestampNs;
    } else if (_atLeastRequiredForce(ay) && ay * _accelerationY <= 0) {
      _numShakes++;
      _accelerationY = ay;
      _lastShakeSampleTimestampNs = timestampNs;
    } else if (_atLeastRequiredForce(az) && az * _accelerationZ <= 0) {
      _numShakes++;
      _accelerationZ = az;
      _lastShakeSampleTimestampNs = timestampNs;
    }

    if (_numShakes >= minRecordedShakes) {
      reset();
      _lastDispatchedShakeTimestampNs = timestampNs;
      return true;
    }
    return false;
  }

  /// Clears in-progress shake state (preserving cooldown).
  void reset() {
    _numShakes = 0;
    _accelerationX = 0;
    _accelerationY = 0;
    _accelerationZ = 0;
    _lastShakeSampleTimestampNs = 0;
  }

  /// Clears all state including cooldown.
  void resetAll() {
    reset();
    _lastDispatchedShakeTimestampNs = 0;
  }

  bool _atLeastRequiredForce(double a) => a.abs() > requiredForce;
}

abstract class _ShakeBackend {
  void start(VoidCallback onShake);
  void stop();
}

/// iOS backend powered by `CoreMotion` (`CMMotionManager`) + `AppDelegate.motionEnded`
/// in `AppDelegate.swift`, read via the `dn_shake_detector_count` monotonic counter
/// (avoids ObjC swizzling and cross-thread FFI callbacks).
class _IosShakeBackend with WidgetsBindingObserver implements _ShakeBackend {
  Timer? _pollTimer;
  _ShakeLifecycleDart? _startFn;
  _ShakeLifecycleDart? _stopFn;
  _ShakeCountDart? _countFn;
  VoidCallback? _onShake;
  bool _observingLifecycle = false;
  int _lastCount = 0;

  @override
  void start(VoidCallback onShake) {
    _onShake = onShake;
    if (!_observingLifecycle) {
      try {
        WidgetsBinding.instance.addObserver(this);
        _observingLifecycle = true;
      } catch (_) {}
    }
    if (_pollTimer != null) return;
    try {
      final lib = DynamicLibrary.process();
      if (!lib.providesSymbol('dn_shake_detector_count')) {
        return;
      }
      if (lib.providesSymbol('dn_shake_detector_start')) {
        _startFn = lib
            .lookupFunction<_ShakeLifecycleNative, _ShakeLifecycleDart>(
              'dn_shake_detector_start',
            );
      }
      if (lib.providesSymbol('dn_shake_detector_stop')) {
        _stopFn = lib
            .lookupFunction<_ShakeLifecycleNative, _ShakeLifecycleDart>(
              'dn_shake_detector_stop',
            );
      }
      final countFn = lib.lookupFunction<_ShakeCountNative, _ShakeCountDart>(
        'dn_shake_detector_count',
      );
      _countFn = countFn;
      _startFn?.call();
      _lastCount = countFn();
      _pollTimer = Timer.periodic(const Duration(milliseconds: 120), (_) {
        final fn = _countFn;
        if (fn == null) return;
        final current = fn();
        if (current != _lastCount) {
          _lastCount = current;
          _onShake?.call();
        }
      });
    } catch (_) {
      stop();
    }
  }

  @override
  void stop() {
    _onShake = null;
    if (_observingLifecycle) {
      try {
        WidgetsBinding.instance.removeObserver(this);
      } catch (_) {}
      _observingLifecycle = false;
    }
    _pollTimer?.cancel();
    _pollTimer = null;
    try {
      _stopFn?.call();
    } catch (_) {}
    _startFn = null;
    _stopFn = null;
    _countFn = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_onShake == null) return;
    if (state == AppLifecycleState.resumed) {
      _startFn?.call();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _stopFn?.call();
    }
  }
}

/// Android backend using the NDK `ASensorManager` accelerometer queue
/// (`libandroid.so`) with [ExpoShakeFilter] and lifecycle-aware pause/resume.
class _AndroidShakeBackend with WidgetsBindingObserver implements _ShakeBackend {
  static const int _asensorTypeAccelerometer = 1;
  static const int _alooperPrepareAllowNonCallbacks = 1;
  static const int _sensorDelayUiUsec = 60000; // 60ms, matches SENSOR_DELAY_UI
  static const int _maxEventsPerPoll = 16;
  // Stable Android NDK ASensorEvent ABI layout (sizeof == 104 bytes on all ABIs):
  //   offset 16: int64_t timestamp (ns)
  //   offset 24: float acceleration.x
  //   offset 28: float acceleration.y
  //   offset 32: float acceleration.z
  static const int _aSensorEventSize = 104;
  static const int _offsetTimestamp = 16;
  static const int _offsetX = 24;
  static const int _offsetY = 28;
  static const int _offsetZ = 32;

  final ExpoShakeFilter _filter = ExpoShakeFilter();

  VoidCallback? _onShake;
  bool _running = false;
  bool _observingLifecycle = false;

  Pointer<Void> _manager = nullptr;
  Pointer<Void> _sensor = nullptr;
  Pointer<Void> _queue = nullptr;
  Pointer<Void> _eventBuffer = nullptr;
  Timer? _pollTimer;

  _ASensorManagerDestroyEventQueueDart? _destroyQueueFn;
  _ASensorEventQueueDisableSensorDart? _disableSensorFn;
  _ASensorEventQueueGetEventsDart? _getEventsFn;
  _FreeDart? _freeFn;

  @override
  void start(VoidCallback onShake) {
    _onShake = onShake;
    if (!_observingLifecycle) {
      try {
        WidgetsBinding.instance.addObserver(this);
        _observingLifecycle = true;
      } catch (_) {}
    }
    _startSensor();
  }

  @override
  void stop() {
    _onShake = null;
    if (_observingLifecycle) {
      try {
        WidgetsBinding.instance.removeObserver(this);
      } catch (_) {}
      _observingLifecycle = false;
    }
    _stopSensor();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_onShake == null) return;
    if (state == AppLifecycleState.resumed) {
      _startSensor();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _stopSensor();
    }
  }

  void _startSensor() {
    if (_running) return;
    try {
      final androidLib = DynamicLibrary.open('libandroid.so');
      final procLib = DynamicLibrary.process();

      final getInstance = androidLib
          .lookupFunction<
            _ASensorManagerGetInstanceNative,
            _ASensorManagerGetInstanceDart
          >('ASensorManager_getInstance');
      final getDefaultSensor = androidLib
          .lookupFunction<
            _ASensorManagerGetDefaultSensorNative,
            _ASensorManagerGetDefaultSensorDart
          >('ASensorManager_getDefaultSensor');
      final looperPrepare = androidLib
          .lookupFunction<_ALooperPrepareNative, _ALooperPrepareDart>(
            'ALooper_prepare',
          );
      final createQueue = androidLib
          .lookupFunction<
            _ASensorManagerCreateEventQueueNative,
            _ASensorManagerCreateEventQueueDart
          >('ASensorManager_createEventQueue');
      _destroyQueueFn = androidLib
          .lookupFunction<
            _ASensorManagerDestroyEventQueueNative,
            _ASensorManagerDestroyEventQueueDart
          >('ASensorManager_destroyEventQueue');
      final enableSensor = androidLib
          .lookupFunction<
            _ASensorEventQueueEnableSensorNative,
            _ASensorEventQueueEnableSensorDart
          >('ASensorEventQueue_enableSensor');
      _disableSensorFn = androidLib
          .lookupFunction<
            _ASensorEventQueueDisableSensorNative,
            _ASensorEventQueueDisableSensorDart
          >('ASensorEventQueue_disableSensor');
      final setEventRate = androidLib
          .lookupFunction<
            _ASensorEventQueueSetEventRateNative,
            _ASensorEventQueueSetEventRateDart
          >('ASensorEventQueue_setEventRate');
      _getEventsFn = androidLib
          .lookupFunction<
            _ASensorEventQueueGetEventsNative,
            _ASensorEventQueueGetEventsDart
          >('ASensorEventQueue_getEvents');
      final mallocFn = procLib.lookupFunction<_MallocNative, _MallocDart>(
        'malloc',
      );
      _freeFn = procLib.lookupFunction<_FreeNative, _FreeDart>('free');

      final manager = getInstance();
      if (manager == nullptr) return;
      final sensor = getDefaultSensor(manager, _asensorTypeAccelerometer);
      if (sensor == nullptr) return;
      final looper = looperPrepare(_alooperPrepareAllowNonCallbacks);
      if (looper == nullptr) return;
      final queue = createQueue(manager, looper, 0, nullptr, nullptr);
      if (queue == nullptr) return;

      if (enableSensor(queue, sensor) < 0) {
        _destroyQueueFn?.call(manager, queue);
        return;
      }
      setEventRate(queue, sensor, _sensorDelayUiUsec);

      final buffer = mallocFn(_maxEventsPerPoll * _aSensorEventSize);
      if (buffer == nullptr) {
        _disableSensorFn?.call(queue, sensor);
        _destroyQueueFn?.call(manager, queue);
        return;
      }

      _manager = manager;
      _sensor = sensor;
      _queue = queue;
      _eventBuffer = buffer;
      _filter.resetAll();
      _running = true;

      _pollTimer = Timer.periodic(
        const Duration(milliseconds: 60),
        (_) => _drainEvents(),
      );
    } catch (_) {
      _stopSensor();
    }
  }

  void _drainEvents() {
    if (!_running || _queue == nullptr || _eventBuffer == nullptr) return;
    final getEvents = _getEventsFn;
    if (getEvents == null) return;
    final count = getEvents(_queue, _eventBuffer, _maxEventsPerPoll);
    if (count <= 0) return;

    final baseAddr = _eventBuffer.address;
    for (var i = 0; i < count; i++) {
      final eventAddr = baseAddr + i * _aSensorEventSize;
      final timestampNs = Pointer<Int64>.fromAddress(
        eventAddr + _offsetTimestamp,
      ).value;
      final x = Pointer<Float>.fromAddress(eventAddr + _offsetX).value;
      final y = Pointer<Float>.fromAddress(eventAddr + _offsetY).value;
      final z = Pointer<Float>.fromAddress(eventAddr + _offsetZ).value;
      if (_filter.addSample(x: x, y: y, z: z, timestampNs: timestampNs)) {
        _onShake?.call();
      }
    }
  }

  void _stopSensor() {
    _running = false;
    _pollTimer?.cancel();
    _pollTimer = null;

    if (_queue != nullptr && _sensor != nullptr) {
      try {
        _disableSensorFn?.call(_queue, _sensor);
      } catch (_) {}
    }
    if (_manager != nullptr && _queue != nullptr) {
      try {
        _destroyQueueFn?.call(_manager, _queue);
      } catch (_) {}
    }
    if (_eventBuffer != nullptr) {
      try {
        _freeFn?.call(_eventBuffer);
      } catch (_) {}
    }
    _manager = nullptr;
    _sensor = nullptr;
    _queue = nullptr;
    _eventBuffer = nullptr;
    _filter.resetAll();
  }
}

/// Detects physical device shaking to open DevTools, modeled after Expo Go:
/// - **iOS:** UIKit `UIEvent.EventSubtype.motionShake` via `UIWindow.motionEnded`
///   (`dn_shake_detector_start` / `dn_shake_detector_stop` in `AppDelegate.swift`).
/// - **Android:** NDK `ASensorManager` accelerometer (`SENSOR_DELAY_UI`) with
///   [ExpoShakeFilter] (`1.33g` threshold, 3 reversals, 600ms cooldown).
class ShakeDetector {
  final VoidCallback onShake;

  bool _isListening = false;
  _ShakeBackend? _backend;

  ShakeDetector({required this.onShake});

  /// Starts listening for physical device shakes.
  void start() {
    if (_isListening) return;
    _isListening = true;

    _backend = _createBackend();
    _backend?.start(() {
      if (_isListening) {
        onShake();
      }
    });
  }

  /// Stops listening for shakes and releases native resources.
  void stop() {
    _isListening = false;
    _backend?.stop();
    _backend = null;
  }

  void dispose() => stop();

  static _ShakeBackend? _createBackend() {
    if (Platform.isIOS) return _IosShakeBackend();
    if (Platform.isAndroid) return _AndroidShakeBackend();
    return null;
  }
}
