import 'dart:io';

import 'package:dart_conformance/dart_conformance.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  final path = args.first;
  final source = File(path).readAsStringSync();
  final bundler = ConformanceBundler(
    sdkCacheDir: p.normalize(p.absolute('.sdk_cache')),
  );
  final rel = p.relative(path, from: p.join('.sdk_cache', 'tests'));
  final res = await runLanguageTestOnInterpreter(
    LanguageTestCase(
      id: rel.replaceAll('.dart', ''),
      category: p.dirname(rel).split('/').skip(1).join('/'),
      filePath: p.absolute(path),
      relativePath: rel,
      source: source,
    ),
    bundler: bundler,
  );
  stdout.writeln('status=${res.status}');
  stdout.writeln(res.errorDetail ?? 'ok');
}
