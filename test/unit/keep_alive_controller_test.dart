import 'package:dartnative_go/src/client/keep_alive_storage.dart';
import 'package:dartnative_go/src/runner/keep_alive_controller.dart';
import 'package:test/test.dart';

void main() {
  group('KeepAliveController', () {
    test('off mode is a no-op', () async {
      final controller = KeepAliveController();
      await controller.apply(KeepAliveMode.off);

      expect(controller.mode, KeepAliveMode.off);
      expect(controller.isActive, isFalse);
      await controller.stop();
    });

    test('location reports unsupported off iOS', () async {
      final controller = KeepAliveController();
      await expectLater(
        controller.apply(KeepAliveMode.location),
        throwsA(
          isA<KeepAliveUnavailable>().having(
            (e) => e.message,
            'message',
            contains('only available on iOS'),
          ),
        ),
      );
      // A failed start must not leave the controller active.
      expect(controller.isActive, isFalse);
      await controller.stop();
    });
  });
}
