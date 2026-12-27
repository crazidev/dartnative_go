import 'dart:async';
import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_firebase/dartnative_firebase.dart';
import 'package:dngo/dartnative_plugin_registrant.dart';
import 'package:dartnative_notifications/dartnative_notifications.dart';
import 'package:dartnative_path_provider/dartnative_path_provider.dart';
import 'package:dngo_api/host_api.dart';
import 'package:firestore_kit/firestore_kit.dart';
import 'package:riverpod_kit/riverpod_kit.dart';

import 'package:dngo_ui/dngo_ui.dart'
    hide PushDeviceRegistrar, PushDeviceRegistration;

import 'src/app_shell.dart';
import 'src/push/push_device_registration.dart';
import 'src/runner/ast_guest_runner.dart';
import 'src/runner/crashlytics_reporter.dart';
import 'src/telemetry/error_classifier.dart';
import 'src/telemetry/telemetry_service.dart';
import 'src/theme/theme_providers.dart';

/// Re-uploads this device's FCM token to Firestore right away on app
/// open, without waiting for the push settings page to be visited.
///
/// Covers every way permission can have been granted: from host
/// settings in an earlier session, or from a previewed guest app in
/// this same process/binary (same Firebase default app, same APNs
/// registration — a live `getToken()` here returns the token whenever
/// permission is already granted, on iOS without re-prompting). Falls
/// back to the locally persisted FCM token when there is no live one.
/// Also keeps the registration current for the app's lifetime when
/// FCM rotates the token. Fire-and-forget: failures are logged and
/// retried next launch / next page open, never blocking startup.
Future<void> _healPushRegistration() async {
  try {
    final registrar = PushDeviceRegistrar(
      appVersion: DartGoHost.runtimeVersion,
    );
    FirebaseMessaging.onTokenRefresh.listen((token) async {
      try {
        await registrar.register(
          fcmToken: token,
          permissionGranted:
              await PushDeviceRegistrar.loadPermissionGranted() ?? true,
        );
      } catch (e, st) {
        dnLog('[main] push token refresh registration failed: $e\n$st');
      }
    });
    String? fcmToken;
    try {
      fcmToken = await FirebaseMessaging.getToken().timeout(
        const Duration(seconds: 15),
        onTimeout: () => null,
      );
    } catch (_) {
      fcmToken = null;
    }
    if (fcmToken != null && fcmToken.isNotEmpty) {
      await registrar.register(
        fcmToken: fcmToken,
        permissionGranted:
            await PushDeviceRegistrar.loadPermissionGranted() ?? true,
      );
      return;
    }
    await registrar.resync();
  } catch (e, st) {
    dnLog('[main] push registration heal failed — will retry: $e\n$st');
  }
}

/// Product entrypoint: links AST runtime only (`tom_d4rt_ast`).
/// The Source engine (`package:analyzer`) is not reachable here, keeping ~690k lines out of AOT.
Future<void> main(List<String> args) async {
  DartNativePluginRegistrant.registerAll();
  // Arm Telling's isolate error listener before anything else can throw.
  TelemetryService.armCrashCapture();
  // Firebase must be initialized and the FCM delegate installed before
  // requestPermission()/getToken() are callable: the plugin stores those
  // callbacks in late fields that setup() assigns, so touching them first
  // throws LateInitializationError. Awaited here so the push settings
  // buttons can never race startup. Builds without a Firebase config (no
  // GoogleService-Info.plist / google-services.json) throw; keep running
  // without push, mirroring playground/lib/main.dart.
  try {
    await Firebase.initializeApp();
    FirebaseMessaging.setup();
    await CrashlyticsReporter.enable();
  } catch (e, st) {
    dnLog(
        '[main] Firebase init failed — continuing without Firebase: $e\n$st');
  }
  // Persist Firestore's cache and offline write queue on disk. Without a
  // cache adapter the queue is memory-only: a registration made offline
  // (push_devices upload) would be lost if the app is killed before the
  // network returns. With a file adapter it replays on next launch.
  try {
    final supportDir = getApplicationSupportDirectory();
    await FirebaseFirestore.instance.enablePersistence(
      PersistenceSettings(
        cacheDirectory: Directory('$supportDir/firestore_kit'),
      ),
    );
  } catch (e, st) {
    dnLog(
        '[main] Firestore persistence unavailable — writes stay in memory: $e\n$st');
    TelemetryService.recordError(
      e,
      st,
      origin: ErrorOrigin.hostFirebase,
      reason: 'Firestore persistence init failed',
    );
  }
  // Self-heal the push registration immediately on app open (see
  // _healPushRegistration). Unawaited so a slow/offline sync never
  // delays first frame; the disk-backed queue replays regardless.
  unawaited(_healPushRegistration());
  // Install the notification delegate early so dev-server pushes can show
  // while the app is backgrounded (and taps from a cold start are buffered).
  DartNativeNotifications.setup();

  final ThemePreference theme = await ThemeStorage.loadPreference();
  ThemeController.applyNativeAppearance(theme);

  // Initialize Telling analytics & crash reporting (no-op when TELLING_API_KEY
  // is not defined at build time). Set the persisted Go push token as userId
  // before any funnel starts so session steps stay tied to the same device.
  String? persistedUserId;
  try {
    persistedUserId = await PushDeviceRegistrar.loadGoPushToken();
  } catch (_) {}
  unawaited(
    TelemetryService.init(
      userId: persistedUserId,
      userProperties: <String, dynamic>{
        'runtime_version': DartGoHost.runtimeVersion,
        'theme': theme.name,
        'runtime_mode': 'ast',
      },
    ),
  );

  // Keeps DartNative 1.16.0 CodePush (`source_manifest.json` under lib/)
  // aware of edits in workspace packages (`pkgs/dngo_ui`, `pkgs/dngo_api`,
  // `pkgs/dngo_config`). Updated automatically by tool/stamp_workspace_digest.py.
  dnLog('[main] workspace packages digest: a9773ef762ae8e32');

  runZonedGuarded(
    () {
      runApp(
        const ProviderScope(
          child: DartNativeGo(createRunner: AstGuestRunner.create),
        ),
      );
    },
    (error, stack) {
      dnLog('[main] uncaught error: $error\n$stack');
      TelemetryService.handleZoneError(error, stack);
    },
  );
}
