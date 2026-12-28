import 'package:dart_conformance/dart_conformance.dart';
import 'package:path/path.dart' as p;
Future<void> main(List<String> args) async {
  final sdkCache = p.normalize(p.absolute('.sdk_cache'));
  final bundler = ConformanceBundler(sdkCacheDir: sdkCache);
  final tests = discoverLanguageTests(sdkCache, filter: args[0]);
  final tc = tests.firstWhere((t) => !t.isSkipped);
  final compiled = await bundler.compileLanguageTest(entryFilePath: tc.filePath, entrySource: tc.source);
  for (final entry in compiled.bundle.modules.entries) {
    if (!entry.key.contains('global_scope')) continue;
    print('MODULE ${entry.key}');
    for (final d in entry.value.declarations) {
      print('  DECL ${d.runtimeType} ${d.toJson()}');
    }
  }
}
