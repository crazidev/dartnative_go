/// Standalone native entry point for `dn_interpreter_benchmarks`.
///
/// Runs identically under:
/// - Dart JIT: `dart run tool/benchmark_native_entry.dart [flags]`
/// - Dart AOT: `dart compile exe tool/benchmark_native_entry.dart -o ... && ./... [flags]`
///
/// Outputs a single JSON payload on stdout framed by markers so callers can
/// cleanly separate benchmark data from any runtime output.
library;

import 'dart:convert';
import 'dart:io';

// ignore: avoid_relative_lib_imports
import '../benchmarks/interpreter/lib/suite.dart';

const String _startMarker = '<<<BENCH_JSON_START>>>';
const String _endMarker = '<<<BENCH_JSON_END>>>';

void main(List<String> args) {
  var engine = 'native';
  var filterCsv = '';
  var warmupMs = 120;
  var minSampleMs = 30;
  var sampleCount = 7;

  for (final arg in args) {
    if (arg.startsWith('--engine=')) {
      engine = arg.substring('--engine='.length);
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

  final rssBefore = ProcessInfo.currentRss;
  final rawJson = runSuiteAsJson(
    filterCsv: filterCsv,
    warmupMs: warmupMs,
    minSampleMs: minSampleMs,
    sampleCount: sampleCount,
  );
  final rssAfter = ProcessInfo.currentRss;
  final maxRss = ProcessInfo.maxRss;

  final suite = jsonDecode(rawJson) as Map<String, dynamic>;
  final envelope = <String, Object?>{
    'engine': engine,
    'dartVersion': Platform.version,
    'os': '${Platform.operatingSystem}/${Platform.operatingSystemVersion}',
    'processors': Platform.numberOfProcessors,
    'rssBeforeBytes': rssBefore,
    'rssAfterBytes': rssAfter,
    'maxRssBytes': maxRss,
    'bundleDecodeMs': 0.0,
    'runnerInitMs': 0.0,
    'suiteTotalMs': suite['suiteTotalMs'],
    'count': suite['count'],
    'results': suite['results'],
  };

  stdout.writeln(_startMarker);
  stdout.writeln(jsonEncode(envelope));
  stdout.writeln(_endMarker);
}
