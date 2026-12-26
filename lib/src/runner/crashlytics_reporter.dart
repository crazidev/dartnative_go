import 'package:dartnative_firebase/dartnative_firebase.dart';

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

  /// Marks Crashlytics ready after `Firebase.initializeApp()` succeeds.
  static Future<void> enable() async {
    try {
      await FirebaseCrashlytics.instance.setCrashlyticsCollectionEnabled(true);
      _enabled = true;
    } catch (_) {
      _enabled = false;
    }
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
    try {
      final info = <Object>[
        if (appName != null && appName.isNotEmpty) 'appName: $appName',
        if (serverUrl != null && serverUrl.isNotEmpty) 'serverUrl: $serverUrl',
        if (runtimeMode != null && runtimeMode.isNotEmpty)
          'runtimeMode: $runtimeMode',
      ];
      FirebaseCrashlytics.instance.log(
        '[Interpreter] $reason (${appName ?? "unknown"}): $error',
      );
      FirebaseCrashlytics.instance.recordError(
        error,
        stack ?? StackTrace.current,
        reason: reason,
        information: info,
        fatal: false,
      );
    } catch (_) {}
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
