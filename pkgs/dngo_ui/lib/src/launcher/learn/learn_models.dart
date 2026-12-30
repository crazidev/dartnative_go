import 'package:dartnative/dartnative.dart';

/// Top-level category for a lesson inside the Learn tab.
enum LearnCategory {
  widgets,
  plugins,
}

/// Presentation pattern used to display a lesson's live preview.
enum LearnPreviewMode {
  /// Inline card that smoothly flips between code and preview, clipping and
  /// resizing to fit the preview height.
  flipCard,

  /// Single column split evenly (50% / 50%) between code and live preview.
  splitView,

  /// Navigates to a full-screen preview route with a title and back button.
  fullScreen,

  /// Keeps code visible and opens the live demo inside a modal dialog or
  /// native bottom sheet.
  dialog,
}

extension LearnPreviewModeX on LearnPreviewMode {
  String get label => switch (this) {
        LearnPreviewMode.flipCard => 'Flip Card',
        LearnPreviewMode.splitView => 'Split View',
        LearnPreviewMode.fullScreen => 'Full Screen',
        LearnPreviewMode.dialog => 'Modal',
      };

  IconData get icon => switch (this) {
        LearnPreviewMode.flipCard => CupertinoIcons.rectangle_on_rectangle,
        LearnPreviewMode.splitView => CupertinoIcons.rectangle_grid_1x2,
        LearnPreviewMode.fullScreen => CupertinoIcons.arrow_up_left_arrow_down_right,
        LearnPreviewMode.dialog => CupertinoIcons.square_stack_3d_up,
      };
}

/// Visual emphasis state for a single line inside [LearnCodeView].
enum LearnLineKind {
  /// Regular context line (slightly dimmed when another line is highlighted).
  normal,

  /// Contrast-highlighted line/block with a soft tinted background and left bar.
  highlighted,

  /// Newly added line that fades in smoothly when entering the step.
  added,

  /// Removed line rendered with a red `-` GitHub diff marker.
  removed,

  /// Modified block line that swaps smoothly when the step or control changes.
  changed,
}

/// A single rendered line of example code.
class LearnCodeLine {
  const LearnCodeLine(
    this.text, {
    this.kind = LearnLineKind.normal,
    this.blockId,
    this.editable = false,
    this.editKey,
  });

  /// Raw Dart source text for this line.
  final String text;

  /// Emphasis and animation behavior for this line.
  final LearnLineKind kind;

  /// Optional identifier grouping contiguous changed lines for swap animation.
  final String? blockId;

  /// Whether to render the inline editable value pill with chevron-down icon.
  final bool editable;

  /// Identifier passed to [LearnStep.onEditValue] when the user taps the
  /// inline value pill on this line.
  final String? editKey;
}

/// Optional image attachment that can be placed anywhere inside a lesson step
/// (header/description, inline banner, or inside a preview).
class LearnImageMedia {
  const LearnImageMedia.asset(
    this.assetPath, {
    this.caption,
    this.height = 140,
    this.fit = BoxFit.cover,
  }) : networkUrl = null;

  const LearnImageMedia.network(
    this.networkUrl, {
    this.caption,
    this.height = 140,
    this.fit = BoxFit.cover,
  }) : assetPath = null;

  final String? assetPath;
  final String? networkUrl;
  final String? caption;
  final double height;
  final BoxFit fit;
}

/// A single step / variation inside a [LearnLesson].
///
/// Steps allow one lesson (e.g., Row, Container) to showcase multiple property
/// configurations with synchronized code diffs and live previews.
class LearnStep {
  const LearnStep({
    required this.title,
    required this.description,
    required this.codeLines,
    required this.previewBuilder,
    this.image,
    this.controlsBuilder,
    this.openDialogBuilder,
    this.fullScreenBuilder,
    this.fullScreenCustomScaffold = false,
    this.onEditValue,
    this.previewActionLabel,
    this.stepKey = '',
  });

  final String title;
  final String description;
  final List<LearnCodeLine> codeLines;
  final Widget Function(BuildContext context) previewBuilder;

  /// Optional image displayed cleanly inside the step (supports assets or URLs).
  final LearnImageMedia? image;

  /// Optional row of interactive controls (e.g. alignment chips, color dots)
  /// displayed directly above or inside the preview.
  final Widget Function(BuildContext context)? controlsBuilder;

  /// Optional modal launcher used when [LearnLesson.previewMode] is
  /// [LearnPreviewMode.dialog].
  final Future<void> Function(BuildContext context)? openDialogBuilder;

  /// Optional full-screen demo builder launched from an inline preview button.
  final Widget Function(BuildContext context)? fullScreenBuilder;

  /// Whether [fullScreenBuilder] provides its own [Scaffold].
  final bool fullScreenCustomScaffold;

  /// Optional handler invoked when an inline editable value pill with an
  /// [LearnCodeLine.editKey] is tapped.
  final void Function(BuildContext context, String editKey)? onEditValue;

  /// Optional custom label for the preview launch button.
  final String? previewActionLabel;

  /// Stable key suffix used to trigger swap animations when interactive
  /// controls update this step dynamically.
  final String stepKey;
}

/// Complete lesson entry shown inside the Learn catalog and player.
class LearnLesson {
  const LearnLesson({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.category,
    required this.previewMode,
    required this.stepsBuilder,
    this.headerImage,
  });

  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final LearnCategory category;
  final LearnPreviewMode previewMode;

  /// Builds the ordered list of steps for the current interactive state.
  final List<LearnStep> Function(
    BuildContext context,
    LearnLessonState state,
    void Function(void Function()) updateState,
  ) stepsBuilder;

  /// Optional thumbnail/banner image attached to the lesson itself.
  final LearnImageMedia? headerImage;
}

/// Mutable interactive state shared across a lesson's steps so controls like
/// alignment pickers, color pickers, border radius pickers, or plugin results
/// update both the preview and code view live and carry forward across steps.
class LearnLessonState {
  int mainAxisIndex = 1;
  int crossAxisIndex = 1;

  // Reactive DartNative state (Signals) for the Container lesson so sliders
  // and text inputs update the preview directly without full-page callbacks.
  final Signal containerWidthSignal = signal(150.0);
  final Signal containerHeightSignal = signal(150.0);
  final Signal containerRadiusSignal = signal(12.0);
  final Signal containerBorderWidthSignal = signal(2.0);
  final Signal containerMarginSignal = signal(0.0);
  final Signal containerPaddingSignal = signal(16.0);
  final Signal containerFontSizeSignal = signal(16.0);
  final Signal containerTextSignal = signal('Hello');
  final Signal containerRevision = signal(0);

  void bumpContainerRevision() {
    containerRevision.value = (containerRevision.value as num).toInt() + 1;
  }

  // Shared Container lesson state (150x150 default carried across all 5 steps).
  double get containerWidth => (containerWidthSignal.value as num).toDouble();
  set containerWidth(double v) {
    containerWidthSignal.value = v;
    bumpContainerRevision();
  }

  double get containerHeight => (containerHeightSignal.value as num).toDouble();
  set containerHeight(double v) {
    containerHeightSignal.value = v;
    bumpContainerRevision();
  }

  int containerColorIndex = 0;
  Color? containerCustomColor;
  int containerRadiusIndex = 2;

  double get containerRadius => (containerRadiusSignal.value as num).toDouble();
  set containerRadius(double v) {
    containerRadiusSignal.value = v;
    bumpContainerRevision();
  }

  int containerBorderColorIndex = 0;
  Color? containerCustomBorderColor;

  double get containerBorderWidth =>
      (containerBorderWidthSignal.value as num).toDouble();
  set containerBorderWidth(double v) {
    containerBorderWidthSignal.value = v;
    bumpContainerRevision();
  }

  double get containerMargin => (containerMarginSignal.value as num).toDouble();
  set containerMargin(double v) {
    containerMarginSignal.value = v;
    bumpContainerRevision();
  }

  double get containerPadding =>
      (containerPaddingSignal.value as num).toDouble();
  set containerPadding(double v) {
    containerPaddingSignal.value = v;
    bumpContainerRevision();
  }

  int containerTextIndex = 0;

  String get containerText => containerTextSignal.value as String;
  set containerText(String v) {
    containerTextSignal.value = v;
    bumpContainerRevision();
  }

  double get containerFontSize =>
      (containerFontSizeSignal.value as num).toDouble();
  set containerFontSize(double v) {
    containerFontSizeSignal.value = v;
    bumpContainerRevision();
  }

  int containerTextColorIndex = 0;
  Color? containerCustomTextColor;
  int containerIconIndex = 0;
  int containerImageFitIndex = 0;

  // Row lesson state
  final Signal rowGapSignal = signal(8.0);
  final Signal rowRevision = signal(0);
  int rowMainAxisIndex = 1;
  int rowCrossAxisIndex = 1;
  double get rowGap => (rowGapSignal.value as num).toDouble();

  // Column lesson state
  final Signal colGapSignal = signal(10.0);
  final Signal colRevision = signal(0);
  int colMainAxisIndex = 1;
  int colCrossAxisIndex = 1;
  double get colGap => (colGapSignal.value as num).toDouble();

  // List lesson state
  final Signal listItemCountSignal = signal(12.0);
  final Signal listDividerThicknessSignal = signal(1.0);
  final Signal listPaddingSignal = signal(12.0);
  final Signal listRevision = signal(0);
  int listDividerColorIndex = 0;
  Color? listCustomDividerColor;
  int listScrollDirectionIndex = 0;
  double get listItemCount => (listItemCountSignal.value as num).toDouble();
  double get listDividerThickness =>
      (listDividerThicknessSignal.value as num).toDouble();
  double get listPadding => (listPaddingSignal.value as num).toDouble();

  // Grid List lesson state
  final Signal gridColumnsSignal = signal(3.0);
  final Signal gridCrossSpacingSignal = signal(12.0);
  final Signal gridMainSpacingSignal = signal(12.0);
  final Signal gridItemCountSignal = signal(12.0);
  final Signal gridCardRadiusSignal = signal(16.0);
  final Signal gridRevision = signal(0);
  int gridCardColorIndex = 0;
  Color? gridCustomCardColor;
  double get gridColumns => (gridColumnsSignal.value as num).toDouble();
  double get gridCrossSpacing =>
      (gridCrossSpacingSignal.value as num).toDouble();
  double get gridMainSpacing => (gridMainSpacingSignal.value as num).toDouble();
  double get gridItemCount => (gridItemCountSignal.value as num).toDouble();
  double get gridCardRadius => (gridCardRadiusSignal.value as num).toDouble();

  // Center lesson state
  final Signal centerTextSignal = signal('Centered');
  final Signal centerBoxHeightSignal = signal(140.0);
  final Signal centerRevision = signal(0);
  int centerColorIndex = 1;
  Color? centerCustomColor;
  String get centerText => centerTextSignal.value as String;
  double get centerBoxHeight => (centerBoxHeightSignal.value as num).toDouble();

  // Expanded lesson state
  final Signal expandedLeftFlexSignal = signal(1.0);
  final Signal expandedRightFlexSignal = signal(1.0);
  final Signal expandedGapSignal = signal(8.0);
  final Signal expandedRevision = signal(0);
  int expandedLeftColorIndex = 0;
  Color? expandedLeftCustomColor;
  int expandedRightColorIndex = 1;
  Color? expandedRightCustomColor;
  double get expandedLeftFlex =>
      (expandedLeftFlexSignal.value as num).toDouble();
  double get expandedRightFlex =>
      (expandedRightFlexSignal.value as num).toDouble();
  double get expandedGap => (expandedGapSignal.value as num).toDouble();

  // Padding lesson state
  final Signal padAllSignal = signal(20.0);
  final Signal padHorizontalSignal = signal(24.0);
  final Signal padVerticalSignal = signal(10.0);
  final Signal padTopSignal = signal(12.0);
  final Signal padRightSignal = signal(12.0);
  final Signal padBottomSignal = signal(16.0);
  final Signal padLeftSignal = signal(20.0);
  final Signal padTextSignal = signal('Padded Content');
  final Signal padRevision = signal(0);
  double get padAll => (padAllSignal.value as num).toDouble();
  double get padHorizontal => (padHorizontalSignal.value as num).toDouble();
  double get padVertical => (padVerticalSignal.value as num).toDouble();
  double get padTop => (padTopSignal.value as num).toDouble();
  double get padRight => (padRightSignal.value as num).toDouble();
  double get padBottom => (padBottomSignal.value as num).toDouble();
  double get padLeft => (padLeftSignal.value as num).toDouble();
  String get padText => padTextSignal.value as String;

  int expandedFlexIndex = 0;
  int paddingIndex = 1;
  int gridColumnsIndex = 0;
  String? selectedImagePath;
  String? storageValue;
  String? prefsValue;
  int prefsCounter = 0;
  String statusMessage = '';
  bool permissionGranted = false;
  bool isBusy = false;
}
