import 'package:dartnative/dartnative.dart';
import 'package:dngo_api/host_api.dart';

import '../devtool/agentic_control_section.dart';
import '../devtool/host_devtool_sheet.dart';
import '../theme/host_ui_theme.dart';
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
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 0),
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
                    Divider(
                      color: theme.border,
                      height: 1,
                      thickness: 1,
                    ),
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
                          _iconTile(
                            icon: themeIcons[i],
                            theme: theme,
                          ),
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
          if (DartGoHost.agenticRemoteControlAvailable)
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
                  Transform.translate(
                    offset: const Offset(12, 0),
                    child: DropdownButton<String>(
                      value: selectedKeepAliveValue,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: theme.foreground,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'Silent audio',
                          child: Text('Sound'),
                        ),
                        DropdownMenuItem(
                          value: 'Background location',
                          child: Text('Location'),
                        ),
                      ],
                      onChanged: (v) {
                        if (v != null) onSelectKeepAliveMode(v);
                      },
                    ),
                  ),
                ],
              ),
            ),

          const SizedBox(height: 24),

          // ── GENERAL ───────────────────────────────────────────────────────
          // Grouped device settings: keep-awake (standalone builds only —
          // agentic mode carries it as the AgenticControlSection topChild),
          // shake-to-show DevTools, and push notifications (opens a sheet).
          _sectionHeader('GENERAL', theme),
          const SizedBox(height: 8),
          DevToolContainers(
            theme: theme,
            children: [
              if (!DartGoHost.agenticRemoteControlAvailable)
                Row(
                  children: [
                    _groupRowIcon(theme, CupertinoIcons.moon_fill),
                    const SizedBox(width: 10),
                    Text(
                      'Keep in background',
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
                        'Keep in background',
                        'Choose how DartNative Go stays awake when '
                            'backgrounded:\n\n'
                            '• Off: The system may suspend the app.\n\n'
                            '• Sound: Loops an inaudible silent audio track '
                            'that mixes cleanly with your music and podcasts. '
                            'Minimal battery impact.\n\n'
                            '• Location: Uses background location updates to '
                            'keep the socket alive (iOS only). Requires '
                            'Always Location permission.',
                      ),
                    ),
                    const Spacer(),
                    Transform.translate(
                      offset: const Offset(12, 0),
                      child: DropdownButton<String>(
                        value: _standaloneKeepAliveValue,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: theme.foreground,
                        ),
                        items: const [
                          DropdownMenuItem(value: 'Off', child: Text('Off')),
                          DropdownMenuItem(
                            value: 'Silent audio',
                            child: Text('Sound'),
                          ),
                          DropdownMenuItem(
                            value: 'Background location',
                            child: Text('Location'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) onSelectKeepAliveMode(v);
                        },
                      ),
                    ),
                  ],
                ),
              Row(
                children: [
                  _groupRowIcon(theme, CupertinoIcons.wand_stars),
                  const SizedBox(width: 10),
                  Text(
                    'Shake to Show DevTools',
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
                      'Shake to Show DevTools',
                      'Shake your phone while a project is open to open '
                          'the DevTools sheet — even when the floating '
                          'DevTools pill is hidden.',
                    ),
                  ),
                  const Spacer(),
                  Switch(
                    value: shakeToShowDevtools,
                    onChanged: (v) => onToggleShakeToShowDevtools(v),
                  ),
                ],
              ),
              PushNotificationSettingsEntry(theme: theme),
            ],
          ),

          const SizedBox(height: 24),

          // ── ABOUT ─────────────────────────────────────────────────────────
          _sectionHeader('ABOUT', theme),
          const SizedBox(height: 8),
          DevToolContainers(
            theme: theme,
            children: [
              for (var i = 0; i < statLabels.length; i++)
                SizedBox(
                  height: 28,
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
            ],
          ),

          const SizedBox(height: 28),
        ],
      ),
    );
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

  /// Tinted 36px icon tile for the grouped GENERAL rows, matching the
  /// push-notification entry tile.
  Widget _groupRowIcon(HostUiThemeData theme, IconData icon) {
    return Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: theme.primary.withOpacity(0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, size: 18, color: theme.primary),
    );
  }

  Widget _iconTile({
    required IconData icon,
    required HostUiThemeData theme,
  }) {
    return SizedBox(
      width: 34,
      height: 34,
      child: Center(
        child: Icon(
          icon,
          size: 25,
          color: theme.foreground,
        ),
      ),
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
