import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/cli/server/screenshot_service.dart';
import 'package:dartnative_go/src/cli/server/server.dart';
import 'package:test/test.dart';

/// Exercises the remote-control surface an agent uses over a LAN IP or a
/// Cloudflare tunnel: status, working/done gating, reload/restart, screenshots.
void main() {
  group('dev server agent control (real DartGoServer)', () {
    late Directory projectDir;
    late DartGoServer server;
    late HttpClient client;
    late String baseUrl;

    setUpAll(() async {
      projectDir = Directory.systemTemp.createTempSync('dngo_agent_');
      Directory('${projectDir.path}/lib').createSync();
      File('${projectDir.path}/lib/main.dart').writeAsStringSync(
        'void main() {}\n',
      );
      File('${projectDir.path}/pubspec.yaml').writeAsStringSync(
        'name: agent_test_app\nversion: 1.0.0\n',
      );

      final screenshots = ScreenshotService(
        projectDir,
        runner: (executable, args) async {
          final out = File(args[args.indexOf('--out') + 1]);
          out.parent.createSync(recursive: true);
          out.writeAsBytesSync([0x89, 0x50, 0x4E, 0x47]);
          return ProcessResult(1, 0, 'saved', '');
        },
      );

      server = DartGoServer(
        DartGoServerOptions(
          projectDir: projectDir,
          startPort: 9180,
          endPort: 9190,
          enableBroadcast: false,
          enableQrCode: false,
          customHost: '127.0.0.1',
          rebuildAst: false,
          // The product default is off. This group covers the enabled surface.
          agenticControlEnabled: true,
        ),
        screenshots: screenshots,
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
      String path, {
      Map<String, dynamic>? body,
    }) async {
      final req = await client.openUrl(method, Uri.parse('$baseUrl$path'));
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close();
      final text = await res.transform(utf8.decoder).join();
      return (
        res.statusCode,
        text.isEmpty
            ? <String, dynamic>{}
            : jsonDecode(text) as Map<String, dynamic>,
      );
    }

    test('status advertises capabilities and idle state', () async {
      final (status, json) = await request('GET', '/agent/status');
      expect(status, HttpStatus.ok);
      expect(json['ok'], isTrue);
      expect(json['working'], isFalse);
      expect(
        json['capabilities'],
        containsAll([
          'working',
          'done',
          'reload',
          'restart',
          'screenshot',
          'logs',
          'notify',
        ]),
      );
      expect((json['endpoints'] as Map)['logs'], contains('/agent/logs'));
      expect(json['screenshotDirectory'], 'screenshots');
    });

    test('reload and restart are gated while an agent works', () async {
      final (startStatus, start) = await request(
        'POST',
        '/agent/working',
        body: {'task': 'Fix the failing tests'},
      );
      expect(startStatus, HttpStatus.ok);
      expect(start['working'], isTrue);
      expect(start['task'], 'Fix the failing tests');

      final (reloadStatus, reload) = await request('POST', '/agent/reload');
      expect(reloadStatus, HttpStatus.conflict);
      expect(reload['error'], 'agent_working');

      final (restartStatus, restart) = await request(
        'POST',
        '/agent/restart',
      );
      expect(restartStatus, HttpStatus.conflict);
      expect(restart['error'], 'agent_working');

      final (forcedStatus, forced) = await request(
        'POST',
        '/agent/restart?force=1',
      );
      expect(forcedStatus, HttpStatus.ok);
      expect(forced['restarted'], isTrue);

      final (doneStatus, done) = await request('POST', '/agent/done');
      expect(doneStatus, HttpStatus.ok);
      expect(done['working'], isFalse);
      expect(done['completed'], isTrue);
      expect(done['reloaded'], isTrue);
    });

    test('cancel clears the task without reloading', () async {
      await request('POST', '/agent/working', body: {'task': 'Explore'});
      final (status, json) = await request('POST', '/agent/cancel');

      expect(status, HttpStatus.ok);
      expect(json['working'], isFalse);
      expect(json['reloaded'], isFalse);
    });

    test(
      'screenshot falls back to host dn screenshot when no WS client is connected',
      () async {
        final (status, json) = await request(
          'POST',
          '/agent/screenshot',
          body: {'name': 'agent view'},
        );

        expect(status, HttpStatus.ok);
        expect(json['ok'], isTrue);
        expect(json['source'], 'host');
        expect(json['path'], 'screenshots/agent-view.png');
        expect(json['bytes'], 4);
        expect(json['url'], endsWith('/screenshots/agent-view.png'));

        final req = await client.getUrl(
          Uri.parse('$baseUrl/screenshots/agent-view.png'),
        );
        final res = await req.close();
        final bytes = await res.fold<List<int>>([], (a, b) => a..addAll(b));
        expect(res.statusCode, HttpStatus.ok);
        expect(bytes, [0x89, 0x50, 0x4E, 0x47]);

        final (listStatus, list) = await request(
          'GET',
          '/agent/screenshots.json',
        );
        expect(listStatus, HttpStatus.ok);
        expect(
          (list['screenshots'] as List).map((e) => (e as Map)['name']),
          contains('agent-view.png'),
        );
      },
    );

    test(
      'screenshot captures over WS from connected client and serves PNG',
      () async {
        final pngBytes = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x42];
        final socket = await WebSocket.connect(
          'ws://127.0.0.1:${server.boundPort}/ws?deviceName=iPhone%2016%20Pro',
        );
        final sub = socket.listen((raw) {
          final frame = jsonDecode(raw as String) as Map;
          if (frame['type'] == 'screenshot_request') {
            socket.add(
              jsonEncode({
                'type': 'screenshot_response',
                'requestId': frame['requestId'],
                'ok': true,
                'pngBase64': base64Encode(pngBytes),
                'width': 1206,
                'height': 2622,
              }),
            );
          }
        });
        try {
          // Give the server a tick to register the socket.
          await Future<void>.delayed(const Duration(milliseconds: 50));

          final (status, json) = await request(
            'POST',
            '/agent/screenshot',
            body: {'name': 'live client shot'},
          );

          expect(status, HttpStatus.ok);
          expect(json['ok'], isTrue);
          expect(json['source'], 'client');
          expect(json['deviceName'], 'iPhone 16 Pro');
          expect(json['width'], 1206);
          expect(json['height'], 2622);
          expect(json['path'], 'screenshots/live-client-shot.png');
          expect(json['bytes'], pngBytes.length);
          expect(json['url'], endsWith('/screenshots/live-client-shot.png'));

          final req = await client.getUrl(
            Uri.parse('$baseUrl/screenshots/live-client-shot.png'),
          );
          final res = await req.close();
          final servedBytes = await res.fold<List<int>>(
            [],
            (a, b) => a..addAll(b),
          );
          expect(res.statusCode, HttpStatus.ok);
          expect(servedBytes, pngBytes);

          // Explicit device id still bypasses the WS client and uses host dn.
          final (hostStatus, hostJson) = await request(
            'POST',
            '/agent/screenshot',
            body: {'name': 'explicit-device', 'device': 'sim-1'},
          );
          expect(hostStatus, HttpStatus.ok);
          expect(hostJson['source'], 'host');
        } finally {
          await sub.cancel();
          await socket.close();
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      },
    );

    test(
      'screenshot returns 403 when connected client reports screenshot_disabled',
      () async {
        final socket = await WebSocket.connect(
          'ws://127.0.0.1:${server.boundPort}/ws',
        );
        final sub = socket.listen((raw) {
          final frame = jsonDecode(raw as String) as Map;
          if (frame['type'] == 'screenshot_request') {
            socket.add(
              jsonEncode({
                'type': 'screenshot_response',
                'requestId': frame['requestId'],
                'ok': false,
                'error': 'screenshot_disabled',
                'message':
                    'Screenshots are disabled in Agentic Remote Control settings.',
              }),
            );
          }
        });
        try {
          await Future<void>.delayed(const Duration(milliseconds: 50));

          final (status, json) = await request('POST', '/agent/screenshot');

          expect(status, HttpStatus.forbidden);
          expect(json['ok'], isFalse);
          expect(json['error'], 'screenshot_disabled');
          expect(json['message'], contains('Agentic Remote Control'));
        } finally {
          await sub.cancel();
          await socket.close();
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      },
    );

    test(
      'GET /agent/logs returns buffered client logs with limit and clear',
      () async {
        final socket = await WebSocket.connect(
          'ws://127.0.0.1:${server.boundPort}/ws?deviceName=Pixel%209',
        );
        try {
          socket.add(
            jsonEncode({
              'type': 'log',
              'level': 'INFO',
              'message': 'first log line',
              'timestamp': 1758816000000,
            }),
          );
          socket.add(
            jsonEncode({
              'type': 'log',
              'level': 'WARN',
              'message': 'second log line',
              'timestamp': 1758816001000,
            }),
          );
          socket.add(
            jsonEncode({
              'type': 'log',
              'level': 'ERROR',
              'message': 'third log line',
              'timestamp': 1758816002000,
            }),
          );
          await Future<void>.delayed(const Duration(milliseconds: 80));

          final (status, limited) = await request(
            'GET',
            '/agent/logs?limit=2',
          );
          expect(status, HttpStatus.ok);
          expect(limited['ok'], isTrue);
          expect(limited['count'], 2);
          final limitedLogs = (limited['logs'] as List).cast<Map>();
          expect(
            limitedLogs.map((e) => e['message']).toList(),
            ['second log line', 'third log line'],
          );
          expect(limitedLogs.last['level'], 'ERROR');
          expect(limitedLogs.last['deviceName'], 'Pixel 9');

          final (clearStatus, cleared) = await request(
            'GET',
            '/agent/logs?clear=1',
          );
          expect(clearStatus, HttpStatus.ok);
          expect(cleared['cleared'], isTrue);
          expect(cleared['count'], greaterThanOrEqualTo(3));
          expect(cleared['total'], 0);

          final (afterStatus, after) = await request('GET', '/agent/logs');
          expect(afterStatus, HttpStatus.ok);
          expect(after['count'], 0);
          expect(after['logs'], isEmpty);
        } finally {
          await socket.close();
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      },
    );

    test('notify pushes a message over the live socket', () async {
      final socket = await WebSocket.connect(
        'ws://127.0.0.1:${server.boundPort}/ws',
      );
      final received = StreamIterator<dynamic>(socket);
      try {
        // First frame is always the verbose sync.
        await received.moveNext().timeout(const Duration(seconds: 3));

        final (status, json) = await request(
          'POST',
          '/agent/notify',
          body: {
            'title': 'Build finished',
            'body': 'The agent fixed the checkout screen.',
            'level': 'info',
          },
        );

        expect(status, HttpStatus.ok);
        expect(json['ok'], isTrue);
        expect(json['title'], 'Build finished');
        expect(json['body'], 'The agent fixed the checkout screen.');

        expect(
          await received.moveNext().timeout(const Duration(seconds: 3)),
          isTrue,
        );
        final frame = jsonDecode(received.current as String) as Map;
        expect(frame['type'], 'notify');
        expect(frame['title'], 'Build finished');
        expect(frame['body'], 'The agent fixed the checkout screen.');
        expect(frame['level'], 'info');
      } finally {
        await socket.close();
      }
    });

    test(
      'notify resolves relative imageUrl against public base URL in HTTP and WS',
      () async {
        final socket = await WebSocket.connect(
          'ws://127.0.0.1:${server.boundPort}/ws',
        );
        final received = StreamIterator<dynamic>(socket);
        try {
          // First frame is always the verbose sync.
          await received.moveNext().timeout(const Duration(seconds: 3));

          final (status, json) = await request(
            'POST',
            '/agent/notify',
            body: {
              'title': 'Screenshot ready',
              'body': 'Captured the updated home screen.',
              'imageUrl': '/screenshots/test.png',
            },
          );

          final expectedUrl = '$baseUrl/screenshots/test.png';
          expect(status, HttpStatus.ok);
          expect(json['ok'], isTrue);
          expect(json['imageUrl'], expectedUrl);
          expect(json['hasImage'], isTrue);

          expect(
            await received.moveNext().timeout(const Duration(seconds: 3)),
            isTrue,
          );
          final frame = jsonDecode(received.current as String) as Map;
          expect(frame['type'], 'notify');
          expect(frame['imageUrl'], expectedUrl);
          expect(frame.containsKey('imageBase64'), isFalse);

          // Also verify tunnel/proxy headers resolve to https://<forwarded-host>/...
          final proxyReq = await client.openUrl(
            'POST',
            Uri.parse('$baseUrl/agent/notify'),
          );
          proxyReq.headers.contentType = ContentType.json;
          proxyReq.headers.set('X-Forwarded-Proto', 'https');
          proxyReq.headers.set('X-Forwarded-Host', 'demo.trycloudflare.com');
          proxyReq.write(
            jsonEncode({
              'title': 'Tunnel shot',
              'body': 'Check the preview.',
              'imageUrl': '/screenshots/test.png',
            }),
          );
          final proxyRes = await proxyReq.close();
          final proxyText = await proxyRes.transform(utf8.decoder).join();
          final proxyJson = jsonDecode(proxyText) as Map<String, dynamic>;

          const expectedTunnelUrl =
              'https://demo.trycloudflare.com/screenshots/test.png';
          expect(proxyRes.statusCode, HttpStatus.ok);
          expect(proxyJson['imageUrl'], expectedTunnelUrl);
          expect(proxyJson['hasImage'], isTrue);

          expect(
            await received.moveNext().timeout(const Duration(seconds: 3)),
            isTrue,
          );
          final tunnelFrame = jsonDecode(received.current as String) as Map;
          expect(tunnelFrame['type'], 'notify');
          expect(tunnelFrame['imageUrl'], expectedTunnelUrl);
        } finally {
          await socket.close();
        }
      },
    );

    test('notify forwards imageBase64 in the WS notify frame', () async {
      final socket = await WebSocket.connect(
        'ws://127.0.0.1:${server.boundPort}/ws',
      );
      final received = StreamIterator<dynamic>(socket);
      try {
        // First frame is always the verbose sync.
        await received.moveNext().timeout(const Duration(seconds: 3));

        final sampleBase64 = base64Encode([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]);
        final (status, json) = await request(
          'POST',
          '/agent/notify',
          body: {
            'title': 'Inline image',
            'body': 'Attached directly as base64.',
            'imageBase64': sampleBase64,
          },
        );

        expect(status, HttpStatus.ok);
        expect(json['ok'], isTrue);
        expect(json['hasImage'], isTrue);
        expect(json.containsKey('imageUrl'), isFalse);

        expect(
          await received.moveNext().timeout(const Duration(seconds: 3)),
          isTrue,
        );
        final frame = jsonDecode(received.current as String) as Map;
        expect(frame['type'], 'notify');
        expect(frame['imageBase64'], sampleBase64);
        expect(frame.containsKey('imageUrl'), isFalse);
      } finally {
        await socket.close();
      }
    });

    test('notify requires a body', () async {
      final (status, json) = await request(
        'POST',
        '/agent/notify',
        body: {'title': 'Missing body'},
      );

      expect(status, HttpStatus.badRequest);
      expect(json['error'], 'missing_body');
    });

    test('OPTIONS gets CORS preflight headers', () async {
      final req = await client.openUrl(
        'OPTIONS',
        Uri.parse('$baseUrl/agent/working'),
      );
      final res = await req.close();
      await res.drain<void>();

      expect(res.statusCode, HttpStatus.noContent);
      expect(res.headers.value('Access-Control-Allow-Origin'), '*');
      expect(
        res.headers.value('Access-Control-Allow-Methods'),
        contains('POST'),
      );
    });
  });
}
