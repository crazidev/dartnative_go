/// Pure-Dart Apple GrandSlam (SRP-6a) authentication and session storage.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../ios_install_command.dart';
import 'anisette.dart';
import 'plist_codec.dart';

class AppleSession {
  final String appleId;
  final String dsid;
  final String token;
  final String? identityToken;

  const AppleSession({
    required this.appleId,
    required this.dsid,
    required this.token,
    this.identityToken,
  });

  Map<String, dynamic> toJson() => {
    'appleId': appleId,
    'dsid': dsid,
    'token': token,
    if (identityToken != null) 'identityToken': identityToken,
  };

  factory AppleSession.fromJson(Map<String, dynamic> json) => AppleSession(
    appleId: '${json['appleId'] ?? ''}',
    dsid: '${json['dsid'] ?? ''}',
    token: '${json['token'] ?? ''}',
    identityToken: json['identityToken'] as String?,
  );
}

class AppleAuthClient {
  static final Uri _gsaEndpoint = Uri.parse(
    'https://gsa.apple.com/grandslam/GsService2',
  );

  // RFC 5054 2048-bit prime N and generator g = 2.
  static final BigInt _n = BigInt.parse(
    'AC6BDB41324A9A9BF166DE5E1389582FAF72B6651987EE07FC3192943DB56050'
    'A37329CBB4A099ED8193E0757767A13DD52312AB4B03310DCD7F48A9DA04FD50'
    'E8083969EDB767B0CF6095179A163AB3661A05FBD5FAAAE82918A9962F0B93B8'
    '55F97993EC975EEAA80D740ADBF4FF747359D041D5C33EA71D281E446B14773B'
    'CA97B43A23FB801676BD207A436C6481F1D2B9078717461A5B9D32E688F87748'
    '544523B524B0D57D5EA77A2775D2ECFA032CFBDBF52FB3786160279004E57AE6'
    'AF874E7303CE53299CCC041C7BC308D82A5698F3A8D0C38271AE35F8E9DBFBB6'
    '94B5C803D89F7AE435DE236D525F54759B65E372FCD68EF20FA7111F9E4AFF73',
    radix: 16,
  );
  static final BigInt _g = BigInt.from(2);

  static File _sessionFile(Directory cacheDir) =>
      File('${cacheDir.path}/session.json');

  static Future<AppleSession?> loadSession(Directory cacheDir) async {
    final file = _sessionFile(cacheDir);
    if (!file.existsSync()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        final session = AppleSession.fromJson(decoded);
        if (session.appleId.isNotEmpty && session.token.isNotEmpty) {
          return session;
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<void> saveSession(
    Directory cacheDir,
    AppleSession session,
  ) async {
    await cacheDir.create(recursive: true);
    final file = _sessionFile(cacheDir);
    await file.writeAsString(jsonEncode(session.toJson()));
    if (!Platform.isWindows) {
      await Process.run('chmod', ['600', file.path]);
    }
  }

  static Future<void> clearSession(Directory cacheDir) async {
    final file = _sessionFile(cacheDir);
    if (file.existsSync()) await file.delete();
  }

  /// Authenticates with Apple GrandSlam (SRP-6a + optional 2FA).
  static Future<AppleSession> signIn({
    required Directory cacheDir,
    required String appleId,
    required String password,
    required Future<String> Function(String authMode) prompt2fa,
    bool preferSms = false,
  }) async {
    final anisette = await AnisetteProvider.fetchHeaders(cacheDir: cacheDir);

    final aBytes = _randomBytes(32);
    final a = _bytesToBigInt(aBytes);
    final A = _g.modPow(a, _n);
    final aPub = _bigIntToBytes(A, 256);

    final initRes = await _postGsa(
      anisette: anisette,
      parameters: {
        'A2k': aPub,
        'ps': ['s2k', 's2k_fo'],
        'u': appleId,
        'o': 'init',
      },
    );

    final sp = '${initRes['sp'] ?? 's2k'}';
    final salt = initRes['salt'] as Uint8List?;
    final bPub = initRes['B'] as Uint8List?;
    final c = '${initRes['c'] ?? ''}';
    final iterations = (initRes['iteration'] as int?) ?? 20000;
    if (salt == null || bPub == null) {
      throw IosInstallException('Unexpected GrandSlam init response.');
    }

    final passHash = _pbkdf2Sha256(
      Uint8List.fromList(utf8.encode(password)),
      salt,
      iterations,
      32,
      hexEncode: sp == 's2k_fo',
    );

    final k = _bytesToBigInt(
      _sha256([_bigIntToBytes(_n, 256), _bigIntToBytes(_g, 256)]),
    );
    final u = _bytesToBigInt(_sha256([aPub, bPub]));
    final x = _bytesToBigInt(
      _sha256([
        salt,
        _sha256([utf8.encode('$appleId:'), passHash]),
      ]),
    );
    final B = _bytesToBigInt(bPub);
    final exp = a + u * x;
    final base = (B - (k * _g.modPow(x, _n)) % _n) % _n;
    final S = base.modPow(exp, _n);
    final K = _sha256([_bigIntToBytes(S, 256)]);

    final m1 = _sha256([
      _xor(
        _sha256([_bigIntToBytes(_n, 256)]),
        _sha256([_bigIntToBytes(_g, 256)]),
      ),
      _sha256([utf8.encode(appleId)]),
      salt,
      aPub,
      bPub,
      K,
    ]);

    final completeRes = await _postGsa(
      anisette: anisette,
      parameters: {'M1': m1, 'c': c, 'u': appleId, 'o': 'complete'},
    );

    final status = completeRes['Status'] as Map?;
    final ec = status?['ec'] as int? ?? 0;
    if (ec == -20101 || ec == -20209) {
      throw IosInstallException(
        'Apple rejected the Apple ID or password. '
        'Use your Apple ID password (not an app-specific password).',
      );
    }
    if (ec != 0) {
      throw IosInstallException(
        'Apple sign-in failed (${status?['em'] ?? 'code $ec'}).',
      );
    }

    final spd = completeRes['spd'] as Uint8List?;
    if (spd == null) {
      throw IosInstallException('Missing session payload from Apple.');
    }

    final decrypted = await _decryptSpd(K, spd);
    final plist = decodePlist(utf8.decode(decrypted)) as Map?;
    final dsid = '${plist?['dsid'] ?? ''}';
    final idmsToken = '${plist?['idmsToken'] ?? ''}';
    final sk = plist?['sk'] as Uint8List?;
    final cToken = plist?['c'] as Uint8List?;

    // Check if 2FA is required.
    final authType = '${status?['au'] ?? ''}';
    if (authType == 'trustedDeviceSecondaryAuth' ||
        authType == 'secondaryAuth') {
      final mode = preferSms ? 'sms' : 'trustedDevice';
      final code = await prompt2fa(mode);
      await _submit2fa(
        dsid: dsid,
        idmsToken: idmsToken,
        code: code,
        anisette: anisette,
      );
    }

    final session = AppleSession(
      appleId: appleId,
      dsid: dsid,
      token: idmsToken.isNotEmpty
          ? idmsToken
          : base64Encode(cToken ?? sk ?? Uint8List(0)),
      identityToken: base64Encode(utf8.encode('$dsid:$idmsToken')),
    );
    await saveSession(cacheDir, session);
    return session;
  }

  static Future<void> _submit2fa({
    required String dsid,
    required String idmsToken,
    required String code,
    required Map<String, String> anisette,
  }) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(
        Uri.parse(
          'https://gsa.apple.com/auth/verify/trusteddevice/securitycode',
        ),
      );
      req.headers.set('Content-Type', 'application/x-apple-plist');
      req.headers.set('Accept', 'application/x-apple-plist');
      req.headers.set(
        'X-Apple-Identity-Token',
        base64Encode(utf8.encode('$dsid:$idmsToken')),
      );
      for (final e in anisette.entries) {
        req.headers.set(e.key, e.value);
      }
      req.write(
        encodePlist({
          'securityCode': {'code': code},
        }),
      );
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode >= 400) {
        throw IosInstallException(
          '2FA verification failed (HTTP ${res.statusCode}): $body',
        );
      }
    } finally {
      client.close();
    }
  }

  static Future<Map<String, Object?>> _postGsa({
    required Map<String, String> anisette,
    required Map<String, Object?> parameters,
  }) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(_gsaEndpoint);
      req.headers.set('Content-Type', 'text/x-xml-plist');
      req.headers.set('Accept', '*/*');
      req.headers.set('User-Agent', 'akd/1.0 CFNetwork/1404.0.5 Darwin/22.3.0');
      req.headers.set(
        'X-MMe-Client-Info',
        '<MacBookPro18,3> <macOS;13.2.1;22D68> <com.apple.AuthKit/1 (com.apple.dt.Xcode/3594.4.19)>',
      );
      for (final e in anisette.entries) {
        req.headers.set(e.key, e.value);
      }
      req.write(
        encodePlist({
          'Header': {'Version': '1.0.1'},
          'Request': {
            'cpd': {
              'bootstrap': true,
              'icscrec': true,
              'pbe': false,
              'prkgen': true,
              'svct': 'iCloud',
            },
            ...parameters,
          },
        }),
      );
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) {
        throw IosInstallException('Apple auth HTTP ${res.statusCode}: $body');
      }
      final parsed = decodePlist(body);
      if (parsed is! Map || parsed['Response'] is! Map) {
        throw IosInstallException('Invalid plist response from Apple.');
      }
      return (parsed['Response'] as Map).cast<String, Object?>();
    } finally {
      client.close();
    }
  }

  static Future<Uint8List> _decryptSpd(Uint8List k, Uint8List spd) async {
    final key = Hmac(sha256, k).convert(utf8.encode('extra data key:')).bytes;
    final iv = Hmac(
      sha256,
      k,
    ).convert(utf8.encode('extra data iv:')).bytes.sublist(0, 16);
    final tmp = await Directory.systemTemp.createTemp('dngo_spd_');
    try {
      final inFile = File('${tmp.path}/in.bin');
      final outFile = File('${tmp.path}/out.bin');
      await inFile.writeAsBytes(spd);
      final r = await Process.run('openssl', [
        'enc',
        '-aes-256-cbc',
        '-d',
        '-K',
        _hex(key),
        '-iv',
        _hex(iv),
        '-in',
        inFile.path,
        '-out',
        outFile.path,
      ]);
      if (r.exitCode != 0) {
        throw IosInstallException(
          'Failed to decrypt Apple session: ${r.stderr}',
        );
      }
      return await outFile.readAsBytes();
    } finally {
      await tmp.delete(recursive: true).catchError((_) => tmp);
    }
  }

  static Uint8List _sha256(List<List<int>> parts) {
    final out = BytesBuilder(copy: false);
    for (final p in parts) {
      out.add(p);
    }
    return Uint8List.fromList(sha256.convert(out.toBytes()).bytes);
  }

  static Uint8List _pbkdf2Sha256(
    Uint8List password,
    Uint8List salt,
    int iterations,
    int keyLength, {
    bool hexEncode = false,
  }) {
    final pass = hexEncode
        ? Uint8List.fromList(utf8.encode(_hex(sha256.convert(password).bytes)))
        : password;
    final hmac = Hmac(sha256, pass);
    final result = BytesBuilder();
    var blockIndex = 1;
    while (result.length < keyLength) {
      final blockSalt = Uint8List(salt.length + 4)
        ..setAll(0, salt)
        ..buffer.asByteData().setUint32(salt.length, blockIndex);
      var u = Uint8List.fromList(hmac.convert(blockSalt).bytes);
      final t = Uint8List.fromList(u);
      for (var i = 1; i < iterations; i++) {
        u = Uint8List.fromList(hmac.convert(u).bytes);
        for (var j = 0; j < t.length; j++) {
          t[j] ^= u[j];
        }
      }
      result.add(t);
      blockIndex++;
    }
    return Uint8List.fromList(result.toBytes().sublist(0, keyLength));
  }

  static Uint8List _xor(Uint8List a, Uint8List b) {
    final out = Uint8List(a.length);
    for (var i = 0; i < a.length; i++) {
      out[i] = a[i] ^ b[i];
    }
    return out;
  }

  static Uint8List _randomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(List.generate(length, (_) => rng.nextInt(256)));
  }

  static BigInt _bytesToBigInt(List<int> bytes) {
    var result = BigInt.zero;
    for (final b in bytes) {
      result = (result << 8) | BigInt.from(b);
    }
    return result;
  }

  static Uint8List _bigIntToBytes(BigInt number, int length) {
    final out = Uint8List(length);
    var n = number;
    for (var i = length - 1; i >= 0; i--) {
      out[i] = (n & BigInt.from(0xff)).toInt();
      n >>= 8;
    }
    return out;
  }

  static String _hex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}
