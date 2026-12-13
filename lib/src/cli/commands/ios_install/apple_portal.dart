/// Pure-Dart Apple Developer Portal client (`developerservices2.apple.com`).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../ios_install_command.dart';
import 'apple_auth.dart';
import 'plist_codec.dart';

class AppleAuthExpiredException implements Exception {
  final String message;
  const AppleAuthExpiredException(this.message);
  @override
  String toString() => message;
}

class ProvisioningMaterial {
  final File p12File;
  final String p12Password;
  final File profileFile;
  final String bundleId;

  const ProvisioningMaterial({
    required this.p12File,
    required this.p12Password,
    required this.profileFile,
    required this.bundleId,
  });
}

class ApplePortalClient {
  static const _baseUrl =
      'https://developerservices2.apple.com/services/QH65B2';

  final AppleSession session;
  final Directory workDir;

  ApplePortalClient({required this.session, required this.workDir});

  Future<ProvisioningMaterial> prepareProvisioning({
    required String deviceUdid,
    required String deviceName,
    required String bundleId,
    String? teamId,
  }) async {
    final resolvedTeam = await _resolveTeam(teamId);
    await _ensureDevice(resolvedTeam, deviceUdid, deviceName);
    final (p12File, p12Password) = await _ensureCertificate(resolvedTeam);
    final appIdId = await _ensureAppId(resolvedTeam, bundleId);
    final profileBytes = await _downloadProfile(resolvedTeam, appIdId);

    final profileFile = File('${workDir.path}/dngo.mobileprovision');
    await profileFile.writeAsBytes(profileBytes);

    return ProvisioningMaterial(
      p12File: p12File,
      p12Password: p12Password,
      profileFile: profileFile,
      bundleId: bundleId,
    );
  }

  Future<String> _resolveTeam(String? requestedTeamId) async {
    final res = await _post('listTeams.action', {});
    final teams =
        (res['teams'] as List?)?.whereType<Map>().toList() ?? const [];
    if (teams.isEmpty) {
      throw IosInstallException(
        'No Apple Developer teams found for ${session.appleId}.',
      );
    }
    if (requestedTeamId != null) {
      for (final t in teams) {
        if ('${t['teamId']}' == requestedTeamId) return requestedTeamId;
      }
      throw IosInstallException(
        'Team $requestedTeamId not found on this account.',
      );
    }
    return '${teams.first['teamId']}';
  }

  Future<void> _ensureDevice(String teamId, String udid, String name) async {
    final res = await _post('ios/listDevices.action', {'teamId': teamId});
    final devices = (res['devices'] as List?)?.whereType<Map>() ?? const [];
    for (final d in devices) {
      if ('${d['deviceNumber']}'.toLowerCase() == udid.toLowerCase()) return;
    }
    await _post('ios/addDevice.action', {
      'teamId': teamId,
      'deviceNumber': udid,
      'name': name,
    });
  }

  Future<(File, String)> _ensureCertificate(String teamId) async {
    final keyFile = File('${workDir.path}/dev.key');
    final csrFile = File('${workDir.path}/dev.csr');
    final certDer = File('${workDir.path}/dev.cer');
    final certPem = File('${workDir.path}/dev.pem');
    final p12File = File('${workDir.path}/dev.p12');
    const p12Password = 'dngo';

    await _openssl([
      'req',
      '-new',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-keyout',
      keyFile.path,
      '-out',
      csrFile.path,
      '-subj',
      '/CN=dngo/O=DartNativeGo',
    ]);

    final csrText = await csrFile.readAsString();
    final res = await _post('ios/submitDevelopmentCSR.action', {
      'teamId': teamId,
      'csrContent': csrText,
      'machineId': 'dngo',
      'machineName': 'dngo',
    });

    final certMap = (res['certRequest'] ?? res['certificate']) as Map?;
    final certContent = certMap?['certContent'];
    if (certContent is! Uint8List) {
      throw IosInstallException(
        'Apple did not return a development certificate.',
      );
    }
    await certDer.writeAsBytes(certContent);
    await _openssl([
      'x509',
      '-inform',
      'DER',
      '-in',
      certDer.path,
      '-out',
      certPem.path,
    ]);
    await _openssl([
      'pkcs12',
      '-export',
      '-out',
      p12File.path,
      '-inkey',
      keyFile.path,
      '-in',
      certPem.path,
      '-passout',
      'pass:$p12Password',
    ]);
    return (p12File, p12Password);
  }

  Future<String> _ensureAppId(String teamId, String bundleId) async {
    final res = await _post('ios/listAppIds.action', {'teamId': teamId});
    final appIds = (res['appIds'] as List?)?.whereType<Map>() ?? const [];
    for (final a in appIds) {
      if ('${a['identifier']}' == bundleId) return '${a['appIdId']}';
    }
    final added = await _post('ios/addAppId.action', {
      'teamId': teamId,
      'identifier': bundleId,
      'name': 'dngo-${bundleId.replaceAll('.', '-')}',
    });
    final appIdMap = added['appId'] as Map?;
    final appIdId = appIdMap?['appIdId'];
    if (appIdId == null) {
      throw IosInstallException('Failed to register App ID $bundleId.');
    }
    return '$appIdId';
  }

  Future<Uint8List> _downloadProfile(String teamId, String appIdId) async {
    final res = await _post('ios/downloadTeamProvisioningProfile.action', {
      'teamId': teamId,
      'appIdId': appIdId,
    });
    final profile = res['provisioningProfile'];
    final encoded = profile is Map ? profile['encodedProfile'] : null;
    if (encoded is! Uint8List) {
      throw IosInstallException('Apple did not return a provisioning profile.');
    }
    return encoded;
  }

  Future<Map<String, Object?>> _post(
    String action,
    Map<String, Object?> params,
  ) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse('$_baseUrl/$action'));
      req.headers.set('Content-Type', 'text/x-xml-plist');
      req.headers.set('Accept', 'text/x-xml-plist');
      req.headers.set('User-Agent', 'Xcode');
      req.headers.set('X-Xcode-Version', '15.0 (15A240d)');
      if (session.identityToken != null) {
        req.headers.set('X-Apple-Identity-Token', session.identityToken!);
      }
      req.write(
        encodePlist({
          'clientId': 'XABBG36SBA',
          'protocolVersion': 'QH65B2',
          'requestId': DateTime.now().microsecondsSinceEpoch.toString(),
          'userLocale': ['en_US'],
          ...params,
        }),
      );
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw const AppleAuthExpiredException('Apple session expired.');
      }
      if (res.statusCode >= 400) {
        throw IosInstallException('Apple portal HTTP ${res.statusCode}: $body');
      }
      final decoded = decodePlist(body);
      if (decoded is! Map) {
        throw IosInstallException('Invalid plist from Apple Developer Portal.');
      }
      final resultCode = decoded['resultCode'] as int? ?? 0;
      if (resultCode == 1100 || resultCode == 1200) {
        throw const AppleAuthExpiredException('Apple session expired.');
      }
      if (resultCode != 0) {
        throw IosInstallException(
          'Apple Developer Portal error ($resultCode): '
          '${decoded['userString'] ?? decoded['resultString'] ?? 'unknown'}',
        );
      }
      return decoded.cast<String, Object?>();
    } finally {
      client.close();
    }
  }

  static Future<void> _openssl(List<String> args) async {
    final r = await Process.run('openssl', args);
    if (r.exitCode != 0) {
      throw IosInstallException('openssl ${args.first} failed:\n${r.stderr}');
    }
  }
}
