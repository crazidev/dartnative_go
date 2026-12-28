import 'dart:io';
import 'package:dart_conformance/dart_conformance.dart';
import 'package:tom_ast_generator/tom_ast_generator.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  final sdkCache = p.normalize(p.absolute('.sdk_cache'));
  final bundler = ConformanceBundler(sdkCacheDir: sdkCache);
  final tests = discoverLanguageTests(sdkCache, filter: args[0]);
  for (final tc in tests) {
    if (tc.isSkipped) continue;
    final compiled = await bundler.compileLanguageTest(entryFilePath: tc.filePath, entrySource: tc.source);
    final modules = compiled.bundle.sources!;
    var parts = <String>[];
    for (final uri in modules.keys) {
      final u = Uri.parse(uri);
      if (!u.isScheme('file')) continue;
      final segs = p.normalize(p.absolute(u.toFilePath())).split(p.separator);
      if (parts.isEmpty) { parts = segs; continue; }
      var i = 0;
      while (i < parts.length && i < segs.length && parts[i] == segs[i]) i++;
      parts = parts.sublist(0, i);
    }
    // file path is under extension_methods; static_type_helper package import may be fine with root=language
    final root = p.normalize(p.join(sdkCache, 'tests', 'language'));
    final report = await AstResolver().checkModules(
      modules: modules,
      runtimeOnlyLibraries: kConformanceBridgedUris,
      projectRoot: root,
      collectFacts: true,
    );
    print('${tc.id}: checked=${report.modulesChecked} errors=${report.errors.length} facts=${report.facts?.factCount}');
    for (final e in report.errors.take(3)) print('  ERR $e');
  }
}
