import 'dart:async';

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_firebase/dartnative_firebase.dart';
import 'package:dartnative_permissions/dartnative_permissions.dart';
import 'package:dngo_api/host_api.dart';

import '../theme/host_ui_theme.dart';
import 'push_device_registration.dart';

/// Settings row in General that navigates to [PushNotificationSettingsPage].
class PushNotificationSettingsEntry extends StatelessWidget {
  final HostUiThemeData theme;

  const PushNotificationSettingsEntry({super.key, required this.theme});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        Navigator.of(context).push(
          PageRoute(
            builder: (_) => PushNotificationSettingsPage(theme: theme),
          ),
        );
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 58),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Push Notification',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: theme.foreground,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                CupertinoIcons.chevron_right,
                size: 17,
                color: theme.mutedForeground,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Full-screen Push Notification settings page matching the Keep Awake and
/// Shake to Show DevTools settings pages.
///
/// Immediately displays the last known permission state while refreshing OS
/// permission in the background, updates immediately when returning from system
/// Settings (and triggers the token/Firestore registration hook), disables the
/// switch once enabled, and persists the `dgo_…` token in SharedPreferences.
class PushNotificationSettingsPage extends StatefulWidget {
  final HostUiThemeData theme;

  const PushNotificationSettingsPage({super.key, required this.theme});

  @override
  State<PushNotificationSettingsPage> createState() =>
      _PushNotificationSettingsPageState();
}

class _PushNotificationSettingsPageState
    extends State<PushNotificationSettingsPage>
    with WidgetsBindingObserver {
  /// Fallback mock FCM token used when OS notification permission is granted
  /// (or when testing Firestore on Copy Push Token) and APNs is not yet
  /// configured on iOS.
  static const String _kMockFcmToken = 'mock_fcm_token_apns_pending';

  // Keep the last known state across page visits so reopening the screen
  // renders immediately without flashing or waiting on async checks.
  static PermissionStatus _lastKnownStatus = PermissionStatus.denied;
  static bool _lastKnownEnabled = false;
  static String? _lastKnownGoToken;

  late final PushDeviceRegistrar _registrar;
  late PermissionStatus _permissionStatus;
  late bool _enabled;
  bool _requesting = false;
  String? _statusMessage;
  String? _goToken;
  final List<String> _logs = [];
  StreamSubscription<String>? _tokenRefreshSub;

  bool get _isPermissionGranted =>
      _permissionStatus == PermissionStatus.granted ||
      _permissionStatus == PermissionStatus.provisional;

  bool get _isPermissionDenied =>
      _permissionStatus == PermissionStatus.permanentlyDenied ||
      _permissionStatus == PermissionStatus.restricted;

  void _log(String message) {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    final line = '[$hh:$mm:$ss] $message';
    print('[PushNotification] $message');
    if (mounted) {
      setState(() {
        _logs.insert(0, line);
        if (_logs.length > 30) {
          _logs.removeRange(30, _logs.length);
        }
      });
    } else {
      _logs.insert(0, line);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    DartGoHost.trackScreenView('settings_push_notification');
    _registrar = PushDeviceRegistrar(appVersion: DartGoHost.runtimeVersion);
    // Start immediately with the last known value while refreshing async.
    _permissionStatus = _lastKnownStatus;
    _enabled = _lastKnownEnabled;
    _goToken = _lastKnownGoToken;

    _loadPersistedCache();
    _refreshPermissionStatus();

    _tokenRefreshSub = FirebaseMessaging.onTokenRefresh.listen((token) async {
      if (!mounted) return;
      _log('FCM token refreshed (${token.length} chars)');
      if (_enabled) {
        await _register(token, permissionGranted: true, silent: true);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tokenRefreshSub?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _log('App resumed from settings — checking permission');
      _refreshPermissionStatus(fromResume: true);
    }
  }

  /// Hydrates cached token + last permission value from SharedPreferences
  /// immediately on first open after cold launch.
  Future<void> _loadPersistedCache() async {
    try {
      final savedToken = await PushDeviceRegistrar.loadGoPushToken();
      final savedGranted = await PushDeviceRegistrar.loadPermissionGranted();
      if (!mounted) return;
      setState(() {
        if (savedToken != null && savedToken.isNotEmpty) {
          _goToken = savedToken;
          _lastKnownGoToken = savedToken;
        }
        if (savedGranted == true && !_enabled) {
          _enabled = true;
          _lastKnownEnabled = true;
          _permissionStatus = PermissionStatus.granted;
          _lastKnownStatus = PermissionStatus.granted;
        }
      });
    } catch (_) {}
  }

  /// Fast OS permission check — updates the UI immediately without waiting on
  /// FCM token network calls, then triggers the registration hook in the
  /// background when permission is granted.
  Future<void> _refreshPermissionStatus({bool fromResume = false}) async {
    final wasGranted = _enabled;
    PermissionStatus status = _permissionStatus;
    try {
      status = await Permission.notification.status;
    } catch (e) {
      _log('Permission.notification.status error: $e');
      return;
    }

    final granted =
        status == PermissionStatus.granted ||
        status == PermissionStatus.provisional;

    _lastKnownStatus = status;
    _lastKnownEnabled = granted;

    if (!mounted) return;
    setState(() {
      _permissionStatus = status;
      _enabled = granted;
      if (fromResume && granted && !wasGranted) {
        _statusMessage = 'Push notifications enabled';
      }
    });
    _log('OS permission status: $status (enabled=$granted)');

    if (granted) {
      // Never block UI rendering on FCM/Firestore — run hook asynchronously.
      unawaited(_syncRegistrationInBackground(silent: !(fromResume && !wasGranted)));
    }
  }

  Future<void> _syncRegistrationInBackground({bool silent = true}) async {
    final liveToken = await _tryGetFcmToken();
    final tokenToUse = (liveToken != null && liveToken.isNotEmpty)
        ? liveToken
        : _kMockFcmToken;
    await _register(tokenToUse, permissionGranted: true, silent: silent);
  }

  Future<PushDeviceRegistration?> _register(
    String fcmToken, {
    required bool permissionGranted,
    bool silent = false,
  }) async {
    final isMock = fcmToken == _kMockFcmToken;
    _log(
      'Writing push_devices to Firestore '
      '(fcm=${isMock ? "mock_apns_pending" : "live"}, granted=$permissionGranted)…',
    );
    try {
      final registration = await _registrar.register(
        fcmToken: fcmToken,
        permissionGranted: permissionGranted,
      );
      _lastKnownGoToken = registration.goPushToken;
      _log(
        'Firestore write result: doc=push_devices/${registration.goPushToken} '
        '(isNew=${registration.isNewToken}, synced=${registration.synced})',
      );
      if (!mounted) return registration;
      setState(() {
        _goToken = registration.goPushToken;
        if (!silent) {
          if (registration.synced) {
            _statusMessage = isMock
                ? 'Registered in Firestore (mock FCM token)'
                : 'Push notifications enabled';
          } else {
            _statusMessage = 'Saved locally (rebuild app for live Firestore)';
          }
        }
      });
      return registration;
    } catch (e) {
      _log('Firestore registration failed: $e');
      if (!mounted || silent) return null;
      setState(() => _statusMessage = 'Registration failed: $e');
      return null;
    }
  }

  Future<void> _showEnableInSettingsDialog() async {
    if (!mounted) return;
    _log('Showing Open Settings dialog (permission denied)');
    final choice = await showAlert(
      context: context,
      title: 'Enable Push Notification',
      message:
          'Notifications are currently disabled for DartNative Go. Please enable them in your device notification settings.',
      actions: const ['Cancel', 'Open Settings'],
    );
    if (choice == 1) {
      _log('Opening platform notification settings');
      openAppSettings();
    } else {
      _log('User cancelled Open Settings dialog');
    }
  }

  Future<void> _onToggleEnabled(bool value) async {
    // Once enabled, push notifications cannot be turned off in-app.
    if (!value || _enabled || _requesting) return;

    _log('Switch toggled ON — checking OS status');
    PermissionStatus currentStatus = _permissionStatus;
    try {
      currentStatus = await Permission.notification.status;
    } catch (_) {}

    if (currentStatus == PermissionStatus.permanentlyDenied ||
        currentStatus == PermissionStatus.restricted) {
      _lastKnownStatus = currentStatus;
      _lastKnownEnabled = false;
      _log('Permission is $currentStatus');
      if (!mounted) return;
      setState(() {
        _permissionStatus = currentStatus;
        _enabled = false;
        _statusMessage = 'Permission denied — enable in device settings';
      });
      await _showEnableInSettingsDialog();
      return;
    }

    if (currentStatus == PermissionStatus.granted ||
        currentStatus == PermissionStatus.provisional) {
      _lastKnownStatus = currentStatus;
      _lastKnownEnabled = true;
      _log('Permission already $currentStatus');
      if (!mounted) return;
      setState(() {
        _permissionStatus = currentStatus;
        _enabled = true;
      });
      unawaited(_syncRegistrationInBackground(silent: false));
      return;
    }

    // Not yet granted: request permission now.
    _log('Requesting FirebaseMessaging permission…');
    setState(() {
      _requesting = true;
      _statusMessage = null;
    });
    try {
      final granted = await FirebaseMessaging.requestPermission();
      _log('FirebaseMessaging.requestPermission() => $granted');
      PermissionStatus nextStatus = granted
          ? PermissionStatus.granted
          : PermissionStatus.permanentlyDenied;
      try {
        nextStatus = await Permission.notification.status;
      } catch (_) {}

      _lastKnownStatus = nextStatus;
      _lastKnownEnabled = granted;

      if (!mounted) return;
      setState(() {
        _permissionStatus = nextStatus;
        _enabled = granted;
        _requesting = false;
        if (!granted) {
          _statusMessage = 'Permission denied — enable in device settings';
        }
      });

      if (granted) {
        unawaited(_syncRegistrationInBackground(silent: false));
      } else {
        await _showEnableInSettingsDialog();
      }
    } catch (e) {
      _log('requestPermission error: $e');
      if (!mounted) return;
      setState(() {
        _enabled = false;
        _requesting = false;
        _statusMessage = 'Error: $e';
      });
    }
  }

  Future<void> _copyGoPushToken() async {
    _log('Copy Push Token tapped — writing to Firestore');
    final liveToken = await _tryGetFcmToken();
    final fcmToWrite = (liveToken != null && liveToken.isNotEmpty)
        ? liveToken
        : _kMockFcmToken;
    final registration = await _register(
      fcmToWrite,
      permissionGranted: _isPermissionGranted || _enabled,
      silent: true,
    );

    var token = registration?.goPushToken ?? _goToken;
    if (token == null || token.isEmpty) {
      try {
        token = await PushDeviceRegistrar.loadGoPushToken();
      } catch (_) {}
    }
    if (token == null || token.isEmpty) {
      _log('No Go push token available to copy');
      if (!mounted) return;
      setState(() => _statusMessage = 'No push token available');
      return;
    }

    await Clipboard.setData(ClipboardData(text: token));
    _lastKnownGoToken = token;
    _log('Copied Go push token to clipboard: $token');
    DartGoHost.trackEvent(
      'push_token_copied',
      properties: <String, dynamic>{
        'firestore_synced': registration?.synced ?? false,
      },
    );
    if (!mounted) return;
    setState(() {
      _goToken = token;
      _statusMessage = (registration?.synced ?? false)
          ? 'Push token copied & synced to Firestore'
          : 'Push token copied (saved locally)';
    });
  }

  Future<void> _testFirebase() async {
    _log('=== Firebase diagnostic test started ===');
    // 1. Firebase Core
    try {
      await Firebase.initializeApp();
      _log('Firebase Core: initialized OK');
    } catch (e) {
      _log('Firebase Core: $e');
    }

    // 2. Firebase Crashlytics (non-fatal test event — dartnative_firebase ships
    // Core + Crashlytics + Messaging; Analytics is not in dartnative_firebase).
    try {
      final enabled =
          FirebaseCrashlytics.instance.isCrashlyticsCollectionEnabled;
      await FirebaseCrashlytics.instance.log(
        'dngo_ui push screen Firebase diagnostic test',
      );
      await FirebaseCrashlytics.instance.recordError(
        'dngo_firebase_test_event',
        StackTrace.current,
        reason: 'Manual Firebase test from Push Notification screen',
        fatal: false,
      );
      _log(
        'Firebase Crashlytics: test event recorded (collectionEnabled=$enabled)',
      );
    } catch (e) {
      _log('Firebase Crashlytics error: $e');
    }

    // 3. Firestore write test via host bridge
    final liveToken = await _tryGetFcmToken();
    final fcmToWrite = (liveToken != null && liveToken.isNotEmpty)
        ? liveToken
        : _kMockFcmToken;
    final reg = await _register(
      fcmToWrite,
      permissionGranted: _isPermissionGranted || _enabled,
      silent: false,
    );
    _log(
      '=== Firebase test finished (firestoreSynced=${reg?.synced ?? false}) ===',
    );
  }

  /// Temporary test helper — records and flushes a fatal crash to Telling,
  /// then triggers a native fatal crash via Crashlytics so fatal crash
  /// reporting can be verified in both Telling and Firebase Console.
  Future<void> _testFatalCrash() async {
    _log('Sending fatal test crash to Telling & FirebaseCrashlytics...');
    try {
      await DartGoHost.recordTestFatalCrash(
        reason: 'Manual fatal crash test from Push Notification screen',
      );
      await FirebaseCrashlytics.instance.log(
        'Manual fatal crash test from Push Notification screen',
      );
      FirebaseCrashlytics.instance.crash();
    } catch (e) {
      _log('Fatal test crash failed: $e');
    }
  }

  Future<String?> _tryGetFcmToken() async {
    try {
      final token = await FirebaseMessaging.getToken().timeout(
        const Duration(seconds: 2),
        onTimeout: () => null,
      );
      if (token != null && token.isNotEmpty) {
        _log('Fetched live FCM token (${token.length} chars)');
      } else {
        _log('No live FCM token (APNs not configured) — using mock token');
      }
      return token;
    } catch (e) {
      _log('FirebaseMessaging.getToken() failed ($e) — using mock token');
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;

    return Scaffold(
      backgroundColor: theme.background,
      appBar: AppBar(
        title: Text(
          'Push Notification',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: theme.foreground,
          ),
        ),
        backgroundColor: theme.background,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Text(
                'PUSH NOTIFICATION',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                  color: theme.mutedForeground,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Container(
              decoration: BoxDecoration(
                color: theme.secondary,
                borderRadius: BorderRadius.circular(18),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 58),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Push Notification',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: theme.foreground,
                          ),
                        ),
                      ),
                      Switch(
                        value: _enabled,
                        onChanged: _enabled ? null : _onToggleEnabled,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _isPermissionDenied
                        ? 'Push Notification permission is denied. Toggle on to open device settings and enable notifications.'
                        : (_isPermissionGranted || _enabled
                              ? 'Push notifications are enabled. To turn them off, update your device notification settings.'
                              : 'Toggle on above to request Push Notification permission for DartNative Go.'),
                    style: TextStyle(
                      fontSize: 13,
                      color: theme.mutedForeground,
                    ),
                  ),
                  if (_statusMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _statusMessage!,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: theme.foreground,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: Button(
                title: 'Copy Push Token',
                variant: ButtonVariant.prominentGlass,
                padding: const EdgeInsets.symmetric(vertical: 12),
                onPressed: _copyGoPushToken,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: Button(
                title: 'Test Firebase & Firestore',
                variant: ButtonVariant.glass,
                padding: const EdgeInsets.symmetric(vertical: 12),
                onPressed: _testFirebase,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: Button(
                title: 'Test Fatal Crash',
                variant: ButtonVariant.glass,
                padding: const EdgeInsets.symmetric(vertical: 12),
                onPressed: _testFatalCrash,
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: Button(
                title: 'Send Push Notification (Coming soon)',
                variant: ButtonVariant.glass,
                padding: const EdgeInsets.symmetric(vertical: 12),
                onPressed: null,
              ),
            ),
            if (_logs.isNotEmpty) ...[
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.only(left: 4),
                child: Text(
                  'LOGS',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.6,
                    color: theme.mutedForeground,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: theme.secondary,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < _logs.length; i++) ...[
                      if (i > 0) const SizedBox(height: 6),
                      Text(
                        _logs[i],
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.mutedForeground,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
