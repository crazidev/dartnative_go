import 'package:dartnative/dartnative.dart';

import '../theme/host_ui_theme.dart';

/// Which bundled DartNative Go brand artwork [GoLogo] renders.
enum GoLogoVariant {
  /// Full-color DartNative Go brand logo (`assets/brand-logo.png`).
  brand,

  /// 3D luminance-alpha monochrome mark (`assets/brand-logo-monochrome.png`).
  ///
  /// When [GoLogo.color] is omitted, [GoLogo] tints this variant with
  /// [GoLogo.textColor] or the active theme foreground so it remains legible
  /// on both light and dark backgrounds.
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

/// Layout style for [GoLogo], modelled after Flutter's `FlutterLogoStyle`.
enum GoLogoStyle {
  /// Show only the DartNative Go mark.
  markOnly,

  /// Show the mark to the left of the `"DartNative Go"` wordmark.
  horizontal,

  /// Show the mark centered above the `"DartNative Go"` wordmark.
  stacked,
}

/// The DartNative Go logo, in widget form — modelled after Flutter's
/// `FlutterLogo`.
///
/// Renders one of the three bundled brand assets chosen via [variant]
/// ([GoLogoVariant.brand], [GoLogoVariant.monochrome], or
/// [GoLogoVariant.tinted]), optionally paired with the `"DartNative Go"`
/// wordmark via [style].
///
/// ```dart
/// const GoLogo()
/// const GoLogo(size: 48, variant: GoLogoVariant.monochrome)
/// const GoLogo(
///   size: 40,
///   variant: GoLogoVariant.tinted,
///   style: GoLogoStyle.horizontal,
/// )
/// ```
class GoLogo extends StatelessWidget {
  /// Edge length (width and height) of the logo mark in logical pixels.
  ///
  /// Defaults to `24.0`, matching `FlutterLogo`'s default icon size.
  final double size;

  /// Which bundled brand logo artwork to render.
  ///
  /// Defaults to [GoLogoVariant.brand].
  final GoLogoVariant variant;

  /// Whether to show only the mark or include the `"DartNative Go"` wordmark
  /// horizontally or stacked beneath it.
  ///
  /// Defaults to [GoLogoStyle.markOnly].
  final GoLogoStyle style;

  /// Optional tint color applied to the logo mark.
  ///
  /// When [variant] is [GoLogoVariant.monochrome] and [color] is `null`, the
  /// mark automatically tints using [textColor] or `context.theme.foreground`
  /// so the white monochrome artwork remains visible on light surfaces.
  final Color? color;

  /// Color of the `"DartNative Go"` label when [style] is
  /// [GoLogoStyle.horizontal] or [GoLogoStyle.stacked].
  ///
  /// Defaults to `context.theme.foreground`.
  final Color? textColor;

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
    this.style = GoLogoStyle.markOnly,
    this.color,
    this.textColor,
    this.fit = BoxFit.contain,
    this.semanticLabel = 'DartNative Go',
    this.excludeFromSemantics = false,
  });

  /// Resolves the tint color applied to the logo mark for the current theme.
  Color? resolveMarkColor(Color foreground) {
    if (color != null) return color;
    if (variant == GoLogoVariant.monochrome) return textColor ?? foreground;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final resolvedTextColor = textColor ?? context.theme.foreground;
    final mark = Image.asset(
      variant.assetPath,
      width: size,
      height: size,
      fit: fit,
      color: resolveMarkColor(resolvedTextColor),
      semanticLabel: semanticLabel,
      excludeFromSemantics: excludeFromSemantics,
    );

    switch (style) {
      case GoLogoStyle.markOnly:
        return mark;
      case GoLogoStyle.horizontal:
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            mark,
            SizedBox(width: size * 0.25),
            Text(
              'DartNative Go',
              style: TextStyle(
                fontSize: size * 0.55,
                fontWeight: FontWeight.bold,
                color: resolvedTextColor,
              ),
            ),
          ],
        );
      case GoLogoStyle.stacked:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            mark,
            SizedBox(height: size * 0.2),
            Text(
              'DartNative Go',
              style: TextStyle(
                fontSize: size * 0.35,
                fontWeight: FontWeight.bold,
                color: resolvedTextColor,
              ),
            ),
          ],
        );
    }
  }
}
