import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:native_bottomsheet/native_bottomsheet.dart';

import '../../theme/host_ui_theme.dart';
import '../../theme/shadcn_theme.dart' show ShadcnThemeData;
import 'learn_code_view.dart';
import 'learn_models.dart';
import 'learn_preview_shell.dart';

/// Interactive lesson player with a horizontal step carousel.
///
/// Header structure:
/// - Native AppBar with default back button, Home-style large title (15px),
///   and the step indicator moved to the top-right action item.
/// - Per-step title, small description, and Code/Preview actions.
/// - Fixed bottom bar with DevTool-style secondary (`Prev`) and primary
///   (`Next`) buttons.
class LearnLessonPage extends StatefulWidget {
  const LearnLessonPage({
    super.key,
    required this.lesson,
  });

  final LearnLesson lesson;

  @override
  State<LearnLessonPage> createState() => _LearnLessonPageState();
}

class _LearnLessonPageState extends State<LearnLessonPage> {
  final PageController _pageController = PageController();
  final LearnLessonState _lessonState = LearnLessonState();
  final Signal _lessonRevision = signal(0);
  int _currentStep = 0;
  bool _showPreview = false;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _updateLessonState(void Function() fn) {
    fn();
    _lessonRevision.value = (_lessonRevision.value as int) + 1;
  }

  Future<void> _openPreview(BuildContext context, LearnStep step) async {
    final mode = widget.lesson.previewMode;
    if (mode == LearnPreviewMode.flipCard ||
        mode == LearnPreviewMode.splitView) {
      setState(() {
        _showPreview = !_showPreview;
      });
      return;
    }

    if (mode == LearnPreviewMode.fullScreen) {
      final isCustomScaffold = widget.lesson.id == 'camera';
      Navigator.of(context).push(
        PageRoute(
          builder: (_) => LearnFullScreenPreviewPage(
            title: step.title,
            isCustomScaffold: isCustomScaffold,
            builder: step.previewBuilder,
          ),
        ),
      );
      return;
    }

    if (mode == LearnPreviewMode.dialog) {
      if (step.openDialogBuilder != null) {
        await step.openDialogBuilder!(context);
      } else {
        await _showFallbackDialog(context, step);
      }
    }
  }

  Future<void> _showFallbackDialog(
    BuildContext context,
    LearnStep step,
  ) async {
    final theme = context.theme;
    showBottomSheet(
      context,
      detents: const [DNSheetDetent.contentFit],
      initialDetent: DNSheetDetent.contentFit,
      showGrabber: true,
      cornerRadius: isIOS26 ? null : 30,
      backgroundColor: theme.popover,
      builder: (sheetCtx, controller) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  step.title,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: theme.foreground,
                  ),
                ),
                GestureDetector(
                  onTap: () => controller.dismiss(),
                  child: Icon(
                    CupertinoIcons.xmark_circle_fill,
                    color: theme.mutedForeground,
                    size: 22,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            step.previewBuilder(sheetCtx),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final steps = widget.lesson.stepsBuilder(
      context,
      _lessonState,
      _updateLessonState,
    );
    final safeStep = _currentStep < steps.length ? _currentStep : 0;
    final total = steps.length;
    final hasPrev = safeStep > 0;
    final hasNext = safeStep < total - 1;

    return Scaffold(
      backgroundColor: theme.background,
      extendBodyBehindAppBar: true,
      ios: const ScaffoldIOSConfig(
        scrollEdgeEffectStyle: ScrollEdgeEffectStyle.hard,
      ),
      appBar: AppBar(
        key: ValueKey('learn-appbar-${widget.lesson.id}'),
        brightness: theme.brightness,
        backgroundColor: Platform.isAndroid ? theme.background : null,
        automaticallyImplyLeading: true,
        title: Row(
          mainAxisAlignment: MainAxisAlignment.start,
          children: [
            Text(
              widget.lesson.title,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: theme.foreground,
              ),
            ),
          ],
        ),
        actions: [
          if (total > 1)
            BarButtonItem(
              child: _buildGlassIndicator(
                theme: theme,
                current: safeStep,
                total: total,
              ),
              onPressed: () {},
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _LessonSignalBuilder(
              signal: _lessonRevision,
              builder: (stepCtx) {
                final liveSteps = widget.lesson.stepsBuilder(
                  stepCtx,
                  _lessonState,
                  _updateLessonState,
                );
                return PageView.builder(
                  controller: _pageController,
                  itemCount: liveSteps.length,
                  onPageChanged: (index) {
                    setState(() {
                      _currentStep = index;
                    });
                  },
                  itemBuilder: (context, index) {
                    final step = liveSteps[index];
                    return _buildStepPage(
                      context,
                      theme,
                      step,
                      index,
                    );
                  },
                );
              },
            ),
          ),
          if (total > 1)
            _buildBottomBar(
              theme: theme,
              hasPrev: hasPrev,
              hasNext: hasNext,
            ),
        ],
      ),
    );
  }

  Widget _buildStepPage(
    BuildContext context,
    ShadcnThemeData theme,
    LearnStep step,
    int index,
  ) {
    final mode = widget.lesson.previewMode;
    final topPad =
        MediaQuery.paddingOf(context).top + (Platform.isIOS ? 64 : 56);
    final bottomPad = 16.0;

    final header = _buildHeader(context, theme, step);
    final codeWidget = LearnCodeView(
      lines: step.codeLines,
      stepId: '${widget.lesson.id}_${index}_${step.stepKey}',
      compact: mode == LearnPreviewMode.splitView,
      onEditValue: step.onEditValue != null
          ? (editKey) => step.onEditValue!(context, editKey)
          : null,
    );

    if (mode == LearnPreviewMode.splitView) {
      final isGrid = widget.lesson.id == 'grid_list';
      final isScrollableWidget =
          widget.lesson.id == 'list' || isGrid;
      final previewCard = Container(
        width: double.infinity,
        height: isGrid ? null : (isScrollableWidget ? 260 : null),
        padding: EdgeInsets.all(isScrollableWidget ? 0 : 16),
        decoration: BoxDecoration(
          color: theme.background,
          borderRadius: BorderRadius.circular(18),
        ),
        child: isScrollableWidget
            ? ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: step.previewBuilder(context),
              )
            : step.previewBuilder(context),
      );

      if (isGrid) {
        return Padding(
          padding: EdgeInsets.fromLTRB(14, topPad, 14, bottomPad),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              const SizedBox(height: 12),
              Expanded(child: previewCard),
              const SizedBox(height: 12),
              codeWidget,
            ],
          ),
        );
      }

      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(14, topPad, 14, bottomPad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            header,
            const SizedBox(height: 12),
            previewCard,
            if (step.fullScreenBuilder != null) ...[
              const SizedBox(height: 10),
              LearnActionPill(
                label: step.previewActionLabel ?? 'Open Full Screen Preview',
                icon: CupertinoIcons.arrow_up_left_arrow_down_right,
                active: true,
                onTap: () {
                  Navigator.of(context).push(
                    PageRoute(
                      builder: (_) => LearnFullScreenPreviewPage(
                        title: step.title,
                        isCustomScaffold: step.fullScreenCustomScaffold,
                        builder: step.fullScreenBuilder!,
                      ),
                    ),
                  );
                },
              ),
            ],
            const SizedBox(height: 12),
            codeWidget,
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(14, topPad, 14, bottomPad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          if (index == 0 && widget.lesson.headerImage != null) ...[
            const SizedBox(height: 12),
            LearnImageBlock(media: widget.lesson.headerImage!),
          ],
          if (step.image != null) ...[
            const SizedBox(height: 12),
            LearnImageBlock(media: step.image!),
          ],
          const SizedBox(height: 14),
          if (mode == LearnPreviewMode.flipCard)
            LearnFlipCard(
              showPreview: _showPreview,
              codeChild: codeWidget,
              previewChild: step.previewBuilder(context),
            )
          else
            codeWidget,
        ],
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    ShadcnThemeData theme,
    LearnStep step,
  ) {
    final mode = widget.lesson.previewMode;
    final showFlipToggle = mode == LearnPreviewMode.flipCard;
    final showSplit = mode == LearnPreviewMode.splitView;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          step.title,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: theme.foreground,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          step.description,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.4,
            color: theme.mutedForeground,
          ),
        ),
        const SizedBox(height: 12),
        if (showFlipToggle)
          Row(
            children: [
              LearnActionPill(
                label: 'Code',
                icon: CupertinoIcons.chevron_left_slash_chevron_right,
                active: !_showPreview,
                onTap: () => setState(() => _showPreview = false),
              ),
              const SizedBox(width: 8),
              LearnActionPill(
                label: 'Preview',
                icon: CupertinoIcons.play_fill,
                active: _showPreview,
                onTap: () => setState(() => _showPreview = true),
              ),
            ],
          )
        else if (!showSplit)
          Row(
            children: [
              LearnActionPill(
                label: step.previewActionLabel ??
                    (mode == LearnPreviewMode.fullScreen
                        ? 'Open Full Screen Preview'
                        : 'Open Preview'),
                icon: mode == LearnPreviewMode.fullScreen
                    ? CupertinoIcons.arrow_up_left_arrow_down_right
                    : CupertinoIcons.play_fill,
                active: true,
                onTap: () => _openPreview(context, step),
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildBottomBar({
    required ShadcnThemeData theme,
    required bool hasPrev,
    required bool hasNext,
  }) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(color: theme.border, height: 1, thickness: 1),
        Container(
          color: theme.background,
          padding: EdgeInsets.fromLTRB(
            14,
            10,
            14,
            bottomInset > 0 ? (bottomInset - 14).clamp(8.0, 22.0) : 8,
          ),
          child: Row(
            children: [
              if (hasPrev)
                Expanded(
                  child: Button(
                    title: 'Previous',
                    variant: ButtonVariant.bordered,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(100),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    onPressed: () => _pageController.previousPage(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                    ),
                  ),
                ),
              if (hasPrev && hasNext) const SizedBox(width: 12),
              if (hasNext)
                Expanded(
                  child: Button(
                    title: 'Next',
                    variant: ButtonVariant.prominentGlass,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    onPressed: () => _pageController.nextPage(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildGlassIndicator({
    required ShadcnThemeData theme,
    required int current,
    required int total,
  }) {
    final pillContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < total; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              width: i == current ? 14 : 5,
              height: 5,
              decoration: BoxDecoration(
                color: i == current
                    ? theme.foreground
                    : theme.mutedForeground.withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ],
          const SizedBox(width: 7),
          Text(
            '${current + 1}/$total',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: theme.foreground,
            ),
          ),
        ],
      ),
    );

    if (isIOS26) {
      return GlassEffectContainer(
        borderRadius: BorderRadius.circular(999),
        interactive: false,
        brightness: theme.brightness,
        child: pillContent,
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: theme.isDark
            ? const Color(0xCC1C1C1E)
            : const Color(0xCCF2F2F7),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: theme.border, width: 1),
      ),
      child: pillContent,
    );
  }
}

class _LessonSignalBuilder extends StatefulWidget {
  const _LessonSignalBuilder({
    required this.signal,
    required this.builder,
  });

  final Signal signal;
  final WidgetBuilder builder;

  @override
  State<_LessonSignalBuilder> createState() => _LessonSignalBuilderState();
}

class _LessonSignalBuilderState extends State<_LessonSignalBuilder> {
  VoidCallback? _disposer;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant _LessonSignalBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.signal != widget.signal) {
      _disposer?.call();
      _subscribe();
    }
  }

  void _subscribe() {
    _disposer = effect(() {
      widget.signal.value;
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _disposer?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(context);
  }
}
