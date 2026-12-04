/// `dngo run` — ship a JIT development build on a simulator/emulator.
///
/// Plugins execute as real compiled Dart + FFI (no interpreter bridges).
/// DartNative attaches over the network via the VM service so hot reload
/// continues. Prefer this path on simulators; use `dngo start` (Go
/// interpreter) on physical devices.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../diagnostics/dn_device.dart';
import '../diagnostics/pubspec_validator.dart';
import 'command_line.dart';

/// Resolves the `dn` executable on PATH (or an explicit override).
Future<String?> resolveDnExecutable({
  String? explicit,
  Future<ProcessResult> Function(String executable, List<String> args)?
  runProcess,
}) async {
  if (explicit != null && explicit.trim().isNotEmpty) {
    return explicit.trim();
  }
  final runner = runProcess ?? Process.run;
  try {
    final which = Platform.isWindows ? 'where' : 'which';
    final result = await runner(which, ['dn']);
    if (result.exitCode == 0) {
      final path = result.stdout.toString().trim().split('\n').first.trim();
      if (path.isNotEmpty) return path;
    }
  } on Object {
    // Missing which/where — fall through.
  }
  return null;
}

/// Lists devices by shelling out to `dn devices` (tries `--machine` first).
Future<List<DnDevice>> listDnDevices({
  required String dnExecutable,
  Future<ProcessResult> Function(String executable, List<String> args)?
  runProcess,
}) async {
  final runner = runProcess ?? Process.run;
  ProcessResult result;
  try {
    result = await runner(dnExecutable, ['devices', '--machine']);
  } on Object {
    return const [];
  }
  if (result.exitCode == 0) {
    final parsed = parseDnDevicesOutput(result.stdout.toString());
    if (parsed.isNotEmpty) return parsed;
  }
  try {
    result = await runner(dnExecutable, ['devices']);
  } on Object {
    return const [];
  }
  if (result.exitCode != 0) return const [];
  return parseDnDevicesOutput(result.stdout.toString());
}

/// Prints the JIT-mode banner (plugins without bridges, network attach).
String formatJitLaunchBanner({
  required DnDevice device,
  required Directory projectDir,
  String? host,
  List<String> unsupportedPlugins = const [],
}) {
  final buf = StringBuffer()
    ..writeln('[JIT] Development build (native Dart JIT — no Go bridges)')
    ..writeln('  project:  ${projectDir.path}')
    ..writeln('  device:   ${device.name} (${device.id})')
    ..writeln(
      '  kind:     ${device.isSimulator ? 'simulator/emulator' : 'physical device'}',
    );
  if (host != null && host.isNotEmpty) {
    buf.writeln('  host:     $host');
  }
  buf.writeln(
    '  attach:   DartNative connects over the network (VM service) for '
    'hot reload',
  );
  if (unsupportedPlugins.isNotEmpty) {
    buf.writeln(
      '  plugins:  ${unsupportedPlugins.join(', ')} run as real FFI '
      '(no interpreter bridges)',
    );
  }
  buf.writeln(
    '  tip:      On physical devices prefer `dngo start` — the Go '
    'interpreter is faster there.',
  );
  return buf.toString();
}

/// Orchestrates `dngo run`: resolve `dn`, pick a simulator, launch JIT.
Future<int> runJitDevCommand(
  DartGoCommandLine cli, {
  Future<ProcessResult> Function(String executable, List<String> args)?
  runProcess,
  Future<Process> Function(
    String executable,
    List<String> args, {
    String? workingDirectory,
    bool runInShell,
  })?
  startProcess,
  void Function(String message)? log,
  IOSink? stdoutOverride,
  IOSink? stderrOverride,
}) async {
  final say = log ?? print;
  final err = stderrOverride ?? stderr;

  final dn = await resolveDnExecutable(
    explicit: cli.jitDnPath,
    runProcess: runProcess,
  );
  if (dn == null) {
    err.writeln(
      '[ERROR] `dn` was not found on PATH.\n'
      '  Install the DartNative SDK, then retry `dngo run`.\n'
      '  https://dartpub.dev/framework',
    );
    return 1;
  }

  final validation = PubspecValidator(cli.projectDir).validate();
  final devices = await listDnDevices(dnExecutable: dn, runProcess: runProcess);
  final device = selectJitDevice(
    devices,
    preferredId: cli.jitDeviceId,
    simulatorsOnly: !cli.jitAllowPhysical,
  );

  if (device == null) {
    if (cli.jitDeviceId != null) {
      err.writeln(
        '[ERROR] No device matched id `${cli.jitDeviceId}`.\n'
        '  Run `dn devices` and pass `--device=<id>`.',
      );
    } else if (devices.isEmpty) {
      err.writeln(
        '[ERROR] No mobile devices found.\n'
        '  Boot an iOS Simulator or Android emulator, then retry '
        '`dngo run`.\n'
        '  JIT development builds target simulators/emulators so plugins '
        'run without Go bridges.',
      );
    } else {
      err.writeln(
        '[ERROR] No simulator/emulator is available.\n'
        '  Boot one and retry, or pass `--device=<id>` / `--allow-physical`.\n'
        '  Physical devices are better served by `dngo start` (interpreter).',
      );
      err.writeln('  Seen:');
      for (final d in devices) {
        err.writeln(
          '    • ${d.name} (${d.id})'
          '${d.isSimulator ? ' [sim]' : ''}'
          '${d.isAvailable ? '' : ' [unavailable]'}',
        );
      }
    }
    return 1;
  }

  say(
    formatJitLaunchBanner(
      device: device,
      projectDir: cli.projectDir,
      host: cli.host,
      unsupportedPlugins: validation.unsupportedNativePlugins,
    ),
  );

  final args = buildDnRunArgs(
    deviceId: device.id,
    target: cli.jitTarget,
    host: cli.host,
    useApplicationBinary: cli.jitUseApplicationBinary,
    extraArgs: cli.jitExtraArgs,
  );

  say('[JIT] \$ $dn ${args.join(' ')}');
  say('');

  final starter =
      startProcess ??
      ((
        String executable,
        List<String> a, {
        String? workingDirectory,
        bool runInShell = false,
      }) => Process.start(
        executable,
        a,
        workingDirectory: workingDirectory,
        runInShell: runInShell,
        mode: ProcessStartMode.normal,
      ));

  final process = await starter(
    dn,
    args,
    workingDirectory: cli.projectDir.path,
    runInShell: false,
  );

  // Pipe child I/O so the VM service URI / hot-reload prompts stay visible.
  final out = stdoutOverride ?? stdout;
  final childOut = process.stdout.transform(utf8.decoder).listen(out.write);
  final childErr = process.stderr.transform(utf8.decoder).listen(err.write);

  // Forward Ctrl+C so `dn run` tears down cleanly.
  StreamSubscription<ProcessSignal>? sigInt;
  StreamSubscription<ProcessSignal>? sigTerm;
  try {
    sigInt = ProcessSignal.sigint.watch().listen((_) {
      process.kill(ProcessSignal.sigint);
    });
  } on Object {
    // Signals unavailable (e.g. some test hosts).
  }
  try {
    sigTerm = ProcessSignal.sigterm.watch().listen((_) {
      process.kill(ProcessSignal.sigterm);
    });
  } on Object {
    // ignore
  }

  final code = await process.exitCode;
  await childOut.cancel();
  await childErr.cancel();
  await sigInt?.cancel();
  await sigTerm?.cancel();
  return code;
}
