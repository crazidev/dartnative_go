import 'dart:convert';
import 'dart:math';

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
/// methods, each call transparently falls back to in-memory mock data so the UI
/// stays interactive without requiring a native rebuild.
class PushDeviceRegistrar {
  final String appVersion;

  static final RegExp _goPushTokenPattern =
      RegExp(r'^dgo_[A-Za-z0-9_-]{43}$');

  // Standalone / older-shell mock state.
  static String? _mockGoPushToken;
  static String? _mockFcmToken;
  static bool? _mockPermissionGranted;
  static bool _mockTokenIsNew = true;
  static int _mockCommandCounter = 0;

  PushDeviceRegistrar({this.appVersion = ''});

  static String generateGoPushToken([Random? random]) {
    final rng = random ?? Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    return 'dgo_${base64Url.encode(bytes).replaceAll('=', '')}';
  }

  static bool isValidGoPushToken(String? token) =>
      token != null && _goPushTokenPattern.hasMatch(token);

  static String _ensureMockGoToken() {
    final existing = _mockGoPushToken;
    if (existing != null) return existing;
    final token = generateGoPushToken();
    _mockGoPushToken = token;
    _mockTokenIsNew = true;
    return token;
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
      return await DartGoHost.loadGoPushToken();
    } catch (_) {
      return _mockGoPushToken ?? _ensureMockGoToken();
    }
  }

  static Future<bool?> loadPermissionGranted() async {
    try {
      return await DartGoHost.loadPushPermissionGranted();
    } catch (_) {
      return _mockPermissionGranted ?? true;
    }
  }

  Future<PushDeviceRegistration> register({
    required String fcmToken,
    required bool permissionGranted,
  }) async {
    print(
      '[PushDeviceRegistrar] register() called '
      '(permissionGranted=$permissionGranted, fcmToken=${fcmToken.length} chars)',
    );
    try {
      final dynamic raw = await DartGoHost.registerPushDevice(
        fcmToken: fcmToken,
        permissionGranted: permissionGranted,
      );
      final reg = _unwrapRegistration(raw);
      print(
        '[PushDeviceRegistrar] Firestore write via host succeeded: '
        'doc=push_devices/${reg.goPushToken} isNew=${reg.isNewToken} synced=${reg.synced}',
      );
      return reg;
    } catch (e) {
      _mockFcmToken = fcmToken;
      _mockPermissionGranted = permissionGranted;
      final token = _ensureMockGoToken();
      final isNew = _mockTokenIsNew;
      _mockTokenIsNew = false;
      print(
        '[PushDeviceRegistrar] Host bridge unavailable ($e) — '
        'mock Firestore write: doc=push_devices/$token '
        'fcmToken=$fcmToken permissionGranted=$permissionGranted isNew=$isNew',
      );
      return PushDeviceRegistration(
        goPushToken: token,
        isNewToken: isNew,
        synced: true,
      );
    }
  }

  Future<PushDeviceRegistration?> resync() async {
    try {
      final dynamic raw = await DartGoHost.resyncPushDevice();
      if (raw == null) return null;
      return _unwrapRegistration(raw);
    } catch (_) {
      final token = _mockGoPushToken;
      if (token == null || _mockFcmToken == null) return null;
      return PushDeviceRegistration(
        goPushToken: token,
        isNewToken: false,
        synced: true,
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
    _mockGoPushToken = initialToken;
    _mockFcmToken = null;
    _mockPermissionGranted = null;
    _mockTokenIsNew = initialToken == null;
    _mockCommandCounter = 0;
  }
}
