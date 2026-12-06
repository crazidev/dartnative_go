import 'package:dartnative/dartnative.dart';

import '../theme/host_ui_theme.dart';

/// Settings tab for [HostLauncher].
///
/// Groups Agentic Remote Control (master toggle, Sound/Location background
/// keep-alive selector, and agent permissions), Appearance, Notices, and About
/// into elevated cards with contextual info popups.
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
    required this.statLabels,
    required this.statValues,
  });

  bool get _isLocationSelected {
    final normalized = keepAliveMode.trim().toLowerCase();
    return normalized == 'background location' || normalized == 'location';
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
    final isSound = !isLocation;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 12),

          // ── AGENTIC REMOTE CONTROL ────────────────────────────────────────
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _sectionHeader('AGENTIC REMOTE CONTROL', theme),
              _statusBadge(
                active: agenticRemoteControl,
                label: agenticRemoteControl
                    ? (isLocation ? 'ACTIVE · LOCATION' : 'ACTIVE · SOUND')
                    : 'OFF',
                theme: theme,
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Master Agentic Remote Control card + conditional Sound/Location selector
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              color: theme.secondary,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: agenticRemoteControl
                    ? theme.primary.withOpacity(0.45)
                    : theme.border,
                width: 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
                  child: Row(
                    children: [
                      _iconTile(
                        icon: CupertinoIcons.antenna_radiowaves_left_right,
                        active: agenticRemoteControl,
                        theme: theme,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  'Agentic remote control',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: theme.cardForeground,
                                  ),
                                ),
                                _infoButton(
                                  theme: theme,
                                  onTap: () => _showInfo(
                                    context,
                                    'Agentic Remote Control',
                                    'Allows AI coding agents connected to your '
                                        'local dev server to inspect, reload, '
                                        'and interact with this app — even '
                                        'while it is in the background.\n\n'
                                        'When turned on, DartNative Go keeps '
                                        'the live connection active using your '
                                        'chosen background mode (Sound by '
                                        'default).',
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Keep app reachable for AI agents',
                              style: TextStyle(
                                fontSize: 12,
                                color: theme.mutedForeground,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        height: 26,
                        child: Switch(
                          value: agenticRemoteControl,
                          android: AndroidSwitchStyle(checkIcon: true),
                          onChanged: (v) => onToggleAgenticRemoteControl(v),
                        ),
                      ),
                    ],
                  ),
                ),

                if (agenticRemoteControl) ...[
                  Divider(
                    color: theme.border,
                    height: 1,
                    thickness: 1,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'BACKGROUND MODE',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.5,
                                color: theme.mutedForeground,
                              ),
                            ),
                            _infoButton(
                              theme: theme,
                              size: 15,
                              onTap: () => _showInfo(
                                context,
                                'Background Keep-Alive Modes',
                                'Choose how DartNative Go stays awake when '
                                    'backgrounded:\n\n'
                                    '• Sound (Default): Loops an inaudible '
                                    'silent audio track that mixes cleanly '
                                    'with your music and podcasts. Works on '
                                    'iOS and Android with minimal battery '
                                    'impact.\n\n'
                                    '• Location: Uses background location '
                                    'updates to keep the socket alive (iOS '
                                    'only). Requires Always Location '
                                    'permission and uses more battery than '
                                    'Sound.',
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: _keepAliveOptionCard(
                                title: 'Sound',
                                subtitle: 'Silent audio · Default',
                                icon: CupertinoIcons.speaker_2_fill,
                                selected: isSound,
                                theme: theme,
                                onTap: () =>
                                    onSelectKeepAliveMode('Silent audio'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _keepAliveOptionCard(
                                title: 'Location',
                                subtitle: 'Background GPS',
                                icon: CupertinoIcons.location_fill,
                                selected: isLocation,
                                theme: theme,
                                onTap: () => onSelectKeepAliveMode(
                                  'Background location',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 12),

          // Agent Permissions card (Allow screenshot & Read runtime logs)
          _cardContainer(
            theme: theme,
            child: Column(
              children: [
                _switchRow(
                  icon: CupertinoIcons.camera_viewfinder,
                  title: 'Allow screenshot',
                  subtitle: 'Let agents capture current screen',
                  value: allowScreenshot,
                  theme: theme,
                  onChanged: (v) => onToggleAllowScreenshot(v),
                  onInfoTap: () => _showInfo(
                    context,
                    'Allow Screenshot',
                    'Off by default for privacy.\n\n'
                        'When enabled, connected agents can request a PNG '
                        'snapshot of the current app screen to visually verify '
                        'UI changes and layout. Turn this off anytime to block '
                        'screenshot requests.',
                  ),
                ),
                Divider(
                  color: theme.border,
                  height: 1,
                  thickness: 1,
                ),
                _switchRow(
                  icon: CupertinoIcons.doc_text_fill,
                  title: 'Read runtime logs',
                  subtitle: 'Stream console logs for debugging',
                  value: readRuntimeLogs,
                  theme: theme,
                  onChanged: (v) => onToggleReadRuntimeLogs(v),
                  onInfoTap: () => _showInfo(
                    context,
                    'Read Runtime Logs',
                    'On by default.\n\n'
                        'Streams app console output and runtime errors to your '
                        'local dev server so agents can inspect logs and debug '
                        'issues faster. Turn off to stop forwarding runtime '
                        'logs.',
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),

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
                            active: themeIndex == i,
                            theme: theme,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              themeLabels[i],
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: themeIndex == i
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: theme.cardForeground,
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
                                ? theme.primary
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

          // ── NOTICES ───────────────────────────────────────────────────────
          _sectionHeader('NOTICES', theme),
          const SizedBox(height: 8),
          _cardContainer(
            theme: theme,
            child: Column(
              children: [
                _switchRow(
                  icon: CupertinoIcons.sparkles,
                  title: 'Agent banner',
                  subtitle: 'Show indicator while an agent is active',
                  value: agentBanner,
                  theme: theme,
                  onChanged: (v) => onToggleAgentBanner(v),
                ),
                Divider(
                  color: theme.border,
                  height: 1,
                  thickness: 1,
                ),
                _switchRow(
                  icon: CupertinoIcons.bell_fill,
                  title: 'Remote notifications',
                  subtitle: 'System alerts for remote dev pushes',
                  value: remoteNotifications,
                  theme: theme,
                  onChanged: (v) => onToggleRemoteNotifications(v),
                ),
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
                    Divider(
                      color: theme.border,
                      height: 1,
                      thickness: 1,
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 13,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            statLabels[i],
                            style: TextStyle(
                              fontSize: 15,
                              color: theme.cardForeground,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          statValues[i],
                          style: TextStyle(
                            fontSize: 13.5,
                            fontFamily: 'Courier',
                            color: theme.mutedForeground,
                          ),
                        ),
                      ],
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

  Widget _sectionHeader(String title, HostUiThemeData theme) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.6,
          color: theme.mutedForeground,
        ),
      ),
    );
  }

  Widget _statusBadge({
    required bool active,
    required String label,
    required HostUiThemeData theme,
  }) {
    final activeColor = const Color(0xFF34C759);
    final bgColor = active ? const Color(0x1F34C759) : theme.muted;
    final fgColor = active ? activeColor : theme.mutedForeground;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: fgColor,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
              color: fgColor,
            ),
          ),
        ],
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
        border: Border.all(color: theme.border, width: 1),
      ),
      child: child,
    );
  }

  Widget _iconTile({
    required IconData icon,
    required bool active,
    required HostUiThemeData theme,
  }) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: active ? theme.primary.withOpacity(0.14) : theme.muted,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Center(
        child: Icon(
          icon,
          size: 18,
          color: active ? theme.primary : theme.mutedForeground,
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

  Widget _keepAliveOptionCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required bool selected,
    required HostUiThemeData theme,
    required Function onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected
              ? theme.primary.withOpacity(0.12)
              : theme.background.withOpacity(0.55),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? theme.primary : theme.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: selected ? theme.primary : theme.mutedForeground,
                ),
                Icon(
                  selected
                      ? CupertinoIcons.checkmark_square_fill
                      : CupertinoIcons.square,
                  size: 20,
                  color: selected
                      ? theme.primary
                      : theme.mutedForeground.withOpacity(0.55),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: theme.cardForeground,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 11,
                color: theme.mutedForeground,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _switchRow({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required HostUiThemeData theme,
    required Function onChanged,
    Function? onInfoTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          _iconTile(icon: icon, active: value, theme: theme),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: theme.cardForeground,
                      ),
                    ),
                    if (onInfoTap != null)
                      _infoButton(theme: theme, onTap: onInfoTap),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: theme.mutedForeground,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 26,
            child: Switch(
              value: value,
              android: AndroidSwitchStyle(checkIcon: true),
              onChanged: (v) => onChanged(v),
            ),
          ),
        ],
      ),
    );
  }
}
