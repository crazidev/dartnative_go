import 'package:dartnative/dartnative.dart';

import 'package:dngo_ui/dngo_ui.dart';

/// In-app notice for a host-side warning (keep-alive unavailable, notification
/// permission denied).
///
/// Remote pushes from the dev server do **not** use this banner: they are
/// delivered as native local notifications through
/// `DartNativeNotifications`. Shown above every route and auto-dismissed by
/// the host after a few seconds.
class HostNoticeBanner extends StatelessWidget {
  final String title;
  final String body;
  final String? level;

  /// Extra bottom padding, used to sit above the agent banner when both are
  /// visible.
  final double bottomInset;

  const HostNoticeBanner({
    super.key,
    required this.title,
    required this.body,
    this.level,
    this.bottomInset = 12,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final isError = level == 'error' || level == 'warning';
    final accent = isError ? theme.destructive : theme.primary;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 0, 12, bottomInset),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: theme.card.withOpacity(0.97),
              borderRadius: theme.radius.lg,
              border: Border.all(color: accent, width: 1),
              boxShadow: [
                BoxShadow(
                  color: const Color(0x33000000),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  isError
                      ? CupertinoIcons.exclamationmark_triangle_fill
                      : CupertinoIcons.bell_fill,
                  color: accent,
                  size: 16,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: theme.cardForeground,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          height: 1.3,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        body,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: theme.mutedForeground,
                          fontSize: 12,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
