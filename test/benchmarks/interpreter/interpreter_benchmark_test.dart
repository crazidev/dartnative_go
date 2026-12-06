/// Headless benchmark correctness + baseline performance log suite for the
/// DartNative Go AST interpreter (`tom_d4rt_ast`).
///
/// Verifies that every GitHub-sourced benchmark workload in `benchmarks/interpreter/`:
/// 1. Compiles cleanly into a `tom_d4rt_ast` bundle (`buildGuestAstBundle`).
/// 2. Produces the EXACT same deterministic checksum under the Go AST
///    interpreter as under native Dart.
/// 3. Emits structured `[bench]` latency & slowdown logs in the headless test
///    environment.
///
/// Run headless parity + quick timings:
/// ```sh
/// dn test test/benchmarks/ --reporter expanded
/// ```
///
/// Run full cross-engine comparison (JIT vs AOT vs Go-JIT vs Go-AOT) + persist
/// JSON/CSV/Markdown logs:
/// ```sh
/// dart run tool/benchmark_interpreter.dart
/// ```
library;

import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/cli/packaging/ast_builder.dart';
import 'package:dartnative_go/src/runner/ast_bundle_codec.dart';
import 'package:test/test.dart';
import 'package:tom_d4rt_ast/d4rt.dart' as ast;

// ignore: avoid_relative_lib_imports
import '../../../benchmarks/interpreter/lib/suite.dart';

/// Benchmarks are slow; they only run with `--dart-define=DN_BENCHMARK_TEST=true`.
const _runBenchmarks = bool.fromEnvironment('DN_BENCHMARK_TEST');

void main() {
  if (!_runBenchmarks) {
    test(
      'benchmarks',
      () {},
      skip: 'skipped by default; run with --dart-define=DN_BENCHMARK_TEST=true',
    );
    return;
  }
  final benchDir = Directory('benchmarks/interpreter');
  late ast.AstBundle bundle;
  late ast.D4rtRunner runner;
  final nativeMeasurements = <String, BenchMeasurement>{};
  final goMeasurements = <String, Map<String, dynamic>>{};

  setUpAll(() async {
    expect(
      benchDir.existsSync(),
      isTrue,
      reason: 'benchmarks/interpreter/ directory must exist at repo root',
    );

    final outDir = Directory('.dart_tool/benchmarks/headless_test')
      ..createSync(recursive: true);
    final bundleFile = File('${outDir.path}/benchmarks.ast');
    final build = await buildGuestAstBundle(
      benchDir,
      outputArg: bundleFile.absolute.path,
      force: true,
    );
    expect(build.success, isTrue, reason: 'AST build failed: ${build.error}');

    final bytes = await bundleFile.readAsBytes();
    bundle = decodeAstBundleBytes(bytes);

    runner = ast.D4rtRunner();
    runner.grant(ast.DangerousPermission.any);

    // Run native quick pass for all benchmarks (warmup=30ms, sample=10ms, n=3).
    final nativeList = runBenchmarkSuite(
      warmupMs: 30,
      minSampleMs: 10,
      sampleCount: 3,
    );
    for (final m in nativeList) {
      nativeMeasurements[m.name] = m;
    }

    // Run the exact same suite inside the Go AST interpreter.
    final rawGoJson = runner.executeBundleAs<String>(
      bundle,
      name: 'runBenchmarksJson',
      positionalArgs: const <Object?>['', 30, 10, 3],
    );
    final decoded = jsonDecode(rawGoJson) as Map<String, dynamic>;
    final goResults = (decoded['results'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    for (final r in goResults) {
      goMeasurements[r['name'] as String] = r;
    }

    // Emit headless performance log table for quick inspection.
    print('\n[bench] Headless JIT vs Go-AST parity & latency log:');
    print(
      '[bench] ${'benchmark'.padRight(26)} '
      '${'category'.padRight(16)} '
      '${'native_us'.padLeft(12)} '
      '${'go_us'.padLeft(12)} '
      '${'ratio'.padLeft(9)}',
    );
    for (final m in nativeList) {
      final go = goMeasurements[m.name];
      final goUs = (go?['medianUs'] as num?)?.toDouble() ?? double.nan;
      final ratio = m.medianUs > 0 ? goUs / m.medianUs : double.nan;
      print(
        '[bench] ${m.name.padRight(26)} '
        '${m.category.padRight(16)} '
        '${m.medianUs.toStringAsFixed(2).padLeft(12)} '
        '${goUs.toStringAsFixed(2).padLeft(12)} '
        '${'${ratio.toStringAsFixed(1)}x'.padLeft(9)}',
      );
    }
  });

  final cases = createAllBenchmarks();
  for (final category in <String>[
    BenchCategory.loopsAndLists,
    BenchCategory.sorting,
    BenchCategory.smallCalls,
    BenchCategory.json,
  ]) {
    group(category, () {
      for (final bench in cases.where((b) => b.category == category)) {
        test('${bench.name} matches native checksum under Go AST', () {
          final native = nativeMeasurements[bench.name];
          final go = goMeasurements[bench.name];
          expect(native, isNotNull, reason: 'Missing native result');
          expect(go, isNotNull, reason: 'Missing Go AST result');
          expect(
            go!['checksum'],
            equals(native!.checksum),
            reason:
                '${bench.name} checksum diverged between native and Go AST',
          );
          expect(
            (go['medianUs'] as num).toDouble(),
            greaterThan(0),
            reason: 'Expected positive latency measurement',
          );
        });
      }
    });
  }
}
