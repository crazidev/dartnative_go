import 'package:telling_kit/telling_kit.dart';

import '../runner/crashlytics_reporter.dart';
import 'error_classifier.dart';

/// Unified telemetry facade for DartNative Go.
///
/// Routes analytics, screen views, funnels, performance timings, and
/// categorized errors to [Telling] (`telling_kit`), while mirroring errors to
/// [CrashlyticsReporter] so Firebase Crashlytics stays in sync with the exact
/// same `error_category` / `is_interpreter_error` classification.
///
/// Safe to call in tests and unconfigured builds: when `TELLING_API_KEY` is
/// empty, all Telling calls are no-ops and never throw.
class TelemetryService {
  TelemetryService._();

  /// Compile-time Telling project API key (`--dart-define=TELLING_API_KEY=...`).
  static const String defaultApiKey = String.fromEnvironment('TELLING_API_KEY');

  /// Optional override for Telling's ingestion endpoint
  /// (`--dart-define=TELLING_BASE_URL=...`).
  static const String defaultBaseUrl = String.fromEnvironment(
    'TELLING_BASE_URL',
  );

  static bool _tellingEnabled = false;

  /// Whether Telling has been initialized with a non-empty API key.
  static bool get isTellingEnabled => _tellingEnabled;

  /// Arms Telling's isolate error listener early in `main()` before anything
  /// can throw synchronously. Safe to call even without an API key.
  static void armCrashCapture() {
    try {
      Telling.instance.armCrashCapture();
    } catch (_) {}
  }

  /// Initializes Telling if a non-empty [apiKey] (or [defaultApiKey]) is
  /// provided. Degrades cleanly to a no-op when no key is configured.
  static Future<void> init({
    String? apiKey,
    String? baseUrl,
    String? userId,
    Map<String, dynamic>? userProperties,
    bool? enableDebugLogs,
  }) async {
    final resolvedKey = (apiKey ?? defaultApiKey).trim();
    if (resolvedKey.isEmpty) {
      _tellingEnabled = false;
      return;
    }

    final resolvedBaseUrl = (baseUrl ?? defaultBaseUrl).trim();
    try {
      await Telling.instance.init(
        resolvedKey,
        userId: userId,
        baseUrl: resolvedBaseUrl.isEmpty ? null : resolvedBaseUrl,
        enableDebugLogs: enableDebugLogs,
      );
      Telling.instance.enableCrashReporting();
      if (userProperties != null && userProperties.isNotEmpty) {
        Telling.instance.setUserProperties(userProperties);
      }
      _tellingEnabled = true;
    } catch (_) {
      _tellingEnabled = false;
    }
  }

  /// Sets user identity on Telling. Call before starting a funnel so all steps
  /// stay in the same session.
  static void setUserIdentity(
    String userId, {
    Map<String, dynamic>? properties,
  }) {
    if (!_tellingEnabled || userId.trim().isEmpty) return;
    try {
      Telling.instance.setUser(userId: userId.trim());
      if (properties != null && properties.isNotEmpty) {
        Telling.instance.setUserProperties(properties);
      }
    } catch (_) {}
  }

  /// Classifies [error] and reports it to both Telling and Firebase Crashlytics.
  static ClassifiedError recordError(
    Object error,
    StackTrace? stack, {
    required ErrorOrigin origin,
    String? appName,
    String? serverUrl,
    String? runtimeMode,
    String? reason,
    bool fatal = false,
    Map<String, dynamic>? extraMetadata,
  }) {
    final classified = ErrorClassifier.classify(
      error,
      stack,
      origin: origin,
      appName: appName,
      serverUrl: serverUrl,
      runtimeMode: runtimeMode,
      reason: reason,
    );

    if (_tellingEnabled) {
      try {
        final metadata = classified.toMetadata(extra: extraMetadata);
        if (fatal) {
          Telling.instance.reportCrash(
            '${classified.category.wireName}: ${classified.cleanMessage}',
            error: error,
            stackTrace: stack ?? StackTrace.current,
            level: LogLevel.fatal,
            metadata: metadata,
          );
        } else {
          Telling.instance.captureException(
            error: error,
            stackTrace: stack ?? StackTrace.current,
            context: classified.category.wireName,
            metadata: metadata,
          );
        }
      } catch (_) {}
    }

    CrashlyticsReporter.recordClassifiedError(
      error,
      stack,
      classified: classified,
      fatal: fatal,
    );

    return classified;
  }

  /// Forwards an uncaught `runZonedGuarded` error from `main()` into Telling's
  /// crash reporter (avoiding a nested zone) and Firebase Crashlytics.
  static void handleZoneError(Object error, StackTrace stack) {
    final classified = ErrorClassifier.classify(
      error,
      stack,
      origin: ErrorOrigin.hostZone,
      reason: 'Uncaught preview app error',
    );

    if (_tellingEnabled) {
      try {
        final reporter = Telling.instance.crashReporter;
        if (reporter != null) {
          reporter.handleZoneError(error, stack);
        } else {
          Telling.instance.reportCrash(
            '${classified.category.wireName}: ${classified.cleanMessage}',
            error: error,
            stackTrace: stack,
            level: LogLevel.fatal,
            metadata: classified.toMetadata(),
          );
        }
      } catch (_) {}
    }

    CrashlyticsReporter.recordClassifiedError(
      error,
      stack,
      classified: classified,
      fatal: true,
    );
  }

  static String? _lastScreenName;

  /// Records a screen view in Telling.
  ///
  /// Calls `Telling.instance.screenView(...)` for built-in time-on-screen
  /// tracking and also emits a `screen_view: <screenName>` event carrying
  /// `screen_name` so the screen name is directly visible in Telling's event
  /// list and filters.
  static void trackScreenView(String screenName, {String? previousScreen}) {
    if (!_tellingEnabled) return;
    final trimmed = screenName.trim();
    if (trimmed.isEmpty || trimmed == _lastScreenName) return;
    final prev = previousScreen ?? _lastScreenName;
    _lastScreenName = trimmed;
    try {
      Telling.instance.screenView(trimmed, previousScreen: prev);
      Telling.instance.event(
        'screen_view: $trimmed',
        properties: <String, dynamic>{
          'screen_name': trimmed,
          'screen': trimmed,
          if (prev != null && prev.isNotEmpty) 'previous_screen': prev,
        },
      );
    } catch (_) {}
  }

  /// Tracks a custom analytics event in Telling.
  static void trackEvent(String name, {Map<String, dynamic>? properties}) {
    if (!_tellingEnabled || name.trim().isEmpty) return;
    try {
      Telling.instance.event(name.trim(), properties: properties);
    } catch (_) {}
  }

  /// Records a fatal test crash to Telling and flushes it immediately before
  /// a native Crashlytics `crash()` terminates the process (since native C/ObjC
  /// aborts kill the process before pure-Dart error handlers can run).
  static Future<void> recordTestFatalCrash({
    String reason = 'Manual fatal crash test from Push Notification screen',
  }) async {
    recordError(
      StateError(reason),
      StackTrace.current,
      origin: ErrorOrigin.hostCaught,
      reason: reason,
      fatal: true,
      extraMetadata: const <String, dynamic>{'manual_test_crash': true},
    );
    await flush();
  }

  /// Tracks a funnel step in Telling.
  static void trackFunnel({
    required String funnelName,
    required String stepName,
    int? step,
    Map<String, dynamic>? properties,
  }) {
    if (!_tellingEnabled) return;
    try {
      Telling.instance.trackFunnel(
        funnelName: funnelName,
        stepName: stepName,
        step: step,
        properties: properties,
      );
    } catch (_) {}
  }

  /// Logs a performance timing entry in Telling (`LogType.performance`).
  static void trackPerformance(
    String metricName, {
    required int durationMs,
    Map<String, dynamic>? properties,
  }) {
    if (!_tellingEnabled || metricName.trim().isEmpty) return;
    try {
      Telling.instance.log(
        metricName.trim(),
        level: LogLevel.info,
        type: LogType.performance,
        metadata: <String, dynamic>{
          'metric': metricName.trim(),
          'duration_ms': durationMs,
          ...?properties,
        },
      );
    } catch (_) {}
  }

  /// Flushes any buffered Telling events immediately.
  static Future<void> flush() async {
    if (!_tellingEnabled) return;
    try {
      await Telling.instance.flush();
    } catch (_) {}
  }

  /// Resets enabled state for unit tests.
  static void debugReset() {
    _tellingEnabled = false;
    _lastScreenName = null;
  }
}
