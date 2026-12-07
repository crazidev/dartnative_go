import 'dart:io';

import 'sync_versions.dart';

/// Compiles `bin/dngo.dart` into a standalone native executable using only the
/// pure-Dart CLI dependencies (no DartNative SDK, no `dn`, no native hooks).
///
/// Usage:
///   dart tool/build_cli.dart -o dist/dngo
///   dart tool/build_cli.dart --target-os=linux --target-arch=arm64 -o dist/dngo-linux-arm64
///
/// The script stages a minimal CLI-only workspace in a temporary directory,
/// pinning the exact versions from the root `pubspec.lock`, runs `dart pub get`,
/// and invokes `dart compile exe`. The repository working tree's `pubspec.yaml`
/// and `pubspec.lock` are never modified.
const List<String> _cliHostedPackages = [
  'analyzer',
  'archive',
  'crypto',
  'path',
  'pub_semver',
  'tom_ast_generator',
  'tom_ast_model',
  'xml',
  'yaml',
];

Future<void> main(List<String> args) async {
  final options = _BuildOptions.parse(args);
  if (options.showHelp) {
    _printUsage();
    return;
  }

  final repoRoot = File(Platform.script.toFilePath()).parent.parent;
  final entryFile = File('${repoRoot.path}/bin/dngo.dart');
  if (!entryFile.existsSync()) {
    stderr.writeln('Error: Could not find ${entryFile.path}');
    exit(1);
  }

  final synced = syncVersions(repoRoot);
  stdout.writeln(
    'Synced versions: dngo ${synced.dngoVersion}, '
    'DartNative ${synced.dartNativeVersion}',
  );

  final pubspecVersion = _readRawPubspecVersion(repoRoot) ?? '0.1.0';
  final lockedVersions = _readLockedVersions(repoRoot, _cliHostedPackages);

  final stageDir = Directory.systemTemp.createTempSync('dngo_cli_stage_');
  try {
    _copyDirectory(
      Directory('${repoRoot.path}/bin'),
      Directory('${stageDir.path}/bin'),
    );
    _copyDirectory(
      Directory('${repoRoot.path}/lib'),
      Directory('${stageDir.path}/lib'),
    );
    _copyDirectory(
      Directory('${repoRoot.path}/pkgs/dngo_api'),
      Directory('${stageDir.path}/pkgs/dngo_api'),
    );
    _copyDirectory(
      Directory('${repoRoot.path}/pkgs/dngo_config'),
      Directory('${stageDir.path}/pkgs/dngo_config'),
    );
    _copyDirectory(
      Directory('${repoRoot.path}/third_party/tom_d4rt_ast'),
      Directory('${stageDir.path}/third_party/tom_d4rt_ast'),
    );

    final stagePubspec = File('${stageDir.path}/pubspec.yaml');
    stagePubspec.writeAsStringSync(
      _renderStagePubspec(
        version: pubspecVersion,
        lockedVersions: lockedVersions,
      ),
    );

    stdout.writeln('Resolving pure-Dart CLI dependencies...');
    await _runOrFail(
      Platform.resolvedExecutable,
      ['pub', 'get'],
      workingDirectory: stageDir.path,
    );

    final outputFile = File(options.outputPath).absolute;
    outputFile.parent.createSync(recursive: true);

    final compileArgs = <String>[
      'compile',
      if (options.aotSnapshot) 'aot-snapshot' else 'exe',
      if (options.targetOs != null) '--target-os=${options.targetOs}',
      if (options.targetArch != null) '--target-arch=${options.targetArch}',
      'bin/dngo.dart',
      '-o',
      outputFile.path,
    ];

    stdout.writeln('Compiling: dart ${compileArgs.join(' ')}');
    await _runOrFail(
      Platform.resolvedExecutable,
      compileArgs,
      workingDirectory: stageDir.path,
    );

    if (!outputFile.existsSync()) {
      stderr.writeln('Error: Expected output binary at ${outputFile.path}');
      exit(1);
    }

    final sizeMb = (outputFile.lengthSync() / (1024 * 1024)).toStringAsFixed(1);
    stdout.writeln('Built ${outputFile.path} ($sizeMb MB)');
  } finally {
    if (!options.keepStage && stageDir.existsSync()) {
      try {
        stageDir.deleteSync(recursive: true);
      } catch (_) {}
    } else if (options.keepStage) {
      stdout.writeln('Kept staging directory: ${stageDir.path}');
    }
  }
}

class _BuildOptions {
  const _BuildOptions({
    required this.outputPath,
    required this.targetOs,
    required this.targetArch,
    required this.aotSnapshot,
    required this.keepStage,
    required this.showHelp,
  });

  final String outputPath;
  final String? targetOs;
  final String? targetArch;
  final bool aotSnapshot;
  final bool keepStage;
  final bool showHelp;

  static _BuildOptions parse(List<String> args) {
    var outputPath = Platform.isWindows ? 'dist/dngo.exe' : 'dist/dngo';
    String? targetOs;
    String? targetArch;
    var aotSnapshot = false;
    var keepStage = false;
    var showHelp = false;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '-h' || arg == '--help') {
        showHelp = true;
      } else if (arg == '--aot-snapshot') {
        aotSnapshot = true;
      } else if (arg == '--keep-stage') {
        keepStage = true;
      } else if ((arg == '-o' || arg == '--output') && i + 1 < args.length) {
        outputPath = args[++i];
      } else if (arg.startsWith('--output=')) {
        outputPath = arg.substring('--output='.length);
      } else if (arg == '--target-os' && i + 1 < args.length) {
        targetOs = args[++i];
      } else if (arg.startsWith('--target-os=')) {
        targetOs = arg.substring('--target-os='.length);
      } else if (arg == '--target-arch' && i + 1 < args.length) {
        targetArch = args[++i];
      } else if (arg.startsWith('--target-arch=')) {
        targetArch = arg.substring('--target-arch='.length);
      } else {
        stderr.writeln('Unknown argument: $arg');
        _printUsage();
        exit(2);
      }
    }

    return _BuildOptions(
      outputPath: outputPath,
      targetOs: targetOs,
      targetArch: targetArch,
      aotSnapshot: aotSnapshot,
      keepStage: keepStage,
      showHelp: showHelp,
    );
  }
}

void _printUsage() {
  stdout.writeln('''
Usage: dart tool/build_cli.dart [options]

Options:
  -o, --output=<path>      Output binary/snapshot path (default: dist/dngo or dist/dngo.exe)
      --aot-snapshot       Emit an AOT snapshot (.aot) instead of a self-contained exe
      --target-os=<os>     Cross-compile target OS (linux)
      --target-arch=<arch> Cross-compile target arch (arm, arm64, riscv64, x64)
      --keep-stage         Keep the temporary staging directory after build
  -h, --help               Show this help message
''');
}

String? _readRawPubspecVersion(Directory repoRoot) {
  final file = File('${repoRoot.path}/pubspec.yaml');
  if (!file.existsSync()) return null;
  for (final line in file.readAsLinesSync()) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('version:')) continue;
    var raw = trimmed.substring('version:'.length).trim();
    if ((raw.startsWith('"') && raw.endsWith('"')) ||
        (raw.startsWith("'") && raw.endsWith("'"))) {
      raw = raw.substring(1, raw.length - 1);
    }
    return raw.isEmpty ? null : raw;
  }
  return null;
}

Map<String, String> _readLockedVersions(
  Directory repoRoot,
  List<String> packageNames,
) {
  final lockFile = File('${repoRoot.path}/pubspec.lock');
  final wanted = packageNames.toSet();
  final found = <String, String>{};
  if (!lockFile.existsSync()) return found;

  String? currentPkg;
  for (final line in lockFile.readAsLinesSync()) {
    final pkgMatch = RegExp(r'^  ([A-Za-z0-9_]+):$').firstMatch(line);
    if (pkgMatch != null) {
      final name = pkgMatch.group(1)!;
      currentPkg = wanted.contains(name) ? name : null;
      continue;
    }
    if (currentPkg != null) {
      final verMatch = RegExp(
        r'^    version:\s*"?([^"\s]+)"?',
      ).firstMatch(line);
      if (verMatch != null) {
        found[currentPkg] = verMatch.group(1)!;
        currentPkg = null;
      }
    }
  }
  return found;
}

String _renderStagePubspec({
  required String version,
  required Map<String, String> lockedVersions,
}) {
  final deps = StringBuffer();
  for (final pkg in _cliHostedPackages) {
    final constraint = lockedVersions[pkg] ?? 'any';
    deps.writeln('  $pkg: $constraint');
  }
  deps.writeln('  dngo_api:');
  deps.writeln('    path: pkgs/dngo_api');
  deps.writeln('  dngo_config:');
  deps.writeln('    path: pkgs/dngo_config');
  deps.writeln('  tom_d4rt_ast: any');

  return '''
name: dartnative_go
publish_to: none
version: $version

environment:
  sdk: ^3.10.4

workspace:
  - pkgs/dngo_api
  - pkgs/dngo_config

dependencies:
$deps
dependency_overrides:
  tom_d4rt_ast:
    path: third_party/tom_d4rt_ast
''';
}

void _copyDirectory(Directory source, Directory destination) {
  destination.createSync(recursive: true);
  for (final entity in source.listSync(followLinks: false)) {
    final name = entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    if (name == '.dart_tool' || name == 'build') continue;
    final targetPath = '${destination.path}${Platform.pathSeparator}$name';
    if (entity is Directory) {
      _copyDirectory(entity, Directory(targetPath));
    } else if (entity is File) {
      entity.copySync(targetPath);
    }
  }
}

Future<void> _runOrFail(
  String executable,
  List<String> args, {
  required String workingDirectory,
}) async {
  final process = await Process.start(
    executable,
    args,
    workingDirectory: workingDirectory,
    mode: ProcessStartMode.inheritStdio,
  );
  final exitCode = await process.exitCode;
  if (exitCode != 0) {
    stderr.writeln(
      'Command failed (exit $exitCode): $executable ${args.join(' ')}',
    );
    exit(exitCode);
  }
}
