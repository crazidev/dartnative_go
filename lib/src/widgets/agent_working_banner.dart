import 'package:dartnative/dartnative.dart';

import 'package:dngo_ui/dngo_ui.dart';

/// Snackbar-style notice for a remote agent working on the project.
///
/// Shown above every route while the dev server reports a task. When the task
/// finishes the bar briefly switches to a "finished / reloaded" state, then
/// disappears (the host clears it after a few seconds).
class AgentWorkingBanner extends StatelessWidget {
  final bool working;
  final String? task;
  final bool completed;

  const AgentWorkingBanner({
    super.key,
    required this.working,
    this.task,
    this.completed = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final title = working
        ? (task == null || task!.trim().isEmpty
              ? 'Agent is working'
              : 'Agent is working: ${task!.trim()}')
        : (task == null || task!.trim().isEmpty
              ? 'Agent finished · reloaded'
              : 'Agent finished: ${task!.trim()} · reloaded');

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: theme.card.withOpacity(0.97),
              borderRadius: theme.radius.lg,
              border: Border.all(color: theme.primary, width: 1),
              boxShadow: [
                BoxShadow(
                  color: const Color(0x33000000),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (working)
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: theme.primary,
                    ),
                  )
                else
                  Icon(
                    CupertinoIcons.checkmark_circle_fill,
                    color: theme.primary,
                    size: 16,
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.cardForeground,
                      fontSize: 12,
                      height: 1.3,
                    ),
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
