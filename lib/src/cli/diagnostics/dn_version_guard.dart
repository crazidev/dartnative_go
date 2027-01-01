/// Guards `dngo` CLI commands against mismatched DartNative SDK (`dn`) versions.
///
/// Before executing a CLI command, [ensureSupportedDartNativeVersion] inspects
/// the active DartNative SDK version (using local SDK metadata first so the
/// happy path takes <5ms). If the installed version differs from
/// [kDartNativeVersion], interactive sessions show an arrow-key select prompt
/// offering to switch via `dn use <required>` first.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dngo/src/cli/commands/command_line.dart';
import 'package:dngo/src/cli/diagnostics/dart_go_version.dart';
import 'package:dngo/src/cli/diagnostics/dn_dart_locator.dart';

/// User selection when the installed DartNative SDK version does not match
/// the version required by `dngo`.
enum DnVersionMismatchAction {
  /// Run `dn use <required>` and then continue running the command.
  switchToRequired,

  /// Keep the current DartNative SDK version and continue running the command.
  continueAnyway,

  /// Abort the command without making changes.
  cancel,
}

/// Outcome of [ensureSupportedDartNativeVersion].
enum DnVersionGuardOutcome {
  /// Continue executing the requested `dngo` command.
  proceed,

  /// Stop without executing the requested `dngo` command.
  abort,
}

/// Returns `true` when [command] should verify the installed DartNative SDK
/// version before running.
///
/// `help`, `unknown`, `use`, and `update` stay exempt so users can always read
/// usage or switch/update `dngo` itself.
bool shouldGuardDartNativeVersion(DartGoCommand command) {
  switch (command) {
    case DartGoCommand.help:
    case DartGoCommand.unknown:
    case DartGoCommand.use:
    case DartGoCommand.update:
      return false;
    case DartGoCommand.start:
    case DartGoCommand.open:
    case DartGoCommand.doctor:
    case DartGoCommand.version:
    case DartGoCommand.prebuild:
    case DartGoCommand.prebuildInit:
    case DartGoCommand.create:
    case DartGoCommand.build:
      return true;
  }
}

/// Detects the currently active DartNative SDK release version (e.g. `1.18.0`),
/// or `null` if DartNative is not installed or its version cannot be determined.
///
/// Checks fast local SDK metadata (`bin/internal/engine.version`,
/// `bin/cache/dartnative_release.json`, and `bin/cache/dn_release_list.json`)
/// before falling back to spawning `dn --version`.
String? detectInstalledDartNativeVersion({
  Map<String, String>? environment,
  bool? isWindows,
  ExecutablePathLookup? lookupOnPath,
  String? Function(String dnExecutable)? runDnVersion,
}) {
  final windows = isWindows ?? Platform.isWindows;
  final sep = windows ? r'\' : '/';
  final dnBinDir = resolveDartNativeBinDir(
    environment: environment,
    isWindows: windows,
    lookupOnPath: lookupOnPath,
  );
  if (dnBinDir == null) return null;

  final dnRoot = dnBinDir.parent;
  final installedPin = _readTrimmedFile(
    File('${dnRoot.path}${sep}bin${sep}internal${sep}engine.version'),
  );

  // 1. Check `bin/cache/dartnative_release.json` (written by `dn use`).
  final stateFile = File(
    '${dnRoot.path}${sep}bin${sep}cache${sep}dartnative_release.json',
  );
  final fromState = _readReleaseFromStateFile(
    stateFile,
    expectedPin: installedPin,
  );
  if (fromState != null) return fromState;

  // 2. Map `engine.version` pin via cached `bin/cache/dn_release_list.json`.
  if (installedPin != null && installedPin.isNotEmpty) {
    final listFile = File(
      '${dnRoot.path}${sep}bin${sep}cache${sep}dn_release_list.json',
    );
    final fromCatalog = _lookupReleaseByPin(listFile, installedPin);
    if (fromCatalog != null) return fromCatalog;
  }

  // 3. Fallback: invoke `dn --version`.
  final dnExe = resolveDartNativeDn(
    environment: environment,
    isWindows: windows,
    lookupOnPath: lookupOnPath,
    fallbackToPath: false,
  );
  if (dnExe == null) return null;

  final output = (runDnVersion ?? _defaultRunDnVersion)(dnExe);
  if (output == null) return null;
  return parseDartNativeVersionOutput(output);
}

/// Extracts the release string (e.g. `1.18.0`) from `dn --version` output.
String? parseDartNativeVersionOutput(String output) {
  final match = RegExp(
    r'DartNative\s+([0-9][0-9A-Za-z._-]*)',
  ).firstMatch(output);
  return match?.group(1);
}

/// Verifies that the installed DartNative SDK matches [requiredVersion].
///
/// When mismatched:
/// - In interactive terminals, shows an arrow-key select prompt asking the user
///   whether to switch to [requiredVersion] first (`dn use <requiredVersion>`),
///   continue anyway, or cancel.
/// - In non-interactive environments, prints a concise warning to [err] and
///   returns [DnVersionGuardOutcome.proceed] so automated scripts never hang.
Future<DnVersionGuardOutcome> ensureSupportedDartNativeVersion({
  required DartGoCommand command,
  String requiredVersion = kDartNativeVersion,
  String cliVersion = kDartGoVersion,
  Map<String, String>? environment,
  bool? isInteractive,
  String? Function()? detectInstalledVersion,
  String? Function()? resolveDnExecutable,
  DnVersionMismatchAction Function({
    required String installedVersion,
    required String requiredVersion,
    required String cliVersion,
  })?
  promptMismatch,
  Future<int> Function(String dnExecutable, String targetVersion)?
  runDnUseSwitch,
  StringSink? out,
  StringSink? err,
}) async {
  if (!shouldGuardDartNativeVersion(command)) {
    return DnVersionGuardOutcome.proceed;
  }

  final env = environment ?? Platform.environment;
  if (_isTruthy(env['DNGO_SKIP_DN_CHECK'])) {
    return DnVersionGuardOutcome.proceed;
  }

  final installed =
      (detectInstalledVersion ??
          () => detectInstalledDartNativeVersion(environment: env))();
  if (installed == null || installed.isEmpty || installed == requiredVersion) {
    return DnVersionGuardOutcome.proceed;
  }

  final stdoutSink = out ?? stdout;
  final stderrSink = err ?? stderr;
  final interactive = isInteractive ?? _defaultIsInteractive();

  if (!interactive) {
    stderrSink.writeln(
      '! DartNative $installed is installed, but dngo v$cliVersion requires $requiredVersion (run: dn use $requiredVersion)',
    );
    return DnVersionGuardOutcome.proceed;
  }

  final action = (promptMismatch ?? _interactiveMismatchPrompt)(
    installedVersion: installed,
    requiredVersion: requiredVersion,
    cliVersion: cliVersion,
  );

  switch (action) {
    case DnVersionMismatchAction.switchToRequired:
      final dnExe =
          (resolveDnExecutable ??
              () => resolveDartNativeDn(environment: env))() ??
          'dn';
      stdoutSink.writeln('▸ Switching DartNative SDK to $requiredVersion...');
      final exitCode = await (runDnUseSwitch ?? _defaultRunDnUse)(
        dnExe,
        requiredVersion,
      );
      if (exitCode == 0) {
        stdoutSink.writeln('✓ DartNative SDK switched to $requiredVersion\n');
        return DnVersionGuardOutcome.proceed;
      }
      stderrSink.writeln(
        '! Failed to switch DartNative SDK to $requiredVersion (run: dn use $requiredVersion)',
      );
      return DnVersionGuardOutcome.abort;

    case DnVersionMismatchAction.continueAnyway:
      stdoutSink.writeln('▸ Continuing with DartNative SDK $installed\n');
      return DnVersionGuardOutcome.proceed;

    case DnVersionMismatchAction.cancel:
      stdoutSink.writeln(
        '▸ Cancelled. Switch anytime with: dn use $requiredVersion',
      );
      return DnVersionGuardOutcome.abort;
  }
}

/// Renders an in-place interactive arrow-key select menu on the terminal.
int selectTerminalOption({
  required String header,
  required List<String> options,
  int initialIndex = 0,
}) {
  if (options.isEmpty) return 0;
  var cursor = initialIndex.clamp(0, options.length - 1);

  void render() {
    for (var i = 0; i < options.length; i++) {
      if (i == cursor) {
        stdout.writeln('\x1B[2K\r  \x1B[1;36m❯ ${options[i]}\x1B[0m');
      } else {
        stdout.writeln('\x1B[2K\r    \x1B[2m${options[i]}\x1B[0m');
      }
    }
  }

  stdin.lineMode = false;
  stdin.echoMode = false;
  stdout.write('\x1B[?25l');
  try {
    stdout.writeln('\x1B[1;33m!\x1B[0m $header \x1B[2m(↑/↓, Enter)\x1B[0m');
    render();

    while (true) {
      final byte = stdin.readByteSync();
      if (byte == -1 || byte == 10 || byte == 13) {
        break;
      }
      // Ctrl-C -> return last option (Cancel) when available.
      if (byte == 3) {
        cursor = options.length - 1;
        stdout.write('\x1B[${options.length}A');
        render();
        break;
      }
      // Number hotkeys 1..9
      if (byte >= 49 && byte < 49 + options.length) {
        cursor = byte - 49;
        stdout.write('\x1B[${options.length}A');
        render();
        break;
      }
      // Vim k / K (up)
      if ((byte == 107 || byte == 75) && cursor > 0) {
        cursor--;
        stdout.write('\x1B[${options.length}A');
        render();
        continue;
      }
      // Vim j / J (down)
      if ((byte == 106 || byte == 74) && cursor < options.length - 1) {
        cursor++;
        stdout.write('\x1B[${options.length}A');
        render();
        continue;
      }
      // ESC sequence for arrow keys (ESC [ A/B or ESC O A/B)
      if (byte == 27) {
        final next = stdin.readByteSync();
        if (next == 91 || next == 79) {
          final dir = stdin.readByteSync();
          if (dir == 65 && cursor > 0) {
            cursor--;
            stdout.write('\x1B[${options.length}A');
            render();
          } else if (dir == 66 && cursor < options.length - 1) {
            cursor++;
            stdout.write('\x1B[${options.length}A');
            render();
          }
        }
      }
    }
  } finally {
    stdout.write('\x1B[?25h');
    stdin.lineMode = true;
    stdin.echoMode = true;
  }

  return cursor;
}

DnVersionMismatchAction _interactiveMismatchPrompt({
  required String installedVersion,
  required String requiredVersion,
  required String cliVersion,
}) {
  final choice = selectTerminalOption(
    header:
        'DartNative $installedVersion is installed, but dngo v$cliVersion requires $requiredVersion',
    options: [
      'Switch to DartNative $requiredVersion (recommended)',
      'Continue anyway with $installedVersion',
      'Cancel',
    ],
  );
  return switch (choice) {
    0 => DnVersionMismatchAction.switchToRequired,
    1 => DnVersionMismatchAction.continueAnyway,
    _ => DnVersionMismatchAction.cancel,
  };
}

bool _defaultIsInteractive() {
  try {
    return stdin.hasTerminal;
  } on Object {
    return false;
  }
}

Future<int> _defaultRunDnUse(String dnExecutable, String targetVersion) async {
  final result = await Process.run(dnExecutable, ['use', targetVersion]);
  if (result.exitCode != 0) {
    final errOut = '${result.stdout}${result.stderr}'.trim();
    if (errOut.isNotEmpty) {
      stderr.writeln(errOut);
    }
  }
  return result.exitCode;
}

String? _defaultRunDnVersion(String dnExecutable) {
  try {
    final result = Process.runSync(dnExecutable, ['--version']);
    if (result.exitCode != 0) return null;
    return result.stdout.toString();
  } on Object {
    return null;
  }
}

String? _readTrimmedFile(File file) {
  if (!file.existsSync()) return null;
  try {
    final text = file.readAsStringSync().trim();
    return text.isEmpty ? null : text;
  } on Object {
    return null;
  }
}

String? _readReleaseFromStateFile(File file, {String? expectedPin}) {
  if (!file.existsSync()) return null;
  try {
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is! Map<String, Object?>) return null;
    final current = decoded['current'];
    if (current is! Map<String, Object?>) return null;
    final release = current['release'];
    final pin = current['pin'];
    if (release is! String || release.trim().isEmpty) return null;
    if (expectedPin != null &&
        expectedPin.isNotEmpty &&
        pin is String &&
        pin.trim().isNotEmpty &&
        pin.trim() != expectedPin) {
      return null;
    }
    return release.trim();
  } on Object {
    return null;
  }
}

String? _lookupReleaseByPin(File catalogFile, String pin) {
  if (!catalogFile.existsSync()) return null;
  try {
    final decoded = jsonDecode(catalogFile.readAsStringSync());
    if (decoded is! Map<String, Object?>) return null;
    final releases = decoded['releases'];
    if (releases is! List<Object?>) return null;
    for (final entry in releases) {
      if (entry is! Map<String, Object?>) continue;
      if (entry['pin'] == pin && entry['release'] is String) {
        final release = (entry['release'] as String).trim();
        if (release.isNotEmpty) return release;
      }
    }
  } on Object {
    return null;
  }
  return null;
}

bool _isTruthy(String? value) {
  if (value == null) return false;
  switch (value.trim().toLowerCase()) {
    case '1':
    case 'true':
    case 'yes':
      return true;
    default:
      return false;
  }
}
