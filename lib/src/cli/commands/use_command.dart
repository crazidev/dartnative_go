/// `dngo use <version>` — switch the active `dngo` CLI SDK version and reuse
/// cached versions under `~/.dngo/versions/<tag>/`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import 'command_line.dart';

/// Default GitHub repository hosting unified DartNative Go releases (`v*`).
const String kDefaultDngoRepo = 'crazidev/dartnative_go';

/// Exception thrown when switching or installing a `dngo` CLI version fails.
class DngoUseException implements Exception {
  final String message;
  const DngoUseException(this.message);

  @override
  String toString() => message;
}

/// Fetches bytes from [url], returning `null` on HTTP 404 when [allowNotFound]
/// is true.
typedef DngoHttpGet =
    Future<List<int>?> Function(Uri url, {bool allowNotFound});

/// Result of activating a `dngo` CLI version.
class DngoUseResult {
  final String tag;
  final File binaryPath;
  final File activeBinaryPath;
  final bool reusedCache;

  const DngoUseResult({
    required this.tag,
    required this.binaryPath,
    required this.activeBinaryPath,
    required this.reusedCache,
  });
}

/// Normalizes a user-supplied version string to a release tag (`v*`), or
/// `'latest'`.
///
/// Examples:
/// - `1.0` -> `v1.0`
/// - `v1.0` -> `v1.0`
/// - `1.0.1` -> `v1.0.1`
/// - `v1.0.1` -> `v1.0.1`
/// - `latest` -> `latest`
String normalizeDngoVersionTag(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    throw const DngoUseException(
      'Missing version. Usage: dngo use <version> (for example: dngo use 1.0)',
    );
  }
  if (trimmed.toLowerCase() == 'latest') return 'latest';
  final withoutV = trimmed.startsWith('v') ? trimmed.substring(1) : trimmed;
  if (!RegExp(r'^\d+(\.\d+){0,2}(-[0-9A-Za-z.-]+)?$').hasMatch(withoutV)) {
    throw DngoUseException(
      "Invalid version '$trimmed'. Expected a version like 1.0, 1.0.1, v1.0-beta, or latest.",
    );
  }
  return 'v$withoutV';
}

/// Detects the release target identifier (`<os>-<arch>`) for the current host.
String detectDngoTarget({String? os, String? arch}) {
  final resolvedOs = _normalizeOs(os ?? Platform.operatingSystem);
  final resolvedArch = _normalizeArch(arch ?? _detectHostArch());
  return '$resolvedOs-$resolvedArch';
}

String _normalizeOs(String raw) {
  switch (raw.toLowerCase()) {
    case 'linux':
      return 'linux';
    case 'macos':
    case 'darwin':
      return 'macos';
    case 'windows':
      return 'windows';
    default:
      throw DngoUseException('Unsupported operating system: $raw');
  }
}

String _normalizeArch(String raw) {
  switch (raw.toLowerCase()) {
    case 'x86_64':
    case 'amd64':
    case 'x64':
      return 'x64';
    case 'aarch64':
    case 'arm64':
      return 'arm64';
    default:
      throw DngoUseException('Unsupported CPU architecture: $raw');
  }
}

String _detectHostArch() {
  if (Platform.isWindows) {
    return Platform.environment['PROCESSOR_ARCHITECTURE'] ?? 'x64';
  }
  try {
    final result = Process.runSync('uname', ['-m']);
    if (result.exitCode == 0) {
      return result.stdout.toString().trim();
    }
  } catch (_) {}
  return 'x64';
}

/// Resolves the root install directory (`DNGO_INSTALL_DIR` or `~/.dngo`).
Directory resolveDngoInstallDir({Map<String, String>? environment}) {
  final env = environment ?? Platform.environment;
  final override = env['DNGO_INSTALL_DIR'];
  if (override != null && override.trim().isNotEmpty) {
    return Directory(override.trim());
  }
  final home = Platform.isWindows
      ? (env['USERPROFILE'] ?? env['HOME'])
      : (env['HOME'] ?? env['USERPROFILE']);
  if (home == null || home.trim().isEmpty) {
    throw const DngoUseException(
      'Could not determine home directory. Set DNGO_INSTALL_DIR explicitly.',
    );
  }
  return Directory('$home${Platform.pathSeparator}.dngo');
}

/// Manages cached `dngo` CLI versions inside [installDir].
class DngoVersionManager {
  final Directory installDir;
  final String repo;
  final String? os;
  final String? arch;
  final DngoHttpGet httpGet;
  final void Function(String message) log;

  DngoVersionManager({
    required this.installDir,
    this.repo = kDefaultDngoRepo,
    this.os,
    this.arch,
    DngoHttpGet? httpGet,
    void Function(String message)? log,
  }) : httpGet = httpGet ?? _defaultHttpGet,
       log = log ?? stdout.writeln;

  String get _sep => Platform.pathSeparator;
  bool get _isWindowsTarget => _normalizeOs(os ?? Platform.operatingSystem) == 'windows';
  String get _exeName => _isWindowsTarget ? 'dngo.exe' : 'dngo';

  Directory get versionsDir => Directory('${installDir.path}${_sep}versions');
  Directory get binDir => Directory('${installDir.path}${_sep}bin');
  File get activeBinary => File('${binDir.path}$_sep$_exeName');
  File get currentFile => File('${installDir.path}${_sep}current');

  File cachedBinaryFor(String tag) =>
      File('${versionsDir.path}$_sep$tag$_sep$_exeName');

  /// Returns the currently active tag recorded in `current`, if any.
  String? readCurrentTag() {
    if (!currentFile.existsSync()) return null;
    final value = currentFile.readAsStringSync().trim();
    return value.isEmpty ? null : value;
  }

  /// Lists all valid cached release tags sorted descending by version.
  List<String> listCachedTags() {
    if (!versionsDir.existsSync()) return const [];
    final tags = <String>[];
    for (final entity in versionsDir.listSync()) {
      if (entity is! Directory) continue;
      final tag = entity.uri.pathSegments
          .where((segment) => segment.isNotEmpty)
          .last;
      final binary = cachedBinaryFor(tag);
      if (binary.existsSync() && binary.lengthSync() > 0) {
        tags.add(tag);
      }
    }
    tags.sort(_compareTagsDesc);
    return tags;
  }

  /// Switches the active CLI version to [requestedVersion], reusing the cache
  /// when available unless [force] is true.
  Future<DngoUseResult> use(
    String requestedVersion, {
    bool force = false,
  }) async {
    final normalized = normalizeDngoVersionTag(requestedVersion);
    final tag = normalized == 'latest' ? await _resolveLatestTag() : normalized;
    final cached = cachedBinaryFor(tag);

    if (!force && cached.existsSync() && cached.lengthSync() > 0) {
      log('▸ reusing cached dngo ($tag)');
      await _activate(cached, tag);
      return DngoUseResult(
        tag: tag,
        binaryPath: cached,
        activeBinaryPath: activeBinary,
        reusedCache: true,
      );
    }

    final target = detectDngoTarget(os: os, arch: arch);
    final ext = target.startsWith('windows-') ? 'zip' : 'tar.gz';
    final archiveName = 'dngo-$target.$ext';
    final baseUrl = 'https://github.com/$repo/releases/download/$tag';
    final archiveUrl = Uri.parse('$baseUrl/$archiveName');

    log('▸ downloading dngo ($target, $tag)');
    final bytes = await httpGet(archiveUrl, allowNotFound: false);
    if (bytes == null || bytes.isEmpty) {
      throw DngoUseException('Failed to download $archiveUrl');
    }

    final sumUrl = Uri.parse('$baseUrl/$archiveName.sha256');
    final sumBytes = await httpGet(sumUrl, allowNotFound: true);
    if (sumBytes != null && sumBytes.isNotEmpty) {
      final expected = utf8.decode(sumBytes).trim().split(RegExp(r'\s+')).first;
      final actual = sha256.convert(bytes).toString();
      if (expected.isNotEmpty && expected.toLowerCase() != actual.toLowerCase()) {
        throw DngoUseException(
          'Checksum mismatch for $archiveName — expected $expected, got $actual',
        );
      }
      log('  checksum verified');
    }

    final extracted = _extractBinary(bytes, isZip: ext == 'zip');
    await _storeCachedBinary(cached, extracted);
    await _activate(cached, tag);

    return DngoUseResult(
      tag: tag,
      binaryPath: cached,
      activeBinaryPath: activeBinary,
      reusedCache: false,
    );
  }

  Future<String> _resolveLatestTag() async {
    final uri = Uri.parse('https://api.github.com/repos/$repo/releases/latest');
    final bytes = await httpGet(uri, allowNotFound: false);
    if (bytes == null || bytes.isEmpty) {
      throw DngoUseException('Could not determine latest release from $repo');
    }
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const DngoUseException('Unexpected response from GitHub releases API.');
    }
    final tag = decoded['tag_name']?.toString().trim() ?? '';
    if (tag.isEmpty) {
      throw const DngoUseException('Latest release did not contain a tag_name.');
    }
    return tag;
  }

  List<int> _extractBinary(List<int> archiveBytes, {required bool isZip}) {
    final archive = isZip
        ? ZipDecoder().decodeBytes(archiveBytes)
        : TarDecoder().decodeBytes(GZipDecoder().decodeBytes(archiveBytes));

    final expectedSuffix = isZip ? 'dngo/dngo.exe' : 'dngo/dngo';
    final fallbackName = isZip ? 'dngo.exe' : 'dngo';

    for (final file in archive.files) {
      if (!file.isFile) continue;
      final normalized = file.name.replaceAll('\\', '/');
      if (normalized == expectedSuffix ||
          normalized.endsWith('/$expectedSuffix') ||
          normalized == fallbackName) {
        final content = file.content;
        if (content is List<int> && content.isNotEmpty) {
          return content;
        }
      }
    }
    throw DngoUseException(
      'Unexpected archive layout: could not find $expectedSuffix',
    );
  }

  Future<void> _storeCachedBinary(File target, List<int> bytes) async {
    target.parent.createSync(recursive: true);
    final tmp = File('${target.path}.tmp.$pid');
    try {
      await tmp.writeAsBytes(bytes, flush: true);
      await _makeExecutable(tmp);
      if (target.existsSync()) {
        target.deleteSync();
      }
      tmp.renameSync(target.path);
    } finally {
      if (tmp.existsSync()) {
        try {
          tmp.deleteSync();
        } catch (_) {}
      }
    }
  }

  Future<void> _activate(File cachedBinary, String tag) async {
    binDir.createSync(recursive: true);
    final tmp = File('${activeBinary.path}.tmp.$pid');
    try {
      await cachedBinary.copy(tmp.path);
      await _makeExecutable(tmp);
      await _replaceActiveBinary(tmp);
      currentFile.writeAsStringSync('$tag\n', flush: true);
    } finally {
      if (tmp.existsSync()) {
        try {
          tmp.deleteSync();
        } catch (_) {}
      }
    }
  }

  Future<void> _replaceActiveBinary(File staged) async {
    if (Platform.isWindows) {
      // Windows cannot unlink a running executable directly; move it aside
      // before renaming the new binary into place.
      final backup = File('${activeBinary.path}.old');
      if (backup.existsSync()) {
        try {
          backup.deleteSync();
        } catch (_) {}
      }
      if (activeBinary.existsSync()) {
        activeBinary.renameSync(backup.path);
      }
    }
    staged.renameSync(activeBinary.path);
  }

  Future<void> _makeExecutable(File file) async {
    if (_isWindowsTarget || Platform.isWindows) return;
    await Process.run('chmod', ['+x', file.path]);
    if (Platform.isMacOS) {
      await Process.run('xattr', ['-d', 'com.apple.quarantine', file.path]);
    }
  }

  static int _compareTagsDesc(String a, String b) {
    List<int> parts(String tag) {
      final clean = tag.startsWith('v') ? tag.substring(1) : tag;
      return clean
          .split('.')
          .map((p) => int.tryParse(p) ?? -1)
          .toList(growable: false);
    }

    final pa = parts(a);
    final pb = parts(b);
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return vb.compareTo(va);
    }
    return b.compareTo(a);
  }
}

Future<List<int>?> _defaultHttpGet(Uri url, {bool allowNotFound = false}) async {
  final client = HttpClient()..userAgent = 'dngo-cli';
  try {
    final request = await client.getUrl(url);
    request.headers.set(HttpHeaders.acceptHeader, 'application/octet-stream, application/vnd.github+json');
    final response = await request.close();
    if (response.statusCode == HttpStatus.notFound && allowNotFound) {
      await response.drain<void>();
      return null;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.drain<void>();
      throw DngoUseException(
        'Request failed (HTTP ${response.statusCode}): $url',
      );
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  } finally {
    client.close(force: true);
  }
}

/// CLI entrypoint for `dngo use`.
Future<void> runUseCommand(DartGoCommandLine cli) async {
  final args = cli.commandArgs;
  final listOnly = args.contains('--list') || args.contains('-l');
  final force = args.contains('--force') || args.contains('--no-cache');
  final positional = args.where((a) => !a.startsWith('-')).toList();

  final repo = Platform.environment['DNGO_REPO']?.trim().isNotEmpty == true
      ? Platform.environment['DNGO_REPO']!.trim()
      : kDefaultDngoRepo;

  try {
    final manager = DngoVersionManager(
      installDir: resolveDngoInstallDir(),
      repo: repo,
    );

    if (listOnly || positional.isEmpty) {
      final cached = manager.listCachedTags();
      final current = manager.readCurrentTag();
      if (cached.isEmpty) {
        print('No cached dngo versions in ${manager.versionsDir.path}.');
        print('Run `dngo use <version>` (for example: `dngo use 1.0`) to install one.');
        return;
      }
      print('Cached dngo versions (${manager.versionsDir.path}):');
      for (final tag in cached) {
        final marker = tag == current ? '*' : ' ';
        final suffix = tag == current ? ' (active)' : '';
        print('  $marker $tag$suffix');
      }
      return;
    }

    final result = await manager.use(positional.first, force: force);
    final source = result.reusedCache ? 'from cache' : 'downloaded and cached';
    print('✓ now using dngo ${result.tag} ($source)');
    print('  active binary: ${result.activeBinaryPath.path}');
  } on DngoUseException catch (error) {
    stderr.writeln('error: $error');
    exitCode = 1;
  }
}
