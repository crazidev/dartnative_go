import 'dart:io';

import 'package:dartnative/dartnative.dart';

import '../../theme/host_ui_theme.dart';
import 'learn_models.dart';

/// Reusable image block that can be embedded anywhere inside a lesson
/// (header, step description, inline card, or inside a live preview).
class LearnImageBlock extends StatelessWidget {
  const LearnImageBlock({
    super.key,
    required this.media,
  });

  final LearnImageMedia media;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    final Widget imageWidget;
    if (media.assetPath != null) {
      imageWidget = Image.asset(
        media.assetPath!,
        width: double.infinity,
        height: media.height,
        fit: media.fit,
      );
    } else if (media.networkUrl != null) {
      imageWidget = Image.network(
        media.networkUrl!,
        width: double.infinity,
        height: media.height,
        fit: media.fit,
      );
    } else {
      imageWidget = SizedBox(height: media.height);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: theme.secondary,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: theme.border, width: 1),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(17),
            child: imageWidget,
          ),
        ),
        if (media.caption != null && media.caption!.isNotEmpty) ...[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: Text(
              media.caption!,
              style: TextStyle(
                fontSize: 12,
                color: theme.mutedForeground,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Interactive horizontal chip strip used for live property controls
/// (e.g., `mainAxisAlignment`, `crossAxisAlignment`, border radius, flex).
class LearnChipBar extends StatelessWidget {
  const LearnChipBar({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelect,
  });

  final List<String> labels;
  final int selectedIndex;
  final void Function(int index) onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (int i = 0; i < labels.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            GestureDetector(
              onTap: () => onSelect(i),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: i == selectedIndex
                      ? theme.foreground
                      : theme.secondary,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: i == selectedIndex
                        ? theme.foreground
                        : theme.border,
                    width: 1,
                  ),
                ),
                child: Text(
                  labels[i],
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: i == selectedIndex
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: i == selectedIndex
                        ? theme.background
                        : theme.foreground,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Pill button used for Code / Preview toggling and launching previews.
class LearnActionPill extends StatelessWidget {
  const LearnActionPill({
    super.key,
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: active ? theme.foreground : theme.secondary,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? theme.foreground : theme.border,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: active ? theme.background : theme.foreground,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: active ? theme.background : theme.foreground,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Inline flip-card container that clips the preview and smoothly resizes to
/// fit whichever face (code or live preview) is active.
class LearnFlipCard extends StatelessWidget {
  const LearnFlipCard({
    super.key,
    required this.showPreview,
    required this.codeChild,
    required this.previewChild,
  });

  final bool showPreview;
  final Widget codeChild;
  final Widget previewChild;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    final face = showPreview
        ? Container(
            key: const ValueKey('learn_flip_preview'),
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: theme.secondary,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: theme.border, width: 1),
            ),
            child: previewChild,
          )
        : KeyedSubtree(
            key: const ValueKey('learn_flip_code'),
            child: codeChild,
          );

    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeInOutCubic,
        alignment: Alignment.topCenter,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: child,
          ),
          child: face,
        ),
      ),
    );
  }
}

/// Full-screen route used for [LearnPreviewMode.fullScreen] lessons.
class LearnFullScreenPreviewPage extends StatelessWidget {
  const LearnFullScreenPreviewPage({
    super.key,
    required this.title,
    required this.builder,
    this.isCustomScaffold = false,
  });

  final String title;
  final Widget Function(BuildContext context) builder;
  final bool isCustomScaffold;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    if (isCustomScaffold) {
      return builder(context);
    }

    return Scaffold(
      backgroundColor: theme.background,
      extendBodyBehindAppBar: true,
      ios: const ScaffoldIOSConfig(
        scrollEdgeEffectStyle: ScrollEdgeEffectStyle.soft,
      ),
      appBar: AppBar(
        title: Text(
          title,
          style: TextStyle(
            color: theme.foreground,
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        backgroundColor: theme.background,
        leading: GestureDetector(
          onTap: () => Navigator.of(context).pop(),
          child: Icon(
            Platform.isIOS ? CupertinoIcons.chevron_back : Icons.arrow_back,
            color: theme.foreground,
            size: 22,
          ),
        ),
      ),
      body: Padding(
        padding: EdgeInsets.only(
          top: MediaQuery.paddingOf(context).top + (Platform.isIOS ? 56 : 56),
          bottom: MediaQuery.paddingOf(context).bottom,
        ),
        child: builder(context),
      ),
    );
  }
}

/// Compact pill badge showing which preview pattern a lesson uses.
class LearnModeBadge extends StatelessWidget {
  const LearnModeBadge({
    super.key,
    required this.mode,
  });

  final LearnPreviewMode mode;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: theme.isDark
            ? const Color(0x1AFFFFFF)
            : const Color(0x10000000),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        mode.label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: theme.mutedForeground,
        ),
      ),
    );
  }
}
