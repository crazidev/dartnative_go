/// Resolves the `dart` and `dn` executables bundled with the DartNative SDK.
///
/// When both stock Flutter and DartNative are installed on the same machine,
/// DartNative places `~/zero/bin` *after* Flutter on `PATH` so `flutter` keeps
/// resolving to stock Flutter. Invoking bare `dart` in that environment picks
/// up Flutter's Dart SDK instead of DartNative's.
///
/// Use [resolveDartNativeDart] whenever a tool or command needs the Dart SDK
/// shipped by DartNative.
library;

import 'dart:io';

/// Lookup callback returning the absolute path of [executable] on `PATH`, or
/// `null` if not found.
typedef ExecutablePathLookup = String? Function(String executable);

/// Returns the `bin` directory of the installed DartNative SDK, or `null` if
/// DartNative cannot be found.
///
/// Search order:
/// 1. `$DN_INSTALL_DIR/bin` (when `DN_INSTALL_DIR` is set and contains `dn`)
/// 2. The directory containing the `dn` executable on `PATH` (resolving symlinks)
/// 3. `$HOME/zero/bin` (or `%USERPROFILE%\zero\bin` on Windows)
Directory? resolveDartNativeBinDir({
  Map<String, String>? environment,
  bool? isWindows,
  ExecutablePathLookup? lookupOnPath,
}) {
  final env = environment ?? Platform.environment;
  final windows = isWindows ?? Platform.isWindows;
  final sep = windows ? r'\' : '/';
  final dnNames = windows ? const ['dn.bat', 'dn.exe', 'dn'] : const ['dn'];

  bool hasDnIn(Directory dir) {
    if (!dir.existsSync()) return false;
    for (final name in dnNames) {
      if (File('${dir.path}$sep$name').existsSync()) return true;
    }
    return false;
  }

  // 1. Explicit DN_INSTALL_DIR override.
  final configuredRoot = env['DN_INSTALL_DIR']?.trim();
  if (configuredRoot != null && configuredRoot.isNotEmpty) {
    final trimmed = _trimTrailingSep(configuredRoot);
    final candidate = Directory('$trimmed${sep}bin');
    if (hasDnIn(candidate)) return candidate;
  }

  // 2. `dn` executable on PATH (following symlinks to reach `<sdk>/bin`).
  final lookup = lookupOnPath ?? _defaultLookupOnPath;
  final dnPath = lookup('dn');
  if (dnPath != null && dnPath.trim().isNotEmpty) {
    final file = File(dnPath.trim());
    if (file.existsSync()) {
      File resolved = file;
      try {
        resolved = File(file.resolveSymbolicLinksSync());
      } on Object {
        // Keep the original file path if symlink resolution fails.
      }
      final parent = resolved.parent;
      if (hasDnIn(parent)) return parent;
    }
  }

  // 3. Default DartNative install directory (`~/zero/bin`).
  final home = windows
      ? (env['USERPROFILE'] ?? env['HOME'])
      : (env['HOME'] ?? env['USERPROFILE']);
  if (home != null && home.trim().isNotEmpty) {
    final trimmed = _trimTrailingSep(home.trim());
    final candidate = Directory('$trimmed${sep}zero${sep}bin');
    if (hasDnIn(candidate)) return candidate;
  }

  return null;
}

/// Returns the path to DartNative's `dart` executable, ensuring stock Flutter
/// or system `dart` on `PATH` is never chosen ahead of DartNative.
///
/// Falls back to `'dart'` (or `null` when [fallbackToPath] is `false`) only if
/// no DartNative SDK installation is found.
String? resolveDartNativeDart({
  Map<String, String>? environment,
  bool? isWindows,
  ExecutablePathLookup? lookupOnPath,
  bool fallbackToPath = true,
}) {
  final windows = isWindows ?? Platform.isWindows;
  final sep = windows ? r'\' : '/';
  final dnBin = resolveDartNativeBinDir(
    environment: environment,
    isWindows: windows,
    lookupOnPath: lookupOnPath,
  );
  if (dnBin != null) {
    final candidates = windows
        ? <String>[
            '${dnBin.path}${sep}dart.bat',
            '${dnBin.path}${sep}cache${sep}dart-sdk${sep}bin${sep}dart.exe',
            '${dnBin.path}${sep}dart',
          ]
        : <String>[
            '${dnBin.path}${sep}dart',
            '${dnBin.path}${sep}cache${sep}dart-sdk${sep}bin${sep}dart',
          ];
    for (final candidate in candidates) {
      if (File(candidate).existsSync()) return candidate;
    }
  }
  return fallbackToPath ? 'dart' : null;
}

/// Returns the path to DartNative's `dn` executable, or `'dn'` (or `null` when
/// [fallbackToPath] is `false`) if not found.
String? resolveDartNativeDn({
  Map<String, String>? environment,
  bool? isWindows,
  ExecutablePathLookup? lookupOnPath,
  bool fallbackToPath = true,
}) {
  final windows = isWindows ?? Platform.isWindows;
  final sep = windows ? r'\' : '/';
  final dnBin = resolveDartNativeBinDir(
    environment: environment,
    isWindows: windows,
    lookupOnPath: lookupOnPath,
  );
  if (dnBin != null) {
    final names = windows ? const ['dn.bat', 'dn.exe', 'dn'] : const ['dn'];
    for (final name in names) {
      final candidate = '${dnBin.path}$sep$name';
      if (File(candidate).existsSync()) return candidate;
    }
  }
  return fallbackToPath ? 'dn' : null;
}

String _trimTrailingSep(String path) {
  var value = path;
  while (value.length > 1 && (value.endsWith('/') || value.endsWith(r'\'))) {
    value = value.substring(0, value.length - 1);
  }
  return value;
}

String? _defaultLookupOnPath(String executable) {
  try {
    final cmd = Platform.isWindows ? 'where' : 'which';
    final result = Process.runSync(cmd, [executable]);
    if (result.exitCode != 0) return null;
    final lines = result.stdout
        .toString()
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty);
    return lines.isEmpty ? null : lines.first;
  } on Object {
    return null;
  }
}
