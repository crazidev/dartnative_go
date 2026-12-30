import 'dart:convert';
import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:dngo_api/host_api.dart';

import '../theme/host_ui_theme.dart';

enum ProjectPosition {
  first,
  firstAndLast,
  middle,
  last;

  /// Row position for [index] in a list of [length] items.
  static ProjectPosition at(int index, int length) {
    if (length <= 1) return ProjectPosition.firstAndLast;
    if (index == 0) return ProjectPosition.first;
    if (index == length - 1) return ProjectPosition.last;
    return ProjectPosition.middle;
  }
}

/// Card item representing a discovered or recent project.
///
/// Pressed state scales slightly and tints the row for click feedback.
class ProjectCard extends StatefulWidget {
  final DartGoProject project;

  /// `Function`, not `ValueChanged`: guest closures are `dynamic Function()`.
  final Function onTap;

  /// Optional long-press handler (project actions / DevTools sheet).
  final Function? onLongPress;

  /// When true and [project.isActive], shows the Online pill. Recent lists
  /// pass false so status lives only in the active-servers section.
  final bool showActiveBadge;

  /// When true, renders the yellow Preview badge instead of Online/chevron.
  final bool isPreview;

  /// Called when manifest inspection detects a static preview server.
  final Function? onPreviewDetected;

  final ProjectPosition position;

  const ProjectCard({
    super.key,
    required this.project,
    required this.onTap,
    this.onLongPress,
    this.showActiveBadge = true,
    this.isPreview = false,
    this.onPreviewDetected,
    required this.position,
  });

  /// Normalizes a server URL for cache/set comparison.
  static String normalizeUrl(String url) {
    final trimmed = url.trim();
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  /// Checks whether [serverUrl] serves a static preview manifest.
  static Future<bool> isStaticPreviewServer(String serverUrl) async {
    final manifest = await _readProjectManifest(serverUrl);
    return manifest?.isPreview ?? false;
  }

  @override
  State<ProjectCard> createState() => _ProjectCardState();
}

class _ProjectCardState extends State<ProjectCard> {
  static final List<String> _knownPreviewUrls = <String>[];
  bool _pressed = false;
  bool _manifestIsPreview = false;

  /// Icon URL whose download has finished. The network image is built only
  /// after this matches [_iconUrl], so the row does not paint a half-loaded icon.
  String? _fetchedUrl;
  int _fetchGen = 0;

  /// Display name from the project's manifest. The host often stores the
  /// server hostname until it has read `dngo.config.dart`.
  String? _manifestName;

  /// Absolute icon URL from the manifest, when the host has none yet.
  String? _manifestIconUrl;
  int _brandGen = 0;

  bool get _isPreview {
    final normalized = ProjectCard.normalizeUrl(widget.project.url);
    return widget.isPreview ||
        _manifestIsPreview ||
        _knownPreviewUrls.contains(normalized);
  }

  @override
  void initState() {
    super.initState();
    _fetchIcon();
    _fetchBranding();
  }

  @override
  void didUpdateWidget(ProjectCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.project.url != widget.project.url) {
      _manifestName = null;
      _manifestIconUrl = null;
      _manifestIsPreview = false;
      _fetchedUrl = null;
      _fetchBranding();
      _fetchIcon();
      return;
    }
    if (oldWidget.project.iconUrl != widget.project.iconUrl) {
      _fetchedUrl = null;
      _fetchIcon();
    }
  }

  String get _iconUrl {
    final host = widget.project.iconUrl;
    if (host != null && host.isNotEmpty) return host;
    return _manifestIconUrl ?? '';
  }

  String get _displayName {
    final name = _manifestName;
    if (name != null && name.isNotEmpty) return name;
    return widget.project.appName;
  }

  /// Reads `appName`, `iconUrl`, and static preview flags from `/manifest.json`.
  Future<void> _fetchBranding() async {
    final url = widget.project.url;
    final gen = ++_brandGen;
    final branding = await _readProjectManifest(url);
    if (!mounted || gen != _brandGen) return;
    if (widget.project.url != url || branding == null) return;
    if (branding.isPreview) {
      final normalized = ProjectCard.normalizeUrl(url);
      if (!_knownPreviewUrls.contains(normalized)) {
        _knownPreviewUrls.add(normalized);
      }
    }
    setState(() {
      _manifestName = branding.name;
      _manifestIconUrl = branding.iconUrl;
      _manifestIsPreview = branding.isPreview;
    });
    if (branding.isPreview) {
      widget.onPreviewDetected?.call(url);
    }
    if (_iconUrl.isNotEmpty && _fetchedUrl != _iconUrl) _fetchIcon();
    final splashUrl = branding.splashUrl;
    if (splashUrl != null &&
        splashUrl.isNotEmpty &&
        !ImageCache.isCached(splashUrl)) {
      _preloadSplash(splashUrl);
    }
  }

  Future<void> _preloadSplash(String url) async {
    try {
      await precacheImage(NetworkImage(url));
    } catch (_) {}
  }

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  /// Downloads [DartGoProject.iconUrl] into the image cache before the row
  /// shows it. A changed URL (new content hash) is fetched again; the
  /// previous picture is not reused.
  void _fetchIcon() {
    final url = _iconUrl;
    if (url.isEmpty) return;
    if (ImageCache.isCached(url)) {
      _fetchedUrl = url;
      return;
    }
    final gen = ++_fetchGen;
    _loadIcon(url, gen);
  }

  Future<void> _loadIcon(String url, int gen) async {
    try {
      await precacheImage(NetworkImage(url));
      final deadline = DateTime.now().add(const Duration(seconds: 4));
      while (gen == _fetchGen && !ImageCache.isCached(url)) {
        if (DateTime.now().isAfter(deadline)) break;
        await Future<void>.delayed(const Duration(milliseconds: 40));
      }
    } catch (_) {}
    if (!mounted || gen != _fetchGen) return;
    if (_iconUrl != url) return;
    setState(() => _fetchedUrl = url);
  }

  Widget _logo() {
    return Image.asset(
      'assets/dn-logo.png',
      width: 42,
      height: 42,
      fit: BoxFit.contain,
    );
  }

  /// Network icon once it has been fetched, otherwise the host logo.
  Widget _projectImage() {
    final iconUrl = _iconUrl;
    if (iconUrl.isNotEmpty && _fetchedUrl == iconUrl) {
      return Image.network(
        iconUrl,
        key: ValueKey(iconUrl),
        width: 42,
        height: 42,
        fit: BoxFit.cover,
        cachePolicy: ImageCachePolicy.standard,
        errorWidget: _logo(),
      );
    }
    return _logo();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final project = widget.project;
    final showPreview = _isPreview;
    final showOnline = !showPreview && widget.showActiveBadge && project.isActive;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      onTap: () => widget.onTap(project),
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              _setPressed(false);
              widget.onLongPress!(project);
            },
      child: AnimatedScale(
        scale: _pressed ? 0.98 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: ClipRRect(
          borderRadius: widget.position == ProjectPosition.firstAndLast
              ? BorderRadius.circular(18)
              : BorderRadius.vertical(
                  bottom: widget.position == ProjectPosition.last
                      ? const Radius.circular(18)
                      : Radius.zero,
                  top: widget.position == ProjectPosition.first
                      ? const Radius.circular(18)
                      : Radius.zero,
                ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              color: theme.secondary,
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 42,
                    height: 42,
                    child: _projectImage(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: theme.cardForeground,
                          letterSpacing: -0.1,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        project.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontFamily: 'Courier',
                          color: theme.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                if (showPreview)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x22FFCC00),
                      borderRadius: theme.radius.full,
                      border: Border.all(
                        color: const Color(0x55E5A00D),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: Color(0xFFE5A00D),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Text(
                          'Preview',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFD49200),
                          ),
                        ),
                      ],
                    ),
                  )
                else if (showOnline)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x1F34C759),
                      borderRadius: theme.radius.full,
                      border: Border.all(
                        color: const Color(0x4034C759),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: Color(0xFF34C759),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Text(
                          'Online',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF34C759),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Icon(
                    CupertinoIcons.chevron_right,
                    size: 20,
                    color: theme.mutedForeground,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ProjectManifest {
  final String? name;
  final String? iconUrl;
  final String? splashUrl;
  final bool isPreview;
  const _ProjectManifest({
    this.name,
    this.iconUrl,
    this.splashUrl,
    this.isPreview = false,
  });
}

/// Loads the display name, icon, splash URL, and static preview flag from
/// [serverUrl]/manifest.json.
///
/// Relative icon/splash paths are resolved against [serverUrl]. Returns null
/// when the server does not answer with a DartNative manifest.
///
/// The request stays on the calls that the interpreter already runs for
/// guest images (`HttpClient.getUrl` / `close` / `await for`). Setting
/// `connectionTimeout` or calling `Future.timeout` hands the host a bridged
/// [Duration], and that cast throws before any bytes arrive.
Future<_ProjectManifest?> _readProjectManifest(String serverUrl) async {
  final trimmed = serverUrl.trim();
  if (trimmed.isEmpty) return null;
  final base = trimmed.endsWith('/')
      ? trimmed.substring(0, trimmed.length - 1)
      : trimmed;
  final uri = Uri.tryParse('$base/manifest.json');
  if (uri == null || !uri.hasScheme) return null;
  final client = HttpClient();
  try {
    final request = await client.getUrl(uri);
    final response = await request.close();
    if (response.statusCode != 200) {
      await response.drain<void>();
      return null;
    }
    final chunks = <int>[];
    await for (final chunk in response) {
      chunks.addAll(chunk);
    }
    final decoded = jsonDecode(utf8.decode(chunks));
    if (decoded is! Map) return null;
    final name = decoded['appName']?.toString();
    var icon = decoded['iconUrl']?.toString();
    if (icon != null && icon.isNotEmpty && !icon.contains('://')) {
      icon = icon.startsWith('/') ? '$base$icon' : '$base/$icon';
    }
    String? splash;
    if (decoded['hasSplash'] != false) {
      splash = decoded['splashUrl']?.toString();
      if (splash != null && splash.isNotEmpty && !splash.contains('://')) {
        splash = splash.startsWith('/') ? '$base$splash' : '$base/$splash';
      }
    }
    final assetHashes = decoded['assetHashes'];
    final isPreview = decoded['staticPreview'] == true ||
        (assetHashes is Map && assetHashes.isNotEmpty);
    if ((name == null || name.isEmpty) &&
        (icon == null || icon.isEmpty) &&
        (splash == null || splash.isEmpty) &&
        !isPreview) {
      return null;
    }
    return _ProjectManifest(
      name: name,
      iconUrl: icon,
      splashUrl: splash,
      isPreview: isPreview,
    );
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}
