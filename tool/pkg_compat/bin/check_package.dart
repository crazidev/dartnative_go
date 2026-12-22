import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Fetches one or more packages from pub.dev or dartpub.dev, runs their
/// `example/` (and/or `test/`) entry files on `tom_d4rt_ast` (`D4rtRunner`),
/// and updates `tool/pkg_compat/results.json` and `tool/pkg_compat/COMPATIBILITY.md`.
///
/// Usage:
///   dart run bin/check_package.dart \
///     --mode auto \
///     --timeout 30 \
///     https://pub.dev/packages/uuid \
///     https://dartpub.dev/packages/native_bottomsheet
Future<void> main(List<String> args) async {
  var mode = 'auto'; // auto | example | test | both
  var timeoutSeconds = 30;
  var updateResults = true;
  final rawInputs = <String>[];

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--mode' && i + 1 < args.length) {
      mode = args[++i].trim().toLowerCase();
    } else if (arg == '--timeout' && i + 1 < args.length) {
      timeoutSeconds = int.tryParse(args[++i]) ?? 30;
    } else if (arg == '--no-update') {
      updateResults = false;
    } else if (arg == '--packages' && i + 1 < args.length) {
      rawInputs.addAll(_splitPackageInputs(args[++i]));
    } else if (!arg.startsWith('--')) {
      rawInputs.addAll(_splitPackageInputs(arg));
    }
  }

  if (rawInputs.isEmpty) {
    stderr.writeln(
      'Usage: dart run bin/check_package.dart [--mode auto|example|test|both] '
      '[--timeout 30] [--no-update] <pub.dev or dartpub.dev URLs or package names>',
    );
    exit(64);
  }

  final specs = <PackageSpec>[];
  for (final raw in rawInputs) {
    final parsed = PackageSpec.tryParse(raw);
    if (parsed == null) {
      stderr.writeln('Skipping unrecognized package input: $raw');
      continue;
    }
    specs.add(parsed);
  }

  if (specs.isEmpty) {
    stderr.writeln('No valid package URLs or names provided.');
    exit(64);
  }

  final toolDir = Directory.current.absolute;
  final resultsFile = File(p.join(toolDir.path, 'results.json'));
  final markdownFile = File(p.join(toolDir.path, 'COMPATIBILITY.md'));
  final existingResults = await _loadResults(resultsFile);

  final runEntryDill = await _ensureRunEntryKernel(toolDir);

  final runRecords = <Map<String, Object?>>[];
  for (final spec in specs) {
    stdout.writeln('=== Checking ${spec.displayId} (mode=$mode) ===');
    final record = await _checkPackage(
      spec: spec,
      toolDir: toolDir,
      runEntryDill: runEntryDill,
      mode: mode,
      timeoutSeconds: timeoutSeconds,
    );
    runRecords.add(record);
    existingResults[spec.key] = record;

    final status = record['status'];
    final version = record['resolvedVersion'] ?? 'unknown';
    final summary = record['summary'] ?? '';
    stdout.writeln(
      '-> [${status.toString().toUpperCase()}] ${spec.name} ($version): $summary\n',
    );
  }

  if (updateResults) {
    await _saveResults(resultsFile, existingResults);
    await _writeMarkdown(markdownFile, existingResults);
    stdout.writeln('Updated ${resultsFile.path} and ${markdownFile.path}');
  }

  // Write GitHub Actions step summary if running in CI.
  final summaryPath = Platform.environment['GITHUB_STEP_SUMMARY'];
  if (summaryPath != null && summaryPath.isNotEmpty) {
    final buf = StringBuffer()
      ..writeln('## Dart Package Compatibility Run (`mode=$mode`)')
      ..writeln()
      ..writeln('| Package | Registry | Version | Status | Runs | Summary |')
      ..writeln('| --- | --- | --- | --- | --- | --- |');
    for (final r in runRecords) {
      final badge = _statusBadge(r['status'] as String);
      final runs = (r['entries'] as List<dynamic>? ?? const []);
      final passed = runs.where((e) => e['status'] == 'pass').length;
      final summaryText = (r['summary'] as String? ?? '')
          .replaceAll('|', r'\|')
          .replaceAll('\n', ' ');
      buf.writeln(
        '| [${r['name']}](${r['url']}) | `${r['registry']}` | `${r['resolvedVersion'] ?? '-'}` '
        '| $badge | `$passed/${runs.length}` | $summaryText |',
      );
    }
    await File(summaryPath).writeAsString(buf.toString(), mode: FileMode.append);
  }
}

List<String> _splitPackageInputs(String input) {
  return input
      .split(RegExp(r'[\s,]+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
}

class PackageSpec {
  final String name;
  final String registry; // 'pub.dev' | 'dartpub.dev'
  final String? version;
  final String url;

  const PackageSpec({
    required this.name,
    required this.registry,
    required this.url,
    this.version,
  });

  String get key => '$registry/$name';
  String get displayId => version == null ? key : '$key@$version';
  String? get hostedUrl =>
      registry == 'dartpub.dev' ? 'https://dartpub.dev' : null;

  static PackageSpec? tryParse(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final uri = Uri.tryParse(trimmed);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      final host = uri.host.toLowerCase();
      final String registry;
      if (host == 'pub.dev' || host == 'www.pub.dev') {
        registry = 'pub.dev';
      } else if (host == 'dartpub.dev' || host == 'www.dartpub.dev') {
        registry = 'dartpub.dev';
      } else {
        return null;
      }

      final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      final pkgIdx = segs.indexOf('packages');
      if (pkgIdx == -1 || pkgIdx + 1 >= segs.length) return null;
      final name = segs[pkgIdx + 1];
      String? version;
      final verIdx = segs.indexOf('versions');
      if (verIdx != -1 && verIdx + 1 < segs.length) {
        version = segs[verIdx + 1];
      }
      final canonicalUrl = 'https://$registry/packages/$name';
      return PackageSpec(
        name: name,
        registry: registry,
        version: version,
        url: canonicalUrl,
      );
    }

    // Bare spec: optional `dartpub:` or `pub:` prefix, optional `@version`.
    var registry = 'pub.dev';
    var rest = trimmed;
    if (rest.startsWith('dartpub:')) {
      registry = 'dartpub.dev';
      rest = rest.substring('dartpub:'.length);
    } else if (rest.startsWith('pub:')) {
      rest = rest.substring('pub:'.length);
    }
    String? version;
    final atIdx = rest.indexOf('@');
    if (atIdx != -1) {
      version = rest.substring(atIdx + 1);
      rest = rest.substring(0, atIdx);
    }
    if (!RegExp(r'^[a-zA-Z0-9_]+$').hasMatch(rest)) return null;
    return PackageSpec(
      name: rest,
      registry: registry,
      version: version,
      url: 'https://$registry/packages/$rest',
    );
  }
}

Future<String> _ensureRunEntryKernel(Directory toolDir) async {
  final dillPath = p.join(toolDir.path, '.dart_tool', 'run_entry.dill');
  stdout.writeln('Compiling runner kernel snapshot...');
  final compile = await Process.run(
    'dart',
    [
      'compile',
      'kernel',
      p.join(toolDir.path, 'bin', 'run_entry.dart'),
      '-o',
      dillPath,
    ],
    workingDirectory: toolDir.path,
  );
  if (compile.exitCode != 0) {
    throw StateError(
      'Failed to compile run_entry.dart:\n${compile.stderr}\n${compile.stdout}',
    );
  }
  return dillPath;
}

Future<Map<String, Object?>> _checkPackage({
  required PackageSpec spec,
  required Directory toolDir,
  required String runEntryDill,
  required String mode,
  required int timeoutSeconds,
}) async {
  final checkedAt = DateTime.now().toUtc().toIso8601String();
  final sandboxDir =
      await Directory.systemTemp.createTemp('dngo_pkg_compat_${spec.name}_');

  try {
    final depBlock = StringBuffer();
    if (spec.hostedUrl != null) {
      depBlock.writeln('  ${spec.name}:');
      depBlock.writeln('    hosted: ${spec.hostedUrl}');
      depBlock.writeln('    version: ${spec.version ?? 'any'}');
    } else {
      depBlock.writeln('  ${spec.name}: ${spec.version ?? 'any'}');
    }

    final pubspecContent = '''
name: pkg_compat_sandbox
publish_to: none
environment:
  sdk: ">=3.0.0 <4.0.0"
dependencies:
$depBlock''';

    await File(p.join(sandboxDir.path, 'pubspec.yaml'))
        .writeAsString(pubspecContent);

    final pubGet = await Process.run(
      'dart',
      ['pub', 'get', '--no-precompile'],
      workingDirectory: sandboxDir.path,
    );

    if (pubGet.exitCode != 0) {
      final errMsg = '${pubGet.stderr}\n${pubGet.stdout}'.trim();
      return {
        'name': spec.name,
        'registry': spec.registry,
        'url': spec.url,
        'resolvedVersion': null,
        'mode': mode,
        'status': 'fail',
        'errorCategory': 'pub_get_error',
        'summary': _firstNonEmptyLine(errMsg),
        'error': _truncate(errMsg, 2000),
        'entries': const <Object?>[],
        'checkedAt': checkedAt,
      };
    }

    final resolvedVersion = await _readLockedVersion(sandboxDir, spec.name);
    final pkgRootDir = await _findPackageRoot(sandboxDir, spec.name);
    if (pkgRootDir == null) {
      return {
        'name': spec.name,
        'registry': spec.registry,
        'url': spec.url,
        'resolvedVersion': resolvedVersion,
        'mode': mode,
        'status': 'fail',
        'errorCategory': 'package_not_found',
        'summary': 'Package root not found in package_config.json',
        'entries': const <Object?>[],
        'checkedAt': checkedAt,
      };
    }

    final discovered = await _discoverEntries(pkgRootDir, spec.name, mode);
    var usedSmokeFallback = false;
    final entryTargets = <_EntryTarget>[...discovered];

    if (entryTargets.isEmpty) {
      // Fall back to a generated import-load smoke test if no runnable
      // example/ or test/ file exists in the published tarball.
      final mainLib = File(p.join(pkgRootDir.path, 'lib', '${spec.name}.dart'));
      if (await mainLib.exists()) {
        final smokeFile = File(p.join(sandboxDir.path, 'smoke_import.dart'));
        await smokeFile.writeAsString(
          "import 'package:${spec.name}/${spec.name}.dart';\nvoid main() {}\n",
        );
        entryTargets.add(_EntryTarget(
          kind: 'import_smoke',
          label: 'import_smoke (no runnable example found)',
          file: smokeFile,
        ));
        usedSmokeFallback = true;
      }
    }

    if (entryTargets.isEmpty) {
      return {
        'name': spec.name,
        'registry': spec.registry,
        'url': spec.url,
        'resolvedVersion': resolvedVersion,
        'mode': mode,
        'status': 'no_example',
        'errorCategory': 'no_runnable_entry',
        'summary': 'No runnable example/ or lib/${spec.name}.dart found',
        'entries': const <Object?>[],
        'checkedAt': checkedAt,
      };
    }

    if (!usedSmokeFallback) {
      await _resolveExtraDependencies(
        sandboxDir: sandboxDir,
        pkgRootDir: pkgRootDir,
        spec: spec,
        entryTargets: entryTargets,
        baseDepBlock: depBlock.toString(),
      );
    }

    final entryResults = <Map<String, Object?>>[];
    for (final target in entryTargets) {
      stdout.writeln('  running [${target.kind}] ${target.label} ...');
      final res = await _runEntrySubprocess(
        toolDir: toolDir,
        runEntryDill: runEntryDill,
        sandboxDir: sandboxDir,
        target: target,
        timeoutSeconds: timeoutSeconds,
      );
      entryResults.add(res);
    }

    final passCount = entryResults.where((e) => e['status'] == 'pass').length;
    final failEntries =
        entryResults.where((e) => e['status'] != 'pass').toList();

    final String overallStatus;
    if (failEntries.isEmpty) {
      overallStatus = usedSmokeFallback ? 'pass_import_only' : 'pass';
    } else if (passCount > 0) {
      overallStatus = 'partial';
    } else {
      overallStatus = 'fail';
    }

    final firstError = failEntries.isNotEmpty ? failEntries.first : null;
    final summary = failEntries.isEmpty
        ? (usedSmokeFallback
            ? 'Import smoke passed (no example/ in tarball)'
            : 'All $passCount/${entryResults.length} ${entryTargets.first.kind} run(s) passed')
        : '${passCount}/${entryResults.length} passed; '
            '${firstError!['errorCategory']}: ${_firstNonEmptyLine(firstError['error'] as String? ?? '')}';

    return {
      'name': spec.name,
      'registry': spec.registry,
      'url': spec.url,
      'resolvedVersion': resolvedVersion,
      'mode': mode,
      'status': overallStatus,
      'errorCategory': firstError?['errorCategory'],
      'summary': _truncate(summary, 240),
      'entries': entryResults,
      'checkedAt': checkedAt,
    };
  } finally {
    if (await sandboxDir.exists()) {
      await sandboxDir.delete(recursive: true);
    }
  }
}

class _EntryTarget {
  final String kind; // 'example' | 'test' | 'import_smoke'
  final String label;
  final File file;
  const _EntryTarget({
    required this.kind,
    required this.label,
    required this.file,
  });
}

Future<List<_EntryTarget>> _discoverEntries(
  Directory pkgRootDir,
  String pkgName,
  String mode,
) async {
  Future<List<_EntryTarget>> scanDir(String subDirName, String kind) async {
    final dir = Directory(p.join(pkgRootDir.path, subDirName));
    if (!await dir.exists()) return const [];
    final found = <_EntryTarget>[];
    await for (final entity in dir.list(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final content = await entity.readAsString();
      // Only pick files with a top-level main() entrypoint.
      if (!RegExp(r'(?:^|\n)\s*(?:Future<[^>]*>\s+|void\s+|dynamic\s+)?main\s*\(')
          .hasMatch(content)) {
        continue;
      }
      final rel = p.relative(entity.path, from: pkgRootDir.path);
      found.add(_EntryTarget(kind: kind, label: rel, file: entity));
    }
    found.sort((a, b) => a.label.compareTo(b.label));
    return found;
  }

  final results = <_EntryTarget>[];
  if (mode == 'example') {
    results.addAll(await scanDir('example', 'example'));
  } else if (mode == 'test') {
    results.addAll(await scanDir('test', 'test'));
  } else if (mode == 'both') {
    results.addAll(await scanDir('example', 'example'));
    results.addAll(await scanDir('test', 'test'));
  } else {
    // auto: prefer example/, fall back to test/ if no example/ exists.
    final examples = await scanDir('example', 'example');
    if (examples.isNotEmpty) {
      results.addAll(examples);
    } else {
      results.addAll(await scanDir('test', 'test'));
    }
  }
  return results;
}

const _sdkOnlyPackages = {
  'flutter',
  'flutter_test',
  'flutter_web_plugins',
  'flutter_localizations',
  'flutter_driver',
  'sky_engine',
};

/// Scans the package's `example/` (and/or `test/`) Dart files for `package:`
/// imports that are not yet present in the sandbox's `package_config.json`
/// (typically `dev_dependencies` like `dart_style` or dependencies listed only
/// in `example/pubspec.yaml`), adds them to the sandbox `pubspec.yaml`, and
/// re-runs `dart pub get` so `AstBundler` can bundle them transitively.
Future<void> _resolveExtraDependencies({
  required Directory sandboxDir,
  required Directory pkgRootDir,
  required PackageSpec spec,
  required List<_EntryTarget> entryTargets,
  required String baseDepBlock,
}) async {
  final pkgConfigFile =
      File(p.join(sandboxDir.path, '.dart_tool', 'package_config.json'));
  if (!await pkgConfigFile.exists()) return;

  final existingNames = <String>{};
  final cfgJson =
      jsonDecode(await pkgConfigFile.readAsString()) as Map<String, dynamic>;
  for (final pkg in cfgJson['packages'] as List<dynamic>) {
    existingNames.add(pkg['name'] as String);
  }

  // Collect metadata from example/pubspec.yaml and <pkg>/pubspec.yaml.
  final depHints = <String, Object?>{};
  String? examplePkgName;
  Future<void> readPubspecHints(File pubspecFile, {bool isExample = false}) async {
    if (!await pubspecFile.exists()) return;
    try {
      final doc = loadYaml(await pubspecFile.readAsString());
      if (doc is! YamlMap) return;
      if (isExample && doc['name'] is String) {
        examplePkgName = doc['name'] as String;
      }
      for (final section in const ['dependencies', 'dev_dependencies']) {
        final map = doc[section];
        if (map is YamlMap) {
          for (final entry in map.entries) {
            final key = entry.key.toString();
            depHints.putIfAbsent(key, () => entry.value);
          }
        }
      }
    } catch (_) {
      // Ignore malformed pubspecs in third-party tarballs.
    }
  }

  await readPubspecHints(
    File(p.join(pkgRootDir.path, 'example', 'pubspec.yaml')),
    isExample: true,
  );
  await readPubspecHints(File(p.join(pkgRootDir.path, 'pubspec.yaml')));

  // Scan all Dart files in the active example/ and/or test/ directories.
  final dirsToScan = <Directory>[];
  if (entryTargets.any((e) => e.kind == 'example')) {
    dirsToScan.add(Directory(p.join(pkgRootDir.path, 'example')));
  }
  if (entryTargets.any((e) => e.kind == 'test')) {
    dirsToScan.add(Directory(p.join(pkgRootDir.path, 'test')));
  }

  final importRe = RegExp(
    r'''^(?:import|export)\s+['"]package:([a-zA-Z0-9_]+)/''',
    multiLine: true,
  );
  final missingDeps = <String>{};
  for (final dir in dirsToScan) {
    if (!await dir.exists()) continue;
    await for (final entity in dir.list(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final content = await entity.readAsString();
      for (final m in importRe.allMatches(content)) {
        final dep = m.group(1)!;
        if (dep == spec.name ||
            dep == examplePkgName ||
            existingNames.contains(dep) ||
            _sdkOnlyPackages.contains(dep)) {
          continue;
        }
        // Skip SDK-based dependencies (e.g. `sdk: flutter`) declared in pubspec.
        final hint = depHints[dep];
        if (hint is YamlMap && hint.containsKey('sdk')) continue;
        // Skip local path dependencies from example/pubspec.yaml.
        if (hint is YamlMap && hint.containsKey('path')) continue;
        missingDeps.add(dep);
      }
    }
  }

  if (missingDeps.isEmpty) return;

  final sortedMissing = missingDeps.toList()..sort();
  final declaredOnly =
      sortedMissing.where((d) => depHints.containsKey(d)).toList();
  stdout.writeln(
    '  resolving extra example/test dependencies: ${sortedMissing.join(', ')} ...',
  );

  String buildPubspec(List<String> deps, {required bool useAnyVersions}) {
    final buf = StringBuffer()
      ..writeln('name: pkg_compat_sandbox')
      ..writeln('publish_to: none')
      ..writeln('environment:')
      ..writeln('  sdk: ">=3.0.0 <4.0.0"')
      ..writeln('dependencies:')
      ..write(baseDepBlock);

    for (final dep in deps) {
      final hint = depHints[dep];
      if (!useAnyVersions && hint is YamlMap && hint['hosted'] != null) {
        buf
          ..writeln('  $dep:')
          ..writeln('    hosted: ${hint['hosted']}')
          ..writeln('    version: ${hint['version'] ?? 'any'}');
      } else if (!useAnyVersions && hint is String && hint.trim().isNotEmpty) {
        buf.writeln('  $dep: "$hint"');
      } else if (hint is YamlMap && hint['hosted'] != null) {
        buf
          ..writeln('  $dep:')
          ..writeln('    hosted: ${hint['hosted']}')
          ..writeln('    version: any');
      } else {
        buf.writeln('  $dep: any');
      }
    }
    return buf.toString();
  }

  final pubspecFile = File(p.join(sandboxDir.path, 'pubspec.yaml'));
  final originalPubspec = await pubspecFile.readAsString();

  final attempts = <(List<String>, bool)>[
    (sortedMissing, false),
    (sortedMissing, true),
    if (declaredOnly.isNotEmpty && declaredOnly.length < sortedMissing.length)
      (declaredOnly, false),
    if (declaredOnly.isNotEmpty && declaredOnly.length < sortedMissing.length)
      (declaredOnly, true),
  ];

  var resolved = false;
  for (final (deps, useAny) in attempts) {
    await pubspecFile.writeAsString(buildPubspec(deps, useAnyVersions: useAny));
    final retry = await Process.run(
      'dart',
      ['pub', 'get', '--no-precompile'],
      workingDirectory: sandboxDir.path,
    );
    if (retry.exitCode == 0) {
      resolved = true;
      break;
    }
  }
  if (!resolved) {
    // Restore original resolved sandbox so we don't break the main package.
    await pubspecFile.writeAsString(originalPubspec);
    await Process.run(
      'dart',
      ['pub', 'get', '--no-precompile'],
      workingDirectory: sandboxDir.path,
    );
  }
}

Future<Map<String, Object?>> _runEntrySubprocess({
  required Directory toolDir,
  required String runEntryDill,
  required Directory sandboxDir,
  required _EntryTarget target,
  required int timeoutSeconds,
}) async {
  final sw = Stopwatch()..start();
  final process = await Process.start(
    'dart',
    [
      runEntryDill,
      sandboxDir.path,
      target.file.path,
    ],
    workingDirectory: toolDir.path,
  );

  final outBuf = StringBuffer();
  final errBuf = StringBuffer();
  final outSub = process.stdout.transform(utf8.decoder).listen(outBuf.write);
  final errSub = process.stderr.transform(utf8.decoder).listen(errBuf.write);

  var timedOut = false;
  int exitCode;
  try {
    exitCode =
        await process.exitCode.timeout(Duration(seconds: timeoutSeconds));
  } on TimeoutException {
    timedOut = true;
    process.kill(ProcessSignal.sigkill);
    exitCode = -1;
  }
  await outSub.cancel();
  await errSub.cancel();
  sw.stop();

  if (timedOut) {
    return {
      'kind': target.kind,
      'file': target.label,
      'status': 'timeout',
      'durationMs': sw.elapsedMilliseconds,
      'errorCategory': 'timeout',
      'error': 'Timed out after ${timeoutSeconds}s (example may run a server or long-lived loop)',
    };
  }

  final outStr = outBuf.toString();
  final errStr = errBuf.toString();
  for (final line in outStr.split('\n').reversed) {
    if (line.startsWith('__DNGO_RESULT__')) {
      final decoded = jsonDecode(line.substring('__DNGO_RESULT__'.length))
          as Map<String, dynamic>;
      return {
        'kind': target.kind,
        'file': target.label,
        'status': decoded['status'],
        'durationMs': decoded['durationMs'] ?? sw.elapsedMilliseconds,
        if (decoded['errorCategory'] != null)
          'errorCategory': decoded['errorCategory'],
        if (decoded['error'] != null)
          'error': _truncate(decoded['error'].toString(), 1500),
        if (decoded['stack'] != null)
          'stack': _truncate(decoded['stack'].toString(), 1000),
        if (decoded['output'] != null &&
            decoded['output'].toString().trim().isNotEmpty)
          'output': _truncate(decoded['output'].toString().trim(), 500),
      };
    }
  }

  final combined = '$errStr\n$outStr'.trim();
  return {
    'kind': target.kind,
    'file': target.label,
    'status': exitCode == 0 ? 'pass' : 'fail',
    'durationMs': sw.elapsedMilliseconds,
    if (exitCode != 0) 'errorCategory': 'process_crash',
    if (exitCode != 0) 'error': _truncate(combined, 1500),
  };
}

Future<String?> _readLockedVersion(Directory sandboxDir, String pkgName) async {
  final lockFile = File(p.join(sandboxDir.path, 'pubspec.lock'));
  if (!await lockFile.exists()) return null;
  final doc = loadYaml(await lockFile.readAsString());
  if (doc is YamlMap) {
    final pkgs = doc['packages'];
    if (pkgs is YamlMap && pkgs[pkgName] is YamlMap) {
      return (pkgs[pkgName] as YamlMap)['version']?.toString();
    }
  }
  return null;
}

Future<Directory?> _findPackageRoot(
  Directory sandboxDir,
  String pkgName,
) async {
  final pkgConfigFile =
      File(p.join(sandboxDir.path, '.dart_tool', 'package_config.json'));
  if (!await pkgConfigFile.exists()) return null;
  final json =
      jsonDecode(await pkgConfigFile.readAsString()) as Map<String, dynamic>;
  for (final pkg in json['packages'] as List<dynamic>) {
    if (pkg['name'] == pkgName) {
      final rootUriStr = pkg['rootUri'] as String;
      final normalized =
          rootUriStr.endsWith('/') ? rootUriStr : '$rootUriStr/';
      final resolved = pkgConfigFile.uri.resolve(normalized);
      return Directory.fromUri(resolved);
    }
  }
  return null;
}

Future<Map<String, Map<String, Object?>>> _loadResults(File file) async {
  if (!await file.exists()) return {};
  final decoded = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
  final pkgs = decoded['packages'] as Map<String, dynamic>? ?? const {};
  return {
    for (final entry in pkgs.entries)
      entry.key: Map<String, Object?>.from(entry.value as Map),
  };
}

Future<void> _saveResults(
  File file,
  Map<String, Map<String, Object?>> results,
) async {
  final sortedKeys = results.keys.toList()..sort();
  final payload = {
    'updatedAt': DateTime.now().toUtc().toIso8601String(),
    'packages': {for (final k in sortedKeys) k: results[k]},
  };
  const encoder = JsonEncoder.withIndent('  ');
  await file.writeAsString('${encoder.convert(payload)}\n');
}

Future<void> _writeMarkdown(
  File file,
  Map<String, Map<String, Object?>> results,
) async {
  final sortedKeys = results.keys.toList()..sort();
  final passCount = results.values
      .where((r) => r['status'] == 'pass' || r['status'] == 'pass_import_only')
      .length;
  final partialCount =
      results.values.where((r) => r['status'] == 'partial').length;
  final failCount = results.values
      .where((r) => r['status'] == 'fail' || r['status'] == 'no_example')
      .length;

  final buf = StringBuffer()
    ..writeln('# Dart Package Compatibility Report (`tom_d4rt_ast`)')
    ..writeln()
    ..writeln(
      'Auto-updated by the `Package Compatibility Check` workflow '
      '(`tool/pkg_compat/bin/check_package.dart`).',
    )
    ..writeln()
    ..writeln(
      '**Totals:** `${results.length}` checked — '
      '`$passCount` passing, `$partialCount` partial, `$failCount` failing.',
    )
    ..writeln()
    ..writeln(
      '| Package | Registry | Version | Status | Entries | Error Category | Summary | Checked (UTC) |',
    )
    ..writeln('| --- | --- | --- | --- | --- | --- | --- | --- |');

  for (final k in sortedKeys) {
    final r = results[k]!;
    final entries = (r['entries'] as List<dynamic>? ?? const []);
    final passed = entries.where((e) => e['status'] == 'pass').length;
    final badge = _statusBadge(r['status'] as String);
    final category = r['errorCategory'] ?? '-';
    final summary = (r['summary'] as String? ?? '')
        .replaceAll('|', r'\|')
        .replaceAll('\n', ' ');
    final checked = (r['checkedAt'] as String? ?? '').split('T').first;
    buf.writeln(
      '| [${r['name']}](${r['url']}) | `${r['registry']}` | `${r['resolvedVersion'] ?? '-'}` '
      '| $badge | `$passed/${entries.length}` | `$category` | $summary | `$checked` |',
    );
  }

  final failures = sortedKeys
      .map((k) => results[k]!)
      .where((r) => r['status'] != 'pass' && r['status'] != 'pass_import_only')
      .toList();

  if (failures.isNotEmpty) {
    buf
      ..writeln()
      ..writeln('## Error Details')
      ..writeln();
    for (final r in failures) {
      buf.writeln(
        '### `${r['registry']}/${r['name']}` (`${r['resolvedVersion'] ?? 'unresolved'}`)',
      );
      if (r['error'] != null) {
        buf
          ..writeln('```')
          ..writeln(r['error'])
          ..writeln('```');
      }
      final entries = (r['entries'] as List<dynamic>? ?? const []);
      for (final e in entries) {
        if (e['status'] == 'pass') continue;
        buf
          ..writeln(
            '- **${e['file']}** (`${e['status']}` / `${e['errorCategory'] ?? 'unknown'}`):',
          )
          ..writeln('```')
          ..writeln(e['error'] ?? '')
          ..writeln('```');
      }
      buf.writeln();
    }
  }

  await file.writeAsString(buf.toString());
}

String _statusBadge(String status) {
  return switch (status) {
    'pass' => 'PASS',
    'pass_import_only' => 'PASS (import only)',
    'partial' => 'PARTIAL',
    'no_example' => 'NO EXAMPLE',
    _ => 'FAIL',
  };
}

String _firstNonEmptyLine(String s) {
  for (final line in s.split('\n')) {
    final t = line.trim();
    if (t.isNotEmpty) return t;
  }
  return '';
}

String _truncate(String s, int maxLen) {
  if (s.length <= maxLen) return s;
  return '${s.substring(0, maxLen - 3)}...';
}
