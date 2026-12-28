/// Core data models for Dart SDK conformance runs, differential VM comparisons,
/// failure classification, and baseline regression tracking.
library;

/// Which upstream Dart SDK suite a test case belongs to.
enum ConformanceSuite {
  language,
  hotReload;

  String get wireName => switch (this) {
        ConformanceSuite.language => 'language',
        ConformanceSuite.hotReload => 'hot_reload',
      };

  static ConformanceSuite parse(String raw) => switch (raw) {
        'language' => ConformanceSuite.language,
        'hot_reload' => ConformanceSuite.hotReload,
        _ => throw ArgumentError.value(raw, 'suite', 'Unknown conformance suite'),
      };
}

/// Fine-grained outcome taxonomy for every executed or skipped test case.
enum TestStatus {
  /// Executed and satisfied all assertions (or expected runtime error).
  pass,

  /// Failed while parsing or converting Dart source into an AST bundle.
  failCompile,

  /// Failed an assertion from `package:expect` (`ExpectException` / `minitest`).
  failExpect,

  /// Failed with an interpreter / runtime exception (e.g. undefined symbol,
  /// TypeError, NoSuchMethodError, UnimplementedError).
  failRuntime,

  /// Failed during a hot-reload transition (generation reload error,
  /// unexpected acceptance of a rejected reload, or state corruption).
  failReload,

  /// Exceeded the per-test execution timeout (infinite loop or hanging async).
  failTimeout,

  /// Skipped because the file is a compile-time static-error test
  /// (`// [analyzer]` / `// [cfe]`).
  skipStaticError,

  /// Skipped because the test targets an unsupported runtime or feature
  /// (e.g. DDC-only, `dart:mirrors`, pre-null-safety `@dart=2.x`,
  /// `Requirements=nnbd-weak`).
  skipUnsupported;

  bool get isPass => this == TestStatus.pass;

  bool get isSkip =>
      this == TestStatus.skipStaticError || this == TestStatus.skipUnsupported;

  bool get isFail => !isPass && !isSkip;

  String get wireName => name;

  static TestStatus parse(String raw) => TestStatus.values.firstWhere(
        (v) => v.name == raw,
        orElse: () =>
            throw ArgumentError.value(raw, 'status', 'Unknown test status'),
      );
}

/// Outcome of comparing `tom_d4rt_ast` against the host `dart` VM on a test.
enum DiffOutcome {
  /// Differential check was not run for this test.
  notRun,

  /// Both `tom_d4rt_ast` and the host Dart VM passed.
  matchPass,

  /// Both `tom_d4rt_ast` and the host Dart VM failed.
  matchFail,

  /// Host Dart VM passed, but `tom_d4rt_ast` failed (true interpreter gap).
  interpreterGap,

  /// Host Dart VM failed, but `tom_d4rt_ast` passed (unexpected divergence).
  unexpectedPass;

  static DiffOutcome parse(String raw) => DiffOutcome.values.firstWhere(
        (v) => v.name == raw,
        orElse: () => DiffOutcome.notRun,
      );
}

/// Result for a single executed (or skipped) test case.
class TestResult {
  /// Stable test identifier, e.g. `language/closure/closure_test` or
  /// `hot_reload/add_new_static_field`.
  final String id;

  /// Suite (`language` or `hot_reload`).
  final ConformanceSuite suite;

  /// Top-level feature category (e.g. `closure`, `patterns`, `hot_reload`).
  final String category;

  /// Relative path to the primary test file or directory inside `.sdk_cache`.
  final String relativePath;

  /// Subtest name for multi-tests (`none`, `01`, ...), or null for normal tests.
  final String? subtest;

  /// Outcome status.
  final TestStatus status;

  /// Execution duration in milliseconds.
  final int durationMs;

  /// Normalized, clusterable error signature (first line / exception kind).
  final String? errorSignature;

  /// Detailed error message (truncated for report readability).
  final String? errorDetail;

  /// Optional skip reason when [status] is skipped.
  final String? skipReason;

  /// Differential comparison outcome against the host Dart VM.
  final DiffOutcome diffOutcome;

  /// Optional host Dart VM error snippet when differential check ran.
  final String? vmError;

  const TestResult({
    required this.id,
    required this.suite,
    required this.category,
    required this.relativePath,
    this.subtest,
    required this.status,
    this.durationMs = 0,
    this.errorSignature,
    this.errorDetail,
    this.skipReason,
    this.diffOutcome = DiffOutcome.notRun,
    this.vmError,
  });

  Map<String, Object?> toJson() => {
        'id': id,
        'suite': suite.wireName,
        'category': category,
        'relativePath': relativePath,
        if (subtest != null) 'subtest': subtest,
        'status': status.wireName,
        'durationMs': durationMs,
        if (errorSignature != null) 'errorSignature': errorSignature,
        if (errorDetail != null) 'errorDetail': errorDetail,
        if (skipReason != null) 'skipReason': skipReason,
        if (diffOutcome != DiffOutcome.notRun) 'diffOutcome': diffOutcome.name,
        if (vmError != null) 'vmError': vmError,
      };

  factory TestResult.fromJson(Map<String, dynamic> json) => TestResult(
        id: json['id'] as String,
        suite: ConformanceSuite.parse(json['suite'] as String),
        category: json['category'] as String,
        relativePath: json['relativePath'] as String,
        subtest: json['subtest'] as String?,
        status: TestStatus.parse(json['status'] as String),
        durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
        errorSignature: json['errorSignature'] as String?,
        errorDetail: json['errorDetail'] as String?,
        skipReason: json['skipReason'] as String?,
        diffOutcome: json['diffOutcome'] != null
            ? DiffOutcome.parse(json['diffOutcome'] as String)
            : DiffOutcome.notRun,
        vmError: json['vmError'] as String?,
      );

  TestResult withDiff({
    required DiffOutcome diffOutcome,
    String? vmError,
  }) =>
      TestResult(
        id: id,
        suite: suite,
        category: category,
        relativePath: relativePath,
        subtest: subtest,
        status: status,
        durationMs: durationMs,
        errorSignature: errorSignature,
        errorDetail: errorDetail,
        skipReason: skipReason,
        diffOutcome: diffOutcome,
        vmError: vmError,
      );
}

/// Aggregate counts for a suite or category.
class StatusCounts {
  int total = 0;
  int executed = 0;
  int pass = 0;
  int failCompile = 0;
  int failExpect = 0;
  int failRuntime = 0;
  int failReload = 0;
  int failTimeout = 0;
  int skipStaticError = 0;
  int skipUnsupported = 0;

  // Differential stats
  int diffMatchPass = 0;
  int diffMatchFail = 0;
  int diffInterpreterGap = 0;
  int diffUnexpectedPass = 0;

  void add(TestResult r) {
    total++;
    switch (r.status) {
      case TestStatus.pass:
        executed++;
        pass++;
      case TestStatus.failCompile:
        executed++;
        failCompile++;
      case TestStatus.failExpect:
        executed++;
        failExpect++;
      case TestStatus.failRuntime:
        executed++;
        failRuntime++;
      case TestStatus.failReload:
        executed++;
        failReload++;
      case TestStatus.failTimeout:
        executed++;
        failTimeout++;
      case TestStatus.skipStaticError:
        skipStaticError++;
      case TestStatus.skipUnsupported:
        skipUnsupported++;
    }
    switch (r.diffOutcome) {
      case DiffOutcome.notRun:
        break;
      case DiffOutcome.matchPass:
        diffMatchPass++;
      case DiffOutcome.matchFail:
        diffMatchFail++;
      case DiffOutcome.interpreterGap:
        diffInterpreterGap++;
      case DiffOutcome.unexpectedPass:
        diffUnexpectedPass++;
    }
  }

  int get failed =>
      failCompile + failExpect + failRuntime + failReload + failTimeout;

  int get skipped => skipStaticError + skipUnsupported;

  double get passRate => executed == 0 ? 0.0 : (pass * 100.0) / executed;

  Map<String, Object?> toJson() => {
        'total': total,
        'executed': executed,
        'pass': pass,
        'failed': failed,
        'failCompile': failCompile,
        'failExpect': failExpect,
        'failRuntime': failRuntime,
        'failReload': failReload,
        'failTimeout': failTimeout,
        'skipStaticError': skipStaticError,
        'skipUnsupported': skipUnsupported,
        'passRatePercent': double.parse(passRate.toStringAsFixed(2)),
        if (diffMatchPass + diffMatchFail + diffInterpreterGap + diffUnexpectedPass >
            0)
          'diff': {
            'matchPass': diffMatchPass,
            'matchFail': diffMatchFail,
            'interpreterGap': diffInterpreterGap,
            'unexpectedPass': diffUnexpectedPass,
          },
      };
}

/// Comparison between a newly produced run and a saved baseline manifest.
class BaselineComparison {
  /// Tests that passed in baseline and now fail.
  final List<TestResult> regressions;

  /// Tests that failed in baseline and now pass.
  final List<TestResult> improvements;

  /// Tests not present in baseline.
  final List<TestResult> added;

  /// Test IDs present in baseline but missing from this run.
  final List<String> removed;

  const BaselineComparison({
    required this.regressions,
    required this.improvements,
    required this.added,
    required this.removed,
  });

  bool get hasRegressions => regressions.isNotEmpty;
}

/// Produces a stable, clusterable error signature from a raw error message so
/// failures with the same root cause group cleanly in reports.
String normalizeErrorSignature(String rawError) {
  final firstLine = rawError
      .split('\n')
      .map((l) => l.trim())
      .firstWhere((l) => l.isNotEmpty, orElse: () => 'Unknown error');

  var sig = firstLine;
  // Strip quoted identifiers/literals/numbers so similar errors cluster.
  sig = sig.replaceAll(RegExp(r"'[^']{0,80}'"), "'<X>'");
  sig = sig.replaceAll(RegExp(r'"[^"]{0,80}"'), '"<X>"');
  sig = sig.replaceAll(RegExp(r'line \d+, column \d+'), 'line <N>, col <N>');
  sig = sig.replaceAll(RegExp(r'offset \d+'), 'offset <N>');
  if (sig.length > 140) {
    sig = '${sig.substring(0, 137)}...';
  }
  return sig;
}

/// Truncates verbose error traces to keep JSON baselines compact.
String truncateError(String raw, {int maxChars = 600}) {
  final trimmed = raw.trim();
  if (trimmed.length <= maxChars) return trimmed;
  return '${trimmed.substring(0, maxChars - 3)}...';
}
