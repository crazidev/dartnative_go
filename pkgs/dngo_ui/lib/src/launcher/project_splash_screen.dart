import 'dart:typed_data';

import 'package:dartnative/dartnative.dart';

import '../theme/shadcn_theme.dart';

/// Shown alone, centered, until the project's name, icon, and splash are known.
const String fetchingProjectMetadataLabel = 'Fetching project metadata';

/// Shown with the project branding while assets and the AST bundle finish.
const String loadingProjectAssetsLabel = 'Loading assets & ASTs...';

/// How long a launch keeps the fetching screen up while the splash image is
/// downloaded into the image cache, after the manifest has loaded.
const Duration splashImagePrecacheBudget = Duration(seconds: 2);

/// Renders the project splash while a launch is in progress.
///
/// Two phases:
///
/// 1. [metadataReady] is false. The screen is only a centered progress
///    indicator and [fetchingProjectMetadataLabel]. Name, icon, and splash
///    color stay hidden so a placeholder project cannot flash. The host keeps
///    this phase up after the manifest arrives, for at most
///    [splashImagePrecacheBudget], while the splash image is precached.
/// 2. [metadataReady] is true. The app name, splash (or icon), and splash
///    color stay on screen while the host keeps loading assets and ASTs.
///    [statusMessage] and the download bar describe that remaining work.
///    Network images use the standard cache so a precached splash paints
///    immediately instead of downloading again.
///
/// When no splash color is configured, the screen uses the shell
/// [ShadcnTheme] background so it follows light and dark mode. A configured
/// color always wins, including its dark variant when the theme is dark.
class ProjectSplashScreen extends StatelessWidget {
  final String appName;
  final String? splashUrl;
  final String? iconUrl;

  /// Raster bytes for [splashUrl], already fetched with the metadata.
  ///
  /// Preferred over the network URL so the branded splash paints without a
  /// second download.
  final List<int>? splashBytes;

  /// Raster bytes for [iconUrl], used when the project has no splash image.
  final List<int>? iconBytes;

  /// Configured light (or sole) splash background hex, e.g. `#112233`.
  final String? backgroundColorHex;

  /// Optional dark-mode splash background hex from project config.
  final String? backgroundColorDarkHex;

  final String statusMessage;
  final double? downloadProgress;
  final int? downloadedCount;
  final int? downloadTotal;

  /// False while name, icon, and splash color are still being fetched.
  final bool metadataReady;

  const ProjectSplashScreen({
    super.key,
    required this.appName,
    this.splashUrl,
    this.iconUrl,
    this.splashBytes,
    this.iconBytes,
    this.backgroundColorHex,
    this.backgroundColorDarkHex,
    this.statusMessage = loadingProjectAssetsLabel,
    this.downloadProgress,
    this.downloadedCount,
    this.downloadTotal,
    this.metadataReady = false,
  });

  /// Parses `#RRGGBB` / `#AARRGGBB`; returns null when [hex] is missing/invalid.
  static Color? tryParseHexColor(String? hex) {
    if (hex == null || hex.isEmpty) return null;
    var h = hex.replaceFirst('#', '').trim();
    if (h.length == 6) h = 'FF$h';
    final val = int.tryParse(h, radix: 16);
    return val != null ? Color(val) : null;
  }

  /// Helper to parse hex colors like '#000000' or '#112233'.
  static Color parseHexColor(
    String? hex, {
    Color fallback = const Color(0xFF000000),
  }) {
    return tryParseHexColor(hex) ?? fallback;
  }

  Widget _memoryImage(List<int> bytes, double size) {
    return Image.memory(
      bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
      width: size,
      height: size,
      fit: BoxFit.contain,
    );
  }

  Widget _buildLogo() {
    final splash = splashBytes;
    if (splash != null && splash.isNotEmpty) {
      return _memoryImage(splash, 100);
    }
    if (splashUrl != null && splashUrl!.isNotEmpty) {
      return Image.network(
        splashUrl!,
        width: 100,
        height: 100,
        fit: BoxFit.contain,
        cachePolicy: ImageCachePolicy.standard,
      );
    }
    final icon = iconBytes;
    if (icon != null && icon.isNotEmpty) {
      return _memoryImage(icon, 90);
    }
    if (iconUrl != null && iconUrl!.isNotEmpty) {
      return Image.network(
        iconUrl!,
        width: 90,
        height: 90,
        fit: BoxFit.contain,
        cachePolicy: ImageCachePolicy.standard,
      );
    }
    return Image.asset('assets/app-logo.png', width: 90, height: 90);
  }

  /// Contrast foreground color computed from [background] luminance.
  static Color contrastOn(Color background) {
    final value = background.value;
    final r = (value >> 16) & 0xFF;
    final g = (value >> 8) & 0xFF;
    final b = value & 0xFF;
    final luminance = 0.299 * r + 0.587 * g + 0.114 * b;
    return luminance < 140 ? Colors.white : Colors.black87;
  }

  @override
  Widget build(BuildContext context) {
    final theme = ShadcnTheme.of(context);
    if (!metadataReady) {
      return Scaffold(
        key: const ValueKey('project_splash_screen'),
        backgroundColor: theme.background,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(
                fetchingProjectMetadataLabel,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  color: theme.foreground.withOpacity(0.9),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final configured = tryParseHexColor(backgroundColorHex);
    final configuredDark = tryParseHexColor(backgroundColorDarkHex);

    final Color background;
    final Color onBackground;
    if (configured != null) {
      background = theme.isDark && configuredDark != null
          ? configuredDark
          : configured;
      onBackground = contrastOn(background);
    } else {
      background = theme.background;
      onBackground = theme.foreground;
    }

    return Scaffold(
      key: const ValueKey('project_splash_screen'),
      backgroundColor: background,
      body: Stack(
        children: [
          Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildLogo(),
                Text(
                  appName,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: onBackground,
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 32,
            right: 32,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (downloadProgress != null) ...[
                    if (downloadedCount != null && downloadTotal != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          'Downloading packages ($downloadedCount / $downloadTotal)',
                          style: TextStyle(
                            fontSize: 12,
                            color: onBackground.withOpacity(0.8),
                          ),
                        ),
                      ),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: downloadProgress,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          Colors.blue,
                        ),
                        minHeight: 6,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ] else ...[
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                  ],
                  Text(
                    statusMessage,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      color: onBackground.withOpacity(0.9),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
