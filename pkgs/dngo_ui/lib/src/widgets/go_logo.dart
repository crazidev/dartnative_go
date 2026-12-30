import 'package:dartnative/dartnative.dart';

import '../theme/host_ui_theme.dart';

/// Which bundled DartNative Go brand artwork [GoLogo] renders.
enum GoLogoVariant {
  /// Full-color DartNative Go brand logo (`assets/brand-logo.png`).
  brand,

  /// 3D luminance-alpha monochrome mark (`assets/brand-logo-monochrome.png`).
  ///
  /// When [GoLogo.color] is omitted, [GoLogo] tints this variant with the
  /// active theme foreground so it remains legible on both light and dark
  /// backgrounds.
  monochrome,

  /// 3D grayscale tinted mark (`assets/brand-logo-tinted.png`).
  tinted;

  /// Asset path registered under `dartnative.assets` in `pubspec.yaml`.
  String get assetPath => switch (this) {
    GoLogoVariant.brand => 'assets/brand-logo.png',
    GoLogoVariant.monochrome => 'assets/brand-logo-monochrome.png',
    GoLogoVariant.tinted => 'assets/brand-logo-tinted.png',
  };
}

/// The DartNative Go logo mark in widget form — modelled after Flutter's
/// `FlutterLogo`.
///
/// Renders one of the three bundled brand assets chosen via [variant]
/// ([GoLogoVariant.brand], [GoLogoVariant.monochrome], or
/// [GoLogoVariant.tinted]). For custom image widgets, use [GoLogo.path].
///
/// ```dart
/// const GoLogo()
/// const GoLogo(size: 48, variant: GoLogoVariant.monochrome)
/// Image.asset(GoLogo.path(GoLogoVariant.tinted), width: 64)
/// ```
class GoLogo extends StatelessWidget {
  /// Font icon glyph for the DartNative Go brand mark (`DartNativeGoIcons`),
  /// usable in native widgets like `BottomNavigationBarItem`.
  static const IconData icon = IconData(
    0xe900,
    fontFamily: 'DartNativeGoIcons',
  );

  /// Returns the bundled asset path for [variant], for use in custom image
  /// widgets such as `Image.asset` or `AssetImage`.
  ///
  /// Defaults to [GoLogoVariant.brand] (`assets/brand-logo.png`).
  static String path([GoLogoVariant variant = GoLogoVariant.brand]) =>
      variant.assetPath;

  /// Edge length (width and height) of the logo mark in logical pixels.
  ///
  /// Defaults to `24.0`, matching `FlutterLogo`'s default icon size.
  final double size;

  /// Which bundled brand logo artwork to render.
  ///
  /// Defaults to [GoLogoVariant.brand].
  final GoLogoVariant variant;

  /// Optional tint color applied to the logo mark.
  ///
  /// When [variant] is [GoLogoVariant.monochrome] and [color] is `null`, the
  /// mark automatically tints with `context.theme.foreground` so the white
  /// monochrome artwork stays visible on light surfaces.
  final Color? color;

  /// How the logo image should be inscribed into the `size × size` box.
  final BoxFit fit;

  /// Accessibility label forwarded to [Image.asset].
  final String? semanticLabel;

  /// Whether to exclude the logo image from semantics.
  final bool excludeFromSemantics;

  const GoLogo({
    super.key,
    this.size = 24.0,
    this.variant = GoLogoVariant.brand,
    this.color,
    this.fit = BoxFit.contain,
    this.semanticLabel = 'DartNative Go',
    this.excludeFromSemantics = false,
  });

  /// Resolves the tint color applied to the logo mark for the current theme.
  Color? resolveMarkColor(Color foreground) {
    if (color != null) return color;
    if (variant == GoLogoVariant.monochrome) return foreground;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      variant.assetPath,
      width: size,
      height: size,
      fit: fit,
      color: resolveMarkColor(context.theme.foreground),
      semanticLabel: semanticLabel,
      excludeFromSemantics: excludeFromSemantics,
    );
  }
}
