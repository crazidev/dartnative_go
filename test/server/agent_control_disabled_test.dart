import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/cli/server/server.dart';
import 'package:test/test.dart';

/// The product default leaves agentic remote control off. Keep-alive and
/// shake-to-show DevTools are not HTTP routes, so they are unaffected.
void main() {
  group('dev server agent control disabled by default', () {
    late Directory projectDir;
    late DartGoServer server;
    late HttpClient client;
    late String baseUrl;

    setUpAll(() async {
      projectDir = Directory.systemTemp.createTempSync('dngo_agent_off_');
      Directory('${projectDir.path}/lib').createSync();
      File(
        '${projectDir.path}/lib/main.dart',
      ).writeAsStringSync('void main() {}\n');
      File('${projectDir.path}/pubspec.yaml').writeAsStringSync(
        'name: agent_off_app\nversion: 1.0.0\n',
      );
      server = DartGoServer(
        DartGoServerOptions(
          projectDir: projectDir,
          startPort: 9280,
          endPort: 9290,
          enableBroadcast: false,
          enableQrCode: false,
          customHost: '127.0.0.1',
          rebuildAst: false,
        ),
      );
      unawaited(server.start());
      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (server.boundPort == null && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(server.boundPort, isNotNull);
      baseUrl = 'http://127.0.0.1:${server.boundPort}';
      client = HttpClient();
    });

    tearDownAll(() {
      server.stop();
      client.close(force: true);
      try {
        projectDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    Future<(int, Map<String, dynamic>)> request(
      String method,
      String path,
    ) async {
      final req = await client.openUrl(method, Uri.parse('$baseUrl$path'));
      if (method == 'POST') {
        req.headers.contentType = ContentType.json;
        req.write('{}');
      }
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      final json = text.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(text) as Map<String, dynamic>;
      return (res.statusCode, json);
    }

    test('health stays available', () async {
      final (status, json) = await request('GET', '/health');
      expect(status, HttpStatus.ok);
      expect(json['status'], isNotNull);
    });

    for (final path in const [
      '/agent/status',
      '/agent/working',
      '/agent/done',
      '/reload',
      '/restart',
      '/screenshot',
      '/logs',
      '/notify',
      '/screenshots.json',
    ]) {
      test('$path is refused while the flag is off', () async {
        final method =
            path == '/agent/status' ||
                path == '/logs' ||
                path == '/screenshots.json'
            ? 'GET'
            : 'POST';
        final (status, json) = await request(method, path);
        expect(status, HttpStatus.forbidden);
        expect(json['ok'], isFalse);
        expect(json['error'], 'agentic_control_disabled');
        expect(json['enabled'], isFalse);
      });
    }
  });
}
