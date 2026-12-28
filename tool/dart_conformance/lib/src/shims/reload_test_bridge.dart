/// Native bridge for `package:reload_test/reload_test_utils.dart` that drives
/// `D4rtRunner` + `DeclarationRegistry` across hot-reload generations while
/// `main()` stays suspended at `await hotReload()`.
library;

import 'dart:async';

import 'package:tom_d4rt_ast/runtime.dart';

import '../ast_converter.dart';

/// Failure thrown when a hot-reload transition violates the test's expectation
/// (e.g. an expected reload failed to apply, or a reload expected to be
/// rejected was unexpectedly accepted).
class HotReloadConformanceException implements Exception {
  final String message;
  const HotReloadConformanceException(this.message);

  @override
  String toString() => 'HotReloadConformanceException: $message';
}

/// Manages generation state for a single `tests/hot_reload/<case>` execution.
class HotReloadSession {
  final D4rtRunner runner;
  final ConformanceBundler bundler;
  final Map<int, Map<String, String>> generations;
  final Map<int, String> expectedErrors;
  final String packageName;

  int _fileGeneration = 0;
  int _hotReloadGeneration = 0;
  int _hotRestartGeneration = 0;

  HotReloadSession({
    required this.runner,
    required this.bundler,
    required this.generations,
    this.expectedErrors = const {},
    this.packageName = 'hot_reload_test',
  });

  int get hotReloadGeneration => _hotReloadGeneration;
  int get hotRestartGeneration => _hotRestartGeneration;
  int get currentFileGeneration => _fileGeneration;

  /// Reloads the next generation (`_fileGeneration + 1`) into the live
  /// [D4rtRunner] without restarting `main()`.
  Future<void> hotReload({bool expectRejection = false}) async {
    // Yield one event-loop turn so gen 0's `executeBundle` finishes committing
    // its initial `DeclarationRegistry` generation before we open the next one.
    await Future<void>.delayed(Duration.zero);

    final nextGen = _fileGeneration + 1;
    final nextFiles = generations[nextGen];
    if (nextFiles == null) {
      throw HotReloadConformanceException(
        'Test called hotReload() for generation $nextGen, '
        'but only generations ${generations.keys.toList()..sort()} exist.',
      );
    }
    _fileGeneration = nextGen;

    final expectedError = expectedErrors[nextGen];

    // Step 1: Compile next generation's files into an AstBundle.
    CompiledBundle compiled;
    try {
      compiled = await bundler.compileVirtualProject(
        files: nextFiles,
        packageName: packageName,
      );
    } catch (compileError) {
      if (expectRejection || expectedError != null) {
        // Expected rejection at parse/compile time — keep previous generation.
        return;
      }
      throw HotReloadConformanceException(
        'Generation $nextGen failed to compile: $compileError',
      );
    }

    // Step 2: Apply the new generation into the live DeclarationRegistry via
    // `executeComponentBundle` (re-declares changed modules, updates
    // FunctionCell/ClassCell/VariableCell in place, rolls back on error, and
    // never re-invokes `main()`).
    try {
      runner.executeComponentBundle(
        compiled.bundle,
        entryPoint: compiled.bundle.entryPointUri,
        moduleFingerprints: compiled.fingerprints,
      );
    } catch (reloadError) {
      if (expectRejection || expectedError != null) {
        // Reload rejected and rolled back as expected.
        return;
      }
      throw HotReloadConformanceException(
        'Generation $nextGen reload failed: $reloadError',
      );
    }

    if (expectRejection) {
      throw HotReloadConformanceException(
        'Generation $nextGen was expected to be rejected '
        '${expectedError != null ? '(expected: "$expectedError") ' : ''}'
        'but tom_d4rt_ast accepted it.',
      );
    }

    _hotReloadGeneration++;
  }

  /// Simulates `hotRestart()` for reload tests that invoke it.
  Future<void> hotRestart() async {
    await Future<void>.delayed(Duration.zero);
    final nextGen = _fileGeneration + 1;
    final nextFiles = generations[nextGen];
    if (nextFiles == null) {
      throw HotReloadConformanceException(
        'Test called hotRestart() for generation $nextGen, '
        'but no files exist for that generation.',
      );
    }
    _fileGeneration = nextGen;
    _hotRestartGeneration++;
    final compiled = await bundler.compileVirtualProject(
      files: nextFiles,
      packageName: packageName,
    );
    runner.declarationRegistry?.clear();
    runner.executeBundle(
      compiled.bundle,
      entryPoint: compiled.bundle.entryPointUri,
      moduleFingerprints: compiled.fingerprints,
    );
  }
}

/// Registers `package:reload_test/reload_test_utils.dart` on [runner].
void registerReloadTestBridge(D4rtRunner runner, HotReloadSession session) {
  const lib = 'package:reload_test/reload_test_utils.dart';

  runner.registerGlobalGetter(
    'hotReloadGeneration',
    () => session.hotReloadGeneration,
    lib,
  );
  runner.registerGlobalGetter(
    'hotRestartGeneration',
    () => session.hotRestartGeneration,
    lib,
  );
  runner.registerGlobalGetter('isVmRuntime', () => true, lib);
  runner.registerGlobalGetter('isDdcRuntime', () => false, lib);

  runner.registerTopLevelFunction(
    'hotReload',
    (visitor, positional, named, typeArgs) {
      final rawExpectRejection = named['expectRejection'];
      final expectRejection = rawExpectRejection is BridgedInstance
          ? identical(rawExpectRejection.nativeObject, true)
          : identical(rawExpectRejection, true);
      return session.hotReload(expectRejection: expectRejection);
    },
    lib,
    signature: 'Future<void> hotReload({bool expectRejection = false})',
  );

  runner.registerTopLevelFunction(
    'hotRestart',
    (visitor, positional, named, typeArgs) => session.hotRestart(),
    lib,
    signature: 'Future<void> hotRestart()',
  );
}
