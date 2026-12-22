import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:tom_ast_generator/tom_ast_generator.dart';
import 'package:tom_d4rt_ast/runtime.dart';
import 'package:tom_d4rt_ast/tom_d4rt_ast.dart';

/// Bundles and executes a single Dart entry file inside [D4rtRunner].
///
/// Invoked as a subprocess by `check_package.dart` so timeouts, uncaught async
/// errors, or lingering sockets/servers in an example can be cleanly isolated
/// and terminated without hanging the parent process.
///
/// Usage:
///   dart run bin/run_entry.dart <sandboxDir> <entryFilePath>
Future<void> main(List<String> args) async {
  if (args.length < 2) {
    stderr.writeln('Usage: run_entry.dart <sandboxDir> <entryFilePath>');
    exit(64);
  }

  final sandboxDir = Directory(args[0]).absolute;
  final entryFile = File(args[1]).absolute;
  final sw = Stopwatch()..start();

  try {
    final sources = await _buildExplicitSources(sandboxDir);
    final bundler = AstBundler(
      projectRoot: sandboxDir.path,
      explicitSources: sources,
    );
    final bundle = await bundler.createFromFile(entryFile.path);

    final runner = D4rtRunner();
    runner.grant(NetworkPermission.any);
    runner.grant(FilesystemPermission.any);

    final capturedOut = <String>[];
    final result = await runZoned(
      () async => await runner.executeBundle(bundle),
      zoneSpecification: ZoneSpecification(
        print: (self, parent, zone, line) {
          if (capturedOut.length < 200) {
            capturedOut.add(line);
          }
        },
      ),
    );
    sw.stop();

    _emitResult({
      'status': 'pass',
      'durationMs': sw.elapsedMilliseconds,
      'output': capturedOut.join('\n'),
      'returnValue': result?.toString(),
    });
    // Exit explicitly so any open timers/sockets left by examples don't hang.
    exit(0);
  } catch (e, st) {
    sw.stop();
    final errStr = e.toString();
    final stackTop = st.toString().split('\n').take(12).join('\n');
    _emitResult({
      'status': 'fail',
      'durationMs': sw.elapsedMilliseconds,
      'errorCategory': _classifyError(errStr),
      'error': errStr,
      'stack': stackTop,
    });
    exit(1);
  }
}

void _emitResult(Map<String, Object?> payload) {
  stdout.writeln('__DNGO_RESULT__${jsonEncode(payload)}');
}

String _classifyError(String err) {
  if (err.contains('FormatException: Parse errors') ||
      err.contains('language feature to be enabled') ||
      err.contains('Unsupported AST node')) {
    return 'parser_gap';
  }
  if (err.contains('package:flutter/') ||
      err.contains('dart:ui') ||
      err.contains('dart:ffi') ||
      err.contains('dart:mirrors')) {
    return 'platform_or_ffi_dep';
  }
  if (err.contains('Undefined name') ||
      err.contains('not found in environment') ||
      err.contains('No bridged class') ||
      err.contains('not bridged')) {
    return 'missing_stdlib_or_bridge';
  }
  if (err.contains('Network permission denied') ||
      err.contains('Filesystem permission denied')) {
    return 'permission_denied';
  }
  return 'runtime_error';
}

Future<Map<String, String>> _buildExplicitSources(Directory sandboxDir) async {
  final sources = <String, String>{};
  final pkgConfigFile =
      File('${sandboxDir.path}/.dart_tool/package_config.json').absolute;
  if (!await pkgConfigFile.exists()) {
    return sources;
  }
  final pkgConfig =
      jsonDecode(await pkgConfigFile.readAsString()) as Map<String, dynamic>;
  for (final pkg in pkgConfig['packages'] as List<dynamic>) {
    final name = pkg['name'] as String;
    final rootUriStr = pkg['rootUri'] as String;
    final packageUriStr = (pkg['packageUri'] as String?) ?? 'lib/';
    final normalizedRoot =
        rootUriStr.endsWith('/') ? rootUriStr : '$rootUriStr/';
    final libUri =
        pkgConfigFile.uri.resolve(normalizedRoot).resolve(packageUriStr);
    final libDir = Directory.fromUri(libUri);
    if (!await libDir.exists()) continue;
    await for (final entity in libDir.list(recursive: true)) {
      if (entity is File && entity.path.endsWith('.dart')) {
        final relPath =
            entity.uri.toString().substring(libUri.toString().length);
        sources['package:$name/$relPath'] = await entity.readAsString();
      }
    }
  }
  return sources;
}
