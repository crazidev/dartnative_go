/// Supervisor-managed isolate worker pool for running thousands of Dart SDK
/// conformance tests in parallel with hard per-test watchdog termination.
///
/// Why an isolate pool instead of in-process `Future.timeout`?
/// A synchronous infinite loop or stack overflow inside an interpreted test
/// blocks its isolate's event loop, so `Future.timeout` in that same isolate
/// can never fire. Running tests on worker isolates lets the supervisor
/// watchdog call `Isolate.kill(priority: Isolate.immediate)` and respawn a
/// clean worker automatically, recording `TestStatus.failTimeout`.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import '../ast_converter.dart';
import '../models.dart';
import '../test_discovery.dart';
import 'interpreter_runner.dart';

/// Callback fired after each completed test for live progress reporting.
typedef ProgressCallback = void Function(
  int completed,
  int total,
  TestResult result,
);

/// Executes language and hot-reload test cases across [concurrency] worker
/// isolates with hard per-test timeouts.
class ParallelConformanceExecutor {
  final String sdkCacheDir;
  final int concurrency;
  final Duration testTimeout;

  ParallelConformanceExecutor({
    required this.sdkCacheDir,
    int? concurrency,
    this.testTimeout = const Duration(seconds: 10),
  }) : concurrency = (concurrency ?? Platform.numberOfProcessors).clamp(1, 32);

  Future<List<TestResult>> runAll({
    List<LanguageTestCase> languageCases = const [],
    List<HotReloadTestCase> hotReloadCases = const [],
    ProgressCallback? onProgress,
  }) async {
    final total = languageCases.length + hotReloadCases.length;
    if (total == 0) return const [];

    final results = List<TestResult?>.filled(total, null);
    final pending = Queue<_WorkItem>();
    var completed = 0;

    void recordResult(int index, TestResult r) {
      results[index] = r;
      completed++;
      onProgress?.call(completed, total, r);
    }

    var idx = 0;
    for (final c in languageCases) {
      if (c.isSkipped) {
        recordResult(
          idx,
          TestResult(
            id: c.id,
            suite: ConformanceSuite.language,
            category: c.category,
            relativePath: c.relativePath,
            subtest: c.subtest,
            status: c.skipStatus!,
            skipReason: c.skipReason,
          ),
        );
      } else {
        pending.add(_WorkItem.language(idx, c));
      }
      idx++;
    }
    for (final c in hotReloadCases) {
      if (c.isSkipped) {
        recordResult(
          idx,
          TestResult(
            id: c.id,
            suite: ConformanceSuite.hotReload,
            category: 'hot_reload',
            relativePath: c.relativePath,
            status: c.skipStatus!,
            skipReason: c.skipReason,
          ),
        );
      } else {
        pending.add(_WorkItem.hotReload(idx, c));
      }
      idx++;
    }

    if (pending.isEmpty) {
      return results.cast<TestResult>();
    }

    final workerCount = concurrency < pending.length ? concurrency : pending.length;
    final workers = List.generate(
      workerCount,
      (_) => _WorkerLoop(
        sdkCacheDir: sdkCacheDir,
        testTimeout: testTimeout,
        pending: pending,
        onResult: recordResult,
      ),
    );

    await Future.wait(workers.map((w) => w.run()));
    return results.cast<TestResult>();
  }
}

class _WorkItem {
  final int index;
  final LanguageTestCase? languageCase;
  final HotReloadTestCase? hotReloadCase;

  _WorkItem.language(this.index, this.languageCase) : hotReloadCase = null;
  _WorkItem.hotReload(this.index, this.hotReloadCase) : languageCase = null;

  String get id => languageCase?.id ?? hotReloadCase!.id;
  ConformanceSuite get suite =>
      languageCase != null ? ConformanceSuite.language : ConformanceSuite.hotReload;
  String get category => languageCase?.category ?? 'hot_reload';
  String get relativePath =>
      languageCase?.relativePath ?? hotReloadCase!.relativePath;
  String? get subtest => languageCase?.subtest;
}

class _WorkerLoop {
  final String sdkCacheDir;
  final Duration testTimeout;
  final Queue<_WorkItem> pending;
  final void Function(int index, TestResult result) onResult;

  Isolate? _isolate;
  SendPort? _sendPort;
  ReceivePort? _receivePort;
  ReceivePort? _errorPort;
  ReceivePort? _exitPort;
  StreamIterator<dynamic>? _messages;
  Completer<Object>? _crashCompleter;

  _WorkerLoop({
    required this.sdkCacheDir,
    required this.testTimeout,
    required this.pending,
    required this.onResult,
  });

  Future<void> run() async {
    try {
      while (pending.isNotEmpty) {
        final item = pending.removeFirst();
        final result = await _executeWithWatchdog(item);
        onResult(item.index, result);
      }
    } finally {
      await _disposeWorker();
    }
  }

  Future<void> _ensureWorker() async {
    if (_isolate != null && _sendPort != null) return;
    await _disposeWorker();

    final receivePort = ReceivePort();
    final errorPort = ReceivePort();
    final exitPort = ReceivePort();
    final crashCompleter = Completer<Object>();

    errorPort.listen((dynamic err) {
      if (!crashCompleter.isCompleted) {
        crashCompleter.complete(err ?? 'Worker isolate crashed');
      }
    });
    exitPort.listen((_) {
      if (!crashCompleter.isCompleted) {
        crashCompleter.complete('Worker isolate exited unexpectedly');
      }
    });

    final isolate = await Isolate.spawn(
      _workerIsolateEntry,
      (sendPort: receivePort.sendPort, sdkCacheDir: sdkCacheDir),
      onError: errorPort.sendPort,
      onExit: exitPort.sendPort,
      errorsAreFatal: true,
    );

    final iterator = StreamIterator<dynamic>(receivePort);
    final hasHandshake = await iterator.moveNext().timeout(
      const Duration(seconds: 15),
    );
    if (!hasHandshake || iterator.current is! SendPort) {
      isolate.kill(priority: Isolate.immediate);
      throw StateError('Worker isolate failed to send handshake SendPort');
    }

    _isolate = isolate;
    _receivePort = receivePort;
    _errorPort = errorPort;
    _exitPort = exitPort;
    _messages = iterator;
    _sendPort = iterator.current as SendPort;
    _crashCompleter = crashCompleter;
  }

  Future<void> _disposeWorker() async {
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _sendPort = null;
    await _messages?.cancel();
    _messages = null;
    _receivePort?.close();
    _receivePort = null;
    _errorPort?.close();
    _errorPort = null;
    _exitPort?.close();
    _exitPort = null;
    _crashCompleter = null;
  }

  Future<TestResult> _executeWithWatchdog(_WorkItem item) async {
    await _ensureWorker();

    final request = <String, Object?>{
      'kind': item.languageCase != null ? 'language' : 'hot_reload',
      'timeoutMs': testTimeout.inMilliseconds,
      'payload': item.languageCase != null
          ? item.languageCase!.toWireMap()
          : item.hotReloadCase!.toWireMap(),
    };

    final sw = Stopwatch()..start();
    _sendPort!.send(request);

    // Give the supervisor watchdog +2s headroom over the in-isolate timeout so
    // cooperative async timeouts report cleanly while synchronous infinite loops
    // are still killed promptly.
    final hardTimeout = testTimeout + const Duration(seconds: 2);

    try {
      final outcome = await Future.any<Object?>([
        _messages!.moveNext().then<Object?>((ok) => ok ? _messages!.current : null),
        _crashCompleter!.future.then<Object?>((err) => _WorkerCrash(err)),
      ]).timeout(hardTimeout);

      sw.stop();

      if (outcome is _WorkerCrash) {
        await _disposeWorker();
        final msg = 'Worker crashed (e.g. StackOverflowError): ${outcome.error}';
        return TestResult(
          id: item.id,
          suite: item.suite,
          category: item.category,
          relativePath: item.relativePath,
          subtest: item.subtest,
          status: TestStatus.failRuntime,
          durationMs: sw.elapsedMilliseconds,
          errorSignature: normalizeErrorSignature(msg),
          errorDetail: truncateError(msg),
        );
      }

      if (outcome is Map<String, dynamic>) {
        return TestResult.fromJson(outcome);
      }

      await _disposeWorker();
      return TestResult(
        id: item.id,
        suite: item.suite,
        category: item.category,
        relativePath: item.relativePath,
        subtest: item.subtest,
        status: TestStatus.failRuntime,
        durationMs: sw.elapsedMilliseconds,
        errorSignature: 'Worker closed unexpectedly',
        errorDetail: 'Worker isolate returned unexpected payload: $outcome',
      );
    } on TimeoutException {
      sw.stop();
      await _disposeWorker();
      final msg =
          'Hard timeout after ${testTimeout.inSeconds}s (killed worker isolate)';
      return TestResult(
        id: item.id,
        suite: item.suite,
        category: item.category,
        relativePath: item.relativePath,
        subtest: item.subtest,
        status: TestStatus.failTimeout,
        durationMs: sw.elapsedMilliseconds,
        errorSignature: 'TimeoutException (hard kill)',
        errorDetail: msg,
      );
    }
  }
}

class _WorkerCrash {
  final Object error;
  const _WorkerCrash(this.error);
}

Future<void> _workerIsolateEntry(
  ({SendPort sendPort, String sdkCacheDir}) init,
) async {
  final inbox = ReceivePort();
  init.sendPort.send(inbox.sendPort);

  final bundler = ConformanceBundler(sdkCacheDir: init.sdkCacheDir);

  await for (final dynamic rawMsg in inbox) {
    if (rawMsg is! Map) continue;
    final kind = rawMsg['kind'] as String;
    final timeout = Duration(milliseconds: rawMsg['timeoutMs'] as int);
    final payload = rawMsg['payload'] as Map<Object?, Object?>;

    TestResult result;
    if (kind == 'language') {
      final testCase = LanguageTestCase.fromWireMap(payload);
      result = await runLanguageTestOnInterpreter(
        testCase,
        bundler: bundler,
        timeout: timeout,
      );
    } else {
      final testCase = HotReloadTestCase.fromWireMap(payload);
      result = await runHotReloadTestOnInterpreter(
        testCase,
        bundler: bundler,
        timeout: timeout,
      );
    }
    init.sendPort.send(result.toJson());
  }
}
