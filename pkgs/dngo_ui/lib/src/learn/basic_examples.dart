import 'package:dartnative/dartnative.dart';
import 'package:native_bottomsheet/native_bottomsheet.dart';

import '../theme/host_ui_theme.dart';
import 'learn_widgets.dart';

/// Registry of all 7 interactive Basic widget examples.
List<LearnExampleEntry> buildBasicLearnExamples() {
  return [
    LearnExampleEntry(
      id: 'container',
      title: 'Container',
      subtitle: 'Color, padding, rounded corners & border',
      description:
          'Wraps a child widget with padding, sizing, alignment, and '
          'BoxDecoration for background color, corner radius, and borders.',
      category: LearnCategory.basics,
      icon: CupertinoIcons.square_fill_on_square_fill,
      builder: (String themeMode) => const ContainerBasicExample(),
    ),
    LearnExampleEntry(
      id: 'row_column',
      title: 'Row & Column',
      subtitle: 'Horizontal & vertical flex alignment',
      description:
          'Arranges children horizontally with Row or vertically with Column, '
          'controlling spacing and alignment along main and cross axes.',
      category: LearnCategory.basics,
      icon: CupertinoIcons.rectangle_3_offgrid,
      builder: (String themeMode) => const RowColumnBasicExample(),
    ),
    LearnExampleEntry(
      id: 'expanded_text',
      title: 'Expanded & Text',
      subtitle: 'Flex sizing, font size, weight & color',
      description:
          'Uses Expanded to divide available flex space proportionally while '
          'styling Text size, font weight, italics, and color.',
      category: LearnCategory.basics,
      icon: CupertinoIcons.textformat_size,
      builder: (String themeMode) => const ExpandedTextBasicExample(),
    ),
    LearnExampleEntry(
      id: 'bottomsheet',
      title: 'Bottomsheet',
      subtitle: 'Native detents, grabber & rounded sheet',
      description:
          'Presents a native bottom sheet (UISheetPresentationController on '
          'iOS, BottomSheetDialog on Android) with configurable snap detents.',
      category: LearnCategory.basics,
      icon: CupertinoIcons.rectangle_dock,
      builder: (String themeMode) =>
          BottomSheetBasicExample(themeMode: themeMode),
    ),
    LearnExampleEntry(
      id: 'dialog',
      title: 'Dialog',
      subtitle: 'Native alert with editable title & message',
      description:
          'Displays a native platform alert dialog via showAlert with a title, '
          'message body, and single acknowledgement action.',
      category: LearnCategory.basics,
      icon: CupertinoIcons.chat_bubble_text,
      builder: (String themeMode) => const DialogBasicExample(),
    ),
    LearnExampleEntry(
      id: 'confirmation_dialog',
      title: 'Confirmation Dialog',
      subtitle: 'Two-action confirm or cancel prompt',
      description:
          'Prompts the user to confirm or cancel an action using showAlert and '
          'inspects the returned button index.',
      category: LearnCategory.basics,
      icon: CupertinoIcons.checkmark_shield,
      builder: (String themeMode) => const ConfirmationDialogBasicExample(),
    ),
    LearnExampleEntry(
      id: 'sidebar',
      title: 'Sidebar',
      subtitle: 'Draggable push & slide-over drawer menu',
      description:
          'Wraps content in a draggable SliderMenuContainer supporting push '
          'and slide-over drawer styles plus programmatic toggle.',
      category: LearnCategory.basics,
      icon: CupertinoIcons.sidebar_left,
      builder: (String themeMode) => const SidebarBasicExample(),
    ),
  ];
}

// ─────────────────────────────────────────────────────────────────────────────
// 1. Container
// ─────────────────────────────────────────────────────────────────────────────

class ContainerBasicExample extends StatefulWidget {
  const ContainerBasicExample({super.key});

  @override
  State<ContainerBasicExample> createState() => _ContainerBasicExampleState();
}

class _ContainerBasicExampleState extends State<ContainerBasicExample> {
  static const List<Color> _colors = [
    Color(0xFF007595),
    Color(0xFF2563EB),
    Color(0xFF059669),
    Color(0xFFD97706),
    Color(0xFFE11D48),
    Color(0xFF27272A),
  ];
  static const List<String> _colorHex = [
    '0xFF007595',
    '0xFF2563EB',
    '0xFF059669',
    '0xFFD97706',
    '0xFFE11D48',
    '0xFF27272A',
  ];
  static const List<double> _radii = [8, 16, 28];
  static const List<double> _paddings = [12, 20, 28];

  int _colorIndex = 0;
  int _radiusIndex = 1;
  int _paddingIndex = 1;
  bool _showBorder = true;

  String get _code {
    final radius = _radii[_radiusIndex].toInt();
    final pad = _paddings[_paddingIndex].toInt();
    final hex = _colorHex[_colorIndex];
    final borderLine = _showBorder
        ? '\n    border: Border.all(color: const Color(0x66FFFFFF), width: 2),'
        : '';

    return '''
// Box with padding, background color, and rounded corners
Container(
  padding: const EdgeInsets.all($pad), // inner spacing
  decoration: BoxDecoration(
    color: const Color($hex), // background fill
    borderRadius: BorderRadius.circular($radius),$borderLine
  ),
  child: const Text(
    'Styled Container',
    style: TextStyle(color: Color(0xFFFFFFFF), fontSize: 15),
  ),
)''';
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final radius = _radii[_radiusIndex];
    final pad = _paddings[_paddingIndex];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              width: double.infinity,
              padding: EdgeInsets.all(pad),
              decoration: BoxDecoration(
                color: _colors[_colorIndex],
                borderRadius: BorderRadius.circular(radius),
                border: _showBorder
                    ? Border.all(
                        color: const Color(0x88FFFFFF),
                        width: 2,
                      )
                    : null,
              ),
              child: const Text(
                'Styled Container',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(0xFFFFFFFF),
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          controls: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LearnControlGroup(
                label: 'Background Color',
                child: LearnColorSwatches(
                  colors: _colors,
                  selectedIndex: _colorIndex,
                  onSelected: (int i) => setState(() => _colorIndex = i),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: LearnControlGroup(
                      label: 'Corner Radius',
                      child: LearnChipSelector(
                        labels: const ['8', '16', '28'],
                        selectedIndex: _radiusIndex,
                        onSelected: (int i) => setState(() => _radiusIndex = i),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LearnControlGroup(
                      label: 'Padding',
                      child: LearnChipSelector(
                        labels: const ['12', '20', '28'],
                        selectedIndex: _paddingIndex,
                        onSelected: (int i) =>
                            setState(() => _paddingIndex = i),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Show Border',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: theme.foreground,
                    ),
                  ),
                  Switch(
                    value: _showBorder,
                    onChanged: (v) => setState(() => _showBorder = v),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 2. Row & Column
// ─────────────────────────────────────────────────────────────────────────────

class RowColumnBasicExample extends StatefulWidget {
  const RowColumnBasicExample({super.key});

  @override
  State<RowColumnBasicExample> createState() => _RowColumnBasicExampleState();
}

class _RowColumnBasicExampleState extends State<RowColumnBasicExample> {
  static const List<MainAxisAlignment> _mainValues = [
    MainAxisAlignment.start,
    MainAxisAlignment.center,
    MainAxisAlignment.spaceBetween,
  ];
  static const List<String> _mainNames = ['start', 'center', 'spaceBetween'];

  static const List<CrossAxisAlignment> _crossValues = [
    CrossAxisAlignment.start,
    CrossAxisAlignment.center,
    CrossAxisAlignment.end,
  ];
  static const List<String> _crossNames = ['start', 'center', 'end'];
  static const List<double> _gaps = [6, 12, 20];

  int _axisIndex = 0; // 0 = Row, 1 = Column
  int _mainIndex = 2;
  int _crossIndex = 1;
  int _gapIndex = 1;

  String get _code {
    final widgetName = _axisIndex == 0 ? 'Row' : 'Column';
    final gapProp = _axisIndex == 0 ? 'width' : 'height';
    final gap = _gaps[_gapIndex].toInt();
    final mainName = _mainNames[_mainIndex];
    final crossName = _crossNames[_crossIndex];

    return '''
// Arrange children along a ${_axisIndex == 0 ? 'horizontal' : 'vertical'} axis
$widgetName(
  mainAxisAlignment: MainAxisAlignment.$mainName,
  crossAxisAlignment: CrossAxisAlignment.$crossName,
  children: const [
    BadgeBox('A'),
    SizedBox($gapProp: $gap), // spacing between items
    BadgeBox('B'),
    SizedBox($gapProp: $gap),
    BadgeBox('C'),
  ],
)''';
  }

  Widget _pill(String label, Color color, {double height = 38, double width = 54}) {
    return Container(
      width: width,
      height: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Color(0xFFFFFFFF),
          fontWeight: FontWeight.bold,
          fontSize: 14,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isRow = _axisIndex == 0;
    final gap = _gaps[_gapIndex];
    final items = <Widget>[
      _pill('A', const Color(0xFF007595), height: 34, width: 52),
      SizedBox(width: isRow ? gap : 0, height: isRow ? 0 : gap),
      _pill('B', const Color(0xFF2563EB), height: 48, width: 70),
      SizedBox(width: isRow ? gap : 0, height: isRow ? 0 : gap),
      _pill('C', const Color(0xFF059669), height: 38, width: 58),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: SizedBox(
            width: double.infinity,
            height: isRow ? 84 : 185,
            child: isRow
                ? Row(
                    mainAxisAlignment: _mainValues[_mainIndex],
                    crossAxisAlignment: _crossValues[_crossIndex],
                    children: items,
                  )
                : Column(
                    mainAxisAlignment: _mainValues[_mainIndex],
                    crossAxisAlignment: _crossValues[_crossIndex],
                    children: items,
                  ),
          ),
          controls: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: LearnControlGroup(
                      label: 'Direction',
                      child: LearnChipSelector(
                        labels: const ['Row', 'Column'],
                        selectedIndex: _axisIndex,
                        onSelected: (int i) => setState(() => _axisIndex = i),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LearnControlGroup(
                      label: 'Spacing',
                      child: LearnChipSelector(
                        labels: const ['6', '12', '20'],
                        selectedIndex: _gapIndex,
                        onSelected: (int i) => setState(() => _gapIndex = i),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              LearnControlGroup(
                label: 'MainAxisAlignment',
                child: LearnChipSelector(
                  labels: _mainNames,
                  selectedIndex: _mainIndex,
                  onSelected: (int i) => setState(() => _mainIndex = i),
                ),
              ),
              const SizedBox(height: 12),
              LearnControlGroup(
                label: 'CrossAxisAlignment',
                child: LearnChipSelector(
                  labels: _crossNames,
                  selectedIndex: _crossIndex,
                  onSelected: (int i) => setState(() => _crossIndex = i),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 3. Expanded & Text
// ─────────────────────────────────────────────────────────────────────────────

class ExpandedTextBasicExample extends StatefulWidget {
  const ExpandedTextBasicExample({super.key});

  @override
  State<ExpandedTextBasicExample> createState() =>
      _ExpandedTextBasicExampleState();
}

class _ExpandedTextBasicExampleState extends State<ExpandedTextBasicExample> {
  static const List<Color> _textColors = [
    Color(0xFF007595),
    Color(0xFF2563EB),
    Color(0xFF059669),
    Color(0xFFD97706),
    Color(0xFFE11D48),
  ];
  static const List<String> _textColorHex = [
    '0xFF007595',
    '0xFF2563EB',
    '0xFF059669',
    '0xFFD97706',
    '0xFFE11D48',
  ];
  static const List<int> _leftFlexValues = [1, 2, 3];

  late final TextEditingController _textController = TextEditingController(
    text: 'Hello DartNative Go',
  );
  double _fontSize = 17;
  int _styleIndex = 1; // 0 = Normal, 1 = Bold, 2 = Italic, 3 = Bold+Italic
  int _colorIndex = 0;
  int _flexIndex = 1; // 2 : 1

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  bool get _isBold => _styleIndex == 1 || _styleIndex == 3;
  bool get _isItalic => _styleIndex == 2 || _styleIndex == 3;

  String get _code {
    final text = escapeDartSingleQuoted(
      _textController.text.isEmpty ? 'Hello' : _textController.text,
    );
    final flex = _leftFlexValues[_flexIndex];
    final size = _fontSize.round();
    final weight = _isBold ? 'FontWeight.bold' : 'FontWeight.normal';
    final italicLine = _isItalic ? '\n          fontStyle: FontStyle.italic,' : '';
    final hex = _textColorHex[_colorIndex];

    return '''
// Expanded divides Row space by flex ratio ($flex : 1)
Row(
  children: [
    Expanded(
      flex: $flex, // takes $flex part(s) of available width
      child: Text(
        '$text',
        style: const TextStyle(
          fontSize: $size, // text size
          fontWeight: $weight,$italicLine
          color: Color($hex),
        ),
      ),
    ),
    const SizedBox(width: 8),
    const Expanded(
      flex: 1, // sibling takes 1 part
      child: Text('flex: 1'),
    ),
  ],
)''';
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final leftFlex = _leftFlexValues[_flexIndex];
    final label = _textController.text.isEmpty
        ? 'Hello DartNative Go'
        : _textController.text;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Row(
            children: [
              Expanded(
                flex: leftFlex,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.secondary,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _textColors[_colorIndex], width: 1.5),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: _fontSize,
                      fontWeight: _isBold ? FontWeight.bold : FontWeight.normal,
                      fontStyle:
                          _isItalic ? FontStyle.italic : FontStyle.normal,
                      color: _textColors[_colorIndex],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 1,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: theme.muted,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: theme.border, width: 1),
                  ),
                  child: Text(
                    'flex: 1',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: theme.mutedForeground,
                    ),
                  ),
                ),
              ),
            ],
          ),
          controls: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LearnTextInput(
                label: 'Text Content',
                controller: _textController,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              LearnControlGroup(
                label: 'Text Size (${_fontSize.round()} pt)',
                child: Slider(
                  value: _fontSize,
                  min: 12,
                  max: 26,
                  onChanged: (v) => setState(() => _fontSize = v),
                ),
              ),
              const SizedBox(height: 8),
              LearnControlGroup(
                label: 'Text Style',
                child: LearnChipSelector(
                  labels: const ['Normal', 'Bold', 'Italic', 'Bold + Italic'],
                  selectedIndex: _styleIndex,
                  onSelected: (int i) => setState(() => _styleIndex = i),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: LearnControlGroup(
                      label: 'Text Color',
                      child: LearnColorSwatches(
                        colors: _textColors,
                        selectedIndex: _colorIndex,
                        onSelected: (int i) => setState(() => _colorIndex = i),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  LearnControlGroup(
                    label: 'Expanded Flex',
                    child: LearnChipSelector(
                      labels: const ['1:1', '2:1', '3:1'],
                      selectedIndex: _flexIndex,
                      onSelected: (int i) => setState(() => _flexIndex = i),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 4. Bottomsheet
// ─────────────────────────────────────────────────────────────────────────────

class BottomSheetBasicExample extends StatefulWidget {
  final String themeMode;

  const BottomSheetBasicExample({super.key, required this.themeMode});

  @override
  State<BottomSheetBasicExample> createState() =>
      _BottomSheetBasicExampleState();
}

class _BottomSheetBasicExampleState extends State<BottomSheetBasicExample> {
  static const List<DNSheetDetent> _detents = [
    DNSheetDetent.contentFit,
    DNSheetDetent.medium,
    DNSheetDetent.large,
  ];
  static const List<String> _detentNames = ['contentFit', 'medium', 'large'];
  static const List<double> _radii = [16, 24, 32];

  late final TextEditingController _titleController = TextEditingController(
    text: 'Workspace Options',
  );
  int _detentIndex = 0;
  int _radiusIndex = 1;
  bool _showGrabber = true;
  String _status = 'Tap "Open Bottomsheet" to preview native sheet';
  DNSheetController? _activeSheet;

  @override
  void dispose() {
    try {
      _activeSheet?.dismiss();
    } catch (_) {}
    _titleController.dispose();
    super.dispose();
  }

  String get _code {
    final detent = _detentNames[_detentIndex];
    final radius = _radii[_radiusIndex].toInt();
    final title = escapeDartSingleQuoted(
      _titleController.text.isEmpty ? 'Options' : _titleController.text,
    );

    return '''
// Present a native bottom sheet with snap detents
showBottomSheet(
  context,
  detents: const [DNSheetDetent.$detent],
  initialDetent: DNSheetDetent.$detent,
  showGrabber: $_showGrabber, // drag handle pill
  cornerRadius: $radius,
  builder: (ctx, controller) => Padding(
    padding: const EdgeInsets.all(20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('$title'),
        Button(
          title: 'Close',
          onPressed: () => controller.dismiss(),
        ),
      ],
    ),
  ),
);''';
  }

  void _openSheet() {
    final detent = _detents[_detentIndex];
    final radius = _radii[_radiusIndex];
    final sheetTitle = _titleController.text.isEmpty
        ? 'Workspace Options'
        : _titleController.text;

    try {
      _activeSheet = showBottomSheet(
        context,
        detents: [detent],
        initialDetent: detent,
        showGrabber: _showGrabber,
        cornerRadius: radius,
        builder: (ctx, controller) => HostUiTheme(
          mode: widget.themeMode,
          child: Builder(
            builder: (ctx) {
              final theme = ctx.theme;
              return Container(
                color: theme.card,
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      sheetTitle,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: theme.foreground,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Detent: ${_detentNames[_detentIndex]} • Radius: ${radius.toInt()}',
                      style: TextStyle(
                        fontSize: 13,
                        color: theme.mutedForeground,
                      ),
                    ),
                    const SizedBox(height: 18),
                    Button(
                      title: 'Confirm Selection',
                      variant: ButtonVariant.filled,
                      onPressed: () {
                        if (mounted) {
                          setState(() {
                            _status = 'Selected "Confirm Selection" in sheet';
                          });
                        }
                        controller.dismiss();
                      },
                    ),
                    const SizedBox(height: 8),
                    Button(
                      title: 'Close Sheet',
                      variant: ButtonVariant.tinted,
                      onPressed: () => controller.dismiss(),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        onDismissed: () {
          _activeSheet = null;
          if (mounted) {
            setState(() {
              if (_status.startsWith('Opened')) {
                _status = 'Bottomsheet dismissed';
              }
            });
          }
        },
      );
      setState(() {
        _status = 'Opened ${_detentNames[_detentIndex]} bottomsheet';
      });
    } catch (e) {
      setState(() {
        _status = 'Bottomsheet unavailable on this host: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Button(
                title: 'Open Bottomsheet',
                variant: ButtonVariant.filled,
                onPressed: _openSheet,
              ),
              const SizedBox(height: 10),
              LearnStatusBox(text: _status),
            ],
          ),
          controls: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LearnTextInput(
                label: 'Sheet Title',
                controller: _titleController,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: LearnControlGroup(
                      label: 'Snap Detent',
                      child: LearnChipSelector(
                        labels: _detentNames,
                        selectedIndex: _detentIndex,
                        onSelected: (int i) => setState(() => _detentIndex = i),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  LearnControlGroup(
                    label: 'Radius',
                    child: LearnChipSelector(
                      labels: const ['16', '24', '32'],
                      selectedIndex: _radiusIndex,
                      onSelected: (int i) => setState(() => _radiusIndex = i),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Show Grabber Handle',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: theme.foreground,
                    ),
                  ),
                  Switch(
                    value: _showGrabber,
                    onChanged: (v) => setState(() => _showGrabber = v),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 5. Dialog
// ─────────────────────────────────────────────────────────────────────────────

class DialogBasicExample extends StatefulWidget {
  const DialogBasicExample({super.key});

  @override
  State<DialogBasicExample> createState() => _DialogBasicExampleState();
}

class _DialogBasicExampleState extends State<DialogBasicExample> {
  late final TextEditingController _titleController = TextEditingController(
    text: 'Build Ready',
  );
  late final TextEditingController _messageController = TextEditingController(
    text: 'Your DartNative Go bundle finished compiling.',
  );
  late final TextEditingController _buttonController = TextEditingController(
    text: 'Got it',
  );
  String _status = 'Edit title & description below, then tap Show Dialog';

  @override
  void dispose() {
    _titleController.dispose();
    _messageController.dispose();
    _buttonController.dispose();
    super.dispose();
  }

  String get _code {
    final title = escapeDartSingleQuoted(
      _titleController.text.isEmpty ? 'Alert' : _titleController.text,
    );
    final message = escapeDartSingleQuoted(_messageController.text);
    final action = escapeDartSingleQuoted(
      _buttonController.text.isEmpty ? 'OK' : _buttonController.text,
    );

    return '''
// Show a native platform alert dialog
await showAlert(
  context: context,
  title: '$title', // dialog heading
  message: '$message', // dialog description
  actions: const ['$action'],
);''';
  }

  Future<void> _openDialog() async {
    final title = _titleController.text.isEmpty
        ? 'Alert'
        : _titleController.text;
    final action = _buttonController.text.isEmpty
        ? 'OK'
        : _buttonController.text;
    try {
      await showAlert(
        context: context,
        title: title,
        message: _messageController.text,
        actions: [action],
      );
      if (!mounted) return;
      setState(() {
        _status = 'Dismissed "$title" dialog via "$action"';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Alert failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Button(
                title: 'Show Dialog',
                variant: ButtonVariant.filled,
                onPressed: _openDialog,
              ),
              const SizedBox(height: 10),
              LearnStatusBox(text: _status),
            ],
          ),
          controls: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LearnTextInput(
                label: 'Dialog Title',
                controller: _titleController,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              LearnTextInput(
                label: 'Dialog Description',
                controller: _messageController,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              LearnTextInput(
                label: 'Action Button Label',
                controller: _buttonController,
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 6. Confirmation Dialog
// ─────────────────────────────────────────────────────────────────────────────

class ConfirmationDialogBasicExample extends StatefulWidget {
  const ConfirmationDialogBasicExample({super.key});

  @override
  State<ConfirmationDialogBasicExample> createState() =>
      _ConfirmationDialogBasicExampleState();
}

class _ConfirmationDialogBasicExampleState
    extends State<ConfirmationDialogBasicExample> {
  static const List<List<String>> _actionPairs = [
    ['Cancel', 'Delete'],
    ['No', 'Yes'],
    ['Keep', 'Discard'],
  ];
  static const List<String> _pairLabels = [
    'Cancel / Delete',
    'No / Yes',
    'Keep / Discard',
  ];

  late final TextEditingController _titleController = TextEditingController(
    text: 'Delete Project?',
  );
  late final TextEditingController _messageController = TextEditingController(
    text: 'This action cannot be undone.',
  );
  int _pairIndex = 0;
  String _status = 'Waiting for user confirmation…';

  @override
  void dispose() {
    _titleController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  String get _code {
    final title = escapeDartSingleQuoted(
      _titleController.text.isEmpty ? 'Confirm?' : _titleController.text,
    );
    final message = escapeDartSingleQuoted(_messageController.text);
    final cancelLabel = _actionPairs[_pairIndex][0];
    final confirmLabel = _actionPairs[_pairIndex][1];

    return '''
// Ask for confirmation; returns tapped button index
final index = await showAlert(
  context: context,
  title: '$title', // prompt title
  message: '$message', // prompt description
  actions: const ['$cancelLabel', '$confirmLabel'],
);

// Index 1 means user tapped '$confirmLabel'
if (index == 1) {
  print('Confirmed');
}''';
  }

  Future<void> _askConfirmation() async {
    final pair = _actionPairs[_pairIndex];
    final title = _titleController.text.isEmpty
        ? 'Confirm?'
        : _titleController.text;
    try {
      final index = await showAlert(
        context: context,
        title: title,
        message: _messageController.text,
        actions: pair,
      );
      if (!mounted) return;
      setState(() {
        _status = index == 1
            ? 'Confirmed: tapped "${pair[1]}" (index 1)'
            : 'Cancelled: tapped "${pair[0]}" (index $index)';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'Confirmation failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Button(
                title: 'Show Confirmation Dialog',
                variant: ButtonVariant.filled,
                color: const Color(0xFFE11D48),
                onPressed: _askConfirmation,
              ),
              const SizedBox(height: 10),
              LearnStatusBox(
                text: _status,
                icon: CupertinoIcons.checkmark_shield,
              ),
            ],
          ),
          controls: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LearnTextInput(
                label: 'Prompt Title',
                controller: _titleController,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              LearnTextInput(
                label: 'Prompt Description',
                controller: _messageController,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              LearnControlGroup(
                label: 'Action Buttons',
                child: LearnChipSelector(
                  labels: _pairLabels,
                  selectedIndex: _pairIndex,
                  onSelected: (int i) => setState(() => _pairIndex = i),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 7. Sidebar
// ─────────────────────────────────────────────────────────────────────────────

class SidebarBasicExample extends StatefulWidget {
  const SidebarBasicExample({super.key});

  @override
  State<SidebarBasicExample> createState() => _SidebarBasicExampleState();
}

class _SidebarBasicExampleState extends State<SidebarBasicExample> {
  static const List<String> _menuItems = ['Overview', 'Projects', 'Settings'];
  static const List<IconData> _menuIcons = [
    CupertinoIcons.house_alt,
    CupertinoIcons.folder,
    CupertinoIcons.gear_alt,
  ];
  static const List<double> _openWidths = [145, 175, 210];

  final GlobalKey<SliderMenuContainerState> _sliderKey =
      GlobalKey<SliderMenuContainerState>();
  int _styleIndex = 0; // 0 = push, 1 = slideOver
  int _directionIndex = 0; // 0 = LEFT_TO_RIGHT, 1 = RIGHT_TO_LEFT
  int _widthIndex = 1;
  int _selectedMenu = 0;
  bool _isOpen = false;

  String get _code {
    final styleName = _styleIndex == 0 ? 'push' : 'slideOver';
    final dirName =
        _directionIndex == 0 ? 'LEFT_TO_RIGHT' : 'RIGHT_TO_LEFT';
    final width = _openWidths[_widthIndex].toInt();

    return '''
// Draggable sidebar container (toggle via sliderKey.currentState?.toggle())
SliderMenuContainer(
  sliderKey: sliderKey,
  isDraggable: true,
  style: DrawerStyle.$styleName, // push or slideOver
  slideDirection: SlideDirection.$dirName,
  sliderMenuOpenSize: $width,
  sliderMenu: SidebarMenu(), // drawer panel widget
  sliderMain: MainContent(), // active screen widget
)''';
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final openWidth = _openWidths[_widthIndex];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          previewPadding: EdgeInsets.zero,
          preview: ClipRRect(
            borderRadius: BorderRadius.circular(13),
            child: SizedBox(
              height: 215,
              child: SliderMenuContainer(
                sliderKey: _sliderKey,
                isDraggable: true,
                style: _styleIndex == 0
                    ? DrawerStyle.push
                    : DrawerStyle.slideOver,
                slideDirection: _directionIndex == 0
                    ? SlideDirection.LEFT_TO_RIGHT
                    : SlideDirection.RIGHT_TO_LEFT,
                sliderMenuOpenSize: openWidth,
                onOpenChanged: (open) {
                  if (mounted) setState(() => _isOpen = open);
                },
                sliderMenu: Container(
                  color: theme.sidebar,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 14,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(left: 6, bottom: 10),
                        child: Text(
                          'WORKSPACE',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: theme.mutedForeground,
                          ),
                        ),
                      ),
                      for (var i = 0; i < _menuItems.length; i++)
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            setState(() => _selectedMenu = i);
                            _sliderKey.currentState?.closeDrawer();
                          },
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 4),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: _selectedMenu == i
                                  ? theme.primary
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _menuIcons[i],
                                  size: 15,
                                  color: _selectedMenu == i
                                      ? theme.primaryForeground
                                      : theme.sidebarForeground,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _menuItems[i],
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: _selectedMenu == i
                                          ? theme.primaryForeground
                                          : theme.sidebarForeground,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                sliderMain: Container(
                  color: theme.card,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _sliderKey.currentState?.toggle(),
                            child: Container(
                              padding: const EdgeInsets.all(7),
                              decoration: BoxDecoration(
                                color: theme.secondary,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: theme.border,
                                  width: 1,
                                ),
                              ),
                              child: Icon(
                                CupertinoIcons.sidebar_left,
                                size: 17,
                                color: theme.foreground,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            _menuItems[_selectedMenu],
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: theme.foreground,
                            ),
                          ),
                        ],
                      ),
                      Expanded(
                        child: Center(
                          child: Text(
                            _isOpen
                                ? 'Pick an item or swipe to close'
                                : 'Tap the sidebar button or drag horizontally',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: theme.mutedForeground,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          controls: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Button(
                title: _isOpen ? 'Close Sidebar' : 'Open Sidebar',
                variant: ButtonVariant.tinted,
                onPressed: () => _sliderKey.currentState?.toggle(),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: LearnControlGroup(
                      label: 'Drawer Style',
                      child: LearnChipSelector(
                        labels: const ['push', 'slideOver'],
                        selectedIndex: _styleIndex,
                        onSelected: (int i) => setState(() => _styleIndex = i),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LearnControlGroup(
                      label: 'Open Width',
                      child: LearnChipSelector(
                        labels: const ['145', '175', '210'],
                        selectedIndex: _widthIndex,
                        onSelected: (int i) => setState(() => _widthIndex = i),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              LearnControlGroup(
                label: 'Slide Direction',
                child: LearnChipSelector(
                  labels: const ['Left → Right', 'Right → Left'],
                  selectedIndex: _directionIndex,
                  onSelected: (int i) {
                    _sliderKey.currentState?.closeDrawer();
                    setState(() => _directionIndex = i);
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}
