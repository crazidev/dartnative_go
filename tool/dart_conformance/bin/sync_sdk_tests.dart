import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

/// Fetches the pinned `dart-lang/sdk` `tests/language`, `tests/hot_reload`,
/// and helper packages into `tool/dart_conformance/.sdk_cache/` via a shallow
/// git sparse-checkout so git history stays lean while remaining 100%
/// reproducible.
Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption(
      'pin',
      help: 'Path to sdk_pin.json.',
      defaultsTo: 'sdk_pin.json',
    )
    ..addOption(
      'cache-dir',
      help: 'Directory for the sparse checkout.',
      defaultsTo: '.sdk_cache',
    )
    ..addFlag(
      'update',
      negatable: false,
      help: 'Fetch latest HEAD of the pinned ref and update sdk_pin.json.',
    )
    ..addFlag(
      'force',
      negatable: false,
      help: 'Delete any existing cache and perform a clean checkout.',
    )
    ..addFlag(
      'status',
      negatable: false,
      help: 'Print current cache status without modifying anything.',
    )
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show usage.');

  final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on FormatException catch (e) {
    stderr.writeln('Error: ${e.message}\n');
    stderr.writeln(parser.usage);
    exitCode = 2;
    return;
  }

  if (args.flag('help')) {
    stdout.writeln(
      'Usage: dart run bin/sync_sdk_tests.dart [options]\n\n${parser.usage}',
    );
    return;
  }

  final pinFile = File(p.normalize(args.option('pin')!));
  if (!pinFile.existsSync()) {
    stderr.writeln('Pin file not found: ${pinFile.path}');
    exitCode = 1;
    return;
  }

  final pin = jsonDecode(pinFile.readAsStringSync()) as Map<String, dynamic>;
  final repo = pin['repo'] as String;
  final ref = pin['ref'] as String? ?? 'main';
  var commit = pin['commit'] as String;
  final sparsePaths = (pin['sparsePaths'] as List<dynamic>).cast<String>();

  final cacheDir = Directory(p.normalize(args.option('cache-dir')!));

  if (args.flag('status')) {
    await _printStatus(cacheDir, commit, sparsePaths);
    return;
  }

  if (args.flag('update')) {
    stdout.writeln('Resolving latest commit for $repo ($ref)...');
    final lsRemote = await _runGit(['ls-remote', repo, 'refs/heads/$ref']);
    final resolved = lsRemote.trim().split(RegExp(r'\s+')).first;
    if (resolved.length != 40) {
      stderr.writeln('Failed to resolve commit SHA from ls-remote: $lsRemote');
      exitCode = 1;
      return;
    }
    commit = resolved;
    pin['commit'] = commit;
    pin['date'] = DateTime.now().toUtc().toIso8601String();
    pinFile.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(pin)}\n',
    );
    stdout.writeln('Updated ${pinFile.path} to commit $commit.');
  }

  if (args.flag('force') && cacheDir.existsSync()) {
    stdout.writeln('Removing existing cache at ${cacheDir.path}...');
    cacheDir.deleteSync(recursive: true);
  }

  // Fast path: already synced to exact pinned commit with all paths present.
  if (await _isSynced(cacheDir, commit, sparsePaths)) {
    stdout.writeln(
      'SDK test cache is already synced at ${commit.substring(0, 12)} '
      '(${cacheDir.path}).',
    );
    await _printSummary(cacheDir);
    return;
  }

  final gitDir = Directory(p.join(cacheDir.path, '.git'));
  if (!gitDir.existsSync()) {
    if (cacheDir.existsSync()) {
      cacheDir.deleteSync(recursive: true);
    }
    stdout.writeln('Initializing sparse checkout of $repo in ${cacheDir.path}...');
    await _runGit([
      'clone',
      '--filter=blob:none',
      '--no-checkout',
      '--depth=1',
      '--sparse',
      repo,
      cacheDir.path,
    ]);
  }

  stdout.writeln('Configuring sparse paths: ${sparsePaths.join(', ')}');
  await _runGit(
    ['sparse-checkout', 'set', '--cone', ...sparsePaths],
    cwd: cacheDir.path,
  );

  stdout.writeln('Fetching commit $commit...');
  await _runGit(
    ['fetch', '--depth=1', 'origin', commit],
    cwd: cacheDir.path,
  );

  stdout.writeln('Checking out $commit...');
  await _runGit(['checkout', '--force', commit], cwd: cacheDir.path);

  stdout.writeln('Done! Synced dart-lang/sdk @ ${commit.substring(0, 12)}.');
  await _printSummary(cacheDir);
}

Future<bool> _isSynced(
  Directory cacheDir,
  String expectedCommit,
  List<String> sparsePaths,
) async {
  if (!Directory(p.join(cacheDir.path, '.git')).existsSync()) return false;
  try {
    final head = (await _runGit(
      ['rev-parse', 'HEAD'],
      cwd: cacheDir.path,
    )).trim();
    if (head != expectedCommit) return false;
    for (final rel in sparsePaths) {
      if (!Directory(p.join(cacheDir.path, rel)).existsSync()) return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}

Future<void> _printStatus(
  Directory cacheDir,
  String expectedCommit,
  List<String> sparsePaths,
) async {
  final synced = await _isSynced(cacheDir, expectedCommit, sparsePaths);
  stdout.writeln('Pinned commit : $expectedCommit');
  stdout.writeln('Cache dir     : ${cacheDir.path}');
  stdout.writeln('Synced        : $synced');
  if (synced) {
    await _printSummary(cacheDir);
  }
}

Future<void> _printSummary(Directory cacheDir) async {
  final langDir = Directory(p.join(cacheDir.path, 'tests', 'language'));
  final reloadDir = Directory(p.join(cacheDir.path, 'tests', 'hot_reload'));
  var langTests = 0;
  if (langDir.existsSync()) {
    for (final f in langDir.listSync(recursive: true)) {
      if (f is File && f.path.endsWith('_test.dart')) langTests++;
    }
  }
  var reloadDirs = 0;
  if (reloadDir.existsSync()) {
    for (final d in reloadDir.listSync()) {
      if (d is Directory) reloadDirs++;
    }
  }
  stdout.writeln(
    'Tests ready   : $langTests language *_test.dart files, '
    '$reloadDirs hot_reload test directories',
  );
}

Future<String> _runGit(List<String> args, {String? cwd}) async {
  final result = await Process.run('git', args, workingDirectory: cwd);
  if (result.exitCode != 0) {
    throw ProcessException(
      'git',
      args,
      '${result.stdout}\n${result.stderr}'.trim(),
      result.exitCode,
    );
  }
  return result.stdout as String;
}
