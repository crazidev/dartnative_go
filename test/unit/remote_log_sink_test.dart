import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/runner/remote_log_sink.dart';
import 'package:test/test.dart';

void main() {
  test('RemoteLogSink batches POSTs to /api/logs', () async {
    final received = <Map<String, dynamic>>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      expect(request.uri.path, '/api/logs');
      expect(request.method, 'POST');
      final body = await utf8.decoder.bind(request).join();
      received.add(jsonDecode(body) as Map<String, dynamic>);
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'ok': true}))
        ..close();
    });

    final sink = RemoteLogSink(
      serverUrl: 'http://127.0.0.1:${server.port}',
      flushInterval: const Duration(milliseconds: 50),
    );
    sink.enqueue('one', level: 'INFO');
    sink.enqueue('two', level: 'WARN');
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await sink.flush();

    expect(received, hasLength(1));
    final entries = received.single['entries'] as List;
    expect(entries, hasLength(2));
    expect(entries[0]['message'], 'one');
    expect(entries[1]['level'], 'WARN');

    await sink.dispose();
    await server.close(force: true);
  });

  test('normalizeServerUrl strips trailing slashes', () {
    expect(
      RemoteLogSink.normalizeServerUrl('https://x.vercel.app/'),
      'https://x.vercel.app',
    );
  });
}
