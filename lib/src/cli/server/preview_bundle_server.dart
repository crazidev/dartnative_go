import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'http_support.dart';
import 'preview_logs.dart';

/// Tiny static server for a `dngo build preview` output directory.
///
/// Mirrors the emitted `server.mjs`: serves the bundle as-is and rebases
/// manifest URLs to the request origin so the same directory works on
/// localhost, a LAN IP, or a tunnel.
///
/// Cache policy is deliberately asymmetric:
///
/// * **Assets** (`assets/`, `fonts/`) are content-addressed (`?v=<hash>`), so a
///   versioned request gets `immutable` caching and an unversioned one gets
///   `no-cache` + a strong ETag for revalidation.
/// * **AST / manifests / components** are always `no-cache` and are stripped of
///   any cache tags, so a rebuild is never masked by a stale interpreter bundle.
///
/// Device logs posted to `/api/logs` are appended under `.dngo-logs/` and
/// viewed at `/logs?pin=…` (default PIN [kDefaultLogsPin]).
class PreviewBundleServer {
  final Directory root;
  final int port;
  final String? host;
  final PreviewLogsStore logs;
  HttpServer? _server;

  static const int _immutableMaxAgeSeconds = 31536000;

  PreviewBundleServer({
    required this.root,
    this.port = 4173,
    this.host,
    PreviewLogsStore? logs,
  }) : logs = logs ?? PreviewLogsStore(root: root);

  int? get boundPort => _server?.port;

  Future<int> start() async {
    final address = _bindAddress();
    _server = await HttpServer.bind(address, port);
    _server!.listen(_handle);
    return _server!.port;
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }

  InternetAddress _bindAddress() {
    final value = host?.trim();
    if (value == null || value.isEmpty || value == '0.0.0.0') {
      return InternetAddress.anyIPv4;
    }
    if (value.toLowerCase() == 'localhost') {
      return InternetAddress.loopbackIPv4;
    }
    return InternetAddress.tryParse(value) ?? InternetAddress.anyIPv4;
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final path = request.uri.path;
      if (path == '/health') {
        sendJson(request, {'status': 'ok'});
        return;
      }
      if (await handlePreviewLogsApi(request, logs)) {
        return;
      }
      if (path == '/manifest.json') {
        await _sendManifest(request);
        return;
      }
      if (path == '/' || path == '/index.html') {
        await _serveUncached(request, File(p.join(root.path, 'index.html')));
        return;
      }
      if (path == '/logs' || path == '/logs/') {
        final logsIndex = File(p.join(root.path, 'logs', 'index.html'));
        if (logsIndex.existsSync()) {
          await _serveUncached(request, logsIndex);
          return;
        }
      }

      final file = _resolveFile(path);
      if (file != null && file.existsSync()) {
        await _serveStatic(request, file, path);
        return;
      }
      sendNotFound(request, 'Not found');
    } catch (error) {
      sendText(request, HttpStatus.internalServerError, 'Error: $error');
    }
  }

  /// Serves a static file with a cache policy chosen by path and version.
  Future<void> _serveStatic(
    HttpRequest request,
    File file,
    String requestPath,
  ) async {
    final isAsset = _isCacheableAsset(requestPath);
    if (!isAsset && _isAstArtifact(requestPath)) {
      await _serveUncached(request, file);
      return;
    }
    final versioned = request.uri.queryParameters['v']?.isNotEmpty ?? false;
    await _serveFileWithPolicy(
      request,
      file,
      immutable: isAsset && versioned,
      revalidate: isAsset && !versioned,
    );
  }

  static bool _isAstArtifact(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.ast') ||
        lower.endsWith('.ast.patch') ||
        lower.endsWith('/manifest.json') ||
        lower == '/manifest.json' ||
        lower.endsWith('/assets.json') ||
        lower.endsWith('client-module-index.json');
  }

  static bool _isCacheableAsset(String path) {
    final lower = path.toLowerCase();
    return lower.startsWith('/assets/') || lower.startsWith('/fonts/');
  }

  Future<void> _serveUncached(HttpRequest request, File file) async {
    final bytes = await file.readAsBytes();
    request.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = contentTypeForFile(file.path)
      ..headers.add('Access-Control-Allow-Origin', '*')
      ..headers.set('Cache-Control', 'no-cache, no-store, must-revalidate')
      ..headers.set('Pragma', 'no-cache')
      ..headers.set('Expires', '0')
      ..headers.contentLength = bytes.length
      ..add(bytes);
    await request.response.close();
  }

  Future<void> _serveFileWithPolicy(
    HttpRequest request,
    File file, {
    required bool immutable,
    required bool revalidate,
  }) async {
    final stat = await file.stat();
    final etag = '"${stat.modified.millisecondsSinceEpoch}-${stat.size}"';
    final clientTag = request.headers
        .value(HttpHeaders.ifNoneMatchHeader)
        ?.trim();
    if (revalidate && clientTag != null && clientTag == etag) {
      request.response
        ..statusCode = HttpStatus.notModified
        ..headers.set(HttpHeaders.etagHeader, etag)
        ..headers.add('Access-Control-Allow-Origin', '*')
        ..headers.set('Cache-Control', 'no-cache');
      await request.response.close();
      return;
    }

    final bytes = await file.readAsBytes();
    request.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = contentTypeForFile(file.path)
      ..headers.add('Access-Control-Allow-Origin', '*')
      ..headers.set(HttpHeaders.etagHeader, etag)
      ..headers.set(
        'Cache-Control',
        immutable
            ? 'public, max-age=$_immutableMaxAgeSeconds, immutable'
            : 'public, no-cache',
      )
      ..headers.contentLength = bytes.length
      ..add(bytes);
    await request.response.close();
  }

  File? _resolveFile(String path) {
    var clean = Uri.decodeComponent(path);
    if (clean.contains('..')) return null;
    while (clean.startsWith('/')) {
      clean = clean.substring(1);
    }
    if (clean.isEmpty) return null;
    var file = File(p.join(root.path, clean));
    if (!file.existsSync() && clean.startsWith('server-components/')) {
      file = File(
        p.join(
          root.path,
          clean.replaceFirst('server-components/', 'server_components/'),
        ),
      );
    }
    return file;
  }

  Future<void> _sendManifest(HttpRequest request) async {
    final file = File(p.join(root.path, 'manifest.json'));
    Map<String, dynamic> manifest;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      manifest = decoded is Map<String, dynamic>
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{};
    } catch (error) {
      sendText(
        request,
        HttpStatus.internalServerError,
        'Invalid manifest.json: $error',
      );
      return;
    }

    final origin = _requestOrigin(request);
    manifest['serverUrl'] = origin;
    for (final key in const [
      'astUrl',
      'splashUrl',
      'iconUrl',
      'serverComponentsUrl',
    ]) {
      manifest[key] = _absoluteUrl(manifest[key], origin);
    }
    for (final key in const ['iconFonts', 'fonts']) {
      final list = manifest[key];
      if (list is List) {
        for (final entry in list) {
          if (entry is Map && entry['url'] != null) {
            entry['url'] = _absoluteUrl(entry['url'], origin);
          }
        }
      }
    }
    final components = manifest['serverComponents'];
    if (components is Map) {
      for (final entry in components.values) {
        if (entry is Map && entry['url'] != null) {
          entry['url'] = _absoluteUrl(entry['url'], origin);
        }
      }
    }

    // Manifests are never cached: a stale manifest would advertise an AST
    // generation or asset set the device already moved past.
    request.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.json
      ..headers.add('Access-Control-Allow-Origin', '*')
      ..headers.set('Cache-Control', 'no-cache, no-store, must-revalidate')
      ..headers.set('Pragma', 'no-cache')
      ..headers.set('Expires', '0')
      ..write(jsonEncode(manifest));
    await request.response.close();
  }

  static String _requestOrigin(HttpRequest request) {
    final proto =
        request.headers.value('x-forwarded-proto')?.split(',').first.trim() ??
        'http';
    final host =
        request.headers.value(HttpHeaders.hostHeader)?.trim() ??
        'localhost:${request.connectionInfo?.localPort ?? 0}';
    return '$proto://$host';
  }

  static Object? _absoluteUrl(Object? value, String origin) {
    if (value is! String || value.isEmpty) return value;
    final uri = Uri.tryParse(value);
    if (uri != null && uri.hasScheme) return value;
    return Uri.parse('$origin/').resolve(value).toString();
  }
}
