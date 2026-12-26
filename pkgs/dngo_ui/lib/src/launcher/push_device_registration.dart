import 'dart:convert';
import 'dart:math';

import 'package:dartnative_shared_preferences/dartnative_shared_preferences.dart';
import 'package:dngo_api/host_api.dart';

/// UI-side view of a push device registration returned by [DartGoHost] (or
/// mocked when `dngo_ui` runs standalone / inside a prebuilt shell that predates
/// the bridged push API).
class PushDeviceRegistration {
  /// The device's Go push token (`dgo_…`), also the Firestore doc id.
  final String goPushToken;

  /// Whether this registration minted the token (first time on device).
  final bool isNewToken;

  /// Whether Firestore acknowledged the write (false when queued offline).
  final bool synced;

  const PushDeviceRegistration({
    required this.goPushToken,
    required this.isNewToken,
    required this.synced,
  });
}

/// Thin UI client over `package:dngo_api/host_api.dart` for push registration
/// and test-push queueing.
///
/// The real Firestore push engine lives in the host shell and is exposed via
/// [DartGoHost]. When `dngo_ui` runs standalone (no host binding) or is
/// previewed inside an older prebuilt shell that does not yet bridge the push
/// methods, each call transparently falls back to SharedPreferences-backed
/// local storage so the Go push token stays stable across screen visits and
/// restarts without requiring a native rebuild.
class PushDeviceRegistrar {
  final String appVersion;

  static const String kGoPushTokenKey = 'dartnative_go_go_push_token';
  static const String kPermissionGrantedKey =
      'dartnative_go_push_permission_granted';

  static final RegExp _goPushTokenPattern =
      RegExp(r'^dgo_[A-Za-z0-9_-]{43}$');

  // Local cache + SharedPreferences fallback for standalone / older shells.
  static SharedPreferences? _prefs;
  static String? _cachedGoPushToken;
  static String? _cachedFcmToken;
  static bool? _cachedPermissionGranted;
  static bool _tokenIsNew = true;
  static int _mockCommandCounter = 0;

  PushDeviceRegistrar({this.appVersion = ''});

  static String generateGoPushToken([Random? random]) {
    final rng = random ?? Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    return 'dgo_${base64Url.encode(bytes).replaceAll('=', '')}';
  }

  static bool isValidGoPushToken(String? token) =>
      token != null && _goPushTokenPattern.hasMatch(token);

  static Future<String?> _readPrefsGoToken() async {
    if (_cachedGoPushToken != null) return _cachedGoPushToken;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final saved = prefs.getString(kGoPushTokenKey);
      if (isValidGoPushToken(saved)) {
        _cachedGoPushToken = saved;
        _tokenIsNew = false;
        return saved;
      }
    } catch (_) {}
    return _cachedGoPushToken;
  }

  static Future<String> _loadOrCreateLocalGoToken() async {
    final existing = await _readPrefsGoToken();
    if (existing != null) return existing;
    final token = generateGoPushToken();
    _cachedGoPushToken = token;
    _tokenIsNew = true;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      await prefs.setString(kGoPushTokenKey, token);
    } catch (_) {}
    return token;
  }

  static Future<bool?> _readPrefsPermissionGranted() async {
    if (_cachedPermissionGranted != null) return _cachedPermissionGranted;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final saved = prefs.getBool(kPermissionGrantedKey);
      if (saved != null) {
        _cachedPermissionGranted = saved;
        return saved;
      }
    } catch (_) {}
    return _cachedPermissionGranted;
  }

  static Future<void> _savePrefsPermissionGranted(bool granted) async {
    _cachedPermissionGranted = granted;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      await prefs.setBool(kPermissionGrantedKey, granted);
    } catch (_) {}
  }

  static PushDeviceRegistration _unwrapRegistration(dynamic raw) {
    return PushDeviceRegistration(
      goPushToken: raw.goPushToken as String,
      isNewToken: raw.isNewToken == true,
      synced: raw.synced == true,
    );
  }

  static Future<String?> loadGoPushToken() async {
    try {
      final hostToken = await DartGoHost.loadGoPushToken();
      if (isValidGoPushToken(hostToken)) {
        _cachedGoPushToken = hostToken;
        _tokenIsNew = false;
        return hostToken;
      }
    } catch (_) {}
    return _readPrefsGoToken();
  }

  static Future<bool?> loadPermissionGranted() async {
    try {
      final hostGranted = await DartGoHost.loadPushPermissionGranted();
      if (hostGranted != null) {
        _cachedPermissionGranted = hostGranted;
        return hostGranted;
      }
    } catch (_) {}
    return _readPrefsPermissionGranted();
  }

  Future<PushDeviceRegistration> register({
    required String fcmToken,
    required bool permissionGranted,
  }) async {
    print(
      '[PushDeviceRegistrar] register() called '
      '(permissionGranted=$permissionGranted, fcmToken=${fcmToken.length} chars)',
    );
    await _savePrefsPermissionGranted(permissionGranted);
    try {
      final dynamic raw = await DartGoHost.registerPushDevice(
        fcmToken: fcmToken,
        permissionGranted: permissionGranted,
      );
      final reg = _unwrapRegistration(raw);
      _cachedGoPushToken = reg.goPushToken;
      _tokenIsNew = false;
      try {
        final prefs = _prefs ??= await SharedPreferences.getInstance();
        await prefs.setString(kGoPushTokenKey, reg.goPushToken);
      } catch (_) {}
      print(
        '[PushDeviceRegistrar] Firestore write via host succeeded: '
        'doc=push_devices/${reg.goPushToken} isNew=${reg.isNewToken} synced=${reg.synced}',
      );
      return reg;
    } catch (e) {
      _cachedFcmToken = fcmToken;
      final token = await _loadOrCreateLocalGoToken();
      final isNew = _tokenIsNew;
      _tokenIsNew = false;
      print(
        '[PushDeviceRegistrar] Host bridge unavailable ($e) — '
        'local SharedPreferences fallback: doc=push_devices/$token '
        'fcmToken=$fcmToken permissionGranted=$permissionGranted isNew=$isNew',
      );
      return PushDeviceRegistration(
        goPushToken: token,
        isNewToken: isNew,
        synced: false,
      );
    }
  }

  Future<PushDeviceRegistration?> resync() async {
    try {
      final dynamic raw = await DartGoHost.resyncPushDevice();
      if (raw == null) return null;
      final reg = _unwrapRegistration(raw);
      _cachedGoPushToken = reg.goPushToken;
      return reg;
    } catch (_) {
      final token = await _readPrefsGoToken();
      if (token == null || _cachedFcmToken == null) return null;
      return PushDeviceRegistration(
        goPushToken: token,
        isNewToken: false,
        synced: false,
      );
    }
  }

  Future<String> queuePushCommand({
    required String goPushToken,
    required String title,
    required String body,
  }) async {
    final token = goPushToken.trim();
    if (!isValidGoPushToken(token)) {
      throw ArgumentError('Not a Go push token: $token');
    }
    try {
      return await DartGoHost.queuePushCommand(
        goPushToken: token,
        title: title,
        body: body,
      );
    } catch (_) {
      _mockCommandCounter++;
      return 'mock_cmd_$_mockCommandCounter';
    }
  }

  static void resetMockForTesting([String? initialToken]) {
    _cachedGoPushToken = initialToken;
    _cachedFcmToken = null;
    _cachedPermissionGranted = null;
    _tokenIsNew = initialToken == null;
    _prefs = null;
    _mockCommandCounter = 0;
  }
}
