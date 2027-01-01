import 'dart:io';

import 'package:dngo/src/cli/diagnostics/dn_dart_locator.dart';
import 'package:test/test.dart';

void main() {
  group('dn_dart_locator', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('dn_dart_locator_test_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
      'prefers DartNative dart over stock Flutter dart when both are installed',
      () {
        // Simulate Flutter installed first on PATH and DartNative at ~/zero.
        final flutterBin = Directory('${tempRoot.path}/flutter/bin')
          ..createSync(recursive: true);
        File('${flutterBin.path}/flutter').writeAsStringSync('#!/bin/sh\n');
        File('${flutterBin.path}/dart').writeAsStringSync('#!/bin/sh\n');

        final fakeHome = Directory('${tempRoot.path}/home')
          ..createSync(recursive: true);
        final dnBin = Directory('${fakeHome.path}/zero/bin')
          ..createSync(recursive: true);
        File('${dnBin.path}/dn').writeAsStringSync('#!/bin/sh\n');
        File('${dnBin.path}/dart').writeAsStringSync('#!/bin/sh\n');

        final resolvedDart = resolveDartNativeDart(
          environment: {
            'HOME': fakeHome.path,
            'PATH': '${flutterBin.path}:${dnBin.path}',
          },
          isWindows: false,
          lookupOnPath: (exe) => exe == 'dn' ? '${dnBin.path}/dn' : null,
        );

        expect(resolvedDart, '${dnBin.path}/dart');
        expect(resolvedDart, isNot('${flutterBin.path}/dart'));
      },
    );

    test('uses DN_INSTALL_DIR override before PATH and default ~/zero', () {
      final customSdkBin = Directory('${tempRoot.path}/custom_dn/bin')
        ..createSync(recursive: true);
      File('${customSdkBin.path}/dn').writeAsStringSync('#!/bin/sh\n');
      File('${customSdkBin.path}/dart').writeAsStringSync('#!/bin/sh\n');

      final defaultHome = Directory('${tempRoot.path}/home')
        ..createSync(recursive: true);
      final defaultDnBin = Directory('${defaultHome.path}/zero/bin')
        ..createSync(recursive: true);
      File('${defaultDnBin.path}/dn').writeAsStringSync('#!/bin/sh\n');
      File('${defaultDnBin.path}/dart').writeAsStringSync('#!/bin/sh\n');

      final resolved = resolveDartNativeDart(
        environment: {
          'HOME': defaultHome.path,
          'DN_INSTALL_DIR': '${tempRoot.path}/custom_dn',
        },
        isWindows: false,
        lookupOnPath: (_) => null,
      );

      expect(resolved, '${customSdkBin.path}/dart');
    });

    test('follows symlinked dn on PATH to find sibling DartNative dart', () {
      final realSdkBin = Directory('${tempRoot.path}/opt/zero/bin')
        ..createSync(recursive: true);
      final realDn = File('${realSdkBin.path}/dn')
        ..writeAsStringSync('#!/bin/sh\n');
      File('${realSdkBin.path}/dart').writeAsStringSync('#!/bin/sh\n');

      final linkDir = Directory('${tempRoot.path}/usr_local_bin')
        ..createSync(recursive: true);
      final dnLink = Link('${linkDir.path}/dn')..createSync(realDn.path);

      final resolved = resolveDartNativeDart(
        environment: {'HOME': '${tempRoot.path}/empty_home'},
        isWindows: false,
        lookupOnPath: (exe) => exe == 'dn' ? dnLink.path : null,
      );

      expect(
        resolved,
        '${Directory(realSdkBin.resolveSymbolicLinksSync()).path}/dart',
      );
    });

    test('falls back to ~/zero/bin even when dn is not yet on PATH', () {
      final fakeHome = Directory('${tempRoot.path}/home')
        ..createSync(recursive: true);
      final dnBin = Directory('${fakeHome.path}/zero/bin')
        ..createSync(recursive: true);
      File('${dnBin.path}/dn').writeAsStringSync('#!/bin/sh\n');
      File('${dnBin.path}/dart').writeAsStringSync('#!/bin/sh\n');

      expect(
        resolveDartNativeDart(
          environment: {'HOME': fakeHome.path},
          isWindows: false,
          lookupOnPath: (_) => null,
        ),
        '${dnBin.path}/dart',
      );
      expect(
        resolveDartNativeDn(
          environment: {'HOME': fakeHome.path},
          isWindows: false,
          lookupOnPath: (_) => null,
        ),
        '${dnBin.path}/dn',
      );
    });

    test('falls back to bare dart or null when DartNative is not installed', () {
      final emptyHome = Directory('${tempRoot.path}/no_dn')
        ..createSync(recursive: true);

      expect(
        resolveDartNativeDart(
          environment: {'HOME': emptyHome.path},
          isWindows: false,
          lookupOnPath: (_) => null,
        ),
        'dart',
      );
      expect(
        resolveDartNativeDart(
          environment: {'HOME': emptyHome.path},
          isWindows: false,
          lookupOnPath: (_) => null,
          fallbackToPath: false,
        ),
        isNull,
      );
    });
  });
}
