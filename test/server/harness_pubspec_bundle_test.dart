/// Pubspec parsing + bundle output for the whole dartnative_go dev server.
///
/// No mobile app: `PubspecValidator` runs against temp projects and
/// `BundleLoader` runs against the in-memory [FakeDevServer] with
/// `package:test`. Covers `/manifest.json`, `/bundle.json`, `/guest.ast`
/// (present + absent), `/health`, and URL normalization — the same surface
/// the mobile client consumes from `lib/src/cli/server.dart`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/cli/diagnostics/pubspec_validator.dart';
import 'package:dartnative_go/src/runner/bundle_loader.dart';
import 'package:test/test.dart';

import '../test_lab/fake_server.dart';

void _writePubspec(Directory dir, String body) {
  File('${dir.path}/pubspec.yaml').writeAsStringSync(body);
}

/// Fake `/guest.ast` payloads that pass [BundleLoader.looksLikeAstBundle].
/// Raw `[1, 2, 3]` bytes are rejected as non-bundles after the codec rewrite.
List<int> _fakeAst(String tag) => utf8.encode('{"fakeAst":"$tag"}');

void main() {
  group('pubspec parsing (PubspecValidator)', () {
    late Directory temp;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('dn_harness_pubspec_');
    });

    tearDown(() {
      try {
        temp.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('compatible plugins validate clean', () {
      _writePubspec(temp, '''
name: valid_app
version: 1.2.3
dependencies:
  dartnative: ^1.0.0
  dartnative_share: ^1.0.0
  path: ^1.8.0
''');
      final res = PubspecValidator(temp).validate();
      expect(res.hasPubspec, isTrue);
      expect(res.isFullyCompatible, isTrue);
      expect(res.validSupportedPlugins, contains('dartnative_share'));
      expect(res.pureDartDependencies, contains('path'));
      expect(res.versionMismatches, isEmpty);
      expect(res.unsupportedNativePlugins, isEmpty);
    });

    test('version mismatch is reported with both constraints', () {
      _writePubspec(temp, '''
name: mismatch_app
version: 1.0.0
dependencies:
  dartnative: ^1.0.0
  dartnative_share: ^2.0.0
''');
      final res = PubspecValidator(temp).validate();
      expect(res.isFullyCompatible, isFalse);
      expect(res.versionMismatches, hasLength(1));
      expect(res.versionMismatches.first.pluginName, 'dartnative_share');
      expect(res.versionMismatches.first.declaredConstraint, '^2.0.0');
      expect(
        res.versionMismatches.first.requiredConstraint,
        isNotEmpty,
      );
    });

    test('unknown native plugin is reported as unsupported', () {
      _writePubspec(temp, '''
name: unsupported_app
version: 1.0.0
dependencies:
  dartnative: ^1.0.0
  dartnative_bluetooth: ^0.5.0
''');
      final res = PubspecValidator(temp).validate();
      expect(res.isFullyCompatible, isFalse);
      expect(res.unsupportedNativePlugins, contains('dartnative_bluetooth'));
    });

    test('hosted map constraints are read from the version key', () {
      _writePubspec(temp, '''
name: hosted_app
version: 1.0.0
dependencies:
  riverpod_kit:
    hosted: https://dartpub.dev
    version: ^0.1.0
''');
      final res = PubspecValidator(temp).validate();
      expect(res.isFullyCompatible, isTrue);
      expect(res.validSupportedPlugins['riverpod_kit'], equals('^0.1.0'));
    });

    test('path plugins validate against the target package version', () {
      final plugin = Directory('${temp.path}/plugin')..createSync();
      File('${plugin.path}/pubspec.yaml').writeAsStringSync(
        'name: native_bottomsheet\nversion: 0.1.0\n',
      );
      _writePubspec(temp, '''
name: path_app
version: 1.0.0
dependencies:
  native_bottomsheet:
    path: plugin
''');
      final res = PubspecValidator(temp).validate();
      expect(res.isFullyCompatible, isTrue);
      expect(
        res.validSupportedPlugins['native_bottomsheet'],
        equals('path: plugin'),
      );
    });

    test('path plugins outside the supported range still mismatch', () {
      final plugin = Directory('${temp.path}/plugin')..createSync();
      File('${plugin.path}/pubspec.yaml').writeAsStringSync(
        'name: native_bottomsheet\nversion: 0.3.0\n',
      );
      _writePubspec(temp, '''
name: path_mismatch_app
version: 1.0.0
dependencies:
  native_bottomsheet:
    path: plugin
''');
      final res = PubspecValidator(temp).validate();
      expect(res.isFullyCompatible, isFalse);
      expect(res.versionMismatches, hasLength(1));
      expect(res.versionMismatches.first.pluginName, 'native_bottomsheet');
      expect(
        res.versionMismatches.first.declaredConstraint,
        equals('path: plugin'),
      );
    });

    test('the DartNative Go runtime is not an unsupported plugin', () {
      _writePubspec(temp, '''
name: runtime_app
version: 1.0.0
dependencies:
  dartnative_go:
    path: ..
''');
      final res = PubspecValidator(temp).validate();
      expect(res.unsupportedNativePlugins, isEmpty);
      expect(res.isFullyCompatible, isTrue);
    });

    test('missing pubspec degrades gracefully', () {
      final res = PubspecValidator(temp).validate();
      expect(res.hasPubspec, isFalse);
      expect(res.appName, equals('Unknown'));
    });
  });

  group('bundle output (BundleLoader + FakeDevServer)', () {
    late FakeDevServer server;
    late BundleLoader loader;

    setUp(() async {
      server = FakeDevServer(
        appName: 'Harness App',
        files: {
          'main.dart':
              "import 'package:dartnative/dartnative.dart';\nWidget main() => const Text('Hello');",
          'helper.dart': "String greeting() => 'Hello';",
        },
      );
      await server.start();
      loader = BundleLoader();
    });

    tearDown(() async {
      loader.close();
      await server.stop();
    });

    test('normalizeUrl handles bare host, trailing slash, https', () {
      expect(
        BundleLoader.normalizeUrl('192.168.1.100:8088'),
        equals('http://192.168.1.100:8088'),
      );
      expect(
        BundleLoader.normalizeUrl('http://localhost:8088/'),
        equals('http://localhost:8088'),
      );
      expect(
        BundleLoader.normalizeUrl('https://demo.dartnative.com/'),
        equals('https://demo.dartnative.com'),
      );
    });

    test('fetchManifest returns protocol + app name', () async {
      final manifest = await loader.fetchManifest(server.baseUrl);
      expect(manifest, isNotNull);
      expect(manifest!['protocol'], equals('dart_go'));
      expect(manifest['appName'], equals('Harness App'));
    });

    test('fetchBundle parses multi-file bundle.json', () async {
      final bundle = await loader.fetchBundle(server.baseUrl, fetchAst: false);
      expect(bundle.appName, equals('Harness App'));
      expect(bundle.sources.keys, contains('main.dart'));
      expect(bundle.sources.keys, contains('helper.dart'));
      expect(bundle.entrypointCode, contains('Widget main()'));
    });

    test('fetchAstBytes is null when server has no guest.ast', () async {
      expect(await loader.fetchAstBytes(server.baseUrl), isNull);
      final bundle = await loader.fetchBundle(server.baseUrl);
      expect(bundle.hasAst, isFalse);
    });

    test('fetchAstBytes returns bytes when guest.ast exists', () async {
      await server.stop();
      final ast = _fakeAst('present');
      server = FakeDevServer(appName: 'AST App', astBytes: ast);
      await server.start();
      final bytes = await loader.fetchAstBytes(server.baseUrl);
      expect(bytes, equals(ast));
      final bundle = await loader.fetchBundle(server.baseUrl);
      expect(bundle.hasAst, isTrue);
    });

    test('fetchAstBytes utilizes ETag to return cached bytes on 304', () async {
      await server.stop();
      final ast = _fakeAst('etag');
      server = FakeDevServer(appName: 'AST ETag App', astBytes: ast);
      await server.start();
      loader.clearAstCache();

      // First fetch caches ETag & bytes
      final first = await loader.fetchAstBytes(server.baseUrl);
      expect(first, equals(ast));

      // Second fetch should use cached bytes via 304 Not Modified
      final second = await loader.fetchAstBytes(server.baseUrl);
      expect(second, equals(ast));
    });

    test(
      'fetchAstBytesAwaitReady fails fast when nothing is pending',
      () async {
        // No bundle, not pending (--no-rebuild-ast): single attempt, no wait.
        final sw = Stopwatch()..start();
        final bytes = await loader.fetchAstBytesAwaitReady(
          server.baseUrl,
          pending: false,
        );
        expect(bytes, isNull);
        expect(sw.elapsedMilliseconds, lessThan(5000));
      },
    );

    test(
      'fetchAstBytesAwaitReady waits for a bundle that appears mid-build',
      () async {
        await server.stop();
        server = FakeDevServer(appName: 'AST Pending App', astPending: true);
        await server.start();
        loader.clearAstCache();

        // Bundle appears 300ms in, like a background initial build finishing.
        final pendingAst = _fakeAst('pending');
        Future.delayed(const Duration(milliseconds: 300), () {
          server.astBytes = pendingAst;
        });
        final bytes = await loader.fetchAstBytesAwaitReady(
          server.baseUrl,
          pending: true,
          maxAttempts: 20,
          delay: const Duration(milliseconds: 100),
        );
        expect(bytes, equals(pendingAst));
      },
    );

    test('fetchAstBytesAwaitReady gives up after maxAttempts', () async {
      final bytes = await loader.fetchAstBytesAwaitReady(
        server.baseUrl,
        pending: true,
        maxAttempts: 3,
        delay: const Duration(milliseconds: 50),
      );
      expect(bytes, isNull);
    });

    test('patch applies when base matches, advancing client lineage', () async {
      await server.stop();
      final gen1 = _fakeAst('gen1');
      final gen2 = _fakeAst('gen2');
      server = FakeDevServer(
        appName: 'AST Lineage App',
        astBytes: gen1,
        bundleFp: 'gen1',
      );
      await server.start();

      // Cold launch learns the base generation from X-Ast-Bundle.
      final full = await loader.fetchBundle(server.baseUrl, onlyAst: true);
      expect(full.hasAst, isTrue);

      // Server rebuilds: full advances to gen2, patch covers gen1→gen2.
      server.astBytes = gen2;
      server.bundleFp = 'gen2';
      server.patchBytes = [9, 9];
      server.patchBaseFp = 'gen1';
      server.patchBundleFp = 'gen2';

      final reloaded = await loader.fetchBundle(
        server.baseUrl,
        onlyAst: true,
        isHotReload: true,
      );
      expect(reloaded.isPatch, isTrue);
      expect(reloaded.astPatchBytes, equals([9, 9]));
    });

    test('stale patch base falls back to a full fetch', () async {
      await server.stop();
      final gen2 = _fakeAst('gen2-full');
      server = FakeDevServer(
        appName: 'AST Stale App',
        astBytes: gen2,
        bundleFp: 'gen2',
        patchBytes: [9, 9],
        patchBaseFp: 'gen1',
        patchBundleFp: 'gen2',
      );
      await server.start();

      // Fresh client never learned a base (empty `?base=`): the server must
      // refuse the delta so the client takes the full bundle instead of a
      // franken-bundle.
      final reloaded = await loader.fetchBundle(
        server.baseUrl,
        onlyAst: true,
        isHotReload: true,
      );
      expect(reloaded.isPatch, isFalse);
      expect(reloaded.hasAst, isTrue);
      expect(reloaded.astBytes, equals(gen2));
    });
  });
}
