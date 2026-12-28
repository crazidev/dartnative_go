/// Differential host Dart VM runner.
///
/// Runs the exact same language test file (or multi-test variant) against the
/// host `dart` VM binary using a synthesized `package_config.json` pointing to
/// the synced `pkg/expect`, `pkg/async_helper`, and `pkg/meta` directories so
/// we can compare `tom_d4rt_ast` directly against real Dart VM behavior.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models.dart';
import '../test_discovery.dart';

/// Manages a cached `package_config.json` and runs language tests on the host
/// `dart` VM for differential verification.
class HostDartVmRunner {
  final String sdkCacheDir;
  final String dartExecutable;
  final Directory _scratchDir;
  late final File _packageConfigFile;

  HostDartVmRunner({
    required this.sdkCacheDir,
    String? dartExecutable,
    String? scratchDir,
  })  : dartExecutable = dartExecutable ?? Platform.resolvedExecutable,
        _scratchDir = Directory(
          p.normalize(p.absolute(scratchDir ?? '.vm_tmp')),
        ) {
    _scratchDir.createSync(recursive: true);
    _packageConfigFile = File(p.join(_scratchDir.path, 'package_config.json'));
    _writePackageConfig();
  }

  void _writePackageConfig() {
    final verMatch = RegExp(r'^(\d+\.\d+)').firstMatch(Platform.version);
    final sdkLangVersion = verMatch?.group(1) ?? '3.14';
    final packages = <Map<String, Object?>>[];
    for (final pkgName in const ['expect', 'async_helper', 'meta']) {
      final pkgRoot = Directory(p.join(sdkCacheDir, 'pkg', pkgName));
      if (!pkgRoot.existsSync()) continue;
      packages.add({
        'name': pkgName,
        'rootUri': Uri.directory(p.absolute(pkgRoot.path)).toString(),
        'packageUri': 'lib/',
        'languageVersion': sdkLangVersion,
      });
    }
    final payload = {
      'configVersion': 2,
      'packages': packages,
      'generated': DateTime.now().toUtc().toIso8601String(),
      'generator': 'dart_conformance',
    };
    _packageConfigFile.writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
  }

  /// Runs [testCase] on the host Dart VM and returns `(vmPassed, vmError)`.
  Future<({bool passed, String? error})> runLanguageTest(
    LanguageTestCase testCase, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    String targetPath = testCase.filePath;
    File? tempVariantFile;

    // For multi-test variants (`subtest != null`), materialize the filtered
    // source beside the original file so relative imports still resolve.
    if (testCase.subtest != null) {
      final dir = p.dirname(testCase.filePath);
      final safeKey = testCase.subtest!.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      final tmpName =
          '.conformance_${pid}_${DateTime.now().microsecondsSinceEpoch}_$safeKey.dart';
      tempVariantFile = File(p.join(dir, tmpName));
      tempVariantFile.writeAsStringSync(testCase.source);
      targetPath = tempVariantFile.path;
    }

    try {
      final proc = await Process.start(
        dartExecutable,
        ['run', '--packages=${_packageConfigFile.path}', targetPath],
      );
      final stdoutBuf = StringBuffer();
      final stderrBuf = StringBuffer();
      final outSub = proc.stdout.transform(utf8.decoder).listen(stdoutBuf.write);
      final errSub = proc.stderr.transform(utf8.decoder).listen(stderrBuf.write);

      int exitCode;
      try {
        exitCode = await proc.exitCode.timeout(timeout);
      } on TimeoutException {
        proc.kill(ProcessSignal.sigkill);
        await outSub.cancel();
        await errSub.cancel();
        return (passed: false, error: 'VM timeout after ${timeout.inSeconds}s');
      }
      await outSub.cancel();
      await errSub.cancel();

      final vmThrew = exitCode != 0;
      final vmPassed = testCase.expectRuntimeError ? vmThrew : !vmThrew;
      if (vmPassed) {
        return (passed: true, error: null);
      }
      final combined = '${stderrBuf.toString().trim()}\n${stdoutBuf.toString().trim()}'
          .trim();
      return (
        passed: false,
        error: combined.isEmpty ? 'exit code $exitCode' : truncateError(combined),
      );
    } finally {
      if (tempVariantFile != null && tempVariantFile.existsSync()) {
        try {
          tempVariantFile.deleteSync();
        } catch (_) {}
      }
    }
  }

  /// Classifies differential comparison between interpreter [result] and host
  /// Dart VM outcome for [testCase].
  Future<TestResult> compareLanguageResult(
    LanguageTestCase testCase,
    TestResult result, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (result.status.isSkip) return result;
    final vm = await runLanguageTest(testCase, timeout: timeout);
    final interpPass = result.status.isPass;
    final DiffOutcome outcome;
    if (vm.passed && interpPass) {
      outcome = DiffOutcome.matchPass;
    } else if (!vm.passed && !interpPass) {
      outcome = DiffOutcome.matchFail;
    } else if (vm.passed && !interpPass) {
      outcome = DiffOutcome.interpreterGap;
    } else {
      outcome = DiffOutcome.unexpectedPass;
    }
    return result.withDiff(diffOutcome: outcome, vmError: vm.error);
  }
}
