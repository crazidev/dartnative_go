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

    test('requires a signing choice', () {
      final o = IosInstallOptions.parse(const [], environment: const {});
      expect(o.validate(), contains('--apple-id'));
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
}
