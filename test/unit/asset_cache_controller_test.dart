import 'dart:async';
import 'dart:io';

import 'package:dartnative_go/src/runner/app_cache.dart';
import 'package:dartnative_go/src/runner/asset_cache_controller.dart';
import 'package:dartnative_go/src/runner/bundle_loader.dart';
import 'package:test/test.dart';

/// A tiny asset server that supports ETag revalidation and counts requests.
class _FakeAssetServer {
  HttpServer? _server;
  int port = 0;

  /// path → bytes currently served.
  final Map<String, List<int>> files = {};

  /// path → ETag currently served.
  final Map<String, String> etags = {};

  /// Every request path (with query) the server saw.
  final List<String> requests = [];

  /// Every `If-None-Match` header the server received.
  final List<String?> ifNoneMatchHeaders = [];

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    port = _server!.port;
    _server!.listen((request) async {
      final path = request.uri.path.replaceFirst(RegExp(r'^/'), '');
      requests.add(request.uri.toString());
      final bytes = files[path];
      if (bytes == null) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      final etag = etags[path];
      final ifNoneMatch = request.headers.value(HttpHeaders.ifNoneMatchHeader);
      if (ifNoneMatch != null) ifNoneMatchHeaders.add(ifNoneMatch);
      if (etag != null && ifNoneMatch == etag) {
        request.response
          ..statusCode = HttpStatus.notModified
          ..headers.set(HttpHeaders.etagHeader, etag);
        await request.response.close();
        return;
      }
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentLength = bytes.length;
      if (etag != null) {
        request.response.headers.set(HttpHeaders.etagHeader, etag);
      }
      request.response.add(bytes);
      await request.response.close();
    });
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }
}

void main() {
  group('AssetCacheController', () {
    late Directory tmp;
    late AppCache cache;
    late BundleLoader loader;
    late _FakeAssetServer server;
    late String serverUrl;

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('dngo_asset_controller_');
      cache = await AppCache.create(tmp);
      loader = BundleLoader();
      server = _FakeAssetServer();
      await server.start();
      serverUrl = 'http://127.0.0.1:${server.port}';
      server.files['assets/logo.png'] = [1, 2, 3];
      server.etags['assets/logo.png'] = 'etag-1';
    });

    tearDown(() async {
      await server.stop();
      loader.close();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('a version hit is served from disk without a request', () async {
      await cache.saveAsset(
        serverUrl,
        'assets/logo.png',
        [1, 2, 3],
        etag: 'etag-1',
        version: 'hash-1',
      );
      final controller = AssetCacheController(
        cache: cache,
        loader: loader,
        serverUrl: serverUrl,
        versions: const {'assets/logo.png': 'hash-1'},
        etags: const {'assets/logo.png': 'etag-1'},
      );

      final entry = await controller.ensure('assets/logo.png');

      expect(entry, isNotNull);
      expect(entry!.fromCache, isTrue);
      expect(entry.downloaded, isFalse);
      expect(server.requests, isEmpty, reason: 'no HTTP request is needed');
    });

    test('a changed version re-downloads the asset', () async {
      await cache.saveAsset(
        serverUrl,
        'assets/logo.png',
        [7, 7, 7],
        etag: 'etag-1',
        version: 'hash-1',
      );
      server.files['assets/logo.png'] = [1, 2, 3];
      final controller = AssetCacheController(
        cache: cache,
        loader: loader,
        serverUrl: serverUrl,
        versions: const {'assets/logo.png': 'hash-2'},
        etags: const {'assets/logo.png': 'etag-1'},
      );

      final entry = await controller.ensure('assets/logo.png');

      expect(entry!.downloaded, isTrue);
      expect(server.requests, isNotEmpty);
      expect(
        server.requests.first,
        contains('v=hash-2'),
        reason: 'the versioned URL makes the asset immutable',
      );
      expect(
        server.ifNoneMatchHeaders,
        isEmpty,
        reason: 'a changed hash must not revalidate against the stale ETag',
      );
      expect(
        cache.getCachedAssetVersion(serverUrl, 'assets/logo.png'),
        'hash-2',
      );
      expect(
        File(
          '${tmp.path}/${AppCache.urlToKey(serverUrl)}/assets/logo.png',
        ).readAsBytesSync(),
        [1, 2, 3],
      );
    });

    test('a 304 keeps the cached file and refreshes its etag', () async {
      await cache.saveAsset(
        serverUrl,
        'assets/logo.png',
        [1, 2, 3],
        etag: 'etag-1',
      );
      final controller = AssetCacheController(
        cache: cache,
        loader: loader,
        serverUrl: serverUrl,
        etags: const {'assets/logo.png': 'etag-1'},
      );

      final entry = await controller.ensure('assets/logo.png');

      expect(entry!.revalidated, isTrue);
      expect(entry.downloaded, isFalse);
      expect(entry.file, isNotNull);
      expect(server.ifNoneMatchHeaders, contains('etag-1'));
    });

    test('concurrent requests for the same asset share one download', () async {
      final controller = AssetCacheController(
        cache: cache,
        loader: loader,
        serverUrl: serverUrl,
        versions: const {'assets/logo.png': 'hash-1'},
      );

      final entries = await Future.wait([
        controller.ensure('assets/logo.png'),
        controller.ensure('assets/logo.png'),
        controller.ensure('assets/logo.png'),
      ]);

      expect(entries.every((e) => e != null), isTrue);
      expect(
        server.requests.length,
        equals(1),
        reason: 'the in-flight future is shared by every caller',
      );
    });

    test('sync downloads a set of assets and reports stats', () async {
      server.files['assets/a.txt'] = [1];
      server.files['assets/b.txt'] = [2];
      final controller = AssetCacheController(
        cache: cache,
        loader: loader,
        serverUrl: serverUrl,
      );

      final entries = await controller.sync([
        'assets/a.txt',
        'assets/b.txt',
      ]);

      expect(entries.length, equals(2));
      expect(controller.stats.count, equals(2));
      expect(controller.stats.bytes, equals(2));
    });
  });
}
