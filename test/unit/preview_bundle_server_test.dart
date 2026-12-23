import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/cli/packaging/preview_bundle_templates.dart';
import 'package:dartnative_go/src/cli/server/preview_bundle_server.dart';
import 'package:test/test.dart';

/// Builds a minimal preview directory (no AST compile needed).
Directory _makeBundle(Directory parent) {
  final dir = Directory('${parent.path}/bundle')..createSync(recursive: true);
  Directory('${dir.path}/assets').createSync(recursive: true);
  File('${dir.path}/guest.ast').writeAsBytesSync([1, 2, 3, 4]);
  File('${dir.path}/assets/logo.png').writeAsBytesSync([9, 9, 9]);
  File('${dir.path}/assets.json').writeAsStringSync(
    jsonEncode({
      'assets': ['assets/logo.png'],
      'assetEtags': {'assets/logo.png': 'abc123'},
      'assetHashes': {'assets/logo.png': 'abc123'},
    }),
  );
  File('${dir.path}/manifest.json').writeAsStringSync(
    jsonEncode({
      'protocol': 'dart_go',
      'appName': 'Preview App',
      'astUrl': 'guest.ast',
      'iconUrl': 'assets/logo.png?v=abc123',
      'assets': ['assets/logo.png'],
      'assetHashes': {'assets/logo.png': 'abc123'},
    }),
  );
  File('${dir.path}/index.html').writeAsStringSync('<html></html>');
  return dir;
}

void main() {
  late Directory tmp;
  late Directory bundle;

  setUpAll(() {
    tmp = Directory.systemTemp.createTempSync('dngo_preview_server_');
    bundle = _makeBundle(tmp);
  });

  tearDownAll(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('PreviewBundleServer cache policy', () {
    late PreviewBundleServer server;
    late HttpClient client;
    late int port;

    setUp(() async {
      server = PreviewBundleServer(
        root: bundle,
        port: 0,
        host: '127.0.0.1',
      );
      port = await server.start();
      client = HttpClient();
    });

    tearDown(() async {
      await server.stop();
      client.close(force: true);
    });

    Future<HttpClientResponse> get(String path, {String? ifNoneMatch}) async {
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:$port$path'));
      if (ifNoneMatch != null) {
        req.headers.set(HttpHeaders.ifNoneMatchHeader, ifNoneMatch);
      }
      final res = await req.close();
      await res.drain<void>();
      return res;
    }

    Future<Map<String, dynamic>> getJson(String path) async {
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:$port$path'));
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      return jsonDecode(body) as Map<String, dynamic>;
    }

    test('the AST bundle is never cached', () async {
      final res = await get('/guest.ast');
      expect(res.statusCode, equals(HttpStatus.ok));
      expect(
        res.headers.value('cache-control'),
        contains('no-store'),
        reason: 'a cached AST would run stale code after a rebuild',
      );
      expect(res.headers.value(HttpHeaders.etagHeader), isNull);
    });

    test('the manifest is never cached', () async {
      final res = await get('/manifest.json');
      expect(res.headers.value('cache-control'), contains('no-store'));
    });

    test('assets.json is never cached', () async {
      final res = await get('/assets.json');
      expect(res.headers.value('cache-control'), contains('no-store'));
    });

    test('a versioned asset is served immutably', () async {
      final res = await get('/assets/logo.png?v=abc123');
      expect(res.statusCode, equals(HttpStatus.ok));
      expect(res.headers.value('cache-control'), contains('immutable'));
      expect(res.headers.value('cache-control'), contains('max-age=31536000'));
    });

    test('an unversioned asset revalidates with an ETag', () async {
      final res = await get('/assets/logo.png');
      expect(res.statusCode, equals(HttpStatus.ok));
      expect(res.headers.value('cache-control'), contains('no-cache'));
      final etag = res.headers.value(HttpHeaders.etagHeader);
      expect(etag, isNotNull);

      final revalidated = await get('/assets/logo.png', ifNoneMatch: etag);
      expect(revalidated.statusCode, equals(HttpStatus.notModified));
    });

    test('the landing page is never cached', () async {
      final res = await get('/');
      expect(res.headers.value('cache-control'), contains('no-store'));
    });

    test('the manifest is rebased to the request origin', () async {
      final manifest = await getJson('/manifest.json');
      expect(manifest['serverUrl'], 'http://127.0.0.1:$port');
      expect(
        manifest['iconUrl'],
        'http://127.0.0.1:$port/assets/logo.png?v=abc123',
      );
    });
  });

  group('server.mjs (Node) cache policy', () {
    test('matches the Dart server', () async {
      final node = _findNode();
      if (node == null) {
        // Node is optional — the Dart server is the reference implementation.
        return;
      }

      final dir = Directory('${tmp.path}/node-bundle')
        ..createSync(recursive: true);
      Directory('${dir.path}/assets').createSync(recursive: true);
      File('${dir.path}/guest.ast').writeAsBytesSync([1, 2, 3]);
      File('${dir.path}/assets/logo.png').writeAsBytesSync([9, 9]);
      File('${dir.path}/manifest.json').writeAsStringSync(
        jsonEncode({'protocol': 'dart_go', 'appName': 'Preview App'}),
      );
      File('${dir.path}/index.html').writeAsStringSync('<html></html>');
      File('${dir.path}/server.mjs').writeAsStringSync(kPreviewServerMjs);

      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();

      final process = await Process.start(
        node,
        ['server.mjs'],
        workingDirectory: dir.path,
        environment: {
          'PORT': '$port',
          'HOST': '127.0.0.1',
        },
      );
      final nodeOutput = StringBuffer();
      process.stdout.transform(utf8.decoder).listen(nodeOutput.write);
      process.stderr.transform(utf8.decoder).listen(nodeOutput.write);
      int? exitedCode;
      process.exitCode.then((code) => exitedCode = code);
      try {
        // Wait for the listener (up to 15s under parallel CI load).
        final client = HttpClient();
        var ready = false;
        for (var i = 0; i < 150 && !ready && exitedCode == null; i++) {
          try {
            final req = await client.getUrl(
              Uri.parse('http://127.0.0.1:$port/health'),
            );
            final res = await req.close();
            await res.drain<void>();
            ready = res.statusCode == HttpStatus.ok;
          } catch (_) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
        }
        expect(
          ready,
          isTrue,
          reason:
              'node server did not start (exit=$exitedCode): ${nodeOutput.toString()}',
        );

        Future<HttpClientResponse> get(String path) async {
          final req = await client.getUrl(
            Uri.parse('http://127.0.0.1:$port$path'),
          );
          final res = await req.close();
          await res.drain<void>();
          return res;
        }

        final ast = await get('/guest.ast');
        expect(ast.headers.value('cache-control'), contains('no-store'));

        final manifest = await get('/manifest.json');
        expect(manifest.headers.value('cache-control'), contains('no-store'));

        final versioned = await get('/assets/logo.png?v=abc123');
        expect(versioned.headers.value('cache-control'), contains('immutable'));

        final plain = await get('/assets/logo.png');
        expect(plain.headers.value('cache-control'), contains('no-cache'));

        client.close(force: true);
      } finally {
        process.kill(ProcessSignal.sigterm);
      }
    });
  });
}

/// Absolute path of a `node` binary, or null when Node is not installed.
String? _findNode() {
  final candidates = ['/usr/bin/node', '/usr/local/bin/node'];
  for (final path in candidates) {
    if (File(path).existsSync()) return path;
  }
  final which = Process.runSync('which', ['node']);
  final path = (which.stdout as String).trim();
  return path.isEmpty ? null : path;
}
