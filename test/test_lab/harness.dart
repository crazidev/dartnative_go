/// Headless test harness for dartnative_go — no mobile app required.
///
/// Wraps [AstInterpreterRunner] behind one API so every scenario — hot
/// reload, hot restart, plugin checks — runs on the host VM with
/// `package:test`.
///
/// Usage:
/// ```dart
/// final h = DnHarness(onLog: logs.add);
/// final root = await h.evaluate({'main.dart': '...'});
/// await h.hotReload({'main.dart': '... v2 ...'});
/// await h.hotRestart({'main.dart': '... v2 ...'});
/// ```
library;

import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_go/src/cli/packaging/ast_builder.dart';
import 'package:dartnative_go/src/runner/ast_interpreter_runner.dart';
import 'package:tom_ast_generator/tom_ast_generator.dart';
import 'package:tom_d4rt_ast/d4rt.dart' as ast;

/// Headless driver for evaluating guest apps without a mobile device.
class DnHarness {
  /// Raw guest files keyed by relative path (`main.dart`, `prefs_screen.dart`).
  Map<String, String> guestFiles;

  /// Package name used when compiling multi-file virtual projects.
  final String packageName;

  final void Function(String message)? onLog;

  /// Installed on the core `tom_d4rt_ast` runner after the generated AST
  /// bridges register and before the first evaluation. Last registration wins,
  /// so a host fake for a plugin with no native side can shadow the generated
  /// bridge.
  final List<void Function(ast.D4rtRunner runner)> astBridgeOverrides;

  AstInterpreterRunner? _astRunner;
  List<int>? _lastBundleBytes;

  /// Last resolved root widget (from `runApp` capture or `main` return).
  Widget? lastRoot;

  /// Last entrypoint library used.
  String lastLibrary = '';

  DnHarness({
    this.guestFiles = const {},
    this.packageName = 'guest_app',
    this.onLog,
    this.astBridgeOverrides = const [],
  });

  AstInterpreterRunner? get astRunner => _astRunner;

  /// Fresh AST runner with [astBridgeOverrides] applied. `initRunner` builds
  /// the core runner + generated bridges; the overrides then shadow them
  /// before the first bundle evaluation.
  AstInterpreterRunner _newAstRunner() {
    final runner = AstInterpreterRunner(onLog: onLog);
    runner.initRunner();
    final core = runner.runner;
    if (core != null) {
      for (final override in astBridgeOverrides) {
        override(core);
      }
    }
    return runner;
  }

  Future<List<int>> _compileFiles(Map<String, String> files) async {
    if (files.length == 1 && files.containsKey('main.dart')) {
      final bundle = await AstBundler(
        bridgedLibraries: kAstBridgedLibraries,
      ).createFromSource(
        files['main.dart']!,
        sourcePath: 'lib/main.dart',
      );
      lastLibrary = bundle.entryPointUri;
      return bundle.toBytes();
    }

    final tmp = Directory.systemTemp.createTempSync('dn_harness_');
    try {
      File('${tmp.path}/pubspec.yaml').writeAsStringSync('name: $packageName\n');
      final libDir = Directory('${tmp.path}/lib')..createSync();
      for (final entry in files.entries) {
        final target = File('${libDir.path}/${entry.key}');
        target.parent.createSync(recursive: true);
        target.writeAsStringSync(entry.value);
      }
      final outPath = '${tmp.path}/guest.ast';
      final result = await buildGuestAstBundle(
        tmp,
        outputArg: outPath,
        force: true,
      );
      if (!result.success) {
        throw StateError('AST bundle build failed: ${result.error}');
      }
      lastLibrary = 'package:$packageName/main.dart';
      return File(outPath).readAsBytesSync();
    } finally {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  /// Evaluates [files] (or the harness [guestFiles]) from scratch.
  Future<Widget> evaluate([Map<String, String>? files]) async {
    final raw = files ?? guestFiles;
    guestFiles = Map.of(raw);
    final bytes = await _compileFiles(raw);
    _lastBundleBytes = bytes;
    try {
      _astRunner?.dispose();
    } catch (_) {}
    _astRunner = _newAstRunner();
    lastRoot = await _astRunner!.evaluateAstBundleAs<Widget>(
      bytes,
      isHotReload: false,
    );
    return lastRoot!;
  }

  /// Simulates hot reload: re-evaluates with state preservation
  /// (`isHotReload: true`).
  Future<Widget> hotReload(Map<String, String> newFiles) async {
    guestFiles = Map.of(newFiles);
    final bytes = await _compileFiles(newFiles);
    _lastBundleBytes = bytes;
    _astRunner ??= _newAstRunner();
    lastRoot = await _astRunner!.evaluateAstBundleAs<Widget>(
      bytes,
      isHotReload: true,
    );
    return lastRoot!;
  }

  /// Simulates hot restart: drops the runner and evaluates fresh
  /// (all state reset).
  Future<Widget> hotRestart(Map<String, String> newFiles) async {
    return evaluate(newFiles);
  }

  /// Evaluates pre-compiled AST [bytes] via the analyzer-free engine.
  Future<Widget> evaluateAstBytes(
    List<int> bytes, {
    String? entryPoint,
    bool isHotReload = false,
  }) async {
    _lastBundleBytes = bytes;
    _astRunner ??= _newAstRunner();
    lastRoot = await _astRunner!.evaluateAstBundleAs<Widget>(
      bytes,
      entryPoint: entryPoint,
      isHotReload: isHotReload,
    );
    return lastRoot!;
  }

  /// Calls a top-level [functionName] in the current interpreter session.
  Future<Object?> callFunction(
    String functionName, {
    List<Object?> positionalArgs = const [],
    Map<String, Object?> namedArgs = const {},
  }) async {
    final bytes = _lastBundleBytes;
    if (bytes == null || _astRunner == null) {
      throw StateError('callFunction("$functionName") called before evaluate()');
    }
    return _astRunner!.evaluateAstBundleAs<Object?>(
      bytes,
      name: functionName,
      positionalArgs: positionalArgs,
      namedArgs: namedArgs,
      isHotReload: true,
    );
  }

  void dispose() {
    try {
      _astRunner?.dispose();
    } catch (_) {}
    _astRunner = null;
    _lastBundleBytes = null;
  }
}
