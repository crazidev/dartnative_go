import 'dart:async';
import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_firebase/dartnative_firebase.dart';
import 'package:dngo_api/host_api.dart';
import 'package:native_bottomsheet/native_bottomsheet.dart';

import '../theme/host_ui_theme.dart';
import 'push_device_registration.dart';

/// Settings row that opens [PushNotificationSheet] in a native bottom
/// sheet (via `showBottomSheet` from native_bottomsheet, the same
/// presentation the DevTools sheet uses).
class PushNotificationSettingsEntry extends StatefulWidget {
  final HostUiThemeData theme;

  const PushNotificationSettingsEntry({super.key, required this.theme});

  @override
  State<PushNotificationSettingsEntry> createState() =>
      _PushNotificationSettingsEntryState();
}

class _PushNotificationSettingsEntryState
    extends State<PushNotificationSettingsEntry> {
  DNSheetController? _sheet;

  @override
  void dispose() {
    _sheet?.dismiss();
    super.dispose();
  }

  void _openSheet() {
    if (_sheet != null) return;
    _sheet = showBottomSheet(
      context,
      detents: const [DNSheetDetent.medium, DNSheetDetent.large],
      initialDetent: DNSheetDetent.medium,
      showGrabber: true,
      cornerRadius: 30,
      builder: (ctx, controller) =>
          PushNotificationSheet(controller: controller, theme: widget.theme),
      onDismissed: () => _sheet = null,
    );
  }

  bool _granted = false;

  @override
  void initState() {
    super.initState();
    PushDeviceRegistrar.loadPermissionGranted().then((v) {
      if (mounted) setState(() => _granted = v == true);
    });
  }

  Future<void> _onToggle(bool on) async {
    if (!on) return; // Permission can only be revoked from system settings.
    final granted = await FirebaseMessaging.requestPermission();
    if (mounted) setState(() => _granted = granted == true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _granted ? _openSheet : null,
      child: Row(
        children: [
          Text(
            'Push notifications',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w500,
              color: theme.foreground,
            ),
          ),
          const Spacer(),
          Switch(value: _granted, onChanged: _onToggle),
          if (_granted)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Icon(
                CupertinoIcons.chevron_right,
                size: 18,
                color: theme.mutedForeground,
              ),
            ),
        ],
      ),
    );
  }
}

/// Push-notification content presented in a native bottom sheet.
///
/// Shows the live permission status with a prominent request button,
/// this device's Go/FCM tokens (with copy actions; registration in
/// Firestore happens automatically once permission is granted), and a
/// send-test-push form that queues a `push_commands` document for the
/// sender in `functions/` — the same fields its HTTP API accepts.
class PushNotificationSheet extends StatefulWidget {
  final DNSheetController controller;
  final HostUiThemeData theme;

  const PushNotificationSheet({
    super.key,
    required this.controller,
    required this.theme,
  });

  @override
  State<PushNotificationSheet> createState() => _PushNotificationSheetState();
}

class _PushNotificationSheetState extends State<PushNotificationSheet> {
  late final PushDeviceRegistrar _registrar;
  final TextEditingController _targetTokenController = TextEditingController();
  final TextEditingController _titleController = TextEditingController(
    text: 'Test push',
  );
  final TextEditingController _bodyController = TextEditingController(
    text: 'Hello from DartNative Go',
  );

  String _status = 'Not requested';
  String? _token;
  String? _goToken;
  bool? _permissionGranted;
  StreamSubscription<String>? _tokenRefreshSub;

  @override
  void initState() {
    super.initState();
    _registrar = PushDeviceRegistrar(appVersion: DartGoHost.runtimeVersion);
    _loadGoToken();
    // FCM tokens rotate; keep the Firestore copy (and the locally
    // persisted one) current instead of only updating on button taps.
    _tokenRefreshSub = FirebaseMessaging.onTokenRefresh.listen((token) async {
      if (!mounted) return;
      setState(() => _token = token);
      await _register(token, silent: true);
    });
  }

  @override
  void dispose() {
    _tokenRefreshSub?.cancel();
    _targetTokenController.dispose();
    _titleController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  Future<void> _loadGoToken() async {
    final token = await PushDeviceRegistrar.loadGoPushToken();
    if (!mounted) return;
    if (token != null) {
      setState(() {
        _goToken = token;
        if (_targetTokenController.text.isEmpty) {
          _targetTokenController.text = token;
        }
      });
    }
    await _resyncOnOpen();
  }

  /// Heals registrations lost to connectivity/process death: fetch the
  /// current FCM token (on iOS this succeeds without prompting when
  /// permission was granted earlier) and re-upload it under the existing
  /// Go token; fall back to the locally persisted FCM token.
  Future<void> _resyncOnOpen() async {
    try {
      final fcmToken = await FirebaseMessaging.getToken();
      if (!mounted) return;
      if (fcmToken != null && fcmToken.isNotEmpty) {
        setState(() => _token = fcmToken);
        await _register(fcmToken, silent: true);
        return;
      }
    } catch (_) {
      // No live token (permission never granted, network down): the
      // persisted-token resync below is the fallback.
    }
    try {
      final registration = await _registrar.resync();
      if (!mounted || registration == null) return;
      setState(() {
        _goToken = registration.goPushToken;
        if (_targetTokenController.text.isEmpty) {
          _targetTokenController.text = registration.goPushToken;
        }
      });
    } catch (_) {}
  }

  /// Uploads the FCM token under the device's Go push token. Registration
  /// failures only downgrade the status line — permission/token state
  /// itself stays valid.
  Future<void> _register(
    String fcmToken, {
    bool silent = false,
    String? successStatus,
  }) async {
    try {
      final registration = await _registrar.register(
        fcmToken: fcmToken,
        permissionGranted:
            _permissionGranted ??
            await PushDeviceRegistrar.loadPermissionGranted() ??
            false,
      );
      if (!mounted) return;
      setState(() {
        _goToken = registration.goPushToken;
        if (_targetTokenController.text.isEmpty) {
          _targetTokenController.text = registration.goPushToken;
        }
        if (successStatus != null) {
          _status = registration.synced
              ? successStatus
              : '$successStatus — saved on this device, will sync when online';
        }
      });
    } catch (e) {
      if (!mounted || silent) return;
      setState(() => _status = 'Allowed — registration failed: $e');
    }
  }

  Future<void> _requestPermission() async {
    try {
      final granted = await FirebaseMessaging.requestPermission();
      final token = granted ? await FirebaseMessaging.getToken() : null;
      if (!mounted) return;
      setState(() {
        _permissionGranted = granted;
        _status = granted
            ? (token == null ? 'Allowed (no token yet)' : 'Allowed')
            : 'Denied';
        _token = token;
      });
      if (granted && token != null && token.isNotEmpty) {
        await _register(token, successStatus: 'Allowed');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Error: $e');
    }
  }

  Future<void> _copyToken() async {
    String? token = _token;
    try {
      token ??= await FirebaseMessaging.getToken();
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Error: $e');
      return;
    }
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      setState(() => _status = 'No token available yet');
      return;
    }
    await Clipboard.setData(ClipboardData(text: token));
    if (!mounted) return;
    setState(() {
      _token = token;
      _status = 'Token copied';
    });
    await _register(token, successStatus: 'Token copied');
  }

  Future<void> _copyGoToken() async {
    final token = _goToken;
    if (token == null || token.isEmpty) {
      setState(
        () => _status = 'No Go push token yet — request permission first',
      );
      return;
    }
    await Clipboard.setData(ClipboardData(text: token));
    if (!mounted) return;
    setState(() => _status = 'Go push token copied');
  }

  Future<void> _sendTestPush() async {
    final goToken = _targetTokenController.text.trim();
    if (!PushDeviceRegistrar.isValidGoPushToken(goToken)) {
      setState(() => _status = 'Paste a valid Go push token first');
      return;
    }
    final title = _titleController.text.trim().isEmpty
        ? 'Test push'
        : _titleController.text.trim();
    final body = _bodyController.text.trim().isEmpty
        ? 'Hello from DartNative Go'
        : _bodyController.text.trim();
    try {
      final commandId = await _registrar.queuePushCommand(
        goPushToken: goToken,
        title: title,
        body: body,
      );
      if (!mounted) return;
      setState(() => _status = 'Push queued ($commandId) — sending…');
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Send failed: $e');
    }
  }

  // ── status presentation ─────────────────────────────────────────────────

  bool get _hasError =>
      _status.startsWith('Error') ||
      _status.contains('failed') ||
      _status.startsWith('Send failed');

  String get _statusLabel {
    if (_hasError) return 'Something went wrong';
    if (_permissionGranted == true) return 'Permission granted';
    if (_permissionGranted == false) return 'Permission denied';
    if (_goToken != null) return 'Registered on this device';
    return 'Permission not requested';
  }

  String get _statusHint {
    if (_status.startsWith('Error') || _status.contains('failed')) {
      return _status;
    }
    if (_status.contains('will sync when online')) {
      return 'Saved on this device and queued for Firestore — it uploads automatically when the network is back. Until then, senders cannot resolve this Go token yet.';
    }
    if (_permissionGranted == true) {
      return _goToken != null
          ? 'This device is registered in Firestore and can receive pushes addressed by its Go push token.'
          : 'Push is allowed. Request again to finish registering this device.';
    }
    if (_permissionGranted == false) {
      return 'Notifications are off for DartNative Go. Re-enable them in your device Settings → Notifications, then request again.';
    }
    return 'On iOS a push token is only issued after you allow notifications — request permission to register this device.';
  }

  Color _statusColor(HostUiThemeData theme) {
    if (_hasError || _permissionGranted == false) return theme.destructive;
    if (_permissionGranted == true || _goToken != null) {
      return const Color(0xFF16A34A);
    }
    return theme.mutedForeground;
  }

  String get _fcmTokenLabel {
    final token = _token;
    if (token == null || token.isEmpty) return 'No token yet';
    if (token.length <= 28) return token;
    return '${token.substring(0, 18)}…${token.substring(token.length - 8)}';
  }

  // ── building blocks ─────────────────────────────────────────────────────

  Widget _card(HostUiThemeData theme, List<Widget> children) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.secondary,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: theme.border, width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  Widget _cardHeader(HostUiThemeData theme, String label) {
    return Text(
      label,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.8,
        color: theme.mutedForeground,
      ),
    );
  }

  Widget _primaryButton(HostUiThemeData theme, String label, Function onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(),
      child: Container(
        height: 52,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: theme.primary,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: theme.primaryForeground,
          ),
        ),
      ),
    );
  }

  Widget _secondaryButton(HostUiThemeData theme, String label, Function onTap) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(),
      child: Container(
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: theme.foreground.withOpacity(0.08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: theme.foreground,
          ),
        ),
      ),
    );
  }

  Widget _tokenRow(
    HostUiThemeData theme,
    String label,
    String value, {
    bool monospace = false,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 92,
          child: Text(
            label,
            style: TextStyle(fontSize: 13, color: theme.mutedForeground),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: monospace ? 12 : 13,
              color: theme.foreground,
            ),
          ),
        ),
      ],
    );
  }

  Widget _textField(
    HostUiThemeData theme,
    TextEditingController controller,
    String hint,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: theme.input,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.border, width: 1),
      ),
      child: TextField(
        controller: controller,
        style: TextStyle(fontSize: 13, color: theme.foreground),
        cursorColor: theme.primary,
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(fontSize: 13, color: theme.mutedForeground),
          filled: false,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 10,
          ),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final accent = _statusColor(theme);

    // Same as HostDevToolSheet: iOS 26 draws a glass sheet background, so
    // an opaque fill renders as a black panel there.
    final isIOS26 =
        Platform.isIOS && _majorVersion(Platform.operatingSystemVersion) >= 26;
    final minHeight = MediaQuery.of(context).size.height * 0.5;
    // Native sheets have no Material ancestor; TextField asserts without
    // one, which left the sheet blank.
    return Material(
      type: MaterialType.transparency,
      child: Container(
        color: !isIOS26 ? theme.background : null,
        constraints: BoxConstraints(minHeight: minHeight),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Push notifications',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              color: theme.foreground,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Register this device, copy its tokens, and send a test push by Go push token.',
                            style: TextStyle(
                              fontSize: 13,
                              color: theme.mutedForeground,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => widget.controller.dismiss(),
                      child: Container(
                        width: 36,
                        height: 36,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: theme.secondary,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: theme.border, width: 1),
                        ),
                        child: Icon(
                          CupertinoIcons.xmark_1,
                          size: 16,
                          color: theme.foreground,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                // ── Permission status ──
                _card(theme, [
                  Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        _statusLabel,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: theme.foreground,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _statusHint,
                    style: TextStyle(
                      fontSize: 13,
                      color: theme.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 16),
                  _primaryButton(
                    theme,
                    'Request permission',
                    _requestPermission,
                  ),
                ]),
                const SizedBox(height: 14),

                // ── This device ──
                _card(theme, [
                  _cardHeader(theme, 'THIS DEVICE'),
                  const SizedBox(height: 12),
                  _tokenRow(
                    theme,
                    'Go push token',
                    _goToken ?? 'Not registered yet',
                    monospace: true,
                  ),
                  const SizedBox(height: 8),
                  _tokenRow(
                    theme,
                    'FCM token',
                    _fcmTokenLabel,
                    monospace: true,
                  ),
                  const SizedBox(height: 14),
                  _secondaryButton(theme, 'Copy Go push token', _copyGoToken),
                  const SizedBox(height: 8),
                  _secondaryButton(
                    theme,
                    'Copy Firebase push token',
                    _copyToken,
                  ),
                ]),
                const SizedBox(height: 14),

                // ── Send test push ──
                _card(theme, [
                  _cardHeader(theme, 'SEND TEST PUSH'),
                  const SizedBox(height: 6),
                  Text(
                    'Paste any device\'s Go push token and queue a push to it.',
                    style: TextStyle(
                      fontSize: 13,
                      color: theme.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _textField(
                    theme,
                    _targetTokenController,
                    'Paste a Go push token',
                  ),
                  const SizedBox(height: 8),
                  _textField(theme, _titleController, 'Title'),
                  const SizedBox(height: 8),
                  _textField(theme, _bodyController, 'Body'),
                  const SizedBox(height: 12),
                  _primaryButton(theme, 'Send push', _sendTestPush),
                ]),
                const SizedBox(height: 14),

                // ── How it works ──
                _card(theme, [
                  _cardHeader(theme, 'HOW IT WORKS'),
                  const SizedBox(height: 10),
                  Text(
                    '• Granting permission registers this device in Firestore (push_devices) under a random Go push token, with its FCM token and device details.\n'
                    '• Sending queues a push_commands document; the sender in functions/ resolves the Go token and delivers via FCM.\n'
                    '• The same send works over HTTP: POST /sendPushApi with {goPushToken, title, body}.',
                    style: TextStyle(
                      fontSize: 13,
                      color: theme.mutedForeground,
                    ),
                  ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

int _majorVersion(String version) {
  final match = RegExp(r'(\d+)').firstMatch(version);
  if (match == null) return 0;
  return int.tryParse(match.group(1)!) ?? 0;
}
