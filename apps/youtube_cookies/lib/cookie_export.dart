/// Turns the cookie string a web page can read (`document.cookie`) into a
/// Netscape cookie file the user can copy or share.
///
/// `dartnative_webview` 1.0.1 has no cookie-jar API and no script-result
/// callback. The screen runs a `javascript:` load that navigates to
/// [exportScheme] with the page's cookie string, and [captureFromNavigation]
/// reads that URL. Cookies the browser marks HttpOnly never appear in
/// `document.cookie`, so they are not in the file.
library;

const exportScheme = 'youtube-cookies';

const _harvestHost = 'export';

/// How the web view should treat a URL the page (or the export script) asked
/// for.
enum HarvestDecision {
  /// The export script is handing cookies back. Keep the current page.
  take,

  /// Ordinary web navigation, including the `javascript:` harvest load.
  allow,

  /// A non-web scheme the app does not use.
  block,
}

class PageCookie {
  const PageCookie({
    required this.name,
    required this.value,
    required this.domain,
    required this.path,
    required this.secure,
  });

  final String name;
  final String value;
  final String domain;
  final String path;
  final bool secure;
}

class CapturedCookies {
  const CapturedCookies({
    required this.pageUrl,
    required this.cookies,
    required this.netscape,
  });

  final String pageUrl;
  final List<PageCookie> cookies;
  final String netscape;
}

/// Script assigned to `location.href` from the current page.
String cookieHarvestSource() {
  return "location.href='$exportScheme://$_harvestHost?c='+encodeURIComponent(document.cookie)";
}

/// Request the web view loads to ask the current page for its cookies.
Uri cookieHarvestRequest() {
  return Uri.parse('javascript:${cookieHarvestSource()}');
}

HarvestDecision classifyNavigation(String url) {
  final scheme = Uri.tryParse(url)?.scheme ?? '';
  if (scheme == exportScheme) return HarvestDecision.take;
  if (scheme == 'http' ||
      scheme == 'https' ||
      scheme == 'about' ||
      scheme == 'javascript') {
    return HarvestDecision.allow;
  }
  return HarvestDecision.block;
}

/// Domain attribute for a Netscape row. YouTube and Google cookies are stored
/// on the registrable parent so they match the hosts those sites use.
String cookieDomainForHost(String host) {
  final h = host.toLowerCase().trim();
  if (h.isEmpty) return '.youtube.com';
  if (h == 'youtube.com' || h.endsWith('.youtube.com')) return '.youtube.com';
  if (h == 'youtu.be' || h.endsWith('.youtu.be')) return '.youtu.be';
  if (h == 'google.com' || h.endsWith('.google.com')) return '.google.com';
  if (h.startsWith('.')) return h;
  return '.$h';
}

/// Parses a `document.cookie` header (`a=b; c=d=e`). Later duplicates win,
/// matching how a page sees one value per name.
List<PageCookie> parseDocumentCookie(
  String raw, {
  required String host,
  bool secure = true,
}) {
  final domain = cookieDomainForHost(host);
  final byName = <String, PageCookie>{};
  for (final part in raw.split(';')) {
    final trimmed = part.trim();
    if (trimmed.isEmpty) continue;
    final eq = trimmed.indexOf('=');
    if (eq <= 0) continue;
    final name = _sanitize(trimmed.substring(0, eq).trim());
    final value = _sanitize(trimmed.substring(eq + 1).trim());
    if (name.isEmpty) continue;
    byName[name] = PageCookie(
      name: name,
      value: value,
      domain: domain,
      path: '/',
      secure: secure,
    );
  }
  final cookies = byName.values.toList()
    ..sort((a, b) => a.name.compareTo(b.name));
  return cookies;
}

String toNetscape(List<PageCookie> cookies, {DateTime? now}) {
  final expiry =
      (now ?? DateTime.now().toUtc())
          .add(const Duration(days: 365))
          .millisecondsSinceEpoch ~/
      1000;
  final buffer = StringBuffer()
    ..writeln('# Netscape HTTP Cookie File')
    ..writeln('# Cookies the YouTube page could read at export time.')
    ..writeln(
      '# HttpOnly cookies stay in the web view; dartnative_webview 1.0.1 does not expose them.',
    )
    ..writeln(
      '# Expiry is one year from export because document.cookie has no expiry.',
    );
  for (final cookie in cookies) {
    final includeSubdomains = cookie.domain.startsWith('.') ? 'TRUE' : 'FALSE';
    final secure = cookie.secure ? 'TRUE' : 'FALSE';
    buffer.writeln(
      '${cookie.domain}\t$includeSubdomains\t${cookie.path}\t$secure\t$expiry\t${cookie.name}\t${cookie.value}',
    );
  }
  return buffer.toString();
}

/// Reads an export navigation, or returns null when [navigationUrl] is not
/// one. [pageUrl] is the page the harvest ran on.
CapturedCookies? captureFromNavigation({
  required String navigationUrl,
  required String pageUrl,
  DateTime? now,
}) {
  if (classifyNavigation(navigationUrl) != HarvestDecision.take) return null;
  final uri = Uri.tryParse(navigationUrl);
  if (uri == null) return null;
  final raw = uri.queryParameters['c'] ?? '';
  final page = Uri.tryParse(pageUrl);
  final host = page?.host ?? '';
  final secure = page?.scheme != 'http';
  final cookies = parseDocumentCookie(raw, host: host, secure: secure);
  return CapturedCookies(
    pageUrl: pageUrl,
    cookies: cookies,
    netscape: toNetscape(cookies, now: now),
  );
}

String _sanitize(String value) {
  return value.replaceAll('\r', '').replaceAll('\n', '').replaceAll('\t', '');
}
