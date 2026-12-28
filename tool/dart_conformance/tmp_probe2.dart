import 'package:tom_ast_generator/tom_ast_generator.dart';
import 'package:dart_conformance/dart_conformance.dart';
import 'package:path/path.dart' as p;
Future<void> main(List<String> args) async {
  final sdkCache = p.normalize(p.absolute('.sdk_cache'));
  final bundler = ConformanceBundler(sdkCacheDir: sdkCache);
  final tests = discoverLanguageTests(sdkCache, filter: args[0]);
  for (final tc in tests) {
    if (tc.isSkipped) continue;
    final compiled = await bundler.compileLanguageTest(entryFilePath: tc.filePath, entrySource: tc.source);
    final facts = compiled.bundle.facts;
    print('${tc.id}: modules=${compiled.bundle.sources?.length} facts=${facts?.factCount}');
    if (facts != null) {
      for (final ur in facts.modules.keys) {
        for (final val in facts.modules[ur]!.entries) {
          final fact = val.value;
          if (fact is SExtensionCallFact) {
            print('  ${val.key} EXT lib=${fact.extensionLibraryUri} name=${fact.extensionName} recv=${facts.type(fact.receiverType)} args=${fact.typeArguments.map((i)=>facts.type(i)).toList()}');
          }
        }
      }
    }
  }
}
