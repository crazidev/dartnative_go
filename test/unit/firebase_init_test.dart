import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('host main initializes Firebase before runApp', () {
    // FirebaseMessaging.requestPermission()/getToken() dereference late
    // fields that FirebaseMessaging.setup() assigns; without this order
    // the push settings buttons throw LateInitializationError.
    final main = File('lib/main.dart').readAsStringSync();
    final registerAll = main.indexOf(
      'DartNativePluginRegistrant.registerAll()',
    );
    final initializeApp = main.indexOf('await Firebase.initializeApp()');
    final setup = main.indexOf('FirebaseMessaging.setup()');
    final notifications = main.indexOf('DartNativeNotifications.setup()');
    final runApp = main.indexOf('runApp(');

    expect(registerAll, greaterThanOrEqualTo(0));
    expect(initializeApp, greaterThan(registerAll));
    expect(setup, greaterThan(initializeApp));
    expect(notifications, greaterThan(setup));
    expect(runApp, greaterThan(setup));
  });

  test('host main self-heals push registration on app open', () {
    // The heal must run at startup (unawaited) so a permission granted
    // in an earlier session — or by a previewed guest app — syncs to
    // Firestore immediately on open, without visiting push settings.
    final main = File('lib/main.dart').readAsStringSync();
    expect(main, contains('unawaited(_healPushRegistration())'));
    expect(main, contains('FirebaseMessaging.onTokenRefresh.listen'));
    expect(main, contains('registrar.resync()'));
    expect(
      main.indexOf('unawaited(_healPushRegistration())'),
      lessThan(main.indexOf('runApp(')),
    );
  });
}
