import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:dart_conformance/dart_conformance.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption(
      'suite',
      allowed: ['all', 'language', 'hot_reload'],
      defaultsTo: 'all',
      help: 'Which Dart SDK test suite(s) to run.',
    )
    ..addOption(
      'filter',
      help: 'Optional regex filter applied to test IDs (e.g. "language/closure|hot_reload/add_").',
    )
    ..addOption(
      'exclude',
      help: 'Optional regex filter to skip matching test IDs.',
    )
    ..addOption(
      'cache-dir',
      defaultsTo: '.sdk_cache',
      help: 'Path to the synced dart-lang/sdk sparse checkout.',
    )
    ..addOption(
      'pin',
      defaultsTo: 'sdk_pin.json',
      help: 'Path to sdk_pin.json for commit metadata.',
    )
    ..addOption(
      'concurrency',
      abbr: 'j',
      defaultsTo: '${Platform.numberOfProcessors}',
      help: 'Number of parallel worker isolates.',
    )
    ..addOption(
      'timeout',
      defaultsTo: '10',
      help: 'Per-test timeout in seconds.',
    )
    ..addOption(
      'diff',
      allowed: ['none', 'failures', 'all'],
      defaultsTo: 'none',
      help: 'Run differential comparison against the host `dart` VM.',
    )
    ..addOption(
      'baseline',
      defaultsTo: 'reports/baseline.json',
      help: 'Path to saved baseline JSON for regression checks/updates.',
    )
    ..addOption(
      'report-json',
      help: 'Write full JSON results to this path (defaults to --baseline when --update-baseline is set).',
    )
    ..addOption(
      'report-md',
      help: 'Write Markdown conformance report to this path.',
    )
    ..addFlag(
      'check-baseline',
      negatable: false,
      help: 'Fail with exit code 1 if any test that passed in --baseline now fails.',
    )
    ..addFlag(
      'update-baseline',
      negatable: false,
      help: 'Overwrite --baseline with the current run results.',
    )
    ..addFlag(
      'merge-baseline',
      negatable: false,
      help: 'Merge this partial run into --baseline (only replacing tests executed now).',
    )
    ..addFlag(
      'only-failing',
      negatable: false,
      help: 'Skip tests already passing in --baseline (fast iteration on failures).',
    )
    ..addFlag(
      'include-static-errors',
      negatable: false,
      help: 'Also execute compile-time static error tests instead of skipping them.',
    )
    ..addFlag(
      'include-experiments',
      negatable: false,
      help: 'Also execute tests requiring --enable-experiment flags.',
    )
    ..addFlag(
      'verbose',
      abbr: 'v',
      negatable: false,
      help: 'Print every failing test as it finishes.',
    )
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show usage.');

  final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on FormatException catch (e) {
    stderr.writeln('Error: ${e.message}\n');
    stderr.writeln(parser.usage);
    exitCode = 2;
    return;
  }

  if (args.flag('help')) {
    stdout.writeln(
      'Usage: dart run bin/run_conformance.dart [options]\n\n${parser.usage}',
    );
    return;
  }

  final suiteOpt = args.option('suite')!;
  final filter = args.option('filter');
  final excludePattern = args.option('exclude');
  final excludeRegex = excludePattern == null ? null : RegExp(excludePattern);
  final cacheDir = p.normalize(p.absolute(args.option('cache-dir')!));
  final concurrency = int.parse(args.option('concurrency')!);
  final timeoutSecs = int.parse(args.option('timeout')!);
  final diffMode = args.option('diff')!;
  final baselinePath = args.option('baseline')!;
  final checkBaseline = args.flag('check-baseline');
  final updateBaseline = args.flag('update-baseline');
  final mergeBaseline = args.flag('merge-baseline');
  final onlyFailing = args.flag('only-failing');
  final includeStaticErrors = args.flag('include-static-errors');
  final includeExperiments = args.flag('include-experiments');
  final verbose = args.flag('verbose');

  if (!Directory(cacheDir).existsSync()) {
    stderr.writeln(
      'SDK cache not found at $cacheDir.\n'
      'Run `dart run bin/sync_sdk_tests.dart` first.',
    );
    exitCode = 2;
    return;
  }

  // Read pinned SDK commit metadata.
  var sdkCommit = 'unknown';
  final pinFile = File(args.option('pin')!);
  if (pinFile.existsSync()) {
    final pinJson = jsonDecode(pinFile.readAsStringSync()) as Map<String, dynamic>;
    sdkCommit = pinJson['commit'] as String? ?? 'unknown';
  }

  final baselineFile = File(baselinePath);
  final prevBaseline = baselineFile.existsSync()
      ? loadBaseline(baselineFile)
      : null;

  final runLanguage = suiteOpt == 'all' || suiteOpt == 'language';
  final runHotReload = suiteOpt == 'all' || suiteOpt == 'hot_reload';

  var languageCases = runLanguage
      ? discoverLanguageTests(
          cacheDir,
          filter: filter,
          includeStaticErrors: includeStaticErrors,
          includeExperiments: includeExperiments,
        )
      : <LanguageTestCase>[];

  var hotReloadCases = runHotReload
      ? discoverHotReloadTests(cacheDir, filter: filter)
      : <HotReloadTestCase>[];

  if (excludeRegex != null) {
    languageCases = languageCases
        .where((c) => !excludeRegex.hasMatch(c.id))
        .toList();
    hotReloadCases = hotReloadCases
        .where((c) => !excludeRegex.hasMatch(c.id))
        .toList();
  }
  if (onlyFailing && prevBaseline != null) {
    languageCases = languageCases.where((c) {
      if (c.isSkipped) return false;
      final prev = prevBaseline[c.id];
      return prev == null || prev.status.isFail;
    }).toList();
    hotReloadCases = hotReloadCases.where((c) {
      if (c.isSkipped) return false;
      final prev = prevBaseline[c.id];
      return prev == null || prev.status.isFail;
    }).toList();
  }

  final langById = {for (final c in languageCases) c.id: c};

  stdout.writeln(
    'Discovered ${languageCases.length} language cases '
    '(${languageCases.where((c) => !c.isSkipped).length} runnable) and '
    '${hotReloadCases.length} hot_reload cases '
    '(${hotReloadCases.where((c) => !c.isSkipped).length} runnable).',
  );
  stdout.writeln(
    'Running on tom_d4rt_ast with concurrency=$concurrency, timeout=${timeoutSecs}s...',
  );

  final totalSw = Stopwatch()..start();
  final executor = ParallelConformanceExecutor(
    sdkCacheDir: cacheDir,
    concurrency: concurrency,
    testTimeout: Duration(seconds: timeoutSecs),
  );

  var passSoFar = 0;
  var failSoFar = 0;
  var skipSoFar = 0;
  var lastProgressMs = 0;

  var results = await executor.runAll(
    languageCases: languageCases,
    hotReloadCases: hotReloadCases,
    onProgress: (completed, total, r) {
      if (r.status.isPass) {
        passSoFar++;
      } else if (r.status.isSkip) {
        skipSoFar++;
      } else {
        failSoFar++;
        if (verbose) {
          stdout.writeln(
            '  [FAIL:${r.status.wireName}] ${r.id}: ${r.errorSignature ?? ''}',
          );
        }
      }
      final nowMs = totalSw.elapsedMilliseconds;
      if (completed == total || nowMs - lastProgressMs >= 2000) {
        lastProgressMs = nowMs;
        final exec = passSoFar + failSoFar;
        final pct = exec == 0 ? 0.0 : (passSoFar * 100.0) / exec;
        stdout.writeln(
          '  Progress: $completed/$total | pass=$passSoFar (${pct.toStringAsFixed(1)}%) '
          '| fail=$failSoFar | skip=$skipSoFar '
          '| ${(nowMs / 1000).toStringAsFixed(1)}s',
        );
      }
    },
  );

  // Optional differential check against the host `dart` VM.
  if (diffMode != 'none' && languageCases.isNotEmpty) {
    final vmRunner = HostDartVmRunner(sdkCacheDir: cacheDir);
    final targets = <int>[];
    for (var i = 0; i < results.length; i++) {
      final r = results[i];
      if (r.suite != ConformanceSuite.language || r.status.isSkip) continue;
      if (diffMode == 'all' || (diffMode == 'failures' && r.status.isFail)) {
        targets.add(i);
      }
    }
    stdout.writeln(
      'Running host Dart VM differential check on ${targets.length} language tests (mode=$diffMode)...',
    );
    var done = 0;
    final batchSize = concurrency.clamp(1, 8);
    for (var start = 0; start < targets.length; start += batchSize) {
      final end = (start + batchSize).clamp(0, targets.length);
      final slice = targets.sublist(start, end);
      final updated = await Future.wait(
        slice.map((idx) {
          final r = results[idx];
          final tc = langById[r.id]!;
          return vmRunner.compareLanguageResult(
            tc,
            r,
            timeout: Duration(seconds: timeoutSecs + 5),
          );
        }),
      );
      for (var j = 0; j < slice.length; j++) {
        results[slice[j]] = updated[j];
      }
      done += slice.length;
      if (done == targets.length || done % 50 == 0) {
        stdout.writeln('  VM diff progress: $done/${targets.length}');
      }
    }
  }

  totalSw.stop();

  // Baseline comparison (if checking or if baseline already exists).
  BaselineComparison? baselineDiff;
  if (prevBaseline != null) {
    final scopedSuites = <ConformanceSuite>{
      if (runLanguage) ConformanceSuite.language,
      if (runHotReload) ConformanceSuite.hotReload,
    };
    final isFullRun = filter == null && excludeRegex == null && !onlyFailing;
    // Only consider removed tests when unfiltered.
    baselineDiff = compareToBaseline(
      results,
      prevBaseline,
      scopedSuites: isFullRun ? scopedSuites : const {},
    );
  }

  final resultsForWrite = (mergeBaseline && prevBaseline != null)
      ? _mergeIntoBaseline(prevBaseline, results)
      : results;

  final dartSdkVersion = Platform.version.split(' ').first;

  // Write JSON report / baseline.
  final jsonOutPath = args.option('report-json') ??
      ((updateBaseline || mergeBaseline) ? baselinePath : null);
  if (jsonOutPath != null) {
    final outFile = File(jsonOutPath);
    outFile.parent.createSync(recursive: true);
    final payload = buildJsonReport(
      results: resultsForWrite,
      sdkCommit: sdkCommit,
      dartSdkVersion: dartSdkVersion,
      totalDurationMs: totalSw.elapsedMilliseconds,
    );
    outFile.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(payload)}\n',
    );
    stdout.writeln(
      mergeBaseline
          ? 'Merged ${results.length} result(s) into baseline: ${outFile.path}'
          : 'Wrote JSON report: ${outFile.path}',
    );
  }

  // Write Markdown report.
  final mdOutPath = args.option('report-md');
  if (mdOutPath != null) {
    final outFile = File(mdOutPath);
    outFile.parent.createSync(recursive: true);
    final md = buildMarkdownReport(
      results: resultsForWrite,
      sdkCommit: sdkCommit,
      dartSdkVersion: dartSdkVersion,
      totalDurationMs: totalSw.elapsedMilliseconds,
      baselineDiff: baselineDiff,
    );
    outFile.writeAsStringSync(md);
    stdout.writeln('Wrote Markdown report: ${outFile.path}');
  }

  // Print concise terminal summary.
  _printSummary(
    results,
    totalSw.elapsedMilliseconds,
    baselineDiff,
    mergedTotal: mergeBaseline && prevBaseline != null ? resultsForWrite : null,
  );

  if (checkBaseline) {
    if (!baselineFile.existsSync()) {
      stderr.writeln(
        'Error: --check-baseline requested but baseline not found at $baselinePath.',
      );
      exitCode = 2;
      return;
    }
    if (baselineDiff != null && baselineDiff.hasRegressions) {
      stderr.writeln(
        '\nFAILED: ${baselineDiff.regressions.length} conformance regression(s) detected!',
      );
      for (final r in baselineDiff.regressions.take(25)) {
        stderr.writeln(
          '  REGRESSION ${r.id} [${r.status.wireName}]: ${r.errorSignature ?? ''}',
        );
      }
      exitCode = 1;
      return;
    }
    stdout.writeln('\nPASSED baseline check: 0 regressions.');
  }
}

List<TestResult> _mergeIntoBaseline(
  Map<String, TestResult> prevBaseline,
  List<TestResult> updated,
) {
  final merged = Map<String, TestResult>.from(prevBaseline);
  for (final r in updated) {
    merged[r.id] = r;
  }
  final sorted = merged.values.toList()
    ..sort((a, b) => a.id.compareTo(b.id));
  return sorted;
}

void _printSummary(
  List<TestResult> results,
  int durationMs,
  BaselineComparison? diff, {
  List<TestResult>? mergedTotal,
}) {
  final bySuite = <ConformanceSuite, StatusCounts>{};
  final overall = StatusCounts();
  for (final r in results) {
    overall.add(r);
    bySuite.putIfAbsent(r.suite, StatusCounts.new).add(r);
  }
  stdout.writeln('\n=== Dart SDK Conformance Summary (${(durationMs / 1000).toStringAsFixed(1)}s) ===');
  for (final suite in ConformanceSuite.values) {
    final c = bySuite[suite];
    if (c == null) continue;
    stdout.writeln(
      '  ${suite.wireName.padRight(11)}: '
      '${c.pass}/${c.executed} passed (${c.passRate.toStringAsFixed(1)}%) | '
      'compile=${c.failCompile} expect=${c.failExpect} runtime=${c.failRuntime} '
      'reload=${c.failReload} timeout=${c.failTimeout} | '
      'skip=${c.skipped}',
    );
  }
  stdout.writeln(
    '  TOTAL      : '
    '${overall.pass}/${overall.executed} passed (${overall.passRate.toStringAsFixed(1)}%)',
  );
  if (mergedTotal != null) {
    final mergedOverall = StatusCounts();
    for (final r in mergedTotal) {
      mergedOverall.add(r);
    }
    stdout.writeln(
      '  MERGED     : '
      '${mergedOverall.pass}/${mergedOverall.executed} passed (${mergedOverall.passRate.toStringAsFixed(1)}%)',
    );
  }
  if (diff != null) {
    stdout.writeln(
      '  Baseline   : regressions=${diff.regressions.length}, '
      'improvements=${diff.improvements.length}, '
      'added=${diff.added.length}, removed=${diff.removed.length}',
    );
  }
}
