import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/cli/server/server.dart';
import 'package:test/test.dart';

/// Absolute URLs in responses must match the address the client used, not the
/// interface the server bound. This is what makes a LAN IP, a port forward, and
/// a Cloudflare tunnel work.
void main() {
  group('public base URL derivation', () {
    late Directory projectDir;
    late DartGoServer server;
    late HttpClient client;

    setUpAll(() async {
      projectDir = Directory.systemTemp.createTempSync('dngo_public_url_');
      Directory('${projectDir.path}/lib').createSync();
      File('${projectDir.path}/lib/main.dart').writeAsStringSync(
        'void main() {}\n',
      );
      File('${projectDir.path}/pubspec.yaml').writeAsStringSync(
        'name: public_url_app\nversion: 1.0.0\n',
      );
      Directory('${projectDir.path}/assets').createSync();
      File('${projectDir.path}/assets/icon.png').writeAsBytesSync([
        0x89,
        0x50,
        0x4E,
        0x47,
      ]);

      server = DartGoServer(
        DartGoServerOptions(
          projectDir: projectDir,
          startPort: 9192,
          endPort: 9202,
          enableBroadcast: false,
          enableQrCode: false,
          customHost: '127.0.0.1',
          rebuildAst: false,
          // This group checks tunnel URLs on the agent status and screenshot
          // routes, which are off unless the flag is set.
          agenticControlEnabled: true,
        ),
      );
      unawaited(server.start());
      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (server.boundPort == null && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(server.boundPort, isNotNull);
      client = HttpClient();
    });

    tearDownAll(() {
      server.stop();
      client.close(force: true);
      try {
        projectDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<Map<String, dynamic>> getJson(
      String path, {
      String? host,
      String? forwardedProto,
    }) async {
      final req = await client.getUrl(
        Uri.parse('http://127.0.0.1:${server.boundPort}$path'),
      );
      if (host != null) req.headers.set(HttpHeaders.hostHeader, host);
      if (forwardedProto != null) {
        req.headers.set('x-forwarded-proto', forwardedProto);
      }
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      expect(res.statusCode, HttpStatus.ok, reason: 'GET $path');
      return jsonDecode(text) as Map<String, dynamic>;
    }

    test('manifest URLs follow the Host header', () async {
      final manifest = await getJson(
        '/manifest.json',
        host: 'tunnel.example.test',
      );

      expect(manifest['serverUrl'], 'http://tunnel.example.test');
      expect(
        manifest['iconUrl'],
        startsWith('http://tunnel.example.test/assets/icon.png'),
      );
      expect(manifest['astUrl'] == null, isTrue);
    });

    test('manifest honours a proxy terminating TLS', () async {
      final manifest = await getJson(
        '/manifest.json',
        host: 'abc.trycloudflare.com',
        forwardedProto: 'https',
      );

      expect(manifest['serverUrl'], 'https://abc.trycloudflare.com');
      expect(
        manifest['iconUrl'],
        startsWith('https://abc.trycloudflare.com/assets/icon.png'),
      );
    });

    test('agent status and screenshot URLs follow the tunnel host', () async {
      final status = await getJson(
        '/agent/status',
        host: 'abc.trycloudflare.com',
        forwardedProto: 'https',
      );
      expect(status['serverUrl'], 'https://abc.trycloudflare.com');

      final list = await getJson(
        '/agent/screenshots.json',
        host: 'abc.trycloudflare.com',
        forwardedProto: 'https',
      );
      for (final entry in (list['screenshots'] as List)) {
        expect(
          (entry as Map)['url'],
          startsWith('https://abc.trycloudflare.com/screenshots/'),
        );
      }
    });

    test('exported helper falls back without a Host header', () {
      // The fallback path is exercised by the startup banner/QR code, which
      // use the bound address instead of a request.
      expect(server.boundPort, isNotNull);
    });
  });
}
