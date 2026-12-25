/// `package:test` wrapper over the Dart SDK language & hot_reload conformance
/// suite so developers can run conformance checks via `dart test`.
///
/// Configure via environment variables:
/// - `CONFORMANCE_SUITE=hot_reload|language|all` (default: `hot_reload`)
/// - `CONFORMANCE_FILTER=<regex>` (optional test ID filter)
/// - `CONFORMANCE_CHECK_BASELINE=true` (fail on any regression vs reports/baseline.json)
library;

import 'dart:io';

import 'package:dart_conformance/dart_conformance.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final sdkCache = p.normalize(p.absolute('.sdk_cache'));
  final baselineFile = File(p.normalize(p.absolute('reports/baseline.json')));
  final suiteEnv = Platform.environment['CONFORMANCE_SUITE'] ?? 'hot_reload';
  final filterEnv = Platform.environment['CONFORMANCE_FILTER'];
  final checkBaseline =
      (Platform.environment['CONFORMANCE_CHECK_BASELINE'] ?? 'true')
          .toLowerCase() !=
      'false';

  test(
    'Dart SDK conformance suite ($suiteEnv) has zero regressions vs baseline',
    () async {
      final runLang = suiteEnv == 'all' || suiteEnv == 'language';
      final runReload = suiteEnv == 'all' || suiteEnv == 'hot_reload';

      final langCases = runLang
          ? discoverLanguageTests(sdkCache, filter: filterEnv)
          : const <LanguageTestCase>[];
      final reloadCases = runReload
          ? discoverHotReloadTests(sdkCache, filter: filterEnv)
          : const <HotReloadTestCase>[];

      final executor = ParallelConformanceExecutor(
        sdkCacheDir: sdkCache,
        testTimeout: const Duration(seconds: 10),
      );
      final results = await executor.runAll(
        languageCases: langCases,
        hotReloadCases: reloadCases,
      );

      final passed = results.where((r) => r.status.isPass).length;
      final executed = results.where((r) => !r.status.isSkip).length;
      expect(executed, greaterThan(0), reason: 'No runnable tests discovered.');
      expect(passed, greaterThan(0), reason: 'Expected at least some tests to pass.');

      if (checkBaseline && baselineFile.existsSync()) {
        final baseline = loadBaseline(baselineFile);
        final diff = compareToBaseline(
          results,
          baseline,
          scopedSuites: const {},
        );
        expect(
          diff.regressions,
          isEmpty,
          reason:
              'Conformance regressions vs ${baselineFile.path}:\n'
              '${diff.regressions.take(20).map((r) => '  - ${r.id}: ${r.errorSignature}').join('\n')}',
        );
      }
    },
    timeout: const Timeout(Duration(minutes: 15)),
    skip: !Directory(sdkCache).existsSync()
        ? 'SDK test cache not synced. Run `dart run bin/sync_sdk_tests.dart` first.'
        : false,
  );
}
