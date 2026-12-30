import 'dart:io';

import 'package:dartnative/dartnative.dart';

import '../theme/host_ui_theme.dart';
import '../theme/shadcn_theme.dart' show ShadcnThemeData;
import 'learn/learn_lesson_page.dart';
import 'learn/learn_models.dart';
import 'learn/lessons/plugin_lessons.dart';
import 'learn/lessons/widget_lessons.dart';

/// Interactive Learn tab for [HostLauncher].
///
/// Teaches DartNative core widgets and native plugins using multi-step
/// code diffs, contrast highlighting, inline images, and 4 preview patterns
/// (Flip Card, Split View, Full Screen, and Dialog/Bottom Sheet).
class HostLearnTab extends StatelessWidget {
  const HostLearnTab({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final widgetLessons = buildWidgetLessons();
    final pluginLessons = buildPluginLessons();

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

          // ── BASIC WIDGETS ─────────────────────────────────────────────────
          _sectionHeader('BASIC WIDGETS', theme),
          const SizedBox(height: 8),
          _widgetsGrid(
            theme: theme,
            lessons: widgetLessons,
          ),

          const SizedBox(height: 24),

          // ── PLUGINS ───────────────────────────────────────────────────────
          _sectionHeader('PLUGINS', theme),
          const SizedBox(height: 8),
          _cardContainer(
            theme: theme,
            lessons: pluginLessons,
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(String title, ShadcnThemeData theme) {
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

  Widget _widgetsGrid({
    required ShadcnThemeData theme,
    required List<LearnLesson> lessons,
  }) {
    final rows = <Widget>[];
    for (int i = 0; i < lessons.length; i += 2) {
      if (i > 0) {
        rows.add(const SizedBox(height: 10));
      }
      final first = lessons[i];
      final second = i + 1 < lessons.length ? lessons[i + 1] : null;
      rows.add(
        Row(
          children: [
            Expanded(child: _WidgetTile(lesson: first)),
            const SizedBox(width: 10),
            Expanded(
              child: second != null
                  ? _WidgetTile(lesson: second)
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      );
    }
    return Column(children: rows);
  }

  Widget _cardContainer({
    required ShadcnThemeData theme,
    required List<LearnLesson> lessons,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: theme.secondary,
        borderRadius: BorderRadius.circular(18),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Column(
          children: [
            for (int i = 0; i < lessons.length; i++) ...[
              if (i > 0)
                Divider(color: theme.border, height: 1, thickness: 1),
              _LessonRow(lesson: lessons[i]),
            ],
          ],
        ),
      ),
    );
  }
}

class _WidgetTile extends StatelessWidget {
  const _WidgetTile({
    required this.lesson,
  });

  final LearnLesson lesson;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        Navigator.of(context).push(
          PageRoute(
            builder: (_) => LearnLessonPage(lesson: lesson),
          ),
        );
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: theme.secondary,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: theme.isDark
                    ? const Color(0x1AFFFFFF)
                    : const Color(0x0D000000),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Center(
                child: Icon(
                  lesson.icon,
                  size: 17,
                  color: theme.foreground,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                lesson.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: theme.foreground,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LessonRow extends StatelessWidget {
  const _LessonRow({
    required this.lesson,
  });

  final LearnLesson lesson;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        Navigator.of(context).push(
          PageRoute(
            builder: (_) => LearnLessonPage(lesson: lesson),
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: theme.isDark
                    ? const Color(0x1AFFFFFF)
                    : const Color(0x0D000000),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Center(
                child: Icon(
                  lesson.icon,
                  size: 18,
                  color: theme.foreground,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    lesson.title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: theme.foreground,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    lesson.subtitle,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: theme.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              CupertinoIcons.chevron_right,
              size: 15,
              color: theme.mutedForeground,
            ),
          ],
        ),
      ),
    );
  }
}
