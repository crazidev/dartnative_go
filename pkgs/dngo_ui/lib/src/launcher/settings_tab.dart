import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:dngo_api/host_api.dart';

import '../devtool/agentic_control_section.dart';
import '../theme/host_ui_theme.dart';
import 'host_select_field.dart';
import 'push_notification_page.dart';

/// Settings tab for [HostLauncher].
///
/// Groups Appearance, a GENERAL card (keep-awake, shake-to-show DevTools,
/// push notifications), and About into elevated cards. Push opens a
/// native bottom sheet. Agentic remote control (screenshot, agent
/// banner, notify, logs) is included only while
/// [DartGoHost.agenticRemoteControlAvailable] is true.
///
/// Callbacks are typed as `Function` rather than nominal function typedefs so
/// interpreted D4rt closures (`dynamic Function(...)`) are accepted cleanly.
class HostSettingsTab extends StatelessWidget {
  final int themeIndex;
  final List<String> themeLabels;
  final List<IconData> themeIcons;
  final Function onSelectTheme;

  final bool agenticRemoteControl;
  final Function onToggleAgenticRemoteControl;

  final String keepAliveMode;
  final Function onSelectKeepAliveMode;

  final bool allowScreenshot;
  final Function onToggleAllowScreenshot;

  final bool readRuntimeLogs;
  final Function onToggleReadRuntimeLogs;

  final bool agentBanner;
  final Function onToggleAgentBanner;

  final bool remoteNotifications;
  final Function onToggleRemoteNotifications;

  final bool shakeToShowDevtools;
  final Function onToggleShakeToShowDevtools;

  final List<String> statLabels;
  final List<String> statValues;

  const HostSettingsTab({
    super.key,
    required this.themeIndex,
    required this.themeLabels,
    required this.themeIcons,
    required this.onSelectTheme,
    required this.agenticRemoteControl,
    required this.onToggleAgenticRemoteControl,
    required this.keepAliveMode,
    required this.onSelectKeepAliveMode,
    required this.allowScreenshot,
    required this.onToggleAllowScreenshot,
    required this.readRuntimeLogs,
    required this.onToggleReadRuntimeLogs,
    required this.agentBanner,
    required this.onToggleAgentBanner,
    required this.remoteNotifications,
    required this.onToggleRemoteNotifications,
    required this.shakeToShowDevtools,
    required this.onToggleShakeToShowDevtools,
    required this.statLabels,
    required this.statValues,
  });

  bool get _isLocationSelected {
    final normalized = keepAliveMode.trim().toLowerCase();
    return normalized == 'background location' || normalized == 'location';
  }

  /// Dropdown value for the standalone keep-alive card, including Off.
  String get _standaloneKeepAliveValue {
    final normalized = keepAliveMode.trim().toLowerCase();
    if (normalized == 'background location' || normalized == 'location') {
      return 'Background location';
    }
    if (normalized == 'silent audio' ||
        normalized == 'silentaudio' ||
        normalized == 'sound') {
      return 'Silent audio';
    }
    return 'Off';
  }

  void _showInfo(BuildContext context, String title, String message) {
    showAlert(
      context: context,
      title: title,
      message: message,
      actions: const ['Got it'],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    final isLocation = _isLocationSelected;
    final selectedKeepAliveValue = isLocation
        ? 'Background location'
        : 'Silent audio';

    return SingleChildScrollView(
      padding: EdgeInsets.only(
        left: 14,
        right: 14,
        top: MediaQuery.paddingOf(context).top + (Platform.isIOS ? 108 : 56),
        bottom: Platform.isIOS
            ? 66 + MediaQuery.paddingOf(context).bottom
            : 20,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),

          // ── APPEARANCE ────────────────────────────────────────────────────
          _sectionHeader('APPEARANCE', theme),
          const SizedBox(height: 8),
          _cardContainer(
            theme: theme,
            child: Column(
              children: [
                for (var i = 0; i < themeLabels.length; i++) ...[
                  if (i > 0)
                    Divider(color: theme.border, height: 1, thickness: 1),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onSelectTheme(i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          _iconTile(icon: themeIcons[i], theme: theme),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              themeLabels[i],
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: theme.foreground,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Icon(
                            themeIndex == i
                                ? CupertinoIcons.checkmark_circle_fill
                                : CupertinoIcons.circle,
                            size: 21,
                            color: themeIndex == i
                                ? theme.foreground
                                : theme.mutedForeground.withOpacity(0.45),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 24),

          // Keep-alive stays available on its own. Screenshot, agent banner,
          // notify, and log sharing stay behind the agentic-control flag.
          if (DartGoHost.agenticRemoteControlAvailable) ...[
            AgenticControlSection(
              theme: theme,
              enabled: agenticRemoteControl,
              onToggleEnabled: (v) => onToggleAgenticRemoteControl(v),
              allowScreenshot: allowScreenshot,
              onToggleAllowScreenshot: (v) => onToggleAllowScreenshot(v),
              allowPushNotification: remoteNotifications,
              onToggleAllowPushNotification: (v) =>
                  onToggleRemoteNotifications(v),
              shareLogs: readRuntimeLogs,
              onToggleShareLogs: (v) => onToggleReadRuntimeLogs(v),
              agentBanner: agentBanner,
              onToggleAgentBanner: (v) => onToggleAgentBanner(v),
              topChild: Row(
                children: [
                  Text(
                    'Background Mode',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: theme.foreground,
                    ),
                  ),
                  _infoButton(
                    theme: theme,
                    size: 16,
                    onTap: () => _showInfo(
                      context,
                      'Background Keep-Alive Modes',
                      'Choose how DartNative Go stays awake when '
                          'backgrounded:\n\n'
                          '• Sound (Default): Loops an inaudible silent '
                          'audio track that mixes cleanly with your music '
                          'and podcasts. Minimal battery impact.\n\n'
                          '• Location: Uses background location updates to '
                          'keep the socket alive (iOS only). Requires '
                          'Always Location permission.',
                    ),
                  ),
                  const Spacer(),
                  HostSelectField<String>(
                    theme: theme,
                    title: 'Keep Awake',
                    value: selectedKeepAliveValue,
                    options: const [
                      HostSelectOption(value: 'Silent audio', label: 'Sound'),
                      HostSelectOption(
                        value: 'Background location',
                        label: 'Location',
                      ),
                    ],
                    onChanged: (v) => onSelectKeepAliveMode(v),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
          ],

          // ── GENERAL ───────────────────────────────────────────────────────
          // Grouped device settings: keep-awake (standalone builds only —
          // agentic mode carries it as the AgenticControlSection topChild),
          // shake-to-show DevTools, and push notifications. Each row opens a
          // dedicated full screen instead of an inline info dialog.
          _sectionHeader('GENERAL', theme),
          const SizedBox(height: 8),
          _cardContainer(
            theme: theme,
            child: Column(
              children: [
                if (!DartGoHost.agenticRemoteControlAvailable) ...[
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      Navigator.of(context).push(
                        PageRoute(
                          builder: (_) => KeepAwakeSettingsPage(
                            theme: theme,
                            initialValue: _standaloneKeepAliveValue,
                            onSelectKeepAliveMode: onSelectKeepAliveMode,
                          ),
                        ),
                      );
                    },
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
                                'Keep Awake',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: theme.foreground,
                                ),
                              ),
                            ),
                            Text(
                              _standaloneKeepAliveLabel,
                              style: TextStyle(
                                fontSize: 14,
                                color: theme.mutedForeground,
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
                  ),
                  Divider(color: theme.border, height: 1, thickness: 1),
                ],
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    Navigator.of(context).push(
                      PageRoute(
                        builder: (_) => ShakeDevToolsSettingsPage(
                          theme: theme,
                          initialEnabled: shakeToShowDevtools,
                          onToggleShakeToShowDevtools:
                              onToggleShakeToShowDevtools,
                        ),
                      ),
                    );
                  },
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 58),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Text(
                              'Shake to Show DevTools',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: theme.foreground,
                              ),
                            ),
                          ),
                          Text(
                            shakeToShowDevtools ? 'On' : 'Off',
                            style: TextStyle(
                              fontSize: 14,
                              color: theme.mutedForeground,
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
                ),
                Divider(color: theme.border, height: 1, thickness: 1),
                PushNotificationSettingsEntry(theme: theme),
              ],
            ),
          ),

          const SizedBox(height: 24),

          // ── ABOUT ─────────────────────────────────────────────────────────
          _sectionHeader('ABOUT', theme),
          const SizedBox(height: 8),
          _cardContainer(
            theme: theme,
            child: Column(
              children: [
                for (var i = 0; i < statLabels.length; i++) ...[
                  if (i > 0)
                    Divider(color: theme.border, height: 1, thickness: 1),
                  ConstrainedBox(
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
                              statLabels[i],
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: theme.foreground,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            statValues[i],
                            style: TextStyle(
                              fontSize: 14,
                              color: theme.mutedForeground,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 28),
        ],
      ),
    );
  }

  String get _standaloneKeepAliveLabel {
    switch (_standaloneKeepAliveValue) {
      case 'Silent audio':
        return 'Sound';
      case 'Background location':
        return 'Location';
      default:
        return 'Off';
    }
  }

  Widget _sectionHeader(String title, HostUiThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.6,
          color: theme.mutedForeground,
        ),
      ),
    );
  }

  Widget _cardContainer({
    required HostUiThemeData theme,
    required Widget child,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: theme.secondary,
        borderRadius: BorderRadius.circular(18),
      ),
      child: child,
    );
  }

  Widget _iconTile({required IconData icon, required HostUiThemeData theme}) {
    return SizedBox(
      width: 34,
      height: 34,
      child: Center(child: Icon(icon, size: 25, color: theme.foreground)),
    );
  }

  Widget _infoButton({
    required HostUiThemeData theme,
    required Function onTap,
    double size = 16,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Icon(
          CupertinoIcons.info_circle,
          size: size,
          color: theme.mutedForeground,
        ),
      ),
    );
  }
}

/// Full-screen Keep Awake settings using the same group switcher pattern as
/// Appearance, with background mode details below.
class KeepAwakeSettingsPage extends StatefulWidget {
  final HostUiThemeData theme;
  final String initialValue;
  final Function onSelectKeepAliveMode;

  const KeepAwakeSettingsPage({
    super.key,
    required this.theme,
    required this.initialValue,
    required this.onSelectKeepAliveMode,
  });

  @override
  State<KeepAwakeSettingsPage> createState() => _KeepAwakeSettingsPageState();
}

class _KeepAwakeSettingsPageState extends State<KeepAwakeSettingsPage> {
  static const List<String> _modeValues = [
    'Off',
    'Silent audio',
    'Background location',
  ];

  static const List<String> _modeLabels = ['Off', 'Sound', 'Location'];

  static const List<String> _modeDescriptions = [
    'The system may suspend the app when backgrounded.',
    'Loops an inaudible silent audio track that mixes cleanly with your music and podcasts. Minimal battery impact.',
    'Uses background location updates to keep the socket alive (iOS only). Requires Always Location permission.',
  ];

  late String _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialValue;
  }

  void _select(String value) {
    if (_selected == value) return;
    setState(() => _selected = value);
    widget.onSelectKeepAliveMode(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    return Scaffold(
      backgroundColor: theme.background,
      appBar: AppBar(
        title: Text(
          'Keep Awake',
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
                'BACKGROUND MODE',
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
              child: Column(
                children: [
                  for (var i = 0; i < _modeValues.length; i++) ...[
                    if (i > 0)
                      Divider(color: theme.border, height: 1, thickness: 1),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _select(_modeValues[i]),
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
                                  _modeLabels[i],
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                    color: theme.foreground,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Icon(
                                _selected == _modeValues[i]
                                    ? CupertinoIcons.checkmark_circle_fill
                                    : CupertinoIcons.circle,
                                size: 21,
                                color: _selected == _modeValues[i]
                                    ? theme.foreground
                                    : theme.mutedForeground.withOpacity(0.45),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Choose how DartNative Go stays awake when backgrounded:',
                    style: TextStyle(
                      fontSize: 13,
                      color: theme.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 10),
                  for (var i = 0; i < _modeValues.length; i++) ...[
                    Text(
                      '• ${_modeLabels[i]}: ${_modeDescriptions[i]}',
                      style: TextStyle(
                        fontSize: 13,
                        color: theme.mutedForeground,
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-screen Shake to Show DevTools settings page replacing the inline info
/// dialog.
class ShakeDevToolsSettingsPage extends StatefulWidget {
  final HostUiThemeData theme;
  final bool initialEnabled;
  final Function onToggleShakeToShowDevtools;

  const ShakeDevToolsSettingsPage({
    super.key,
    required this.theme,
    required this.initialEnabled,
    required this.onToggleShakeToShowDevtools,
  });

  @override
  State<ShakeDevToolsSettingsPage> createState() =>
      _ShakeDevToolsSettingsPageState();
}

class _ShakeDevToolsSettingsPageState extends State<ShakeDevToolsSettingsPage> {
  late bool _enabled;

  @override
  void initState() {
    super.initState();
    _enabled = widget.initialEnabled;
  }

  void _toggle(bool value) {
    setState(() => _enabled = value);
    widget.onToggleShakeToShowDevtools(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    return Scaffold(
      backgroundColor: theme.background,
      appBar: AppBar(
        title: Text(
          'Shake to Show DevTools',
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
                          'Shake to Show DevTools',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            color: theme.foreground,
                          ),
                        ),
                      ),
                      Switch(value: _enabled, onChanged: _toggle),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                'Shake your phone while a project is open to open the DevTools sheet — even when the floating DevTools pill is hidden.',
                style: TextStyle(fontSize: 13, color: theme.mutedForeground),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
