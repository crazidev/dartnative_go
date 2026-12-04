import 'dart:async';
import 'dart:io';

import 'app_cache.dart';
import 'bundle_loader.dart';
import 'logger.dart';

/// One asset resolved by [AssetCacheController].
class AssetCacheEntry {
  final String path;

  /// On-disk file after the operation (null when the fetch failed).
  final File? file;

  /// Bytes, present only when the asset was downloaded this call.
  final List<int>? bytes;

  /// True when the file was already current on disk (no HTTP request).
  final bool fromCache;

  /// True when the server answered `304 Not Modified`.
  final bool revalidated;

  /// True when bytes were downloaded and written.
  final bool downloaded;

  /// Content version (hash) used for this asset, if known.
  final String? version;

  const AssetCacheEntry({
    required this.path,
    this.file,
    this.bytes,
    this.fromCache = false,
    this.revalidated = false,
    this.downloaded = false,
    this.version,
  });

  bool get isUsable => file != null || (bytes != null && bytes!.isNotEmpty);
}

/// Version-aware, deduplicated, integrity-checked guest asset cache.
///
/// Layers on [AppCache] + [BundleLoader]:
///
/// * **Version aware** — a cached file is reused only when its content hash
///   matches `manifest.assetHashes`; otherwise it revalidates with
///   `If-None-Match` and refreshes on `304`.
/// * **Deduplicated** — concurrent requests for the same path share one
///   in-flight future.
/// * **Integrity checked** — a cached file whose SHA-256 no longer matches is
///   discarded and re-downloaded.
/// * **Bounded** — [evict] trims the least-recently-used assets to [maxBytes].
class AssetCacheController {
  final AppCache cache;
  final BundleLoader loader;
  final String serverUrl;
  final int maxBytes;

  /// path → content hash advertised by the server.
  final Map<String, String> versions;

  /// path → ETag advertised by the server (dev-server mode).
  final Map<String, String> etags;

  final Map<String, Future<AssetCacheEntry?>> _inFlight = {};

  AssetCacheController({
    required this.cache,
    required this.loader,
    required this.serverUrl,
    this.maxBytes = kDefaultAssetCacheMaxBytes,
    Map<String, String> versions = const {},
    Map<String, String> etags = const {},
  }) : versions = Map<String, String>.of(versions),
       etags = Map<String, String>.of(etags);

  factory AssetCacheController.forBundle(
    AppCache cache,
    BundleLoader loader,
    ProjectBundle bundle, {
    int maxBytes = kDefaultAssetCacheMaxBytes,
  }) {
    return AssetCacheController(
      cache: cache,
      loader: loader,
      serverUrl: bundle.serverUrl,
      maxBytes: maxBytes,
      versions: bundle.assetHashes,
      etags: bundle.assetEtags,
    );
  }

  /// Ensures [assetPath] is cached and current.
  ///
  /// Never throws: a failed fetch yields an entry with a null [file] so the
  /// caller can fall back to the network path.
  Future<AssetCacheEntry?> ensure(String assetPath) {
    final existing = _inFlight[assetPath];
    if (existing != null) return existing;
    final future = _ensure(assetPath).whenComplete(() {
      _inFlight.remove(assetPath);
    });
    _inFlight[assetPath] = future;
    return future;
  }

  Future<AssetCacheEntry?> _ensure(String assetPath) async {
    final version = versions[assetPath];
    final cachedVersion = cache.getCachedAssetVersion(serverUrl, assetPath);
    final cachedFile = cache.getCachedAssetFile(serverUrl, assetPath);
    final hasVersion = version != null && version.isNotEmpty;
    final versionMatches = hasVersion && cachedVersion == version;

    // 1. Fast path: the cached copy is current and passes its checksum.
    if (versionMatches &&
        cachedFile != null &&
        cache.verifyCachedAsset(serverUrl, assetPath)) {
      await cache.touchAsset(serverUrl, assetPath);
      return AssetCacheEntry(
        path: assetPath,
        file: cachedFile,
        fromCache: true,
        version: version,
      );
    }

    // 2. Decide between revalidation and a full download.
    //
    // * A **changed content hash** means the bytes differ — the old ETag
    //   describes different content, so it must not be sent (a 304 would pin
    //   the stale file to the new version).
    // * Without a hash (dev server), the cached **ETag** revalidates: a `304`
    //   keeps the file on disk.
    // * A **failed checksum** means the local copy is suspect — download again.
    final corrupt =
        cachedFile != null && !cache.verifyCachedAsset(serverUrl, assetPath);
    final cachedEtag = cache.getCachedAssetEtag(serverUrl, assetPath);
    final canRevalidate =
        !hasVersion && !corrupt && cachedEtag != null && cachedEtag.isNotEmpty;
    final result = await loader.fetchAssetBytes(
      serverUrl,
      assetPath,
      ifNoneMatch: canRevalidate ? cachedEtag : null,
      version: version,
    );

    if (result.notModified) {
      final file = cache.getCachedAssetFile(serverUrl, assetPath);
      if (file != null) {
        await cache.markAssetValid(
          serverUrl,
          assetPath,
          etag: result.etag ?? cachedEtag,
          version: version,
        );
        return AssetCacheEntry(
          path: assetPath,
          file: file,
          revalidated: true,
          version: version,
        );
      }
      // A 304 without a file means the cache lied; fall through to a fetch.
    }

    final bytes = result.bytes;
    if (bytes == null || bytes.isEmpty) {
      return AssetCacheEntry(path: assetPath, version: version);
    }
    final file = await cache.saveAsset(
      serverUrl,
      assetPath,
      bytes,
      etag: result.etag ?? etags[assetPath],
      version: version,
    );
    return AssetCacheEntry(
      path: assetPath,
      file: file,
      bytes: bytes,
      downloaded: true,
      version: version,
    );
  }

  /// Ensures every path in [paths] is cached, at most [concurrency] at a time.
  Future<List<AssetCacheEntry>> sync(
    Iterable<String> paths, {
    int concurrency = 6,
  }) async {
    final queue = paths.toSet().toList();
    final results = <AssetCacheEntry>[];
    var next = 0;

    Future<void> worker() async {
      while (true) {
        final index = next++;
        if (index >= queue.length) return;
        final entry = await ensure(queue[index]);
        if (entry != null && entry.isUsable) results.add(entry);
      }
    }

    final workers = <Future<void>>[
      for (var i = 0; i < concurrency && i < queue.length; i++) worker(),
    ];
    await Future.wait(workers);
    return results;
  }

  /// Trims the cache to [maxBytes] (LRU). Returns the evicted asset paths.
  Future<List<String>> evict() async {
    final evicted = await cache.evictAssetsToLimit(
      serverUrl,
      maxBytes: maxBytes,
    );
    if (evicted.isNotEmpty) {
      DartGoLogger.debug(
        '[AssetCache] evicted ${evicted.length} asset(s) to stay under '
        '${(maxBytes / (1024 * 1024)).toStringAsFixed(0)} MB',
      );
    }
    return evicted;
  }

  /// Cached asset count and byte total for this server.
  ({int count, int bytes}) get stats => cache.assetCacheStats(serverUrl);
}
