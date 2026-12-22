/// `dngo prebuilt` — manage precompiled native dependency binaries for faster
/// `dn run` and `dn build` (modeled on Expo's precompiled modules).
///
/// Subcommands:
/// - `status`      Show the project's prebuilt fingerprint and local cache state
/// - `fingerprint` Print the deterministic fingerprint for the current lockfiles
/// - `fetch`       Download & verify prebuilt binaries from GitHub Releases
/// - `install`     Unpack and activate a local prebuilt `.tar.gz` archive
/// - `build`       Build prebuilt iOS CocoaPods XCFrameworks locally (macOS)
/// - `clean`       Remove project activation (or `--all` global cache)
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'command_line.dart';
import 'use_command.dart';

/// Default filename prefix for prebuilt iOS CocoaPods archives.
const String kIosPrebuiltArchivePrefix = 'dngo-ios-prebuilt-pods';

/// Environment variable that disables precompiled pods when set to `0` or `false`.
const String kUsePrecompiledEnv = 'DN_USE_PRECOMPILED_MODULES';

/// Runs an external process and returns its exit code.
typedef PrebuiltProcessRunner =
    Future<int> Function(
      String executable,
      List<String> args, {
      String? workingDirectory,
      Map<String, String>? environment,
    });

/// Deterministic identity for a project's locked native plugin graph.
class PrebuiltFingerprint {
  /// The DartNative SDK release recorded in `dn_plugins.lock` (e.g. `1.16.0`).
  final String dnRelease;

  /// First-party plugin versions from `dn_plugins.lock` (sorted by name).
  final Map<String, String> dnPlugins;

  /// Hosted/third-party native plugin versions from `pubspec.lock` (sorted).
  final Map<String, String> hostedNativePlugins;

  /// Full SHA-256 hex digest of the canonical input representation.
  final String sha256Hex;

  /// Short human- and filename-friendly fingerprint (`dn<release>-<12hex>`).
  final String id;

  const PrebuiltFingerprint({
    required this.dnRelease,
    required this.dnPlugins,
    required this.hostedNativePlugins,
    required this.sha256Hex,
    required this.id,
  });

  /// Canonical string hashed to produce [sha256Hex].
  String get canonicalInput => buildCanonicalPrebuiltInput(
    dnRelease: dnRelease,
    dnPlugins: dnPlugins,
    hostedNativePlugins: hostedNativePlugins,
  );
}

/// Builds the exact canonical text hashed by both Dart (`dngo prebuilt`) and
/// Ruby (`tool/prebuilt/ios_prebuilt_pods.rb`).
///
/// Kept deliberately simple (plain sorted `key=value` lines separated by `\n`)
/// so both Dart and Ruby compute byte-identical digests without external gems.
String buildCanonicalPrebuiltInput({
  required String dnRelease,
  required Map<String, String> dnPlugins,
  required Map<String, String> hostedNativePlugins,
}) {
  final buffer = StringBuffer();
  buffer.writeln('dn_release=$dnRelease');

  final dnKeys = dnPlugins.keys.toList()..sort();
  for (final key in dnKeys) {
    buffer.writeln('dn_plugin:$key=${dnPlugins[key]}');
  }

  final hostedKeys = hostedNativePlugins.keys.toList()..sort();
  for (final key in hostedKeys) {
    buffer.writeln('hosted_plugin:$key=${hostedNativePlugins[key]}');
  }

  return buffer.toString();
}

/// Computes the deterministic [PrebuiltFingerprint] from `dn_plugins.lock` and
/// `pubspec.lock` in [projectDir].
///
/// Intentionally excludes `ios/Podfile.lock` so toggling prebuilt pods on/off
/// (which changes Podfile.lock's `EXTERNAL SOURCES`) never mutates the key.
PrebuiltFingerprint computePrebuiltFingerprint(Directory projectDir) {
  final dnLockFile = File(p.join(projectDir.path, 'dn_plugins.lock'));
  final pubspecLockFile = File(p.join(projectDir.path, 'pubspec.lock'));

  var dnRelease = 'unknown';
  final dnPlugins = <String, String>{};

  if (dnLockFile.existsSync()) {
    for (final raw in dnLockFile.readAsLinesSync()) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#')) {
        final match = RegExp(
          r'Built with DartNative\s+([0-9A-Za-z._-]+?)\.?\s*$',
        ).firstMatch(line);
        if (match != null) {
          dnRelease = match.group(1)!;
        }
        continue;
      }
      final idx = line.indexOf(':');
      if (idx <= 0) continue;
      final name = line.substring(0, idx).trim();
      final version = line.substring(idx + 1).trim();
      if (name.isNotEmpty && version.isNotEmpty) {
        dnPlugins[name] = version;
      }
    }
  }

  final hostedNativePlugins = <String, String>{};
  if (pubspecLockFile.existsSync()) {
    final doc = loadYaml(pubspecLockFile.readAsStringSync());
    if (doc is YamlMap) {
      final packages = doc['packages'];
      if (packages is YamlMap) {
        for (final entry in packages.entries) {
          final name = entry.key.toString();
          final value = entry.value;
          if (value is! YamlMap) continue;
          final version = value['version']?.toString() ?? '';
          if (version.isEmpty) continue;
          final source = value['source']?.toString() ?? '';
          final desc = value['description'];
          final url = desc is YamlMap ? (desc['url']?.toString() ?? '') : '';

          // Include every dartpub.dev hosted package (community native plugins
          // like native_bottomsheet, app_links_kit, local_auth_kit,
          // quick_actions_kit) as well as any dartnative* package not already
          // listed in dn_plugins.lock.
          final isDartPubNative =
              source == 'hosted' && url.contains('dartpub.dev');
          final isDartNativeCore =
              name == 'dartnative' ||
              name == 'dartnative_ios' ||
              name == 'dartnative_android' ||
              name == 'dartnative_skia';
          if (isDartPubNative || isDartNativeCore) {
            hostedNativePlugins[name] = version;
          }
        }
      }
    }
  }

  final canonical = buildCanonicalPrebuiltInput(
    dnRelease: dnRelease,
    dnPlugins: dnPlugins,
    hostedNativePlugins: hostedNativePlugins,
  );
  final digest = sha256.convert(utf8.encode(canonical)).toString();
  final shortHash = digest.substring(0, 12);

  return PrebuiltFingerprint(
    dnRelease: dnRelease,
    dnPlugins: Map.unmodifiable(dnPlugins),
    hostedNativePlugins: Map.unmodifiable(hostedNativePlugins),
    sha256Hex: digest,
    id: 'dn$dnRelease-$shortHash',
  );
}

/// Metadata written into `manifest.json` inside a prebuilt iOS pods bundle.
class PrebuiltIosManifest {
  final String fingerprint;
  final String dnRelease;
  final String? xcodeVersion;
  final String? builtAt;
  final List<String> pods;

  const PrebuiltIosManifest({
    required this.fingerprint,
    required this.dnRelease,
    required this.pods,
    this.xcodeVersion,
    this.builtAt,
  });

  static PrebuiltIosManifest? tryRead(File file) {
    if (!file.existsSync()) return null;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! Map) return null;
      final podsRaw = decoded['pods'];
      final pods = <String>[];
      if (podsRaw is List) {
        for (final item in podsRaw) {
          if (item is String && item.isNotEmpty) {
            pods.add(item);
          } else if (item is Map && item['name'] is String) {
            pods.add(item['name'] as String);
          }
        }
      }
      return PrebuiltIosManifest(
        fingerprint: decoded['fingerprint']?.toString() ?? '',
        dnRelease: decoded['dn_release']?.toString() ?? '',
        xcodeVersion: decoded['xcode_version']?.toString(),
        builtAt: decoded['built_at']?.toString(),
        pods: pods,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Snapshot of prebuilt binary availability for a project.
class PrebuiltStatus {
  final PrebuiltFingerprint fingerprint;
  final Directory iosCacheDir;
  final PrebuiltIosManifest? iosManifest;
  final bool precompiledEnabled;
  final String? activeProjectPointer;

  const PrebuiltStatus({
    required this.fingerprint,
    required this.iosCacheDir,
    required this.iosManifest,
    required this.precompiledEnabled,
    required this.activeProjectPointer,
  });

  bool get iosReady => iosManifest != null && iosManifest!.pods.isNotEmpty;
}

/// Manages fetching, installing, building, and cleaning prebuilt binaries.
class DngoPrebuiltManager {
  final Directory cacheRoot;
  final String repo;
  final DngoHttpGet? _httpGet;
  final PrebuiltProcessRunner _runProcess;

  DngoPrebuiltManager({
    Directory? cacheRoot,
    this.repo = kDefaultDngoRepo,
    DngoHttpGet? httpGet,
    PrebuiltProcessRunner? runProcess,
  }) : cacheRoot =
           cacheRoot ??
           Directory(p.join(resolveDngoInstallDir().path, 'prebuilt')),
       _httpGet = httpGet,
       _runProcess = runProcess ?? _defaultRunProcess;

  Directory iosCacheDirFor(String fingerprintId) =>
      Directory(p.join(cacheRoot.path, 'ios', fingerprintId));

  File projectIosPointerFile(Directory projectDir) =>
      File(p.join(projectDir.path, 'ios', '.prebuilt_pods', 'active.json'));

  /// Checks whether `DN_USE_PRECOMPILED_MODULES` is enabled (defaults to true).
  static bool isPrecompiledEnabled([Map<String, String>? env]) {
    final raw = (env ?? Platform.environment)[kUsePrecompiledEnv]
        ?.trim()
        .toLowerCase();
    if (raw == null || raw.isEmpty) return true;
    return raw != '0' && raw != 'false' && raw != 'no' && raw != 'off';
  }

  /// Inspects prebuilt status for [projectDir].
  PrebuiltStatus status(
    Directory projectDir, {
    Map<String, String>? environment,
  }) {
    final fp = computePrebuiltFingerprint(projectDir);
    final iosDir = iosCacheDirFor(fp.id);
    final manifest = PrebuiltIosManifest.tryRead(
      File(p.join(iosDir.path, 'manifest.json')),
    );
    final pointerFile = projectIosPointerFile(projectDir);
    String? activePath;
    if (pointerFile.existsSync()) {
      try {
        final decoded = jsonDecode(pointerFile.readAsStringSync());
        if (decoded is Map && decoded['path'] is String) {
          activePath = decoded['path'] as String;
        }
      } catch (_) {}
    }
    return PrebuiltStatus(
      fingerprint: fp,
      iosCacheDir: iosDir,
      iosManifest: manifest,
      precompiledEnabled: isPrecompiledEnabled(environment),
      activeProjectPointer: activePath,
    );
  }

  /// Writes `<projectDir>/ios/.prebuilt_pods/active.json` so `ios/Podfile`
  /// resolves the prebuilt pods directory even when `DNGO_INSTALL_DIR` varies.
  void activateIos(
    Directory projectDir,
    Directory prebuiltDir,
    String fingerprintId,
  ) {
    final pointerFile = projectIosPointerFile(projectDir);
    pointerFile.parent.createSync(recursive: true);
    pointerFile.writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert({
        'fingerprint': fingerprintId,
        'path': prebuiltDir.absolute.path,
      }),
    );
  }

  /// Installs a local `.tar.gz` prebuilt iOS pods archive into the cache and
  /// activates it for [projectDir].
  Future<PrebuiltIosManifest> installIosArchive(
    Directory projectDir,
    File archiveFile, {
    String? expectedSha256,
  }) async {
    if (!archiveFile.existsSync()) {
      throw StateError('Archive not found: ${archiveFile.path}');
    }
    if (expectedSha256 != null && expectedSha256.trim().isNotEmpty) {
      final actual = sha256.convert(archiveFile.readAsBytesSync()).toString();
      if (actual.toLowerCase() != expectedSha256.trim().toLowerCase()) {
        throw StateError(
          'SHA-256 mismatch for ${archiveFile.path}: '
          'expected $expectedSha256, got $actual',
        );
      }
    }

    final fp = computePrebuiltFingerprint(projectDir);
    final targetDir = iosCacheDirFor(fp.id);
    final stagingDir = Directory(
      '${targetDir.path}.staging.${DateTime.now().millisecondsSinceEpoch}',
    );
    stagingDir.createSync(recursive: true);

    try {
      final code = await _runProcess('tar', [
        '-xzf',
        archiveFile.absolute.path,
        '-C',
        stagingDir.path,
      ]);
      if (code != 0) {
        throw StateError('tar failed with exit code $code');
      }

      final manifestFile = File(p.join(stagingDir.path, 'manifest.json'));
      final manifest = PrebuiltIosManifest.tryRead(manifestFile);
      if (manifest == null || manifest.pods.isEmpty) {
        throw StateError(
          'Invalid prebuilt archive: missing or empty manifest.json in '
          '${archiveFile.path}',
        );
      }

      if (targetDir.existsSync()) {
        targetDir.deleteSync(recursive: true);
      }
      targetDir.parent.createSync(recursive: true);
      stagingDir.renameSync(targetDir.path);

      activateIos(projectDir, targetDir, fp.id);
      return manifest;
    } catch (_) {
      if (stagingDir.existsSync()) {
        stagingDir.deleteSync(recursive: true);
      }
      rethrow;
    }
  }

  /// Downloads the prebuilt iOS pods archive matching [projectDir]'s
  /// fingerprint from GitHub Releases (`prebuilt-<fingerprint>`), verifies its
  /// SHA-256 checksum, unpacks it to cache, and activates it.
  Future<PrebuiltIosManifest> fetchIos(
    Directory projectDir, {
    bool force = false,
  }) async {
    final fp = computePrebuiltFingerprint(projectDir);
    final targetDir = iosCacheDirFor(fp.id);
    final existing = PrebuiltIosManifest.tryRead(
      File(p.join(targetDir.path, 'manifest.json')),
    );
    if (!force && existing != null && existing.pods.isNotEmpty) {
      activateIos(projectDir, targetDir, fp.id);
      return existing;
    }

    final tag = 'prebuilt-${fp.id}';
    final archiveName = '$kIosPrebuiltArchivePrefix-${fp.id}.tar.gz';
    final shaName = '$archiveName.sha256';

    final baseUrl = 'https://github.com/$repo/releases/download/$tag';
    final archiveUrl = Uri.parse('$baseUrl/$archiveName');
    final shaUrl = Uri.parse('$baseUrl/$shaName');

    final httpGet = _httpGet ?? _defaultHttpGet;
    final shaBytes = await httpGet(shaUrl, allowNotFound: true);
    String? expectedSha;
    if (shaBytes != null) {
      expectedSha = utf8.decode(shaBytes).trim().split(RegExp(r'\s+')).first;
    }

    final archiveBytes = await httpGet(archiveUrl, allowNotFound: true);
    if (archiveBytes == null) {
      throw StateError(
        'No prebuilt iOS pods release found at $archiveUrl.\n'
        'Build it locally on macOS with `dngo prebuilt build --platform=ios` '
        'or run the `Prebuilt iOS Pods` GitHub Actions workflow.',
      );
    }

    final tmpDir = Directory.systemTemp.createTempSync('dngo_prebuilt_fetch_');
    try {
      final tmpArchive = File(p.join(tmpDir.path, archiveName));
      tmpArchive.writeAsBytesSync(archiveBytes);
      return await installIosArchive(
        projectDir,
        tmpArchive,
        expectedSha256: expectedSha,
      );
    } finally {
      if (tmpDir.existsSync()) {
        tmpDir.deleteSync(recursive: true);
      }
    }
  }

  /// Invokes `tool/prebuilt/build_ios_prebuilt_pods.sh` to build precompiled
  /// XCFrameworks for all third-party CocoaPods in [projectDir].
  Future<int> buildIos(Directory projectDir, {String? outputDir}) async {
    if (!Platform.isMacOS) {
      stderr.writeln(
        'error: building iOS prebuilt XCFrameworks requires macOS with Xcode '
        'and CocoaPods.',
      );
      return 1;
    }
    final script = File(
      p.join(
        projectDir.path,
        'tool',
        'prebuilt',
        'build_ios_prebuilt_pods.sh',
      ),
    );
    if (!script.existsSync()) {
      stderr.writeln('error: builder script not found at ${script.path}');
      return 1;
    }
    final fp = computePrebuiltFingerprint(projectDir);
    final env = <String, String>{
      'DNGO_PREBUILT_FINGERPRINT': fp.id,
      'DNGO_DN_RELEASE': fp.dnRelease,
      if (outputDir != null && outputDir.isNotEmpty)
        'DNGO_PREBUILT_OUT_DIR': outputDir,
    };
    return _runProcess(
      'bash',
      [script.path],
      workingDirectory: projectDir.path,
      environment: env,
    );
  }

  /// Removes project activation pointer, and optionally deletes the global
  /// prebuilt cache when [all] is true.
  void clean(Directory projectDir, {bool all = false}) {
    final localDir = Directory(p.join(projectDir.path, 'ios', '.prebuilt_pods'));
    if (localDir.existsSync()) {
      localDir.deleteSync(recursive: true);
    }
    if (all && cacheRoot.existsSync()) {
      cacheRoot.deleteSync(recursive: true);
    }
  }
}

/// CLI entrypoint for `dngo prebuilt <subcommand>`.
Future<void> runPrebuiltCommand(
  DartGoCommandLine cli, {
  DngoPrebuiltManager? manager,
}) async {
  final args = cli.commandArgs;
  if (args.contains('-h') || args.contains('--help')) {
    _printPrebuiltHelp();
    return;
  }

  final sub = _subcommand(args);
  final repo =
      _flag(args, 'repo') ??
      (Platform.environment['DNGO_REPO']?.trim().isNotEmpty == true
          ? Platform.environment['DNGO_REPO']!.trim()
          : kDefaultDngoRepo);
  final mgr = manager ?? DngoPrebuiltManager(repo: repo);

  switch (sub) {
    case '' || 'status':
      final st = mgr.status(cli.projectDir);
      stdout.writeln('DartNative Go Prebuilt Native Binaries');
      stdout.writeln('  Fingerprint:    ${st.fingerprint.id}');
      stdout.writeln('  DartNative SDK: ${st.fingerprint.dnRelease}');
      stdout.writeln(
        '  Locked plugins: ${st.fingerprint.dnPlugins.length} first-party, '
        '${st.fingerprint.hostedNativePlugins.length} hosted',
      );
      stdout.writeln(
        '  Mode:           '
        '${st.precompiledEnabled ? 'enabled ($kUsePrecompiledEnv!=0)' : 'disabled ($kUsePrecompiledEnv=0)'}',
      );
      if (st.iosReady) {
        final m = st.iosManifest!;
        stdout.writeln(
          '  iOS prebuilt:   ready (${m.pods.length} pods cached at ${st.iosCacheDir.path})',
        );
        if (m.xcodeVersion != null && m.xcodeVersion!.isNotEmpty) {
          stdout.writeln('  Built with:     Xcode ${m.xcodeVersion}');
        }
      } else {
        stdout.writeln(
          '  iOS prebuilt:   not cached (run `dngo prebuilt fetch` or `dngo prebuilt build`)',
        );
      }
      stdout.writeln(
        '  Android:        plugins ship prebuilt .aar via `dn pub get` (Gradle caching enabled)',
      );
      return;

    case 'fingerprint':
      final fp = computePrebuiltFingerprint(cli.projectDir);
      stdout.writeln(fp.id);
      return;

    case 'fetch':
      final force = args.contains('--force');
      try {
        final manifest = await mgr.fetchIos(cli.projectDir, force: force);
        stdout.writeln(
          '✓ Installed ${manifest.pods.length} prebuilt iOS pods '
          '(${manifest.fingerprint})',
        );
        stdout.writeln(
          '  Next: run `dn run` or `dn build ios` (set $kUsePrecompiledEnv=0 to opt out).',
        );
      } catch (e) {
        stderr.writeln('error: $e');
        exitCode = 1;
      }
      return;

    case 'install':
      final archivePath = _positionalAfterSubcommand(args, 'install');
      if (archivePath == null || archivePath.isEmpty) {
        stderr.writeln(
          'error: missing archive path. Usage: dngo prebuilt install <archive.tar.gz>',
        );
        exitCode = 2;
        return;
      }
      try {
        final manifest = await mgr.installIosArchive(
          cli.projectDir,
          File(archivePath),
          expectedSha256: _flag(args, 'sha256'),
        );
        stdout.writeln(
          '✓ Installed ${manifest.pods.length} prebuilt iOS pods '
          '(${manifest.fingerprint})',
        );
      } catch (e) {
        stderr.writeln('error: $e');
        exitCode = 1;
      }
      return;

    case 'build':
      final outputDir = _flag(args, 'output');
      final code = await mgr.buildIos(cli.projectDir, outputDir: outputDir);
      if (code != 0) {
        exitCode = code;
      }
      return;

    case 'clean':
      final all = args.contains('--all');
      mgr.clean(cli.projectDir, all: all);
      stdout.writeln(
        all
            ? '✓ Cleared project prebuilt links and global cache (${mgr.cacheRoot.path})'
            : '✓ Cleared project prebuilt activation under ios/.prebuilt_pods',
      );
      return;

    default:
      stderr.writeln('Unknown prebuilt subcommand: $sub');
      _printPrebuiltHelp();
      exitCode = 1;
  }
}

Future<int> _defaultRunProcess(
  String executable,
  List<String> args, {
  String? workingDirectory,
  Map<String, String>? environment,
}) async {
  final process = await Process.start(
    executable,
    args,
    workingDirectory: workingDirectory,
    environment: environment,
    mode: ProcessStartMode.inheritStdio,
    runInShell: Platform.isWindows,
  );
  return process.exitCode;
}

Future<List<int>?> _defaultHttpGet(
  Uri url, {
  bool allowNotFound = false,
}) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(url);
    request.headers.set(HttpHeaders.userAgentHeader, 'dngo-prebuilt-cli');
    final token =
        Platform.environment['GH_TOKEN'] ??
        Platform.environment['GITHUB_TOKEN'];
    if (token != null && token.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    final response = await request.close();
    if (response.statusCode == HttpStatus.notFound && allowNotFound) {
      return null;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('HTTP ${response.statusCode} fetching $url');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      bytes.addAll(chunk);
    }
    return bytes;
  } finally {
    client.close(force: true);
  }
}

String _subcommand(List<String> args) {
  const valueFlags = {'--project', '--repo', '--output', '--sha256', '--platform'};
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg.startsWith('-')) {
      if (!arg.contains('=') && valueFlags.contains(arg)) i++;
      continue;
    }
    return arg;
  }
  return '';
}

String? _positionalAfterSubcommand(List<String> args, String subcommand) {
  const valueFlags = {'--project', '--repo', '--output', '--sha256', '--platform'};
  var seenSub = false;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg.startsWith('-')) {
      if (!arg.contains('=') && valueFlags.contains(arg)) i++;
      continue;
    }
    if (!seenSub && arg == subcommand) {
      seenSub = true;
      continue;
    }
    if (seenSub) return arg;
  }
  return null;
}

String? _flag(List<String> args, String name) {
  final prefix = '--$name=';
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg.startsWith(prefix)) return arg.substring(prefix.length);
    if (arg == '--$name' && i + 1 < args.length) return args[i + 1];
  }
  return null;
}

void _printPrebuiltHelp() {
  stdout.writeln('''
[DART] dngo prebuilt — manage precompiled native dependency binaries

USAGE:
  dngo prebuilt <subcommand> [options]

SUBCOMMANDS:
  status                 Show fingerprint and local prebuilt cache status (default)
  fingerprint            Print the deterministic prebuilt fingerprint
  fetch                  Download and activate prebuilt iOS pods from GitHub Releases
  install <archive>      Install and activate a local prebuilt .tar.gz archive
  build                  Build prebuilt iOS CocoaPods XCFrameworks on macOS
  clean                  Remove project prebuilt activation (pass --all for global cache)

OPTIONS:
      --project=<path>   Path to the DartNative project (default: current directory)
      --repo=<owner/org> GitHub repository hosting prebuilt releases (default: $kDefaultDngoRepo)
      --output=<dir>     Output directory for `build`
      --sha256=<hex>     Expected SHA-256 checksum for `install`
      --force            Re-download even if already cached
      --all              With `clean`, also delete the global ~/.dngo/prebuilt cache

ENVIRONMENT:
  $kUsePrecompiledEnv=0   Disable prebuilt pods and compile all CocoaPods from source
  DN_PREBUILT_IOS_DIR=<dir>      Explicit path to an unpacked prebuilt iOS pods directory
''');
}
