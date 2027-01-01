import 'dart:io';

import 'sync_versions.dart';

/// Stages a self-contained, publishable `dngo` CLI package (with no `path:`
/// dependencies or `dependency_overrides:`) and optionally publishes/syncs it
/// to `dartpub.dev` via `dn publish` / `dn sync`.
///
/// Usage:
///   dart run tool/publish_cli.dart --stage-only -o /tmp/dngo_pkg
///   dart run tool/publish_cli.dart --dry-run
///   dart run tool/publish_cli.dart --sync-only
///   dart run tool/publish_cli.dart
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
  final options = _PublishOptions.parse(args);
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

  final version =
      options.version ?? _readRawPubspecVersion(repoRoot) ?? '1.0.0';
  final lockedVersions = _readLockedVersions(repoRoot, _cliHostedPackages);

  final isTempStage = options.outputDir == null;
  final stageDir = isTempStage
      ? Directory.systemTemp.createTempSync('dngo_publish_stage_')
      : Directory(options.outputDir!).absolute;

  if (!isTempStage && stageDir.existsSync()) {
    stageDir.deleteSync(recursive: true);
  }
  stageDir.createSync(recursive: true);

  try {
    stageCliPackage(
      repoRoot: repoRoot,
      stageDir: stageDir,
      version: version,
      lockedVersions: lockedVersions,
    );

    stdout.writeln('Resolving dependencies in ${stageDir.path}...');
    await _runOrFail(
      Platform.resolvedExecutable,
      ['pub', 'get'],
      workingDirectory: stageDir.path,
    );

    stdout.writeln('Analyzing staged dngo package...');
    await _runOrFail(
      Platform.resolvedExecutable,
      ['analyze', '--no-fatal-warnings'],
      workingDirectory: stageDir.path,
    );

    if (options.stageOnly) {
      stdout.writeln('Staged publishable dngo package ($version) at ${stageDir.path}');
      return;
    }

    final owner = options.owner ?? _resolveGitHubOwner(repoRoot);
    final ownerArgs = owner != null ? ['--owner', owner] : const <String>[];

    if (options.syncOnly) {
      stdout.writeln('Syncing README.md & CHANGELOG.md via `dn plugin sync`...');
      await _runOrFail(
        'dn',
        ['plugin', 'sync', ...ownerArgs],
        workingDirectory: stageDir.path,
      );
      return;
    }

    if (options.dryRun) {
      stdout.writeln('Running `dn publish --dry-run`...');
      await _runOrFail(
        'dn',
        ['publish', ...ownerArgs, '--dry-run'],
        workingDirectory: stageDir.path,
      );
      return;
    }

    stdout.writeln('Publishing dngo $version to dartpub.dev via `dn publish`...');
    await _runOrFail(
      'dn',
      ['publish', ...ownerArgs, if (options.force) '--force'],
      workingDirectory: stageDir.path,
    );

    if (options.syncAfterPublish) {
      stdout.writeln('Syncing README.md & CHANGELOG.md via `dn plugin sync`...');
      await _runOrFail(
        'dn',
        ['plugin', 'sync', ...ownerArgs],
        workingDirectory: stageDir.path,
      );
    }
  } finally {
    if (isTempStage && !options.keepStage && stageDir.existsSync()) {
      try {
        stageDir.deleteSync(recursive: true);
      } catch (_) {}
    } else if (!isTempStage || options.keepStage) {
      stdout.writeln('Staged package directory: ${stageDir.path}');
    }
  }
}

/// Stages a self-contained `dngo` package into [stageDir] from [repoRoot].
void stageCliPackage({
  required Directory repoRoot,
  required Directory stageDir,
  required String version,
  required Map<String, String> lockedVersions,
}) {
  _copyDirectory(
    Directory('${repoRoot.path}/bin'),
    Directory('${stageDir.path}/bin'),
  );

  // Copy only the pure-Dart CLI libraries (exclude Flutter/DartNative UI shell).
  for (final libFile in [
    'dngo.dart',
    'host_api.dart',
    'server.dart',
  ]) {
    final src = File('${repoRoot.path}/lib/$libFile');
    if (src.existsSync()) {
      final dest = File('${stageDir.path}/lib/$libFile');
      dest.parent.createSync(recursive: true);
      src.copySync(dest.path);
    }
  }

  for (final subdir in ['cli', 'prebuild', 'server']) {
    final srcDir = Directory('${repoRoot.path}/lib/src/$subdir');
    if (srcDir.existsSync()) {
      _copyDirectory(
        srcDir,
        Directory('${stageDir.path}/lib/src/$subdir'),
      );
    }
  }

  for (final helper in [
    'src/launch/launch_image.dart',
    'src/runner/ast_bundle_codec.dart',
    'src/runner/bundle_loader.dart',
    'src/runner/icon_registry.dart',
    'src/runner/logger.dart',
    'src/client/deep_link.dart',
  ]) {
    final src = File('${repoRoot.path}/lib/$helper');
    if (src.existsSync()) {
      final dest = File('${stageDir.path}/lib/$helper');
      dest.parent.createSync(recursive: true);
      src.copySync(dest.path);
    }
  }

  // Vendor internal path/override packages so the published package has zero
  // path dependencies or dependency_overrides.
  _copyDirectory(
    Directory('${repoRoot.path}/pkgs/dngo_api/lib'),
    Directory('${stageDir.path}/lib/src/vendor/dngo_api'),
  );
  _copyDirectory(
    Directory('${repoRoot.path}/pkgs/dngo_config/lib'),
    Directory('${stageDir.path}/lib/src/vendor/dngo_config'),
  );
  _copyDirectory(
    Directory('${repoRoot.path}/third_party/tom_d4rt_ast/lib'),
    Directory('${stageDir.path}/lib/src/vendor/tom_d4rt_ast'),
  );

  // Rewrite package imports/exports in staged Dart sources.
  _rewriteImportsInDir(Directory('${stageDir.path}/bin'));
  _rewriteImportsInDir(Directory('${stageDir.path}/lib'));

  // Sync README.md, CHANGELOG.md, and LICENSE.
  for (final doc in ['README.md', 'CHANGELOG.md', 'LICENSE']) {
    final src = File('${repoRoot.path}/$doc');
    if (src.existsSync()) {
      src.copySync('${stageDir.path}/$doc');
    }
  }

  File('${stageDir.path}/pubspec.yaml').writeAsStringSync(
    _renderPublishPubspec(
      version: version,
      lockedVersions: lockedVersions,
    ),
  );
}

void _rewriteImportsInDir(Directory dir) {
  if (!dir.existsSync()) return;
  final directivePattern = RegExp(
    r'''^(\s*(?:import|export|part)\s+['"])package:(dartnative_go|dngo_api|dngo_config|tom_d4rt_ast)/''',
    multiLine: true,
  );
  for (final entity in dir.listSync(recursive: true, followLinks: false)) {
    if (entity is! File || !entity.path.endsWith('.dart')) continue;
    final original = entity.readAsStringSync();
    final updated = original.replaceAllMapped(directivePattern, (match) {
      final prefix = match.group(1)!;
      final pkg = match.group(2)!;
      switch (pkg) {
        case 'dngo':
        case 'dartnative_go':
          return '${prefix}package:dngo/';
        case 'dngo_api':
          return '${prefix}package:dngo/src/vendor/dngo_api/';
        case 'dngo_config':
          return '${prefix}package:dngo/src/vendor/dngo_config/';
        case 'tom_d4rt_ast':
          return '${prefix}package:dngo/src/vendor/tom_d4rt_ast/';
        default:
          return match.group(0)!;
      }
    });
    if (updated != original) {
      entity.writeAsStringSync(updated);
    }
  }
}

String _renderPublishPubspec({
  required String version,
  required Map<String, String> lockedVersions,
}) {
  final deps = StringBuffer();
  for (final pkg in _cliHostedPackages) {
    final locked = lockedVersions[pkg];
    final String constraint;
    if (pkg == 'archive') {
      // Root pubspec.lock pins archive 3.6.1 for dev_dependency `image`,
      // whereas tom_ast_generator on pub.dev requires archive ^4.0.9.
      // Vendored tom_d4rt_ast supports both 3.x and 4.x.
      constraint = '^4.0.9';
    } else if (locked != null && !locked.contains('-')) {
      constraint = '^$locked';
    } else {
      constraint = locked ?? 'any';
    }
    deps.writeln('  $pkg: $constraint');
  }

  return '''
name: dngo
description: DartNative Go CLI and live dev server for running and hot-reloading DartNative apps on real devices.
version: $version
repository: https://github.com/crazidev/dartnative_go
homepage: https://github.com/crazidev/dartnative_go

environment:
  sdk: ^3.10.4

executables:
  dngo: dngo

dependencies:
$deps''';
}

class _PublishOptions {
  const _PublishOptions({
    required this.outputDir,
    required this.version,
    required this.owner,
    required this.stageOnly,
    required this.dryRun,
    required this.syncOnly,
    required this.syncAfterPublish,
    required this.force,
    required this.keepStage,
    required this.showHelp,
  });

  final String? outputDir;
  final String? version;
  final String? owner;
  final bool stageOnly;
  final bool dryRun;
  final bool syncOnly;
  final bool syncAfterPublish;
  final bool force;
  final bool keepStage;
  final bool showHelp;

  static _PublishOptions parse(List<String> args) {
    String? outputDir;
    String? version;
    String? owner;
    var stageOnly = false;
    var dryRun = false;
    var syncOnly = false;
    var syncAfterPublish = false;
    var force = false;
    var keepStage = false;
    var showHelp = false;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '-h' || arg == '--help') {
        showHelp = true;
      } else if (arg == '--stage-only') {
        stageOnly = true;
      } else if (arg == '--dry-run') {
        dryRun = true;
      } else if (arg == '--sync-only') {
        syncOnly = true;
      } else if (arg == '--sync') {
        syncAfterPublish = true;
      } else if (arg == '--force' || arg == '-f') {
        force = true;
      } else if (arg == '--keep-stage') {
        keepStage = true;
      } else if ((arg == '-o' || arg == '--output') && i + 1 < args.length) {
        outputDir = args[++i];
      } else if (arg.startsWith('--output=')) {
        outputDir = arg.substring('--output='.length);
      } else if (arg == '--version' && i + 1 < args.length) {
        version = args[++i];
      } else if (arg.startsWith('--version=')) {
        version = arg.substring('--version='.length);
      } else if (arg == '--owner' && i + 1 < args.length) {
        owner = args[++i];
      } else if (arg.startsWith('--owner=')) {
        owner = arg.substring('--owner='.length);
      } else {
        stderr.writeln('Unknown argument: $arg');
        _printUsage();
        exit(2);
      }
    }

    return _PublishOptions(
      outputDir: outputDir,
      version: version,
      owner: owner,
      stageOnly: stageOnly,
      dryRun: dryRun,
      syncOnly: syncOnly,
      syncAfterPublish: syncAfterPublish,
      force: force,
      keepStage: keepStage,
      showHelp: showHelp,
    );
  }
}

String? _resolveGitHubOwner(Directory repoRoot) {
  try {
    final result = Process.runSync(
      'git',
      ['remote', 'get-url', 'origin'],
      workingDirectory: repoRoot.path,
    );
    if (result.exitCode == 0) {
      final url = result.stdout.toString().trim();
      final match = RegExp(r'github\.com[:/]([^/]+)/').firstMatch(url);
      if (match != null) return match.group(1);
    }
  } catch (_) {}
  return 'crazidev';
}

void _printUsage() {
  stdout.writeln('''
Usage: dart run tool/publish_cli.dart [options]

Options:
  -o, --output=<dir>   Output directory for the staged dngo package
      --version=<ver>  Override package version (default: root pubspec.yaml)
      --stage-only     Stage, pub get, and analyze without publishing
      --dry-run        Run `dn publish --dry-run` on the staged package
      --sync-only      Run `dn sync` to sync README.md & CHANGELOG.md only
      --sync           Run `dn sync` after `dn publish`
  -f, --force          Pass --force to `dn publish`
      --keep-stage     Keep the temporary staging directory after completion
  -h, --help           Show this help message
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
    final plus = raw.indexOf('+');
    if (plus != -1) raw = raw.substring(0, plus);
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
    runInShell: Platform.isWindows,
  );
  final exitCode = await process.exitCode;
  if (exitCode != 0) {
    stderr.writeln(
      'Command failed (exit $exitCode): $executable ${args.join(' ')}',
    );
    exit(exitCode);
  }
}
