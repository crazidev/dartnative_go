import 'package:dartnative/dartnative.dart';
import 'package:dngo_api/host_api.dart';

import '../theme/host_ui_theme.dart';
import 'project_card.dart';

/// Section rendering recent projects the user has opened.
///
/// Includes active servers too, but never shows the Online badge — that
/// status belongs in the Development Server active list.
class RecentProjectsList extends StatelessWidget {
  final List<DartGoProject> projects;
  final bool isLoading;

  /// `Function`, not `ValueChanged`: guest closures are `dynamic Function()`.
  final Function onSelectProject;

  /// Long-press opens the project DevTools / actions sheet.
  final Function? onLongPressProject;

  /// Known preview server URLs (normalized).
  final List<String> previewUrls;

  /// Called when a card detects a static preview server from its manifest.
  final Function? onPreviewDetected;

  /// Called when a project is removed via swipe-to-dismiss.
  final Function? onRemoveProject;

  const RecentProjectsList({
    super.key,
    required this.projects,
    required this.isLoading,
    required this.onSelectProject,
    this.onLongPressProject,
    this.previewUrls = const [],
    this.onPreviewDetected,
    this.onRemoveProject,
  });

  static const int _maxRecentProjects = 5;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    // [projects] is most-recently-opened first — keep the newest five.
    final visible = projects.length <= _maxRecentProjects
        ? projects
        : projects.sublist(0, _maxRecentProjects);

    if (visible.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: Text(
            'RECENTS',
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
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: ListView.separated(
              itemCount: visible.length,
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              physics: const NeverScrollableScrollPhysics(),
              separatorBuilder: (context, index) =>
                  Divider(color: theme.border, height: 1, thickness: 1),
              itemBuilder: (context, index) {
                final project = visible[index];
                final isPreview = previewUrls.contains(
                  ProjectCard.normalizeUrl(project.url),
                );
                final card = ProjectCard(
                  project: project,
                  showActiveBadge: false,
                  isPreview: isPreview,
                  onPreviewDetected: onPreviewDetected,
                  onTap: onSelectProject,
                  position: ProjectPosition.at(index, visible.length),
                  onLongPress: onLongPressProject,
                );
                if (onRemoveProject == null) return card;
                return Dismissible(
                  key: ValueKey('recent-${project.url}'),
                  direction: DismissDirection.endToStart,
                  background: Container(
                    color: theme.destructive,
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 20),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          CupertinoIcons.minus_circle,
                          size: 18,
                          color: Color(0xFFFFFFFF),
                        ),
                        SizedBox(width: 6),
                        Text(
                          'Remove',
                          style: TextStyle(
                            color: Color(0xFFFFFFFF),
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  confirmDismiss: (direction) async {
                    final choice = await showAlert(
                      context: context,
                      title: 'Remove Project',
                      message: 'Remove "${project.appName}" from recents?',
                      actions: const ['Cancel', 'Remove'],
                    );
                    return choice == 1;
                  },
                  onDismissed: (direction) {
                    onRemoveProject?.call(project);
                  },
                  child: card,
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
