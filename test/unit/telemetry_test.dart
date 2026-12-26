import 'dart:convert';
import 'dart:io';

import 'package:dngo/src/telemetry/error_classifier.dart';
import 'package:dngo/src/telemetry/telemetry_service.dart';
import 'package:telling_kit/telling_kit.dart';
import 'package:test/test.dart';

class _FakeTellingTransport implements TellingTransport {
  final List<Map<String, dynamic>> postedPayloads = <Map<String, dynamic>>[];

  @override
  Future<int> postJson(
    String url,
    Map<String, String> headers,
    List<int> body,
  ) async {
    final isGzip = headers['Content-Encoding'] == 'gzip';
    final raw = isGzip ? utf8.decode(gzip.decode(body)) : utf8.decode(body);
    postedPayloads.add(jsonDecode(raw) as Map<String, dynamic>);
    return 200;
  }

  @override
  Future<TellingResponse> getJson(
    String url,
    Map<String, String> headers,
  ) async {
    return const TellingResponse(200, <String, dynamic>{});
  }
}

void main() {
  group('ErrorClassifier', () {
    test('classifies bridge wrapper and undefined property as interpreter.bridge',
        () {
      final result = ErrorClassifier.classify(
        Exception(
          "Native error during bridged constructor '' for class 'Text': "
          'Argument Error: Text expects at least 1 argument(s), got 0',
        ),
        StackTrace.fromString(
          '#0 _createTextBridge (package:dngo/src/interpreter/ast/text_bridges.b.dart:12)',
        ),
        origin: ErrorOrigin.guestBanner,
        appName: 'DemoApp',
        serverUrl: 'http://100.79.198.17:8088/guest.ast?token=secret',
        runtimeMode: 'AST',
      );

      expect(result.category, ErrorCategory.interpreterBridge);
      expect(result.isInterpreterError, isTrue);
      expect(result.errorType, 'Argument Error');
      expect(result.serverHost, 'http://100.79.198.17:8088');
      final meta = result.toMetadata();
      expect(meta['error_category'], 'interpreter.bridge');
      expect(meta['error_domain'], 'interpreter');
      expect(meta['is_interpreter_error'], isTrue);
      expect(meta['guest_app_name'], 'DemoApp');
    });

    test('classifies missing guest.ast as interpreter.ast', () {
      final result = ErrorClassifier.classify(
        StateError(
          'This build links only the AST runtime, but the dev server did not '
          'provide /guest.ast.',
        ),
        StackTrace.fromString(
          '#0 AstGuestRunner.evaluateBundle (package:dngo/src/runner/ast_guest_runner.dart:86)',
        ),
        origin: ErrorOrigin.guestLoad,
        runtimeMode: 'AST',
      );

      expect(result.category, ErrorCategory.interpreterAst);
      expect(result.isInterpreterError, isTrue);
    });

    test('classifies blank build error as interpreter.blank_build', () {
      final result = ErrorClassifier.classify(
        StateError('Bad state: No element'),
        null,
        origin: ErrorOrigin.guestBlankBuild,
        appName: 'Counter',
      );

      expect(result.category, ErrorCategory.interpreterBlankBuild);
      expect(result.isInterpreterError, isTrue);
    });

    test('classifies post-mount guest exception as interpreter.runtime', () {
      final result = ErrorClassifier.classify(
        RangeError.index(5, const [1, 2]),
        null,
        origin: ErrorOrigin.guestBanner,
        appName: 'Counter',
      );

      expect(result.category, ErrorCategory.interpreterRuntime);
      expect(result.isInterpreterError, isTrue);
    });

    test('classifies initial guest failure as interpreter.load', () {
      final result = ErrorClassifier.classify(
        StateError('Guest main() returned null'),
        null,
        origin: ErrorOrigin.guestLoad,
      );

      expect(result.category, ErrorCategory.interpreterLoad);
      expect(result.isInterpreterError, isTrue);
    });

    test('classifies hot reload failure as interpreter.reload', () {
      final result = ErrorClassifier.classify(
        StateError('Reload failed'),
        null,
        origin: ErrorOrigin.guestReload,
      );

      expect(result.category, ErrorCategory.interpreterReload);
      expect(result.isInterpreterError, isTrue);
    });

    test('classifies socket failure during launch as host.network', () {
      final result = ErrorClassifier.classify(
        const SocketException('Connection refused'),
        null,
        origin: ErrorOrigin.guestLoad,
        serverUrl: 'http://192.168.1.20:8088',
      );

      expect(result.category, ErrorCategory.hostNetwork);
      expect(result.isInterpreterError, isFalse);
    });

    test('classifies Firebase failure as host.firebase', () {
      final result = ErrorClassifier.classify(
        Exception('Firestore persistence unavailable'),
        null,
        origin: ErrorOrigin.hostFirebase,
      );

      expect(result.category, ErrorCategory.hostFirebase);
      expect(result.isInterpreterError, isFalse);
    });

    test('classifies uncaught host zone error as host.app', () {
      final result = ErrorClassifier.classify(
        StateError('Unexpected shell state'),
        null,
        origin: ErrorOrigin.hostZone,
      );

      expect(result.category, ErrorCategory.hostApp);
      expect(result.isInterpreterError, isFalse);
    });

    test('sanitizeServerHost strips credentials, paths, and query params', () {
      expect(
        ErrorClassifier.sanitizeServerHost(
          'https://user:pass@dngo-dev.ts.net:8088/guest.ast?foo=bar',
        ),
        'https://dngo-dev.ts.net:8088',
      );
      expect(ErrorClassifier.sanitizeServerHost(''), isNull);
      expect(ErrorClassifier.sanitizeServerHost(null), isNull);
    });
  });

  group('TelemetryService', () {
    late _FakeTellingTransport fakeTransport;

    setUp(() {
      fakeTransport = _FakeTellingTransport();
      Telling.debugUseTransport(fakeTransport);
      TelemetryService.debugReset();
    });

    tearDown(() {
      TelemetryService.debugReset();
      Telling.debugResetTransport();
    });

    test('is a safe no-op when API key is empty', () async {
      await TelemetryService.init(apiKey: '');
      expect(TelemetryService.isTellingEnabled, isFalse);

      TelemetryService.trackScreenView('launcher_home');
      TelemetryService.trackEvent('project_launched');
      await TelemetryService.recordTestFatalCrash(reason: 'test fatal');
      final classified = TelemetryService.recordError(
        StateError('boom'),
        null,
        origin: ErrorOrigin.guestBanner,
      );
      await TelemetryService.flush();

      expect(classified.category, ErrorCategory.interpreterRuntime);
      expect(fakeTransport.postedPayloads, isEmpty);
    });
  });
}
