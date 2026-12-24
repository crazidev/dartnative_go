import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_firebase/dartnative_firebase.dart';
import 'package:dartnative_go/dartnative_plugin_registrant.dart';
import 'package:dartnative_notifications/dartnative_notifications.dart';
import 'package:dartnative_path_provider/dartnative_path_provider.dart';
import 'package:firestore_kit/firestore_kit.dart';
import 'package:riverpod_kit/riverpod_kit.dart';

import 'src/app_shell.dart';
import 'package:dngo_ui/dngo_ui.dart';
import 'src/runner/ast_guest_runner.dart';
import 'src/theme/theme_providers.dart';

/// Product entrypoint: links AST runtime only (`tom_d4rt_ast`).
/// The Source engine (`package:analyzer`) is not reachable here, keeping ~690k lines out of AOT.
Future<void> main(List<String> args) async {
  DartNativePluginRegistrant.registerAll();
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
  }
  // Install the notification delegate early so dev-server pushes can show
  // while the app is backgrounded (and taps from a cold start are buffered).
  DartNativeNotifications.setup();

  final ThemePreference theme = await ThemeStorage.loadPreference();
  ThemeController.applyNativeAppearance(theme);

  runApp(
    const ProviderScope(
      child: DartNativeGo(createRunner: AstGuestRunner.create),
    ),
  );
}
