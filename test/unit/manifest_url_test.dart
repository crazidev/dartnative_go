import 'package:dartnative_go/src/client/project_model.dart';
import 'package:dartnative_go/src/runner/bundle_loader.dart';
import 'package:test/test.dart';

void main() {
  group('relative manifest URLs', () {
    test('resolves against a base path', () {
      expect(
        BundleLoader.resolveManifestUrl(
          'https://preview.example.com/my-app',
          'assets/icon.png',
        ),
        'https://preview.example.com/my-app/assets/icon.png',
      );
      expect(
        BundleLoader.resolveManifestUrl(
          'https://preview.example.com/my-app/',
          'guest.ast',
        ),
        'https://preview.example.com/my-app/guest.ast',
      );
    });

    test('keeps absolute URLs and honors a fallback', () {
      expect(
        BundleLoader.resolveManifestUrl(
          'http://localhost:8088',
          'https://cdn.example.com/icon.png',
        ),
        'https://cdn.example.com/icon.png',
      );
      expect(
        BundleLoader.resolveManifestUrl(
          'http://localhost:8088',
          null,
          fallback: 'http://localhost:8088/assets/icon.png',
        ),
        'http://localhost:8088/assets/icon.png',
      );
    });

    test('DartGoProject.fromManifest rebases server and icon URLs', () {
      final project = DartGoProject.fromManifest(
        {
          'appName': 'Static App',
          'iconUrl': 'assets/icon.png',
        },
        'https://preview.example.com/my-app',
      );

      expect(project.url, 'https://preview.example.com/my-app');
      expect(
        project.iconUrl,
        'https://preview.example.com/my-app/assets/icon.png',
      );
      expect(
        project.manifestUrl,
        'https://preview.example.com/my-app/manifest.json',
      );
    });
  });
}
