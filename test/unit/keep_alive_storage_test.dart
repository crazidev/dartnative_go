import 'package:dartnative_go/src/client/keep_alive_storage.dart';
import 'package:test/test.dart';

void main() {
  setUp(() => KeepAliveStorage.resetForTesting());
  tearDown(() => KeepAliveStorage.resetForTesting());

  group('KeepAliveStorage', () {
    test('defaults to off', () async {
      expect(KeepAliveStorage.currentMode, KeepAliveMode.off);
      expect(await KeepAliveStorage.loadMode(), KeepAliveMode.off);
    });

    test('round-trips every mode', () async {
      for (final mode in kSelectableKeepAliveModes) {
        await KeepAliveStorage.saveMode(mode);
        expect(KeepAliveStorage.currentMode, mode);
        expect(await KeepAliveStorage.loadMode(), mode);
      }
    });

    test('mode names and labels stay in sync', () {
      expect(kSelectableKeepAliveModes, [
        KeepAliveMode.off,
        KeepAliveMode.silentAudio,
        KeepAliveMode.location,
      ]);
      expect(keepAliveModeLabel(KeepAliveMode.silentAudio), 'Silent audio');
      expect(keepAliveModeFromName('location'), KeepAliveMode.location);
      expect(keepAliveModeFromName('nope'), isNull);
    });
  });
}
