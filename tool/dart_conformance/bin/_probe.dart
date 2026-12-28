import 'dart:async';
import 'dart:io';

import 'package:dart_conformance/dart_conformance.dart';
import 'package:tom_d4rt_ast/runtime.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  final origFile = p.absolute(args[0]);
  final source = args.length > 1
      ? File(args[1]).readAsStringSync()
      : File(origFile).readAsStringSync();
  final bundler = ConformanceBundler(sdkCacheDir: p.absolute('.sdk_cache'));
  final compiled = bundler.compileLanguageTest(
    entryFilePath: origFile,
    entrySource: source,
  );
  final asyncTracker = AsyncTestTracker();
  final runner = D4rtRunner()
    ..grant(FilesystemPermission.any)
    ..grant(NetworkPermission.any)
    ..grant(ProcessRunPermission.any)
    ..grant(IsolatePermission.any)
    ..grant(DangerousPermission.any);
  registerExpectBridges(runner, asyncTracker: asyncTracker);
  runner.onUncaughtError = (error, stackTrace) {
    print('UNCAUGHT: $error');
    print(stackTrace);
  };
  try {
    final raw = runner.executeBundle(
      compiled.bundle,
      entryPoint: compiled.bundle.entryPointUri,
      moduleFingerprints: compiled.fingerprints,
    );
    if (raw is Future) await raw;
    if (asyncTracker.isActive && asyncTracker.pendingCount > 0) {
      await asyncTracker.done;
    }
  } catch (e, st) {
    print('CAUGHT: $e');
    print(st);
  }
}
