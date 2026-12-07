import 'package:dartnative/dartnative.dart';

import '../theme/host_ui_theme.dart';
import 'host_devtool_sheet.dart';

/// Shared, expandable/collapsible Agentic Control section used in both the
/// DevTools bottom sheet and the launcher Settings tab.
///
/// Renders the section title, contextual info `(i)` button, collapse/expand
/// chevron, and master [Switch] on a header row *above* the rounded
/// [DevToolContainers] card. When toggled on (and expanded), displays an
/// optional [topChild] (e.g. the Sound/Location keep-alive selector in
/// Settings) followed by the three agent capability switches:
/// - Allow Screenshot
/// - Allow Push Notification
/// - Share Logs
///
/// Callbacks use `Function` so interpreted D4rt closures are accepted cleanly.
class AgenticControlSection extends StatefulWidget {
  final HostUiThemeData theme;
  final bool enabled;
  final Function onToggleEnabled;

  final bool allowScreenshot;
  final Function onToggleAllowScreenshot;

  final bool allowPushNotification;
  final Function onToggleAllowPushNotification;

  final bool shareLogs;
  final Function onToggleShareLogs;

  final bool agentBanner;
  final Function onToggleAgentBanner;

  /// Optional extra widget placed as the first row inside the expanded card
  /// (used by Settings for the Sound/Location keep-alive selector).
  final Widget? topChild;

  /// Whether the options container starts expanded when [enabled] is true.
  final bool initiallyExpanded;

  const AgenticControlSection({
    super.key,
    required this.theme,
    required this.enabled,
    required this.onToggleEnabled,
    required this.allowScreenshot,
    required this.onToggleAllowScreenshot,
    required this.allowPushNotification,
    required this.onToggleAllowPushNotification,
    required this.shareLogs,
    required this.onToggleShareLogs,
    required this.agentBanner,
    required this.onToggleAgentBanner,
    this.topChild,
    this.initiallyExpanded = true,
  });

  @override
  State<AgenticControlSection> createState() => _AgenticControlSectionState();
}

class _AgenticControlSectionState extends State<AgenticControlSection> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  void didUpdateWidget(covariant AgenticControlSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.enabled && widget.enabled) {
      _expanded = true;
    }
  }

  void _showInfo(BuildContext context, String title, String message) {
    showAlert(
      context: context,
      title: title,
      message: message,
      actions: const ['Got it'],
    );
  }

  Widget _buildInfoButton(
    BuildContext context, {
    required String title,
    required String message,
  }) {
    return GestureDetector(
      onTap: () => _showInfo(context, title, message),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Icon(
          CupertinoIcons.info_circle,
          size: 16,
          color: widget.theme.mutedForeground,
        ),
      ),
    );
  }

  Widget _buildToggleRow(
    BuildContext context, {
    required String label,
    required String infoTitle,
    required String infoMessage,
    required bool value,
    required Function onChanged,
  }) {
    return Row(
      children: [
        Text(
          label,
          style: TextStyle(
            color: widget.theme.foreground,
            fontSize: 15,
            fontWeight: FontWeight.w500,
          ),
        ),
        _buildInfoButton(
          context,
          title: infoTitle,
          message: infoMessage,
        ),
        const Spacer(),
        SizedBox(
          height: 26,
          child: Switch(
            value: value,
            android: AndroidSwitchStyle(checkIcon: true),
            onChanged: (v) => onChanged(v),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final showOptions = widget.enabled && _expanded;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, right: 2),
          child: Row(
            children: [
              GestureDetector(
                onTap: widget.enabled
                    ? () => setState(() => _expanded = !_expanded)
                    : null,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'AGENTIC CONTROL',
                      style: TextStyle(
                        color: theme.mutedForeground,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.6,
                      ),
                    ),
                    if (widget.enabled) ...[
                      const SizedBox(width: 4),
                      Icon(
                        _expanded
                            ? CupertinoIcons.chevron_down
                            : CupertinoIcons.chevron_right,
                        size: 14,
                        color: theme.mutedForeground,
                      ),
                    ],
                  ],
                ),
              ),
              _buildInfoButton(
                context,
                title: 'Agentic Control',
                message:
                    'Lets AI coding agents connected to your dev server '
                    'interact with the running app:\n\n'
                    '• Screenshot: Allows an agent to capture screenshots of '
                    'the app before or after changes for testing and visual '
                    'improvement.\n\n'
                    '• Push Notifications: Allows an agent to notify you of '
                    'changes, current progress, or for general notification '
                    'testing.\n\n'
                    '• Share Logs: Allows an agent to pull current logs from '
                    'the running app to see traces and fix issues faster.\n\n'
                    '• Agent Banner: Shows a live indicator banner in the app '
                    'while an agent is working on changes.',
              ),
              const Spacer(),
              SizedBox(
                height: 26,
                child: Switch(
                  value: widget.enabled,
                  android: AndroidSwitchStyle(checkIcon: true),
                  onChanged: (v) {
                    if (v) {
                      setState(() => _expanded = true);
                    }
                    widget.onToggleEnabled(v);
                  },
                ),
              ),
            ],
          ),
        ),
        if (showOptions) ...[
          const SizedBox(height: 8),
          DevToolContainers(
            theme: theme,
            children: [
              if (widget.topChild != null) widget.topChild!,
              _buildToggleRow(
                context,
                label: 'Allow Screenshot',
                infoTitle: 'Allow Screenshot',
                infoMessage:
                    'Allows an agent to capture screenshots of the app before '
                    'or after changes for testing and visual improvement.',
                value: widget.allowScreenshot,
                onChanged: widget.onToggleAllowScreenshot,
              ),
              _buildToggleRow(
                context,
                label: 'Allow Push Notification',
                infoTitle: 'Allow Push Notification',
                infoMessage:
                    'Allows an agent to notify you of changes, current '
                    'progress, or for general notification testing.',
                value: widget.allowPushNotification,
                onChanged: widget.onToggleAllowPushNotification,
              ),
              _buildToggleRow(
                context,
                label: 'Share Logs',
                infoTitle: 'Share Logs',
                infoMessage:
                    'Allows an agent to pull current logs from the running '
                    'app to see traces and fix issues faster.',
                value: widget.shareLogs,
                onChanged: widget.onToggleShareLogs,
              ),
              _buildToggleRow(
                context,
                label: 'Agent Banner',
                infoTitle: 'Agent Banner',
                infoMessage:
                    'Shows an in-app banner displaying live task progress '
                    'while an agent is editing and reloading the app.',
                value: widget.agentBanner,
                onChanged: widget.onToggleAgentBanner,
              ),
            ],
          ),
        ],
      ],
    );
  }
}
