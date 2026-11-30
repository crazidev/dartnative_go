/// Unified benchmark suite registry shared across:
/// - Native Dart JIT (`dart run`)
/// - Native Dart AOT (`dart compile exe` / release app build)
/// - DartNative Go Interpreter (`tom_d4rt_ast` on JIT & AOT)
/// - Simulator & Real Device UI benchmark runner
library;

import 'dart:convert';

import 'harness.dart';
import 'workloads/calls_bench.dart';
import 'workloads/json_bench.dart';
import 'workloads/loops_bench.dart';
import 'workloads/richards_bench.dart';
import 'workloads/sorting_lists_bench.dart';

export 'harness.dart';

/// Builds a fresh list of all 21 benchmark cases across all 4 categories.
List<BenchCase> createAllBenchmarks() => <BenchCase>[
  // 1. Loops & List Operations
  ForLoopBench(),
  ForLoopInlineBench(),
  ForInLoopBench(),
  ForEachLoopBench(),
  SieveBench(),
  FannkuchReduxBench(),
  ListOpsPipelineBench(),
  ListCollectionForBench(),

  // 2. Sorting
  QuickSortInPlaceBench(),
  QuickSortAllocBench(),
  ListSortNativeBench(),
  ListSortCustomBench(),

  // 3. Frequent Small Function Calls
  FibonacciBench(),
  CallsSyncDirectBench(),
  CallsSyncClosureBench(),
  CallsSyncPolymorphicBench(),
  BinaryTreesBench(),
  RichardsBench(),

  // 4. JSON Processing
  JsonDecodeNativeBench(),
  JsonEncodeNativeBench(),
  JsonRoundTripBench(),
  JsonParseTransformBench(),
];

/// Runs all (or [filter]-matched) benchmarks and returns the structured
/// [BenchMeasurement] list.
List<BenchMeasurement> runBenchmarkSuite({
  List<String>? filter,
  int warmupMs = 120,
  int minSampleMs = 30,
  int sampleCount = 7,
  void Function(BenchMeasurement result)? onEach,
}) {
  final all = createAllBenchmarks();
  final selected = (filter == null || filter.isEmpty)
      ? all
      : all
            .where(
              (b) => filter.any(
                (f) => b.name.contains(f) || b.category.contains(f),
              ),
            )
            .toList();

  final results = <BenchMeasurement>[];
  for (final bench in selected) {
    final m = measureBenchmark(
      bench,
      warmupMs: warmupMs,
      minSampleMs: minSampleMs,
      sampleCount: sampleCount,
    );
    results.add(m);
    if (onEach != null) onEach(m);
  }
  return results;
}

/// Convenience entry point returning a JSON string — ideal for invoking across
/// the Go AST interpreter boundary (`D4rtRunner.executeBundleAs<String>`) or
/// printing from CLI/device runners.
String runSuiteAsJson({
  String filterCsv = '',
  int warmupMs = 120,
  int minSampleMs = 30,
  int sampleCount = 7,
}) {
  final filter = filterCsv.trim().isEmpty
      ? null
      : filterCsv
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();

  final sw = Stopwatch()..start();
  final results = runBenchmarkSuite(
    filter: filter,
    warmupMs: warmupMs,
    minSampleMs: minSampleMs,
    sampleCount: sampleCount,
  );
  sw.stop();

  return jsonEncode(<String, Object?>{
    'suiteTotalMs': sw.elapsedMicroseconds / 1000.0,
    'count': results.length,
    'results': results.map((r) => r.toJson()).toList(),
  });
}
