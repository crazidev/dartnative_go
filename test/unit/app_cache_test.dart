import 'dart:io';

import 'package:dartnative_go/src/runner/app_cache.dart';
import 'package:dartnative_go/src/runner/bundle_loader.dart';
import 'package:test/test.dart';

void main() {
  group('AppCache advanced asset cache', () {
    late Directory tmp;
    late AppCache cache;
    const serverUrl = 'http://127.0.0.1:4173';

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('dngo_app_cache_');
      cache = await AppCache.create(tmp);
    });

    tearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('stores a content version and a checksum', () async {
      await cache.saveAsset(
        serverUrl,
        'assets/logo.png',
        [1, 2, 3, 4],
        etag: 'etag-1',
        version: 'hash-1',
      );

      expect(
        cache.getCachedAssetVersion(serverUrl, 'assets/logo.png'),
        'hash-1',
      );
      expect(cache.getCachedAssetEtag(serverUrl, 'assets/logo.png'), 'etag-1');
      expect(cache.verifyCachedAsset(serverUrl, 'assets/logo.png'), isTrue);
    });

    test('a version mismatch is a cache miss', () async {
      await cache.saveAsset(
        serverUrl,
        'assets/logo.png',
        [1, 2, 3],
        version: 'hash-1',
      );

      expect(
        cache.getCachedAssetFile(
          serverUrl,
          'assets/logo.png',
          expectedVersion: 'hash-1',
        ),
        isNotNull,
        reason: 'the same hash must reuse the cached file',
      );
      expect(
        cache.getCachedAssetFile(
          serverUrl,
          'assets/logo.png',
          expectedVersion: 'hash-2',
        ),
        isNull,
        reason: 'a changed hash must not serve stale bytes',
      );
      expect(
        cache.isAssetCurrent(serverUrl, 'assets/logo.png', 'hash-1'),
        isTrue,
      );
      expect(
        cache.isAssetCurrent(serverUrl, 'assets/logo.png', 'hash-2'),
        isFalse,
      );
    });

    test('a corrupted cache entry is detected and dropped', () async {
      final file = await cache.saveAsset(
        serverUrl,
        'assets/logo.png',
        [1, 2, 3],
        version: 'hash-1',
      );
      expect(file, isNotNull);
      file!.writeAsBytesSync([9, 9, 9]);

      expect(cache.verifyCachedAsset(serverUrl, 'assets/logo.png'), isFalse);
      expect(file.existsSync(), isFalse, reason: 'the corrupt file is removed');
    });

    test('hash changes invalidate the cached asset', () async {
      await cache.saveAsset(serverUrl, 'assets/a.png', [1], version: 'v1');
      await cache.saveAsset(serverUrl, 'assets/b.png', [2], version: 'v1');

      final invalidated = await cache.invalidateStaleAssets(
        serverUrl,
        const {'assets/a.png': 'v2', 'assets/b.png': 'v1'},
        serverVersions: const {'assets/a.png': 'v2', 'assets/b.png': 'v1'},
      );

      expect(invalidated, contains('assets/a.png'));
      expect(invalidated, isNot(contains('assets/b.png')));
      expect(cache.getCachedAssetFile(serverUrl, 'assets/a.png'), isNull);
      expect(cache.getCachedAssetFile(serverUrl, 'assets/b.png'), isNotNull);
    });

    test('least-recently-used assets are evicted to fit the budget', () async {
      await cache.saveAsset(serverUrl, 'assets/old.png', [1, 1, 1, 1]);
      await cache.saveAsset(serverUrl, 'assets/new.png', [2, 2, 2, 2]);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await cache.touchAsset(serverUrl, 'assets/new.png');

      final evicted = await cache.evictAssetsToLimit(
        serverUrl,
        maxBytes: 5,
      );

      expect(evicted, contains('assets/old.png'));
      expect(evicted, isNot(contains('assets/new.png')));
      expect(cache.getCachedAssetFile(serverUrl, 'assets/old.png'), isNull);
      expect(cache.getCachedAssetFile(serverUrl, 'assets/new.png'), isNotNull);
    });

    test('reports cached asset count and bytes', () async {
      await cache.saveAsset(serverUrl, 'assets/a.png', [1, 2, 3]);
      await cache.saveAsset(serverUrl, 'assets/b.png', [1, 2]);

      final stats = cache.assetCacheStats(serverUrl);
      expect(stats.count, equals(2));
      expect(stats.bytes, equals(5));
    });

    test('a cached bundle never persists AST bytes', () async {
      final bundle = ProjectBundle(
        appName: 'Preview App',
        serverUrl: serverUrl,
        sources: const {'main.dart': 'void main() {}'},
        entrypointCode: 'void main() {}',
        entrypointLibrary: 'main.dart',
        astBytes: [1, 2, 3, 4],
      );

      await cache.saveBundle(bundle);

      final dir = Directory(
        '${tmp.path}/${AppCache.urlToKey(serverUrl)}',
      );
      expect(
        File('${dir.path}/guest.ast').existsSync(),
        isFalse,
        reason: 'a cached AST could shadow a rebuilt bundle',
      );
      expect(File('${dir.path}/sources.json').existsSync(), isTrue);

      final loaded = await cache.loadBundle(serverUrl);
      expect(loaded, isNotNull);
      expect(
        loaded!.astBytes,
        isNull,
        reason: 'AST bytes are always fetched from the server',
      );
      expect(loaded.sources['main.dart'], isNotNull);
    });
  });
}
