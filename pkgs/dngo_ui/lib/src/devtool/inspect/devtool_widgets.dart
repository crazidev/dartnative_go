import 'package:dartnative/dartnative.dart';

import '../../theme/host_ui_theme.dart';
import 'devtool_records.dart';

TextStyle devToolLabelStyle(HostUiThemeData theme) {
  return TextStyle(
    color: theme.mutedForeground,
    fontSize: 10,
    fontWeight: FontWeight.bold,
    letterSpacing: 0.5,
  );
}

TextStyle devToolMono(HostUiThemeData theme, {double size = 12, Color? color}) {
  return TextStyle(
    fontFamily: 'Courier',
    fontSize: size,
    color: color ?? theme.foreground,
  );
}

/// Card used by the inspector sections. Matches the DevTools grouped rows.
class DevToolCard extends StatelessWidget {
  final HostUiThemeData theme;
  final Widget child;

  const DevToolCard({super.key, required this.theme, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: theme.secondary,
        borderRadius: BorderRadius.circular(20),
      ),
      child: child,
    );
  }
}

class DevToolTextButton extends StatelessWidget {
  final HostUiThemeData theme;
  final String label;
  final Function onTap;

  const DevToolTextButton({
    super.key,
    required this.theme,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(),
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(
          label,
          style: TextStyle(
            color: theme.primary,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

Color devToolStatusColor(HostUiThemeData theme, DevToolNetworkCall call) {
  final status = call.status;
  if (status == null) return theme.destructive;
  if (status >= 500) return theme.destructive;
  if (status >= 400) return const Color(0xFFFF9500);
  if (status >= 300) return theme.primary;
  return const Color(0xFF34C759);
}

Color devToolMethodColor(HostUiThemeData theme, String method) {
  switch (method.toUpperCase()) {
    case 'GET':
      return theme.primary;
    case 'POST':
      return const Color(0xFF34C759);
    case 'PUT':
    case 'PATCH':
      return const Color(0xFFFF9500);
    case 'DELETE':
      return theme.destructive;
    default:
      return theme.foreground;
  }
}

Color devToolLevelColor(HostUiThemeData theme, DevToolLogLevel level) {
  switch (level) {
    case DevToolLogLevel.error:
      return theme.destructive;
    case DevToolLogLevel.warning:
      return const Color(0xFFFF9500);
    case DevToolLogLevel.info:
      return theme.primary;
    case DevToolLogLevel.debug:
      return theme.mutedForeground;
  }
}

/// Back title used by the network list, the detail, and the log list.
class DevToolPageHeader extends StatelessWidget {
  final HostUiThemeData theme;
  final String title;
  final bool demo;
  final Function onBack;

  const DevToolPageHeader({
    super.key,
    required this.theme,
    required this.title,
    required this.demo,
    required this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onBack(),
          child: Padding(
            padding: const EdgeInsets.only(right: 8, top: 4, bottom: 4),
            child: Icon(
              CupertinoIcons.chevron_left,
              color: theme.foreground,
              size: 20,
            ),
          ),
        ),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: theme.foreground,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        if (demo)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: theme.muted,
              borderRadius: BorderRadius.circular(100),
            ),
            child: Text(
              'Demo',
              style: TextStyle(
                color: theme.mutedForeground,
                fontSize: 10,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
      ],
    );
  }
}
