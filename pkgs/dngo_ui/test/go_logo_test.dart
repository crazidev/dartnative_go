import 'package:dartnative/dartnative.dart';
import 'package:dngo_ui/dngo_ui.dart';
import 'package:test/test.dart';

void main() {
  group('GoLogoVariant', () {
    test('maps every variant to its bundled brand asset path', () {
      expect(GoLogoVariant.brand.assetPath, equals('assets/brand-logo.png'));
      expect(
        GoLogoVariant.monochrome.assetPath,
        equals('assets/brand-logo-monochrome.png'),
      );
      expect(
        GoLogoVariant.tinted.assetPath,
        equals('assets/brand-logo-tinted.png'),
      );
    });
  });

  group('GoLogo', () {
    test('defaults match FlutterLogo conventions', () {
      const logo = GoLogo();
      expect(logo.size, equals(24.0));
      expect(logo.variant, equals(GoLogoVariant.brand));
      expect(logo.style, equals(GoLogoStyle.markOnly));
      expect(logo.color, isNull);
      expect(logo.textColor, isNull);
      expect(logo.fit, equals(BoxFit.contain));
      expect(logo.semanticLabel, equals('DartNative Go'));
      expect(logo.excludeFromSemantics, isFalse);
    });

    test('resolveMarkColor leaves brand and tinted untinted by default', () {
      const brand = GoLogo(variant: GoLogoVariant.brand);
      const tinted = GoLogo(variant: GoLogoVariant.tinted);

      expect(brand.resolveMarkColor(ShadcnLight.foreground), isNull);
      expect(tinted.resolveMarkColor(ShadcnDark.foreground), isNull);
    });

    test('resolveMarkColor auto-tints monochrome for legibility', () {
      const mono = GoLogo(variant: GoLogoVariant.monochrome);
      expect(
        mono.resolveMarkColor(ShadcnLight.foreground)?.value,
        equals(ShadcnLight.foreground.value),
      );
      expect(
        mono.resolveMarkColor(ShadcnDark.foreground)?.value,
        equals(ShadcnDark.foreground.value),
      );

      const customText = GoLogo(
        variant: GoLogoVariant.monochrome,
        textColor: Color(0xFF007595),
      );
      expect(
        customText.resolveMarkColor(ShadcnLight.foreground)?.value,
        equals(0xFF007595),
      );

      const explicitColor = GoLogo(
        variant: GoLogoVariant.monochrome,
        color: Color(0xFF123456),
        textColor: Color(0xFF007595),
      );
      expect(
        explicitColor.resolveMarkColor(ShadcnLight.foreground)?.value,
        equals(0xFF123456),
      );
    });

    test('supports horizontal and stacked styles', () {
      const horizontal = GoLogo(
        size: 36,
        variant: GoLogoVariant.tinted,
        style: GoLogoStyle.horizontal,
      );
      const stacked = GoLogo(
        size: 64,
        variant: GoLogoVariant.brand,
        style: GoLogoStyle.stacked,
      );

      expect(horizontal.style, equals(GoLogoStyle.horizontal));
      expect(horizontal.size, equals(36));
      expect(stacked.style, equals(GoLogoStyle.stacked));
      expect(stacked.size, equals(64));
    });
  });
}
