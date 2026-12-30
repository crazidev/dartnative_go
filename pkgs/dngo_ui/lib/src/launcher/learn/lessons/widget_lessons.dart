import 'dart:async';

import 'package:dartnative/dartnative.dart';
import 'package:native_bottomsheet/native_bottomsheet.dart';

import '../../../theme/host_ui_theme.dart';
import '../learn_models.dart';

const _mainAxisLabels = <String>[
  'start',
  'center',
  'end',
  'spaceBetween',
  'spaceEvenly',
];

const _mainAxisCode = <String>[
  'MainAxisAlignment.start',
  'MainAxisAlignment.center',
  'MainAxisAlignment.end',
  'MainAxisAlignment.spaceBetween',
  'MainAxisAlignment.spaceEvenly',
];

const _mainAxisValues = <MainAxisAlignment>[
  MainAxisAlignment.start,
  MainAxisAlignment.center,
  MainAxisAlignment.end,
  MainAxisAlignment.spaceBetween,
  MainAxisAlignment.spaceEvenly,
];

const _crossAxisLabels = <String>['start', 'center', 'end'];

const _crossAxisCode = <String>[
  'CrossAxisAlignment.start',
  'CrossAxisAlignment.center',
  'CrossAxisAlignment.end',
];

const _crossAxisValues = <CrossAxisAlignment>[
  CrossAxisAlignment.start,
  CrossAxisAlignment.center,
  CrossAxisAlignment.end,
];

const _axisLabels = <String>['vertical', 'horizontal'];
const _axisCode = <String>['Axis.vertical', 'Axis.horizontal'];
const _axisValues = <Axis>[Axis.vertical, Axis.horizontal];

List<LearnLesson> buildWidgetLessons() {
  return [
    _containerLesson(),
    _rowLesson(),
    _columnLesson(),
    _listLesson(),
    _gridLesson(),
    _centerLesson(),
    _expandedLesson(),
    _paddingLesson(),
  ];
}

const _cColorNames = <String>[
  'blue',
  'green',
  'amber',
  'purple',
  'red',
  'black',
  'white',
];
const _cColorValues = <Color>[
  Color(0xFF3B82F6),
  Color(0xFF22C55E),
  Color(0xFFF59E0B),
  Color(0xFFA855F7),
  Color(0xFFEF4444),
  Color(0xFF000000),
  Color(0xFFFFFFFF),
];

const _cBorderColorNames = <String>[
  'white',
  'blue',
  'green',
  'amber',
  'purple',
  'red',
  'black',
];
const _cBorderColorValues = <Color>[
  Color(0xFFFFFFFF),
  Color(0xFF3B82F6),
  Color(0xFF22C55E),
  Color(0xFFF59E0B),
  Color(0xFFA855F7),
  Color(0xFFEF4444),
  Color(0xFF000000),
];

const _cTextColorNames = <String>[
  'white',
  'black',
  'amber',
  'cyan',
  'blue',
  'green',
  'red',
];
const _cTextColorValues = <Color>[
  Color(0xFFFFFFFF),
  Color(0xFF000000),
  Color(0xFFF59E0B),
  Color(0xFF22D3EE),
  Color(0xFF3B82F6),
  Color(0xFF22C55E),
  Color(0xFFEF4444),
];

const _cIconNames = <String>['star', 'heart', 'bolt', 'check'];
const _cIconValues = <IconData>[
  CupertinoIcons.star_fill,
  CupertinoIcons.heart_fill,
  CupertinoIcons.bolt_fill,
  CupertinoIcons.checkmark_circle_fill,
];

const _cFitNames = <String>['cover', 'contain', 'fill'];
const _cFitValues = <BoxFit>[BoxFit.cover, BoxFit.contain, BoxFit.fill];

const _cColorHexLabels = <String>[
  '#3B82F6',
  '#22C55E',
  '#F59E0B',
  '#A855F7',
  '#EF4444',
  '#000000',
  '#FFFFFF',
];

const _cBorderColorHexLabels = <String>[
  '#FFFFFF',
  '#3B82F6',
  '#22C55E',
  '#F59E0B',
  '#A855F7',
  '#EF4444',
  '#000000',
];

const _cTextColorHexLabels = <String>[
  '#FFFFFF',
  '#000000',
  '#F59E0B',
  '#22D3EE',
  '#3B82F6',
  '#22C55E',
  '#EF4444',
];

void _openNumberSheet({
  required BuildContext context,
  required String title,
  required String description,
  required Signal valueSignal,
  required Signal revisionSignal,
  required double min,
  required double max,
  required double step,
  String suffix = 'px',
  required VoidCallback onCommit,
}) {
  final theme = context.theme;
  showBottomSheet(
    context,
    detents: const [DNSheetDetent.contentFit],
    initialDetent: DNSheetDetent.contentFit,
    showGrabber: true,
    cornerRadius: isIOS26 ? null : 30,
    backgroundColor: isIOS26 ? null : theme.popover,
    builder: (sheetCtx, controller) => _NumberSliderSheet(
      title: title,
      description: description,
      valueSignal: valueSignal,
      revisionSignal: revisionSignal,
      min: min,
      max: max,
      step: step,
      suffix: suffix,
      onCommit: onCommit,
    ),
  );
}

void _openColorSheet({
  required BuildContext context,
  required String title,
  required String description,
  required List<String> names,
  required List<String> hexLabels,
  required List<Color> values,
  required int initialIndex,
  required Color? initialCustomColor,
  required void Function(int index) onSelect,
  required void Function(Color color) onPickCustom,
}) {
  final theme = context.theme;
  showBottomSheet(
    context,
    detents: const [DNSheetDetent.contentFit],
    initialDetent: DNSheetDetent.contentFit,
    showGrabber: true,
    cornerRadius: isIOS26 ? null : 30,
    backgroundColor: isIOS26 ? null : theme.popover,
    builder: (sheetCtx, controller) => _ColorListSheet(
      title: title,
      description: description,
      names: names,
      hexLabels: hexLabels,
      values: values,
      initialIndex: initialIndex,
      initialCustomColor: initialCustomColor,
      onSelect: onSelect,
      onPickCustom: onPickCustom,
    ),
  );
}

void _openOptionSheet({
  required BuildContext context,
  required String title,
  required String description,
  String? enumName,
  required List<String> labels,
  required int initialIndex,
  List<IconData>? icons,
  required void Function(int index) onSelect,
}) {
  final theme = context.theme;
  showBottomSheet(
    context,
    detents: const [DNSheetDetent.contentFit],
    initialDetent: DNSheetDetent.contentFit,
    showGrabber: true,
    cornerRadius: isIOS26 ? null : 30,
    backgroundColor: isIOS26 ? null : theme.popover,
    builder: (sheetCtx, controller) => _ScrollOptionSheet(
      title: title,
      description: description,
      enumName: enumName,
      labels: labels,
      initialIndex: initialIndex,
      icons: icons,
      onSelect: onSelect,
    ),
  );
}

void _openTextSheet({
  required BuildContext context,
  required String title,
  required String description,
  required Signal textSignal,
  required Signal revisionSignal,
  String hintText = 'Enter text...',
  List<String> presets = const [],
  required VoidCallback onCommit,
}) {
  final theme = context.theme;
  showBottomSheet(
    context,
    detents: const [DNSheetDetent.contentFit],
    initialDetent: DNSheetDetent.contentFit,
    showGrabber: true,
    cornerRadius: isIOS26 ? null : 30,
    backgroundColor: isIOS26 ? null : theme.popover,
    builder: (sheetCtx, controller) => _TextInputSheet(
      title: title,
      description: description,
      textSignal: textSignal,
      revisionSignal: revisionSignal,
      hintText: hintText,
      presets: presets,
      onCommit: onCommit,
      onSubmitted: () => controller.dismiss(),
    ),
  );
}

void _openContainerValuePicker(
  BuildContext context,
  String editKey,
  LearnLessonState state,
  void Function(void Function()) updateState,
) {
  final theme = context.theme;

  // Number slider + stepper sheets backed directly by DartNative Signal state
  void openNumber({
    required String title,
    required String description,
    required Signal valueSignal,
    required double min,
    required double max,
    required double step,
    String suffix = 'px',
  }) {
    showBottomSheet(
      context,
      detents: const [DNSheetDetent.contentFit],
      initialDetent: DNSheetDetent.contentFit,
      showGrabber: true,
      cornerRadius: isIOS26 ? null : 30,
      backgroundColor: isIOS26 ? null : theme.popover,
      builder: (sheetCtx, controller) => _NumberSliderSheet(
        title: title,
        description: description,
        valueSignal: valueSignal,
        revisionSignal: state.containerRevision,
        min: min,
        max: max,
        step: step,
        suffix: suffix,
        onCommit: () => updateState(() {}),
      ),
    );
  }

  // Vertical color list sheets with native showColorPicker option
  void openColor({
    required String title,
    required String description,
    required List<String> names,
    required List<String> hexLabels,
    required List<Color> values,
    required int initialIndex,
    required Color? initialCustomColor,
    required void Function(int index) onSelect,
    required void Function(Color color) onPickCustom,
  }) {
    showBottomSheet(
      context,
      detents: const [DNSheetDetent.contentFit],
      initialDetent: DNSheetDetent.contentFit,
      showGrabber: true,
      cornerRadius: isIOS26 ? null : 30,
      backgroundColor: isIOS26 ? null : theme.popover,
      builder: (sheetCtx, controller) => _ColorListSheet(
        title: title,
        description: description,
        names: names,
        hexLabels: hexLabels,
        values: values,
        initialIndex: initialIndex,
        initialCustomColor: initialCustomColor,
        onSelect: (i) => updateState(() => onSelect(i)),
        onPickCustom: (c) => updateState(() => onPickCustom(c)),
      ),
    );
  }

  // Scrollable option list
  void openOptions({
    required String title,
    required String description,
    required List<String> labels,
    required int initialIndex,
    List<IconData>? icons,
    required void Function(int index) onSelect,
  }) {
    showBottomSheet(
      context,
      detents: const [DNSheetDetent.contentFit],
      initialDetent: DNSheetDetent.contentFit,
      showGrabber: true,
      cornerRadius: isIOS26 ? null : 30,
      backgroundColor: isIOS26 ? null : theme.popover,
      builder: (sheetCtx, controller) => _ScrollOptionSheet(
        title: title,
        description: description,
        labels: labels,
        initialIndex: initialIndex,
        icons: icons,
        onSelect: (i) => updateState(() => onSelect(i)),
      ),
    );
  }

  // Centered text input sheet backed directly by DartNative Signal state
  void openText({
    required String title,
    required String description,
    required Signal textSignal,
    String hintText = 'Enter text...',
    List<String> presets = const [],
  }) {
    showBottomSheet(
      context,
      detents: const [DNSheetDetent.contentFit],
      initialDetent: DNSheetDetent.contentFit,
      showGrabber: true,
      cornerRadius: isIOS26 ? null : 30,
      backgroundColor: isIOS26 ? null : theme.popover,
      builder: (sheetCtx, controller) => _TextInputSheet(
        title: title,
        description: description,
        textSignal: textSignal,
        revisionSignal: state.containerRevision,
        hintText: hintText,
        presets: presets,
        onCommit: () => updateState(() {}),
        onSubmitted: () => controller.dismiss(),
      ),
    );
  }

  switch (editKey) {
    case 'width':
      openNumber(
        title: 'Edit Width',
        description: 'Slide or use - / + to change the container width.',
        valueSignal: state.containerWidthSignal,
        min: 80,
        max: 240,
        step: 10,
      );
    case 'height':
      openNumber(
        title: 'Edit Height',
        description: 'Slide or use - / + to change the container height.',
        valueSignal: state.containerHeightSignal,
        min: 80,
        max: 240,
        step: 10,
      );
    case 'radius':
      openNumber(
        title: 'Edit Border Radius',
        description: 'Slide or step to adjust how rounded the corners are.',
        valueSignal: state.containerRadiusSignal,
        min: 0,
        max: 100,
        step: 4,
      );
    case 'borderWidth':
      openNumber(
        title: 'Edit Border Width',
        description: 'Slide or step to adjust the border thickness.',
        valueSignal: state.containerBorderWidthSignal,
        min: 0,
        max: 10,
        step: 1,
      );
    case 'margin':
      openNumber(
        title: 'Edit Margin',
        description: 'Slide or step to change the outer spacing.',
        valueSignal: state.containerMarginSignal,
        min: 0,
        max: 32,
        step: 4,
      );
    case 'padding':
      openNumber(
        title: 'Edit Padding',
        description: 'Slide or step to change the inner spacing.',
        valueSignal: state.containerPaddingSignal,
        min: 0,
        max: 36,
        step: 4,
      );
    case 'fontSize':
      openNumber(
        title: 'Edit Font Size',
        description: 'Slide or step to resize the text inside the container.',
        valueSignal: state.containerFontSizeSignal,
        min: 10,
        max: 32,
        step: 2,
      );
    case 'color':
      openColor(
        title: 'Change Background Color',
        description: 'Select a preset or pick any custom color.',
        names: _cColorNames,
        hexLabels: _cColorHexLabels,
        values: _cColorValues,
        initialIndex: state.containerColorIndex,
        initialCustomColor: state.containerCustomColor,
        onSelect: (i) {
          state.containerColorIndex = i;
          state.containerCustomColor = null;
        },
        onPickCustom: (c) => state.containerCustomColor = c,
      );
    case 'borderColor':
      openColor(
        title: 'Change Border Color',
        description: 'Select a preset or pick any custom border color.',
        names: _cBorderColorNames,
        hexLabels: _cBorderColorHexLabels,
        values: _cBorderColorValues,
        initialIndex: state.containerBorderColorIndex,
        initialCustomColor: state.containerCustomBorderColor,
        onSelect: (i) {
          state.containerBorderColorIndex = i;
          state.containerCustomBorderColor = null;
        },
        onPickCustom: (c) => state.containerCustomBorderColor = c,
      );
    case 'textColor':
      openColor(
        title: 'Change Text Color',
        description: 'Select a preset or pick any custom text color.',
        names: _cTextColorNames,
        hexLabels: _cTextColorHexLabels,
        values: _cTextColorValues,
        initialIndex: state.containerTextColorIndex,
        initialCustomColor: state.containerCustomTextColor,
        onSelect: (i) {
          state.containerTextColorIndex = i;
          state.containerCustomTextColor = null;
        },
        onPickCustom: (c) => state.containerCustomTextColor = c,
      );
    case 'text':
      openText(
        title: 'Edit Text',
        description: 'Pick a preset or type your own text inside.',
        textSignal: state.containerTextSignal,
        hintText: 'Hello',
        presets: const ['Hello', 'DartNative', 'Box', 'Card'],
      );
    case 'icon':
      openOptions(
        title: 'Choose Icon',
        description: 'Scroll and tap an icon to display inside.',
        labels: _cIconNames,
        icons: _cIconValues,
        initialIndex: state.containerIconIndex,
        onSelect: (i) => state.containerIconIndex = i,
      );
    case 'imageFit':
      openOptions(
        title: 'Change BoxFit',
        description: 'Scroll and tap how the image fits its bounds.',
        labels: _cFitNames,
        initialIndex: state.containerImageFitIndex,
        onSelect: (i) => state.containerImageFitIndex = i,
      );
  }
}

class _SignalBuilder extends StatefulWidget {
  const _SignalBuilder({
    required this.signal,
    required this.builder,
  });

  final Signal signal;
  final Widget Function(BuildContext context) builder;

  @override
  State<_SignalBuilder> createState() => _SignalBuilderState();
}

class _SignalBuilderState extends State<_SignalBuilder> {
  VoidCallback? _disposeEffect;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  void _subscribe() {
    _disposeEffect?.call();
    _initialized = false;
    _disposeEffect = effect(() {
      // Read value to track dependency in DartNative Signal graph.
      widget.signal.value;
      if (_initialized && mounted) {
        setState(() {});
      }
      _initialized = true;
    });
  }

  @override
  void didUpdateWidget(covariant _SignalBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.signal != widget.signal) {
      _subscribe();
    }
  }

  @override
  void dispose() {
    _disposeEffect?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

class _NumberSliderSheet extends StatefulWidget {
  const _NumberSliderSheet({
    required this.title,
    required this.description,
    required this.valueSignal,
    required this.revisionSignal,
    required this.min,
    required this.max,
    required this.step,
    required this.suffix,
    required this.onCommit,
  });

  final String title;
  final String description;
  final Signal valueSignal;
  final Signal revisionSignal;
  final double min;
  final double max;
  final double step;
  final String suffix;
  final VoidCallback onCommit;

  @override
  State<_NumberSliderSheet> createState() => _NumberSliderSheetState();
}

class _NumberSliderSheetState extends State<_NumberSliderSheet> {
  double _read() => (widget.valueSignal.value as num).toDouble();

  void _setValue(double next, {bool commit = false}) {
    final clamped = next.clamp(widget.min, widget.max).roundToDouble();
    final current = _read();
    if (clamped != current) {
      widget.valueSignal.value = clamped;
      widget.revisionSignal.value =
          (widget.revisionSignal.value as num).toInt() + 1;
    }
    if (commit) {
      widget.onCommit();
    }
  }

  @override
  void dispose() {
    widget.onCommit();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 30, 22, 30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            widget.title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: theme.foreground,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            widget.description,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              color: theme.mutedForeground,
            ),
          ),
          const SizedBox(height: 30),
          _SignalBuilder(
            signal: widget.valueSignal,
            builder: (ctx) {
              final value = _read().clamp(widget.min, widget.max);
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Live centered value readout
                  Text(
                    '${value.round()}${widget.suffix}',
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.w700,
                      color: theme.foreground,
                    ),
                  ),
                  const SizedBox(height: 18),
                  // Centered slider with min / max labels
                  Row(
                    children: [
                      Text(
                        '${widget.min.toInt()}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: theme.mutedForeground,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Slider(
                          value: value,
                          min: widget.min,
                          max: widget.max,
                          activeColor: theme.foreground,
                          inactiveColor: theme.border,
                          onChanged: (next) => _setValue(next),
                          onChangeEnd: (finalVal) =>
                              _setValue(finalVal, commit: true),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${widget.max.toInt()}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: theme.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  // Centered stepper controls
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _StepperButton(
                        icon: CupertinoIcons.minus,
                        enabled: value - widget.step >= widget.min,
                        onTap: () =>
                            _setValue(value - widget.step, commit: true),
                      ),
                      const SizedBox(width: 24),
                      Text(
                        'Step ${widget.step.toInt()}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: theme.mutedForeground,
                        ),
                      ),
                      const SizedBox(width: 24),
                      _StepperButton(
                        icon: CupertinoIcons.plus,
                        enabled: value + widget.step <= widget.max,
                        onTap: () =>
                            _setValue(value + widget.step, commit: true),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _StepperButton extends StatelessWidget {
  const _StepperButton({
    required this.icon,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onTap : null,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: theme.secondary,
          shape: BoxShape.circle,
          border: Border.all(color: theme.border, width: 1),
        ),
        child: Center(
          child: Icon(
            icon,
            size: 18,
            color: enabled
                ? theme.foreground
                : theme.mutedForeground.withValues(alpha: 0.4),
          ),
        ),
      ),
    );
  }
}

String _formatHex(Color c) {
  final r = (c.r * 255).round().toRadixString(16).padLeft(2, '0').toUpperCase();
  final g = (c.g * 255).round().toRadixString(16).padLeft(2, '0').toUpperCase();
  final b = (c.b * 255).round().toRadixString(16).padLeft(2, '0').toUpperCase();
  return '#$r$g$b';
}

String _colorCodeExpr(Color? custom, String presetName) {
  if (custom == null) return 'Color.$presetName';
  final hex = _formatHex(custom).substring(1);
  return 'Color(0xFF$hex)';
}

class _ColorListSheet extends StatefulWidget {
  const _ColorListSheet({
    required this.title,
    required this.description,
    required this.names,
    required this.hexLabels,
    required this.values,
    required this.initialIndex,
    required this.initialCustomColor,
    required this.onSelect,
    required this.onPickCustom,
  });

  final String title;
  final String description;
  final List<String> names;
  final List<String> hexLabels;
  final List<Color> values;
  final int initialIndex;
  final Color? initialCustomColor;
  final void Function(int index) onSelect;
  final void Function(Color color) onPickCustom;

  @override
  State<_ColorListSheet> createState() => _ColorListSheetState();
}

class _ColorListSheetState extends State<_ColorListSheet> {
  late int _selected;
  Color? _customColor;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialIndex;
    _customColor = widget.initialCustomColor;
  }

  Future<void> _launchColorPicker() async {
    final seed = _customColor ?? widget.values[_selected];
    final picked = await showColorPicker(
      context: context,
      initialColor: seed,
      supportsAlpha: false,
      title: widget.title,
      onChanged: (c) {
        if (mounted) {
          setState(() => _customColor = c);
        }
        widget.onPickCustom(c);
      },
    );
    if (picked != null && mounted) {
      setState(() => _customColor = picked);
      widget.onPickCustom(picked);
    }
  }

  bool _isLight(Color c) => (c.r * 0.299 + c.g * 0.587 + c.b * 0.114) > 0.6;

  Widget _buildSwatchCircle({
    required BuildContext context,
    required Color color,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final theme = context.theme;
    final checkColor = _isLight(color)
        ? const Color(0xFF000000)
        : const Color(0xFFFFFFFF);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 56,
        height: 56,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: isSelected ? theme.foreground : const Color(0x00000000),
            width: 2.5,
          ),
        ),
        child: Container(
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              color: theme.border,
              width: 1,
            ),
          ),
          child: Opacity(
            opacity: isSelected ? 1.0 : 0.0,
            child: Center(
              child: Icon(
                CupertinoIcons.checkmark,
                size: 20,
                color: checkColor,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPickerCircle(BuildContext context, bool hasCustom) {
    final theme = context.theme;
    final iconColor = hasCustom
        ? (_isLight(_customColor!)
              ? const Color(0xFF000000)
              : const Color(0xFFFFFFFF))
        : const Color(0xFFFFFFFF);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _launchColorPicker,
      child: Container(
        width: 56,
        height: 56,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: hasCustom ? theme.foreground : const Color(0x00000000),
            width: 2.5,
          ),
        ),
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: hasCustom
                ? null
                : const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFFEF4444),
                      Color(0xFFF59E0B),
                      Color(0xFF22C55E),
                      Color(0xFF3B82F6),
                      Color(0xFFA855F7),
                    ],
                  ),
            color: _customColor,
            border: Border.all(
              color: theme.border,
              width: 1,
            ),
          ),
          child: Center(
            child: Icon(
              CupertinoIcons.eyedropper,
              size: 20,
              color: iconColor,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final hasCustom = _customColor != null;
    final firstRowCount = widget.values.length < 4 ? widget.values.length : 4;
    final secondRowStart = firstRowCount;
    final secondRowCount = widget.values.length > secondRowStart
        ? (widget.values.length - secondRowStart > 3
              ? 3
              : widget.values.length - secondRowStart)
        : 0;
    final activeLabel = hasCustom
        ? 'Custom · ${_formatHex(_customColor!)}'
        : '${widget.names[_selected]} · ${widget.hexLabels[_selected]}';

    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 30, 22, 30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            widget.title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: theme.foreground,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            widget.description,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              color: theme.mutedForeground,
            ),
          ),
          const SizedBox(height: 30),
          // Row 1: 4 color circles
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (int i = 0; i < firstRowCount; i++) ...[
                if (i > 0) const SizedBox(width: 14),
                _buildSwatchCircle(
                  context: context,
                  color: widget.values[i],
                  isSelected: !hasCustom && i == _selected,
                  onTap: () {
                    setState(() {
                      _selected = i;
                      _customColor = null;
                    });
                    widget.onSelect(i);
                  },
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          // Row 2: 3 color circles + color picker icon centered
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (int i = 0; i < secondRowCount; i++) ...[
                if (i > 0) const SizedBox(width: 14),
                _buildSwatchCircle(
                  context: context,
                  color: widget.values[secondRowStart + i],
                  isSelected: !hasCustom && (secondRowStart + i) == _selected,
                  onTap: () {
                    final idx = secondRowStart + i;
                    setState(() {
                      _selected = idx;
                      _customColor = null;
                    });
                    widget.onSelect(idx);
                  },
                ),
              ],
              if (secondRowCount > 0) const SizedBox(width: 14),
              _buildPickerCircle(context, hasCustom),
            ],
          ),
          const SizedBox(height: 18),
          Text(
            activeLabel,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: theme.mutedForeground,
            ),
          ),
        ],
      ),
    );
  }
}

class _ScrollOptionSheet extends StatefulWidget {
  const _ScrollOptionSheet({
    required this.title,
    required this.description,
    this.enumName,
    required this.labels,
    required this.initialIndex,
    this.icons,
    required this.onSelect,
  });

  final String title;
  final String description;
  final String? enumName;
  final List<String> labels;
  final int initialIndex;
  final List<IconData>? icons;
  final void Function(int index) onSelect;

  @override
  State<_ScrollOptionSheet> createState() => _ScrollOptionSheetState();
}

class _ScrollOptionSheetState extends State<_ScrollOptionSheet> {
  late final Signal _selectedSignal = signal(widget.initialIndex);

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final hasEnum = widget.enumName != null && widget.enumName!.isNotEmpty;

    return _SignalBuilder(
      signal: _selectedSignal,
      builder: (_) {
        final selected = _selectedSignal.value as int;
        final activeLabel = hasEnum
            ? '${widget.enumName}.${widget.labels[selected]}'
            : '.${widget.labels[selected]}';

        return Padding(
          padding: const EdgeInsets.fromLTRB(22, 30, 22, 30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (hasEnum) ...[
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: theme.secondary,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: theme.border, width: 1),
                  ),
                  child: Text(
                    widget.enumName!,
                    style: TextStyle(
                      fontFamily: 'Menlo',
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: theme.mutedForeground,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Text(
                widget.title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  color: theme.foreground,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.description,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: theme.mutedForeground,
                ),
              ),
              const SizedBox(height: 30),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (int i = 0; i < widget.labels.length; i++)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          _selectedSignal.value = i;
                          widget.onSelect(i);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: i == selected
                                ? theme.foreground
                                : theme.secondary,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: i == selected
                                  ? theme.foreground
                                  : theme.border,
                              width: 1,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.icons != null) ...[
                                Icon(
                                  widget.icons![i],
                                  size: 16,
                                  color: i == selected
                                      ? theme.background
                                      : theme.mutedForeground,
                                ),
                                const SizedBox(width: 6),
                              ],
                              Text(
                                '.${widget.labels[i]}',
                                style: TextStyle(
                                  fontFamily: 'Menlo',
                                  fontSize: 13.5,
                                  fontWeight: i == selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: i == selected
                                      ? theme.background
                                      : theme.foreground,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Text(
                activeLabel,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Menlo',
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: theme.mutedForeground,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TextInputSheet extends StatefulWidget {
  const _TextInputSheet({
    required this.title,
    required this.description,
    required this.textSignal,
    required this.revisionSignal,
    required this.hintText,
    required this.presets,
    required this.onCommit,
    required this.onSubmitted,
  });

  final String title;
  final String description;
  final Signal textSignal;
  final Signal revisionSignal;
  final String hintText;
  final List<String> presets;
  final VoidCallback onCommit;
  final VoidCallback onSubmitted;

  @override
  State<_TextInputSheet> createState() => _TextInputSheetState();
}

class _TextInputSheetState extends State<_TextInputSheet> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  bool _hasFocus = false;
  late String _currentText;

  @override
  void initState() {
    super.initState();
    _currentText = widget.textSignal.value as String;
    _controller = TextEditingController(text: _currentText);
    _focusNode = FocusNode();
    _focusNode.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (mounted) {
      setState(() => _hasFocus = _focusNode.hasFocus);
    }
  }

  void _setText(String value) {
    setState(() => _currentText = value);
    if (widget.textSignal.value != value) {
      widget.textSignal.value = value;
      widget.revisionSignal.value =
          (widget.revisionSignal.value as num).toInt() + 1;
    }
  }

  void _selectPreset(String word) {
    _controller.text = word;
    _controller.selection = TextSelection.collapsed(offset: word.length);
    _setText(word);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _controller.dispose();
    widget.onCommit();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final keyboardVisible = MediaQuery.of(context).viewInsets.bottom > 0;
    final compactBottom = _hasFocus || keyboardVisible;

    return AnimatedPadding(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      padding: EdgeInsets.fromLTRB(22, 30, 22, compactBottom ? 10 : 30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            widget.title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w700,
              color: theme.foreground,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            widget.description,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              color: theme.mutedForeground,
            ),
          ),
          const SizedBox(height: 30),
          if (widget.presets.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final word in widget.presets)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _selectPreset(word),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: _currentText == word
                              ? theme.foreground
                              : theme.secondary,
                          borderRadius: BorderRadius.circular(100),
                          border: Border.all(
                            color: _currentText == word
                                ? theme.foreground
                                : theme.border,
                            width: 1,
                          ),
                        ),
                        child: Text(
                          word,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _currentText == word
                                ? theme.background
                                : theme.foreground,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          Container(
            decoration: BoxDecoration(
              color: theme.secondary,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: _hasFocus ? theme.foreground : theme.border,
                width: _hasFocus ? 1.5 : 1,
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: theme.foreground,
              ),
              decoration: InputDecoration(
                hintText: widget.hintText,
                hintStyle: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w500,
                  color: theme.mutedForeground,
                ),
                border: InputBorder.none,
              ),
              onChanged: _setText,
              onSubmitted: (_) {
                _focusNode.unfocus();
                widget.onCommit();
                widget.onSubmitted();
              },
            ),
          ),
        ],
      ),
    );
  }
}

LearnLesson _containerLesson() {
  return LearnLesson(
    id: 'container',
    title: 'Container',
    subtitle: 'Box model, decoration, text, icon, and image',
    icon: CupertinoIcons.square_fill,
    category: LearnCategory.widgets,
    previewMode: LearnPreviewMode.splitView,
    stepsBuilder: (context, state, updateState) {
      final w = state.containerWidth;
      final h = state.containerHeight;
      final bgColor =
          state.containerCustomColor ?? _cColorValues[state.containerColorIndex];
      final bgCode = _colorCodeExpr(
        state.containerCustomColor,
        _cColorNames[state.containerColorIndex],
      );
      final radius = state.containerRadius;
      final radiusName = '${radius.round()}';
      final borderColor = state.containerCustomBorderColor ??
          _cBorderColorValues[state.containerBorderColorIndex];
      final borderColorCode = _colorCodeExpr(
        state.containerCustomBorderColor,
        _cBorderColorNames[state.containerBorderColorIndex],
      );
      final borderWidth = state.containerBorderWidth;
      final margin = state.containerMargin;
      final padding = state.containerPadding;
      final label = state.containerText;
      final fontSize = state.containerFontSize;
      final textColor = state.containerCustomTextColor ??
          _cTextColorValues[state.containerTextColorIndex];
      final textColorCode = _colorCodeExpr(
        state.containerCustomTextColor,
        _cTextColorNames[state.containerTextColorIndex],
      );
      final iconData = _cIconValues[state.containerIconIndex];
      final iconName = _cIconNames[state.containerIconIndex];
      final imageFit = _cFitValues[state.containerImageFitIndex];
      final imageFitName = _cFitNames[state.containerImageFitIndex];

      final keySuffix =
          '${state.containerCustomColor != null ? _formatHex(state.containerCustomColor!) : ''}_'
          '${state.containerCustomBorderColor != null ? _formatHex(state.containerCustomBorderColor!) : ''}_'
          '${state.containerCustomTextColor != null ? _formatHex(state.containerCustomTextColor!) : ''}_'
          '${w.round()}_${h.round()}_${state.containerColorIndex}_${radius.round()}_${state.containerBorderColorIndex}_${borderWidth.round()}_${margin.round()}_${padding.round()}_${label}_${fontSize.round()}_${state.containerTextColorIndex}_${state.containerIconIndex}_${state.containerImageFitIndex}';

      void handleEdit(BuildContext ctx, String key) {
        _openContainerValuePicker(ctx, key, state, updateState);
      }

      Widget buildBox({
        bool decorated = false,
        bool withSpacing = false,
        Widget? child,
        Widget Function(BuildContext)? childBuilder,
      }) {
        return _SignalBuilder(
          signal: state.containerRevision,
          builder: (ctx) {
            final liveW = state.containerWidth;
            final liveH = state.containerHeight;
            final liveRadius = state.containerRadius;
            final liveBorderWidth = state.containerBorderWidth;
            final liveMargin = state.containerMargin;
            final livePadding = state.containerPadding;
            final liveChild = childBuilder != null ? childBuilder(ctx) : child;

            final inner = AnimatedContainer(
              duration: const Duration(milliseconds: 16),
              curve: Curves.linear,
              width: liveW,
              height: liveH,
              padding: withSpacing
                  ? EdgeInsets.all(livePadding)
                  : EdgeInsets.zero,
              decoration: decorated
                  ? BoxDecoration(
                      color: bgColor,
                      borderRadius: BorderRadius.circular(liveRadius),
                      border: liveBorderWidth > 0
                          ? Border.all(
                              color: borderColor,
                              width: liveBorderWidth,
                            )
                          : null,
                    )
                  : BoxDecoration(color: bgColor),
              child: liveChild,
            );

            if (withSpacing && liveMargin > 0) {
              return Center(
                child: Container(
                  padding: EdgeInsets.all(liveMargin),
                  decoration: BoxDecoration(
                    color: const Color(0x22F59E0B),
                    borderRadius: BorderRadius.circular(
                      liveRadius > 0 ? liveRadius + 4 : 6,
                    ),
                  ),
                  child: inner,
                ),
              );
            }
            return Center(child: inner);
          },
        );
      }

      return [
        // Step 1: Container (size & color)
        LearnStep(
          title: 'Container',
          description:
              'Tap any highlighted value below to edit width, height, and color.',
          stepKey: 'c1_$keySuffix',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Container('),
            LearnCodeLine(
              '  width: ${w.toInt()},',
              editable: true,
              editKey: 'width',
            ),
            LearnCodeLine(
              '  height: ${h.toInt()},',
              editable: true,
              editKey: 'height',
            ),
            LearnCodeLine(
              '  color: $bgCode,',
              editable: true,
              editKey: 'color',
            ),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (ctx) => buildBox(),
        ),

        // Step 2: Container Decoration (borderRadius + border)
        LearnStep(
          title: 'Decoration',
          description:
              'Move color into BoxDecoration and add border radius and border.',
          stepKey: 'c2_$keySuffix',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Container('),
            LearnCodeLine(
              '  width: ${w.toInt()},',
              editable: true,
              editKey: 'width',
            ),
            LearnCodeLine(
              '  height: ${h.toInt()},',
              editable: true,
              editKey: 'height',
            ),
            const LearnCodeLine(
              '  decoration: BoxDecoration(',
              kind: LearnLineKind.added,
            ),
            LearnCodeLine(
              '    color: $bgCode,',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'color',
            ),
            LearnCodeLine(
              '    borderRadius: BorderRadius.circular($radiusName),',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'radius',
            ),
            const LearnCodeLine(
              '    border: Border.all(',
              kind: LearnLineKind.added,
            ),
            LearnCodeLine(
              '      color: $borderColorCode,',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'borderColor',
            ),
            LearnCodeLine(
              '      width: ${borderWidth.toInt()},',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'borderWidth',
            ),
            const LearnCodeLine('    ),', kind: LearnLineKind.added),
            const LearnCodeLine('  ),', kind: LearnLineKind.added),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (ctx) => buildBox(decorated: true),
        ),

        // Step 3: With Text (no margin or padding)
        LearnStep(
          title: 'With Text',
          description:
              'Add a centered Text child and edit its label, size, and color.',
          stepKey: 'c3_$keySuffix',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Container('),
            LearnCodeLine(
              '  width: ${w.toInt()},',
              editable: true,
              editKey: 'width',
            ),
            LearnCodeLine(
              '  height: ${h.toInt()},',
              editable: true,
              editKey: 'height',
            ),
            const LearnCodeLine('  decoration: BoxDecoration('),
            LearnCodeLine(
              '    color: $bgCode,',
              editable: true,
              editKey: 'color',
            ),
            LearnCodeLine(
              '    borderRadius: BorderRadius.circular($radiusName),',
              editable: true,
              editKey: 'radius',
            ),
            const LearnCodeLine('  ),'),
            const LearnCodeLine('  child: Center(', kind: LearnLineKind.added),
            const LearnCodeLine('    child: Text(', kind: LearnLineKind.added),
            LearnCodeLine(
              "      '$label',",
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'text',
            ),
            const LearnCodeLine(
              '      style: TextStyle(',
              kind: LearnLineKind.added,
            ),
            LearnCodeLine(
              '        fontSize: ${fontSize.toInt()},',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'fontSize',
            ),
            LearnCodeLine(
              '        color: $textColorCode,',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'textColor',
            ),
            const LearnCodeLine('      ),', kind: LearnLineKind.added),
            const LearnCodeLine('    ),', kind: LearnLineKind.added),
            const LearnCodeLine('  ),', kind: LearnLineKind.added),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (ctx) => buildBox(
            decorated: true,
            childBuilder: (_) => Center(
              child: Text(
                state.containerText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: state.containerFontSize,
                  fontWeight: FontWeight.w600,
                  color: textColor,
                ),
              ),
            ),
          ),
        ),

        // Step 4: Container with Icon (Center only, with margin & padding)
        LearnStep(
          title: 'With Icon',
          description:
              'Center an Icon inside the Container with outer margin and inner padding.',
          stepKey: 'c4_$keySuffix',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Container('),
            LearnCodeLine(
              '  width: ${w.toInt()},',
              editable: true,
              editKey: 'width',
            ),
            LearnCodeLine(
              '  height: ${h.toInt()},',
              editable: true,
              editKey: 'height',
            ),
            LearnCodeLine(
              '  margin: EdgeInsets.all(${margin.toInt()}),',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'margin',
            ),
            LearnCodeLine(
              '  padding: EdgeInsets.all(${padding.toInt()}),',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'padding',
            ),
            const LearnCodeLine('  decoration: BoxDecoration('),
            LearnCodeLine(
              '    color: $bgCode,',
              editable: true,
              editKey: 'color',
            ),
            LearnCodeLine(
              '    borderRadius: BorderRadius.circular($radiusName),',
              editable: true,
              editKey: 'radius',
            ),
            const LearnCodeLine('  ),'),
            const LearnCodeLine('  child: Center('),
            const LearnCodeLine('    child: Icon(', kind: LearnLineKind.added),
            LearnCodeLine(
              '      CupertinoIcons.$iconName,',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'icon',
            ),
            const LearnCodeLine('      size: 32,', kind: LearnLineKind.added),
            LearnCodeLine(
              '      color: $textColorCode,',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'textColor',
            ),
            const LearnCodeLine('    ),', kind: LearnLineKind.added),
            const LearnCodeLine('  ),'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (ctx) => buildBox(
            decorated: true,
            withSpacing: true,
            child: Center(
              child: Icon(iconData, size: 32, color: textColor),
            ),
          ),
        ),

        // Step 5: Container with Image (image, padding, container color)
        LearnStep(
          title: 'With Image',
          description:
              'Display an image with inner padding and customize the container color.',
          stepKey: 'c5_$keySuffix',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Container('),
            LearnCodeLine(
              '  width: ${w.toInt()},',
              editable: true,
              editKey: 'width',
            ),
            LearnCodeLine(
              '  height: ${h.toInt()},',
              editable: true,
              editKey: 'height',
            ),
            LearnCodeLine(
              '  padding: EdgeInsets.all(${padding.toInt()}),',
              editable: true,
              editKey: 'padding',
            ),
            LearnCodeLine(
              '  color: $bgCode,',
              editable: true,
              editKey: 'color',
            ),
            const LearnCodeLine(
              '  child: Image.asset(',
              kind: LearnLineKind.added,
            ),
            const LearnCodeLine(
              "    'assets/brand-logo.png',",
              kind: LearnLineKind.added,
            ),
            LearnCodeLine(
              '    fit: BoxFit.$imageFitName,',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'imageFit',
            ),
            const LearnCodeLine('  ),', kind: LearnLineKind.added),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (ctx) => _SignalBuilder(
            signal: state.containerRevision,
            builder: (_) => Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 16),
                curve: Curves.linear,
                width: state.containerWidth,
                height: state.containerHeight,
                padding: EdgeInsets.all(state.containerPadding),
                color: bgColor,
                child: Image.asset(
                  'assets/brand-logo.png',
                  fit: imageFit,
                ),
              ),
            ),
          ),
        ),
      ];
    },
  );
}


LearnLesson _rowLesson() {
  return LearnLesson(
    id: 'row',
    title: 'Row',
    subtitle: 'Horizontal layout with alignment and spacing',
    icon: CupertinoIcons.rectangle_split_3x1,
    category: LearnCategory.widgets,
    previewMode: LearnPreviewMode.splitView,
    stepsBuilder: (context, state, updateState) {
      final mainAlign = _mainAxisValues[state.rowMainAxisIndex];
      final mainCode = _mainAxisCode[state.rowMainAxisIndex];
      final crossAlign = _crossAxisValues[state.rowCrossAxisIndex];
      final crossCode = _crossAxisCode[state.rowCrossAxisIndex];
      final gap = state.rowGap;
      final stepKey =
          'row_${state.rowMainAxisIndex}_${state.rowCrossAxisIndex}_${gap.round()}';

      void handleEdit(BuildContext ctx, String key) {
        switch (key) {
          case 'mainAxis':
            _openOptionSheet(
              context: ctx,
              title: 'Change Main Axis',
              description: 'Pick how children align horizontally in the Row.',
              enumName: 'MainAxisAlignment',
              labels: _mainAxisLabels,
              initialIndex: state.rowMainAxisIndex,
              onSelect: (i) => updateState(() => state.rowMainAxisIndex = i),
            );
          case 'crossAxis':
            _openOptionSheet(
              context: ctx,
              title: 'Change Cross Axis',
              description: 'Pick how children align vertically in the Row.',
              enumName: 'CrossAxisAlignment',
              labels: _crossAxisLabels,
              initialIndex: state.rowCrossAxisIndex,
              onSelect: (i) => updateState(() => state.rowCrossAxisIndex = i),
            );
          case 'gap':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Spacing',
              description: 'Slide or step to adjust the gap between boxes.',
              valueSignal: state.rowGapSignal,
              revisionSignal: state.rowRevision,
              min: 0,
              max: 24,
              step: 2,
              onCommit: () => updateState(() {}),
            );
        }
      }

      Widget buildRow({
        bool useLiveCross = false,
        bool useLiveGap = false,
      }) {
        return _SignalBuilder(
          signal: state.rowRevision,
          builder: (_) {
            final liveGap = useLiveGap ? state.rowGap : 0.0;
            return SizedBox(
              width: double.infinity,
              height: 112,
              child: Row(
                mainAxisAlignment: mainAlign,
                crossAxisAlignment: useLiveCross
                    ? crossAlign
                    : CrossAxisAlignment.center,
                children: [
                  _rowBox('1', const Color(0xFF3B82F6), width: 64, height: 56),
                  if (liveGap > 0) SizedBox(width: liveGap),
                  _rowBox('2', const Color(0xFF22C55E), width: 64, height: 96),
                  if (liveGap > 0) SizedBox(width: liveGap),
                  _rowBox('3', const Color(0xFFF59E0B), width: 64, height: 70),
                ],
              ),
            );
          },
        );
      }

      return [
        // 1/3 Main Axis
        LearnStep(
          title: 'Main Axis',
          description:
              'Tap mainAxisAlignment below to align 3 children horizontally.',
          stepKey: 'r1_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Row('),
            LearnCodeLine(
              '  mainAxisAlignment: $mainCode,',
              editable: true,
              editKey: 'mainAxis',
            ),
            const LearnCodeLine('  children: ['),
            const LearnCodeLine("    Container(height: 56, child: Text('1')),"),
            const LearnCodeLine("    Container(height: 96, child: Text('2')),"),
            const LearnCodeLine("    Container(height: 70, child: Text('3')),"),
            const LearnCodeLine('  ],'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildRow(),
        ),
        // 2/3 Cross Axis
        LearnStep(
          title: 'Cross Axis',
          description:
              'Add crossAxisAlignment to control vertical alignment across varied heights.',
          stepKey: 'r2_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Row('),
            LearnCodeLine(
              '  mainAxisAlignment: $mainCode,',
              editable: true,
              editKey: 'mainAxis',
            ),
            LearnCodeLine(
              '  crossAxisAlignment: $crossCode,',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'crossAxis',
            ),
            const LearnCodeLine('  children: ['),
            const LearnCodeLine("    Container(height: 56, child: Text('1')),"),
            const LearnCodeLine("    Container(height: 96, child: Text('2')),"),
            const LearnCodeLine("    Container(height: 70, child: Text('3')),"),
            const LearnCodeLine('  ],'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildRow(useLiveCross: true),
        ),
        // 3/3 Spacing
        LearnStep(
          title: 'Spacing',
          description:
              'Adjust the horizontal gap between Row children in real time.',
          stepKey: 'r3_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Row('),
            LearnCodeLine(
              '  mainAxisAlignment: $mainCode,',
              editable: true,
              editKey: 'mainAxis',
            ),
            LearnCodeLine(
              '  crossAxisAlignment: $crossCode,',
              editable: true,
              editKey: 'crossAxis',
            ),
            LearnCodeLine(
              '  spacing: ${gap.round()},',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'gap',
            ),
            const LearnCodeLine('  children: ['),
            const LearnCodeLine("    Container(height: 56, child: Text('1')),"),
            const LearnCodeLine("    Container(height: 96, child: Text('2')),"),
            const LearnCodeLine("    Container(height: 70, child: Text('3')),"),
            const LearnCodeLine('  ],'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildRow(useLiveCross: true, useLiveGap: true),
        ),
      ];
    },
  );
}

Widget _rowBox(
  String label,
  Color color, {
  double width = 64,
  double height = 70,
}) {
  return Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Center(
      child: Text(
        label,
        style: const TextStyle(
          color: Color(0xFFFFFFFF),
          fontSize: 16,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}

LearnLesson _columnLesson() {
  return LearnLesson(
    id: 'column',
    title: 'Column',
    subtitle: 'Vertical layout with alignment and spacing',
    icon: CupertinoIcons.rectangle_grid_1x2,
    category: LearnCategory.widgets,
    previewMode: LearnPreviewMode.splitView,
    stepsBuilder: (context, state, updateState) {
      final mainAlign = _mainAxisValues[state.colMainAxisIndex];
      final mainCode = _mainAxisCode[state.colMainAxisIndex];
      final crossAlign = _crossAxisValues[state.colCrossAxisIndex];
      final crossCode = _crossAxisCode[state.colCrossAxisIndex];
      final gap = state.colGap;
      final stepKey =
          'col_${state.colMainAxisIndex}_${state.colCrossAxisIndex}_${gap.round()}';

      void handleEdit(BuildContext ctx, String key) {
        switch (key) {
          case 'mainAxis':
            _openOptionSheet(
              context: ctx,
              title: 'Change Main Axis',
              description: 'Pick how children align vertically in the Column.',
              enumName: 'MainAxisAlignment',
              labels: _mainAxisLabels,
              initialIndex: state.colMainAxisIndex,
              onSelect: (i) => updateState(() => state.colMainAxisIndex = i),
            );
          case 'crossAxis':
            _openOptionSheet(
              context: ctx,
              title: 'Change Cross Axis',
              description:
                  'Pick how children align horizontally in the Column.',
              enumName: 'CrossAxisAlignment',
              labels: _crossAxisLabels,
              initialIndex: state.colCrossAxisIndex,
              onSelect: (i) => updateState(() => state.colCrossAxisIndex = i),
            );
          case 'gap':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Spacing',
              description: 'Slide or step to adjust the vertical gap.',
              valueSignal: state.colGapSignal,
              revisionSignal: state.colRevision,
              min: 0,
              max: 24,
              step: 2,
              onCommit: () => updateState(() {}),
            );
        }
      }

      Widget buildColumn({
        bool useLiveCross = false,
        bool useLiveGap = false,
      }) {
        return _SignalBuilder(
          signal: state.colRevision,
          builder: (_) {
            final liveGap = useLiveGap ? state.colGap : 0.0;
            return SizedBox(
              width: double.infinity,
              height: 210,
              child: Column(
                mainAxisAlignment: mainAlign,
                crossAxisAlignment: useLiveCross
                    ? crossAlign
                    : CrossAxisAlignment.center,
                children: [
                  _colBox(
                    useLiveCross ? 'Wide Item' : '1',
                    const Color(0xFF3B82F6),
                    width: useLiveCross ? 132 : 96,
                    height: 36,
                  ),
                  if (liveGap > 0) SizedBox(height: liveGap),
                  _colBox(
                    useLiveCross ? 'S' : '2',
                    const Color(0xFF22C55E),
                    width: useLiveCross ? 56 : 96,
                    height: 56,
                  ),
                  if (liveGap > 0) SizedBox(height: liveGap),
                  _colBox(
                    useLiveCross ? 'Medium' : '3',
                    const Color(0xFFF59E0B),
                    width: useLiveCross ? 96 : 96,
                    height: 44,
                  ),
                ],
              ),
            );
          },
        );
      }

      return [
        // 1/3 Main Axis
        LearnStep(
          title: 'Main Axis',
          description:
              'Tap mainAxisAlignment to distribute 3 children vertically.',
          stepKey: 'col1_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Column('),
            LearnCodeLine(
              '  mainAxisAlignment: $mainCode,',
              editable: true,
              editKey: 'mainAxis',
            ),
            const LearnCodeLine('  children: ['),
            const LearnCodeLine("    Container(height: 36, child: Text('1')),"),
            const LearnCodeLine("    Container(height: 56, child: Text('2')),"),
            const LearnCodeLine("    Container(height: 44, child: Text('3')),"),
            const LearnCodeLine('  ],'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildColumn(),
        ),
        // 2/3 Cross Axis
        LearnStep(
          title: 'Cross Axis',
          description:
              'Add crossAxisAlignment to align children horizontally.',
          stepKey: 'col2_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Column('),
            LearnCodeLine(
              '  mainAxisAlignment: $mainCode,',
              editable: true,
              editKey: 'mainAxis',
            ),
            LearnCodeLine(
              '  crossAxisAlignment: $crossCode,',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'crossAxis',
            ),
            const LearnCodeLine('  children: ['),
            const LearnCodeLine(
              "    Container(height: 36, child: Text('Wide Item')),",
            ),
            const LearnCodeLine("    Container(height: 56, child: Text('S')),"),
            const LearnCodeLine(
              "    Container(height: 44, child: Text('Medium')),",
            ),
            const LearnCodeLine('  ],'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildColumn(useLiveCross: true),
        ),
        // 3/3 Spacing
        LearnStep(
          title: 'Spacing',
          description: 'Adjust the vertical gap between Column children live.',
          stepKey: 'col3_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Column('),
            LearnCodeLine(
              '  mainAxisAlignment: $mainCode,',
              editable: true,
              editKey: 'mainAxis',
            ),
            LearnCodeLine(
              '  crossAxisAlignment: $crossCode,',
              editable: true,
              editKey: 'crossAxis',
            ),
            LearnCodeLine(
              '  spacing: ${gap.round()},',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'gap',
            ),
            const LearnCodeLine('  children: ['),
            const LearnCodeLine(
              "    Container(height: 36, child: Text('Wide Item')),",
            ),
            const LearnCodeLine("    Container(height: 56, child: Text('S')),"),
            const LearnCodeLine(
              "    Container(height: 44, child: Text('Medium')),",
            ),
            const LearnCodeLine('  ],'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) =>
              buildColumn(useLiveCross: true, useLiveGap: true),
        ),
      ];
    },
  );
}

Widget _colBox(
  String label,
  Color color, {
  required double width,
  required double height,
}) {
  return Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Center(
      child: Text(
        label,
        style: const TextStyle(
          color: Color(0xFFFFFFFF),
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}

LearnLesson _listLesson() {
  return LearnLesson(
    id: 'list',
    title: 'List',
    subtitle: 'Scrollable ListView.builder & ListView.separated',
    icon: CupertinoIcons.list_bullet,
    category: LearnCategory.widgets,
    previewMode: LearnPreviewMode.splitView,
    stepsBuilder: (context, state, updateState) {
      final itemCount = state.listItemCount.round();
      final thickness = state.listDividerThickness;
      final pad = state.listPadding;
      final axis = _axisValues[state.listScrollDirectionIndex];
      final axisCode = _axisCode[state.listScrollDirectionIndex];
      final divColor = state.listCustomDividerColor ??
          _cBorderColorValues[state.listDividerColorIndex];
      final divColorCode = _colorCodeExpr(
        state.listCustomDividerColor,
        _cBorderColorNames[state.listDividerColorIndex],
      );
      final stepKey =
          'list_${itemCount}_${thickness.round()}_${pad.round()}_${state.listScrollDirectionIndex}_${state.listDividerColorIndex}_${state.listCustomDividerColor != null ? _formatHex(state.listCustomDividerColor!) : ''}';

      void handleEdit(BuildContext ctx, String key) {
        switch (key) {
          case 'itemCount':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Item Count',
              description: 'Slide or step to change how many rows are built.',
              valueSignal: state.listItemCountSignal,
              revisionSignal: state.listRevision,
              min: 3,
              max: 30,
              step: 1,
              suffix: '',
              onCommit: () => updateState(() {}),
            );
          case 'thickness':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Divider Thickness',
              description: 'Slide or step to adjust the divider height.',
              valueSignal: state.listDividerThicknessSignal,
              revisionSignal: state.listRevision,
              min: 0,
              max: 4,
              step: 1,
              onCommit: () => updateState(() {}),
            );
          case 'dividerColor':
            _openColorSheet(
              context: ctx,
              title: 'Change Divider Color',
              description: 'Pick a preset or custom separator color.',
              names: _cBorderColorNames,
              hexLabels: _cBorderColorHexLabels,
              values: _cBorderColorValues,
              initialIndex: state.listDividerColorIndex,
              initialCustomColor: state.listCustomDividerColor,
              onSelect: (i) => updateState(() {
                state.listDividerColorIndex = i;
                state.listCustomDividerColor = null;
              }),
              onPickCustom: (c) => updateState(() {
                state.listCustomDividerColor = c;
              }),
            );
          case 'padding':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Padding',
              description: 'Slide or step to adjust inner list padding.',
              valueSignal: state.listPaddingSignal,
              revisionSignal: state.listRevision,
              min: 0,
              max: 24,
              step: 4,
              onCommit: () => updateState(() {}),
            );
          case 'scrollDirection':
            _openOptionSheet(
              context: ctx,
              title: 'Change Scroll Direction',
              description: 'Scroll vertically or horizontally.',
              enumName: 'Axis',
              labels: _axisLabels,
              initialIndex: state.listScrollDirectionIndex,
              onSelect: (i) =>
                  updateState(() => state.listScrollDirectionIndex = i),
            );
        }
      }

      Widget buildList({
        bool separated = false,
        bool customLayout = false,
      }) {
        return _SignalBuilder(
          signal: state.listRevision,
          builder: (ctx) {
            final theme = ctx.theme;
            final liveCount = state.listItemCount.round();
            final liveThickness = state.listDividerThickness;
            final livePad = customLayout ? state.listPadding : 12.0;
            final isHorizontal = customLayout && axis == Axis.horizontal;

            Widget buildItem(int index) {
              if (isHorizontal) {
                return Container(
                  width: 110,
                  margin: const EdgeInsets.symmetric(vertical: 20),
                  decoration: BoxDecoration(
                    color: theme.secondary,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: theme.border, width: 1),
                  ),
                  child: Center(
                    child: Text(
                      'Item ${index + 1}',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: theme.foreground,
                      ),
                    ),
                  ),
                );
              }
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'List Item ${index + 1}',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: theme.foreground,
                      ),
                    ),
                    Icon(
                      CupertinoIcons.chevron_right,
                      size: 16,
                      color: theme.mutedForeground,
                    ),
                  ],
                ),
              );
            }

            if (separated) {
              return ListView.separated(
                scrollDirection: isHorizontal ? Axis.horizontal : Axis.vertical,
                padding: EdgeInsets.all(livePad),
                itemCount: liveCount,
                separatorBuilder: (_, _) => isHorizontal
                    ? Container(
                        width: liveThickness > 0 ? liveThickness : 0,
                        margin: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 28,
                        ),
                        color: divColor,
                      )
                    : Divider(
                        color: divColor,
                        height: liveThickness > 0 ? liveThickness : 0,
                        thickness: liveThickness,
                      ),
                itemBuilder: (_, index) => buildItem(index),
              );
            }

            return ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: liveCount,
              itemBuilder: (_, index) => buildItem(index),
            );
          },
        );
      }

      return [
        // 1/3 ListView.builder
        LearnStep(
          title: 'ListView.builder',
          description: 'Lazily build scrollable rows with itemCount.',
          stepKey: 'l1_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('ListView.builder('),
            LearnCodeLine(
              '  itemCount: $itemCount,',
              editable: true,
              editKey: 'itemCount',
            ),
            const LearnCodeLine('  itemBuilder: (ctx, i) {'),
            const LearnCodeLine("    return ListTile(title: Text('Item \$i'));"),
            const LearnCodeLine('  },'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildList(),
        ),
        // 2/3 ListView.separated
        LearnStep(
          title: 'ListView.separated',
          description:
              'Insert a customizable Divider between every list row.',
          stepKey: 'l2_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('ListView.separated('),
            LearnCodeLine(
              '  itemCount: $itemCount,',
              editable: true,
              editKey: 'itemCount',
            ),
            const LearnCodeLine(
              '  separatorBuilder: (_, __) => Divider(',
              kind: LearnLineKind.added,
            ),
            LearnCodeLine(
              '    thickness: ${thickness.round()},',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'thickness',
            ),
            LearnCodeLine(
              '    color: $divColorCode,',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'dividerColor',
            ),
            const LearnCodeLine('  ),', kind: LearnLineKind.added),
            const LearnCodeLine('  itemBuilder: (ctx, i) => ListItem(i),'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildList(separated: true),
        ),
        // 3/3 Padding & Direction
        LearnStep(
          title: 'Padding & Direction',
          description:
              'Add inner padding and toggle between vertical and horizontal scrolling.',
          stepKey: 'l3_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('ListView.separated('),
            LearnCodeLine(
              '  scrollDirection: $axisCode,',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'scrollDirection',
            ),
            LearnCodeLine(
              '  padding: EdgeInsets.all(${pad.round()}),',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'padding',
            ),
            LearnCodeLine(
              '  itemCount: $itemCount,',
              editable: true,
              editKey: 'itemCount',
            ),
            const LearnCodeLine('  separatorBuilder: (_, __) => Divider(),'),
            const LearnCodeLine('  itemBuilder: (ctx, i) => ListItem(i),'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildList(separated: true, customLayout: true),
        ),
      ];
    },
  );
}

LearnLesson _gridLesson() {
  return LearnLesson(
    id: 'grid_list',
    title: 'Grid List',
    subtitle: 'Multi-column GridView.count with spacing and styling',
    icon: CupertinoIcons.square_grid_2x2,
    category: LearnCategory.widgets,
    previewMode: LearnPreviewMode.splitView,
    stepsBuilder: (context, state, updateState) {
      final cols = state.gridColumns.round();
      final count = state.gridItemCount.round();
      final crossSpacing = state.gridCrossSpacing;
      final mainSpacing = state.gridMainSpacing;
      final radius = state.gridCardRadius;
      final cardColor = state.gridCustomCardColor ??
          _cColorValues[state.gridCardColorIndex];
      final cardColorCode = _colorCodeExpr(
        state.gridCustomCardColor,
        _cColorNames[state.gridCardColorIndex],
      );
      final stepKey =
          'grid_${cols}_${count}_${crossSpacing.round()}_${mainSpacing.round()}_${radius.round()}_${state.gridCardColorIndex}_${state.gridCustomCardColor != null ? _formatHex(state.gridCustomCardColor!) : ''}';

      void handleEdit(BuildContext ctx, String key) {
        switch (key) {
          case 'cols':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Columns',
              description: 'Slide or step to change crossAxisCount.',
              valueSignal: state.gridColumnsSignal,
              revisionSignal: state.gridRevision,
              min: 2,
              max: 4,
              step: 1,
              suffix: '',
              onCommit: () => updateState(() {}),
            );
          case 'count':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Item Count',
              description: 'Slide or step to change how many cards appear.',
              valueSignal: state.gridItemCountSignal,
              revisionSignal: state.gridRevision,
              min: 4,
              max: 16,
              step: 2,
              suffix: '',
              onCommit: () => updateState(() {}),
            );
          case 'crossSpacing':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Cross Spacing',
              description: 'Slide or step to adjust horizontal gap.',
              valueSignal: state.gridCrossSpacingSignal,
              revisionSignal: state.gridRevision,
              min: 0,
              max: 24,
              step: 2,
              onCommit: () => updateState(() {}),
            );
          case 'mainSpacing':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Main Spacing',
              description: 'Slide or step to adjust vertical gap.',
              valueSignal: state.gridMainSpacingSignal,
              revisionSignal: state.gridRevision,
              min: 0,
              max: 24,
              step: 2,
              onCommit: () => updateState(() {}),
            );
          case 'radius':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Card Radius',
              description: 'Slide or step to round the grid cards.',
              valueSignal: state.gridCardRadiusSignal,
              revisionSignal: state.gridRevision,
              min: 0,
              max: 32,
              step: 2,
              onCommit: () => updateState(() {}),
            );
          case 'cardColor':
            _openColorSheet(
              context: ctx,
              title: 'Change Card Color',
              description: 'Pick a preset or custom color for grid cards.',
              names: _cColorNames,
              hexLabels: _cColorHexLabels,
              values: _cColorValues,
              initialIndex: state.gridCardColorIndex,
              initialCustomColor: state.gridCustomCardColor,
              onSelect: (i) => updateState(() {
                state.gridCardColorIndex = i;
                state.gridCustomCardColor = null;
              }),
              onPickCustom: (c) => updateState(() {
                state.gridCustomCardColor = c;
              }),
            );
        }
      }

      Widget buildGrid({bool styled = false}) {
        return _SignalBuilder(
          signal: state.gridRevision,
          builder: (ctx) {
            final theme = ctx.theme;
            final liveCols = state.gridColumns.round();
            final liveCount = state.gridItemCount.round();
            final liveCross = state.gridCrossSpacing;
            final liveMain = state.gridMainSpacing;
            final liveRadius = styled ? state.gridCardRadius : 14.0;
            final bg = styled ? cardColor : theme.secondary;
            final fg = styled ? const Color(0xFFFFFFFF) : theme.foreground;

            return GridView.count(
              padding: const EdgeInsets.all(14),
              crossAxisCount: liveCols,
              crossAxisSpacing: liveCross,
              mainAxisSpacing: liveMain,
              children: [
                for (int i = 0; i < liveCount; i++)
                  Container(
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(liveRadius),
                      border: styled
                          ? null
                          : Border.all(color: theme.border, width: 1),
                    ),
                    child: Center(
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: fg,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      }

      return [
        // 1/3 GridView.count
        LearnStep(
          title: 'GridView.count',
          description: 'Change crossAxisCount and item count directly in code.',
          stepKey: 'g1_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('GridView.count('),
            LearnCodeLine(
              '  crossAxisCount: $cols,',
              editable: true,
              editKey: 'cols',
            ),
            LearnCodeLine(
              '  children: List.generate($count, card),',
              editable: true,
              editKey: 'count',
            ),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildGrid(),
        ),
        // 2/3 Spacing
        LearnStep(
          title: 'Spacing',
          description:
              'Adjust horizontal and vertical gaps between grid cards.',
          stepKey: 'g2_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('GridView.count('),
            LearnCodeLine(
              '  crossAxisCount: $cols,',
              editable: true,
              editKey: 'cols',
            ),
            LearnCodeLine(
              '  crossAxisSpacing: ${crossSpacing.round()},',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'crossSpacing',
            ),
            LearnCodeLine(
              '  mainAxisSpacing: ${mainSpacing.round()},',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'mainSpacing',
            ),
            const LearnCodeLine('  children: cards,'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildGrid(),
        ),
        // 3/3 Card Styling
        LearnStep(
          title: 'Card Styling',
          description: 'Customize card color and borderRadius across the grid.',
          stepKey: 'g3_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('GridView.count('),
            LearnCodeLine(
              '  crossAxisCount: $cols,',
              editable: true,
              editKey: 'cols',
            ),
            LearnCodeLine(
              '  crossAxisSpacing: ${crossSpacing.round()},',
              editable: true,
              editKey: 'crossSpacing',
            ),
            LearnCodeLine(
              '  mainAxisSpacing: ${mainSpacing.round()},',
              editable: true,
              editKey: 'mainSpacing',
            ),
            const LearnCodeLine(
              '  cardDecoration: BoxDecoration(',
              kind: LearnLineKind.added,
            ),
            LearnCodeLine(
              '    color: $cardColorCode,',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'cardColor',
            ),
            LearnCodeLine(
              '    borderRadius: BorderRadius.circular(${radius.round()}),',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'radius',
            ),
            const LearnCodeLine('  ),', kind: LearnLineKind.added),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildGrid(styled: true),
        ),
      ];
    },
  );
}

LearnLesson _centerLesson() {
  return LearnLesson(
    id: 'center',
    title: 'Center',
    subtitle: 'Center a child horizontally and vertically',
    icon: CupertinoIcons.scope,
    category: LearnCategory.widgets,
    previewMode: LearnPreviewMode.splitView,
    stepsBuilder: (context, state, updateState) {
      final boxH = state.centerBoxHeight;
      final stepKey = 'cen_${boxH.round()}';

      void handleEdit(BuildContext ctx, String key) {
        if (key == 'height') {
          _openNumberSheet(
            context: ctx,
            title: 'Edit Height',
            description: 'Slide or step to resize the outer SizedBox.',
            valueSignal: state.centerBoxHeightSignal,
            revisionSignal: state.centerRevision,
            min: 120,
            max: 240,
            step: 10,
            onCommit: () => updateState(() {}),
          );
        }
      }

      Widget buildPreview({required bool centered}) {
        return _SignalBuilder(
          signal: state.centerRevision,
          builder: (_) {
            final img = ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Image.asset(
                'assets/brand-logo.png',
                width: 96,
                height: 96,
                fit: BoxFit.contain,
              ),
            );
            return SizedBox(
              height: state.centerBoxHeight,
              width: double.infinity,
              child: centered
                  ? Center(child: img)
                  : Align(alignment: Alignment.topLeft, child: img),
            );
          },
        );
      }

      return [
        // 1/2 Without Center
        LearnStep(
          title: 'Without Center',
          description:
              'By default, an Image sits at the top-left corner of its parent.',
          stepKey: 'cen1_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('SizedBox('),
            LearnCodeLine(
              '  height: ${boxH.round()},',
              editable: true,
              editKey: 'height',
            ),
            const LearnCodeLine('  width: double.infinity,'),
            const LearnCodeLine('  child: Image.asset('),
            const LearnCodeLine("    'assets/brand-logo.png',"),
            const LearnCodeLine('    width: 96,'),
            const LearnCodeLine('    height: 96,'),
            const LearnCodeLine('    fit: BoxFit.contain,'),
            const LearnCodeLine('  ),'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildPreview(centered: false),
        ),
        // 2/2 Wrapped in Center
        LearnStep(
          title: 'Wrapped in Center',
          description:
              'Wrapping the Image in Center aligns it cleanly in the middle.',
          stepKey: 'cen2_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('SizedBox('),
            LearnCodeLine(
              '  height: ${boxH.round()},',
              editable: true,
              editKey: 'height',
            ),
            const LearnCodeLine('  width: double.infinity,'),
            const LearnCodeLine('  child: Center(', kind: LearnLineKind.added),
            const LearnCodeLine(
              '    child: Image.asset(',
              kind: LearnLineKind.added,
            ),
            const LearnCodeLine(
              "      'assets/brand-logo.png',",
              kind: LearnLineKind.added,
            ),
            const LearnCodeLine('      width: 96,', kind: LearnLineKind.added),
            const LearnCodeLine('      height: 96,', kind: LearnLineKind.added),
            const LearnCodeLine(
              '      fit: BoxFit.contain,',
              kind: LearnLineKind.added,
            ),
            const LearnCodeLine('    ),', kind: LearnLineKind.added),
            const LearnCodeLine('  ),', kind: LearnLineKind.added),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildPreview(centered: true),
        ),
      ];
    },
  );
}

LearnLesson _expandedLesson() {
  return LearnLesson(
    id: 'expanded',
    title: 'Expanded',
    subtitle: 'Share remaining Row/Column space with flex',
    icon: CupertinoIcons.arrow_left_right,
    category: LearnCategory.widgets,
    previewMode: LearnPreviewMode.splitView,
    stepsBuilder: (context, state, updateState) {
      final left = state.expandedLeftFlex.round();
      final right = state.expandedRightFlex.round();
      final gap = state.expandedGap;
      final leftColor = state.expandedLeftCustomColor ??
          _cColorValues[state.expandedLeftColorIndex];
      final leftColorCode = _colorCodeExpr(
        state.expandedLeftCustomColor,
        _cColorNames[state.expandedLeftColorIndex],
      );
      final rightColor = state.expandedRightCustomColor ??
          _cColorValues[state.expandedRightColorIndex];
      final rightColorCode = _colorCodeExpr(
        state.expandedRightCustomColor,
        _cColorNames[state.expandedRightColorIndex],
      );
      final stepKey =
          'exp_${left}_${right}_${gap.round()}_${state.expandedLeftColorIndex}_${state.expandedRightColorIndex}_${state.expandedLeftCustomColor != null ? _formatHex(state.expandedLeftCustomColor!) : ''}_${state.expandedRightCustomColor != null ? _formatHex(state.expandedRightCustomColor!) : ''}';

      void handleEdit(BuildContext ctx, String key) {
        switch (key) {
          case 'leftFlex':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Left Flex',
              description: 'Slide or step to change the left box weight.',
              valueSignal: state.expandedLeftFlexSignal,
              revisionSignal: state.expandedRevision,
              min: 1,
              max: 4,
              step: 1,
              suffix: '',
              onCommit: () => updateState(() {}),
            );
          case 'rightFlex':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Right Flex',
              description: 'Slide or step to change the right box weight.',
              valueSignal: state.expandedRightFlexSignal,
              revisionSignal: state.expandedRevision,
              min: 1,
              max: 4,
              step: 1,
              suffix: '',
              onCommit: () => updateState(() {}),
            );
          case 'gap':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Spacing',
              description: 'Slide or step to adjust the gap between boxes.',
              valueSignal: state.expandedGapSignal,
              revisionSignal: state.expandedRevision,
              min: 0,
              max: 28,
              step: 2,
              onCommit: () => updateState(() {}),
            );
          case 'leftColor':
            _openColorSheet(
              context: ctx,
              title: 'Change Left Color',
              description: 'Pick a preset or custom color.',
              names: _cColorNames,
              hexLabels: _cColorHexLabels,
              values: _cColorValues,
              initialIndex: state.expandedLeftColorIndex,
              initialCustomColor: state.expandedLeftCustomColor,
              onSelect: (i) => updateState(() {
                state.expandedLeftColorIndex = i;
                state.expandedLeftCustomColor = null;
              }),
              onPickCustom: (c) => updateState(() {
                state.expandedLeftCustomColor = c;
              }),
            );
          case 'rightColor':
            _openColorSheet(
              context: ctx,
              title: 'Change Right Color',
              description: 'Pick a preset or custom color.',
              names: _cColorNames,
              hexLabels: _cColorHexLabels,
              values: _cColorValues,
              initialIndex: state.expandedRightColorIndex,
              initialCustomColor: state.expandedRightCustomColor,
              onSelect: (i) => updateState(() {
                state.expandedRightColorIndex = i;
                state.expandedRightCustomColor = null;
              }),
              onPickCustom: (c) => updateState(() {
                state.expandedRightCustomColor = c;
              }),
            );
        }
      }

      Widget buildExpanded({bool withGap = false}) {
        return _SignalBuilder(
          signal: state.expandedRevision,
          builder: (_) {
            final liveLeft = state.expandedLeftFlex.round();
            final liveRight = state.expandedRightFlex.round();
            final liveGap = withGap ? state.expandedGap : 0.0;
            final totalFlex = liveLeft + liveRight;
            return LayoutBuilder(
              builder: (_, constraints) {
                final availWidth = constraints.maxWidth.isFinite
                    ? (constraints.maxWidth - liveGap).clamp(40.0, 600.0)
                    : 300.0;
                final leftSize =
                    (availWidth * liveLeft / totalFlex).clamp(32.0, 160.0);
                final rightSize =
                    (availWidth * liveRight / totalFlex).clamp(32.0, 160.0);

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      flex: liveLeft,
                      child: Container(
                        height: leftSize,
                        decoration: BoxDecoration(
                          color: leftColor,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Center(
                          child: Text(
                            'flex: $liveLeft',
                            style: const TextStyle(
                              color: Color(0xFFFFFFFF),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (liveGap > 0) SizedBox(width: liveGap),
                    Expanded(
                      flex: liveRight,
                      child: Container(
                        height: rightSize,
                        decoration: BoxDecoration(
                          color: rightColor,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Center(
                          child: Text(
                            'flex: $liveRight',
                            style: const TextStyle(
                              color: Color(0xFFFFFFFF),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      }

      return [
        // 1/2 Flex Ratios
        LearnStep(
          title: 'Flex Ratios',
          description:
              'Tap each flex value or color to divide Row space proportionally.',
          stepKey: 'exp1_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Row('),
            const LearnCodeLine('  children: ['),
            const LearnCodeLine('    Expanded('),
            LearnCodeLine(
              '      flex: $left,',
              editable: true,
              editKey: 'leftFlex',
            ),
            LearnCodeLine(
              '      child: Container(color: $leftColorCode),',
              editable: true,
              editKey: 'leftColor',
            ),
            const LearnCodeLine('    ),'),
            const LearnCodeLine('    Expanded('),
            LearnCodeLine(
              '      flex: $right,',
              editable: true,
              editKey: 'rightFlex',
            ),
            LearnCodeLine(
              '      child: Container(color: $rightColorCode),',
              editable: true,
              editKey: 'rightColor',
            ),
            const LearnCodeLine('    ),'),
            const LearnCodeLine('  ],'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildExpanded(),
        ),
        // 2/2 With Spacing
        LearnStep(
          title: 'With Spacing',
          description:
              'Insert a SizedBox between Expanded children and watch the remaining space adapt.',
          stepKey: 'exp2_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Row('),
            const LearnCodeLine('  children: ['),
            const LearnCodeLine('    Expanded('),
            LearnCodeLine(
              '      flex: $left,',
              editable: true,
              editKey: 'leftFlex',
            ),
            LearnCodeLine(
              '      child: Container(color: $leftColorCode),',
              editable: true,
              editKey: 'leftColor',
            ),
            const LearnCodeLine('    ),'),
            LearnCodeLine(
              '    SizedBox(width: ${gap.round()}),',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'gap',
            ),
            const LearnCodeLine('    Expanded('),
            LearnCodeLine(
              '      flex: $right,',
              editable: true,
              editKey: 'rightFlex',
            ),
            LearnCodeLine(
              '      child: Container(color: $rightColorCode),',
              editable: true,
              editKey: 'rightColor',
            ),
            const LearnCodeLine('    ),'),
            const LearnCodeLine('  ],'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildExpanded(withGap: true),
        ),
      ];
    },
  );
}

LearnLesson _paddingLesson() {
  return LearnLesson(
    id: 'padding',
    title: 'Padding',
    subtitle: 'Add breathing room with EdgeInsets',
    icon: CupertinoIcons.square_on_square,
    category: LearnCategory.widgets,
    previewMode: LearnPreviewMode.splitView,
    stepsBuilder: (context, state, updateState) {
      final all = state.padAll;
      final horiz = state.padHorizontal;
      final vert = state.padVertical;
      final top = state.padTop;
      final right = state.padRight;
      final bottom = state.padBottom;
      final left = state.padLeft;
      final label = state.padText;
      final stepKey =
          'pad_${all.round()}_${horiz.round()}_${vert.round()}_${top.round()}_${right.round()}_${bottom.round()}_${left.round()}_$label';

      void handleEdit(BuildContext ctx, String key) {
        switch (key) {
          case 'all':
            _openNumberSheet(
              context: ctx,
              title: 'Edit All Padding',
              description: 'Slide or step to pad all four sides equally.',
              valueSignal: state.padAllSignal,
              revisionSignal: state.padRevision,
              min: 0,
              max: 40,
              step: 2,
              onCommit: () => updateState(() {}),
            );
          case 'horizontal':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Horizontal Padding',
              description: 'Slide or step left & right padding together.',
              valueSignal: state.padHorizontalSignal,
              revisionSignal: state.padRevision,
              min: 0,
              max: 40,
              step: 2,
              onCommit: () => updateState(() {}),
            );
          case 'vertical':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Vertical Padding',
              description: 'Slide or step top & bottom padding together.',
              valueSignal: state.padVerticalSignal,
              revisionSignal: state.padRevision,
              min: 0,
              max: 40,
              step: 2,
              onCommit: () => updateState(() {}),
            );
          case 'top':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Top Padding',
              description: 'Slide or step the top inset.',
              valueSignal: state.padTopSignal,
              revisionSignal: state.padRevision,
              min: 0,
              max: 40,
              step: 2,
              onCommit: () => updateState(() {}),
            );
          case 'right':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Right Padding',
              description: 'Slide or step the right inset.',
              valueSignal: state.padRightSignal,
              revisionSignal: state.padRevision,
              min: 0,
              max: 40,
              step: 2,
              onCommit: () => updateState(() {}),
            );
          case 'bottom':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Bottom Padding',
              description: 'Slide or step the bottom inset.',
              valueSignal: state.padBottomSignal,
              revisionSignal: state.padRevision,
              min: 0,
              max: 40,
              step: 2,
              onCommit: () => updateState(() {}),
            );
          case 'left':
            _openNumberSheet(
              context: ctx,
              title: 'Edit Left Padding',
              description: 'Slide or step the left inset.',
              valueSignal: state.padLeftSignal,
              revisionSignal: state.padRevision,
              min: 0,
              max: 40,
              step: 2,
              onCommit: () => updateState(() {}),
            );
          case 'text':
            _openTextSheet(
              context: ctx,
              title: 'Edit Text',
              description: 'Pick a preset or type your own content label.',
              textSignal: state.padTextSignal,
              revisionSignal: state.padRevision,
              hintText: 'Padded Content',
              presets: const ['Padded Content', 'Hello', 'Card Body', 'Label'],
              onCommit: () => updateState(() {}),
            );
        }
      }

      Widget buildPaddingPreview(EdgeInsets Function() insetsBuilder) {
        return _SignalBuilder(
          signal: state.padRevision,
          builder: (ctx) {
            final theme = ctx.theme;
            return Center(
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0x33F59E0B),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: const Color(0xFFF59E0B),
                    width: 1,
                  ),
                ),
                child: Padding(
                  padding: insetsBuilder(),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: theme.foreground,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      state.padText,
                      style: TextStyle(
                        color: theme.background,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      }

      return [
        // 1/3 EdgeInsets.all
        LearnStep(
          title: 'EdgeInsets.all',
          description:
              'Apply equal padding on all four sides around a child.',
          stepKey: 'p1_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Padding('),
            LearnCodeLine(
              '  padding: EdgeInsets.all(${all.round()}),',
              editable: true,
              editKey: 'all',
            ),
            const LearnCodeLine('  child: Text('),
            LearnCodeLine(
              "    '$label',",
              editable: true,
              editKey: 'text',
            ),
            const LearnCodeLine('  ),'),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) =>
              buildPaddingPreview(() => EdgeInsets.all(state.padAll)),
        ),
        // 2/3 EdgeInsets.symmetric
        LearnStep(
          title: 'EdgeInsets.symmetric',
          description:
              'Control horizontal and vertical breathing room independently.',
          stepKey: 'p2_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Padding('),
            const LearnCodeLine(
              '  padding: EdgeInsets.symmetric(',
              kind: LearnLineKind.added,
            ),
            LearnCodeLine(
              '    horizontal: ${horiz.round()},',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'horizontal',
            ),
            LearnCodeLine(
              '    vertical: ${vert.round()},',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'vertical',
            ),
            const LearnCodeLine('  ),', kind: LearnLineKind.added),
            LearnCodeLine(
              "  child: Text('$label'),",
              editable: true,
              editKey: 'text',
            ),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildPaddingPreview(
            () => EdgeInsets.symmetric(
              horizontal: state.padHorizontal,
              vertical: state.padVertical,
            ),
          ),
        ),
        // 3/3 EdgeInsets.only
        LearnStep(
          title: 'EdgeInsets.only',
          description: 'Fine-tune each side individually for asymmetric insets.',
          stepKey: 'p3_$stepKey',
          onEditValue: handleEdit,
          codeLines: [
            const LearnCodeLine('Padding('),
            const LearnCodeLine(
              '  padding: EdgeInsets.only(',
              kind: LearnLineKind.added,
            ),
            LearnCodeLine(
              '    top: ${top.round()},',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'top',
            ),
            LearnCodeLine(
              '    right: ${right.round()},',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'right',
            ),
            LearnCodeLine(
              '    bottom: ${bottom.round()},',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'bottom',
            ),
            LearnCodeLine(
              '    left: ${left.round()},',
              kind: LearnLineKind.added,
              editable: true,
              editKey: 'left',
            ),
            const LearnCodeLine('  ),', kind: LearnLineKind.added),
            LearnCodeLine(
              "  child: Text('$label'),",
              editable: true,
              editKey: 'text',
            ),
            const LearnCodeLine(')'),
          ],
          previewBuilder: (_) => buildPaddingPreview(
            () => EdgeInsets.only(
              top: state.padTop,
              right: state.padRight,
              bottom: state.padBottom,
              left: state.padLeft,
            ),
          ),
        ),
      ];
    },
  );
}
