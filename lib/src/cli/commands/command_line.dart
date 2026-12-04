import 'dart:io';

/// Commands exposed by the `dart_go` executable.
enum DartGoCommand {
  start,
  run,
  open,
  doctor,
  version,
  dap,
  prebuild,
  prebuildInit,
  create,
  help,
  unknown,
}

/// Parsed, side-effect-free CLI configuration.
///
/// Keeping parsing separate from command execution makes the executable small,
/// testable, and safe to reuse from wrappers around `dart_go`.
class DartGoCommandLine {
  final DartGoCommand command;
  final List<String> commandArgs;
  final Directory projectDir;
  final int startPort;
  final int endPort;
  final String? host;
  final bool verbose;
  final bool devLogs;
  final bool broadcast;
  final bool qrCode;
  final bool rebuildAst;

  /// `--profile`: advertises `profile: true` in the manifest so AST-mode
  /// apps show the AST BUNDLE explorer in their DevTools sheet. Off by
  /// default — the explorer costs an on-demand AST sizing walk per open.
  final bool profile;

  /// `open`: the project address (or a whole `dartnativego://` link) to hand
  /// to the app. Null when the command was given neither `--url` nor a
  /// positional link.
  final String? deepLinkTarget;

  /// `open --name`: app name shown on the splash while the project loads.
  final String? deepLinkName;

  /// `open --device`: deliver the link with `xcrun simctl` / `adb` instead of
  /// only printing it.
  final bool deepLinkDevice;

  /// `open --qr`: also render the link as a terminal QR code.
  final bool deepLinkQr;

  /// `run --device=<id>`: explicit simulator/emulator/device id for JIT.
  final String? jitDeviceId;

  /// `run -t` / `--target=`: Dart entrypoint for the development build.
  final String? jitTarget;

  /// `run --use-application-binary=`: reuse a debug `.app`/APK (fast path).
  final String? jitUseApplicationBinary;

  /// `run --dn=<path>`: override the `dn` executable.
  final String? jitDnPath;

  /// `run --allow-physical`: allow physical devices (default: simulators only).
  final bool jitAllowPhysical;

  /// Extra args forwarded to `dn run` after the structured flags.
  final List<String> jitExtraArgs;

  const DartGoCommandLine({
    required this.command,
    required this.commandArgs,
    required this.projectDir,
    required this.startPort,
    required this.endPort,
    required this.host,
    required this.verbose,
    this.devLogs = false,
    required this.broadcast,
    required this.qrCode,
    required this.rebuildAst,
    required this.profile,
    this.deepLinkTarget,
    this.deepLinkName,
    this.deepLinkDevice = false,
    this.deepLinkQr = false,
    this.jitDeviceId,
    this.jitTarget,
    this.jitUseApplicationBinary,
    this.jitDnPath,
    this.jitAllowPhysical = false,
    this.jitExtraArgs = const [],
  });

  factory DartGoCommandLine.parse(
    List<String> args, {
    Directory? currentDir,
    Map<String, String>? environment,
  }) {
    final baseDir = currentDir ?? Directory.current;
    final env = environment ?? Platform.environment;
    if (args.isEmpty) return _start(args, baseDir, env);
    if (args.contains('-h') ||
        args.contains('--help') ||
        args.first == 'help') {
      return _help(args, baseDir);
    }

    final first = args.first;
    if (first == 'version' ||
        first == '--version' ||
        (first == '-v' && args.length == 1)) {
      return _simple(DartGoCommand.version, args, baseDir);
    }
    if (first == 'doctor') {
      return _simple(
        DartGoCommand.doctor,
        args,
        _projectDir(args.skip(1), baseDir),
      );
    }
    if (first == 'dap' || first == 'debug_adapter') {
      return _simple(DartGoCommand.dap, args.skip(1).toList(), baseDir);
    }
    if (first == 'prebuild:init') {
      return _simple(
        DartGoCommand.prebuildInit,
        args.skip(1).toList(),
        _projectDir(args.skip(1), baseDir),
      );
    }
    if (first == 'prebuild') {
      return _simple(
        DartGoCommand.prebuild,
        args.skip(1).toList(),
        _projectDir(args.skip(1), baseDir),
      );
    }
    if (first == 'create') {
      return _simple(DartGoCommand.create, args.skip(1).toList(), baseDir);
    }
    if (first == 'run') {
      return _run(args.skip(1).toList(), baseDir, env);
    }
    if (first == 'open') {
      return _open(args.skip(1).toList(), baseDir);
    }

    final startArgs = first == 'start' ? args.skip(1).toList() : args;
    if (first == 'start' || !first.startsWith('-') || _isStartFlag(first)) {
      return _start(startArgs, baseDir, env);
    }
    return _simple(DartGoCommand.unknown, args, baseDir);
  }

  static bool _isStartFlag(String arg) {
    const exact = {
      '-v',
      '--verbose',
      '--dev-logs',
      '--no-qr',
      '--no-qrcode',
      '--qr',
      '--qrcode',
      '--no-broadcast',
      '--rebuild-ast',
      '--no-rebuild-ast',
      '--profile',
      '-p',
      '--port',
      '--port-range',
      '--project',
      '--host',
    };
    if (exact.contains(arg)) return true;
    const prefixes = [
      '-p=',
      '--port=',
      '--port-range=',
      '--project=',
      '--host=',
      '--qr=',
      '--qrcode=',
    ];
    return prefixes.any(arg.startsWith);
  }

  static DartGoCommandLine _start(
    List<String> args,
    Directory baseDir,
    Map<String, String> env,
  ) {
    final (startPort, endPort) = _ports(args);
    return DartGoCommandLine(
      command: DartGoCommand.start,
      commandArgs: args,
      projectDir: _projectDir(args, baseDir),
      startPort: startPort,
      endPort: endPort,
      host: _value(args, 'host'),
      verbose: args.contains('-v') || args.contains('--verbose'),
      devLogs: args.contains('--dev-logs') || _isTruthyEnv(env['DNGO_DEV']),
      broadcast: !args.contains('--no-broadcast'),
      qrCode: _resolveQrEnabled(args, env),
      rebuildAst: !args.contains('--no-rebuild-ast'),
      profile: args.contains('--profile'),
    );
  }

  static bool _resolveQrEnabled(List<String> args, Map<String, String> env) {
    // Explicit CLI flags always win over environment defaults (last flag wins).
    bool? explicit;
    for (final arg in args) {
      if (arg == '--no-qr' || arg == '--no-qrcode') {
        explicit = false;
      } else if (arg == '--qr' || arg == '--qrcode') {
        explicit = true;
      } else if (arg.startsWith('--qr=')) {
        explicit = _isTruthyEnv(arg.substring('--qr='.length));
      } else if (arg.startsWith('--qrcode=')) {
        explicit = _isTruthyEnv(arg.substring('--qrcode='.length));
      }
    }
    if (explicit != null) return explicit;
    if (_isTruthyEnv(env['DNGO_NO_QR'])) return false;
    final qrEnv = env['DNGO_QR'];
    if (qrEnv != null && qrEnv.trim().isNotEmpty) {
      return _isTruthyEnv(qrEnv);
    }
    return true;
  }

  static DartGoCommandLine _run(
    List<String> args,
    Directory baseDir,
    Map<String, String> env,
  ) {
    // `--device` without a value means "auto-pick a simulator" (null id).
    // `--device=<id>` / `-d <id>` pin a concrete target.
    String? deviceId = _flagValueOrNull(args, 'device') ?? _flagValueOrNull(args, 'd');
    if (deviceId != null &&
        (deviceId == 'true' ||
            deviceId == 'auto' ||
            deviceId.isEmpty ||
            deviceId.startsWith('-'))) {
      deviceId = null;
    }

    final extras = <String>[];
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (_isRunStructuredFlag(arg)) {
        // Skip the value of `--flag value` pairs when present.
        if (!arg.contains('=') &&
            _runFlagsTakingValue.contains(arg) &&
            i + 1 < args.length) {
          i++;
        }
        continue;
      }
      extras.add(arg);
    }

    return DartGoCommandLine(
      command: DartGoCommand.run,
      commandArgs: args,
      projectDir: _projectDir(args, baseDir),
      startPort: 8088,
      endPort: 8098,
      host: _value(args, 'host'),
      verbose: args.contains('-v') || args.contains('--verbose'),
      broadcast: true,
      qrCode: true,
      rebuildAst: true,
      profile: false,
      jitDeviceId: deviceId,
      jitTarget:
          _flagValueOrNull(args, 'target') ?? _flagValueOrNull(args, 't'),
      jitUseApplicationBinary: _flagValueOrNull(
        args,
        'use-application-binary',
      ),
      jitDnPath: _flagValueOrNull(args, 'dn') ?? env['DN_PATH'],
      jitAllowPhysical: args.contains('--allow-physical'),
      jitExtraArgs: extras,
    );
  }

  static const _runFlagsTakingValue = {
    '--project',
    '--device',
    '-d',
    '--target',
    '-t',
    '--use-application-binary',
    '--dn',
    '--host',
  };

  static bool _isRunStructuredFlag(String arg) {
    if (_runFlagsTakingValue.contains(arg)) return true;
    const exact = {
      '--allow-physical',
      '-v',
      '--verbose',
    };
    if (exact.contains(arg)) return true;
    const prefixes = [
      '--project=',
      '--device=',
      '-d=',
      '--target=',
      '-t=',
      '--use-application-binary=',
      '--dn=',
      '--host=',
    ];
    return prefixes.any(arg.startsWith);
  }

  static DartGoCommandLine _open(List<String> args, Directory baseDir) {
    // Positional form: `dart_go open dartnativego://…` (or `open 192.168.1.9:8088`).
    String? positional;
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg.startsWith('-')) {
        // Skip the value of `--flag value` pairs.
        if (!arg.contains('=') && i + 1 < args.length) i++;
        continue;
      }
      positional = arg;
      break;
    }
    final target = _value(args, 'url') ?? positional;
    return DartGoCommandLine(
      command: DartGoCommand.open,
      commandArgs: args,
      projectDir: baseDir,
      startPort: 8088,
      endPort: 8098,
      host: null,
      verbose: false,
      broadcast: true,
      qrCode: true,
      rebuildAst: true,
      profile: false,
      deepLinkTarget: (target == null || target.trim().isEmpty) ? null : target,
      deepLinkName: _value(args, 'name'),
      deepLinkDevice: args.contains('--device'),
      deepLinkQr: args.contains('--qr'),
    );
  }

  static DartGoCommandLine _simple(
    DartGoCommand command,
    List<String> args,
    Directory projectDir,
  ) => DartGoCommandLine(
    command: command,
    commandArgs: args,
    projectDir: projectDir,
    startPort: 8088,
    endPort: 8098,
    host: null,
    verbose: false,
    broadcast: true,
    qrCode: true,
    rebuildAst: true,
    profile: false,
  );

  static DartGoCommandLine _help(List<String> args, Directory baseDir) =>
      _simple(DartGoCommand.help, args, baseDir);

  static Directory _projectDir(Iterable<String> args, Directory fallback) {
    final values = args.toList();
    final explicit = _value(values, 'project');
    if (explicit != null) return Directory(explicit);
    for (final value in values) {
      if (!value.startsWith('-')) {
        final candidate = Directory(value);
        if (candidate.existsSync()) return candidate;
      }
    }
    return fallback;
  }

  static (int, int) _ports(List<String> args) {
    var start = 8088;
    var end = 8098;
    final range = _value(args, 'port-range');
    if (range != null) {
      final parts = range.split('-');
      if (parts.length == 2) {
        start = int.tryParse(parts[0]) ?? start;
        end = int.tryParse(parts[1]) ?? end;
      }
    }
    final port = _value(args, 'port') ?? _value(args, 'p');
    final parsed = int.tryParse(port ?? '');
    if (parsed != null) {
      start = parsed;
      end = parsed + 10;
    }
    return (start, end);
  }

  static String? _value(List<String> args, String name) {
    final prefix = '--$name=';
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg.startsWith(prefix)) return arg.substring(prefix.length);
      if (name == 'p' && arg.startsWith('-p=')) return arg.substring(3);
      if (arg == '--$name' && i + 1 < args.length) return args[i + 1];
      if (name == 'p' && arg == '-p' && i + 1 < args.length) return args[i + 1];
      if (name.length == 1 && arg == '-$name' && i + 1 < args.length) {
        return args[i + 1];
      }
      if (name.length == 1 && arg.startsWith('-$name=')) {
        return arg.substring(3);
      }
    }
    return null;
  }

  /// Like [_value], but returns null when the next token is another flag
  /// (so bare `--device` means auto-pick rather than eating `--verbose`).
  static String? _flagValueOrNull(List<String> args, String name) {
    final value = _value(args, name);
    if (value == null) return null;
    if (value.startsWith('-')) return null;
    return value;
  }

  static bool _isTruthyEnv(String? value) {
    if (value == null) return false;
    final norm = value.trim().toLowerCase();
    return norm == '1' || norm == 'true' || norm == 'yes' || norm == 'on';
  }
}
