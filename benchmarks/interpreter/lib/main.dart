/// Entry point for the `dn_interpreter_benchmarks` AST bundle and standalone
/// native runs.
library;

import 'suite.dart';

/// Top-level entry called by the Go AST runner via
/// `D4rtRunner.executeBundleAs<String>(bundle, name: 'runBenchmarksJson', ...)`.
String runBenchmarksJson(
  String filterCsv,
  int warmupMs,
  int minSampleMs,
  int sampleCount,
) {
  return runSuiteAsJson(
    filterCsv: filterCsv,
    warmupMs: warmupMs,
    minSampleMs: minSampleMs,
    sampleCount: sampleCount,
  );
}

void main() {
  print(runSuiteAsJson());
}
