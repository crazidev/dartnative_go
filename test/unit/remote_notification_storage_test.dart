import 'package:dartnative_go/src/client/remote_notification_storage.dart';
import 'package:test/test.dart';

void main() {
  setUp(() => RemoteNotificationStorage.resetForTesting());
  tearDown(() => RemoteNotificationStorage.resetForTesting());

  group('RemoteNotificationStorage', () {
    test('defaults to enabled so pushes are never silently dropped', () async {
      expect(RemoteNotificationStorage.currentEnabled, isTrue);
      expect(await RemoteNotificationStorage.loadEnabled(), isTrue);
    });

    test('persists an enabled choice', () async {
      await RemoteNotificationStorage.saveEnabled(true);
      expect(RemoteNotificationStorage.currentEnabled, isTrue);
      expect(await RemoteNotificationStorage.loadEnabled(), isTrue);
    });
  });
}
