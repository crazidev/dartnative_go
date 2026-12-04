import 'dart:typed_data';

import 'package:dngo_ui/src/devtool/inspect/devtool_demo_data.dart';
import 'package:dngo_ui/src/devtool/inspect/devtool_records.dart';
import 'package:test/test.dart';

void main() {
  group('query and form', () {
    test('keeps order, duplicates, and decoded spaces', () {
      final fields = parseQuery(
        'https://api.example.com/search?q=ada%20lovelace&tag=a&tag=b',
      );
      expect(fields.map((field) => field.name), ['q', 'tag', 'tag']);
      expect(fields.first.value, 'ada lovelace');
      expect(fields[2].value, 'b');
    });

    test('parses urlencoded form fields', () {
      final fields = parseFormBody('name=Ada+Lovelace&city=London&notify=on');
      expect(fields[0].value, 'Ada Lovelace');
      expect(fields[1].name, 'city');
      expect(fields[2].value, 'on');
    });
  });

  group('body kind', () {
    test('detects json, text, form, empty, and invalid json', () {
      expect(
        classifyBody(contentType: 'application/json', text: '{"ok":true}'),
        DevToolBodyKind.json,
      );
      expect(
        classifyBody(contentType: 'application/json', text: 'not-json'),
        DevToolBodyKind.text,
      );
      expect(
        classifyBody(contentType: 'text/plain', text: 'hello'),
        DevToolBodyKind.text,
      );
      expect(
        classifyBody(
          contentType: 'application/x-www-form-urlencoded',
          text: 'a=1',
        ),
        DevToolBodyKind.form,
      );
      expect(classifyBody(), DevToolBodyKind.empty);
    });

    test('detects images and fonts from bytes', () {
      expect(
        classifyBody(contentType: 'image/png', bytes: demoPngBytes),
        DevToolBodyKind.image,
      );
      expect(
        classifyBody(contentType: 'font/ttf', bytes: demoFontBytes),
        DevToolBodyKind.font,
      );
      final woff = Uint8List.fromList([0x77, 0x4F, 0x46, 0x46, 0, 0, 0, 0]);
      expect(parseFont(woff)?.format, 'WOFF');
      expect(parseFont(woff)?.family, isNull);
    });

    test('pretty json is indented and the users fixture exceeds 10 lines', () {
      final pretty = prettyJson('{"ok":true,"n":1}');
      expect(pretty, '{\n  "ok": true,\n  "n": 1\n}');
      final users = demoNetworkCalls().first.response!;
      expect(users.kind, DevToolBodyKind.json);
      expect(
        users.displayText!.split('\n').length,
        greaterThan(devToolBodyPreviewLines),
      );
      final window = windowText(
        users.displayText!,
        maxLines: devToolBodyPreviewLines,
        expanded: false,
      );
      expect(window.hasMore, isTrue);
      expect(window.visible.split('\n'), hasLength(devToolBodyPreviewLines));
    });
  });

  group('font name table', () {
    test('reads family, subfamily, and glyph count', () {
      final info = parseFont(demoFontBytes);
      expect(info, isNotNull);
      expect(info!.format, 'TTF');
      expect(info.family, 'Fraunces');
      expect(info.subfamily, 'Regular');
      expect(info.fullName, 'Fraunces Regular');
      expect(info.glyphCount, 312);
    });
  });

  group('multipart', () {
    test('splits a text field and an image part', () {
      final message = describeHttpMessage(
        headers: const [
          DevToolHeader(
            'Content-Type',
            'multipart/form-data; boundary=----DartNativeGo',
          ),
        ],
        bytes: demoMultipartBytes(),
      );
      expect(message.kind, DevToolBodyKind.multipart);
      expect(message.parts, hasLength(2));
      expect(message.parts[0].name, 'title');
      expect(message.parts[0].text, 'Spring launch');
      expect(message.parts[1].filename, 'mark.png');
      expect(message.parts[1].kind, DevToolBodyKind.image);
      expect(message.parts[1].bytes, demoPngBytes);
    });
  });

  group('headers and logs', () {
    test('masks authorization and copies the full log', () {
      expect(isSensitiveHeader('Authorization'), isTrue);
      expect(maskHeaderValue('Bearer demo-token-91af'), '••••91af');
      final entry = demoLogEntries().first;
      final copied = logCopyText(entry);
      expect(copied, startsWith('ERROR'));
      expect(copied, contains('Failed to decode guest bundle'));
      expect(copied, contains('#0 BundleLoader.load'));
    });

    test('filters, endpoint, and sequence follow the demo feed', () {
      final calls = demoNetworkCalls();
      final active = calls.singleWhere((call) => call.id == 'active');
      final timeout = calls.singleWhere((call) => call.id == 'timeout');
      final image = calls.singleWhere((call) => call.id == 'image-get');
      final multipart = calls.singleWhere((call) => call.id == 'multipart');
      expect(networkCallMatchesKind(image, NetworkKindFilter.assets), isTrue);
      expect(
        networkCallMatchesKind(image, NetworkKindFilter.requests),
        isFalse,
      );
      expect(
        networkCallMatchesKind(active, NetworkKindFilter.requests),
        isTrue,
      );
      expect(
        networkCallMatchesKind(multipart, NetworkKindFilter.assets),
        isTrue,
      );
      expect(
        networkCallMatchesStatus(active, NetworkStatusFilter.active),
        isTrue,
      );
      expect(
        networkCallMatchesStatus(active, NetworkStatusFilter.success),
        isFalse,
      );
      expect(
        networkCallMatchesStatus(timeout, NetworkStatusFilter.failed),
        isTrue,
      );
      expect(
        networkCallMatchesStatus(calls.first, NetworkStatusFilter.success),
        isTrue,
      );
      expect(
        networkCallSortCompare(active, timeout, NetworkSort.newest),
        lessThan(0),
      );
      expect(
        networkCallTransferSize(multipart),
        greaterThan(networkCallTransferSize(timeout)),
      );
      expect(
        networkCallSortCompare(multipart, timeout, NetworkSort.largest),
        lessThan(0),
      );
      expect(
        networkCallSortCompare(timeout, multipart, NetworkSort.smallest),
        lessThan(0),
      );
      expect(networkCallMatchesHost(image, 'cdn.example.com'), isTrue);
      expect(networkCallMatchesQuery(calls.first, 'lovelace'), isTrue);
      expect(displayEndpoint(calls.first.url), 'api.example.com:443');
      expect(networkCallSequence(calls, calls.indexOf(active)), calls.length);
      expect(networkCallSequence(calls, calls.indexOf(timeout)), 1);
      expect(formatDevToolClock(active.startedAt), hasLength(5));
    });

    test('demo calls cover image, font, form, and a failure', () {
      final calls = demoNetworkCalls();
      expect(
        calls.map((call) => call.id),
        containsAll([
          'image-get',
          'image-put',
          'font-get',
          'font-post',
          'form',
        ]),
      );
      final failed = calls.last;
      expect(failed.response, isNull);
      expect(failed.error, 'Connection timed out');
      expect(failed.request.query.single.value, '8');
      final users = calls.first;
      expect(
        users.request.headers.length,
        greaterThan(devToolHeaderPreviewCount),
      );
      expect(users.request.query.map((field) => field.name), [
        'page',
        'limit',
        'q',
      ]);
    });
  });
}
