import 'package:dartnative/dartnative.dart';
import 'package:dartnative_firebase/dartnative_firebase.dart';

import '../theme/host_ui_theme.dart';

/// Push notification settings: request permission and copy the FCM token.
class PushNotificationSection extends StatefulWidget {
  final HostUiThemeData theme;

  const PushNotificationSection({super.key, required this.theme});

  @override
  State<PushNotificationSection> createState() =>
      _PushNotificationSectionState();
}

class _PushNotificationSectionState extends State<PushNotificationSection> {
  String _status = 'Not requested';
  String? _token;

  Future<void> _requestPermission() async {
    try {
      final granted = await FirebaseMessaging.requestPermission();
      final token = granted ? await FirebaseMessaging.getToken() : null;
      if (!mounted) return;
      setState(() {
        _status = granted
            ? (token == null ? 'Allowed (no token yet)' : 'Allowed')
            : 'Denied';
        _token = token;
      });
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
  }

  Widget _button(String label, Function onTap) {
    final theme = widget.theme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(),
      child: Container(
        height: 40,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: theme.foreground.withOpacity(0.08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: theme.foreground,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Text(
            'PUSH NOTIFICATIONS',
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
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: theme.secondary,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Status: $_status',
                style: TextStyle(fontSize: 14, color: theme.mutedForeground),
              ),
              const SizedBox(height: 10),
              _button('Request permission', _requestPermission),
              const SizedBox(height: 8),
              _button('Copy Firebase push token', _copyToken),
            ],
          ),
        ),
        const SizedBox(height: 24),
      ],
    );
  }
}
