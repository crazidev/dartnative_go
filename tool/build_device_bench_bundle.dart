/// Builds the `benchmarks/interpreter/` AST bundle and embeds it into
/// `tool/benchmarks_ast_bundle_data.g.dart` so the on-simulator / real-device
/// benchmark app (`tool/benchmark_device_app.dart`) can execute the exact same
/// 22 benchmarks inside `tom_d4rt_ast` in Debug (JIT), Profile (AOT), and
/// Release (AOT) modes without requiring network or host filesystem access.
///
/// Usage:
///   dart run tool/build_device_bench_bundle.dart
library;

import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/cli/packaging/ast_builder.dart';

Future<void> main() async {
  final benchDir = Directory('benchmarks/interpreter');
  final outAst = File('.dart_tool/benchmarks/benchmarks.ast');
  outAst.parent.createSync(recursive: true);

  final sw = Stopwatch()..start();
  final build = await buildGuestAstBundle(
    benchDir,
    outputArg: outAst.path,
    force: true,
  );
  sw.stop();
  if (!build.success) {
    stderr.writeln('Failed to build benchmarks AST bundle: ${build.error}');
    exit(1);
  }

  final bytes = outAst.readAsBytesSync();
  final b64 = base64Encode(bytes);
  final outDart = File('tool/benchmarks_ast_bundle_data.g.dart');

  final buf = StringBuffer()
    ..writeln('// GENERATED FILE — DO NOT EDIT.')
    ..writeln('// Produced by: dart run tool/build_device_bench_bundle.dart')
    ..writeln('// Modules: ${build.moduleCount} | Bytes: ${bytes.length}')
    ..writeln('library;')
    ..writeln()
    ..writeln("import 'dart:convert';")
    ..writeln("import 'dart:typed_data';")
    ..writeln()
    ..writeln('const int kBenchAstModuleCount = ${build.moduleCount};')
    ..writeln('const int kBenchAstByteLength = ${bytes.length};')
    ..writeln('const String _kBenchAstBase64 =')
    ..write("    '");

  const chunk = 100;
  for (var i = 0; i < b64.length; i += chunk) {
    final end = (i + chunk < b64.length) ? i + chunk : b64.length;
    if (i > 0) buf.write("'\n    '");
    buf.write(b64.substring(i, end));
  }
  buf
    ..writeln("';")
    ..writeln()
    ..writeln('Uint8List loadEmbeddedBenchmarkAstBytes() =>')
    ..writeln('    base64Decode(_kBenchAstBase64);');

  outDart.writeAsStringSync(buf.toString());
  stdout.writeln(
    'Wrote ${outDart.path} (${bytes.length} raw bytes, '
    '${build.moduleCount} modules, built in ${sw.elapsedMilliseconds} ms).',
  );
}
