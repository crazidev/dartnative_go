/// Standalone Go Interpreter (`tom_d4rt_ast`) entry point for
/// `dn_interpreter_benchmarks`.
///
/// Pure Dart (zero `dart:ui` dependency), so it runs identically under:
/// - Go (AST on JIT): `dart run tool/benchmark_go_entry.dart --bundle=<path>`
/// - Go (AST on AOT): `dart compile exe tool/benchmark_go_entry.dart -o ... && ./... --bundle=<path>`
///
/// The AOT-compiled variant mirrors how DartNative Go executes guest AST
/// bundles inside a release iOS/Android app.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/runner/ast_bundle_codec.dart';
import 'package:tom_d4rt_ast/d4rt.dart';

const String _startMarker = '<<<BENCH_JSON_START>>>';
const String _endMarker = '<<<BENCH_JSON_END>>>';

void main(List<String> args) {
  var engine = 'go_ast';
  var bundlePath = '';
  var filterCsv = '';
  var warmupMs = 120;
  var minSampleMs = 30;
  var sampleCount = 7;

  for (final arg in args) {
    if (arg.startsWith('--engine=')) {
      engine = arg.substring('--engine='.length);
    } else if (arg.startsWith('--bundle=')) {
      bundlePath = arg.substring('--bundle='.length);
    } else if (arg.startsWith('--filter=')) {
      filterCsv = arg.substring('--filter='.length);
    } else if (arg.startsWith('--warmup-ms=')) {
      warmupMs = int.parse(arg.substring('--warmup-ms='.length));
    } else if (arg.startsWith('--sample-ms=')) {
      minSampleMs = int.parse(arg.substring('--sample-ms='.length));
    } else if (arg.startsWith('--samples=')) {
      sampleCount = int.parse(arg.substring('--samples='.length));
    }
  }

  if (bundlePath.isEmpty) {
    stderr.writeln('Missing required --bundle=<path-to-benchmarks.ast>');
    exit(2);
  }

  final rssBefore = ProcessInfo.currentRss;
  final bytes = File(bundlePath).readAsBytesSync();

  final swDecode = Stopwatch()..start();
  final bundle = decodeAstBundleBytes(bytes);
  swDecode.stop();

  final swInit = Stopwatch()..start();
  final runner = D4rtRunner();
  runner.grant(DangerousPermission.any);
  swInit.stop();

  final rawJson = runner.executeBundleAs<String>(
    bundle,
    name: 'runBenchmarksJson',
    positionalArgs: <Object?>[filterCsv, warmupMs, minSampleMs, sampleCount],
  );

  final rssAfter = ProcessInfo.currentRss;
  final maxRss = ProcessInfo.maxRss;

  final suite = jsonDecode(rawJson) as Map<String, dynamic>;
  final envelope = <String, Object?>{
    'engine': engine,
    'dartVersion': Platform.version,
    'os': '${Platform.operatingSystem}/${Platform.operatingSystemVersion}',
    'processors': Platform.numberOfProcessors,
    'bundleBytes': bytes.length,
    'moduleCount': bundle.moduleCount,
    'rssBeforeBytes': rssBefore,
    'rssAfterBytes': rssAfter,
    'maxRssBytes': maxRss,
    'bundleDecodeMs': swDecode.elapsedMicroseconds / 1000.0,
    'runnerInitMs': swInit.elapsedMicroseconds / 1000.0,
    'suiteTotalMs': suite['suiteTotalMs'],
    'count': suite['count'],
    'results': suite['results'],
  };

  stdout.writeln(_startMarker);
  stdout.writeln(jsonEncode(envelope));
  stdout.writeln(_endMarker);
}
