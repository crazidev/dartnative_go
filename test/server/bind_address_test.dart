import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/cli/server/server.dart';
import 'package:test/test.dart';

/// A custom host that is not assigned to a local interface (a public/NAT IP on
/// a cloud VM) must still let the server start: it binds every interface and
/// advertises the requested address.
void main() {
  group('advertised host that is not local', () {
    late Directory projectDir;
    late DartGoServer server;
    late HttpClient client;

    setUpAll(() async {
      projectDir = Directory.systemTemp.createTempSync('dngo_bind_');
      Directory('${projectDir.path}/lib').createSync();
      File('${projectDir.path}/lib/main.dart').writeAsStringSync(
        'void main() {}\n',
      );
      File('${projectDir.path}/pubspec.yaml').writeAsStringSync(
        'name: bind_test_app\nversion: 1.0.0\n',
      );

      server = DartGoServer(
        DartGoServerOptions(
          projectDir: projectDir,
          startPort: 9204,
          endPort: 9214,
          enableBroadcast: false,
          enableQrCode: false,
          // TEST-NET-3 (RFC 5737): never assigned to a local interface.
          customHost: '203.0.113.7',
          rebuildAst: false,
        ),
      );
      unawaited(server.start());
      final deadline = DateTime.now().add(const Duration(seconds: 5));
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

    test('server starts and follows the address the client used', () async {
      final req = await client.getUrl(
        Uri.parse('http://127.0.0.1:${server.boundPort}/manifest.json'),
      );
      req.headers.set(
        HttpHeaders.hostHeader,
        '203.0.113.7:${server.boundPort}',
      );
      final res = await req.close();
      final manifest =
          jsonDecode(await res.transform(utf8.decoder).join())
              as Map<String, dynamic>;

      expect(res.statusCode, HttpStatus.ok);
      expect(
        manifest['serverUrl'],
        'http://203.0.113.7:${server.boundPort}',
      );
    });
  });
}
