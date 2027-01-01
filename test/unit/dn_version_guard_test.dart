import 'dart:convert';
import 'dart:io';

import 'package:dngo/src/cli/commands/command_line.dart';
import 'package:dngo/src/cli/diagnostics/dn_version_guard.dart';
import 'package:test/test.dart';

void main() {
  group('dn_version_guard', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('dn_version_guard_test_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    Directory createFakeDnSdk({
      String? enginePin,
      Map<String, Object?>? releaseState,
      Map<String, Object?>? releaseList,
    }) {
      final root = Directory('${tempRoot.path}/zero')
        ..createSync(recursive: true);
      final bin = Directory('${root.path}/bin')..createSync(recursive: true);
      File('${bin.path}/dn').writeAsStringSync('#!/bin/sh\n');
      if (enginePin != null) {
        final internal = Directory('${bin.path}/internal')
          ..createSync(recursive: true);
        File('${internal.path}/engine.version').writeAsStringSync('$enginePin\n');
      }
      if (releaseState != null || releaseList != null) {
        final cache = Directory('${bin.path}/cache')
          ..createSync(recursive: true);
        if (releaseState != null) {
          File('${cache.path}/dartnative_release.json')
              .writeAsStringSync(jsonEncode(releaseState));
        }
        if (releaseList != null) {
          File('${cache.path}/dn_release_list.json')
              .writeAsStringSync(jsonEncode(releaseList));
        }
      }
      return root;
    }

    test('shouldGuardDartNativeVersion exempts help/unknown/use/update only', () {
      expect(shouldGuardDartNativeVersion(DartGoCommand.help), isFalse);
      expect(shouldGuardDartNativeVersion(DartGoCommand.unknown), isFalse);
      expect(shouldGuardDartNativeVersion(DartGoCommand.use), isFalse);
      expect(shouldGuardDartNativeVersion(DartGoCommand.update), isFalse);

      expect(shouldGuardDartNativeVersion(DartGoCommand.start), isTrue);
      expect(shouldGuardDartNativeVersion(DartGoCommand.doctor), isTrue);
      expect(shouldGuardDartNativeVersion(DartGoCommand.build), isTrue);
      expect(shouldGuardDartNativeVersion(DartGoCommand.create), isTrue);
      expect(shouldGuardDartNativeVersion(DartGoCommand.prebuild), isTrue);
      expect(shouldGuardDartNativeVersion(DartGoCommand.prebuildInit), isTrue);
      expect(shouldGuardDartNativeVersion(DartGoCommand.open), isTrue);
      expect(shouldGuardDartNativeVersion(DartGoCommand.version), isTrue);
    });

    test('detects version from dartnative_release.json when pin matches', () {
      final sdk = createFakeDnSdk(
        enginePin: 'pin_117',
        releaseState: {
          'current': {'release': '1.17.0', 'pin': 'pin_117'},
        },
      );
      var spawned = false;
      final version = detectInstalledDartNativeVersion(
        environment: {'DN_INSTALL_DIR': sdk.path},
        isWindows: false,
        lookupOnPath: (_) => null,
        runDnVersion: (_) {
          spawned = true;
          return 'DartNative 9.9.9';
        },
      );
      expect(version, '1.17.0');
      expect(spawned, isFalse);
    });

    test('ignores stale dartnative_release.json and uses dn_release_list.json', () {
      final sdk = createFakeDnSdk(
        enginePin: 'pin_118',
        releaseState: {
          'current': {'release': '1.17.0', 'pin': 'pin_117'},
        },
        releaseList: {
          'releases': [
            {'release': '1.18.0', 'pin': 'pin_118'},
            {'release': '1.17.0', 'pin': 'pin_117'},
          ],
        },
      );
      var spawned = false;
      final version = detectInstalledDartNativeVersion(
        environment: {'DN_INSTALL_DIR': sdk.path},
        isWindows: false,
        lookupOnPath: (_) => null,
        runDnVersion: (_) {
          spawned = true;
          return null;
        },
      );
      expect(version, '1.18.0');
      expect(spawned, isFalse);
    });

    test('falls back to dn --version when cache metadata is absent', () {
      final sdk = createFakeDnSdk();
      final version = detectInstalledDartNativeVersion(
        environment: {'DN_INSTALL_DIR': sdk.path},
        isWindows: false,
        lookupOnPath: (_) => null,
        runDnVersion: (_) =>
            'DartNative 1.18.0 • framework edition abc • channel stable',
      );
      expect(version, '1.18.0');
    });

    test('proceeds silently when installed version matches required', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      var prompted = false;

      final outcome = await ensureSupportedDartNativeVersion(
        command: DartGoCommand.start,
        requiredVersion: '1.17.0',
        cliVersion: '1.1.2',
        isInteractive: true,
        detectInstalledVersion: () => '1.17.0',
        promptMismatch: ({
          required installedVersion,
          required requiredVersion,
          required cliVersion,
        }) {
          prompted = true;
          return DnVersionMismatchAction.cancel;
        },
        out: out,
        err: err,
      );

      expect(outcome, DnVersionGuardOutcome.proceed);
      expect(prompted, isFalse);
      expect(out.toString(), isEmpty);
      expect(err.toString(), isEmpty);
    });

    test('switches dn version when user selects switchToRequired', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      String? switchedExe;
      String? switchedTarget;

      final outcome = await ensureSupportedDartNativeVersion(
        command: DartGoCommand.start,
        requiredVersion: '1.17.0',
        cliVersion: '1.1.2',
        isInteractive: true,
        detectInstalledVersion: () => '1.18.0',
        resolveDnExecutable: () => '/home/user/zero/bin/dn',
        promptMismatch: ({
          required installedVersion,
          required requiredVersion,
          required cliVersion,
        }) {
          expect(installedVersion, '1.18.0');
          expect(requiredVersion, '1.17.0');
          return DnVersionMismatchAction.switchToRequired;
        },
        runDnUseSwitch: (dnExe, target) async {
          switchedExe = dnExe;
          switchedTarget = target;
          return 0;
        },
        out: out,
        err: err,
      );

      expect(outcome, DnVersionGuardOutcome.proceed);
      expect(switchedExe, '/home/user/zero/bin/dn');
      expect(switchedTarget, '1.17.0');
      expect(out.toString(), contains('DartNative SDK switched to 1.17.0'));
      expect(err.toString(), isEmpty);
    });

    test('aborts when user cancels mismatch prompt', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      var switched = false;

      final outcome = await ensureSupportedDartNativeVersion(
        command: DartGoCommand.doctor,
        requiredVersion: '1.17.0',
        cliVersion: '1.1.2',
        isInteractive: true,
        detectInstalledVersion: () => '1.18.0',
        promptMismatch: ({
          required installedVersion,
          required requiredVersion,
          required cliVersion,
        }) => DnVersionMismatchAction.cancel,
        runDnUseSwitch: (_, _) async {
          switched = true;
          return 0;
        },
        out: out,
        err: err,
      );

      expect(outcome, DnVersionGuardOutcome.abort);
      expect(switched, isFalse);
      expect(out.toString(), contains('dn use 1.17.0'));
    });

    test('warns without prompting in non-interactive shells', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      var prompted = false;

      final outcome = await ensureSupportedDartNativeVersion(
        command: DartGoCommand.build,
        requiredVersion: '1.17.0',
        cliVersion: '1.1.2',
        isInteractive: false,
        detectInstalledVersion: () => '1.18.0',
        promptMismatch: ({
          required installedVersion,
          required requiredVersion,
          required cliVersion,
        }) {
          prompted = true;
          return DnVersionMismatchAction.cancel;
        },
        out: out,
        err: err,
      );

      expect(outcome, DnVersionGuardOutcome.proceed);
      expect(prompted, isFalse);
      expect(err.toString(), contains('requires 1.17.0'));
    });

    test('skips check when DNGO_SKIP_DN_CHECK=1', () async {
      var detected = false;
      final outcome = await ensureSupportedDartNativeVersion(
        command: DartGoCommand.start,
        environment: {'DNGO_SKIP_DN_CHECK': '1'},
        detectInstalledVersion: () {
          detected = true;
          return '1.18.0';
        },
      );
      expect(outcome, DnVersionGuardOutcome.proceed);
      expect(detected, isFalse);
    });
  });
}
