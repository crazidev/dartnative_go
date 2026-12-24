import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dartnative_shared_preferences/dartnative_shared_preferences.dart';
import 'package:firestore_kit/firestore_kit.dart';

/// Registers this device for push so pushes can be addressed without
/// knowing — or exposing — the raw FCM registration token.
///
/// Flow: once notification permission is granted and FCM returns a token,
/// [register] uploads one document to the `push_devices` collection:
///
///     push_devices/<goPushToken>            (doc id IS the Go token)
///       fcmToken:        <FCM registration token>
///       goPushToken:     <same token, for queries/rules>
///       platform / operatingSystem / osVersion / locale / hostname
///       appVersion:      host app version
///       permissionGranted: true
///       createdAt / updatedAt / lastSeenAt: server timestamps
///
/// The Go push token is a random 256-bit bearer secret generated on this
/// device and persisted locally (SharedPreferences, memory fallback), so
/// re-registering updates the same document instead of minting a new one
/// every launch. Senders (the send-push page, or the HTTP API in
/// `functions/`) address a device by this token; only server code with
/// the Admin SDK ever reads `fcmToken` back out of Firestore (see
/// `firestore.rules`).
class PushDeviceRegistration {
  /// The device's Go push token (`dgo_…`), also the Firestore doc id.
  final String goPushToken;

  /// Whether this registration minted the token (first time on device).
  final bool isNewToken;

  /// Whether Firestore acknowledged the write. False means the write is
  /// queued locally (offline): with disk persistence enabled in main()
  /// it replays automatically when the network returns, and [PushDeviceRegistrar.resync]
  /// re-uploads on the next launch regardless. Senders cannot resolve
  /// the Go token until the write lands.
  final bool synced;

  const PushDeviceRegistration({
    required this.goPushToken,
    required this.isNewToken,
    required this.synced,
  });
}

class PushDeviceRegistrar {
  /// Host app version stamped on every registration (e.g. `1.0.0+1`).
  final String appVersion;

  final FirebaseFirestore _firestore;

  /// How long [register] waits for Firestore to acknowledge the write
  /// before reporting it as queued-but-unsynced instead of failing.
  final Duration syncTimeout;

  static const String kGoPushTokenKey = 'dartnative_go_go_push_token';
  static const String kFcmTokenKey = 'dartnative_go_fcm_token';
  static const String kPermissionGrantedKey =
      'dartnative_go_push_permission_granted';
  static const String kPushDevicesCollection = 'push_devices';
  static const String kPushCommandsCollection = 'push_commands';

  static final RegExp _goPushTokenPattern =
      RegExp(r'^dgo_[A-Za-z0-9_-]{43}$');

  static SharedPreferences? _prefs;
  static String? _memoryGoPushToken;
  static String? _memoryFcmToken;
  static bool? _memoryPermissionGranted;
  static bool _memoryTokenIsNew = true;

  PushDeviceRegistrar({
    this.appVersion = '',
    FirebaseFirestore? firestore,
    this.syncTimeout = const Duration(seconds: 10),
  }) : _firestore = firestore ?? FirebaseFirestore.instance;

  /// Mints a new Go push token: `dgo_` + base64url(32 secure random
  /// bytes, unpadded) = 256 bits of entropy.
  static String generateGoPushToken([Random? random]) {
    final rng = random ?? Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    return 'dgo_${base64Url.encode(bytes).replaceAll('=', '')}';
  }

  static bool isValidGoPushToken(String? token) =>
      token != null && _goPushTokenPattern.hasMatch(token);

  /// The persisted Go push token, or null before the first registration.
  /// Never mints one: a token only exists once a device registers.
  static Future<String?> loadGoPushToken() async {
    final cached = _memoryGoPushToken;
    if (cached != null) return cached;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final saved = prefs.getString(kGoPushTokenKey);
      if (isValidGoPushToken(saved)) {
        _memoryGoPushToken = saved;
        _memoryTokenIsNew = false;
        return saved;
      }
    } catch (_) {
      // Storage unavailable (e.g. headless tests): fall through to null;
      // the in-memory token minted by register() still works this run.
    }
    return _memoryGoPushToken;
  }

  /// The last FCM token seen on this device, or null. Persisted at
  /// registration time so a later launch can re-upload ([resync]) even
  /// when the original Firestore write never reached the server (e.g.
  /// the app was killed while offline with only an in-memory queue).
  static Future<String?> loadFcmToken() async {
    final cached = _memoryFcmToken;
    if (cached != null) return cached;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final saved = prefs.getString(kFcmTokenKey);
      if (saved != null && saved.isNotEmpty) {
        _memoryFcmToken = saved;
        return saved;
      }
    } catch (_) {}
    return _memoryFcmToken;
  }

  static Future<bool?> loadPermissionGranted() async {
    final cached = _memoryPermissionGranted;
    if (cached != null) return cached;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      final saved = prefs.getBool(kPermissionGrantedKey);
      if (saved != null) {
        _memoryPermissionGranted = saved;
        return saved;
      }
    } catch (_) {}
    return _memoryPermissionGranted;
  }

  static Future<void> _persistFcmToken(
    String fcmToken,
    bool permissionGranted,
  ) async {
    _memoryFcmToken = fcmToken;
    _memoryPermissionGranted = permissionGranted;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      await prefs.setString(kFcmTokenKey, fcmToken);
      await prefs.setBool(kPermissionGrantedKey, permissionGranted);
    } catch (_) {}
  }

  /// Re-uploads the last seen FCM token under the existing Go push
  /// token. Returns null when nothing was ever registered on this
  /// device. Safe to call on every launch/page open: it is an idempotent
  /// merge that also refreshes `lastSeenAt`, and it heals registrations
  /// whose original write was lost to connectivity or process death.
  Future<PushDeviceRegistration?> resync() async {
    final fcmToken = await loadFcmToken();
    if (fcmToken == null || fcmToken.isEmpty) return null;
    if (await loadGoPushToken() == null) return null;
    return register(
      fcmToken: fcmToken,
      permissionGranted: await loadPermissionGranted() ?? false,
    );
  }

  Future<String> _loadOrCreateGoPushToken() async {
    final existing = await loadGoPushToken();
    if (existing != null) return existing;
    final token = generateGoPushToken();
    _memoryGoPushToken = token;
    _memoryTokenIsNew = true;
    try {
      final prefs = _prefs ??= await SharedPreferences.getInstance();
      await prefs.setString(kGoPushTokenKey, token);
    } catch (_) {}
    return token;
  }

  /// Device facts uploaded with every registration. Deliberately limited
  /// to what dart:io exposes portably — no model/UDID probes.
  Map<String, dynamic> deviceDetails() => {
    'platform': Platform.isIOS
        ? 'ios'
        : Platform.isAndroid
        ? 'android'
        : Platform.operatingSystem,
    'operatingSystem': Platform.operatingSystem,
    'osVersion': Platform.operatingSystemVersion,
    'locale': Platform.localeName,
    'hostname': Platform.localHostname,
    'appVersion': appVersion,
  };

  /// Uploads [fcmToken] under this device's Go push token, creating the
  /// document on first registration and merging updates afterwards
  /// (`createdAt` is only written once, when the token is minted).
  Future<PushDeviceRegistration> register({
    required String fcmToken,
    required bool permissionGranted,
  }) async {
    // Persist locally first: whatever happens to the network call below,
    // the next launch can resync() this exact token under the same Go
    // push token instead of orphaning it.
    await _persistFcmToken(fcmToken, permissionGranted);
    final goPushToken = await _loadOrCreateGoPushToken();
    final isNew = _memoryTokenIsNew;
    final now = FieldValue.serverTimestamp();
    final data = <String, dynamic>{
      ...deviceDetails(),
      'fcmToken': fcmToken,
      'goPushToken': goPushToken,
      'permissionGranted': permissionGranted,
      'updatedAt': now,
      'lastSeenAt': now,
      if (isNew) 'createdAt': now,
    };
    await _firestore
        .collection(kPushDevicesCollection)
        .doc(goPushToken)
        .set(data, SetOptions(merge: true));
    _memoryTokenIsNew = false;
    // set() completing only means the write landed locally (queued when
    // offline). Wait briefly for the server ack so callers can tell
    // "registered" apart from "saved, will sync when online"; a timeout
    // is not a failure — the queued write replays on reconnect (durably,
    // when disk persistence is enabled) and resync() covers process death.
    var synced = true;
    try {
      await _firestore.waitForPendingWrites(timeout: syncTimeout);
    } on FirebaseFirestoreException catch (e) {
      if (e.code != 'deadline-exceeded') rethrow;
      synced = false;
    }
    return PushDeviceRegistration(
      goPushToken: goPushToken,
      isNewToken: isNew,
      synced: synced,
    );
  }

  /// Queues one push for the device addressed by [goPushToken] by writing
  /// a `push_commands` document. Delivery happens server-side: the
  /// `onPushCommandCreated` Cloud Function (see `functions/`) resolves
  /// the Go token to its FCM token and sends. Returns the command id.
  Future<String> queuePushCommand({
    required String goPushToken,
    required String title,
    required String body,
  }) async {
    final token = goPushToken.trim();
    if (!isValidGoPushToken(token)) {
      throw ArgumentError('Not a Go push token: $token');
    }
    final ref = _firestore.collection(kPushCommandsCollection).doc();
    await ref.set({
      'goPushToken': token,
      'title': title.trim(),
      'body': body.trim(),
      'status': 'pending',
      'createdAt': FieldValue.serverTimestamp(),
    });
    return ref.id;
  }

  /// Reset in-memory cache and prefs (for test isolation).
  static void resetForTesting([String? initialToken]) {
    _memoryGoPushToken = initialToken;
    _memoryFcmToken = null;
    _memoryPermissionGranted = null;
    _memoryTokenIsNew = initialToken == null;
    _prefs = null;
  }
}
