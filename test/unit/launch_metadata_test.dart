import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/runner/bundle_loader.dart';
import 'package:test/test.dart';

/// 1x1 PNG.
const _pngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8'
    '/x8AAwMCAO+9l9sAAAAASUVORK5CYII=';

void main() {
  group('ProjectLaunchMetadata.fromManifest', () {
    test('reads name, colors, and resolves icon urls', () {
      final meta = ProjectLaunchMetadata.fromManifest(
        'http://127.0.0.1:9/',
        {
          'appName': 'Notes',
          'appVersion': '2.1.0',
          'hasIcon': true,
          'iconUrl': 'assets/icon.png',
          'hasSplash': true,
          'splashUrl': 'http://127.0.0.1:9/assets/splash.png',
          'splashBackgroundColor': '#112233',
          'splashBackgroundColorDark': '#010203',
        },
      );

      expect(meta.appName, 'Notes');
      expect(meta.appVersion, '2.1.0');
      expect(meta.iconUrl, 'http://127.0.0.1:9/assets/icon.png');
      expect(meta.splashUrl, 'http://127.0.0.1:9/assets/splash.png');
      expect(meta.splashBackgroundColor, '#112233');
      expect(meta.splashBackgroundColorDark, '#010203');
      expect(meta.iconBytes, isNull);
      expect(meta.splashBytes, isNull);
    });

    test('skips icons when the manifest flags are false', () {
      final meta = ProjectLaunchMetadata.fromManifest(
        'http://127.0.0.1:9',
        {
          'hasIcon': false,
          'iconUrl': 'http://127.0.0.1:9/assets/icon.png',
          'hasSplash': false,
          'splashUrl': 'http://127.0.0.1:9/assets/splash.png',
        },
        fallbackAppName: 'Recent Notes',
      );

      expect(meta.appName, 'Recent Notes');
      expect(meta.iconUrl, isNull);
      expect(meta.splashUrl, isNull);
    });

    test('decodes icon and splash base64 from the manifest', () {
      final meta = ProjectLaunchMetadata.fromManifest(
        'http://127.0.0.1:9',
        {
          'appName': 'Notes',
          'hasIcon': true,
          'hasSplash': true,
          'iconBase64': _pngBase64,
          'splashBase64': _pngBase64,
        },
      );

      expect(meta.iconBytes, base64Decode(_pngBase64));
      expect(meta.splashBytes, base64Decode(_pngBase64));
      expect(meta.iconBase64, _pngBase64);
      expect(meta.splashBase64, _pngBase64);
      expect(meta.iconHash, hasLength(16));
      expect(meta.splashHash, hasLength(16));
      expect(meta.hasRaster, isTrue);
    });

    test('an explicit missing icon clears a cached hash', () {
      final meta = ProjectLaunchMetadata.fromManifest(
        'http://127.0.0.1:9',
        {'hasIcon': false, 'hasSplash': false},
      );

      expect(meta.iconHash, isEmpty);
      expect(meta.splashHash, isEmpty);
      expect(meta.iconBytes, isNull);
      expect(meta.splashBytes, isNull);
    });

    test('falls back to DartNative App when no name is known', () {
      final meta = ProjectLaunchMetadata.fromManifest(
        'http://127.0.0.1:9',
        const {},
      );

      expect(meta.appName, 'DartNative App');
    });
  });

  group('BundleLoader.loadLaunchImages', () {
    late HttpServer server;
    late BundleLoader loader;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      loader = BundleLoader();
    });

    tearDown(() async {
      loader.close();
      await server.close(force: true);
    });

    test('downloads a raster icon and rejects a non-image splash', () async {
      const png = <int>[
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
        0x00,
      ];
      server.listen((request) async {
        final path = request.uri.path;
        if (path == '/icon.png') {
          request.response.add(png);
        } else if (path == '/splash.png') {
          request.response.headers.contentType = ContentType.html;
          request.response.write('<html>login</html>');
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });

      final base = 'http://127.0.0.1:${server.port}';
      final loaded = await loader.loadLaunchImages(
        ProjectLaunchMetadata(
          appName: 'Notes',
          iconUrl: '$base/icon.png',
          splashUrl: '$base/splash.png',
          splashBackgroundColor: '#ffffff',
        ),
      );

      expect(loaded.appName, 'Notes');
      expect(loaded.splashBackgroundColor, '#ffffff');
      expect(loaded.iconBytes, png);
      expect(loaded.splashBytes, isNull);
    });

    test('does not download images the manifest already embedded', () async {
      server.listen((request) {
        fail('unexpected request ${request.uri}');
      });
      final png = base64Decode(_pngBase64);
      final loaded = await loader.loadLaunchImages(
        ProjectLaunchMetadata(
          appName: 'Notes',
          iconUrl: 'http://127.0.0.1:${server.port}/icon.png',
          splashUrl: 'http://127.0.0.1:${server.port}/splash.png',
          iconBytes: png,
          splashBytes: png,
        ),
      );

      expect(loaded.iconBytes, png);
      expect(loaded.splashBytes, png);
    });

    test('keeps metadata when the image host is down', () async {
      final loaded = await loader.loadLaunchImages(
        const ProjectLaunchMetadata(
          appName: 'Notes',
          iconUrl: 'http://127.0.0.1:1/icon.png',
          splashUrl: 'http://127.0.0.1:1/splash.png',
        ),
        timeout: const Duration(milliseconds: 200),
      );

      expect(loaded.appName, 'Notes');
      expect(loaded.iconBytes, isNull);
      expect(loaded.splashBytes, isNull);
    });
  });

  test('looksLikeLaunchImage rejects svg and accepts png magic', () {
    expect(
      BundleLoader.looksLikeLaunchImage(
        [0x3C, 0x73, 0x76, 0x67],
        contentType: 'image/svg+xml',
      ),
      isFalse,
    );
    expect(
      BundleLoader.looksLikeLaunchImage(const [
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
      ]),
      isTrue,
    );
  });
}
