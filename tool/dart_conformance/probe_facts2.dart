import 'dart:io';
import 'package:dart_conformance/dart_conformance.dart';
import 'package:tom_ast_generator/tom_ast_generator.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  final testPath = args[0];
  final sdkCache = p.normalize(p.absolute('tool/dart_conformance/.sdk_cache'));
  final bundler = ConformanceBundler(sdkCacheDir: sdkCache);
  final source = File(testPath).readAsStringSync();
  final compiled = bundler.compileLanguageTest(entryFilePath: testPath, entrySource: source);
  final modules = compiled.bundle.sources!;
  String root;
  if (args.length > 1) root = p.normalize(p.absolute(args[1]));
  else {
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
    root = parts.join(p.separator);
  }
  final resolver = AstResolver();
  final report = await resolver.checkModules(
    modules: modules,
    runtimeOnlyLibraries: kConformanceBridgedUris,
    projectRoot: root,
    collectFacts: true,
  );
  print('ROOT=$root checked=${report.modulesChecked} errors=${report.errors.length} filtered=${report.filteredCount} facts=${report.facts?.factCount}');
  for (final e in report.errors.take(20)) print('ERR $e');
  if (report.facts != null) {
    for (final ur in report.facts!.modules.keys) {
      final f = report.facts!.modules[ur]!;
      print('MODULE $ur facts=${f.length}');
      for (final val in f.entries) {
        final fact = val.value;
        String desc = '$fact';
        if (fact is SExtensionCallFact) {
          final t = report.facts!.type(fact.receiverType);
          final args = fact.typeArguments.map((i)=>report.facts!.type(i).toString()).toList();
          desc = 'EXT recv=$t args=$args extLib=${fact.extensionLibraryUri} name=${fact.extensionName}';
        } else if (fact is STypeArgumentsFact) {
          desc = 'TYPEARGS ${fact.typeArguments.map((i)=>report.facts!.type(i).toString()).toList()}';
        }
        print('  ${val.key} $desc');
      }
    }
  }
}
