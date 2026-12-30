import 'dart:io';

import 'package:dartnative/dartnative.dart';

import '../../theme/host_ui_theme.dart';
import 'dart_syntax_highlighter.dart';
import 'learn_models.dart';

/// Clean Carbon / VS Code–style Dart code previewer.
///
/// Features:
/// - Minimal header (3 window dots + `A-` / `A+` font-size buttons adjusting
///   by 2px).
/// - Uses `Menlo` on iOS / `monospace` on Android for crisp code typography.
/// - Fixed right-aligned line numbers with generous spacing (no harsh divider).
/// - Exact monospace indentation via `RichText` + `TextSpan` powered by
///   [DartCodeTokenizer].
/// - Full unwrapped lines with smooth horizontal scrolling inside an
///   explicit-height viewport so it never collapses inside vertical scrolls.
class LearnCodeView extends StatefulWidget {
  const LearnCodeView({
    super.key,
    required this.lines,
    required this.stepId,
    this.compact = false,
    this.onEditValue,
  });

  final List<LearnCodeLine> lines;
  final String stepId;
  final bool compact;
  final void Function(String editKey)? onEditValue;

  @override
  State<LearnCodeView> createState() => _LearnCodeViewState();
}

final Signal _smartWrapEnabled = signal(false);

String _baseStepId(String stepId) {
  final idx = stepId.indexOf('_');
  return idx == -1 ? stepId : stepId.substring(0, idx);
}

class _LearnCodeViewState extends State<LearnCodeView> {
  static const double _stepSize = 2.0;
  static const double _minFontSize = 9.5;
  static const double _maxFontSize = 24.5;

  bool _addedVisible = false;
  late double _fontSize;
  VoidCallback? _wrapDisposer;

  bool get _wrapEnabled => _smartWrapEnabled.value as bool;

  @override
  void initState() {
    super.initState();
    _fontSize = widget.compact ? 13.5 : 14.5;
    _wrapDisposer = effect(() {
      _smartWrapEnabled.value;
      if (mounted) {
        setState(() {});
      }
    });
    _scheduleFadeIn();
  }

  @override
  void dispose() {
    _wrapDisposer?.call();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant LearnCodeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_baseStepId(oldWidget.stepId) != _baseStepId(widget.stepId)) {
      _addedVisible = false;
      _scheduleFadeIn();
    } else if (!_addedVisible) {
      _addedVisible = true;
    }
  }

  void _scheduleFadeIn() {
    Future.delayed(const Duration(milliseconds: 60), () {
      if (mounted) {
        setState(() {
          _addedVisible = true;
        });
      }
    });
  }

  void _decreaseFont() {
    final next = _fontSize - _stepSize;
    if (next >= _minFontSize) {
      setState(() => _fontSize = next);
    }
  }

  void _increaseFont() {
    final next = _fontSize + _stepSize;
    if (next <= _maxFontSize) {
      setState(() => _fontSize = next);
    }
  }

  void _toggleWrap() {
    _smartWrapEnabled.value = !_wrapEnabled;
  }

  String get _codeFontFamily => Platform.isIOS ? 'Menlo' : 'monospace';
  double get _lineHeight => _fontSize + 9.0;

  @override
  Widget build(BuildContext context) {
    final syntaxTheme =
        context.theme.isDark ? DartSyntaxTheme.dark : DartSyntaxTheme.light;
    final gutterColor = syntaxTheme.isDark
        ? const Color(0xFF252526)
        : const Color(0xFFF3F4F6);
    final gutterWidth = widget.lines.length >= 10 ? 38.0 : 32.0;
    final canDecrease = _fontSize - _stepSize >= _minFontSize;
    final canIncrease = _fontSize + _stepSize <= _maxFontSize;

    return LayoutBuilder(
      builder: (context, constraints) {
        final rawMax = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 360.0;
        // outer borders (2) + gutter + divider (1) + row horizontal padding (20)
        final availableCodeWidth = (rawMax - gutterWidth - 23.0).clamp(
          100.0,
          1200.0,
        );
        final bracketColorsByLine = DartBracketPairColorizer.colorizeLines(
          [for (final l in widget.lines) l.text],
          syntaxTheme,
        );
        final groups = _groupLines(
          widget.lines,
          availableCodeWidth,
          bracketColorsByLine,
        );
        final allVisualLines = <_VisualLine>[
          for (final g in groups) ...g.visualLines,
        ];
        const codeVerticalPad = 3.0;
        final contentHeight =
            allVisualLines.length * _lineHeight + (codeVerticalPad * 2);
        final minCodeViewportWidth = (rawMax - gutterWidth - 3.0).clamp(
          100.0,
          1200.0,
        );

        return Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: syntaxTheme.background,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: syntaxTheme.border, width: 1),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(13),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                // ── Header matching line-number gutter color ───────────────
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                  decoration: BoxDecoration(
                    color: gutterColor,
                    border: Border(
                      bottom: BorderSide(color: syntaxTheme.border, width: 1),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Code block',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: syntaxTheme.plainText.withValues(alpha: 0.78),
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _WrapToggleButton(
                            enabled: _wrapEnabled,
                            syntaxTheme: syntaxTheme,
                            onTap: _toggleWrap,
                          ),
                          const SizedBox(width: 6),
                          _FontSizeButton(
                            label: 'A-',
                            enabled: canDecrease,
                            syntaxTheme: syntaxTheme,
                            onTap: _decreaseFont,
                          ),
                          const SizedBox(width: 6),
                          _FontSizeButton(
                            label: 'A+',
                            enabled: canIncrease,
                            syntaxTheme: syntaxTheme,
                            onTap: _increaseFont,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // ── Full-height gutter with divider + full-width code ──────
                SizedBox(
                  height: contentHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        width: gutterWidth,
                        padding: const EdgeInsets.symmetric(
                          vertical: codeVerticalPad,
                        ),
                        decoration: BoxDecoration(
                          color: gutterColor,
                          border: Border(
                            right: BorderSide(
                              color: syntaxTheme.border,
                              width: 1,
                            ),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (int i = 0; i < allVisualLines.length; i++)
                              _buildLineNumber(
                                allVisualLines[i],
                                syntaxTheme,
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minWidth: minCodeViewportWidth,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: codeVerticalPad,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (int i = 0; i < groups.length; i++)
                                    _buildGroup(groups[i], syntaxTheme, i),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildLineNumber(
    _VisualLine vLine,
    DartSyntaxTheme syntaxTheme,
  ) {
    final line = vLine.source;
    final isAdded = line.kind == LearnLineKind.added;
    final isRemoved = line.kind == LearnLineKind.removed;
    final isFocused = line.kind != LearnLineKind.normal || line.editable;

    final Color gutterBg;
    if (isAdded) {
      gutterBg = syntaxTheme.isDark
          ? const Color(0xFF163322)
          : const Color(0xFFCCFFD8);
    } else if (isRemoved) {
      gutterBg = syntaxTheme.isDark
          ? const Color(0xFF421C22)
          : const Color(0xFFFFD7D5);
    } else {
      gutterBg = const Color(0x00000000);
    }

    if (vLine.lineNumber == null) {
      // Continuation line: no line number or diff marker, keeps gutter flush.
      return Container(
        height: _lineHeight,
        color: gutterBg,
      );
    }

    final diffChar = isAdded ? '+' : (isRemoved ? '-' : '');
    final diffColor = isAdded
        ? (syntaxTheme.isDark
            ? const Color(0xFF3FB950)
            : const Color(0xFF1A7F37))
        : (syntaxTheme.isDark
            ? const Color(0xFFF85149)
            : const Color(0xFFCF222E));

    return Container(
      height: _lineHeight,
      color: gutterBg,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '${vLine.lineNumber}',
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontFamily: _codeFontFamily,
                  fontSize: _fontSize - 2.5,
                  color: isFocused
                      ? syntaxTheme.plainText.withValues(alpha: 0.85)
                      : syntaxTheme.lineNumber,
                ),
              ),
            ),
          ),
          SizedBox(
            width: 8,
            child: Text(
              diffChar,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontFamily: _codeFontFamily,
                fontSize: _fontSize - 1.5,
                fontWeight: FontWeight.w700,
                color: diffColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  List<_CodeGroup> _groupLines(
    List<LearnCodeLine> lines,
    double availableCodeWidth,
    List<List<Color?>> bracketColorsByLine,
  ) {
    final result = <_CodeGroup>[];
    int lineNumber = 1;
    int idx = 0;
    while (idx < lines.length) {
      final line = lines[idx];
      if (line.kind == LearnLineKind.changed && line.blockId != null) {
        final blockId = line.blockId!;
        final start = lineNumber;
        final blockVisuals = <_VisualLine>[];
        while (idx < lines.length &&
            lines[idx].kind == LearnLineKind.changed &&
            lines[idx].blockId == blockId) {
          blockVisuals.addAll(
            _smartWrapLine(
              lines[idx],
              lineNumber,
              availableCodeWidth,
              bracketColorsByLine[idx],
            ),
          );
          idx++;
          lineNumber++;
        }
        result.add(
          _CodeGroup(
            kind: LearnLineKind.changed,
            blockId: blockId,
            startLineNumber: start,
            visualLines: blockVisuals,
          ),
        );
      } else {
        result.add(
          _CodeGroup(
            kind: line.kind,
            blockId: line.blockId,
            startLineNumber: lineNumber,
            visualLines: _smartWrapLine(
              line,
              lineNumber,
              availableCodeWidth,
              bracketColorsByLine[idx],
            ),
          ),
        );
        idx++;
        lineNumber++;
      }
    }
    return result;
  }

  /// Smart-wraps a long property/method chain across unnumbered continuation
  /// lines when it exceeds [availableCodeWidth]:
  ///
  /// 1. If the full line fits, keep it on a single line.
  /// 2. If splitting at `.` makes both halves fit, keep `key: Class` on line 1
  ///    and align `.method` directly beneath `Class`.
  /// 3. If the `Class` prefix is still too long (or `.method` would overflow),
  ///    break after `:` so **both** the class and method move to a new line
  ///    (and split again at `.` if that line is still wider than the viewport).
  List<_VisualLine> _smartWrapLine(
    LearnCodeLine line,
    int lineNumber,
    double availableCodeWidth,
    List<Color?> lineBracketColors,
  ) {
    final text = line.text;
    final showEditBadge =
        line.editable || line.kind == LearnLineKind.changed;
    final charWidth = _fontSize * 0.605;
    final pillAllowance = showEditBadge ? 24.0 : 0.0;

    bool fits(String s, {bool hasPill = false}) =>
        s.length * charWidth + (hasPill ? pillAllowance : 0.0) <=
        availableCodeWidth;

    if (!_wrapEnabled || fits(text, hasPill: true)) {
      return [
        _VisualLine(
          source: line,
          text: text,
          lineNumber: lineNumber,
          isContinuation: false,
          isLastSegment: true,
          bracketColors: lineBracketColors,
        ),
      ];
    }

    final splitIdx = _findSmartBreakIndex(text);
    if (splitIdx == null) {
      return [
        _VisualLine(
          source: line,
          text: text,
          lineNumber: lineNumber,
          isContinuation: false,
          isLastSegment: true,
          bracketColors: lineBracketColors,
        ),
      ];
    }

    final indentColumn = _continuationIndentColumn(text, splitIdx);
    final continuationIndent = ' ' * indentColumn;
    final firstPart = text.substring(0, splitIdx).trimRight();
    final firstColors = lineBracketColors.sublist(0, firstPart.length);

    final rawSecond = text.substring(splitIdx);
    final trimmedSecond = rawSecond.trimLeft();
    final trimmedOffset = rawSecond.length - trimmedSecond.length;
    final secondStart = splitIdx + trimmedOffset;
    final secondPart = '$continuationIndent$trimmedSecond';
    final secondColors = <Color?>[
      ...List<Color?>.filled(continuationIndent.length, null),
      ...lineBracketColors.sublist(secondStart, text.length),
    ];

    // If breaking at '.' keeps both the class line and aligned method line fit,
    // use the classic `key: Class` / `     .method` format.
    final dotSplitFits =
        text[splitIdx] == '.' &&
        fits(firstPart) &&
        fits(secondPart, hasPill: true);

    if (dotSplitFits) {
      return [
        _VisualLine(
          source: line,
          text: firstPart,
          lineNumber: lineNumber,
          isContinuation: false,
          isLastSegment: false,
          bracketColors: firstColors,
        ),
        _VisualLine(
          source: line,
          text: secondPart,
          lineNumber: null,
          isContinuation: true,
          isLastSegment: true,
          bracketColors: secondColors,
        ),
      ];
    }

    // Class itself is too long (or aligned method overflows): break after ':'
    // so both class and method move onto new indented line(s).
    final colonIdx = text.indexOf(':');
    if (colonIdx != -1 && colonIdx + 1 < text.length) {
      final leadingSpaces = _countLeadingSpaces(text);
      final valueIndent = ' ' * (leadingSpaces + 4);
      final keyPart = text.substring(0, colonIdx + 1).trimRight();
      final keyColors = lineBracketColors.sublist(0, keyPart.length);

      final rawValue = text.substring(colonIdx + 1);
      final trimmedValue = rawValue.trimLeft();
      final valueStart = colonIdx + 1 + (rawValue.length - trimmedValue.length);
      final valueLine = '$valueIndent$trimmedValue';
      final valueColors = <Color?>[
        ...List<Color?>.filled(valueIndent.length, null),
        ...lineBracketColors.sublist(valueStart, text.length),
      ];

      // If `    Class.method,` fits on its own line, keep them together.
      if (fits(valueLine, hasPill: true)) {
        return [
          _VisualLine(
            source: line,
            text: keyPart,
            lineNumber: lineNumber,
            isContinuation: false,
            isLastSegment: false,
            bracketColors: keyColors,
          ),
          _VisualLine(
            source: line,
            text: valueLine,
            lineNumber: null,
            isContinuation: true,
            isLastSegment: true,
            bracketColors: valueColors,
          ),
        ];
      }

      // Still too long: break `    Class` and `    .method` onto two lines.
      final valueDotIdx = _findSmartBreakIndex(valueLine);
      if (valueDotIdx != null && valueLine[valueDotIdx] == '.') {
        final vFirst = valueLine.substring(0, valueDotIdx).trimRight();
        final vFirstColors = valueColors.sublist(0, vFirst.length);
        final vRawSecond = valueLine.substring(valueDotIdx);
        final vTrimmedSecond = vRawSecond.trimLeft();
        final vSecondStart =
            valueDotIdx + (vRawSecond.length - vTrimmedSecond.length);
        final vSecond = '$valueIndent$vTrimmedSecond';
        final vSecondColors = <Color?>[
          ...List<Color?>.filled(valueIndent.length, null),
          ...valueColors.sublist(vSecondStart, valueLine.length),
        ];

        return [
          _VisualLine(
            source: line,
            text: keyPart,
            lineNumber: lineNumber,
            isContinuation: false,
            isLastSegment: false,
            bracketColors: keyColors,
          ),
          _VisualLine(
            source: line,
            text: vFirst,
            lineNumber: null,
            isContinuation: true,
            isLastSegment: false,
            bracketColors: vFirstColors,
          ),
          _VisualLine(
            source: line,
            text: vSecond,
            lineNumber: null,
            isContinuation: true,
            isLastSegment: true,
            bracketColors: vSecondColors,
          ),
        ];
      }

      return [
        _VisualLine(
          source: line,
          text: keyPart,
          lineNumber: lineNumber,
          isContinuation: false,
          isLastSegment: false,
          bracketColors: keyColors,
        ),
        _VisualLine(
          source: line,
          text: valueLine,
          lineNumber: null,
          isContinuation: true,
          isLastSegment: true,
          bracketColors: valueColors,
        ),
      ];
    }

    // No ':' on line (standalone expression): split at '.'.
    return [
      _VisualLine(
        source: line,
        text: firstPart,
        lineNumber: lineNumber,
        isContinuation: false,
        isLastSegment: false,
        bracketColors: firstColors,
      ),
      _VisualLine(
        source: line,
        text: secondPart,
        lineNumber: null,
        isContinuation: true,
        isLastSegment: true,
        bracketColors: secondColors,
      ),
    ];
  }

  /// Finds a clean break before a `.member` call (e.g. `BorderRadius.circular(`)
  /// outside string literals and nested parentheses. Falls back to breaking
  /// right after `:` when no `.` break point exists.
  int? _findSmartBreakIndex(String text) {
    final colonIdx = text.indexOf(':');
    final searchStart = colonIdx != -1 ? colonIdx + 1 : 0;
    bool inSingle = false;
    bool inDouble = false;
    int parenDepth = 0;

    for (int i = searchStart; i < text.length; i++) {
      final ch = text[i];
      if (ch == '\\' && (inSingle || inDouble)) {
        i++;
        continue;
      }
      if (ch == "'" && !inDouble) {
        inSingle = !inSingle;
        continue;
      }
      if (ch == '"' && !inSingle) {
        inDouble = !inDouble;
        continue;
      }
      if (inSingle || inDouble) continue;

      if (ch == '(') {
        parenDepth++;
      } else if (ch == ')') {
        if (parenDepth > 0) parenDepth--;
      } else if (ch == '.' && parenDepth == 0 && i > searchStart) {
        final prev = text[i - 1];
        if (prev != ' ' && prev != ':') {
          return i;
        }
      }
    }

    if (colonIdx != -1 && colonIdx + 1 < text.length) {
      final afterColon = text.substring(colonIdx + 1).trim();
      if (afterColon.isNotEmpty) {
        return colonIdx + 1;
      }
    }
    return null;
  }

  int _continuationIndentColumn(String text, int splitIdx) {
    if (splitIdx < text.length && text[splitIdx] == '.') {
      int start = splitIdx - 1;
      while (start >= 0) {
        final c = text.codeUnitAt(start);
        final isIdent =
            (c >= 65 && c <= 90) ||
            (c >= 97 && c <= 122) ||
            (c >= 48 && c <= 57) ||
            c == 95;
        if (!isIdent) break;
        start--;
      }
      return start + 1;
    }
    return _countLeadingSpaces(text) + 4;
  }

  int _countLeadingSpaces(String text) {
    int count = 0;
    while (count < text.length && text[count] == ' ') {
      count++;
    }
    return count;
  }

  Widget _buildGroup(
    _CodeGroup group,
    DartSyntaxTheme syntaxTheme,
    int groupIndex,
  ) {
    if (group.kind == LearnLineKind.changed) {
      final signature = group.visualLines.map((l) => l.text).join('\n');
      return AnimatedSwitcher(
        duration: const Duration(milliseconds: 240),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: child,
        ),
        child: Column(
          key: ValueKey('${group.blockId ?? groupIndex}_$signature'),
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int j = 0; j < group.visualLines.length; j++)
              _buildCodeLineRow(group.visualLines[j], syntaxTheme),
          ],
        ),
      );
    }

    final content = group.visualLines.length == 1
        ? _buildCodeLineRow(group.visualLines.first, syntaxTheme)
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (int j = 0; j < group.visualLines.length; j++)
                _buildCodeLineRow(group.visualLines[j], syntaxTheme),
            ],
          );

    if (group.kind == LearnLineKind.added) {
      return AnimatedOpacity(
        duration: const Duration(milliseconds: 280),
        opacity: _addedVisible ? 1.0 : 0.0,
        child: content,
      );
    }

    return content;
  }

  Widget _buildCodeLineRow(
    _VisualLine vLine,
    DartSyntaxTheme syntaxTheme,
  ) {
    final line = vLine.source;
    final text = vLine.text;
    final isBold =
        line.kind == LearnLineKind.highlighted || line.editable;
    final showEditBadge =
        vLine.isLastSegment &&
        (line.editable || line.kind == LearnLineKind.changed);
    final highlightColor = syntaxTheme.isDark
        ? const Color(0xFF4FC1FF)
        : const Color(0xFF0070C1);

    final rowBg = switch (line.kind) {
      LearnLineKind.added => syntaxTheme.addedLineBg,
      LearnLineKind.removed => syntaxTheme.isDark
          ? const Color(0xFF301A1F)
          : const Color(0xFFFFEBE9),
      LearnLineKind.changed => highlightColor.withValues(alpha: 0.14),
      LearnLineKind.highlighted => highlightColor.withValues(alpha: 0.12),
      LearnLineKind.normal => const Color(0x00000000),
    };

    final baseStyle = TextStyle(
      fontFamily: _codeFontFamily,
      fontSize: _fontSize,
      fontWeight: isBold ? FontWeight.w600 : FontWeight.w400,
      color: syntaxTheme.plainText,
      height: 1.0,
    );

    final colonIdx = text.indexOf(':');
    final hasPropertyValue = showEditBadge && colonIdx != -1;

    final VoidCallback? onRowTap =
        (line.editKey != null && widget.onEditValue != null)
        ? () => widget.onEditValue!(line.editKey!)
        : null;

    Widget wrapTap(Widget child) {
      if (onRowTap == null) return child;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onRowTap,
        child: child,
      );
    }

    if (hasPropertyValue) {
      final keyWithSpace = _keyWithLeadingSpace(text, colonIdx);
      final afterKey = text.substring(keyWithSpace.length);
      final trimmedRight = afterKey.trimRight();
      final hasComma = trimmedRight.endsWith(',');
      final valueText = hasComma
          ? trimmedRight.substring(0, trimmedRight.length - 1)
          : trimmedRight;

      return wrapTap(
        Container(
          height: _lineHeight,
          color: rowBg,
          padding: const EdgeInsets.only(left: 8, right: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _buildRichTokens(
                keyWithSpace,
                baseStyle,
                syntaxTheme,
                bracketColors: vLine.bracketColors,
                charOffset: 0,
              ),
              _buildHighlightedValuePills(
                valueText,
                baseStyle,
                syntaxTheme,
                highlightColor,
                editKey: line.editKey,
                bracketColors: vLine.bracketColors,
                charOffset: keyWithSpace.length,
              ),
              if (hasComma)
                Text(
                  ',',
                  maxLines: 1,
                  softWrap: false,
                  style: baseStyle,
                ),
            ],
          ),
        ),
      );
    }

    // Editable positional values (e.g. `      'Hello',`, `CupertinoIcons.star_fill,`)
    // and continuation lines (e.g. `        .circular(12),`).
    if (showEditBadge) {
      final leadingCount = _countLeadingSpaces(text);
      final indent = text.substring(0, leadingCount);
      final trimmed = text.substring(leadingCount).trimRight();
      final hasComma = trimmed.endsWith(',');
      final valueText = hasComma
          ? trimmed.substring(0, trimmed.length - 1)
          : trimmed;

      return wrapTap(
        Container(
          height: _lineHeight,
          color: rowBg,
          padding: const EdgeInsets.only(left: 8, right: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (indent.isNotEmpty)
                _buildRichTokens(
                  indent,
                  baseStyle,
                  syntaxTheme,
                  bracketColors: vLine.bracketColors,
                  charOffset: 0,
                ),
              _buildHighlightedValuePills(
                valueText,
                baseStyle,
                syntaxTheme,
                highlightColor,
                editKey: line.editKey,
                bracketColors: vLine.bracketColors,
                charOffset: leadingCount,
              ),
              if (hasComma)
                Text(
                  ',',
                  maxLines: 1,
                  softWrap: false,
                  style: baseStyle,
                ),
            ],
          ),
        ),
      );
    }

    return wrapTap(
      Container(
        height: _lineHeight,
        color: rowBg,
        padding: const EdgeInsets.only(left: 8, right: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _buildRichTokens(
              text,
              baseStyle,
              syntaxTheme,
              bracketColors: vLine.bracketColors,
              charOffset: 0,
            ),
          ],
        ),
      ),
    );
  }

  /// Highlights the changeable value token using a uniform highlight color
  /// (`20%` opacity, `4px` radius, extra `1px` top padding). For enum values
  /// (e.g. `Color.blue`, `MainAxisAlignment.center`), starts the highlight from
  /// the dot (`.blue ⌄`).
  Widget _buildHighlightedValuePills(
    String valueText,
    TextStyle baseStyle,
    DartSyntaxTheme syntaxTheme,
    Color highlightColor, {
    String? editKey,
    required List<Color?> bracketColors,
    required int charOffset,
  }) {
    final tokens = DartCodeTokenizer.tokenizeLine(valueText);
    final tokenStarts = <int>[];
    int cursor = charOffset;
    for (final t in tokens) {
      tokenStarts.add(cursor);
      cursor += t.text.length;
    }

    int lastValueIdx = -1;
    for (int i = tokens.length - 1; i >= 0; i--) {
      if (tokens[i].kind != DartTokenKind.punctuation &&
          tokens[i].kind != DartTokenKind.whitespace) {
        lastValueIdx = i;
        break;
      }
    }

    // For enum values, include the preceding `.` in the highlight container.
    int highlightStart = lastValueIdx;
    bool startsWithDot = false;
    if (lastValueIdx > 0 &&
        tokens[lastValueIdx].kind == DartTokenKind.enumValue &&
        tokens[lastValueIdx - 1].text == '.') {
      highlightStart = lastValueIdx - 1;
      startsWithDot = true;
    }

    final children = <Widget>[];
    for (int i = 0; i < tokens.length; i++) {
      if (i == highlightStart && lastValueIdx != -1) {
        final pillSpans = <InlineSpan>[
          for (int k = highlightStart; k <= lastValueIdx; k++)
            ..._spansForToken(
              tokens[k],
              tokenStarts[k],
              bracketColors,
              baseStyle,
              syntaxTheme,
            ),
        ];

        final iconColor = syntaxTheme.colorFor(tokens[lastValueIdx].kind);

        final pill = Container(
          padding: EdgeInsets.fromLTRB(startsWithDot ? 0 : 4, 2, 2, 1),
          decoration: BoxDecoration(
            color: highlightColor.withValues(alpha: 0.20),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              RichText(
                maxLines: 1,
                overflow: TextOverflow.visible,
                text: TextSpan(
                  style: baseStyle,
                  children: pillSpans,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                CupertinoIcons.chevron_down,
                size: 10.5,
                color: iconColor,
              ),
            ],
          ),
        );

        children.add(
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: (editKey != null && widget.onEditValue != null)
                ? () => widget.onEditValue!(editKey)
                : null,
            child: pill,
          ),
        );
        i = lastValueIdx;
      } else {
        final tok = tokens[i];
        final tokColor = _bracketColorAt(tokenStarts[i], tok.text, bracketColors) ??
            syntaxTheme.colorFor(tok.kind);
        children.add(
          Text(
            tok.text,
            maxLines: 1,
            softWrap: false,
            style: baseStyle.copyWith(color: tokColor),
          ),
        );
      }
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: children,
    );
  }

  String _keyWithLeadingSpace(String text, int colonIdx) {
    int end = colonIdx + 1;
    while (end < text.length && text[end] == ' ') {
      end++;
    }
    return text.substring(0, end);
  }

  Color? _bracketColorAt(
    int startOffset,
    String text,
    List<Color?> bracketColors,
  ) {
    if (text.length == 1 && startOffset >= 0 && startOffset < bracketColors.length) {
      return bracketColors[startOffset];
    }
    return null;
  }

  List<InlineSpan> _spansForToken(
    DartToken token,
    int startOffset,
    List<Color?> bracketColors,
    TextStyle baseStyle,
    DartSyntaxTheme syntaxTheme,
  ) {
    final defaultColor = syntaxTheme.colorFor(token.kind);
    if (token.kind == DartTokenKind.comment ||
        token.kind == DartTokenKind.string) {
      return [
        TextSpan(
          text: token.text,
          style: baseStyle.copyWith(color: defaultColor),
        ),
      ];
    }

    bool hasBracket = false;
    for (int j = 0; j < token.text.length; j++) {
      final idx = startOffset + j;
      if (idx >= 0 && idx < bracketColors.length && bracketColors[idx] != null) {
        hasBracket = true;
        break;
      }
    }

    if (!hasBracket) {
      return [
        TextSpan(
          text: token.text,
          style: baseStyle.copyWith(color: defaultColor),
        ),
      ];
    }

    final spans = <InlineSpan>[];
    for (int j = 0; j < token.text.length; j++) {
      final idx = startOffset + j;
      final bColor = (idx >= 0 && idx < bracketColors.length)
          ? bracketColors[idx]
          : null;
      spans.add(
        TextSpan(
          text: token.text[j],
          style: baseStyle.copyWith(color: bColor ?? defaultColor),
        ),
      );
    }
    return spans;
  }

  Widget _buildRichTokens(
    String text,
    TextStyle baseStyle,
    DartSyntaxTheme syntaxTheme, {
    required List<Color?> bracketColors,
    required int charOffset,
  }) {
    final tokens = DartCodeTokenizer.tokenizeLine(text);
    final spanChildren = <InlineSpan>[];
    int cursor = charOffset;
    for (final token in tokens) {
      spanChildren.addAll(
        _spansForToken(token, cursor, bracketColors, baseStyle, syntaxTheme),
      );
      cursor += token.text.length;
    }

    return RichText(
      maxLines: 1,
      overflow: TextOverflow.visible,
      text: TextSpan(
        text: text.isEmpty ? ' ' : null,
        style: baseStyle,
        children: text.isEmpty ? null : spanChildren,
      ),
    );
  }

}

class _WrapToggleButton extends StatelessWidget {
  const _WrapToggleButton({
    required this.enabled,
    required this.syntaxTheme,
    required this.onTap,
  });

  final bool enabled;
  final DartSyntaxTheme syntaxTheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final activeColor = syntaxTheme.isDark
        ? const Color(0xFF4FC1FF)
        : const Color(0xFF0070C1);
    final bgColor = enabled
        ? activeColor.withValues(alpha: 0.18)
        : (syntaxTheme.isDark
              ? const Color(0xFF2D2D2D)
              : const Color(0xFFE5E7EB));

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Icon(
          CupertinoIcons.return_icon,
          size: 13,
          color: enabled
              ? activeColor
              : syntaxTheme.mutedIcon.withValues(alpha: 0.75),
        ),
      ),
    );
  }
}

class _FontSizeButton extends StatelessWidget {
  const _FontSizeButton({
    required this.label,
    required this.enabled,
    required this.syntaxTheme,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final DartSyntaxTheme syntaxTheme;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onTap : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: syntaxTheme.isDark
              ? const Color(0xFF2D2D2D)
              : const Color(0xFFE5E7EB),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: enabled
                ? syntaxTheme.plainText
                : syntaxTheme.mutedIcon.withValues(alpha: 0.45),
          ),
        ),
      ),
    );
  }
}

class _VisualLine {
  const _VisualLine({
    required this.source,
    required this.text,
    required this.lineNumber,
    required this.isContinuation,
    required this.isLastSegment,
    required this.bracketColors,
  });

  final LearnCodeLine source;
  final String text;
  final int? lineNumber;
  final bool isContinuation;
  final bool isLastSegment;
  final List<Color?> bracketColors;
}

class _CodeGroup {
  const _CodeGroup({
    required this.kind,
    required this.blockId,
    required this.startLineNumber,
    required this.visualLines,
  });

  final LearnLineKind kind;
  final String? blockId;
  final int startLineNumber;
  final List<_VisualLine> visualLines;
}
