/// Headless cross-engine benchmark orchestrator comparing:
/// - **JIT**: Native Dart VM (JIT)
/// - **AOT**: Native Dart AOT executable (`dart compile exe`)
/// - **Go (JIT)**: DartNative Go AST interpreter (`tom_d4rt_ast`) under Dart JIT
/// - **Go (AOT)**: DartNative Go AST interpreter (`tom_d4rt_ast`) compiled AOT
///   (mirrors release iOS/Android host builds!)
///
/// Builds the `.ast` bundle from `benchmarks/interpreter/`, compiles AOT binaries into
/// `.dart_tool/benchmarks/`, executes all selected engines, verifies exact
/// checksum parity across every engine, prints a full comparison table, and
/// persists JSON/CSV/Markdown performance logs under
/// `.dart_tool/benchmarks/logs/`.
///
/// Usage:
/// ```sh
/// dart run tool/benchmark_interpreter.dart
/// dart run tool/benchmark_interpreter.dart --filter=fibonacci,json
/// dart run tool/benchmark_interpreter.dart --quick
/// dart run tool/benchmark_interpreter.dart --compare=.dart_tool/benchmarks/logs/baseline.json
/// ```
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dartnative_go/src/cli/packaging/ast_builder.dart';

const String _startMarker = '<<<BENCH_JSON_START>>>';
const String _endMarker = '<<<BENCH_JSON_END>>>';

Future<void> main(List<String> args) async {
  var filterCsv = '';
  var warmupMs = 120;
  var minSampleMs = 30;
  var sampleCount = 7;
  var includeAot = true;
  var includeGoJit = true;
  var includeGoAot = true;
  var forceRebuild = false;
  String? comparePath;
  String? label;

  for (final arg in args) {
    if (arg == '--help' || arg == '-h') {
      _printUsage();
      return;
    } else if (arg == '--quick') {
      warmupMs = 50;
      minSampleMs = 15;
      sampleCount = 5;
    } else if (arg == '--no-aot') {
      includeAot = false;
      includeGoAot = false;
    } else if (arg == '--no-go-jit') {
      includeGoJit = false;
    } else if (arg == '--rebuild') {
      forceRebuild = true;
    } else if (arg.startsWith('--filter=')) {
      filterCsv = arg.substring('--filter='.length);
    } else if (arg.startsWith('--warmup-ms=')) {
      warmupMs = int.parse(arg.substring('--warmup-ms='.length));
    } else if (arg.startsWith('--sample-ms=')) {
      minSampleMs = int.parse(arg.substring('--sample-ms='.length));
    } else if (arg.startsWith('--samples=')) {
      sampleCount = int.parse(arg.substring('--samples='.length));
    } else if (arg.startsWith('--compare=')) {
      comparePath = arg.substring('--compare='.length);
    } else if (arg.startsWith('--label=')) {
      label = arg.substring('--label='.length);
    } else {
      stderr.writeln('Unknown argument: $arg');
      _printUsage();
      exit(2);
    }
  }

  final workDir = Directory('.dart_tool/benchmarks')
    ..createSync(recursive: true);
  final logsDir = Directory('.dart_tool/benchmarks/logs')
    ..createSync(recursive: true);
  final benchPkg = Directory('benchmarks/interpreter');
  if (!benchPkg.existsSync()) {
    stderr.writeln('Missing benchmarks/interpreter/ directory in repo root.');
    exit(1);
  }

  stdout.writeln(
    '========================================================================',
  );
  stdout.writeln(
    'DartNative Go Interpreter Benchmark Suite (Headless JIT vs AOT vs Go)',
  );
  stdout.writeln(
    '========================================================================',
  );

  // 1. Build AST bundle from `benchmarks/interpreter/`.
  final bundleFile = File('${workDir.path}/benchmarks.ast');
  final swBundle = Stopwatch()..start();
  final build = await buildGuestAstBundle(
    benchPkg,
    outputArg: bundleFile.absolute.path,
    force: true,
  );
  swBundle.stop();
  if (!build.success) {
    stderr.writeln('AST bundle build failed: ${build.error}');
    exit(1);
  }
  stdout.writeln(
    '[build] AST bundle: ${bundleFile.path} '
    '(${(build.byteSize / 1024).toStringAsFixed(1)} KB, '
    '${build.moduleCount} modules, ${swBundle.elapsedMilliseconds} ms)',
  );

  // 2. Compile AOT binaries (cached unless --rebuild or source is newer).
  final dartExe = Platform.resolvedExecutable;
  final nativeAotBin = File('${workDir.path}/native_aot');
  final goAotBin = File('${workDir.path}/go_aot');

  if (includeAot) {
    await _ensureAotBinary(
      dartExe: dartExe,
      entry: 'tool/benchmark_native_entry.dart',
      output: nativeAotBin,
      watchDirs: [Directory('benchmarks/interpreter/lib'), File('tool/benchmark_native_entry.dart')],
      force: forceRebuild,
    );
  }
  if (includeGoAot) {
    await _ensureAotBinary(
      dartExe: dartExe,
      entry: 'tool/benchmark_go_entry.dart',
      output: goAotBin,
      watchDirs: [
        File('tool/benchmark_go_entry.dart'),
        Directory('third_party/tom_d4rt_ast/lib'),
      ],
      force: forceRebuild,
    );
  }

  final commonFlags = <String>[
    '--filter=$filterCsv',
    '--warmup-ms=$warmupMs',
    '--sample-ms=$minSampleMs',
    '--samples=$sampleCount',
  ];

  // 3. Execute each engine in a clean process.
  final runs = <String, Map<String, dynamic>>{};

  stdout.writeln('[run]   JIT (native Dart VM)...');
  runs['jit'] = await _runEngineProcess(
    dartExe,
    <String>['run', 'tool/benchmark_native_entry.dart', '--engine=jit', ...commonFlags],
  );

  if (includeAot) {
    stdout.writeln('[run]   AOT (native dart compile exe)...');
    runs['aot'] = await _runEngineProcess(
      nativeAotBin.path,
      <String>['--engine=aot', ...commonFlags],
    );
  }

  if (includeGoJit) {
    stdout.writeln('[run]   Go-JIT (tom_d4rt_ast under Dart JIT)...');
    runs['go_jit'] = await _runEngineProcess(
      dartExe,
      <String>[
        'run',
        'tool/benchmark_go_entry.dart',
        '--engine=go_jit',
        '--bundle=${bundleFile.absolute.path}',
        ...commonFlags,
      ],
    );
  }

  if (includeGoAot) {
    stdout.writeln('[run]   Go-AOT (tom_d4rt_ast compiled AOT)...');
    runs['go_aot'] = await _runEngineProcess(
      goAotBin.path,
      <String>[
        '--engine=go_aot',
        '--bundle=${bundleFile.absolute.path}',
        ...commonFlags,
      ],
    );
  }

  // 4. Verify checksum parity across all engines.
  _verifyChecksums(runs);

  // 5. Optional baseline comparison.
  Map<String, dynamic>? baseline;
  if (comparePath != null && File(comparePath).existsSync()) {
    baseline =
        jsonDecode(File(comparePath).readAsStringSync()) as Map<String, dynamic>;
  }

  // 6. Build consolidated report + persist logs.
  final timestamp = DateTime.now().toUtc();
  final stamp = timestamp
      .toIso8601String()
      .replaceAll(':', '-')
      .replaceAll('.', '-');
  final gitSha = _readGitSha();

  final report = <String, Object?>{
    'timestampUtc': timestamp.toIso8601String(),
    'label': label ?? '',
    'gitCommit': gitSha,
    'host': <String, Object?>{
      'os': Platform.operatingSystem,
      'osVersion': Platform.operatingSystemVersion,
      'processors': Platform.numberOfProcessors,
      'dartVersion': Platform.version,
    },
    'config': <String, Object?>{
      'filter': filterCsv,
      'warmupMs': warmupMs,
      'minSampleMs': minSampleMs,
      'sampleCount': sampleCount,
    },
    'bundle': <String, Object?>{
      'bytes': build.byteSize,
      'moduleCount': build.moduleCount,
      'buildMs': swBundle.elapsedMilliseconds,
    },
    'engines': runs,
  };

  final markdown = _renderMarkdownReport(report, baseline: baseline);
  final csv = _renderCsv(runs);

  final jsonLog = File('${logsDir.path}/bench_$stamp.json');
  final csvLog = File('${logsDir.path}/bench_$stamp.csv');
  final mdLog = File('${logsDir.path}/bench_$stamp.md');
  jsonLog.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
  csvLog.writeAsStringSync(csv);
  mdLog.writeAsStringSync(markdown);

  File('${logsDir.path}/latest.json').writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(report),
  );
  File('${logsDir.path}/latest.csv').writeAsStringSync(csv);
  File('${logsDir.path}/latest.md').writeAsStringSync(markdown);

  stdout.writeln();
  stdout.writeln(markdown);
  stdout.writeln('Saved performance logs:');
  stdout.writeln('  JSON: ${jsonLog.path}');
  stdout.writeln('  CSV:  ${csvLog.path}');
  stdout.writeln('  MD:   ${mdLog.path}');
}

Future<void> _ensureAotBinary({
  required String dartExe,
  required String entry,
  required File output,
  required List<FileSystemEntity> watchDirs,
  required bool force,
}) async {
  var needsBuild = force || !output.existsSync();
  if (!needsBuild) {
    final outMod = output.lastModifiedSync();
    for (final entity in watchDirs) {
      if (entity is File && entity.existsSync()) {
        if (entity.lastModifiedSync().isAfter(outMod)) {
          needsBuild = true;
          break;
        }
      } else if (entity is Directory && entity.existsSync()) {
        for (final f in entity.listSync(recursive: true)) {
          if (f is File &&
              f.path.endsWith('.dart') &&
              f.lastModifiedSync().isAfter(outMod)) {
            needsBuild = true;
            break;
          }
        }
      }
      if (needsBuild) break;
    }
  }
  if (!needsBuild) {
    stdout.writeln('[build] AOT binary up to date: ${output.path}');
    return;
  }

  stdout.writeln('[build] Compiling AOT binary: $entry -> ${output.path} ...');
  final sw = Stopwatch()..start();
  final res = await Process.run(dartExe, <String>[
    'compile',
    'exe',
    entry,
    '-o',
    output.path,
  ]);
  sw.stop();
  if (res.exitCode != 0) {
    stderr.writeln('dart compile exe failed for $entry:');
    stderr.writeln(res.stdout);
    stderr.writeln(res.stderr);
    exit(1);
  }
  stdout.writeln(
    '[build] Compiled ${output.path} in ${sw.elapsedMilliseconds} ms '
    '(${(output.lengthSync() / (1024 * 1024)).toStringAsFixed(1)} MB)',
  );
}

Future<Map<String, dynamic>> _runEngineProcess(
  String executable,
  List<String> args,
) async {
  final res = await Process.run(executable, args);
  if (res.exitCode != 0) {
    stderr.writeln('Engine process failed ($executable ${args.join(' ')}):');
    stderr.writeln(res.stdout);
    stderr.writeln(res.stderr);
    exit(1);
  }
  final out = res.stdout as String;
  final startIdx = out.indexOf(_startMarker);
  final endIdx = out.indexOf(_endMarker);
  if (startIdx < 0 || endIdx < 0 || endIdx <= startIdx) {
    stderr.writeln('Missing JSON markers in output from $executable:\n$out');
    exit(1);
  }
  final jsonStr = out.substring(startIdx + _startMarker.length, endIdx).trim();
  return jsonDecode(jsonStr) as Map<String, dynamic>;
}

void _verifyChecksums(Map<String, Map<String, dynamic>> runs) {
  final referenceKey = runs.keys.first;
  final refResults =
      (runs[referenceKey]!['results'] as List<dynamic>).cast<Map<String, dynamic>>();
  final refChecksums = <String, int>{
    for (final r in refResults) r['name'] as String: r['checksum'] as int,
  };

  for (final entry in runs.entries) {
    final engine = entry.key;
    final results =
        (entry.value['results'] as List<dynamic>).cast<Map<String, dynamic>>();
    for (final r in results) {
      final name = r['name'] as String;
      final sum = r['checksum'] as int;
      final expected = refChecksums[name];
      if (expected != sum) {
        throw StateError(
          'Checksum mismatch for "$name" on engine "$engine": '
          'expected $expected ($referenceKey), got $sum',
        );
      }
    }
  }
}

String _readGitSha() {
  try {
    final r = Process.runSync('git', <String>['rev-parse', '--short', 'HEAD']);
    if (r.exitCode == 0) return (r.stdout as String).trim();
  } catch (_) {}
  return 'unknown';
}

String _fmtUs(double? us) {
  if (us == null) return '-';
  if (us >= 1000000) return '${(us / 1000000).toStringAsFixed(2)} s';
  if (us >= 1000) return '${(us / 1000).toStringAsFixed(2)} ms';
  if (us >= 10) return '${us.toStringAsFixed(1)} µs';
  return '${us.toStringAsFixed(2)} µs';
}

String _fmtRatio(double? num, double? den) {
  if (num == null || den == null || den <= 0) return '-';
  return '${(num / den).toStringAsFixed(1)}x';
}

double _geoMean(List<double> values) {
  if (values.isEmpty) return 0;
  var sumLog = 0.0;
  for (final v in values) {
    sumLog += math.log(math.max(v, 1e-9));
  }
  return math.exp(sumLog / values.length);
}

String _renderMarkdownReport(
  Map<String, Object?> report, {
  Map<String, dynamic>? baseline,
}) {
  final runs = report['engines'] as Map<String, Map<String, dynamic>>;
  final jitMap = _byName(runs['jit']);
  final aotMap = _byName(runs['aot']);
  final goJitMap = _byName(runs['go_jit']);
  final goAotMap = _byName(runs['go_aot']);

  final baseEngines = baseline?['engines'] as Map<String, dynamic>?;
  final baseGoAotMap = _byName(
    baseEngines?['go_aot'] as Map<String, dynamic>?,
  );

  final ordered =
      (runs['jit']!['results'] as List<dynamic>).cast<Map<String, dynamic>>();

  final buf = StringBuffer();
  buf.writeln('# DartNative Go Interpreter Benchmark Report');
  buf.writeln();
  buf.writeln(
    '- **Timestamp (UTC)**: `${report['timestampUtc']}`  '
    '**Commit**: `${report['gitCommit']}`',
  );
  final host = report['host'] as Map<String, Object?>;
  buf.writeln(
    '- **Host**: `${host['os']}` (${host['processors']} CPUs) | '
    '`${(host['dartVersion'] as String).split('\n').first}`',
  );
  final bundle = report['bundle'] as Map<String, Object?>;
  buf.writeln(
    '- **AST Bundle**: `${((bundle['bytes'] as int) / 1024).toStringAsFixed(1)} KB` '
    '(${bundle['moduleCount']} modules, built in ${bundle['buildMs']} ms)',
  );

  // Engine overhead summary
  buf.writeln();
  buf.writeln('## Engine Startup & Memory');
  buf.writeln();
  buf.writeln('| Engine | Decode | Init | Suite Wall | Peak RSS |');
  buf.writeln('| :--- | ---: | ---: | ---: | ---: |');
  for (final e in runs.entries) {
    final d = e.value;
    final peakMb = ((d['maxRssBytes'] as int) / (1024 * 1024)).toStringAsFixed(1);
    buf.writeln(
      '| `${e.key}` '
      '| ${(d['bundleDecodeMs'] as num).toStringAsFixed(2)} ms '
      '| ${(d['runnerInitMs'] as num).toStringAsFixed(2)} ms '
      '| ${((d['suiteTotalMs'] as num) / 1000).toStringAsFixed(2)} s '
      '| $peakMb MB |',
    );
  }

  // Per-benchmark table
  buf.writeln();
  buf.writeln('## Benchmark Results (Median time per single `run()`)');
  buf.writeln();
  final hasBaseline = baseGoAotMap.isNotEmpty;
  buf.writeln(
    '| Benchmark | Category | JIT | AOT | Go (JIT) | Go (AOT) | Go-JIT/JIT | Go-AOT/AOT |'
    '${hasBaseline ? ' vs Base (Go-AOT) |' : ''}',
  );
  buf.writeln(
    '| :--- | :--- | ---: | ---: | ---: | ---: | ---: | ---: |'
    '${hasBaseline ? ' ---: |' : ''}',
  );

  final catGoJitRatios = <String, List<double>>{};
  final catGoAotRatios = <String, List<double>>{};
  final allGoJitRatios = <double>[];
  final allGoAotRatios = <double>[];

  final rankedHotspots = <({String name, String cat, double ratio, double goAotUs, double aotUs})>[];

  for (final r in ordered) {
    final name = r['name'] as String;
    final cat = r['category'] as String;
    final jitUs = (jitMap[name]?['medianUs'] as num?)?.toDouble();
    final aotUs = (aotMap[name]?['medianUs'] as num?)?.toDouble();
    final goJitUs = (goJitMap[name]?['medianUs'] as num?)?.toDouble();
    final goAotUs = (goAotMap[name]?['medianUs'] as num?)?.toDouble();

    if (jitUs != null && goJitUs != null && jitUs > 0) {
      final ratio = goJitUs / jitUs;
      (catGoJitRatios[cat] ??= <double>[]).add(ratio);
      allGoJitRatios.add(ratio);
    }
    if (aotUs != null && goAotUs != null && aotUs > 0) {
      final ratio = goAotUs / aotUs;
      (catGoAotRatios[cat] ??= <double>[]).add(ratio);
      allGoAotRatios.add(ratio);
      rankedHotspots.add((
        name: name,
        cat: cat,
        ratio: ratio,
        goAotUs: goAotUs,
        aotUs: aotUs,
      ));
    }

    var deltaCol = '';
    if (hasBaseline) {
      final baseUs = (baseGoAotMap[name]?['medianUs'] as num?)?.toDouble();
      if (baseUs != null && goAotUs != null && goAotUs > 0) {
        final speedup = baseUs / goAotUs;
        deltaCol = ' ${speedup.toStringAsFixed(2)}x |';
      } else {
        deltaCol = ' - |';
      }
    }

    buf.writeln(
      '| `$name` | `$cat` '
      '| ${_fmtUs(jitUs)} '
      '| ${_fmtUs(aotUs)} '
      '| ${_fmtUs(goJitUs)} '
      '| ${_fmtUs(goAotUs)} '
      '| ${_fmtRatio(goJitUs, jitUs)} '
      '| ${_fmtRatio(goAotUs, aotUs)} |$deltaCol',
    );
  }

  // Category geometric-mean summary
  buf.writeln();
  buf.writeln('## Category Geometric Mean Slowdown vs Native');
  buf.writeln();
  buf.writeln('| Category | Benchmarks | Go-JIT / JIT (geomean) | Go-AOT / AOT (geomean) |');
  buf.writeln('| :--- | ---: | ---: | ---: |');
  final categories = <String>{
    ...catGoJitRatios.keys,
    ...catGoAotRatios.keys,
  };
  for (final cat in categories) {
    final gj = catGoJitRatios[cat] ?? const <double>[];
    final ga = catGoAotRatios[cat] ?? const <double>[];
    final count = math.max(gj.length, ga.length);
    buf.writeln(
      '| `$cat` | $count '
      '| ${gj.isEmpty ? '-' : '${_geoMean(gj).toStringAsFixed(1)}x'} '
      '| ${ga.isEmpty ? '-' : '${_geoMean(ga).toStringAsFixed(1)}x'} |',
    );
  }
  buf.writeln(
    '| **OVERALL** | **${ordered.length}** '
    '| **${allGoJitRatios.isEmpty ? '-' : '${_geoMean(allGoJitRatios).toStringAsFixed(1)}x'}** '
    '| **${allGoAotRatios.isEmpty ? '-' : '${_geoMean(allGoAotRatios).toStringAsFixed(1)}x'}** |',
  );

  // Highest-overhead hotspots for optimization targeting
  if (rankedHotspots.isNotEmpty) {
    rankedHotspots.sort((a, b) => b.ratio.compareTo(a.ratio));
    buf.writeln();
    buf.writeln('## Top Optimization Targets (Highest Go-AOT / AOT Ratio)');
    buf.writeln();
    for (var i = 0; i < math.min(8, rankedHotspots.length); i++) {
      final h = rankedHotspots[i];
      buf.writeln(
        '${i + 1}. **`${h.name}`** (`${h.cat}`): '
        '**${h.ratio.toStringAsFixed(1)}x** slower than AOT '
        '(${_fmtUs(h.goAotUs)} vs ${_fmtUs(h.aotUs)})',
      );
    }
  }

  return buf.toString();
}

Map<String, Map<String, dynamic>> _byName(Map<String, dynamic>? engineRun) {
  if (engineRun == null) return const {};
  final results =
      (engineRun['results'] as List<dynamic>).cast<Map<String, dynamic>>();
  return <String, Map<String, dynamic>>{
    for (final r in results) r['name'] as String: r,
  };
}

String _renderCsv(Map<String, Map<String, dynamic>> runs) {
  final buf = StringBuffer();
  buf.writeln(
    'engine,name,category,checksum,batch_size,samples,min_us,median_us,mean_us,p95_us,max_us,total_ms',
  );
  for (final entry in runs.entries) {
    final engine = entry.key;
    final results =
        (entry.value['results'] as List<dynamic>).cast<Map<String, dynamic>>();
    for (final r in results) {
      buf.writeln(
        '$engine,${r['name']},${r['category']},${r['checksum']},'
        '${r['batchSize']},${r['sampleCount']},'
        '${(r['minUs'] as num).toStringAsFixed(3)},'
        '${(r['medianUs'] as num).toStringAsFixed(3)},'
        '${(r['meanUs'] as num).toStringAsFixed(3)},'
        '${(r['p95Us'] as num).toStringAsFixed(3)},'
        '${(r['maxUs'] as num).toStringAsFixed(3)},'
        '${(r['totalElapsedMs'] as num).toStringAsFixed(3)}',
      );
    }
  }
  return buf.toString();
}

void _printUsage() {
  stdout.writeln('''
Usage: dart run tool/benchmark_interpreter.dart [options]

Options:
  --filter=<csv>       Substring filter on benchmark name or category
  --warmup-ms=<int>    Warmup duration per benchmark in ms (default: 120)
  --sample-ms=<int>    Minimum duration per timed sample in ms (default: 30)
  --samples=<int>      Number of timed samples per benchmark (default: 7)
  --quick              Shorter warmup/sample settings for fast iteration
  --no-aot             Skip compiling/running AOT binaries (JIT + Go-JIT only)
  --no-go-jit          Skip Go-JIT (compare JIT, AOT, Go-AOT)
  --rebuild            Force recompile of cached AOT binaries
  --compare=<path>     Compare Go-AOT results against a previous JSON log
  --label=<text>       Tag this run in the JSON performance log
''');
}
