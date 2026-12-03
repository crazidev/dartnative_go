import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'bundle_loader.dart';
import 'logger.dart';

/// Default LRU ceiling for cached guest assets (256 MB).
const int kDefaultAssetCacheMaxBytes = 256 * 1024 * 1024;

/// On-device persistent cache for guest application bundles (enables offline mode).
class AppCache {
  final Directory cacheDir;
  Future<void> _metaQueue = Future<void>.value();

  AppCache(this.cacheDir);

  Future<T> _withMetaLock<T>(Future<T> Function() fn) {
    final next = _metaQueue.then((_) => fn());
    _metaQueue = next.then((_) {}, onError: (_) {});
    return next;
  }

  /// Creates or returns the on-device application cache root.
  static Future<AppCache> create([Directory? baseDir]) async {
    final root =
        baseDir ?? Directory('${Directory.systemTemp.path}/dn_app_cache');
    if (!root.existsSync()) {
      root.createSync(recursive: true);
    }
    return AppCache(root);
  }

  /// Generates a filesystem-safe directory name for a given server URL.
  static String urlToKey(String serverUrl) {
    final normalized = BundleLoader.normalizeUrl(serverUrl);
    final sanitized = normalized
        .replaceAll(RegExp(r'^https?:\/\/'), '')
        .replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');
    final hash = normalized.codeUnits
        .fold<int>(5381, (h, c) => ((h << 5) + h) + c)
        .toRadixString(16);
    return '${sanitized}_$hash';
  }

  Directory _dirForUrl(String serverUrl) {
    final key = urlToKey(serverUrl);
    return Directory(p.join(cacheDir.path, key));
  }

  /// Saves a complete [ProjectBundle] to disk for offline execution.
  /// Incremental patches are ignored to avoid corrupting the full base bundle.
  ///
  /// AST bytes are intentionally **not** persisted: a cached `guest.ast` can
  /// shadow a rebuilt bundle and run stale code. The interpreter always fetches
  /// the AST from the server; only sources/fonts/assets are cached offline.
  Future<void> saveBundle(ProjectBundle bundle) async {
    if (bundle.isPatch) return;
    try {
      final dir = _dirForUrl(bundle.serverUrl);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }

      final metaFile = File(p.join(dir.path, 'meta.json'));
      final meta = {
        'appName': bundle.appName,
        'appVersion': bundle.appVersion,
        'splashUrl': bundle.splashUrl,
        'iconUrl': bundle.iconUrl,
        'splashBackgroundColor': bundle.splashBackgroundColor,
        'splashBackgroundColorDark': bundle.splashBackgroundColorDark,
        'serverUrl': bundle.serverUrl,
        'entrypointLibrary': bundle.entrypointLibrary,
        'entrypointCode': bundle.entrypointCode,
        'breakpoints': bundle.breakpoints,
        'assets': bundle.assets,
        'assetEtags': bundle.assetEtags,
        'assetHashes': bundle.assetHashes,
        'astEntryPoint': bundle.astEntryPoint,
        'astModuleFingerprints': bundle.astModuleFingerprints,
        'hasAst': bundle.hasAst,
        'savedAt': DateTime.now().toIso8601String(),
      };
      await metaFile.writeAsString(jsonEncode(meta));

      // Sources (for source mode)
      final sourcesFile = File(p.join(dir.path, 'sources.json'));
      if (bundle.sources.isNotEmpty) {
        await sourcesFile.writeAsString(jsonEncode(bundle.sources));
      }

      // Drop any legacy cached AST from an older build: it must never be
      // replayed over a freshly built bundle.
      final astFile = File(p.join(dir.path, 'guest.ast'));
      if (astFile.existsSync()) {
        try {
          astFile.deleteSync();
        } catch (_) {}
      }

      DartGoLogger.info(
        'AppCache: cached bundle for "${bundle.appName}" (${bundle.serverUrl})',
      );
    } catch (e) {
      DartGoLogger.warn('AppCache: failed to save bundle: $e');
    }
  }

  /// Loads a cached [ProjectBundle] for the given [serverUrl] if available.
  Future<ProjectBundle?> loadBundle(String serverUrl) async {
    try {
      final dir = _dirForUrl(serverUrl);
      if (!dir.existsSync()) return null;

      final metaFile = File(p.join(dir.path, 'meta.json'));
      if (!metaFile.existsSync()) return null;

      final metaJson = jsonDecode(await metaFile.readAsString());
      if (metaJson is! Map<String, dynamic>) return null;

      Map<String, String> sources = const {};
      final sourcesFile = File(p.join(dir.path, 'sources.json'));
      if (sourcesFile.existsSync()) {
        final decodedSources = jsonDecode(await sourcesFile.readAsString());
        if (decodedSources is Map) {
          sources = decodedSources.map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          );
        }
      }

      // AST bytes are never loaded from disk — always fetched from the server
      // so a cached bundle can't shadow a rebuild.
      const List<int>? astBytes = null;

      final rawBreakpoints = metaJson['breakpoints'];
      final breakpoints = <Map<String, dynamic>>[];
      if (rawBreakpoints is List) {
        for (final bp in rawBreakpoints) {
          if (bp is Map) breakpoints.add(Map<String, dynamic>.from(bp));
        }
      }

      final rawAssets = metaJson['assets'];
      final assets = <String>[];
      if (rawAssets is List) {
        for (final a in rawAssets) {
          if (a != null) assets.add(a.toString());
        }
      }

      final rawModuleFps = metaJson['astModuleFingerprints'];
      final astModuleFingerprints = <String, String>{};
      if (rawModuleFps is Map) {
        rawModuleFps.forEach(
          (k, v) => astModuleFingerprints[k.toString()] = v.toString(),
        );
      }

      final rawAssetEtags = metaJson['assetEtags'];
      final assetEtags = <String, String>{};
      if (rawAssetEtags is Map) {
        rawAssetEtags.forEach(
          (k, v) => assetEtags[k.toString()] = v.toString(),
        );
      }

      final rawAssetHashes = metaJson['assetHashes'];
      final assetHashes = <String, String>{};
      if (rawAssetHashes is Map) {
        rawAssetHashes.forEach(
          (k, v) => assetHashes[k.toString()] = v.toString(),
        );
      }

      return ProjectBundle(
        appName: metaJson['appName']?.toString() ?? 'DartNative App',
        appVersion: metaJson['appVersion']?.toString(),
        splashUrl: metaJson['splashUrl']?.toString(),
        iconUrl: metaJson['iconUrl']?.toString(),
        splashBackgroundColor: metaJson['splashBackgroundColor']?.toString(),
        splashBackgroundColorDark: metaJson['splashBackgroundColorDark']
            ?.toString(),
        serverUrl:
            metaJson['serverUrl']?.toString() ??
            BundleLoader.normalizeUrl(serverUrl),
        sources: sources,
        entrypointCode: metaJson['entrypointCode']?.toString() ?? '',
        entrypointLibrary:
            metaJson['entrypointLibrary']?.toString() ?? 'main.dart',
        breakpoints: breakpoints,
        assets: assets,
        assetEtags: assetEtags,
        assetHashes: assetHashes,
        astBytes: astBytes,
        isPatch: false,
        astEntryPoint: metaJson['astEntryPoint']?.toString(),
        astModuleFingerprints: astModuleFingerprints,
      );
    } catch (e) {
      DartGoLogger.warn('AppCache: failed to load cached bundle: $e');
      return null;
    }
  }

  /// Whether a cached bundle exists for the given [serverUrl].
  bool hasBundle(String serverUrl) {
    final dir = _dirForUrl(serverUrl);
    if (!dir.existsSync()) return false;
    final metaFile = File(p.join(dir.path, 'meta.json'));
    return metaFile.existsSync();
  }

  /// Removes cached bundle for a specific [serverUrl].
  Future<void> removeBundle(String serverUrl) async {
    try {
      final dir = _dirForUrl(serverUrl);
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    } catch (_) {}
  }

  /// Clears all cached application bundles.
  Future<void> clearAll() async {
    try {
      if (cacheDir.existsSync()) {
        for (final entity in cacheDir.listSync()) {
          try {
            entity.deleteSync(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  /// Computes the total byte size of cached application bundles.
  int getCacheSizeBytes() {
    if (!cacheDir.existsSync()) return 0;
    int total = 0;
    try {
      for (final entity in cacheDir.listSync(recursive: true)) {
        if (entity is File) {
          total += entity.lengthSync();
        }
      }
    } catch (_) {}
    return total;
  }

  /// Formatted human-readable cache size.
  String getFormattedCacheSize() {
    final bytes = getCacheSizeBytes();
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  /// Returns the number of cached application bundles.
  int getCachedBundleCount() {
    if (!cacheDir.existsSync()) return 0;
    int count = 0;
    try {
      for (final entity in cacheDir.listSync()) {
        if (entity is Directory) {
          final meta = File(p.join(entity.path, 'meta.json'));
          if (meta.existsSync()) count++;
        }
      }
    } catch (_) {}
    return count;
  }

  // ---------------------------------------------------------------------------
  // Font & Asset Disk Caching + Reinvalidation
  // ---------------------------------------------------------------------------

  static String _normalizeAssetPath(String assetPath) {
    var clean = assetPath.trim().replaceAll(r'\', '/');
    while (clean.startsWith('/')) {
      clean = clean.substring(1);
    }
    if (!clean.startsWith('assets/')) {
      clean = 'assets/$clean';
    }
    return clean;
  }

  static String _safeFontFileName(String family, String ext) {
    final sanitized = family.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');
    final suffix = ext.startsWith('.') ? ext : '.$ext';
    return '$sanitized$suffix';
  }

  Map<String, dynamic> _readJsonMap(File file) {
    if (!file.existsSync()) return {};
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return {};
  }

  /// Returns the cached font [File] for [family] if present on disk and
  /// (when [expectedEtag] is provided) its stored ETag matches.
  File? getCachedFontFile(
    String serverUrl,
    String family, {
    String? expectedEtag,
  }) {
    final dir = _dirForUrl(serverUrl);
    final meta = _readJsonMap(File(p.join(dir.path, 'fonts_meta.json')));
    final entry = meta[family.trim()];
    if (entry is! Map) return null;
    if (expectedEtag != null &&
        expectedEtag.isNotEmpty &&
        entry['etag']?.toString() != expectedEtag) {
      return null;
    }
    final fileName = entry['fileName']?.toString();
    if (fileName == null || fileName.isEmpty) return null;
    final file = File(p.join(dir.path, 'fonts', fileName));
    return file.existsSync() ? file : null;
  }

  /// Stored ETag for cached [family] (for `If-None-Match` revalidation).
  String? getCachedFontEtag(String serverUrl, String family) {
    final dir = _dirForUrl(serverUrl);
    final meta = _readJsonMap(File(p.join(dir.path, 'fonts_meta.json')));
    final entry = meta[family.trim()];
    if (entry is! Map) return null;
    return entry['etag']?.toString();
  }

  /// Persists downloaded font [bytes] for [family] under the server's cache
  /// directory along with its [etag]. Returns the saved [File].
  Future<File?> saveFont(
    String serverUrl,
    String family,
    List<int> bytes, {
    String? etag,
    String ext = '.ttf',
  }) async {
    try {
      final dir = _dirForUrl(serverUrl);
      final fontsDir = Directory(p.join(dir.path, 'fonts'));
      if (!fontsDir.existsSync()) fontsDir.createSync(recursive: true);

      final fileName = _safeFontFileName(family, ext);
      final file = File(p.join(fontsDir.path, fileName));
      await file.writeAsBytes(bytes, flush: true);

      await _withMetaLock(() async {
        final metaFile = File(p.join(dir.path, 'fonts_meta.json'));
        final meta = _readJsonMap(metaFile);
        meta[family.trim()] = {
          'fileName': fileName,
          if (etag != null && etag.isNotEmpty) 'etag': etag,
          'size': bytes.length,
          'savedAt': DateTime.now().toIso8601String(),
        };
        await metaFile.writeAsString(jsonEncode(meta));
      });
      return file;
    } catch (e) {
      DartGoLogger.warn('AppCache: failed to save font "$family": $e');
      return null;
    }
  }

  /// Invalidates and removes cached font [family] from disk.
  Future<void> invalidateFont(String serverUrl, String family) async {
    try {
      final dir = _dirForUrl(serverUrl);
      final metaFile = File(p.join(dir.path, 'fonts_meta.json'));
      final meta = _readJsonMap(metaFile);
      final entry = meta.remove(family.trim());
      if (entry is Map) {
        final fileName = entry['fileName']?.toString();
        if (fileName != null) {
          final f = File(p.join(dir.path, 'fonts', fileName));
          if (f.existsSync()) f.deleteSync();
        }
      }
      await metaFile.writeAsString(jsonEncode(meta));
    } catch (_) {}
  }

  /// Returns a cached asset [File] for [assetPath] if present on disk.
  ///
  /// When [expectedVersion] is provided, a cached copy whose stored version
  /// (content hash) differs is treated as a miss, so a rebuilt preview never
  /// serves stale bytes even if the file's mtime was preserved.
  File? getCachedAssetFile(
    String serverUrl,
    String assetPath, {
    String? expectedVersion,
  }) {
    final norm = _normalizeAssetPath(assetPath);
    if (norm.contains('..')) return null;
    final dir = _dirForUrl(serverUrl);
    final file = File(p.join(dir.path, norm));
    if (!file.existsSync()) return null;
    if (expectedVersion != null && expectedVersion.isNotEmpty) {
      final stored = getCachedAssetVersion(serverUrl, assetPath);
      if (stored != null && stored != expectedVersion) return null;
    }
    return file;
  }

  /// Stored content version (hash) for a cached asset, if any.
  String? getCachedAssetVersion(String serverUrl, String assetPath) {
    final norm = _normalizeAssetPath(assetPath);
    final dir = _dirForUrl(serverUrl);
    final meta = _readJsonMap(File(p.join(dir.path, 'assets_meta.json')));
    final entry = meta[norm];
    if (entry is! Map) return null;
    return entry['version']?.toString() ?? entry['etag']?.toString();
  }

  /// Whether the cached copy of [assetPath] matches [version].
  bool isAssetCurrent(String serverUrl, String assetPath, String? version) {
    if (version == null || version.isEmpty) {
      return getCachedAssetFile(serverUrl, assetPath) != null;
    }
    return getCachedAssetFile(
          serverUrl,
          assetPath,
          expectedVersion: version,
        ) !=
        null;
  }

  /// Records an access for LRU eviction. Best-effort and never throws.
  Future<void> touchAsset(String serverUrl, String assetPath) async {
    final norm = _normalizeAssetPath(assetPath);
    if (norm.contains('..')) return;
    try {
      final dir = _dirForUrl(serverUrl);
      await _withMetaLock(() async {
        final metaFile = File(p.join(dir.path, 'assets_meta.json'));
        final meta = _readJsonMap(metaFile);
        final entry = meta[norm];
        if (entry is! Map) return;
        entry['lastAccess'] = DateTime.now().millisecondsSinceEpoch;
        await metaFile.writeAsString(jsonEncode(meta));
      });
    } catch (_) {}
  }

  /// Re-reads a cached asset and verifies it against its stored SHA-256.
  ///
  /// Returns false (and deletes the corrupt file) on a mismatch, so the caller
  /// re-downloads instead of rendering garbage.
  bool verifyCachedAsset(String serverUrl, String assetPath) {
    final norm = _normalizeAssetPath(assetPath);
    final dir = _dirForUrl(serverUrl);
    final meta = _readJsonMap(File(p.join(dir.path, 'assets_meta.json')));
    final entry = meta[norm];
    if (entry is! Map) return false;
    final expected = entry['sha256']?.toString();
    if (expected == null || expected.isEmpty) return true;
    final file = File(p.join(dir.path, norm));
    if (!file.existsSync()) return false;
    try {
      final actual = sha256.convert(file.readAsBytesSync()).toString();
      if (actual == expected) return true;
      file.deleteSync();
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Evicts least-recently-used assets until the cache fits in [maxBytes].
  ///
  /// Returns the evicted asset paths. Meta entries are removed with the files
  /// so a later `getCachedAssetFile` correctly reports a miss.
  Future<List<String>> evictAssetsToLimit(
    String serverUrl, {
    int maxBytes = kDefaultAssetCacheMaxBytes,
  }) async {
    final evicted = <String>[];
    if (maxBytes <= 0) return evicted;
    try {
      final dir = _dirForUrl(serverUrl);
      final metaFile = File(p.join(dir.path, 'assets_meta.json'));
      final meta = _readJsonMap(metaFile);
      if (meta.isEmpty) return evicted;

      final entries = <({String path, int size, int access})>[];
      var total = 0;
      for (final entry in meta.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        final size = int.tryParse('${value['size'] ?? 0}') ?? 0;
        final access =
            int.tryParse('${value['lastAccess'] ?? value['savedAt'] ?? 0}') ??
            0;
        entries.add((path: entry.key, size: size, access: access));
        total += size;
      }
      if (total <= maxBytes) return evicted;

      entries.sort((a, b) => a.access.compareTo(b.access));
      for (final e in entries) {
        if (total <= maxBytes) break;
        evicted.add(e.path);
        total -= e.size;
        final file = File(p.join(dir.path, e.path));
        if (file.existsSync()) {
          try {
            file.deleteSync();
          } catch (_) {}
        }
        meta.remove(e.path);
      }
      if (evicted.isNotEmpty) {
        await metaFile.writeAsString(jsonEncode(meta));
      }
    } catch (_) {}
    return evicted;
  }

  /// Cached asset counts and bytes for a server.
  ({int count, int bytes}) assetCacheStats(String serverUrl) {
    final dir = _dirForUrl(serverUrl);
    final meta = _readJsonMap(File(p.join(dir.path, 'assets_meta.json')));
    var count = 0;
    var bytes = 0;
    for (final value in meta.values) {
      if (value is! Map) continue;
      count++;
      bytes += int.tryParse('${value['size'] ?? 0}') ?? 0;
    }
    return (count: count, bytes: bytes);
  }

  /// Stored ETag for a cached asset (for `If-None-Match` revalidation).
  String? getCachedAssetEtag(String serverUrl, String assetPath) {
    final norm = _normalizeAssetPath(assetPath);
    final dir = _dirForUrl(serverUrl);
    final meta = _readJsonMap(File(p.join(dir.path, 'assets_meta.json')));
    final entry = meta[norm];
    if (entry is! Map) return null;
    return entry['etag']?.toString();
  }

  /// Persists downloaded asset [bytes] for [assetPath] along with its [etag].
  Future<File?> saveAsset(
    String serverUrl,
    String assetPath,
    List<int> bytes, {
    String? etag,
    String? version,
  }) async {
    try {
      final norm = _normalizeAssetPath(assetPath);
      if (norm.contains('..')) return null;
      final dir = _dirForUrl(serverUrl);
      final file = File(p.join(dir.path, norm));
      if (!file.parent.existsSync()) file.parent.createSync(recursive: true);
      await file.writeAsBytes(bytes, flush: true);

      final digest = sha256.convert(bytes).toString();
      await _withMetaLock(() async {
        final metaFile = File(p.join(dir.path, 'assets_meta.json'));
        final meta = _readJsonMap(metaFile);
        final now = DateTime.now().millisecondsSinceEpoch;
        meta[norm] = {
          if (etag != null && etag.isNotEmpty) 'etag': etag,
          if (version != null && version.isNotEmpty) 'version': version,
          'sha256': digest,
          'size': bytes.length,
          'savedAt': DateTime.now().toIso8601String(),
          'lastAccess': now,
        };
        await metaFile.writeAsString(jsonEncode(meta));
      });
      return file;
    } catch (e) {
      DartGoLogger.warn('AppCache: failed to save asset "$assetPath": $e');
      return null;
    }
  }

  /// Updates a cached asset's stored version/etag without rewriting its bytes.
  ///
  /// Used after a `304 Not Modified`: the file on disk is already correct, only
  /// its validation metadata advances.
  Future<void> markAssetValid(
    String serverUrl,
    String assetPath, {
    String? etag,
    String? version,
  }) async {
    final norm = _normalizeAssetPath(assetPath);
    if (norm.contains('..')) return;
    try {
      final dir = _dirForUrl(serverUrl);
      await _withMetaLock(() async {
        final metaFile = File(p.join(dir.path, 'assets_meta.json'));
        final meta = _readJsonMap(metaFile);
        final entry = meta[norm];
        if (entry is! Map) return;
        if (etag != null && etag.isNotEmpty) entry['etag'] = etag;
        if (version != null && version.isNotEmpty) entry['version'] = version;
        entry['lastAccess'] = DateTime.now().millisecondsSinceEpoch;
        await metaFile.writeAsString(jsonEncode(meta));
      });
    } catch (_) {}
  }

  /// Compares cached assets against [serverEtags] (`path -> etag`). Any
  /// cached asset whose ETag changed or that was removed on the server is
  /// deleted from disk and returned so callers can evict in-memory caches.
  ///
  /// When [serverVersions] (content hashes) is supplied it wins over the ETag:
  /// a hash change invalidates even if the mtime-derived ETag happens to match.
  Future<List<String>> invalidateStaleAssets(
    String serverUrl,
    Map<String, String> serverEtags, {
    Map<String, String>? serverVersions,
  }) async {
    final invalidated = <String>[];
    try {
      final dir = _dirForUrl(serverUrl);
      final metaFile = File(p.join(dir.path, 'assets_meta.json'));
      final meta = _readJsonMap(metaFile);
      if (meta.isEmpty) return invalidated;

      final keysToRemove = <String>[];
      for (final entry in meta.entries) {
        final path = entry.key;
        final value = entry.value is Map ? entry.value as Map : const {};
        final cachedVersion = value['version']?.toString();
        final cachedEtag = value['etag']?.toString();
        final serverVersion = serverVersions?[path];
        final serverEtag = serverEtags[path];
        final changed = serverVersion != null && serverVersion.isNotEmpty
            ? cachedVersion != serverVersion
            : (serverEtag == null ||
                  (cachedEtag != null && cachedEtag != serverEtag));
        if (changed) {
          keysToRemove.add(path);
          invalidated.add(path);
          final file = File(p.join(dir.path, path));
          if (file.existsSync()) {
            try {
              file.deleteSync();
            } catch (_) {}
          }
        }
      }
      if (keysToRemove.isNotEmpty) {
        for (final k in keysToRemove) {
          meta.remove(k);
        }
        await metaFile.writeAsString(jsonEncode(meta));
      }
    } catch (_) {}
    return invalidated;
  }
}
