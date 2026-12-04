import '../launch/launch_image.dart';

/// Represents a DartNative project discovered via network scan, UDP beacon,
/// or user entry.
class DartGoProject {
  final String appName;
  final String url;
  final String? manifestUrl;
  final String? bundleUrl;
  final String? wsUrl;
  final String? appVersion;
  final String? iconUrl;

  /// Base64 app icon from the manifest, so the launcher can paint it without
  /// a second request. Null when the server has no icon or it is too large.
  final String? iconBase64;

  /// Content hash of [iconBase64]. A different hash replaces the cached icon.
  final String? iconHash;

  /// Base64 splash image from the manifest.
  final String? splashBase64;

  /// Content hash of [splashBase64].
  final String? splashHash;
  final String? splashBackgroundColor;
  final String? splashBackgroundColorDark;
  final bool isActive;
  final DateTime lastSeen;

  const DartGoProject({
    required this.appName,
    required this.url,
    this.manifestUrl,
    this.bundleUrl,
    this.wsUrl,
    this.appVersion,
    this.iconUrl,
    this.iconBase64,
    this.iconHash,
    this.splashBase64,
    this.splashHash,
    this.splashBackgroundColor,
    this.splashBackgroundColorDark,
    this.isActive = false,
    required this.lastSeen,
  });

  DartGoProject copyWith({
    String? appName,
    String? url,
    String? manifestUrl,
    String? bundleUrl,
    String? wsUrl,
    String? appVersion,
    String? iconUrl,
    String? iconBase64,
    String? iconHash,
    String? splashBase64,
    String? splashHash,
    String? splashBackgroundColor,
    String? splashBackgroundColorDark,
    bool? isActive,
    DateTime? lastSeen,
  }) {
    return DartGoProject(
      appName: appName ?? this.appName,
      url: url ?? this.url,
      manifestUrl: manifestUrl ?? this.manifestUrl,
      bundleUrl: bundleUrl ?? this.bundleUrl,
      wsUrl: wsUrl ?? this.wsUrl,
      appVersion: appVersion ?? this.appVersion,
      iconUrl: iconUrl ?? this.iconUrl,
      iconBase64: iconBase64 ?? this.iconBase64,
      iconHash: iconHash ?? this.iconHash,
      splashBase64: splashBase64 ?? this.splashBase64,
      splashHash: splashHash ?? this.splashHash,
      splashBackgroundColor:
          splashBackgroundColor ?? this.splashBackgroundColor,
      splashBackgroundColorDark:
          splashBackgroundColorDark ?? this.splashBackgroundColorDark,
      isActive: isActive ?? this.isActive,
      lastSeen: lastSeen ?? this.lastSeen,
    );
  }

  /// Merges a discovery update onto this project.
  ///
  /// A beacon ([fromManifest] false) never drops a cached image. A manifest
  /// replaces the icon and splash when their content hash changes, and keeps
  /// the cached bytes when the hash matches.
  DartGoProject adoptDiscovery(
    DartGoProject incoming, {
    required bool fromManifest,
  }) {
    final icon = _mergeImage(
      incomingBytes: incoming.iconBase64,
      incomingHash: incoming.iconHash,
      incomingUrl: incoming.iconUrl,
      cachedBytes: iconBase64,
      cachedHash: iconHash,
      cachedUrl: iconUrl,
      fromManifest: fromManifest,
    );
    final splash = _mergeImage(
      incomingBytes: incoming.splashBase64,
      incomingHash: incoming.splashHash,
      incomingUrl: null,
      cachedBytes: splashBase64,
      cachedHash: splashHash,
      cachedUrl: null,
      fromManifest: fromManifest,
    );
    return DartGoProject(
      appName: incoming.appName,
      url: incoming.url,
      manifestUrl: incoming.manifestUrl ?? manifestUrl,
      bundleUrl: incoming.bundleUrl ?? bundleUrl,
      wsUrl: incoming.wsUrl ?? wsUrl,
      appVersion: incoming.appVersion ?? appVersion,
      iconUrl: fromManifest ? incoming.iconUrl : (incoming.iconUrl ?? iconUrl),
      iconBase64: icon.bytes,
      iconHash: icon.hash,
      splashBase64: splash.bytes,
      splashHash: splash.hash,
      splashBackgroundColor: fromManifest
          ? incoming.splashBackgroundColor
          : (incoming.splashBackgroundColor ?? splashBackgroundColor),
      splashBackgroundColorDark: fromManifest
          ? incoming.splashBackgroundColorDark
          : (incoming.splashBackgroundColorDark ?? splashBackgroundColorDark),
      isActive: true,
      lastSeen: DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'appName': appName,
      'url': url,
      'manifestUrl': manifestUrl,
      'bundleUrl': bundleUrl,
      'wsUrl': wsUrl,
      'appVersion': appVersion,
      'iconUrl': iconUrl,
      'iconBase64': iconBase64,
      'iconHash': iconHash,
      'splashBase64': splashBase64,
      'splashHash': splashHash,
      'splashBackgroundColor': splashBackgroundColor,
      'splashBackgroundColorDark': splashBackgroundColorDark,
      'isActive': isActive,
      'lastSeen': lastSeen.toIso8601String(),
    };
  }

  factory DartGoProject.fromJson(Map<String, dynamic> json) {
    return DartGoProject(
      appName: json['appName'] as String? ?? 'DartNative Project',
      url: json['url'] as String? ?? '',
      manifestUrl: json['manifestUrl'] as String?,
      bundleUrl: json['bundleUrl'] as String?,
      wsUrl: json['wsUrl'] as String?,
      appVersion: json['appVersion'] as String?,
      iconUrl: json['iconUrl'] as String?,
      iconBase64: json['iconBase64'] as String?,
      iconHash: json['iconHash'] as String?,
      splashBase64: json['splashBase64'] as String?,
      splashHash: json['splashHash'] as String?,
      splashBackgroundColor: json['splashBackgroundColor'] as String?,
      splashBackgroundColorDark: json['splashBackgroundColorDark'] as String?,
      isActive: json['isActive'] as bool? ?? false,
      lastSeen: json['lastSeen'] != null
          ? DateTime.tryParse(json['lastSeen'] as String) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  /// Resolves a manifest URL against [baseUrl].
  ///
  /// Static web-preview manifests use relative paths so a bundle can be hosted
  /// at any origin or subpath; dev-server manifests stay absolute.
  static String _resolveManifestUrl(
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

  factory DartGoProject.fromManifest(
    Map<String, dynamic> manifest,
    String baseUrl,
  ) {
    final appName = manifest['appName'] as String? ?? 'DartNative Project';
    final appVersion = manifest['appVersion'] as String?;
    final serverUrl = _resolveManifestUrl(
      baseUrl,
      manifest['serverUrl'],
      fallback: baseUrl,
    );
    final rawIconUrl = manifest['iconUrl']?.toString().trim() ?? '';
    final iconUrl = rawIconUrl.isEmpty
        ? null
        : _resolveManifestUrl(baseUrl, rawIconUrl);
    final iconImage = manifest['hasIcon'] == false
        ? null
        : decodeLaunchImage(manifest['iconBase64']?.toString());
    final splashImage = manifest['hasSplash'] == false
        ? null
        : decodeLaunchImage(manifest['splashBase64']?.toString());

    return DartGoProject(
      appName: appName,
      url: serverUrl,
      manifestUrl: '$serverUrl/manifest.json',
      bundleUrl: '$serverUrl/bundle.json',
      wsUrl: '${serverUrl.replaceFirst('http', 'ws')}/ws',
      appVersion: appVersion,
      iconUrl: iconUrl,
      iconBase64: iconImage?.base64,
      iconHash: manifest['hasIcon'] == false
          ? ''
          : (manifest['iconHash']?.toString() ?? iconImage?.hash),
      splashBase64: splashImage?.base64,
      splashHash: manifest['hasSplash'] == false
          ? ''
          : (manifest['splashHash']?.toString() ?? splashImage?.hash),
      splashBackgroundColor: manifest['splashBackgroundColor']?.toString(),
      splashBackgroundColorDark: manifest['splashBackgroundColorDark']
          ?.toString(),
      isActive: true,
      lastSeen: DateTime.now(),
    );
  }

  factory DartGoProject.fromBeacon(Map<String, dynamic> beacon) {
    final appName = beacon['appName'] as String? ?? 'DartNative Project';
    final appVersion = beacon['appVersion'] as String?;
    final url = beacon['url'] as String? ?? '';
    final bundleUrl = beacon['bundleUrl'] as String?;
    final manifestUrl = beacon['manifestUrl'] as String?;
    final wsUrl = beacon['wsUrl'] as String?;
    final hasIcon = beacon['hasIcon'] as bool? ?? false;
    final iconUrl =
        beacon['iconUrl'] as String? ??
        (hasIcon ? '$url/assets/icon.png' : null);

    return DartGoProject(
      appName: appName,
      appVersion: appVersion,
      url: url,
      manifestUrl: manifestUrl ?? '$url/manifest.json',
      bundleUrl: bundleUrl ?? '$url/bundle.json',
      wsUrl: wsUrl ?? '${url.replaceFirst('http', 'ws')}/ws',
      iconUrl: iconUrl,
      isActive: true,
      lastSeen: DateTime.now(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DartGoProject &&
          runtimeType == other.runtimeType &&
          url == other.url;

  @override
  int get hashCode => url.hashCode;
}

/// Keeps a cached image until its content hash or URL says it changed.
///
/// An empty [incomingHash] is the manifest saying the image was removed.
({String? bytes, String? hash}) _mergeImage({
  required String? incomingBytes,
  required String? incomingHash,
  required String? incomingUrl,
  required String? cachedBytes,
  required String? cachedHash,
  required String? cachedUrl,
  required bool fromManifest,
}) {
  if (fromManifest && incomingHash == '') {
    return (bytes: null, hash: null);
  }
  if (incomingHash != null &&
      incomingHash == cachedHash &&
      cachedBytes != null) {
    return (bytes: incomingBytes ?? cachedBytes, hash: incomingHash);
  }
  if (incomingBytes != null) {
    return (bytes: incomingBytes, hash: incomingHash ?? cachedHash);
  }
  if (!fromManifest) {
    return (bytes: cachedBytes, hash: cachedHash);
  }
  if (incomingHash != null && incomingHash != cachedHash) {
    return (bytes: null, hash: incomingHash);
  }
  if (incomingUrl != cachedUrl) {
    return (bytes: null, hash: null);
  }
  return (bytes: cachedBytes, hash: cachedHash);
}
