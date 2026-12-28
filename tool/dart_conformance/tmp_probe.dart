import 'dart:async';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:dart_conformance/dart_conformance.dart';
import 'package:tom_d4rt_ast/runtime.dart';

Future<void> main(List<String> args) async {
  final sdkCache = p.normalize(p.absolute('.sdk_cache'));
  final bundler = ConformanceBundler(sdkCacheDir: sdkCache);
  final tests = discoverLanguageTests(sdkCache, filter: args[0]);
  final tc = tests.firstWhere((t) => !t.isSkipped);
  final compiled = await bundler.compileLanguageTest(entryFilePath: tc.filePath, entrySource: tc.source);
  print('facts=${compiled.bundle.facts?.factCount} stamp=${compiled.bundle.facts?.stamp}');
  final runner = D4rtRunner();
  print("host=${runner.hostSdkVersion}");
  final tracker = AsyncTestTracker();
  registerExpectBridges(runner, asyncTracker: tracker);
  try {
    final raw = runner.executeBundle(compiled.bundle, entryPoint: compiled.bundle.entryPointUri, moduleFingerprints: compiled.fingerprints);
    if (raw is Future) await raw;
  } catch (e) { print('ERR $e'); }
  print('used=${runner.lastRunUsedStaticFacts} mismatch=${runner.lastStaticFactsMismatch}');
}
