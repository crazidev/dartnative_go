/// Generates JSON baselines, Markdown conformance reports, failure clusters,
/// and regression comparisons against saved baselines.
library;

import 'dart:convert';
import 'dart:io';

import '../models.dart';

/// Reads a previously saved `baseline.json` file into an `id -> TestResult` map.
Map<String, TestResult> loadBaseline(File file) {
  final decoded = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  final rawResults = decoded['results'] as List<dynamic>? ?? const [];
  final map = <String, TestResult>{};
  for (final item in rawResults) {
    final r = TestResult.fromJson(item as Map<String, dynamic>);
    map[r.id] = r;
  }
  return map;
}

/// Compares [current] results against [baseline] results (for matching suites).
BaselineComparison compareToBaseline(
  List<TestResult> current,
  Map<String, TestResult> baseline, {
  Set<ConformanceSuite>? scopedSuites,
}) {
  final regressions = <TestResult>[];
  final improvements = <TestResult>[];
  final added = <TestResult>[];
  final seen = <String>{};

  for (final r in current) {
    seen.add(r.id);
    final prev = baseline[r.id];
    if (prev == null) {
      added.add(r);
      continue;
    }
    if (prev.status.isPass && !r.status.isPass) {
      regressions.add(r);
    } else if (!prev.status.isPass && r.status.isPass) {
      improvements.add(r);
    }
  }

  final removed = <String>[];
  for (final entry in baseline.entries) {
    if (scopedSuites != null && !scopedSuites.contains(entry.value.suite)) {
      continue;
    }
    if (!seen.contains(entry.key)) {
      removed.add(entry.key);
    }
  }

  regressions.sort((a, b) => a.id.compareTo(b.id));
  improvements.sort((a, b) => a.id.compareTo(b.id));
  added.sort((a, b) => a.id.compareTo(b.id));
  removed.sort();

  return BaselineComparison(
    regressions: regressions,
    improvements: improvements,
    added: added,
    removed: removed,
  );
}

/// Builds the full structured JSON payload for `baseline.json` / reports.
Map<String, Object?> buildJsonReport({
  required List<TestResult> results,
  required String sdkCommit,
  required String dartSdkVersion,
  required int totalDurationMs,
}) {
  final overall = StatusCounts();
  final bySuite = <String, StatusCounts>{};
  final byCategory = <String, StatusCounts>{};

  for (final r in results) {
    overall.add(r);
    bySuite.putIfAbsent(r.suite.wireName, StatusCounts.new).add(r);
    final catKey = '${r.suite.wireName}/${r.category}';
    byCategory.putIfAbsent(catKey, StatusCounts.new).add(r);
  }

  final sortedCategories = byCategory.keys.toList()..sort();

  return {
    'generatedAt': DateTime.now().toUtc().toIso8601String(),
    'dartSdkTestCommit': sdkCommit,
    'hostDartSdkVersion': dartSdkVersion,
    'totalDurationMs': totalDurationMs,
    'summary': overall.toJson(),
    'suites': {
      for (final e in bySuite.entries) e.key: e.value.toJson(),
    },
    'categories': {
      for (final k in sortedCategories) k: byCategory[k]!.toJson(),
    },
    'results': results.map((r) => r.toJson()).toList(),
  };
}

/// Renders a clean, actionable Markdown conformance report (`REPORT.md`).
String buildMarkdownReport({
  required List<TestResult> results,
  required String sdkCommit,
  required String dartSdkVersion,
  required int totalDurationMs,
  BaselineComparison? baselineDiff,
  int topFailureClusters = 25,
}) {
  final overall = StatusCounts();
  final bySuite = <ConformanceSuite, StatusCounts>{};
  final langByCategory = <String, StatusCounts>{};
  final clusters = <String, List<TestResult>>{};

  for (final r in results) {
    overall.add(r);
    bySuite.putIfAbsent(r.suite, StatusCounts.new).add(r);
    if (r.suite == ConformanceSuite.language) {
      langByCategory.putIfAbsent(r.category, StatusCounts.new).add(r);
    }
    if (r.status.isFail) {
      final key =
          '[${r.suite.wireName}:${r.status.wireName}] ${r.errorSignature ?? 'Unknown'}';
      clusters.putIfAbsent(key, () => <TestResult>[]).add(r);
    }
  }

  final buf = StringBuffer();
  buf.writeln('# Dart SDK Conformance Report (`tom_d4rt_ast`)');
  buf.writeln();
  buf.writeln('- **Upstream `dart-lang/sdk` commit:** `${sdkCommit.substring(0, sdkCommit.length > 12 ? 12 : sdkCommit.length)}`');
  buf.writeln('- **Host Dart SDK:** `$dartSdkVersion`');
  buf.writeln('- **Run duration:** `${(totalDurationMs / 1000).toStringAsFixed(1)}s`');
  buf.writeln('- **Generated (UTC):** `${DateTime.now().toUtc().toIso8601String()}`');
  buf.writeln();

  // Overall & per-suite summary table.
  buf.writeln('## Summary');
  buf.writeln();
  buf.writeln(
    '| Suite | Executed | Pass | Pass % | Compile Fail | Expect Fail | Runtime Fail | Reload Fail | Timeout | Skipped (Static / Unsup) |',
  );
  buf.writeln(
    '|-------|---------:|-----:|-------:|-------------:|------------:|-------------:|------------:|--------:|-------------------------:|',
  );
  for (final suite in ConformanceSuite.values) {
    final c = bySuite[suite];
    if (c == null) continue;
    buf.writeln(
      '| `${suite.wireName}` | ${c.executed} | ${c.pass} | **${c.passRate.toStringAsFixed(1)}%** '
      '| ${c.failCompile} | ${c.failExpect} | ${c.failRuntime} | ${c.failReload} | ${c.failTimeout} '
      '| ${c.skipped} (${c.skipStaticError} / ${c.skipUnsupported}) |',
    );
  }
  buf.writeln(
    '| **Total** | **${overall.executed}** | **${overall.pass}** | **${overall.passRate.toStringAsFixed(1)}%** '
    '| ${overall.failCompile} | ${overall.failExpect} | ${overall.failRuntime} | ${overall.failReload} | ${overall.failTimeout} '
    '| ${overall.skipped} (${overall.skipStaticError} / ${overall.skipUnsupported}) |',
  );
  buf.writeln();

  // Differential VM stats (when `--diff` ran).
  final totalDiff = overall.diffMatchPass +
      overall.diffMatchFail +
      overall.diffInterpreterGap +
      overall.diffUnexpectedPass;
  if (totalDiff > 0) {
    buf.writeln('## Differential Comparison vs Host Dart VM');
    buf.writeln();
    buf.writeln('| Outcome | Count | Meaning |');
    buf.writeln('|---------|------:|---------|');
    buf.writeln('| `matchPass` | ${overall.diffMatchPass} | Both Dart VM and `tom_d4rt_ast` pass |');
    buf.writeln('| `interpreterGap` | ${overall.diffInterpreterGap} | Dart VM passes, `tom_d4rt_ast` fails |');
    buf.writeln('| `matchFail` | ${overall.diffMatchFail} | Both Dart VM and `tom_d4rt_ast` fail |');
    buf.writeln('| `unexpectedPass` | ${overall.diffUnexpectedPass} | Dart VM fails, `tom_d4rt_ast` passes |');
    buf.writeln();
  }

  // Baseline regression summary.
  if (baselineDiff != null) {
    buf.writeln('## Baseline Diff');
    buf.writeln();
    buf.writeln('- **Regressions (pass → fail):** ${baselineDiff.regressions.length}');
    buf.writeln('- **Improvements (fail → pass):** ${baselineDiff.improvements.length}');
    buf.writeln('- **Added:** ${baselineDiff.added.length}');
    buf.writeln('- **Removed:** ${baselineDiff.removed.length}');
    buf.writeln();
    if (baselineDiff.regressions.isNotEmpty) {
      buf.writeln('### Regressions');
      buf.writeln();
      for (final r in baselineDiff.regressions.take(50)) {
        buf.writeln('- `${r.id}` (`${r.status.wireName}`): ${r.errorSignature ?? ''}');
      }
      buf.writeln();
    }
    if (baselineDiff.improvements.isNotEmpty) {
      buf.writeln('### Improvements');
      buf.writeln();
      for (final r in baselineDiff.improvements.take(50)) {
        buf.writeln('- `${r.id}`');
      }
      buf.writeln();
    }
  }

  // Top failure clusters.
  if (clusters.isNotEmpty) {
    final ranked = clusters.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));
    buf.writeln('## Top Failure Clusters');
    buf.writeln();
    buf.writeln('| # | Count | Failure Signature | Sample Tests |');
    buf.writeln('|--:|------:|-------------------|--------------|');
    var rank = 0;
    for (final entry in ranked.take(topFailureClusters)) {
      rank++;
      final safeSig = _escapeMd(entry.key);
      final samples = entry.value.take(3).map((r) => '`${r.id}`').join(', ');
      buf.writeln('| $rank | ${entry.value.length} | `$safeSig` | $samples |');
    }
    buf.writeln();
  }

  // Hot reload per-test breakdown.
  final hrResults = results
      .where((r) => r.suite == ConformanceSuite.hotReload && !r.status.isSkip)
      .toList();
  if (hrResults.isNotEmpty) {
    final hrPass = hrResults.where((r) => r.status.isPass).toList();
    final hrFail = hrResults.where((r) => r.status.isFail).toList();
    buf.writeln('## Hot Reload Suite Breakdown (${hrPass.length}/${hrResults.length} passing)');
    buf.writeln();
    if (hrPass.isNotEmpty) {
      buf.writeln('<details><summary>Passing hot_reload tests (${hrPass.length})</summary>');
      buf.writeln();
      for (final r in hrPass) {
        buf.writeln('- `${r.id}` (${r.durationMs}ms)');
      }
      buf.writeln();
      buf.writeln('</details>');
      buf.writeln();
    }
    if (hrFail.isNotEmpty) {
      buf.writeln('<details><summary>Failing hot_reload tests (${hrFail.length})</summary>');
      buf.writeln();
      buf.writeln('| Test | Status | Error |');
      buf.writeln('|------|--------|-------|');
      for (final r in hrFail) {
        buf.writeln(
          '| `${r.id}` | `${r.status.wireName}` | `${_escapeMd(r.errorSignature ?? '')}` |',
        );
      }
      buf.writeln();
      buf.writeln('</details>');
      buf.writeln();
    }
  }

  // Language category breakdown table.
  if (langByCategory.isNotEmpty) {
    final sortedCats = langByCategory.keys.toList()..sort();
    buf.writeln('## Language Suite by Category');
    buf.writeln();
    buf.writeln('| Category | Executed | Pass | Pass % | Failed | Skipped |');
    buf.writeln('|----------|---------:|-----:|-------:|-------:|--------:|');
    for (final cat in sortedCats) {
      final c = langByCategory[cat]!;
      if (c.executed == 0 && c.skipped == 0) continue;
      buf.writeln(
        '| `$cat` | ${c.executed} | ${c.pass} | ${c.passRate.toStringAsFixed(1)}% '
        '| ${c.failed} | ${c.skipped} |',
      );
    }
    buf.writeln();
  }

  return buf.toString();
}

String _escapeMd(String text) =>
    text.replaceAll('|', '\\|').replaceAll('`', "'").replaceAll('\n', ' ');
