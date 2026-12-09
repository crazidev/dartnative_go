import 'dart:convert';

import 'package:dartnative_go/src/cli/commands/command_line.dart';
import 'package:dartnative_go/src/cli/commands/ios_install_command.dart';
import 'package:test/test.dart';

void main() {
  group('IosInstallOptions.parse', () {
    test('reads flags in both --k v and --k=v forms', () {
      final o = IosInstallOptions.parse([
        '--apple-id',
        'me@example.com',
        '--udid=0000-ABC',
        '--team-id',
        'TEAM1',
        '--strip-extensions',
        '--sms',
      ], environment: const {});
      expect(o.appleId, 'me@example.com');
      expect(o.udid, '0000-ABC');
      expect(o.teamId, 'TEAM1');
      expect(o.stripExtensions, isTrue);
      expect(o.preferSms, isTrue);
      expect(o.signMode, IosSignMode.appleId);
      expect(o.validate(), isNull);
    });

    test('positional IPA and env fallbacks', () {
      final o = IosInstallOptions.parse(
        ['--apple-id', 'a@b.c', 'app.ipa'],
        environment: const {'DNGO_IPA_URL': 'https://x/y.ipa'},
      );
      expect(o.ipa, 'app.ipa');
      final env = IosInstallOptions.parse(
        const [],
        environment: const {
          'DNGO_IPA_URL': 'https://x/y.ipa',
          'DNGO_APPLE_ID': 'env@b.c',
        },
      );
      expect(env.ipa, 'https://x/y.ipa');
      expect(env.appleId, 'env@b.c');
    });

    test('Apple ID is optional (prompted interactively)', () {
      final o = IosInstallOptions.parse(const [], environment: const {});
      expect(o.signMode, IosSignMode.appleId);
      expect(o.validate(), isNull);
      final none = IosInstallOptions.parse([
        '--no-resign',
      ], environment: const {});
      expect(none.signMode, IosSignMode.none);
      expect(none.validate(), isNull);
    });

    test('identity needs profile', () {
      final o = IosInstallOptions.parse([
        '--identity',
        'Apple Development',
      ], environment: const {});
      expect(o.signMode, IosSignMode.codesign);
      expect(o.validate(), isNotNull);
    });
  });

  test('pickIpaAsset finds the .ipa asset', () {
    final url = IosInstaller.pickIpaAsset({
      'assets': [
        {'name': 'app.apk', 'browser_download_url': 'https://x/app.apk'},
        {'name': 'DartNativeGo.IPA', 'browser_download_url': 'https://x/a.ipa'},
      ],
    });
    expect(url, 'https://x/a.ipa');
    expect(IosInstaller.pickIpaAsset({'assets': []}), isNull);
    expect(IosInstaller.pickIpaAsset(null), isNull);
  });

  test('parseDevicectlDevices keeps physical iOS devices only', () {
    final raw = jsonEncode({
      'result': {
        'devices': [
          {
            'deviceProperties': {'name': 'My iPhone'},
            'hardwareProperties': {
              'platform': 'iOS',
              'reality': 'physical',
              'udid': '00008110-AAA',
            },
          },
          {
            'deviceProperties': {'name': 'Watch'},
            'hardwareProperties': {'platform': 'watchOS', 'udid': 'W'},
          },
          {
            'deviceProperties': {'name': 'Sim'},
            'hardwareProperties': {
              'platform': 'iOS',
              'reality': 'virtual',
              'udid': 'S',
            },
          },
        ],
      },
    });
    final devices = IosInstaller.parseDevicectlDevices(raw);
    expect(devices.map((d) => d.udid), ['00008110-AAA']);
    expect(devices.single.name, 'My iPhone');
  });

  test('command line routes install:ios', () {
    final cli = DartGoCommandLine.parse(['install:ios', '--apple-id', 'a@b.c']);
    expect(cli.command, DartGoCommand.iosInstall);
    expect(cli.commandArgs, ['--apple-id', 'a@b.c']);
  });

  group('subcommands and device flags', () {
    test('login / logout / devices', () {
      expect(
        IosInstallOptions.parse(['login'], environment: const {}).action,
        'login',
      );
      final out = IosInstallOptions.parse(['logout'], environment: const {});
      expect(out.signOut, isTrue);
      final dev = IosInstallOptions.parse([
        'devices',
        '--network',
      ], environment: const {});
      expect(dev.action, 'devices');
      expect(dev.networkOnly, isTrue);
      expect(dev.ipa, isNull);
    });

    test('--device is a name query, --udid exact', () {
      final o = IosInstallOptions.parse([
        '--device',
        'pro',
        '--usb',
      ], environment: const {});
      expect(o.deviceQuery, 'pro');
      expect(o.udid, isNull);
      expect(o.usbOnly, isTrue);
      expect(
        IosInstallOptions.parse([
          '--usb',
          '--network',
        ], environment: const {}).validate(),
        isNotNull,
      );
    });
  });

  group('device matching', () {
    const usb = IosDevice('AAA', "Ada's iPhone 15 Pro");
    const wifi = IosDevice('BBB', 'Work iPad', network: true);
    const devices = [usb, wifi];

    test('by udid, name substring and none', () {
      expect(matchDevice(devices, udid: 'bbb'), wifi);
      expect(matchDevice(devices, query: 'ipad'), wifi);
      expect(matchDevice(devices, query: '15 pro'), usb);
      expect(matchDevice(devices, query: 'pixel'), isNull);
    });

    test('merge prefers USB for the same udid', () {
      final merged = mergeDevices([
        const IosDevice('AAA', 'Phone', network: true),
        const IosDevice('AAA', 'Phone'),
        wifi,
      ]);
      expect(merged.length, 2);
      expect(merged.firstWhere((d) => d.udid == 'AAA').network, isFalse);
    });

    test('idevice_id output and devicectl network transport', () {
      expect(
        IosInstaller.parseIdeviceIdOutput('AAA (USB)\nBBB (Network)\n\n'),
        ['AAA', 'BBB'],
      );
      final raw = jsonEncode({
        'result': {
          'devices': [
            {
              'deviceProperties': {'name': 'Desk', 'osVersionNumber': '18.1'},
              'hardwareProperties': {
                'platform': 'iOS',
                'udid': 'NET1',
                'marketingName': 'iPhone 15',
              },
              'connectionProperties': {
                'transportType': 'localNetwork',
                'pairingState': 'paired',
              },
            },
            {
              'deviceProperties': {'name': 'Gone'},
              'hardwareProperties': {'platform': 'iOS', 'udid': 'OFF'},
              'connectionProperties': {
                'pairingState': 'paired',
                'tunnelState': 'unavailable',
              },
            },
          ],
        },
      });
      final d = IosInstaller.parseDevicectlDevices(raw).single;
      expect(d.udid, 'NET1');
      expect(d.network, isTrue);
      expect(d.toString(), contains('Wi-Fi'));
      expect(d.toString(), contains('iOS 18.1'));
    });

    test('isLikelyEmail', () {
      expect(isLikelyEmail('me@icloud.com'), isTrue);
      expect(isLikelyEmail('nope'), isFalse);
    });
  });
}
