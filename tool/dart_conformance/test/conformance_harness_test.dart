import 'dart:io';

import 'package:dart_conformance/dart_conformance.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final sdkCache = p.normalize(p.absolute('.sdk_cache'));
  final bundler = ConformanceBundler(sdkCacheDir: sdkCache);

  group('package:expect bridge & language runner', () {
    test('runs positive Expect assertions including interpreted == and throws', () async {
      final tmp = Directory.systemTemp.createTempSync('dn_conf_lang_');
      try {
        final file = File(p.join(tmp.path, 'sample_test.dart'));
        const source = r'''
import 'package:expect/expect.dart';

class Box {
  final int v;
  Box(this.v);
  @override
  bool operator ==(Object other) => other is Box && other.v == v;
}

class MyErr {
  final String msg;
  MyErr(this.msg);
}

void main() {
  Expect.equals(42, 40 + 2);
  Expect.notEquals(1, 2);
  Expect.isTrue(true);
  Expect.isFalse(false);
  Expect.isNull(null);
  Expect.isNotNull('ok');
  Expect.equals(Box(7), Box(7));
  Expect.listEquals([1, 2, 3], [1, 2, 3]);
  Expect.mapEquals({'a': 1}, {'a': 1});
  Expect.deepEquals({'x': [1, 2]}, {'x': [1, 2]});
  Expect.approxEquals(3.14, 3.14001, 0.001);
  Expect.throws<MyErr>(() => throw MyErr('boom'), (e) => e.msg == 'boom');
  Expect.throwsRangeError(() => [1][5]);
}
''';
        file.writeAsStringSync(source);
        final res = await runLanguageTestOnInterpreter(
          LanguageTestCase(
            id: 'language/sample/sample_test',
            category: 'sample',
            filePath: file.path,
            relativePath: 'sample_test.dart',
            source: source,
          ),
          bundler: bundler,
        );
        expect(res.status, TestStatus.pass, reason: res.errorDetail);
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });

    test('classifies Expect assertion failure as failExpect', () async {
      final tmp = Directory.systemTemp.createTempSync('dn_conf_fail_');
      try {
        final file = File(p.join(tmp.path, 'fail_test.dart'));
        const source = r'''
import 'package:expect/expect.dart';
void main() {
  Expect.equals(1, 2);
}
''';
        file.writeAsStringSync(source);
        final res = await runLanguageTestOnInterpreter(
          LanguageTestCase(
            id: 'language/sample/fail_test',
            category: 'sample',
            filePath: file.path,
            relativePath: 'fail_test.dart',
            source: source,
          ),
          bundler: bundler,
        );
        expect(res.status, TestStatus.failExpect);
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });

    test('tracks asyncStart / asyncEnd completion', () async {
      final tmp = Directory.systemTemp.createTempSync('dn_conf_async_');
      try {
        final file = File(p.join(tmp.path, 'async_test.dart'));
        const source = r'''
import 'dart:async';
import 'package:expect/async_helper.dart';
import 'package:expect/expect.dart';

void main() {
  asyncStart();
  Future<void>.delayed(Duration(milliseconds: 10), () {
    Expect.equals(2, 1 + 1);
    asyncEnd();
  });
}
''';
        file.writeAsStringSync(source);
        final res = await runLanguageTestOnInterpreter(
          LanguageTestCase(
            id: 'language/sample/async_test',
            category: 'sample',
            filePath: file.path,
            relativePath: 'async_test.dart',
            source: source,
          ),
          bundler: bundler,
        );
        expect(res.status, TestStatus.pass, reason: res.errorDetail);
      } finally {
        tmp.deleteSync(recursive: true);
      }
    });
  });

  group('package:reload_test bridge & hot_reload runner', () {
    test('swaps top-level function body and preserves state across hotReload()', () async {
      final res = await runHotReloadTestOnInterpreter(
        HotReloadTestCase(
          id: 'hot_reload/synthetic_swap',
          name: 'synthetic_swap',
          dirPath: '',
          relativePath: 'tests/hot_reload/synthetic_swap',
          generations: {
            0: {
              'main.dart': r'''
import 'package:expect/expect.dart';
import 'package:reload_test/reload_test_utils.dart';

var counter = 0;
String label() => 'v0';

Future<void> main() async {
  counter = 10;
  Expect.equals('v0', label());
  Expect.equals(0, hotReloadGeneration);

  await hotReload();

  Expect.equals('v1', label());
  Expect.equals(10, counter);
  Expect.equals(1, hotReloadGeneration);
}
''',
            },
            1: {
              'main.dart': r'''
import 'package:expect/expect.dart';
import 'package:reload_test/reload_test_utils.dart';

var counter = 0;
String label() => 'v1';

Future<void> main() async {
  counter = 10;
  Expect.equals('v0', label());
  Expect.equals(0, hotReloadGeneration);

  await hotReload();

  Expect.equals('v1', label());
  Expect.equals(10, counter);
  Expect.equals(1, hotReloadGeneration);
}
''',
            },
          },
        ),
        bundler: bundler,
      );
      expect(res.status, TestStatus.pass, reason: res.errorDetail);
    });

    test('handles expectRejection: true on syntax error without incrementing generation', () async {
      final res = await runHotReloadTestOnInterpreter(
        HotReloadTestCase(
          id: 'hot_reload/synthetic_reject',
          name: 'synthetic_reject',
          dirPath: '',
          relativePath: 'tests/hot_reload/synthetic_reject',
          generations: {
            0: {
              'main.dart': r'''
import 'package:expect/expect.dart';
import 'package:reload_test/reload_test_utils.dart';

String label() => 'v0';

Future<void> main() async {
  Expect.equals('v0', label());
  await hotReload(expectRejection: true);
  Expect.equals('v0', label());
  Expect.equals(0, hotReloadGeneration);
}
''',
            },
            1: {
              'main.dart': 'class Broken { missing semicolon }',
            },
          },
          expectedErrors: const {1: 'syntax error'},
        ),
        bundler: bundler,
      );
      expect(res.status, TestStatus.pass, reason: res.errorDetail);
    });
  });

  group('discovery & baseline comparison', () {
    test('detects regressions and improvements against baseline', () {
      const aPass = TestResult(
        id: 'language/a',
        suite: ConformanceSuite.language,
        category: 'a',
        relativePath: 'a.dart',
        status: TestStatus.pass,
      );
      const aFail = TestResult(
        id: 'language/a',
        suite: ConformanceSuite.language,
        category: 'a',
        relativePath: 'a.dart',
        status: TestStatus.failRuntime,
        errorSignature: 'boom',
      );
      const bFail = TestResult(
        id: 'language/b',
        suite: ConformanceSuite.language,
        category: 'b',
        relativePath: 'b.dart',
        status: TestStatus.failExpect,
      );
      const bPass = TestResult(
        id: 'language/b',
        suite: ConformanceSuite.language,
        category: 'b',
        relativePath: 'b.dart',
        status: TestStatus.pass,
      );

      final diff = compareToBaseline(
        [aFail, bPass],
        {'language/a': aPass, 'language/b': bFail},
      );
      expect(diff.hasRegressions, isTrue);
      expect(diff.regressions.map((r) => r.id), ['language/a']);
      expect(diff.improvements.map((r) => r.id), ['language/b']);
    });

    test(
      'differential host Dart VM check reports both matchPass and interpreterGap',
      () async {
        final vmRunner = HostDartVmRunner(sdkCacheDir: sdkCache);

        // 1. Test that passes on both Dart VM and tom_d4rt_ast -> matchPass.
        final passCases = discoverLanguageTests(
          sdkCache,
          filter: r'^language/bool/has_environment_not_new_test$',
        );
        expect(passCases, isNotEmpty);
        final passInterp = await runLanguageTestOnInterpreter(
          passCases.first,
          bundler: bundler,
        );
        final passDiff = await vmRunner.compareLanguageResult(
          passCases.first,
          passInterp,
        );
        expect(passDiff.status, TestStatus.pass, reason: passDiff.errorDetail);
        expect(passDiff.diffOutcome, DiffOutcome.matchPass);

        // 2. Test that passes on Dart VM but fails on tom_d4rt_ast -> interpreterGap.
        // (bool_test used to be this example; the interpreter passes it now.)
        final gapCases = discoverLanguageTests(
          sdkCache,
          filter: r'^language/regress/regress24567_test$',
        );
        expect(gapCases, isNotEmpty);
        final gapInterp = await runLanguageTestOnInterpreter(
          gapCases.first,
          bundler: bundler,
        );
        final gapDiff = await vmRunner.compareLanguageResult(
          gapCases.first,
          gapInterp,
        );
        expect(gapDiff.status.isFail, isTrue);
        expect(gapDiff.diffOutcome, DiffOutcome.interpreterGap);
      },
      skip: !Directory(sdkCache).existsSync()
          ? 'Run `dart run bin/sync_sdk_tests.dart` to enable SDK cache tests'
          : false,
    );
  });
}
