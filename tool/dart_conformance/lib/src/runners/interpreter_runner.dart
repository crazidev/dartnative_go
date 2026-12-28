/// Single-test execution engine for running Dart SDK `language` and
/// `hot_reload` test cases directly on `tom_d4rt_ast`'s `D4rtRunner`.
library;

import 'dart:async';

import 'package:tom_d4rt_ast/runtime.dart';

import '../ast_converter.dart';
import '../models.dart';
import '../shims/expect_bridge.dart';
import '../shims/reload_test_bridge.dart';
import '../test_discovery.dart';

/// Executes one [LanguageTestCase] on a fresh [D4rtRunner] inside a guarded
/// zone that silences guest `print()` spam and captures uncaught async errors.
Future<TestResult> runLanguageTestOnInterpreter(
  LanguageTestCase testCase, {
  required ConformanceBundler bundler,
  Duration timeout = const Duration(seconds: 10),
}) async {
  if (testCase.isSkipped) {
    return TestResult(
      id: testCase.id,
      suite: ConformanceSuite.language,
      category: testCase.category,
      relativePath: testCase.relativePath,
      subtest: testCase.subtest,
      status: testCase.skipStatus!,
      skipReason: testCase.skipReason,
    );
  }

  final sw = Stopwatch()..start();

  // Step 1: Compile Dart source (+ transitive local imports) into AstBundle.
  final CompiledBundle compiled;
  try {
    compiled = await bundler.compileLanguageTest(
      entryFilePath: testCase.filePath,
      entrySource: testCase.source,
    );
  } catch (e) {
    sw.stop();
    final msg = '$e';
    return TestResult(
      id: testCase.id,
      suite: ConformanceSuite.language,
      category: testCase.category,
      relativePath: testCase.relativePath,
      subtest: testCase.subtest,
      status: TestStatus.failCompile,
      durationMs: sw.elapsedMilliseconds,
      errorSignature: normalizeErrorSignature(msg),
      errorDetail: truncateError(msg),
    );
  }

  // Step 2: Configure D4rtRunner with full permissions and package:expect shims.
  final asyncTracker = AsyncTestTracker();
  final runner = D4rtRunner()
    ..grant(FilesystemPermission.any)
    ..grant(NetworkPermission.any)
    ..grant(ProcessRunPermission.any)
    ..grant(IsolatePermission.any)
    ..grant(DangerousPermission.any);

  registerExpectBridges(runner, asyncTracker: asyncTracker);

  final uncaughtError = Completer<Object>();
  runner.onUncaughtError = (error, stackTrace) {
    if (!uncaughtError.isCompleted) {
      uncaughtError.complete(unwrapScriptError(error));
    }
  };

  // Step 3: Execute `main()` in a print-silenced zone and await completion
  // (including any `asyncStart()`/`asyncEnd()` callbacks).
  Object? caughtError;
  try {
    await runZoned(
      () async {
        final raw = runner.executeBundle(
          compiled.bundle,
          entryPoint: compiled.bundle.entryPointUri,
          moduleFingerprints: compiled.fingerprints,
        );
        if (raw is Future) {
          await Future.any<Object?>([
            raw,
            uncaughtError.future.then<Object?>((err) => throw err),
          ]).timeout(timeout);
        }
        if (asyncTracker.isActive && asyncTracker.pendingCount > 0) {
          await Future.any<Object?>([
            asyncTracker.done,
            uncaughtError.future.then<Object?>((err) => throw err),
          ]).timeout(timeout);
        }
        // Drain microtasks to surface any immediate unhandled callback error.
        await Future<void>.delayed(Duration.zero);
        if (uncaughtError.isCompleted) {
          throw await uncaughtError.future;
        }
      },
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) {
          // Swallow guest test stdout so conformance CLI output stays clean.
        },
      ),
    );
  } catch (error) {
    caughtError = unwrapScriptError(error);
  } finally {
    sw.stop();
  }

  return _classifyLanguageOutcome(
    testCase: testCase,
    caughtError: caughtError,
    durationMs: sw.elapsedMilliseconds,
  );
}

/// Executes one [HotReloadTestCase] on `D4rtRunner` with a live
/// [DeclarationRegistry] and `package:reload_test/reload_test_utils.dart`
/// driving each generation reload.
Future<TestResult> runHotReloadTestOnInterpreter(
  HotReloadTestCase testCase, {
  required ConformanceBundler bundler,
  Duration timeout = const Duration(seconds: 15),
}) async {
  if (testCase.isSkipped) {
    return TestResult(
      id: testCase.id,
      suite: ConformanceSuite.hotReload,
      category: 'hot_reload',
      relativePath: testCase.relativePath,
      status: testCase.skipStatus!,
      skipReason: testCase.skipReason,
    );
  }

  final sw = Stopwatch()..start();

  // Step 1: Compile generation 0.
  final CompiledBundle gen0;
  try {
    gen0 = await bundler.compileVirtualProject(
      files: testCase.generations[0]!,
      packageName: 'hot_reload_test',
    );
  } catch (e) {
    sw.stop();
    final msg = '$e';
    return TestResult(
      id: testCase.id,
      suite: ConformanceSuite.hotReload,
      category: 'hot_reload',
      relativePath: testCase.relativePath,
      status: TestStatus.failCompile,
      durationMs: sw.elapsedMilliseconds,
      errorSignature: normalizeErrorSignature(msg),
      errorDetail: truncateError(msg),
    );
  }

  // Step 2: Set up D4rtRunner with DeclarationRegistry + expect & reload_test bridges.
  final registry = DeclarationRegistry();
  final asyncTracker = AsyncTestTracker();
  final runner = D4rtRunner(declarationRegistry: registry)
    ..grant(FilesystemPermission.any)
    ..grant(NetworkPermission.any)
    ..grant(ProcessRunPermission.any)
    ..grant(IsolatePermission.any)
    ..grant(DangerousPermission.any);

  final session = HotReloadSession(
    runner: runner,
    bundler: bundler,
    generations: testCase.generations,
    expectedErrors: testCase.expectedErrors,
    packageName: 'hot_reload_test',
  );

  registerExpectBridges(runner, asyncTracker: asyncTracker);
  registerReloadTestBridge(runner, session);

  final uncaughtError = Completer<Object>();
  runner.onUncaughtError = (error, stackTrace) {
    if (!uncaughtError.isCompleted) {
      uncaughtError.complete(unwrapScriptError(error));
    }
  };

  Object? caughtError;
  try {
    await runZoned(
      () async {
        final raw = runner.executeBundle(
          gen0.bundle,
          entryPoint: gen0.bundle.entryPointUri,
          moduleFingerprints: gen0.fingerprints,
        );
        if (raw is Future) {
          await Future.any<Object?>([
            raw,
            uncaughtError.future.then<Object?>((err) => throw err),
          ]).timeout(timeout);
        }
        if (asyncTracker.isActive && asyncTracker.pendingCount > 0) {
          await Future.any<Object?>([
            asyncTracker.done,
            uncaughtError.future.then<Object?>((err) => throw err),
          ]).timeout(timeout);
        }
        await Future<void>.delayed(Duration.zero);
        if (uncaughtError.isCompleted) {
          throw await uncaughtError.future;
        }
      },
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) {},
      ),
    );
  } catch (error) {
    caughtError = unwrapScriptError(error);
  } finally {
    sw.stop();
  }

  if (caughtError == null) {
    return TestResult(
      id: testCase.id,
      suite: ConformanceSuite.hotReload,
      category: 'hot_reload',
      relativePath: testCase.relativePath,
      status: TestStatus.pass,
      durationMs: sw.elapsedMilliseconds,
    );
  }

  final msg = '$caughtError';
  final status = _classifyErrorStatus(caughtError, msg);
  return TestResult(
    id: testCase.id,
    suite: ConformanceSuite.hotReload,
    category: 'hot_reload',
    relativePath: testCase.relativePath,
    status: status,
    durationMs: sw.elapsedMilliseconds,
    errorSignature: normalizeErrorSignature(msg),
    errorDetail: truncateError(msg),
  );
}

TestStatus _classifyErrorStatus(Object caughtError, String msg) {
  if (caughtError is TimeoutException) return TestStatus.failTimeout;
  if (caughtError is HotReloadConformanceException ||
      msg.contains('HotReloadConformanceException:')) {
    return TestStatus.failReload;
  }
  if (caughtError is ConformanceExpectException ||
      msg.contains('ExpectException:')) {
    return TestStatus.failExpect;
  }
  if (caughtError is AstCompileException) return TestStatus.failCompile;
  return TestStatus.failRuntime;
}

TestResult _classifyLanguageOutcome({
  required LanguageTestCase testCase,
  required Object? caughtError,
  required int durationMs,
}) {
  // Expected runtime error (e.g. `//# 01: runtime error`).
  if (testCase.expectRuntimeError) {
    if (caughtError == null) {
      const msg = 'Expected runtime error, but test completed without throwing.';
      return TestResult(
        id: testCase.id,
        suite: ConformanceSuite.language,
        category: testCase.category,
        relativePath: testCase.relativePath,
        subtest: testCase.subtest,
        status: TestStatus.failExpect,
        durationMs: durationMs,
        errorSignature: msg,
        errorDetail: msg,
      );
    }
    if (caughtError is TimeoutException) {
      return TestResult(
        id: testCase.id,
        suite: ConformanceSuite.language,
        category: testCase.category,
        relativePath: testCase.relativePath,
        subtest: testCase.subtest,
        status: TestStatus.failTimeout,
        durationMs: durationMs,
        errorSignature: 'TimeoutException',
        errorDetail: '$caughtError',
      );
    }
    return TestResult(
      id: testCase.id,
      suite: ConformanceSuite.language,
      category: testCase.category,
      relativePath: testCase.relativePath,
      subtest: testCase.subtest,
      status: TestStatus.pass,
      durationMs: durationMs,
    );
  }

  if (caughtError == null) {
    return TestResult(
      id: testCase.id,
      suite: ConformanceSuite.language,
      category: testCase.category,
      relativePath: testCase.relativePath,
      subtest: testCase.subtest,
      status: TestStatus.pass,
      durationMs: durationMs,
    );
  }

  final msg = '$caughtError';
  final status = _classifyErrorStatus(caughtError, msg);
  return TestResult(
    id: testCase.id,
    suite: ConformanceSuite.language,
    category: testCase.category,
    relativePath: testCase.relativePath,
    subtest: testCase.subtest,
    status: status,
    durationMs: durationMs,
    errorSignature: normalizeErrorSignature(msg),
    errorDetail: truncateError(msg),
  );
}
