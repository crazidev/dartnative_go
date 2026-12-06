/// Host-side screenshot capture for the dev server.
///
/// The guest app runs in the DartNative runtime, so the dev server asks the
/// DartNative SDK's `dn screenshot` command to capture the simulator/emulator
/// (or a physical device) that currently shows it. Files land in
/// `<project>/screenshots/` and are served back under `/screenshots/...`, which
/// makes them usable by a remote agent connected through a LAN IP or a
/// Cloudflare tunnel.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Runs an executable and returns its exit code/stdout/stderr.
typedef ScreenshotProcessRunner =
    Future<ProcessResult> Function(String executable, List<String> arguments);

class ScreenshotException implements Exception {
  final String message;
  final int? exitCode;
  final String? details;

  const ScreenshotException(this.message, {this.exitCode, this.details});

  @override
  String toString() => details == null ? message : '$message: $details';
}

class ScreenshotResult {
  final File file;
  final String relativePath;
  final int bytes;
  final DateTime capturedAt;

  /// Where the screenshot came from: `'client'` (captured by the connected
  /// shell app over WebSocket) or `'host'` (captured via host `dn screenshot`).
  final String source;
  final int? width;
  final int? height;

  const ScreenshotResult({
    required this.file,
    required this.relativePath,
    required this.bytes,
    required this.capturedAt,
    this.source = 'host',
    this.width,
    this.height,
  });

  Map<String, dynamic> toJson({String? url}) => {
    'source': source,
    'path': relativePath,
    'file': file.path,
    'bytes': bytes,
    'capturedAt': capturedAt.toUtc().toIso8601String(),
    'width': ?width,
    'height': ?height,
    'url': ?url,
  };
}

/// Captures device screenshots and stores them inside the project.
class ScreenshotService {
  ScreenshotService(
    this.projectDir, {
    String? dnExecutable,
    ScreenshotProcessRunner? runner,
    this.timeout = const Duration(seconds: 45),
  }) : dnExecutable = dnExecutable ?? (Platform.isWindows ? 'dn.bat' : 'dn'),
       _runner = runner ?? Process.run;

  final Directory projectDir;
  final String dnExecutable;
  final Duration timeout;
  final ScreenshotProcessRunner _runner;

  Directory get directory => Directory(p.join(projectDir.path, 'screenshots'));

  /// Relative directory name advertised to agents.
  static const String relativeDirectory = 'screenshots';

  /// Saves raw PNG [bytes] (e.g. received from a connected shell client over
  /// WebSocket) into `<project>/screenshots/` using the same safe naming
  /// rules as [capture].
  Future<ScreenshotResult> saveBytes(
    List<int> bytes, {
    String? name,
    String source = 'client',
    int? width,
    int? height,
  }) async {
    if (bytes.isEmpty) {
      throw const ScreenshotException(
        'Screenshot payload is empty',
        details: 'Client returned 0 bytes of PNG data.',
      );
    }
    final dir = await directory.create(recursive: true);
    final fileName = _fileName(name);
    final out = File(p.join(dir.path, fileName));
    await out.writeAsBytes(bytes, flush: true);
    final stat = await out.stat();
    return ScreenshotResult(
      file: out,
      relativePath: p.join(relativeDirectory, fileName).replaceAll(r'\', '/'),
      bytes: stat.size,
      capturedAt: stat.modified,
      source: source,
      width: width,
      height: height,
    );
  }

  /// Decodes a base64-encoded PNG string and saves it via [saveBytes].
  Future<ScreenshotResult> saveBase64Png(
    String pngBase64, {
    String? name,
    String source = 'client',
    int? width,
    int? height,
  }) async {
    final trimmed = pngBase64.trim();
    if (trimmed.isEmpty) {
      throw const ScreenshotException(
        'Screenshot payload is empty',
        details: 'Client returned an empty pngBase64 string.',
      );
    }
    final List<int> bytes;
    try {
      bytes = base64Decode(trimmed);
    } on FormatException catch (e) {
      throw ScreenshotException(
        'Invalid base64 PNG payload from client',
        details: e.message,
      );
    }
    return saveBytes(
      bytes,
      name: name,
      source: source,
      width: width,
      height: height,
    );
  }

  /// Captures the current device screen into `<project>/screenshots/`.
  ///
  /// [device] is a `dn` device id (needed when several devices are attached).
  /// [name] optionally names the file; unsafe characters are replaced.
  Future<ScreenshotResult> capture({String? device, String? name}) async {
    final dir = await directory.create(recursive: true);
    final fileName = _fileName(name);
    final out = File(p.join(dir.path, fileName));

    final args = <String>[
      'screenshot',
      '--type',
      'device',
      '--out',
      out.path,
      if (device != null && device.trim().isNotEmpty) ...[
        '--device-id',
        device.trim(),
      ],
    ];

    ProcessResult result;
    try {
      result = await _runner(dnExecutable, args).timeout(timeout);
    } on TimeoutException {
      throw ScreenshotException(
        'Screenshot timed out after ${timeout.inSeconds}s',
        details: 'The device did not answer `dn screenshot` in time.',
      );
    } on ProcessException catch (e) {
      throw ScreenshotException(
        'Could not run `$dnExecutable screenshot`',
        details:
            '${e.message}. Install the DartNative SDK so `dn` is on PATH, or '
            'capture from the simulator manually.',
      );
    }

    if (result.exitCode != 0) {
      throw ScreenshotException(
        'Screenshot command failed (exit ${result.exitCode})',
        exitCode: result.exitCode,
        details: _output(result),
      );
    }
    if (!out.existsSync()) {
      throw ScreenshotException(
        'Screenshot command succeeded but wrote no image',
        details: _output(result),
      );
    }
    final stat = await out.stat();
    if (stat.size == 0) {
      throw ScreenshotException('Screenshot file is empty', details: out.path);
    }
    return ScreenshotResult(
      file: out,
      relativePath: p.join(relativeDirectory, fileName).replaceAll(r'\', '/'),
      bytes: stat.size,
      capturedAt: stat.modified,
      source: 'host',
    );
  }

  /// Resolves a file inside [directory], rejecting traversal and symlinks that
  /// escape it.
  File? resolve(String name) {
    final clean = Uri.decodeComponent(name).replaceAll(r'\', '/');
    if (clean.isEmpty || clean.contains('..') || clean.contains('/')) {
      return null;
    }
    final file = File(p.join(directory.path, clean));
    if (!file.existsSync()) return null;
    try {
      final root = directory.resolveSymbolicLinksSync();
      final resolved = file.resolveSymbolicLinksSync();
      if (!p.isWithin(root, resolved)) return null;
    } catch (_) {
      return null;
    }
    return file;
  }

  /// Lists saved screenshots, newest first.
  List<Map<String, dynamic>> list({String? urlPrefix}) {
    final dir = directory;
    if (!dir.existsSync()) return const [];
    final files = <File>[];
    try {
      for (final entity in dir.listSync()) {
        if (entity is File && entity.path.toLowerCase().endsWith('.png')) {
          files.add(entity);
        }
      }
    } catch (_) {
      return const [];
    }
    files.sort(
      (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
    );
    return [
      for (final file in files)
        () {
          final name = p.basename(file.path);
          final stat = file.statSync();
          return <String, dynamic>{
            'name': name,
            'path': '$relativeDirectory/$name',
            'bytes': stat.size,
            'modifiedAt': stat.modified.toUtc().toIso8601String(),
            if (urlPrefix != null) 'url': '$urlPrefix/$relativeDirectory/$name',
          };
        }(),
    ];
  }

  static String _fileName(String? requested) {
    final raw = requested?.trim();
    if (raw != null && raw.isNotEmpty) {
      var base = p.basename(raw).replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '-');
      base = base.replaceAll(RegExp(r'^[.-]+'), '');
      if (base.isEmpty) base = 'screenshot';
      if (!base.toLowerCase().endsWith('.png')) base = '$base.png';
      return base;
    }
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    String three(int v) => v.toString().padLeft(3, '0');
    return 'screenshot-${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}-'
        '${three(now.millisecond)}.png';
  }

  static String _output(ProcessResult result) {
    final out = '${result.stdout}'.trim();
    final err = '${result.stderr}'.trim();
    if (err.isNotEmpty && out.isNotEmpty) return '$out\n$err';
    return err.isNotEmpty ? err : out;
  }
}
