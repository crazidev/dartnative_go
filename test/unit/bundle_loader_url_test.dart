import 'package:dartnative_go/src/runner/bundle_loader.dart';
import 'package:test/test.dart';

void main() {
  group('BundleLoader.normalizeUrl', () {
    test('rewrites GitHub tree subpath URLs to raw.githubusercontent.com', () {
      expect(
        BundleLoader.normalizeUrl(
          'https://github.com/crazidev/dngo_device_preview/tree/main/preview',
        ),
        'https://raw.githubusercontent.com/crazidev/dngo_device_preview/main/preview',
      );
      expect(
        BundleLoader.normalizeUrl(
          'https://github.com/crazidev/aura_calc/tree/main/build/preview',
        ),
        'https://raw.githubusercontent.com/crazidev/aura_calc/main/build/preview',
      );
    });

    test('defaults GitHub repo root and branch-only URLs to /preview', () {
      expect(
        BundleLoader.normalizeUrl(
          'https://github.com/crazidev/dngo_device_preview',
        ),
        'https://raw.githubusercontent.com/crazidev/dngo_device_preview/main/preview',
      );
      expect(
        BundleLoader.normalizeUrl(
          'https://github.com/crazidev/dngo_device_preview/tree/v1.0.0',
        ),
        'https://raw.githubusercontent.com/crazidev/dngo_device_preview/v1.0.0/preview',
      );
    });

    test('prepends https for scheme-less GitHub URLs and strips trailing slash', () {
      expect(
        BundleLoader.normalizeUrl(
          'github.com/crazidev/aura_calc/tree/main/build/preview/',
        ),
        'https://raw.githubusercontent.com/crazidev/aura_calc/main/build/preview',
      );
    });

    test('preserves standard dev server URLs and strips /_dngo/loading', () {
      expect(
        BundleLoader.normalizeUrl('localhost:8080'),
        'http://localhost:8080',
      );
      expect(
        BundleLoader.normalizeUrl('http://192.168.1.10:8080/_dngo/loading'),
        'http://192.168.1.10:8080',
      );
    });
  });
}
