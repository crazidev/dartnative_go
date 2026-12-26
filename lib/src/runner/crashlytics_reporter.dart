import 'package:dartnative_firebase/dartnative_firebase.dart';

import '../telemetry/error_classifier.dart';

/// Safe wrapper around [FirebaseCrashlytics] for the preview app and
/// interpreter.
///
/// Activated by [enable] after [Firebase.initializeApp] succeeds in `main()`.
/// All calls are no-ops (and never throw) when Firebase is unavailable (e.g.
/// local/headless tests or builds without a Firebase config file).
class CrashlyticsReporter {
  CrashlyticsReporter._();

  static bool _enabled = false;

  static bool get isEnabled => _enabled;

  /// Marks Crashlytics ready after `Firebase.initializeApp()` succeeds and
  /// flushes any unsent crash reports from a previous execution.
  static Future<void> enable() async {
    try {
      await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(true);
      await FirebaseCrashlytics.instance.sendUnsentReports();
      _enabled = true;
    } catch (_) {
      _enabled = false;
    }
  }

  /// Reports a [ClassifiedError] with structured category/domain tags matching
  /// Telling's error taxonomy.
  static void recordClassifiedError(
    Object error,
    StackTrace? stack, {
    required ClassifiedError classified,
    bool fatal = false,
  }) {
    if (!_enabled) return;
    try {
      final tag = classified.isInterpreterError ? 'Interpreter' : 'PreviewApp';
      FirebaseCrashlytics.instance.setCustomKey(
        'error_category',
        classified.category.wireName,
      );
      FirebaseCrashlytics.instance.setCustomKey(
        'is_interpreter_error',
        classified.isInterpreterError.toString(),
      );
      FirebaseCrashlytics.instance.log(
        '[$tag][${classified.category.wireName}] ${classified.defaultReason}: '
        '${classified.cleanMessage}',
      );
      FirebaseCrashlytics.instance.recordError(
        error,
        stack ?? StackTrace.current,
        reason: '${classified.category.wireName}: ${classified.defaultReason}',
        information: classified.toCrashlyticsInformation(),
        fatal: fatal,
      );
    } catch (_) {}
  }

  /// Reports an interpreter / guest runtime error as a non-fatal Crashlytics
  /// event with project and runtime context.
  static void recordInterpreterError(
    Object error,
    StackTrace? stack, {
    String? appName,
    String? serverUrl,
    String? runtimeMode,
    String reason = 'Interpreter guest error',
  }) {
    if (!_enabled) return;
    final classified = ErrorClassifier.classify(
      error,
      stack,
      origin: ErrorOrigin.guestBanner,
      appName: appName,
      serverUrl: serverUrl,
      runtimeMode: runtimeMode,
      reason: reason,
    );
    recordClassifiedError(error, stack, classified: classified, fatal: false);
  }

  /// Reports a preview-app shell error (uncaught zone error, startup/sync
  /// failure, etc.).
  static void recordAppError(
    Object error,
    StackTrace? stack, {
    String reason = 'Preview app error',
    bool fatal = false,
    List<Object> information = const [],
  }) {
    if (!_enabled) return;
    try {
      FirebaseCrashlytics.instance.log('[PreviewApp] $reason: $error');
      FirebaseCrashlytics.instance.recordError(
        error,
        stack ?? StackTrace.current,
        reason: reason,
        information: information,
        fatal: fatal,
      );
    } catch (_) {}
  }
}
