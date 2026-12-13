import 'package:test/test.dart';
import 'package:youtube_cookies/cookie_export.dart';

void main() {
  group('parseDocumentCookie', () {
    test('splits name and value and keeps equals in the value', () {
      final cookies = parseDocumentCookie(
        'PREF=f1=abc; VISITOR=xyz',
        host: 'www.youtube.com',
      );
      expect(cookies.map((c) => c.name), ['PREF', 'VISITOR']);
      expect(cookies.first.value, 'f1=abc');
      expect(cookies.first.domain, '.youtube.com');
      expect(cookies.first.path, '/');
      expect(cookies.first.secure, isTrue);
    });

    test(
      'empty and nameless parts are dropped and duplicates keep the last value',
      () {
        final cookies = parseDocumentCookie(
          ' ; a=1; a=2; =nope; bare',
          host: 'm.youtube.com',
          secure: false,
        );
        expect(cookies, hasLength(1));
        expect(cookies.single.name, 'a');
        expect(cookies.single.value, '2');
        expect(cookies.single.secure, isFalse);
      },
    );

    test(
      'maps YouTube, youtu.be, and Google hosts onto their parent domain',
      () {
        expect(cookieDomainForHost('www.youtube.com'), '.youtube.com');
        expect(cookieDomainForHost('youtu.be'), '.youtu.be');
        expect(cookieDomainForHost('accounts.google.com'), '.google.com');
        expect(cookieDomainForHost(''), '.youtube.com');
        expect(cookieDomainForHost('music.youtube.com'), '.youtube.com');
      },
    );
  });

  group('netscape file', () {
    test('writes a future expiry and seven tab-separated fields', () {
      final now = DateTime.utc(2026, 1, 1);
      final text = toNetscape(
        parseDocumentCookie('SID_SAMPLE=abc', host: 'www.youtube.com'),
        now: now,
      );
      expect(text, contains('# Netscape HTTP Cookie File'));
      expect(text, contains('HttpOnly'));
      final row = text
          .split('\n')
          .lastWhere((line) => line.startsWith('.youtube.com'));
      final fields = row.split('\t');
      expect(fields, hasLength(7));
      expect(fields[0], '.youtube.com');
      expect(fields[1], 'TRUE');
      expect(fields[2], '/');
      expect(fields[3], 'TRUE');
      expect(
        int.parse(fields[4]),
        greaterThan(now.millisecondsSinceEpoch ~/ 1000),
      );
      expect(fields[5], 'SID_SAMPLE');
      expect(fields[6], 'abc');
    });
  });

  group('harvest navigation', () {
    test(
      'the harvest request is a javascript load the web view is allowed to run',
      () {
        final request = cookieHarvestRequest();
        expect(request.scheme, 'javascript');
        expect(request.toString(), contains(exportScheme));
        expect(classifyNavigation(request.toString()), HarvestDecision.allow);
      },
    );

    test('an export navigation is captured and other schemes are not', () {
      const page = 'https://www.youtube.com/feed/library';
      final payload = Uri.encodeComponent('PREF=tz=UTC; YSC=session');
      final captured = captureFromNavigation(
        navigationUrl: '$exportScheme://export?c=$payload',
        pageUrl: page,
        now: DateTime.utc(2026, 6, 1),
      );
      expect(captured, isNotNull);
      expect(captured!.cookies.map((c) => c.name), ['PREF', 'YSC']);
      expect(captured.cookies.first.value, 'tz=UTC');
      expect(captured.pageUrl, page);
      expect(
        classifyNavigation('https://www.youtube.com/'),
        HarvestDecision.allow,
      );
      expect(
        classifyNavigation('myapp://done'),
        HarvestDecision.block,
      );
      expect(
        captureFromNavigation(
          navigationUrl: 'https://www.youtube.com/',
          pageUrl: page,
        ),
        isNull,
      );
    });
  });
}
