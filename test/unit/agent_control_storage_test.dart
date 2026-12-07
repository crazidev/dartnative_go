import 'dart:typed_data';

import 'package:dartnative_go/src/client/agent_control_storage.dart';
import 'package:dartnative_go/src/client/keep_alive_storage.dart';
import 'package:dartnative_go/src/runner/screenshot_capturer.dart';
import 'package:test/test.dart';

void main() {
  group('AgenticRemoteControlStorage', () {
    setUp(() => AgenticRemoteControlStorage.resetForTesting());

    test('defaults to false on a fresh install', () async {
      expect(AgenticRemoteControlStorage.currentEnabled, isFalse);
      expect(await AgenticRemoteControlStorage.loadEnabled(), isFalse);
    });

    test('treats existing non-off keep-alive mode as enabled', () async {
      expect(
        await AgenticRemoteControlStorage.loadEnabled(
          fallbackKeepAliveMode: KeepAliveMode.silentAudio,
        ),
        isTrue,
      );
      expect(AgenticRemoteControlStorage.currentEnabled, isTrue);
    });

    test('persists enabled state in memory', () async {
      await AgenticRemoteControlStorage.saveEnabled(true);
      expect(AgenticRemoteControlStorage.currentEnabled, isTrue);
      expect(await AgenticRemoteControlStorage.loadEnabled(), isTrue);

      await AgenticRemoteControlStorage.saveEnabled(false);
      expect(AgenticRemoteControlStorage.currentEnabled, isFalse);
      expect(
        await AgenticRemoteControlStorage.loadEnabled(
          fallbackKeepAliveMode: KeepAliveMode.silentAudio,
        ),
        isFalse,
      );
    });
  });

  group('AllowScreenshotStorage', () {
    setUp(() => AllowScreenshotStorage.resetForTesting());

    test('defaults to false and persists toggles', () async {
      expect(AllowScreenshotStorage.currentEnabled, isFalse);
      expect(await AllowScreenshotStorage.loadEnabled(), isFalse);

      await AllowScreenshotStorage.saveEnabled(true);
      expect(AllowScreenshotStorage.currentEnabled, isTrue);
      expect(await AllowScreenshotStorage.loadEnabled(), isTrue);

      await AllowScreenshotStorage.saveEnabled(false);
      expect(AllowScreenshotStorage.currentEnabled, isFalse);
    });
  });

  group('ReadRuntimeLogsStorage', () {
    setUp(() => ReadRuntimeLogsStorage.resetForTesting());

    test('defaults to false and persists toggles', () async {
      expect(ReadRuntimeLogsStorage.currentEnabled, isFalse);
      expect(await ReadRuntimeLogsStorage.loadEnabled(), isFalse);

      await ReadRuntimeLogsStorage.saveEnabled(true);
      expect(ReadRuntimeLogsStorage.currentEnabled, isTrue);
      expect(await ReadRuntimeLogsStorage.loadEnabled(), isTrue);

      await ReadRuntimeLogsStorage.saveEnabled(false);
      expect(ReadRuntimeLogsStorage.currentEnabled, isFalse);
    });
  });

  group('keepAliveModeFromInput', () {
    test('parses display labels and short/enum names', () {
      expect(keepAliveModeFromInput('Off'), KeepAliveMode.off);
      expect(keepAliveModeFromInput('off'), KeepAliveMode.off);
      expect(keepAliveModeFromInput('Silent audio'), KeepAliveMode.silentAudio);
      expect(keepAliveModeFromInput('silentAudio'), KeepAliveMode.silentAudio);
      expect(keepAliveModeFromInput('sound'), KeepAliveMode.silentAudio);
      expect(
        keepAliveModeFromInput('Background location'),
        KeepAliveMode.location,
      );
      expect(keepAliveModeFromInput('location'), KeepAliveMode.location);
      expect(keepAliveModeFromInput('unknown'), isNull);
      expect(keepAliveModeFromInput(null), isNull);
    });
  });

  group('ScreenshotCapturer', () {
    test('encodes captured PNG bytes to base64 with dimensions', () async {
      final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);
      final capturer = ScreenshotCapturer(
        captureOverride: () async =>
            CapturedScreenshot(pngBytes: png, width: 390, height: 844),
      );
      final result = await capturer.capture();
      expect(result.width, 390);
      expect(result.height, 844);
      expect(result.pngBytes, png);
      expect(result.pngBase64, 'iVBORw==');
    });
  });
}
