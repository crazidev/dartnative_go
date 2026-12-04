import 'package:dartnative_go/src/cli/diagnostics/dn_device.dart';
import 'package:test/test.dart';

void main() {
  group('parseDnDevicesOutput', () {
    test('parses bullet-separated dn devices text', () {
      const stdout = '''
2 connected devices:

iPhone 17 Pro (mobile) • AAAA-BBBB-CCCC • ios • com.apple.CoreSimulator.SimRuntime.iOS-26-0
sdk gphone64 arm64 (mobile) • emulator-5554 • android-arm64 • Android 15 (API 35)
macOS (desktop) • macos • darwin-arm64 • macOS 15.0
''';
      final devices = parseDnDevicesOutput(stdout);
      expect(devices, hasLength(2));
      expect(devices[0].id, 'AAAA-BBBB-CCCC');
      expect(devices[0].isSimulator, isTrue); // CoreSimulator detail
      expect(devices[1].id, 'emulator-5554');
      expect(devices[1].isSimulator, isTrue);
    });

    test('parses machine JSON list', () {
      const stdout = '''
[
  {"id":"sim-1","name":"iPhone 16","platform":"ios","emulator":true,"isAvailable":true},
  {"id":"phone-1","name":"Pixel 8","platform":"android","emulator":false,"isAvailable":true}
]
''';
      final devices = parseDnDevicesOutput(stdout);
      expect(devices, hasLength(2));
      expect(devices[0].isSimulator, isTrue);
      expect(devices[1].isSimulator, isFalse);
    });
  });

  group('selectJitDevice', () {
    const sim = DnDevice(
      id: 'sim-1',
      name: 'iPhone 17 Pro',
      platform: 'ios',
      isSimulator: true,
    );
    const phone = DnDevice(
      id: 'phone-1',
      name: 'iPhone 13 Pro',
      platform: 'ios',
      isSimulator: false,
    );

    test('prefers simulators by default', () {
      expect(selectJitDevice([phone, sim])?.id, 'sim-1');
    });

    test('returns null when only physical devices and simulatorsOnly', () {
      expect(selectJitDevice([phone]), isNull);
    });

    test('allows physical when asked', () {
      expect(
        selectJitDevice([phone], simulatorsOnly: false)?.id,
        'phone-1',
      );
    });

    test('honors preferred id', () {
      expect(
        selectJitDevice([sim, phone], preferredId: 'phone-1')?.id,
        'phone-1',
      );
    });
  });

  group('buildDnRunArgs', () {
    test('builds debug dn run argv and strips release/profile', () {
      final args = buildDnRunArgs(
        deviceId: 'emulator-5554',
        target: 'lib/main.dart',
        host: '192.168.1.10',
        useApplicationBinary: 'build/app.apk',
        extraArgs: ['--release', '--no-pub', '--profile'],
      );
      expect(args, [
        'run',
        '-d',
        'emulator-5554',
        '-t',
        'lib/main.dart',
        '--use-application-binary',
        'build/app.apk',
        '--dart-define=DARTNATIVE_DEV_HOST=192.168.1.10',
        '--no-pub',
      ]);
      expect(args, isNot(contains('--release')));
      expect(args, isNot(contains('--profile')));
    });
  });
}
