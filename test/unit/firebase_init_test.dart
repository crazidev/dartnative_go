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
}
