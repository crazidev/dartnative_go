import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

import '../interpreter/auto_import_parser.dart';
import '../launch/launch_image.dart';
import 'ast_bundle_codec.dart' show describeUnusableBundleBytes;
import 'dep_cache.dart';
import 'dep_entry.dart';
import 'logger.dart';

/// Encapsulates the loaded project metadata and virtual multi-file source map.
///
/// Dual-mode: [sources]/[entrypointCode] always populated (source default).
/// [astBytes] best-effort populated from `GET /guest.ast` when the dev server
/// has a pre-compiled bundle (see `tool/build_ast_bundle.dart` + `server.dart`).
class ProjectBundle {
  final String appName;
  final String? appVersion;
  final String? splashUrl;
  final String? iconUrl;
  final String? splashBackgroundColor;
  final String? splashBackgroundColorDark;
  final String serverUrl;
  final Map<String, String> sources;
  final String entrypointCode;
  final String entrypointLibrary;
  final List<Map<String, dynamic>> breakpoints;
  final List<String> assets;
  final Map<String, String> assetEtags;

  /// Content-addressed asset versions (`path -> hash`) from
  /// `manifest.assetHashes`. Empty on dev servers that only send `assetEtags`.
  ///
  /// A static preview appends `?v=<hash>` to asset URLs, so a matching cached
  /// file can be reused without a round-trip and a changed hash forces a
  /// revalidation even when the file's mtime happened to be preserved.
  final Map<String, String> assetHashes;

  /// On-demand icon fonts advertised by the dev server (`iconFonts` in
  /// `/manifest.json`): one entry per used family with subset + font `url`.
  /// Empty when the server predates icon-font detection.
  final List<Map<String, dynamic>> iconFonts;

  /// Hash over [iconFonts] + custom fonts; devices skip redundant font
  /// fetches when unchanged across reloads.
  final String iconFontsHash;

  /// Custom font declarations from the guest pubspec.
  final List<Map<String, dynamic>> customFonts;

  /// Raw pre-compiled `AstBundle` bytes (ZIP/gzip/JSON auto-detected by
  /// `tom_d4rt_ast` on the device). Null when server has no `/guest.ast`.
  final List<int>? astBytes;

  /// Entry function inside [astBytes] (defaults to `main`).
  final String? astEntryPoint;

  /// Dev server runs with `--profile`: the app may show the AST BUNDLE
  /// explorer in its DevTools sheet. False for older servers and for
  /// patch-only fast-path loads that skip the manifest (the app keeps the
  /// last known value, so it stays enabled once seen).
  final bool profileEnabled;

  /// Per-module content fingerprints for [astBytes] (module URI → FNV-1a hex),
  /// as reported by the dev server manifest. Empty when the server predates
  /// per-module fingerprints. Used to detect which modules changed on reload
  /// without re-hashing the whole bundle on device.
  final Map<String, String> astModuleFingerprints;

  /// Incremental delta patch bytes (from `GET /guest.ast.patch`).
  /// When present, this bundle represents a lightweight delta containing
  /// only the modified modules.
  final List<int>? astPatchBytes;

  /// Whether this bundle is an incremental patch.
  final bool isPatch;

  /// Whether an AST bundle or patch is available for opt-in testing.
  bool get hasAst =>
      (astBytes != null && astBytes!.isNotEmpty) ||
      (astPatchBytes != null && astPatchBytes!.isNotEmpty);

  const ProjectBundle({
    required this.appName,
    this.appVersion,
    this.splashUrl,
    this.iconUrl,
    this.splashBackgroundColor,
    this.splashBackgroundColorDark,
    required this.serverUrl,
    required this.sources,
    required this.entrypointCode,
    required this.entrypointLibrary,
    this.breakpoints = const [],
    this.assets = const [],
    this.assetEtags = const {},
    this.assetHashes = const {},
    this.astBytes,
    this.astPatchBytes,
    this.isPatch = false,
    this.astEntryPoint,
    this.astModuleFingerprints = const {},
    this.profileEnabled = false,
    this.iconFonts = const [],
    this.iconFontsHash = '',
    this.customFonts = const [],
  });

  /// This bundle's delta plus [previous]'s manifest metadata.
  ///
  /// The fast hot-reload path fetches `/guest.ast.patch` without
  /// `/manifest.json`, so a patch bundle has no app name, version, splash or
  /// icon. Replacing the active bundle with it would make DevTools (and any
  /// other reader of `DartGoHost.appName`) fall back to the placeholder.
  ProjectBundle withMetadataFrom(ProjectBundle previous) {
    if (!isPatch) return this;
    return ProjectBundle(
      appName: previous.appName,
      appVersion: previous.appVersion,
      splashUrl: previous.splashUrl,
      iconUrl: previous.iconUrl,
      splashBackgroundColor: previous.splashBackgroundColor,
      splashBackgroundColorDark: previous.splashBackgroundColorDark,
      serverUrl: serverUrl,
      sources: sources,
      entrypointCode: entrypointCode,
      entrypointLibrary: entrypointLibrary,
      breakpoints: breakpoints,
      assets: assets,
      assetEtags: previous.assetEtags,
      assetHashes: previous.assetHashes,
      astBytes: astBytes,
      astPatchBytes: astPatchBytes,
      isPatch: isPatch,
      astEntryPoint: astEntryPoint,
      astModuleFingerprints: astModuleFingerprints,
      profileEnabled: previous.profileEnabled,
      iconFonts: iconFonts,
      iconFontsHash: iconFontsHash,
      customFonts: customFonts,
    );
  }
}

/// Name, icon, and splash resolved from `/manifest.json` before the bundle.
///
/// A launch paints these first. [splashBytes] and [iconBytes] come from the
/// manifest's base64 fields when the server sends them, so the splash does
/// not wait on a second image request. [iconHash] and [splashHash] are the
/// content hashes clients cache against.
class ProjectLaunchMetadata {
  final String appName;
  final String? appVersion;
  final String? splashUrl;
  final String? iconUrl;
  final String? splashBackgroundColor;
  final String? splashBackgroundColorDark;
  final List<int>? splashBytes;
  final List<int>? iconBytes;
  final String? splashBase64;
  final String? iconBase64;
  final String? splashHash;
  final String? iconHash;

  const ProjectLaunchMetadata({
    required this.appName,
    this.appVersion,
    this.splashUrl,
    this.iconUrl,
    this.splashBackgroundColor,
    this.splashBackgroundColorDark,
    this.splashBytes,
    this.iconBytes,
    this.splashBase64,
    this.iconBase64,
    this.splashHash,
    this.iconHash,
  });

  bool get hasRaster =>
      (splashBytes != null && splashBytes!.isNotEmpty) ||
      (iconBytes != null && iconBytes!.isNotEmpty);

  /// Reads the branding fields [fetchBundle] uses, and nothing else.
  ///
  /// [fallbackAppName] is the name the launcher already knows (a recent
  /// project, a deep link). It is used only when the manifest omits `appName`.
  static ProjectLaunchMetadata fromManifest(
    String serverUrl,
    Map<String, dynamic> manifest, {
    String? fallbackAppName,
  }) {
    final baseUrl = BundleLoader.normalizeUrl(serverUrl);
    final rawName = manifest['appName']?.toString().trim() ?? '';
    final fallback = fallbackAppName?.trim() ?? '';
    final appName = rawName.isNotEmpty
        ? rawName
        : (fallback.isNotEmpty ? fallback : 'DartNative App');
    final hasSplash = manifest['hasSplash'] == true;
    final hasIcon = manifest['hasIcon'] == true;
    final splashImage = manifest['hasSplash'] == false
        ? null
        : decodeLaunchImage(manifest['splashBase64']?.toString());
    final iconImage = manifest['hasIcon'] == false
        ? null
        : decodeLaunchImage(manifest['iconBase64']?.toString());
    return ProjectLaunchMetadata(
      appName: appName,
      appVersion: manifest['appVersion']?.toString(),
      splashUrl: hasSplash
          ? BundleLoader.resolveManifestUrl(
              baseUrl,
              manifest['splashUrl'],
              fallback: '$baseUrl/assets/splash.png',
            )
          : null,
      iconUrl: hasIcon
          ? BundleLoader.resolveManifestUrl(
              baseUrl,
              manifest['iconUrl'],
              fallback: '$baseUrl/assets/icon.png',
            )
          : null,
      splashBackgroundColor: manifest['splashBackgroundColor']?.toString(),
      splashBackgroundColorDark: manifest['splashBackgroundColorDark']
          ?.toString(),
      splashBytes: splashImage?.bytes,
      iconBytes: iconImage?.bytes,
      splashBase64: splashImage?.base64,
      iconBase64: iconImage?.base64,
      // An empty hash is authoritative: the manifest removed that image, so
      // a cached copy must not stay on screen.
      splashHash: manifest['hasSplash'] == false
          ? ''
          : (manifest['splashHash']?.toString() ?? splashImage?.hash),
      iconHash: manifest['hasIcon'] == false
          ? ''
          : (manifest['iconHash']?.toString() ?? iconImage?.hash),
    );
  }

  ProjectLaunchMetadata withImages({
    List<int>? splashBytes,
    List<int>? iconBytes,
  }) {
    final splash = splashBytes == null
        ? null
        : embedLaunchImageBytes(splashBytes);
    final icon = iconBytes == null ? null : embedLaunchImageBytes(iconBytes);
    return ProjectLaunchMetadata(
      appName: appName,
      appVersion: appVersion,
      splashUrl: splashUrl,
      iconUrl: iconUrl,
      splashBackgroundColor: splashBackgroundColor,
      splashBackgroundColorDark: splashBackgroundColorDark,
      splashBytes: splash?.bytes ?? splashBytes ?? this.splashBytes,
      iconBytes: icon?.bytes ?? iconBytes ?? this.iconBytes,
      splashBase64: splash?.base64 ?? splashBase64,
      iconBase64: icon?.base64 ?? iconBase64,
      splashHash: splash?.hash ?? splashHash,
      iconHash: icon?.hash ?? iconHash,
    );
  }
}

/// Service to fetch and parse project manifests and bundles from the dev server.
class BundleLoader {
  final HttpClient _client;
  DepCache? _depCache;
  Map<String, String>? _cachedDepSources;
  String? _loadedDepsHash;

  /// Optional breakpoint instrumenter supplied by the Source runtime.
  ///
  /// The AST-only product graph leaves this null: `package:analyzer` is not
  /// linked, so breakpoint instrumentation is unavailable (and unused, since
  /// AST mode never replays source breakpoints).
  BreakpointInstrumenter? breakpointInstrumenter;

  // NOTE: no `this._depCache` formal here: private named parameters need
  // language version 3.12, but the device toolchain pins this package to
  // 3.9 (see .dart_tool/package_config.json as written by `dn pub get`).
  BundleLoader({HttpClient? client, DepCache? depCache})
    : _client =
          client ??
          (HttpClient()..connectionTimeout = const Duration(seconds: 10)),
      _depCache = depCache;

  /// Sets the active on-device dependency cache.
  set depCache(DepCache? cache) {
    _depCache = cache;
    _cachedDepSources = null;
    _loadedDepsHash = null;
  }

  DepCache? get depCache => _depCache;

  /// Normalizes base server URL without trailing slash or `/_dngo/loading`.
  static String normalizeUrl(String input) {
    var trimmed = input.trim();
    if (trimmed.isEmpty) return trimmed;
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      trimmed = 'http://$trimmed';
    }
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null && parsed.path == '/_dngo/loading') {
      trimmed = Uri(
        scheme: parsed.scheme,
        host: parsed.host,
        port: parsed.hasPort ? parsed.port : null,
      ).toString();
    }
    if (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  /// Resolves a URL advertised by `/manifest.json` against [baseUrl].
  ///
  /// Dev servers send absolute URLs, which pass through unchanged. Static
  /// `dngo build preview` bundles use relative paths (`assets/icon.png`,
  /// `guest.ast`) so the same directory can be hosted at any origin or
  /// subpath — including Vercel/Netlify — without rebuilding.
  static String resolveManifestUrl(
    String baseUrl,
    Object? value, {
    String fallback = '',
  }) {
    final raw = value?.toString().trim() ?? '';
    if (raw.isEmpty) return fallback;
    final uri = Uri.tryParse(raw);
    if (uri != null && uri.hasScheme) return raw;
    final base = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    try {
      return Uri.parse(base).resolve(raw).toString();
    } catch (_) {
      return fallback.isNotEmpty ? fallback : raw;
    }
  }

  /// Reads `astModuleFingerprints` from a manifest, tolerating older servers
  /// (and malformed payloads) by returning an empty map.
  static Map<String, String> _moduleFingerprintsFrom(
    Map<String, dynamic>? manifest,
  ) {
    final raw = manifest?['astModuleFingerprints'];
    if (raw is! Map) return const {};
    final out = <String, String>{};
    raw.forEach((k, v) => out[k.toString()] = v.toString());
    return out;
  }

  /// Reads `iconFonts` entries from a manifest (empty for older servers).
  static List<Map<String, dynamic>> iconFontsFrom(
    Map<String, dynamic>? manifest,
  ) {
    final raw = manifest?['iconFonts'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  /// Reads custom `fonts` declarations from a manifest.
  static List<Map<String, dynamic>> customFontsFrom(
    Map<String, dynamic>? manifest,
  ) {
    final raw = manifest?['fonts'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  /// Fetches the project manifest from `$serverUrl/manifest.json`.
  Future<Map<String, dynamic>?> fetchManifest(String serverUrl) async {
    final baseUrl = normalizeUrl(serverUrl);
    try {
      final req = await _client.getUrl(Uri.parse('$baseUrl/manifest.json'));
      final res = await req.close();
      if (res.statusCode == HttpStatus.ok) {
        final body = await res.transform(utf8.decoder).join();
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) return decoded;
      }
    } catch (_) {}
    return null;
  }

  final Map<String, ({String etag, List<int> bytes})> _astCache = {};

  /// Source fingerprint of the AST bundle generation this client is based on
  /// (the server's `X-Ast-Bundle`), keyed by normalized base URL. Sent back
  /// as `?base=` on patch requests so the server only serves deltas that
  /// apply cleanly; a mismatch falls back to a full fetch instead of
  /// building a franken-bundle from a skipped intermediate reload.
  final Map<String, String> _astBaseFp = {};

  /// Clears in-memory AST bundle cache (e.g. for testing or fresh cold start).
  void clearAstCache() {
    _astCache.clear();
    _astBaseFp.clear();
  }

  /// Best-effort fetch of pre-compiled `AstBundle` bytes from `/guest.ast`.
  ///
  /// Supports HTTP ETag / 304 Not Modified to avoid re-downloading unchanged
  /// bundles over the network.
  /// Returns null (not an error) when the server has no bundle yet — source
  /// mode keeps working. Never throws.
  Future<List<int>?> fetchAstBytes(String serverUrl) async {
    final baseUrl = normalizeUrl(serverUrl);
    try {
      final req = await _client.getUrl(Uri.parse('$baseUrl/guest.ast'));
      // Bundle bytes are already compressed (ZIP/gzip). Ask for them verbatim
      // so a transport-level `Content-Encoding` can never be mistaken for the
      // bundle format.
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final cached = _astCache[baseUrl];
      if (cached != null) {
        req.headers.set(HttpHeaders.ifNoneMatchHeader, cached.etag);
      }
      final res = await req.close();
      if (res.statusCode == HttpStatus.notModified && cached != null) {
        return cached.bytes;
      }
      if (res.statusCode != HttpStatus.ok) return null;
      final etag = res.headers.value(HttpHeaders.etagHeader);
      final contentType = res.headers.contentType?.mimeType.toLowerCase() ?? '';
      final bytes = await res.fold<List<int>>(
        <int>[],
        (prev, el) => prev..addAll(el),
      );
      if (bytes.isEmpty) return null;
      // A host behind authentication (Vercel Deployment Protection, a login
      // proxy) answers 200 with an HTML page. Returning those bytes would make
      // the interpreter fail with an opaque `Invalid GZip Signature`, so treat
      // it as "no bundle" and say exactly what happened.
      if (!looksLikeAstBundle(bytes)) {
        DartGoLogger.warn(
          '[BundleLoader] /guest.ast is not a bundle '
          '(content-type: ${contentType.isEmpty ? 'unknown' : contentType}, '
          '${bytes.length} bytes). ${describeUnusableBundleBytes(bytes)}',
          tag: 'AST',
        );
        return null;
      }
      if (etag != null && etag.isNotEmpty) {
        _astCache[baseUrl] = (etag: etag, bytes: bytes);
      }
      // Patch lineage: the served bundle's generation. Absent on servers
      // that predate lineage (or when the file outruns the write tracker) —
      // the base then stays unknown and the next patch re-syncs via a full
      // fetch instead of risking a misapplied delta.
      final bundleFp = res.headers.value('x-ast-bundle')?.trim();
      if (bundleFp != null && bundleFp.isNotEmpty) {
        _astBaseFp[baseUrl] = bundleFp;
      } else {
        _astBaseFp.remove(baseUrl);
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// True when [bytes] start with a bundle magic number or a JSON object.
  ///
  /// Mirrors [decodeAstBundleBytes]' detection so a non-bundle response (an
  /// HTML auth/error page) is rejected at fetch time with a clear log instead
  /// of surfacing later as an opaque decode failure.
  static bool looksLikeAstBundle(List<int> bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x50 &&
        bytes[1] == 0x4B &&
        bytes[2] == 0x03 &&
        bytes[3] == 0x04) {
      return true;
    }
    if (bytes.length >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B) {
      return true;
    }
    for (final byte in bytes.take(64)) {
      if (byte == 0xEF || byte == 0xBB || byte == 0xBF) continue;
      if (byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D) {
        continue;
      }
      return byte == 0x7B; // '{'
    }
    return false;
  }

  /// Best-effort fetch of pre-compiled `AstBundle` bytes from `/guest.ast`,
  /// waiting briefly while the server is still building its initial bundle.
  ///
  /// The server builds `guest.ast` in the background at startup, so a client
  /// that connects in the first seconds would otherwise see a 404 and fall
  /// back to source mode — which cannot run packages (e.g. `collection`'s
  /// import cycle) the AST runtime handles fine. When [pending] (the
  /// manifest's `astPending`) is true, retries until bytes arrive or
  /// [maxAttempts] is exhausted; otherwise a single attempt. Never throws.
  Future<List<int>?> fetchAstBytesAwaitReady(
    String serverUrl, {
    required bool pending,
    int maxAttempts = 6,
    Duration delay = const Duration(seconds: 1),
  }) async {
    final first = await fetchAstBytes(serverUrl);
    if (first != null && first.isNotEmpty) return first;
    if (!pending) return null;
    DartGoLogger.debug(
      '[BundleLoader] AST bundle pending on server, waiting for build…',
    );
    for (var attempt = 1; attempt < maxAttempts; attempt++) {
      await Future.delayed(delay);
      final bytes = await fetchAstBytes(serverUrl);
      if (bytes != null && bytes.isNotEmpty) return bytes;
    }
    return null;
  }

  /// Best-effort fetch of incremental `AstBundle` delta patch bytes from `/guest.ast.patch`.
  /// Returns null when no patch is active (e.g. 404), falling back to full bundle fetch.
  ///
  /// [baseFp] is this client's patch base (the `X-Ast-Bundle` generation it
  /// last applied). It is always sent — even empty — so servers with lineage
  /// can reject deltas computed against a newer base (the client missed an
  /// intermediate reload); servers without lineage ignore it. On success the
  /// response's `X-Ast-Bundle` advances the base. Never throws.
  Future<List<int>?> fetchAstPatchBytes(
    String serverUrl, {
    String? baseFp,
  }) async {
    final baseUrl = normalizeUrl(serverUrl);
    try {
      final uri = Uri.parse(
        '$baseUrl/guest.ast.patch',
      ).replace(queryParameters: {'base': baseFp ?? ''});
      final req = await _client.getUrl(uri);
      final res = await req.close();
      if (res.statusCode != HttpStatus.ok) return null;
      final bytes = await res.fold<List<int>>(
        <int>[],
        (prev, el) => prev..addAll(el),
      );
      if (bytes.isEmpty) return null;
      final bundleFp = res.headers.value('x-ast-bundle')?.trim();
      if (bundleFp != null && bundleFp.isNotEmpty) {
        _astBaseFp[baseUrl] = bundleFp;
      } else {
        _astBaseFp.remove(baseUrl);
      }
      return bytes;
    } catch (_) {
      return null;
    }
  }

  /// Best-effort fetch of one server-component delta bundle from
  /// `/server-components/<componentId>.ast`.
  ///
  /// The id is strictly validated (`[A-Za-z0-9_-]+`, mirroring the server)
  /// so a bad id returns null instead of throwing. Returns null when the
  /// server has no such component (404) or the fetch fails. Never throws.
  /// Pair with `AstInterpreterRunner.loadServerComponent`, which must run on
  /// the SAME runner instance that evaluated the client bundle:
  ///
  /// ```dart
  /// final bytes = await bundleLoader.fetchServerComponentBytes(
  ///   serverUrl, 'profile_card');
  /// final cls = bytes == null ? null : await runner.loadServerComponent(
  ///   componentId: 'profile_card', astBytes: bytes);
  /// ```
  Future<List<int>?> fetchServerComponentBytes(
    String serverUrl,
    String componentId,
  ) async {
    if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(componentId)) return null;
    final baseUrl = normalizeUrl(serverUrl);
    try {
      final req = await _client.getUrl(
        Uri.parse('$baseUrl/server-components/$componentId.ast'),
      );
      final res = await req.close();
      if (res.statusCode != HttpStatus.ok) return null;
      final bytes = await res.fold<List<int>>(
        <int>[],
        (prev, el) => prev..addAll(el),
      );
      return bytes.isNotEmpty ? bytes : null;
    } catch (_) {
      return null;
    }
  }

  /// Best-effort fetch of the component manifest from
  /// `/server-components/manifest.json` (id → url + fingerprint).
  /// Returns an empty map when the app has no server components. Never throws.
  Future<Map<String, Map<String, String>>> fetchServerComponentsManifest(
    String serverUrl,
  ) async {
    final baseUrl = normalizeUrl(serverUrl);
    try {
      final req = await _client.getUrl(
        Uri.parse('$baseUrl/server-components/manifest.json'),
      );
      final res = await req.close();
      if (res.statusCode != HttpStatus.ok) return const {};
      final body = await res.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map) return const {};
      final components = decoded['components'];
      if (components is! Map) return const {};
      final out = <String, Map<String, String>>{};
      components.forEach((k, v) {
        if (v is Map) {
          out[k.toString()] = {
            'url': '${v['url']}',
            'fingerprint': '${v['fingerprint']}',
          };
        }
      });
      return out;
    } catch (_) {
      return const {};
    }
  }

  /// Fetches package metadata from `/deps.json`.
  Future<List<DepEntry>> fetchDepsList(String serverUrl) async {
    final baseUrl = normalizeUrl(serverUrl);
    try {
      final req = await _client.getUrl(Uri.parse('$baseUrl/deps.json'));
      final res = await req.close();
      if (res.statusCode == HttpStatus.ok) {
        final body = await res.transform(utf8.decoder).join();
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic> && decoded['deps'] is List) {
          return (decoded['deps'] as List)
              .map((e) => DepEntry.fromJson(e as Map<String, dynamic>))
              .toList();
        }
      }
    } catch (_) {}
    return const [];
  }

  /// Downloads and extracts user code from `/user-code.zip`.
  Future<Map<String, String>> fetchUserCode(String serverUrl) async {
    final baseUrl = normalizeUrl(serverUrl);
    final userSources = <String, String>{};
    try {
      final req = await _client.getUrl(Uri.parse('$baseUrl/user-code.zip'));
      final res = await req.close();
      if (res.statusCode == HttpStatus.ok) {
        final zipBytes = await res.fold<List<int>>(
          <int>[],
          (prev, el) => prev..addAll(el),
        );
        if (zipBytes.isNotEmpty) {
          final archive = ZipDecoder().decodeBytes(zipBytes);
          for (final file in archive) {
            if (file.isFile) {
              final content = utf8.decode(file.content as List<int>);
              userSources[file.name] = content;
            }
          }
        }
      }
    } catch (_) {}
    return userSources;
  }

  /// Fetches a package ZIP and stores it into the cache.
  Future<void> _fetchAndCachePackage(
    String zipUrl,
    String name,
    String version,
    DepCache cache,
  ) async {
    try {
      final req = await _client.getUrl(Uri.parse(zipUrl));
      final res = await req.close();
      if (res.statusCode == HttpStatus.ok) {
        final bytes = await res.fold<List<int>>(
          <int>[],
          (prev, el) => prev..addAll(el),
        );
        if (bytes.isNotEmpty) {
          await cache.storePackageZip(name, version, bytes);
        }
      }
    } catch (_) {}
  }

  /// Fetches the complete project bundle.
  ///
  /// Optimized:
  /// - When [onlyAst] is true, only fetches `/manifest.json` and `/guest.ast` (sub-50ms).
  /// - In source mode with `depMode: true`, only fetches changed packages (cached permanently)
  ///   and transfers `/user-code.zip` (< 10 KB).
  Future<ProjectBundle> fetchBundle(
    String serverUrl, {
    Map<String, dynamic>? preloadedManifest,
    Map<String, Set<int>>? breakpointsByFile,
    bool fetchAst = true,
    bool onlyAst = false,
    bool isHotReload = false,
    bool hasAssetChanges = false,
    void Function(int downloaded, int total)? onProgress,
  }) async {
    final totalSw = Stopwatch()..start();
    final baseUrl = normalizeUrl(serverUrl);

    // Fast AST Hot-Reload Path:
    // When performing an AST hot reload with NO asset changes, skip fetching
    // /manifest.json entirely and download /guest.ast.patch directly (< 5 KB, ~15ms).
    // If the patch succeeds, return immediately without touching /manifest.json.
    // If the patch returns null (404/not available, or a base mismatch after
    // a skipped intermediate reload), gracefully fall back to full
    // manifest + bundle download.
    if (onlyAst && isHotReload && !hasAssetChanges) {
      final patchSw = Stopwatch()..start();
      // A superseded reload may have skipped the broadcast this patch was
      // built for: the server 404s on a base mismatch and we fall through
      // to a full fetch below instead of applying a stale delta.
      final patchBytes = await fetchAstPatchBytes(
        baseUrl,
        baseFp: _astBaseFp[baseUrl],
      );
      final patchMs = patchSw.elapsedMilliseconds;
      if (patchBytes == null) {
        DartGoLogger.debug(
          '[BundleLoader] no usable patch (none available or stale base) — '
          'falling back to full fetch.',
        );
      }
      if (patchBytes != null && patchBytes.isNotEmpty) {
        DartGoLogger.bench(
          'BundleLoader',
          'AST fetchPatch',
          totalSw.elapsedMilliseconds,
          {
            'manifest': 0,
            'download': patchMs,
            'size': '${patchBytes.length}B',
            'is_patch': true,
          },
        );
        return ProjectBundle(
          appName: 'DartNative App',
          serverUrl: baseUrl,
          sources: const {},
          entrypointCode: '',
          entrypointLibrary: '',
          breakpoints: const [],
          assets: const [],
          astBytes: null,
          astPatchBytes: patchBytes,
          isPatch: true,
          astEntryPoint: null,
          astModuleFingerprints: const {},
        );
      }
    }

    final manifestSw = Stopwatch()..start();
    final manifest = preloadedManifest ?? await fetchManifest(baseUrl) ?? {};
    final manifestMs = manifestSw.elapsedMilliseconds;

    final launchMeta = ProjectLaunchMetadata.fromManifest(baseUrl, manifest);
    final appName = launchMeta.appName;
    final appVersion = launchMeta.appVersion;
    final splashUrl = launchMeta.splashUrl;
    final iconUrl = launchMeta.iconUrl;
    final splashBg = launchMeta.splashBackgroundColor;
    final splashBgDark = launchMeta.splashBackgroundColorDark;

    final rawAssets = <String>[];
    if (manifest['assets'] is List) {
      rawAssets.addAll((manifest['assets'] as List).map((e) => e.toString()));
    }
    final rawAssetEtags = <String, String>{};
    if (manifest['assetEtags'] is Map) {
      (manifest['assetEtags'] as Map).forEach(
        (k, v) => rawAssetEtags[k.toString()] = v.toString(),
      );
    }
    // Content hashes from a static preview; older servers omit them.
    final rawAssetHashes = <String, String>{};
    if (manifest['assetHashes'] is Map) {
      (manifest['assetHashes'] as Map).forEach(
        (k, v) => rawAssetHashes[k.toString()] = v.toString(),
      );
    }

    // 1b. Fast AST Mode Path (zero source downloading)
    if (onlyAst && (manifest['hasAstBundle'] == true || fetchAst)) {
      final astSw = Stopwatch()..start();
      final astBytes = await fetchAstBytesAwaitReady(
        baseUrl,
        pending: manifest['astPending'] == true,
      );
      final astMs = astSw.elapsedMilliseconds;
      if (astBytes != null && astBytes.isNotEmpty) {
        final moduleFingerprints = _moduleFingerprintsFrom(manifest);
        DartGoLogger.bench(
          'BundleLoader',
          'AST fetchBundle',
          totalSw.elapsedMilliseconds,
          {
            'manifest': manifestMs,
            'download': astMs,
            'size': '${astBytes.length}B',
            'is_patch': false,
            'module_fps': moduleFingerprints.length,
          },
        );
        return ProjectBundle(
          appName: appName,
          appVersion: appVersion,
          splashUrl: splashUrl,
          iconUrl: iconUrl,
          splashBackgroundColor: splashBg,
          splashBackgroundColorDark: splashBgDark,
          serverUrl: baseUrl,
          sources: const {},
          entrypointCode: '',
          entrypointLibrary: '',
          breakpoints: const [],
          assets: rawAssets,
          assetEtags: rawAssetEtags,
          assetHashes: rawAssetHashes,
          astBytes: astBytes,
          isPatch: false,
          astEntryPoint: manifest['astEntryPoint']?.toString(),
          astModuleFingerprints: moduleFingerprints,
          profileEnabled: manifest['profile'] == true,
          iconFonts: iconFontsFrom(manifest),
          iconFontsHash: manifest['iconFontsHash']?.toString() ?? '',
          customFonts: customFontsFrom(manifest),
        );
      }
    }

    // 2. Smart Dependency Mode Path (Expo Go-style)
    if (manifest['depMode'] == true) {
      _depCache ??= await DepCache.create();
      final cache = _depCache!;
      final depsHash = manifest['depsHash']?.toString() ?? '';
      final cachedDepsHash = cache.loadDepsHash();

      List<DepEntry> deps = const [];
      if (depsHash.isNotEmpty && depsHash != cachedDepsHash) {
        deps = await fetchDepsList(baseUrl);
        final needed = deps
            .where((d) => !cache.hasPackage(d.name, d.version))
            .toList();
        int downloaded = 0;
        final total = needed.length;
        if (total > 0) {
          onProgress?.call(0, total);
          final pool = <Future>[];
          for (final dep in needed) {
            pool.add(
              _fetchAndCachePackage(
                dep.zipUrl,
                dep.name,
                dep.version,
                cache,
              ).then((_) {
                downloaded++;
                onProgress?.call(downloaded, total);
              }),
            );
          }
          await Future.wait(pool);
        }
        await cache.saveDepsHash(depsHash);
        await cache.prune(deps);
      } else {
        deps = await fetchDepsList(baseUrl);
      }

      // Fetch user code ZIP only (always fast, < 10 KB)
      final userSw = Stopwatch()..start();
      final userSources = await fetchUserCode(baseUrl);
      final userMs = userSw.elapsedMilliseconds;

      final depLoadSw = Stopwatch()..start();
      if (_cachedDepSources == null || _loadedDepsHash != depsHash) {
        _cachedDepSources = cache.loadAllSources(deps);
        _loadedDepsHash = depsHash;
      }
      final depSources = _cachedDepSources!;
      final depLoadMs = depLoadSw.elapsedMilliseconds;

      final rawFiles = <String, String>{
        ...depSources,
        ...userSources,
      };

      final packageName =
          manifest['packageName']?.toString() ??
          manifest['appName']?.toString() ??
          'guest_app';

      final vmapSw = Stopwatch()..start();
      final virtualSources = AutoImportParser.buildVirtualSourceMap(
        rawFiles,
        packageName: packageName,
        breakpointsByFile: breakpointsByFile,
        breakpointInstrumenter: breakpointInstrumenter,
      );
      final vmapMs = vmapSw.elapsedMilliseconds;

      String entrypointLibrary = 'package:$packageName/main.dart';
      String entrypointCode = '';

      if (virtualSources.containsKey('package:$packageName/main.dart')) {
        entrypointLibrary = 'package:$packageName/main.dart';
        entrypointCode = virtualSources['package:$packageName/main.dart']!;
      } else if (virtualSources.containsKey('package:guest_app/main.dart')) {
        entrypointLibrary = 'package:guest_app/main.dart';
        entrypointCode = virtualSources['package:guest_app/main.dart']!;
      } else if (virtualSources.containsKey('main.dart')) {
        entrypointLibrary = 'main.dart';
        entrypointCode = virtualSources['main.dart']!;
      } else if (virtualSources.isNotEmpty) {
        entrypointLibrary = virtualSources.keys.first;
        entrypointCode = virtualSources.values.first;
      }

      DartGoLogger.bench(
        'BundleLoader',
        'Source fetchBundle',
        totalSw.elapsedMilliseconds,
        {
          'manifest': manifestMs,
          'user_zip': userMs,
          'dep_cache': depLoadMs,
          'vmap': vmapMs,
        },
      );

      return ProjectBundle(
        appName: appName,
        appVersion: appVersion,
        splashUrl: splashUrl,
        iconUrl: iconUrl,
        splashBackgroundColor: splashBg,
        splashBackgroundColorDark: splashBgDark,
        serverUrl: baseUrl,
        sources: virtualSources,
        entrypointCode: entrypointCode,
        entrypointLibrary: entrypointLibrary,
        breakpoints: const [],
        assets: rawAssets,
        assetEtags: rawAssetEtags,
        assetHashes: rawAssetHashes,
        astBytes: fetchAst
            ? await fetchAstBytesAwaitReady(
                baseUrl,
                pending: manifest['astPending'] == true,
              )
            : null,
        astEntryPoint: manifest['astEntryPoint']?.toString(),
        astModuleFingerprints: _moduleFingerprintsFrom(manifest),
        profileEnabled: manifest['profile'] == true,
        iconFonts: iconFontsFrom(manifest),
        iconFontsHash: manifest['iconFontsHash']?.toString() ?? '',
        customFonts: customFontsFrom(manifest),
      );
    }

    // 3. Fallback to /bundle.json
    try {
      final req = await _client.getUrl(Uri.parse('$baseUrl/bundle.json'));
      final res = await req.close();

      if (res.statusCode == HttpStatus.ok) {
        final body = await res.transform(utf8.decoder).join();
        final rawMap = jsonDecode(body) as Map<String, dynamic>;

        final rawFiles = <String, String>{};
        final breakpoints = <Map<String, dynamic>>[];

        if (rawMap.containsKey('assets') && rawMap['assets'] is List) {
          for (final a in rawMap['assets'] as List) {
            final str = a.toString();
            if (!rawAssets.contains(str)) rawAssets.add(str);
          }
        }

        if (rawMap.containsKey('files') && rawMap['files'] is Map) {
          (rawMap['files'] as Map).forEach((k, v) {
            rawFiles[k.toString()] = v.toString();
          });
          if (rawMap['breakpoints'] is List) {
            breakpoints.addAll(
              (rawMap['breakpoints'] as List).cast<Map<String, dynamic>>(),
            );
          }
        } else {
          rawMap.forEach((k, v) {
            if (k != 'manifest' && k != 'breakpoints' && k != 'assets') {
              rawFiles[k.toString()] = v.toString();
            }
          });
        }

        final packageName =
            manifest['packageName']?.toString() ??
            manifest['appName']?.toString() ??
            'guest_app';

        final virtualSources = AutoImportParser.buildVirtualSourceMap(
          rawFiles,
          packageName: packageName,
          breakpointsByFile: breakpointsByFile,
          breakpointInstrumenter: breakpointInstrumenter,
        );

        String entrypointLibrary = 'package:$packageName/main.dart';
        String entrypointCode = '';

        if (virtualSources.containsKey('package:$packageName/main.dart')) {
          entrypointLibrary = 'package:$packageName/main.dart';
          entrypointCode = virtualSources['package:$packageName/main.dart']!;
        } else if (virtualSources.containsKey('package:guest_app/main.dart')) {
          entrypointLibrary = 'package:guest_app/main.dart';
          entrypointCode = virtualSources['package:guest_app/main.dart']!;
        } else if (virtualSources.containsKey('main.dart')) {
          entrypointLibrary = 'main.dart';
          entrypointCode = virtualSources['main.dart']!;
        } else if (virtualSources.isNotEmpty) {
          entrypointLibrary = virtualSources.keys.first;
          entrypointCode = virtualSources.values.first;
        }

        return ProjectBundle(
          appName: appName,
          appVersion: appVersion,
          splashUrl: splashUrl,
          iconUrl: iconUrl,
          splashBackgroundColor: splashBg,
          splashBackgroundColorDark: splashBgDark,
          serverUrl: baseUrl,
          sources: virtualSources,
          entrypointCode: entrypointCode,
          entrypointLibrary: entrypointLibrary,
          breakpoints: breakpoints,
          assets: rawAssets,
          assetEtags: rawAssetEtags,
          assetHashes: rawAssetHashes,
          astBytes: fetchAst
              ? await fetchAstBytesAwaitReady(
                  baseUrl,
                  pending: manifest['astPending'] == true,
                )
              : null,
          astEntryPoint: manifest['astEntryPoint']?.toString(),
          astModuleFingerprints: _moduleFingerprintsFrom(manifest),
          profileEnabled: manifest['profile'] == true,
          iconFonts: iconFontsFrom(manifest),
          iconFontsHash: manifest['iconFontsHash']?.toString() ?? '',
          customFonts: customFontsFrom(manifest),
        );
      }
    } catch (_) {}

    // 4. Fallback to /app.dart
    final req = await _client.getUrl(Uri.parse('$baseUrl/app.dart'));
    final res = await req.close();
    if (res.statusCode != HttpStatus.ok) {
      throw HttpException('Server returned HTTP ${res.statusCode}');
    }

    final code = await res.transform(utf8.decoder).join();
    final rawFiles = {'main.dart': code};
    final virtualSources = AutoImportParser.buildVirtualSourceMap(
      rawFiles,
      breakpointsByFile: breakpointsByFile,
      breakpointInstrumenter: breakpointInstrumenter,
    );

    return ProjectBundle(
      appName: appName,
      appVersion: appVersion,
      splashUrl: splashUrl,
      iconUrl: iconUrl,
      splashBackgroundColor: splashBg,
      splashBackgroundColorDark: splashBgDark,
      serverUrl: baseUrl,
      sources: virtualSources,
      entrypointCode: virtualSources['main.dart'] ?? code,
      entrypointLibrary: 'main.dart',
      astBytes: fetchAst ? await fetchAstBytes(baseUrl) : null,
      iconFonts: iconFontsFrom(manifest),
      iconFontsHash: manifest['iconFontsHash']?.toString() ?? '',
      customFonts: customFontsFrom(manifest),
      profileEnabled: manifest['profile'] == true,
    );
  }

  /// Best-effort fetch of the icon-font subset manifest from
  /// `/icon-fonts.json` (hash + per-family entries). Useful on patch-only
  /// reloads where `/manifest.json` is skipped: devices refresh fonts when
  /// the returned hash differs from [knownHash]. Never throws.
  Future<({String hash, List<Map<String, dynamic>> iconFonts})>
  fetchIconFontsManifest(
    String serverUrl, {
    String knownHash = '',
  }) async {
    final baseUrl = normalizeUrl(serverUrl);
    try {
      final req = await _client.getUrl(Uri.parse('$baseUrl/icon-fonts.json'));
      final res = await req.close();
      if (res.statusCode != HttpStatus.ok) {
        return (hash: knownHash, iconFonts: const <Map<String, dynamic>>[]);
      }
      final body = await res.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        return (hash: knownHash, iconFonts: const <Map<String, dynamic>>[]);
      }
      final hash = decoded['hash']?.toString() ?? '';
      final raw = decoded['iconFonts'];
      if (raw is! List) {
        return (hash: hash, iconFonts: const <Map<String, dynamic>>[]);
      }
      return (
        hash: hash,
        iconFonts: raw
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList(),
      );
    } catch (_) {
      return (hash: knownHash, iconFonts: const <Map<String, dynamic>>[]);
    }
  }

  /// Best-effort fetch of one font file from `/fonts/<family>.ttf` with
  /// optional `If-None-Match` ETag revalidation.
  Future<({List<int>? bytes, String? etag, bool notModified})> fetchFont(
    String serverUrl,
    String family, {
    String? ifNoneMatch,
  }) async {
    final baseUrl = normalizeUrl(serverUrl);
    final trimmed = family.trim();
    if (trimmed.isEmpty || trimmed.contains('..') || trimmed.contains('/')) {
      return (bytes: null, etag: null, notModified: false);
    }
    try {
      final encoded = Uri.encodeComponent(trimmed);
      for (final suffix in ['.ttf', '.otf', '']) {
        final req = await _client.getUrl(
          Uri.parse('$baseUrl/fonts/$encoded$suffix'),
        );
        if (ifNoneMatch != null && ifNoneMatch.isNotEmpty) {
          req.headers.set(HttpHeaders.ifNoneMatchHeader, ifNoneMatch);
        }
        final res = await req.close();
        final etag = res.headers.value(HttpHeaders.etagHeader);
        if (res.statusCode == HttpStatus.notModified) {
          await res.drain<void>();
          return (bytes: null, etag: etag ?? ifNoneMatch, notModified: true);
        }
        if (res.statusCode != HttpStatus.ok) continue;
        final bytes = await res.fold<List<int>>(
          <int>[],
          (prev, el) => prev..addAll(el),
        );
        if (bytes.isNotEmpty) {
          return (bytes: bytes, etag: etag, notModified: false);
        }
      }
    } catch (_) {}
    return (bytes: null, etag: null, notModified: false);
  }

  /// Best-effort fetch of one font file from `/fonts/<family>.ttf`.
  /// Returns null on 404 (built-ins resolve locally) or failure. Never throws.
  Future<List<int>?> fetchFontBytes(
    String serverUrl,
    String family,
  ) async {
    final result = await fetchFont(serverUrl, family);
    return result.bytes;
  }

  /// Fetches `/assets.json` (`assets`, `assetEtags`, `assetHashes`) for
  /// revalidation on patch-only reloads where `/manifest.json` is skipped.
  Future<
    ({
      List<String> assets,
      Map<String, String> assetEtags,
      Map<String, String> assetHashes,
    })?
  >
  fetchAssetsManifest(String serverUrl) async {
    final baseUrl = normalizeUrl(serverUrl);
    try {
      final req = await _client.getUrl(Uri.parse('$baseUrl/assets.json'));
      final res = await req.close();
      if (res.statusCode != HttpStatus.ok) return null;
      final body = await res.transform(utf8.decoder).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final assets = (decoded['assets'] is List)
          ? (decoded['assets'] as List).map((e) => e.toString()).toList()
          : const <String>[];
      final etags = <String, String>{};
      if (decoded['assetEtags'] is Map) {
        (decoded['assetEtags'] as Map).forEach(
          (k, v) => etags[k.toString()] = v.toString(),
        );
      }
      final hashes = <String, String>{};
      if (decoded['assetHashes'] is Map) {
        (decoded['assetHashes'] as Map).forEach(
          (k, v) => hashes[k.toString()] = v.toString(),
        );
      }
      return (assets: assets, assetEtags: etags, assetHashes: hashes);
    } catch (_) {
      return null;
    }
  }

  /// Fetches an asset file with optional `If-None-Match` ETag revalidation.
  Future<({List<int>? bytes, String? etag, bool notModified})> fetchAssetBytes(
    String serverUrl,
    String assetPath, {
    String? ifNoneMatch,
    String? version,
  }) async {
    final baseUrl = normalizeUrl(serverUrl);
    var clean = assetPath.trim().replaceAll(r'\', '/');
    while (clean.startsWith('/')) {
      clean = clean.substring(1);
    }
    if (clean.isEmpty || clean.contains('..')) {
      return (bytes: null, etag: null, notModified: false);
    }
    final urlPath = clean.startsWith('assets/') ? clean : 'assets/$clean';
    try {
      var uri = Uri.parse('$baseUrl/$urlPath');
      // Content-addressed preview assets: the `?v=<hash>` URL is immutable, so
      // a versioned fetch never needs revalidation and can be served from the
      // HTTP cache without a round-trip.
      if (version != null && version.isNotEmpty) {
        uri = uri.replace(
          queryParameters: {...uri.queryParameters, 'v': version},
        );
      }
      final req = await _client.getUrl(uri);
      if (ifNoneMatch != null && ifNoneMatch.isNotEmpty) {
        req.headers.set(HttpHeaders.ifNoneMatchHeader, ifNoneMatch);
      }
      final res = await req.close();
      final etag = res.headers.value(HttpHeaders.etagHeader);
      if (res.statusCode == HttpStatus.notModified) {
        await res.drain<void>();
        return (bytes: null, etag: etag ?? ifNoneMatch, notModified: true);
      }
      if (res.statusCode != HttpStatus.ok) {
        return (bytes: null, etag: null, notModified: false);
      }
      final bytes = await res.fold<List<int>>(
        <int>[],
        (prev, el) => prev..addAll(el),
      );
      return (
        bytes: bytes.isNotEmpty ? bytes : null,
        etag: etag,
        notModified: false,
      );
    } catch (_) {
      return (bytes: null, etag: null, notModified: false);
    }
  }

  /// Downloads the splash and icon images named by [metadata].
  ///
  /// Failures, non-images, and [timeout] leave that image null. The launch
  /// still continues: the splash falls back to the URL or the host logo.
  /// Never throws.
  Future<ProjectLaunchMetadata> loadLaunchImages(
    ProjectLaunchMetadata metadata, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    if (metadata.splashBytes != null && metadata.iconBytes != null) {
      return metadata;
    }
    final splashUrl = metadata.splashBytes != null ? null : metadata.splashUrl;
    final iconUrl = metadata.iconBytes != null ? null : metadata.iconUrl;
    if ((splashUrl == null || splashUrl.isEmpty) &&
        (iconUrl == null || iconUrl.isEmpty)) {
      return metadata;
    }
    final results = await Future.wait<List<int>?>([
      _fetchLaunchImage(splashUrl, timeout),
      _fetchLaunchImage(iconUrl, timeout),
    ]);
    return metadata.withImages(
      splashBytes: metadata.splashBytes ?? results[0],
      iconBytes: metadata.iconBytes ?? results[1],
    );
  }

  Future<List<int>?> _fetchLaunchImage(String? url, Duration timeout) async {
    if (url == null || url.isEmpty) return null;
    try {
      return await _readLaunchImage(url).timeout(timeout);
    } catch (_) {
      return null;
    }
  }

  Future<List<int>?> _readLaunchImage(String url) async {
    final req = await _client.getUrl(Uri.parse(url));
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    final res = await req.close();
    if (res.statusCode != HttpStatus.ok) {
      await res.drain<void>();
      return null;
    }
    final declared = res.contentLength;
    if (declared > _maxLaunchImageBytes) {
      await res.drain<void>();
      return null;
    }
    final bytes = await res.fold<List<int>>(
      <int>[],
      (prev, el) => prev..addAll(el),
    );
    final contentType = res.headers.contentType?.mimeType;
    if (!looksLikeLaunchImage(bytes, contentType: contentType)) return null;
    return bytes;
  }

  /// Largest splash or icon kept in memory for the launch screen (4 MiB).
  static const int _maxLaunchImageBytes = 4 * 1024 * 1024;

  /// True for a raster image body (PNG, JPEG, GIF, WebP).
  ///
  /// SVG and anything that does not start with a raster signature is rejected
  /// so a login page or HTML error cannot be painted as the project icon.
  static bool looksLikeLaunchImage(List<int> bytes, {String? contentType}) {
    return isLaunchImage(
      bytes,
      contentType: contentType,
      maxBytes: _maxLaunchImageBytes,
    );
  }

  void close() {
    _client.close(force: true);
  }
}
