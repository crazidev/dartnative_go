import 'dart:convert';
import 'dart:typed_data';

import 'devtool_records.dart';

/// A 48×32 teal PNG used by the image fixtures.
final Uint8List demoPngBytes = Uint8List.fromList(const [
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x30,
  0x00,
  0x00,
  0x00,
  0x20,
  0x08,
  0x02,
  0x00,
  0x00,
  0x00,
  0xDB,
  0xB6,
  0x6C,
  0x4B,
  0x00,
  0x00,
  0x00,
  0x30,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0xDA,
  0xED,
  0xCE,
  0x31,
  0x0D,
  0x00,
  0x00,
  0x08,
  0x03,
  0xB0,
  0xF9,
  0xFF,
  0xF1,
  0x80,
  0xCC,
  0xB9,
  0x20,
  0x1C,
  0x4D,
  0x2A,
  0xA0,
  0xC9,
  0xEC,
  0x2F,
  0x42,
  0x42,
  0x42,
  0x42,
  0x42,
  0x42,
  0x42,
  0x42,
  0x42,
  0x42,
  0x42,
  0x42,
  0x42,
  0x42,
  0x42,
  0x42,
  0x42,
  0x97,
  0x0A,
  0xF4,
  0x0C,
  0x6E,
  0x6A,
  0x92,
  0x1C,
  0x99,
  0xDE,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

/// TrueType bytes whose name table says Fraunces Regular.
final Uint8List demoFontBytes = buildTrueTypeFont(
  family: 'Fraunces',
  subfamily: 'Regular',
  glyphCount: 312,
);

const String _usersUrl =
    'https://api.example.com/v1/users?page=1&limit=20&q=ada%20lovelace';

const String _usersJson =
    '{"page":1,"limit":20,"total":42,"users":['
    '{"id":"u_1","name":"Ada Lovelace","email":"ada@analytical.engine","role":"admin"},'
    '{"id":"u_2","name":"Grace Hopper","email":"grace@navy.example","role":"editor"}'
    ']}';

const String _loginJson =
    '{"email":"ada@analytical.engine","password":"analytical","remember":true}';

const String _sessionJson =
    '{"token":"demo-token-91af","user":{"id":"u_1","name":"Ada Lovelace"},'
    '"expiresIn":3600}';

const String _note =
    'Bundle ready.\n'
    'The guest connected on the first try.\n'
    'Hot reload is watching lib/.';

/// Sample traffic for the network tool until the host records live calls.
List<DevToolNetworkCall> demoNetworkCalls() {
  final font = demoFontBytes;
  return [
    DevToolNetworkCall(
      id: 'users',
      method: 'GET',
      url: _usersUrl,
      status: 200,
      duration: const Duration(milliseconds: 128),
      startedAt: DateTime.utc(2026, 12, 4, 16, 2, 11),
      request: describeHttpMessage(
        headers: const [
          DevToolHeader('Accept', 'application/json'),
          DevToolHeader('Authorization', 'Bearer demo-token-91af'),
          DevToolHeader('Accept-Language', 'en'),
          DevToolHeader('User-Agent', 'DartNativeGo/0.1'),
          DevToolHeader('X-Request-Id', 'req_8f21'),
          DevToolHeader('Cache-Control', 'no-cache'),
        ],
        query: parseQuery(_usersUrl),
      ),
      response: describeHttpMessage(
        headers: const [
          DevToolHeader('Content-Type', 'application/json; charset=utf-8'),
          DevToolHeader('Cache-Control', 'private, max-age=0'),
          DevToolHeader('X-Request-Id', 'req_8f21'),
          DevToolHeader('Set-Cookie', 'session=demo-session-22c1; HttpOnly'),
          DevToolHeader('Vary', 'Accept'),
          DevToolHeader('Server', 'dngo'),
        ],
        query: const [
          DevToolField('page', '1'),
          DevToolField('applied', 'true'),
        ],
        text: _usersJson,
      ),
    ),
    DevToolNetworkCall(
      id: 'login',
      method: 'POST',
      url: 'https://api.example.com/v1/session',
      status: 201,
      duration: const Duration(milliseconds: 246),
      startedAt: DateTime.utc(2026, 12, 4, 16, 2, 8),
      request: describeHttpMessage(
        headers: const [
          DevToolHeader('Content-Type', 'application/json'),
          DevToolHeader('Accept', 'application/json'),
        ],
        text: _loginJson,
      ),
      response: describeHttpMessage(
        headers: const [
          DevToolHeader('Content-Type', 'application/json'),
          DevToolHeader('Authorization', 'Bearer demo-token-91af'),
        ],
        text: _sessionJson,
      ),
    ),
    DevToolNetworkCall(
      id: 'form',
      method: 'POST',
      url: 'https://api.example.com/v1/profile',
      status: 204,
      duration: const Duration(milliseconds: 86),
      startedAt: DateTime.utc(2026, 12, 4, 16, 1, 40),
      request: describeHttpMessage(
        headers: const [
          DevToolHeader('Content-Type', 'application/x-www-form-urlencoded'),
        ],
        text: 'name=Ada+Lovelace&city=London&notify=on',
      ),
      response: describeHttpMessage(),
    ),
    DevToolNetworkCall(
      id: 'image-get',
      method: 'GET',
      url: 'https://cdn.example.com/assets/mark.png',
      status: 200,
      duration: const Duration(milliseconds: 54),
      startedAt: DateTime.utc(2026, 12, 4, 16, 1, 12),
      request: describeHttpMessage(
        headers: const [DevToolHeader('Accept', 'image/png,image/*')],
      ),
      response: describeHttpMessage(
        headers: const [
          DevToolHeader('Content-Type', 'image/png'),
          DevToolHeader('Cache-Control', 'public, max-age=86400'),
        ],
        bytes: demoPngBytes,
      ),
    ),
    DevToolNetworkCall(
      id: 'image-put',
      method: 'PUT',
      url: 'https://cdn.example.com/uploads/mark.png',
      status: 200,
      duration: const Duration(milliseconds: 310),
      startedAt: DateTime.utc(2026, 12, 4, 16, 0, 58),
      request: describeHttpMessage(
        headers: const [
          DevToolHeader('Content-Type', 'image/png'),
          DevToolHeader('Authorization', 'Bearer demo-token-91af'),
        ],
        bytes: demoPngBytes,
      ),
      response: describeHttpMessage(
        headers: const [DevToolHeader('Content-Type', 'application/json')],
        text: '{"stored":true,"bytes":105}',
      ),
    ),
    DevToolNetworkCall(
      id: 'font-get',
      method: 'GET',
      url: 'https://cdn.example.com/fonts/Fraunces-Regular.ttf',
      status: 200,
      duration: const Duration(milliseconds: 180),
      startedAt: DateTime.utc(2026, 12, 4, 16, 0, 20),
      request: describeHttpMessage(
        headers: const [DevToolHeader('Accept', 'font/ttf,*/*')],
      ),
      response: describeHttpMessage(
        headers: const [DevToolHeader('Content-Type', 'font/ttf')],
        bytes: font,
      ),
    ),
    DevToolNetworkCall(
      id: 'font-post',
      method: 'POST',
      url: 'https://cdn.example.com/fonts',
      status: 201,
      duration: const Duration(milliseconds: 402),
      startedAt: DateTime.utc(2026, 12, 4, 15, 59, 48),
      request: describeHttpMessage(
        headers: const [DevToolHeader('Content-Type', 'font/ttf')],
        bytes: font,
      ),
      response: describeHttpMessage(
        headers: const [DevToolHeader('Content-Type', 'text/plain')],
        text: 'stored Fraunces-Regular.ttf',
      ),
    ),
    DevToolNetworkCall(
      id: 'multipart',
      method: 'POST',
      url: 'https://api.example.com/v1/posts',
      status: 202,
      duration: const Duration(milliseconds: 512),
      startedAt: DateTime.utc(2026, 12, 4, 15, 59, 2),
      request: describeHttpMessage(
        headers: const [
          DevToolHeader(
            'Content-Type',
            'multipart/form-data; boundary=----DartNativeGo',
          ),
        ],
        bytes: demoMultipartBytes(),
      ),
      response: describeHttpMessage(
        headers: const [DevToolHeader('Content-Type', 'application/json')],
        text: '{"id":"post_17","accepted":true}',
      ),
    ),
    DevToolNetworkCall(
      id: 'note',
      method: 'GET',
      url: 'https://api.example.com/v1/status',
      status: 200,
      duration: const Duration(milliseconds: 22),
      startedAt: DateTime.utc(2026, 12, 4, 15, 58, 30),
      request: describeHttpMessage(
        headers: const [DevToolHeader('Accept', 'text/plain')],
      ),
      response: describeHttpMessage(
        headers: const [
          DevToolHeader('Content-Type', 'text/plain; charset=utf-8'),
        ],
        text: _note,
      ),
    ),
    DevToolNetworkCall(
      id: 'missing',
      method: 'GET',
      url: 'https://cdn.example.com/assets/missing.png',
      status: 404,
      duration: const Duration(milliseconds: 40),
      startedAt: DateTime.utc(2026, 12, 4, 16, 1, 2),
      request: describeHttpMessage(
        headers: const [DevToolHeader('Accept', 'image/png,image/*')],
      ),
      response: describeHttpMessage(
        headers: const [DevToolHeader('Content-Type', 'text/plain')],
        text: 'Not found',
      ),
    ),
    DevToolNetworkCall(
      id: 'active',
      method: 'GET',
      url: 'https://cdn.example.com/v1/stream',
      startedAt: DateTime.utc(2026, 12, 4, 16, 2, 18),
      request: describeHttpMessage(
        headers: const [DevToolHeader('Accept', 'text/event-stream')],
      ),
    ),
    DevToolNetworkCall(
      id: 'timeout',
      method: 'GET',
      url: 'https://api.example.com/v1/slow?wait=8',
      status: null,
      duration: const Duration(milliseconds: 8004),
      startedAt: DateTime.utc(2026, 12, 4, 15, 57, 1),
      error: 'Connection timed out',
      request: describeHttpMessage(
        headers: const [DevToolHeader('Accept', 'application/json')],
        query: parseQuery('https://api.example.com/v1/slow?wait=8'),
      ),
    ),
  ];
}

/// Multipart body with a text field and the demo PNG.
Uint8List demoMultipartBytes() {
  const boundary = '----DartNativeGo';
  final builder = BytesBuilder();
  void add(String value) => builder.add(utf8.encode(value));
  add('--$boundary\r\n');
  add('Content-Disposition: form-data; name="title"\r\n\r\n');
  add('Spring launch\r\n');
  add('--$boundary\r\n');
  add('Content-Disposition: form-data; name="file"; filename="mark.png"\r\n');
  add('Content-Type: image/png\r\n\r\n');
  builder.add(demoPngBytes);
  add('\r\n');
  add('--$boundary--\r\n');
  return builder.toBytes();
}

/// Sample logs for the log tool until the host records live lines.
List<DevToolLogEntry> demoLogEntries() {
  return [
    DevToolLogEntry(
      time: DateTime.utc(2026, 12, 4, 16, 2, 14),
      level: DevToolLogLevel.error,
      message: 'Failed to decode guest bundle',
      stack:
          '#0 BundleLoader.load (package:dartnative_go/src/runner/bundle_loader.dart:210)\n'
          '#1 PreviewScreen._mount (package:dartnative_go/src/preview/preview_route.dart:88)',
    ),
    DevToolLogEntry(
      time: DateTime.utc(2026, 12, 4, 16, 2, 12),
      level: DevToolLogLevel.warning,
      message: 'GET /v1/users took 128 ms',
    ),
    DevToolLogEntry(
      time: DateTime.utc(2026, 12, 4, 16, 2, 9),
      level: DevToolLogLevel.info,
      message: 'Connected to http://192.168.1.20:8080',
    ),
    DevToolLogEntry(
      time: DateTime.utc(2026, 12, 4, 16, 2, 4),
      level: DevToolLogLevel.debug,
      message: 'Runtime mode AST',
    ),
    DevToolLogEntry(
      time: DateTime.utc(2026, 12, 4, 16, 1, 50),
      level: DevToolLogLevel.error,
      message: 'Connection timed out after 8.0 s',
      stack:
          '#0 HttpClient.getUrl (dart:io)\n#1 Api.fetchStatus (package:guest/api.dart:40)',
    ),
    DevToolLogEntry(
      time: DateTime.utc(2026, 12, 4, 16, 1, 11),
      level: DevToolLogLevel.info,
      message: 'Loaded asset mark.png',
    ),
  ];
}
