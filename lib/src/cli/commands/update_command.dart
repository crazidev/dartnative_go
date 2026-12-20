/// `dngo update` / `dart run dngo:update` — update the `dngo` CLI.
///
/// When running via `dn install dngo -g` (or `--dn`), delegates to
/// `dn install dngo -g` to update the global package from dartpub.dev.
/// When running as a standalone binary (or `--standalone`), delegates to
/// [DngoVersionManager] to fetch and activate the latest (or requested) release
/// under `~/.dngo/versions/`.
library;

import 'dart:io';

import 'command_line.dart';
import 'use_command.dart';

/// Runs an external command and returns its exit code.
typedef DngoProcessRunner =
    Future<int> Function(String executable, List<String> args);

/// Checks whether an executable is available on `PATH`.
typedef DngoExecutableLookup = bool Function(String executable);

/// CLI entrypoint for `dngo update`.
Future<void> runUpdateCommand(
  DartGoCommandLine cli, {
  DngoProcessRunner? runProcess,
  DngoExecutableLookup? hasExecutable,
  DngoVersionManager? versionManager,
  bool? runningFromDartVm,
}) async {
  final args = cli.commandArgs;
  final force = args.contains('--force') || args.contains('--no-cache');
  final forceDn = args.contains('--dn');
  final forceStandalone =
      args.contains('--standalone') || args.contains('--binary');

  if (forceDn && forceStandalone) {
    stderr.writeln('error: cannot pass both --dn and --standalone');
    exitCode = 2;
    return;
  }

  final positional = args.where((a) => !a.startsWith('-')).toList();
  final versionFlag = _value(args, 'version');
  final requestedVersion =
      versionFlag ?? (positional.isNotEmpty ? positional.first : null);

  final isDartVm = runningFromDartVm ?? _isRunningFromDartVm();
  final lookup = hasExecutable ?? _hasExecutableOnPath;
  final useDn =
      forceDn ||
      (!forceStandalone &&
          isDartVm &&
          requestedVersion == null &&
          lookup('dn'));

  if (useDn) {
    final runner = runProcess ?? _defaultRunProcess;
    final dnArgs = ['install', 'dngo', '-g'];
    print('▸ updating dngo via DartNative (`dn ${dnArgs.join(' ')}`)...');
    final code = await runner('dn', dnArgs);
    if (code != 0) {
      stderr.writeln('error: `dn ${dnArgs.join(' ')}` exited with code $code');
      exitCode = code;
    } else {
      print('✓ dngo updated');
    }
    return;
  }

  final repo = Platform.environment['DNGO_REPO']?.trim().isNotEmpty == true
      ? Platform.environment['DNGO_REPO']!.trim()
      : kDefaultDngoRepo;

  try {
    final manager =
        versionManager ??
        DngoVersionManager(
          installDir: resolveDngoInstallDir(),
          repo: repo,
        );
    final target = requestedVersion ?? 'latest';
    final result = await manager.use(target, force: force);
    final source = result.reusedCache ? 'already cached' : 'downloaded';
    print('✓ updated dngo to ${result.tag} ($source)');
    print('  active binary: ${result.activeBinaryPath.path}');
  } on DngoUseException catch (error) {
    stderr.writeln('error: $error');
    exitCode = 1;
  }
}

bool _isRunningFromDartVm() {
  final exe = Platform.resolvedExecutable.split(Platform.pathSeparator).last;
  return exe == 'dart' || exe == 'dart.exe';
}

bool _hasExecutableOnPath(String executable) {
  try {
    final cmd = Platform.isWindows ? 'where' : 'which';
    final result = Process.runSync(cmd, [executable]);
    return result.exitCode == 0;
  } catch (_) {
    return false;
  }
}

Future<int> _defaultRunProcess(String executable, List<String> args) async {
  final process = await Process.start(
    executable,
    args,
    mode: ProcessStartMode.inheritStdio,
    runInShell: Platform.isWindows,
  );
  return process.exitCode;
}

String? _value(List<String> args, String name) {
  final prefix = '--$name=';
  for (var i = 0; i < args.length; i++) {
    if (args[i].startsWith(prefix)) return args[i].substring(prefix.length);
    if (args[i] == '--$name' && i + 1 < args.length) return args[i + 1];
  }
  return null;
}
