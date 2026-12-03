import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/runner/ast_bundle_codec.dart';
import 'package:dartnative_go/src/runner/bundle_loader.dart';
import 'package:test/test.dart';

void main() {
  group('decodeAstBundleBytes', () {
    test('decodes the committed example bundle (ZIP)', () {
      final file = File('example/preview/guest.ast');
      if (!file.existsSync()) return; // example bundle not present
      final bytes = file.readAsBytesSync();
      expect(bytes.take(4), [0x50, 0x4B, 0x03, 0x04]);

      final bundle = decodeAstBundleBytes(bytes);
      expect(bundle.moduleCount, greaterThan(1));
      expect(bundle.entryPointUri, contains('main.dart'));
    });

    test('rejects an HTML auth/error page with an actionable message', () {
      final html = utf8.encode(
        '<!doctype html><html><head><title>Authentication Required</title>'
        '</head><body>Log in to Vercel</body></html>',
      );

      expect(
        () => decodeAstBundleBytes(html),
        throwsA(
          isA<Object>().having(
            (e) => e.toString(),
            'message',
            allOf(
              contains('HTML page'),
              contains('Deployment Protection'),
            ),
          ),
        ),
      );
    });

    test('rejects an empty response', () {
      expect(
        () => decodeAstBundleBytes(const []),
        throwsA(
          isA<Object>().having(
            (e) => e.toString(),
            'message',
            contains('Empty AST bundle'),
          ),
        ),
      );
    });

    test('a JSON object takes the JSON path, not gzip', () {
      // Valid JSON, invalid bundle: the point is that it is not reported as a
      // gzip failure.
      final json = utf8.encode('{"hello":"world"}');
      expect(
        () => decodeAstBundleBytes(json),
        throwsA(
          isA<Object>().having(
            (e) => e.toString(),
            'message',
            isNot(contains('GZip')),
          ),
        ),
      );
    });

    test('describes unrecognized binary payloads', () {
      final bytes = [0xDE, 0xAD, 0xBE, 0xEF, 0x00, 0x01];
      expect(
        () => decodeAstBundleBytes(bytes),
        throwsA(
          isA<Object>().having(
            (e) => e.toString(),
            'message',
            allOf(contains('Unrecognized AST bundle bytes'), contains('de ad')),
          ),
        ),
      );
    });
  });

  group('BundleLoader.looksLikeAstBundle', () {
    test('accepts ZIP, gzip and JSON payloads', () {
      expect(
        BundleLoader.looksLikeAstBundle([0x50, 0x4B, 0x03, 0x04, 0]),
        isTrue,
      );
      expect(BundleLoader.looksLikeAstBundle([0x1F, 0x8B, 0x08]), isTrue);
      expect(BundleLoader.looksLikeAstBundle(utf8.encode('  {"a":1}')), isTrue);
    });

    test('rejects HTML and plain text', () {
      expect(
        BundleLoader.looksLikeAstBundle(utf8.encode('<!doctype html><html>')),
        isFalse,
      );
      expect(
        BundleLoader.looksLikeAstBundle(
          utf8.encode('The page could not be found'),
        ),
        isFalse,
      );
      expect(BundleLoader.looksLikeAstBundle(const []), isFalse);
    });
  });
}
