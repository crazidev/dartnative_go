import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartnative_go/src/runner/rich_notification.dart';
import 'package:test/test.dart';

final _pngBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]);
final _jpegBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);
final _gifBytes = Uint8List.fromList([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]);
final _unknownBytes = Uint8List.fromList([0x01, 0x02, 0x03, 0x04]);

void main() {
  tearDown(() {
    RichNotification.nativeShowOverride = null;
    RichNotification.httpFetchOverride = null;
  });

  group('detectImageExtension', () {
    test('detects PNG, JPEG, GIF and falls back to png', () {
      expect(RichNotification.detectImageExtension(_pngBytes), 'png');
      expect(RichNotification.detectImageExtension(_jpegBytes), 'jpg');
      expect(RichNotification.detectImageExtension(_gifBytes), 'gif');
      expect(RichNotification.detectImageExtension(_unknownBytes), 'png');
      expect(RichNotification.detectImageExtension(Uint8List(0)), 'png');
    });
  });

  group('decodeBase64Image', () {
    test('decodes raw base64 and strips data URI prefix', () {
      final raw = base64Encode(_pngBytes);
      expect(RichNotification.decodeBase64Image(raw), _pngBytes);

      final withDataUri = 'data:image/jpeg;base64,${base64Encode(_jpegBytes)}';
      expect(RichNotification.decodeBase64Image(withDataUri), _jpegBytes);

      final withWhitespace = '  ${raw.substring(0, 4)}\n${raw.substring(4)}  ';
      expect(RichNotification.decodeBase64Image(withWhitespace), _pngBytes);
    });

    test('returns null on invalid or empty base64', () {
      expect(RichNotification.decodeBase64Image(''), isNull);
      expect(RichNotification.decodeBase64Image('   '), isNull);
      expect(RichNotification.decodeBase64Image('data:image/png;base64,'), isNull);
      expect(RichNotification.decodeBase64Image('!!!not-base64!!!'), isNull);
    });
  });

  group('RichNotification.show', () {
    test('decodes base64 data URI and forwards detected extension to native hook', () async {
      String? gotId;
      String? gotTitle;
      String? gotBody;
      Uint8List? gotBytes;
      String? gotExt;

      RichNotification.nativeShowOverride = ({
        required String id,
        required String title,
        required String body,
        required Uint8List imageBytes,
        required String extension,
      }) {
        gotId = id;
        gotTitle = title;
        gotBody = body;
        gotBytes = imageBytes;
        gotExt = extension;
        return true;
      };

      final ok = await RichNotification.show(
        id: 'notif-1',
        title: 'Screenshot Ready',
        body: 'Check the updated layout',
        imageBase64: 'data:image/jpeg;base64,${base64Encode(_jpegBytes)}',
      );

      expect(ok, isTrue);
      expect(gotId, 'notif-1');
      expect(gotTitle, 'Screenshot Ready');
      expect(gotBody, 'Check the updated layout');
      expect(gotBytes, _jpegBytes);
      expect(gotExt, 'jpg');
    });

    test('downloads image from relative imageUrl resolved against serverUrl', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      String? requestedPath;
      final serverSub = server.listen((request) {
        requestedPath = request.uri.path;
        request.response
          ..statusCode = HttpStatus.ok
          ..add(_gifBytes)
          ..close();
      });

      Uint8List? gotBytes;
      String? gotExt;
      RichNotification.nativeShowOverride = ({
        required String id,
        required String title,
        required String body,
        required Uint8List imageBytes,
        required String extension,
      }) {
        gotBytes = imageBytes;
        gotExt = extension;
        return true;
      };

      try {
        final ok = await RichNotification.show(
          id: 'notif-2',
          title: 'Animated Preview',
          body: 'Loaded from dev server',
          imageUrl: '/assets/preview.gif',
          serverUrl: 'http://127.0.0.1:${server.port}',
        );

        expect(ok, isTrue);
        expect(requestedPath, '/assets/preview.gif');
        expect(gotBytes, _gifBytes);
        expect(gotExt, 'gif');
      } finally {
        await serverSub.cancel();
        await server.close(force: true);
      }
    });

    test('uses injectable httpFetchOverride for absolute imageUrl', () async {
      Uri? fetchedUri;
      String? gotExt;
      RichNotification.httpFetchOverride = (uri) async {
        fetchedUri = uri;
        return _pngBytes;
      };
      RichNotification.nativeShowOverride = ({
        required String id,
        required String title,
        required String body,
        required Uint8List imageBytes,
        required String extension,
      }) {
        gotExt = extension;
        return true;
      };

      final ok = await RichNotification.show(
        id: 'notif-3',
        title: 'Remote Image',
        body: 'Downloaded via override',
        imageUrl: 'https://example.com/banner.png',
      );

      expect(ok, isTrue);
      expect(fetchedUri, Uri.parse('https://example.com/banner.png'));
      expect(gotExt, 'png');
    });

    test('falls back to false on HTTP error, invalid base64, or native failure', () async {
      var nativeCalled = false;
      RichNotification.nativeShowOverride = ({
        required String id,
        required String title,
        required String body,
        required Uint8List imageBytes,
        required String extension,
      }) {
        nativeCalled = true;
        return false;
      };

      // Invalid base64 with no imageUrl.
      expect(
        await RichNotification.show(
          id: 'err-1',
          title: 'Bad',
          body: 'Invalid base64',
          imageBase64: '%%%not-valid%%%',
        ),
        isFalse,
      );
      expect(nativeCalled, isFalse);

      // HTTP fetch throws.
      RichNotification.httpFetchOverride = (_) async {
        throw const SocketException('offline');
      };
      expect(
        await RichNotification.show(
          id: 'err-2',
          title: 'Offline',
          body: 'Fetch failed',
          imageUrl: 'https://example.com/img.png',
        ),
        isFalse,
      );
      expect(nativeCalled, isFalse);

      // Non-200 HTTP response from real server.
      RichNotification.httpFetchOverride = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final serverSub = server.listen((request) {
        request.response
          ..statusCode = HttpStatus.notFound
          ..close();
      });
      try {
        expect(
          await RichNotification.show(
            id: 'err-3',
            title: 'Missing',
            body: '404 response',
            imageUrl: 'http://127.0.0.1:${server.port}/missing.png',
          ),
          isFalse,
        );
        expect(nativeCalled, isFalse);
      } finally {
        await serverSub.cancel();
        await server.close(force: true);
      }

      // Native hook returns false.
      expect(
        await RichNotification.show(
          id: 'err-4',
          title: 'Native declined',
          body: 'Fallback expected',
          imageBase64: base64Encode(_pngBytes),
        ),
        isFalse,
      );
      expect(nativeCalled, isTrue);

      // Native hook throws.
      RichNotification.nativeShowOverride = ({
        required String id,
        required String title,
        required String body,
        required Uint8List imageBytes,
        required String extension,
      }) {
        throw StateError('boom');
      };
      expect(
        await RichNotification.show(
          id: 'err-5',
          title: 'Native threw',
          body: 'Fallback expected',
          imageBase64: base64Encode(_pngBytes),
        ),
        isFalse,
      );
    });
  });
}
