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
/// Checks OS notification permission on entry (and when returning from system
/// Settings), requests permission when the user toggles the switch on (the
/// switch is disabled once enabled since permission can only be revoked in
/// system Settings), prompts to open platform notification settings when
/// permission has been denied, and provides Liquid Glass buttons to copy the
/// device's Go push token (`dgo_…`) — also exercising Firestore registration
/// with a mock FCM token when APNs is not yet configured — and send a push
/// notification (coming soon), while keeping live logs.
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

  late final PushDeviceRegistrar _registrar;
  PermissionStatus _permissionStatus = PermissionStatus.denied;
  bool _enabled = false;
  bool _checkingPermission = true;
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
    _registrar = PushDeviceRegistrar(appVersion: DartGoHost.runtimeVersion);
    _checkPermissionOnEnter();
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
      _log('App resumed — re-checking push permission');
      _checkPermissionOnEnter();
    }
  }

  Future<void> _checkPermissionOnEnter() async {
    _log('Checking push notification permission…');
    PermissionStatus status = PermissionStatus.denied;
    String? savedGoToken;
    String? liveToken;

    try {
      savedGoToken = await PushDeviceRegistrar.loadGoPushToken();
      if (savedGoToken != null) {
        _log('Loaded Go push token: $savedGoToken');
      }
    } catch (e) {
      _log('loadGoPushToken error: $e');
    }

    try {
      status = await Permission.notification.status;
      _log('OS permission status: $status');
    } catch (e) {
      _log('Permission.notification.status unavailable ($e), checking cache');
      try {
        final saved = await PushDeviceRegistrar.loadPermissionGranted();
        if (saved == true) status = PermissionStatus.granted;
      } catch (_) {}
    }

    final granted =
        status == PermissionStatus.granted ||
        status == PermissionStatus.provisional;

    if (granted) {
      liveToken = await _tryGetFcmToken();
    }

    if (!mounted) return;
    setState(() {
      _permissionStatus = status;
      _goToken = savedGoToken ?? _goToken;
      _enabled = granted;
      _checkingPermission = false;
    });

    if (granted) {
      final tokenToUse = (liveToken != null && liveToken.isNotEmpty)
          ? liveToken
          : _kMockFcmToken;
      await _register(tokenToUse, permissionGranted: true, silent: true);
    }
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
      _log(
        'Firestore write complete: doc=push_devices/${registration.goPushToken} '
        '(isNew=${registration.isNewToken}, synced=${registration.synced})',
      );
      if (!mounted) return registration;
      setState(() {
        _goToken = registration.goPushToken;
        if (!silent) {
          if (registration.synced) {
            _statusMessage = isMock
                ? 'Added to Firestore (mock FCM token)'
                : 'Push notifications enabled';
          } else {
            _statusMessage = 'Saved on device — will sync when online';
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
    // Once enabled, push notifications cannot be muted in-app — only revoked
    // from system Settings.
    if (!value || _enabled || _requesting) return;

    _log('Switch toggled ON — checking OS status');
    PermissionStatus currentStatus = _permissionStatus;
    try {
      currentStatus = await Permission.notification.status;
    } catch (_) {}

    if (currentStatus == PermissionStatus.permanentlyDenied ||
        currentStatus == PermissionStatus.restricted) {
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
      _log('Permission already $currentStatus');
      if (!mounted) return;
      setState(() {
        _permissionStatus = currentStatus;
        _enabled = true;
      });
      final token = await _tryGetFcmToken();
      await _register(
        (token != null && token.isNotEmpty) ? token : _kMockFcmToken,
        permissionGranted: true,
      );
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
      final token = granted ? await _tryGetFcmToken() : null;
      PermissionStatus nextStatus = granted
          ? PermissionStatus.granted
          : PermissionStatus.permanentlyDenied;
      try {
        nextStatus = await Permission.notification.status;
      } catch (_) {}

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
        await _register(
          (token != null && token.isNotEmpty) ? token : _kMockFcmToken,
          permissionGranted: true,
        );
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
    _log('Copy Push Token tapped — running Firestore registration test');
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
    _log('Copied Go push token to clipboard: $token');
    if (!mounted) return;
    setState(() {
      _goToken = token;
      _statusMessage = registration != null
          ? 'Push token copied & written to Firestore'
          : 'Push token copied';
    });
  }

  Future<String?> _tryGetFcmToken() async {
    try {
      final token = await FirebaseMessaging.getToken().timeout(
        const Duration(seconds: 3),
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
                    _checkingPermission
                        ? 'Checking push notification permission…'
                        : (_isPermissionDenied
                              ? 'Push Notification permission is denied. Toggle on to open device settings and enable notifications.'
                              : (_isPermissionGranted
                                    ? 'Push notifications are enabled. To turn them off, update your device notification settings.'
                                    : 'Toggle on above to request Push Notification permission for DartNative Go.')),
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
