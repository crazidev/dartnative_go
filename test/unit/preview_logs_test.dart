import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/cli/server/preview_bundle_server.dart';
import 'package:dartnative_go/src/cli/server/preview_logs.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('dngo_preview_logs_');
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('PreviewLogsStore', () {
    test('appends, lists, and clears JSONL entries', () async {
      final store = PreviewLogsStore(root: tmp, pin: '1357');
      final accepted = await store.append([
        PreviewLogEntry(
          id: 0,
          level: 'INFO',
          message: 'hello',
          timestamp: 1000,
        ),
        PreviewLogEntry(
          id: 0,
          level: 'ERROR',
          message: 'boom',
          timestamp: 1001,
        ),
      ]);
      expect(accepted.map((e) => e.id), [1, 2]);
      expect(store.checkPin('1357'), isTrue);
      expect(store.checkPin('0000'), isFalse);

      final all = await store.list();
      expect(all, hasLength(2));
      expect(all.first.message, 'hello');

      final since = await store.list(sinceId: 1);
      expect(since, hasLength(1));
      expect(since.single.message, 'boom');

      await store.clear();
      expect(await store.list(), isEmpty);
    });

    test('defaults to the documented PIN when unset', () {
      final store = PreviewLogsStore(root: tmp, pin: 'nope');
      expect(store.pin, kDefaultLogsPin);
    });
  });

  group('PreviewBundleServer /api/logs', () {
    test('ingests without a PIN and requires one for reads', () async {
      File('${tmp.path}/index.html').writeAsStringSync('<html></html>');
      File('${tmp.path}/manifest.json').writeAsStringSync(
        jsonEncode({'protocol': 'dart_go', 'appName': 'Logs'}),
      );
      Directory('${tmp.path}/logs').createSync();
      File('${tmp.path}/logs/index.html').writeAsStringSync('<html>logs</html>');

      final server = PreviewBundleServer(
        root: tmp,
        port: 0,
        host: '127.0.0.1',
        logs: PreviewLogsStore(root: tmp, pin: '2468'),
      );
      final port = await server.start();
      final client = HttpClient();
      try {
        final post = await client.postUrl(
          Uri.parse('http://127.0.0.1:$port/api/logs'),
        );
        post.headers.contentType = ContentType.json;
        post.write(
          jsonEncode({
            'entries': [
              {'level': 'INFO', 'message': 'from-device', 'timestamp': 42},
            ],
          }),
        );
        final postRes = await post.close();
        expect(postRes.statusCode, HttpStatus.ok);
        await postRes.drain<void>();

        final denied = await client.getUrl(
          Uri.parse('http://127.0.0.1:$port/api/logs'),
        );
        final deniedRes = await denied.close();
        expect(deniedRes.statusCode, HttpStatus.unauthorized);
        await deniedRes.drain<void>();

        final ok = await client.getUrl(
          Uri.parse('http://127.0.0.1:$port/api/logs?pin=2468'),
        );
        final okRes = await ok.close();
        expect(okRes.statusCode, HttpStatus.ok);
        final body = jsonDecode(await okRes.transform(utf8.decoder).join())
            as Map<String, dynamic>;
        expect(body['count'], 1);
        expect((body['entries'] as List).first['message'], 'from-device');

        final page = await client.getUrl(
          Uri.parse('http://127.0.0.1:$port/logs?pin=2468'),
        );
        final pageRes = await page.close();
        expect(pageRes.statusCode, HttpStatus.ok);
        final html = await pageRes.transform(utf8.decoder).join();
        expect(html, contains('logs'));
      } finally {
        client.close(force: true);
        await server.stop();
      }
    });
  });
}
