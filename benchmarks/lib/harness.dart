/// Lightweight pure-Dart benchmark harness shared across Dart JIT, Dart AOT,
/// DartNative Go (AST interpreter), and Simulator/Device runs.
///
/// Zero external dependencies (`dart:core` + `dart:convert` only) so the exact
/// same source compiles into an `.ast` bundle and runs natively in JIT/AOT.
library;

/// Category grouping for benchmark reporting.
abstract class BenchCategory {
  static const String loopsAndLists = 'loops_and_lists';
  static const String sorting = 'sorting';
  static const String smallCalls = 'small_calls';
  static const String json = 'json';
}

/// Base class for all benchmark workloads.
///
/// Subclasses implement [setup] (untimed fixture generation), [run] (one timed
/// unit of work returning an integer checksum to defeat dead-code elimination
/// and verify cross-engine correctness).
abstract class BenchCase {
  final String name;
  final String category;
  final String source;
  final String description;

  const BenchCase({
    required this.name,
    required this.category,
    required this.source,
    required this.description,
  });

  /// One-time untimed setup before warmup & measurement.
  void setup() {}

  /// Single timed iteration. Must return a deterministic [int] checksum.
  int run();
}

/// Statistical summary for a single benchmark across [sampleCount] timed batches.
class BenchMeasurement {
  final String name;
  final String category;
  final String source;
  final String description;
  final int checksum;
  final int batchSize;
  final int sampleCount;
  final double minUs;
  final double medianUs;
  final double meanUs;
  final double p95Us;
  final double maxUs;
  final double totalElapsedMs;
  final List<double> samplesUs;

  const BenchMeasurement({
    required this.name,
    required this.category,
    required this.source,
    required this.description,
    required this.checksum,
    required this.batchSize,
    required this.sampleCount,
    required this.minUs,
    required this.medianUs,
    required this.meanUs,
    required this.p95Us,
    required this.maxUs,
    required this.totalElapsedMs,
    required this.samplesUs,
  });

  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'category': category,
    'source': source,
    'description': description,
    'checksum': checksum,
    'batchSize': batchSize,
    'sampleCount': sampleCount,
    'minUs': minUs,
    'medianUs': medianUs,
    'meanUs': meanUs,
    'p95Us': p95Us,
    'maxUs': maxUs,
    'totalElapsedMs': totalElapsedMs,
    'samplesUs': samplesUs,
  };
}

/// Measures [bench] with warmup + auto-calibrated batching so fast AOT kernels
/// avoid timer quantization while interpreted kernels finish promptly.
BenchMeasurement measureBenchmark(
  BenchCase bench, {
  int warmupMs = 120,
  int minSampleMs = 30,
  int sampleCount = 7,
  int maxBatchSize = 20000,
}) {
  bench.setup();

  // 1. Warmup phase: primes Dart JIT tiers and AstFastCompiler loop caches.
  var lastChecksum = 0;
  var warmupOps = 0;
  final warmSw = Stopwatch()..start();
  while (warmupOps < 1 || warmSw.elapsedMilliseconds < warmupMs) {
    lastChecksum = bench.run();
    warmupOps++;
    if (warmSw.elapsedMilliseconds >= warmupMs) break;
    if (warmupOps >= maxBatchSize * 4) break;
  }
  warmSw.stop();

  // 2. Calibrate batch size so each timed sample lasts ~minSampleMs.
  final warmUs = warmSw.elapsedMicroseconds;
  final estUsPerOp = warmUs > 0 ? warmUs / warmupOps : 1.0;
  final targetUs = minSampleMs * 1000.0;
  var batchSize = (targetUs / estUsPerOp).ceil();
  if (batchSize < 1) batchSize = 1;
  if (batchSize > maxBatchSize) batchSize = maxBatchSize;

  // 3. Collect timed samples.
  final samplesUs = <double>[];
  var totalMicros = 0;
  final expectedChecksum = lastChecksum;

  for (var s = 0; s < sampleCount; s++) {
    final sw = Stopwatch()..start();
    var acc = 0;
    for (var i = 0; i < batchSize; i++) {
      acc = bench.run();
    }
    sw.stop();
    if (acc != expectedChecksum) {
      throw StateError(
        'Non-deterministic checksum in ${bench.name}: '
        'expected $expectedChecksum, got $acc',
      );
    }
    final elapsedUs = sw.elapsedMicroseconds;
    totalMicros += elapsedUs;
    samplesUs.add(elapsedUs / batchSize);
  }

  final sorted = List<double>.of(samplesUs)..sort();
  final minUs = sorted.first;
  final maxUs = sorted.last;
  final mid = sorted.length ~/ 2;
  final medianUs = sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) / 2.0;
  var sumUs = 0.0;
  for (final v in sorted) {
    sumUs += v;
  }
  final meanUs = sumUs / sorted.length;
  var p95Index = ((sorted.length - 1) * 0.95).ceil();
  if (p95Index >= sorted.length) p95Index = sorted.length - 1;
  final p95Us = sorted[p95Index];

  return BenchMeasurement(
    name: bench.name,
    category: bench.category,
    source: bench.source,
    description: bench.description,
    checksum: expectedChecksum,
    batchSize: batchSize,
    sampleCount: sampleCount,
    minUs: minUs,
    medianUs: medianUs,
    meanUs: meanUs,
    p95Us: p95Us,
    maxUs: maxUs,
    totalElapsedMs: totalMicros / 1000.0,
    samplesUs: samplesUs,
  );
}
