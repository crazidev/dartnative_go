import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/cli/packaging/preview_bundle_builder.dart';
import 'package:test/test.dart';

Directory _makeGuestProject(Directory parent) {
  final dir = Directory('${parent.path}/web_guest')
    ..createSync(recursive: true);
  File('${dir.path}/pubspec.yaml').writeAsStringSync(
    'name: web_guest\nversion: 1.2.3\n',
  );
  Directory('${dir.path}/lib').createSync();
  File('${dir.path}/lib/main.dart').writeAsStringSync(
    "import 'package:dartnative/dartnative.dart';\n"
    'void main() {}\n',
  );
  Directory('${dir.path}/assets/nested').createSync(recursive: true);
  File('${dir.path}/assets/logo.txt').writeAsStringSync('hello');
  File('${dir.path}/assets/nested/data.bin').writeAsBytesSync([1, 2, 3]);
  File('${dir.path}/assets/icon.png').writeAsBytesSync(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8'
      '/x8AAwMCAO+9l9sAAAAASUVORK5CYII=',
    ),
  );
  return dir;
}

void main() {
  group('buildPreviewBundle', () {
    late Directory tmp;
    late Directory guest;

    setUpAll(() {
      tmp = Directory.systemTemp.createTempSync('dngo_preview_bundle_');
      guest = _makeGuestProject(tmp);
    });

    tearDownAll(() {
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('emits AST, manifest, assets, and runnable support files', () async {
      final result = await buildPreviewBundle(
        guest,
        outputArg: 'build/preview',
        force: true,
      );

      expect(result.outputDir.existsSync(), isTrue);
      expect(result.moduleCount, greaterThanOrEqualTo(1));
      expect(result.byteSize, greaterThan(0));
      expect(result.assetCount, greaterThanOrEqualTo(3));

      final manifest =
          jsonDecode(result.manifestFile.readAsStringSync())
              as Map<String, dynamic>;
      expect(manifest['protocol'], 'dart_go');
      expect(manifest['appName'], 'web_guest');
      expect(manifest['appVersion'], '1.2.3');
      expect(manifest['hasAstBundle'], isTrue);
      expect(manifest['astPending'], isFalse);
      expect(manifest['astUrl'], 'guest.ast');
      expect(manifest['depMode'], isFalse);
      expect(manifest['assets'], contains('assets/logo.txt'));
      expect(manifest['assets'], contains('assets/nested/data.bin'));
      expect(manifest['assets'], contains('assets/icon.png'));
      expect(manifest['assetEtags'], contains('assets/logo.txt'));
      expect(manifest['assetHashes'], contains('assets/logo.txt'));
      expect(
        manifest['assetEtags']['assets/logo.txt'],
        manifest['assetHashes']['assets/logo.txt'],
        reason: 'the etag doubles as the content version',
      );
      expect(manifest['assetCache'], isA<Map>());
      expect(
        (manifest['assetCache'] as Map)['immutable'],
        isTrue,
        reason: 'versioned asset URLs are served immutably',
      );
      expect(manifest['hasIcon'], isTrue);
      expect(manifest['iconUrl'], startsWith('assets/icon.png?v='));
      expect(manifest['iconHash'], hasLength(16));
      final iconBytes = File('${guest.path}/assets/icon.png').readAsBytesSync();
      expect(base64Decode(manifest['iconBase64'] as String), iconBytes);
      // This fixture has no separate splash, so the detector reuses the icon.
      expect(manifest['splashHash'], hasLength(16));
      expect(base64Decode(manifest['splashBase64'] as String), iconBytes);
      expect(
        File('${result.outputDir.path}/assets/icon.png').existsSync(),
        isTrue,
      );
      expect(manifest['astModuleFingerprints'], isA<Map>());
      expect(
        (manifest['astModuleFingerprints'] as Map).isNotEmpty,
        isTrue,
      );

      expect(File('${result.outputDir.path}/guest.ast').existsSync(), isTrue);
      expect(
        File('${result.outputDir.path}/client-module-index.json').existsSync(),
        isTrue,
      );
      expect(
        File('${result.outputDir.path}/assets/logo.txt').readAsStringSync(),
        'hello',
      );
      expect(
        File('${result.outputDir.path}/assets/nested/data.bin').existsSync(),
        isTrue,
      );

      for (final name in [
        'index.html',
        'server.mjs',
        'package.json',
        'vercel.json',
        'netlify.toml',
        'README.md',
        'assets.json',
        kPreviewBundleMarker,
      ]) {
        expect(
          File('${result.outputDir.path}/$name').existsSync(),
          isTrue,
          reason: 'missing $name',
        );
      }

      final package =
          jsonDecode(
                File(
                  '${result.outputDir.path}/package.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      expect(package['scripts']['start'], 'node server.mjs');
    });

    test('--base-url writes absolute manifest URLs', () async {
      final result = await buildPreviewBundle(
        guest,
        outputArg: 'build/preview-absolute',
        baseUrl: 'https://preview.example.com/my-app/',
        force: true,
      );

      final manifest =
          jsonDecode(result.manifestFile.readAsStringSync())
              as Map<String, dynamic>;
      expect(manifest['serverUrl'], 'https://preview.example.com/my-app');
      expect(
        manifest['astUrl'],
        'https://preview.example.com/my-app/guest.ast',
      );
      expect(manifest['iconFonts'], isA<List>());
      expect(manifest['fonts'], isA<List>());
    });

    test('refuses to clean a non-empty unmarked directory', () async {
      final output = Directory('${tmp.path}/not-ours')
        ..createSync(recursive: true);
      File('${output.path}/keep.txt').writeAsStringSync('do not delete');

      await expectLater(
        buildPreviewBundle(guest, outputArg: output.path, force: true),
        throwsA(isA<StateError>()),
      );
      expect(File('${output.path}/keep.txt').existsSync(), isTrue);
    });
  });
}
