/// Anisette header provider (no Node.js required).
///
/// Uses `ANISETTE_URL` if set, or on macOS compiles a tiny Swift helper that
/// queries macOS's built-in `AOSKit` framework.
library;

import 'dart:convert';
import 'dart:io';

import '../ios_install_command.dart';

class AnisetteProvider {
  AnisetteProvider._();

  static Future<Map<String, String>> fetchHeaders({
    required Directory cacheDir,
  }) async {
    final url = Platform.environment['ANISETTE_URL']?.trim();
    if (url != null && url.isNotEmpty) {
      return _fetchFromServer(Uri.parse(url));
    }
    if (Platform.isMacOS) {
      return _fetchFromMacOsHelper(cacheDir);
    }
    throw IosInstallException(
      'Anisette headers are required for Apple ID login on ${Platform.operatingSystem}. '
      'Set ANISETTE_URL to an anisette-v3 server (for example: '
      'docker run -d -p 6969:6969 dadoum/anisette-v3-server, then '
      'export ANISETTE_URL=http://localhost:6969).',
    );
  }

  static Future<Map<String, String>> _fetchFromServer(Uri uri) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', 'dngo-cli');
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) {
        throw IosInstallException(
          'Anisette server $uri returned HTTP ${res.statusCode}: $body',
        );
      }
      final decoded = jsonDecode(body);
      if (decoded is! Map) {
        throw IosInstallException('Invalid JSON from anisette server $uri');
      }
      return {for (final e in decoded.entries) '${e.key}': '${e.value}'};
    } finally {
      client.close();
    }
  }

  static Future<Map<String, String>> _fetchFromMacOsHelper(
    Directory cacheDir,
  ) async {
    await cacheDir.create(recursive: true);
    final bin = File('${cacheDir.path}/dngo-anisette');
    if (!bin.existsSync()) {
      final src = File('${cacheDir.path}/dngo-anisette.swift');
      await src.writeAsString(_swiftAnisetteSource);
      final r = await Process.run('swiftc', [
        '-O',
        src.path,
        '-o',
        bin.path,
        '-F',
        '/System/Library/PrivateFrameworks',
        '-framework',
        'AOSKit',
      ]);
      if (r.exitCode != 0) {
        throw IosInstallException(
          'Failed to build macOS anisette helper (set ANISETTE_URL as a '
          'fallback):\n${r.stderr}',
        );
      }
    }
    final r = await Process.run(bin.path, const []);
    if (r.exitCode != 0) {
      throw IosInstallException(
        'macOS anisette helper failed (set ANISETTE_URL as a fallback):\n'
        '${r.stderr}',
      );
    }
    final decoded = jsonDecode('${r.stdout}');
    if (decoded is! Map) {
      throw IosInstallException('Invalid output from macOS anisette helper.');
    }
    return {for (final e in decoded.entries) '${e.key}': '${e.value}'};
  }
}

const String _swiftAnisetteSource = r'''
import Foundation

@_silgen_name("AOSUtilities_RetrieveOTPHeadersForDSID")
func AOSUtilities_RetrieveOTPHeadersForDSID(_ dsid: AnyObject?) -> NSDictionary?

if let headers = AOSUtilities_RetrieveOTPHeadersForDSID(nil) as? [String: String] {
    let data = try JSONSerialization.data(withJSONObject: headers)
    print(String(data: data, encoding: .utf8)!)
} else {
    fputs("Failed to retrieve AOSKit OTP headers\n", stderr)
    exit(1)
}
''';
