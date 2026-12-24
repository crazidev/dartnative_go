import 'dart:math';

import 'package:dngo_ui/src/launcher/push_device_registration.dart';
import 'package:firestore_kit/firestore_kit.dart';
import 'package:test/test.dart';

void main() {
  group('Go push token', () {
    test('generated tokens are valid and unique', () {
      final seen = <String>{};
      for (var i = 0; i < 64; i++) {
        final token = PushDeviceRegistrar.generateGoPushToken(Random(42 + i));
        expect(
          PushDeviceRegistrar.isValidGoPushToken(token),
          isTrue,
          reason: token,
        );
        expect(seen.add(token), isTrue, reason: 'duplicate token $token');
      }
    });

    test('rejects malformed tokens', () {
      expect(PushDeviceRegistrar.isValidGoPushToken(null), isFalse);
      expect(PushDeviceRegistrar.isValidGoPushToken(''), isFalse);
      expect(PushDeviceRegistrar.isValidGoPushToken('dgo_short'), isFalse);
      expect(
        PushDeviceRegistrar.isValidGoPushToken('dgo_${'a' * 43}'),
        isTrue,
      );
      expect(
        PushDeviceRegistrar.isValidGoPushToken('dgo_${'a' * 42}'),
        isFalse,
      );
    });
  });

  group('registration (offline fake Firestore)', () {
    late FirebaseFirestore db;
    late PushDeviceRegistrar registrar;

    setUp(() async {
      PushDeviceRegistrar.resetForTesting();
      db = FirebaseFirestore.instanceFor(
        projectId: 'push-registration-test',
        cacheAdapter: MemoryCacheAdapter(),
      );
      await db.disableNetwork();
      registrar = PushDeviceRegistrar(appVersion: '9.9.9', firestore: db);
    });

    tearDown(() async {
      await db.terminate();
      FirebaseFirestore.resetDefaultConfiguration();
      PushDeviceRegistrar.resetForTesting();
    });

    test('uploads FCM token, Go token and device details', () async {
      final registration = await registrar.register(
        fcmToken: 'fcm-token-123',
        permissionGranted: true,
      );
      expect(
        PushDeviceRegistrar.isValidGoPushToken(registration.goPushToken),
        isTrue,
      );
      expect(registration.isNewToken, isTrue);

      final snap = await db
          .collection(PushDeviceRegistrar.kPushDevicesCollection)
          .doc(registration.goPushToken)
          .get(const GetOptions(source: Source.cache));
      expect(snap.exists, isTrue);
      expect(snap.get('fcmToken'), 'fcm-token-123');
      expect(snap.get('goPushToken'), registration.goPushToken);
      expect(snap.get('permissionGranted'), isTrue);
      expect(snap.get('appVersion'), '9.9.9');
      expect(snap.get('platform'), isA<String>());
      expect(snap.get('operatingSystem'), isA<String>());
      expect(snap.containsField('createdAt'), isTrue);
    });

    test('re-registering reuses the same Go token', () async {
      final first = await registrar.register(
        fcmToken: 'fcm-old',
        permissionGranted: true,
      );
      final second = await registrar.register(
        fcmToken: 'fcm-new',
        permissionGranted: true,
      );
      expect(second.goPushToken, first.goPushToken);
      expect(second.isNewToken, isFalse);

      final snap = await db
          .collection(PushDeviceRegistrar.kPushDevicesCollection)
          .doc(first.goPushToken)
          .get(const GetOptions(source: Source.cache));
      expect(snap.get('fcmToken'), 'fcm-new');
    });

    test('queuePushCommand writes a pending command', () async {
      final token = PushDeviceRegistrar.generateGoPushToken(Random(7));
      final commandId = await registrar.queuePushCommand(
        goPushToken: token,
        title: 'Hello',
        body: 'World',
      );
      final snap = await db
          .collection(PushDeviceRegistrar.kPushCommandsCollection)
          .doc(commandId)
          .get(const GetOptions(source: Source.cache));
      expect(snap.exists, isTrue);
      expect(snap.get('goPushToken'), token);
      expect(snap.get('status'), 'pending');
      expect(snap.get('title'), 'Hello');
      expect(snap.get('body'), 'World');
    });

    test('queuePushCommand rejects malformed tokens', () async {
      expect(
        () => registrar.queuePushCommand(
          goPushToken: 'not-a-token',
          title: 'Hi',
          body: 'There',
        ),
        throwsArgumentError,
      );
    });
  });
}
