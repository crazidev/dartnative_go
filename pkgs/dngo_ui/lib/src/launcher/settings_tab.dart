import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:dngo_api/host_api.dart';
import 'package:native_bottomsheet/native_bottomsheet.dart';

import '../devtool/agentic_control_section.dart';
import '../devtool/host_devtool_button.dart';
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

  final bool showFloatingToolButton;
  final Function onToggleShowFloatingToolButton;

  final FloatingToolIcon floatingToolIcon;
  final Function onSelectFloatingToolIcon;

  final bool shakeToShowDevtools;
  final Function onToggleShakeToShowDevtools;

  final DevToolGestureAction doubleTapAction;
  final DevToolGestureAction longPressAction;
  final DevToolGestureAction tripleTapAction;
  final Function onSelectDoubleTapAction;
  final Function onSelectLongPressAction;
  final Function onSelectTripleTapAction;
  final Function onRunGestureAction;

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
    required this.showFloatingToolButton,
    required this.onToggleShowFloatingToolButton,
    required this.floatingToolIcon,
    required this.onSelectFloatingToolIcon,
    required this.shakeToShowDevtools,
    required this.onToggleShakeToShowDevtools,
    required this.doubleTapAction,
    required this.longPressAction,
    required this.tripleTapAction,
    required this.onSelectDoubleTapAction,
    required this.onSelectLongPressAction,
    required this.onSelectTripleTapAction,
    required this.onRunGestureAction,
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
                        builder: (_) => FloatingToolButtonSettingsPage(
                          theme: theme,
                          initialShowButton: showFloatingToolButton,
                          onToggleShowButton: onToggleShowFloatingToolButton,
                          initialShakeEnabled: shakeToShowDevtools,
                          onToggleShakeEnabled: onToggleShakeToShowDevtools,
                          initialIcon: floatingToolIcon,
                          onSelectIcon: onSelectFloatingToolIcon,
                          doubleTapAction: doubleTapAction,
                          longPressAction: longPressAction,
                          tripleTapAction: tripleTapAction,
                          onSelectDoubleTapAction: onSelectDoubleTapAction,
                          onSelectLongPressAction: onSelectLongPressAction,
                          onSelectTripleTapAction: onSelectTripleTapAction,
                          onRunGestureAction: onRunGestureAction,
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
                              'Floating Button & Tool Menu',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: theme.foreground,
                              ),
                            ),
                          ),
                          Text(
                            showFloatingToolButton ? 'On' : 'Off',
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

/// Full-screen settings page for the Floating Tool Button and Tool Menu.
///
/// Smartly grouped into three sections:
/// - **VISIBILITY**: Show Floating Tool Button & Shake to Show Tool Menu
/// - **BUTTON ICON**: Gear, Tool, and Bug icon switcher
/// - **GESTURES**: Double Tap, Long Press, and Triple Tap action pickers
class FloatingToolButtonSettingsPage extends StatefulWidget {
  final HostUiThemeData theme;
  final bool initialShowButton;
  final Function onToggleShowButton;
  final bool initialShakeEnabled;
  final Function onToggleShakeEnabled;
  final FloatingToolIcon initialIcon;
  final Function onSelectIcon;
  final DevToolGestureAction doubleTapAction;
  final DevToolGestureAction longPressAction;
  final DevToolGestureAction tripleTapAction;
  final Function onSelectDoubleTapAction;
  final Function onSelectLongPressAction;
  final Function onSelectTripleTapAction;
  final Function onRunGestureAction;

  const FloatingToolButtonSettingsPage({
    super.key,
    required this.theme,
    required this.initialShowButton,
    required this.onToggleShowButton,
    required this.initialShakeEnabled,
    required this.onToggleShakeEnabled,
    required this.initialIcon,
    required this.onSelectIcon,
    required this.doubleTapAction,
    required this.longPressAction,
    required this.tripleTapAction,
    required this.onSelectDoubleTapAction,
    required this.onSelectLongPressAction,
    required this.onSelectTripleTapAction,
    required this.onRunGestureAction,
  });

  @override
  State<FloatingToolButtonSettingsPage> createState() =>
      _FloatingToolButtonSettingsPageState();
}

class _FloatingToolButtonSettingsPageState
    extends State<FloatingToolButtonSettingsPage> {
  late bool _showButton;
  late bool _shakeEnabled;
  late FloatingToolIcon _selectedIcon;
  late DevToolGestureAction _doubleTapAction;
  late DevToolGestureAction _longPressAction;
  late DevToolGestureAction _tripleTapAction;
  DNSheetController? _iconSheet;

  @override
  void initState() {
    super.initState();
    _showButton = widget.initialShowButton;
    _shakeEnabled = widget.initialShakeEnabled;
    _selectedIcon = widget.initialIcon;
    _doubleTapAction = widget.doubleTapAction;
    _longPressAction = widget.longPressAction;
    _tripleTapAction = widget.tripleTapAction;
  }

  @override
  void dispose() {
    try {
      _iconSheet?.dismiss();
    } catch (_) {}
    _iconSheet = null;
    super.dispose();
  }

  Color get _iconGlyphColor => widget.theme.brightness == Brightness.dark
      ? const Color(0xFFFFFFFF)
      : const Color(0xFF000000);

  void _toggleShowButton(bool value) {
    final autoEnableShake = !value && !_shakeEnabled;
    setState(() {
      _showButton = value;
      if (autoEnableShake) {
        _shakeEnabled = true;
      }
    });
    widget.onToggleShowButton(value);
    if (autoEnableShake) {
      widget.onToggleShakeEnabled(true);
    }
  }

  void _toggleShake(bool value) {
    setState(() => _shakeEnabled = value);
    widget.onToggleShakeEnabled(value);
  }

  void _selectIcon(FloatingToolIcon icon) {
    if (_selectedIcon == icon) return;
    setState(() => _selectedIcon = icon);
    widget.onSelectIcon(icon);
  }

  void _openIconPickerSheet() {
    if (_iconSheet != null) return;
    final theme = widget.theme;
    _iconSheet = showBottomSheet(
      context,
      detents: const [DNSheetDetent.contentFit],
      initialDetent: DNSheetDetent.contentFit,
      showGrabber: true,
      cornerRadius: isIOS26 ? null : 30,
      backgroundColor: theme.popover,
      builder: (ctx, controller) => _ButtonIconPickerSheet(
        theme: theme,
        selectedIcon: _selectedIcon,
        onSelect: (icon) {
          _selectIcon(icon);
        },
      ),
      onDismissed: () {
        _iconSheet = null;
      },
    );
  }

  void _openPicker({
    required String title,
    required DevToolGestureAction current,
    required Function onSelected,
  }) {
    Navigator.of(context).push(
      PageRoute(
        builder: (_) => _GestureActionPickerPage(
          theme: widget.theme,
          title: title,
          initialAction: current,
          onSelect: onSelected,
        ),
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

  Widget _switchRow({
    required String label,
    required bool value,
    required Function onChanged,
  }) {
    final theme = widget.theme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 58),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: theme.foreground,
                ),
              ),
            ),
            Switch(value: value, onChanged: (v) => onChanged(v)),
          ],
        ),
      ),
    );
  }

  Widget _gestureRow({
    required String label,
    required DevToolGestureAction action,
    required Function onTap,
  }) {
    final theme = widget.theme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 58),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: theme.foreground,
                  ),
                ),
              ),
              Text(
                devToolGestureActionLabel(action),
                style: TextStyle(fontSize: 14, color: theme.mutedForeground),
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

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final scaffold = Scaffold(
      backgroundColor: theme.background,
      appBar: AppBar(
        title: Text(
          'Floating Button & Tool Menu',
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
            // ── VISIBILITY ──────────────────────────────────────────────────
            _sectionHeader('VISIBILITY', theme),
            const SizedBox(height: 8),
            _cardContainer(
              theme: theme,
              child: Column(
                children: [
                  _switchRow(
                    label: 'Show Floating Tool Button',
                    value: _showButton,
                    onChanged: _toggleShowButton,
                  ),
                  Divider(color: theme.border, height: 1, thickness: 1),
                  _switchRow(
                    label: 'Shake to Show Tool Menu',
                    value: _shakeEnabled,
                    onChanged: _toggleShake,
                  ),
                  Divider(color: theme.border, height: 1, thickness: 1),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _openIconPickerSheet,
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
                                'Button Icon',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                  color: theme.foreground,
                                ),
                              ),
                            ),
                            Icon(
                              floatingToolIconData(_selectedIcon),
                              size: 22,
                              color: _iconGlyphColor,
                            ),
                            const SizedBox(width: 8),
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
                ],
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                'Shake your phone while a project is open to open the Tool Menu — even when the Floating Tool Button is hidden. Turning the button off enables Shake automatically.',
                style: TextStyle(fontSize: 13, color: theme.mutedForeground),
              ),
            ),

            const SizedBox(height: 24),

            // ── GESTURES ────────────────────────────────────────────────────
            _sectionHeader('GESTURES', theme),
            const SizedBox(height: 8),
            _cardContainer(
              theme: theme,
              child: Column(
                children: [
                  _gestureRow(
                    label: 'Double Tap',
                    action: _doubleTapAction,
                    onTap: () => _openPicker(
                      title: 'Double Tap',
                      current: _doubleTapAction,
                      onSelected: (action) {
                        setState(() => _doubleTapAction = action);
                        widget.onSelectDoubleTapAction(action);
                      },
                    ),
                  ),
                  Divider(color: theme.border, height: 1, thickness: 1),
                  _gestureRow(
                    label: 'Long Press',
                    action: _longPressAction,
                    onTap: () => _openPicker(
                      title: 'Long Press',
                      current: _longPressAction,
                      onSelected: (action) {
                        setState(() => _longPressAction = action);
                        widget.onSelectLongPressAction(action);
                      },
                    ),
                  ),
                  Divider(color: theme.border, height: 1, thickness: 1),
                  _gestureRow(
                    label: 'Triple Tap',
                    action: _tripleTapAction,
                    onTap: () => _openPicker(
                      title: 'Triple Tap',
                      current: _tripleTapAction,
                      onSelected: (action) {
                        setState(() => _tripleTapAction = action);
                        widget.onSelectTripleTapAction(action);
                      },
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                'Single tap opens the Tool Menu. Customize double tap, long press, and triple tap actions on the Floating Tool Button.',
                style: TextStyle(fontSize: 13, color: theme.mutedForeground),
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );

    if (!_showButton) return scaffold;

    return Stack(
      fit: StackFit.expand,
      children: [
        scaffold,
        HostDevToolButton(
          theme: theme,
          isConnected: true,
          showConnectionStatus: false,
          icon: _selectedIcon,
          topInset: Platform.isIOS ? 56.0 : 56.0,
          bottomInset: Platform.isIOS ? 24.0 : 20.0,
          onTap: () => widget.onRunGestureAction(
            DevToolGestureAction.openDevTools,
          ),
          onDoubleTap: () => widget.onRunGestureAction(_doubleTapAction),
          onLongPress: () => widget.onRunGestureAction(_longPressAction),
          onTripleTap: () => widget.onRunGestureAction(_tripleTapAction),
        ),
      ],
    );
  }
}

class _ButtonIconPickerSheet extends StatefulWidget {
  final HostUiThemeData theme;
  final FloatingToolIcon selectedIcon;
  final Function onSelect;

  const _ButtonIconPickerSheet({
    required this.theme,
    required this.selectedIcon,
    required this.onSelect,
  });

  @override
  State<_ButtonIconPickerSheet> createState() => _ButtonIconPickerSheetState();
}

class _ButtonIconPickerSheetState extends State<_ButtonIconPickerSheet> {
  late FloatingToolIcon _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.selectedIcon;
  }

  void _pick(FloatingToolIcon icon) {
    if (_selected == icon) return;
    setState(() => _selected = icon);
    widget.onSelect(icon);
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final glyphColor = theme.brightness == Brightness.dark
        ? const Color(0xFFFFFFFF)
        : const Color(0xFF000000);
    final tileWidth = (MediaQuery.sizeOf(context).width - 32 - 24) / 3;
    final tileHeight = tileWidth * (5 / 3);

    return Container(
      color: theme.popover,
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Choose Button Icon',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: theme.foreground,
            ),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              for (var i = 0; i < kFloatingToolIcons.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _pick(kFloatingToolIcons[i]),
                    child: Container(
                      height: tileHeight,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: theme.secondary,
                        borderRadius: BorderRadius.circular(18),
                        border: _selected == kFloatingToolIcons[i]
                            ? Border.all(color: theme.foreground, width: 1.5)
                            : null,
                      ),
                      child: Stack(
                        children: [
                          Center(
                            child: Icon(
                              floatingToolIconData(kFloatingToolIcons[i]),
                              size: 32,
                              color: glyphColor,
                            ),
                          ),
                          if (_selected == kFloatingToolIcons[i])
                            Positioned(
                              top: 10,
                              right: 10,
                              child: Icon(
                                CupertinoIcons.checkmark_circle_fill,
                                size: 22,
                                color: theme.foreground,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}




class _GestureActionPickerPage extends StatefulWidget {
  final HostUiThemeData theme;
  final String title;
  final DevToolGestureAction initialAction;
  final Function onSelect;

  const _GestureActionPickerPage({
    required this.theme,
    required this.title,
    required this.initialAction,
    required this.onSelect,
  });

  @override
  State<_GestureActionPickerPage> createState() =>
      _GestureActionPickerPageState();
}

class _GestureActionPickerPageState extends State<_GestureActionPickerPage> {
  late DevToolGestureAction _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialAction;
  }

  void _select(DevToolGestureAction action) {
    if (_selected == action) return;
    setState(() => _selected = action);
    widget.onSelect(action);
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    return Scaffold(
      backgroundColor: theme.background,
      appBar: AppBar(
        title: Text(
          widget.title,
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
              child: Column(
                children: [
                  for (var i = 0; i < kDevToolGestureActions.length; i++) ...[
                    if (i > 0)
                      Divider(color: theme.border, height: 1, thickness: 1),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _select(kDevToolGestureActions[i]),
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
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      devToolGestureActionLabel(
                                        kDevToolGestureActions[i],
                                      ),
                                      style: TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500,
                                        color: theme.foreground,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      devToolGestureActionDescription(
                                        kDevToolGestureActions[i],
                                      ),
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: theme.mutedForeground,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              Icon(
                                _selected == kDevToolGestureActions[i]
                                    ? CupertinoIcons.checkmark_circle_fill
                                    : CupertinoIcons.circle,
                                size: 21,
                                color: _selected == kDevToolGestureActions[i]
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
          ],
        ),
      ),
    );
  }
}
