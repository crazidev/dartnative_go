import 'dart:async';

import 'package:dartnative/dartnative.dart';

import '../theme/host_ui_theme.dart';

/// Category of an interactive example on the DartNative Go Learn screen.
enum LearnCategory {
  basics,
  plugins,
}

/// Metadata and builder for a single Learn example item.
///
/// [builder] is typed as [Function] (`Widget Function(String themeMode)`) so
/// interpreted guest closures pass across widget boundaries without nominal
/// function-type rejection.
class LearnExampleEntry {
  final String id;
  final String title;
  final String subtitle;
  final String description;
  final LearnCategory category;
  final String? packageName;
  final IconData icon;
  final Function builder;

  const LearnExampleEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.description,
    required this.category,
    this.packageName,
    required this.icon,
    required this.builder,
  });
}

/// Full-screen detail route for a [LearnExampleEntry].
///
/// Wraps its own [HostUiTheme] scope because each native pushed route is a
/// separate screen tree and does not inherit the root launcher scope.
/// Renders **Title → Description → Preview → Code** in a single [Column].
class LearnDetailPage extends StatelessWidget {
  final LearnExampleEntry entry;
  final String themeMode;

  const LearnDetailPage({
    super.key,
    required this.entry,
    required this.themeMode,
  });

  @override
  Widget build(BuildContext context) {
    return HostUiTheme(
      mode: themeMode,
      child: Builder(
        builder: (context) {
          final theme = context.theme;
          final badgeText = entry.packageName != null
              ? entry.packageName!
              : 'BASIC WIDGET';

          return Scaffold(
            backgroundColor: theme.background,
            appBar: AppBar(
              brightness: theme.brightness,
              backgroundColor: theme.background,
              centerTitle: false,
              titleGlassBackground: false,
              title: Text(
                entry.title,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: theme.foreground,
                ),
              ),
            ),
            body: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 36),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: theme.secondary,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: theme.border, width: 1),
                    ),
                    child: Text(
                      badgeText,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        fontFamily:
                            entry.packageName != null ? 'Courier' : null,
                        color: theme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    entry.title,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: theme.foreground,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    entry.description,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.4,
                      color: theme.mutedForeground,
                    ),
                  ),
                  const SizedBox(height: 20),
                  entry.builder(themeMode) as Widget,
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Interactive preview card placed above [LearnCodeCard] in the same [Column].
///
/// Combines a live [preview] stage on top with optional interactive [controls]
/// underneath so learners can tweak props and watch both the UI and code react.
class LearnPreviewCard extends StatelessWidget {
  final Widget preview;
  final Widget? controls;
  final EdgeInsets previewPadding;

  const LearnPreviewCard({
    super.key,
    required this.preview,
    this.controls,
    this.previewPadding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'PREVIEW',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: theme.mutedForeground,
              ),
            ),
            if (controls != null)
              Text(
                'Interactive',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: theme.primary,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: theme.secondary,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: theme.border, width: 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                margin: const EdgeInsets.all(10),
                padding: previewPadding,
                decoration: BoxDecoration(
                  color: theme.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: theme.border, width: 1),
                ),
                child: preview,
              ),
              if (controls != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 2, 12, 14),
                  child: controls!,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Minimal commented code block placed right below [LearnPreviewCard] in the
/// same [Column], with line numbers, comment tinting, and a one-tap Copy pill.
class LearnCodeCard extends StatefulWidget {
  final String code;

  const LearnCodeCard({super.key, required this.code});

  @override
  State<LearnCodeCard> createState() => _LearnCodeCardState();
}

class _LearnCodeCardState extends State<LearnCodeCard> {
  bool _copied = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  void _copyCode() {
    try {
      Clipboard.setData(ClipboardData(text: widget.code));
    } catch (_) {}
    setState(() {
      _copied = true;
    });
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() {
          _copied = false;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final lines = widget.code.trimRight().split('\n');

    const codeBg = Color(0xFF111618);
    const codeBorder = Color(0xFF232D31);
    const gutterColor = Color(0xFF56676D);
    const codeTextColor = Color(0xFFECF2F4);
    const commentTextColor = Color(0xFF6DC7A4);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'MINIMAL CODE',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: theme.mutedForeground,
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _copyCode,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: theme.secondary,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: theme.border, width: 1),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _copied
                          ? CupertinoIcons.checkmark_alt
                          : CupertinoIcons.doc_on_doc,
                      size: 13,
                      color: _copied ? theme.primary : theme.mutedForeground,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _copied ? 'Copied' : 'Copy',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: _copied ? theme.primary : theme.foreground,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
          decoration: BoxDecoration(
            color: codeBg,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: codeBorder, width: 1),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < lines.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 1.5),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 24,
                          child: Text(
                            '${i + 1}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontFamily: 'Courier',
                              color: gutterColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        _buildCodeLine(
                          lines[i],
                          codeTextColor: codeTextColor,
                          commentTextColor: commentTextColor,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCodeLine(
    String line, {
    required Color codeTextColor,
    required Color commentTextColor,
  }) {
    if (line.isEmpty) {
      return const Text(
        ' ',
        style: TextStyle(fontSize: 12.5, fontFamily: 'Courier'),
      );
    }

    final trimmed = line.trimLeft();
    if (trimmed.startsWith('//')) {
      return Text(
        line,
        style: TextStyle(
          fontSize: 12.5,
          fontFamily: 'Courier',
          color: commentTextColor,
        ),
      );
    }

    // Highlight trailing ` // ...` comments without splitting URLs (`https://`).
    final commentIndex = line.indexOf(' //');
    if (commentIndex >= 0) {
      final codePart = line.substring(0, commentIndex);
      final commentPart = line.substring(commentIndex);
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            codePart,
            style: TextStyle(
              fontSize: 12.5,
              fontFamily: 'Courier',
              color: codeTextColor,
            ),
          ),
          Text(
            commentPart,
            style: TextStyle(
              fontSize: 12.5,
              fontFamily: 'Courier',
              color: commentTextColor,
            ),
          ),
        ],
      );
    }

    return Text(
      line,
      style: TextStyle(
        fontSize: 12.5,
        fontFamily: 'Courier',
        color: codeTextColor,
      ),
    );
  }
}

/// Labeled control group inside a [LearnPreviewCard].
class LearnControlGroup extends StatelessWidget {
  final String label;
  final Widget child;

  const LearnControlGroup({
    super.key,
    required this.label,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: theme.mutedForeground,
          ),
        ),
        const SizedBox(height: 6),
        child,
      ],
    );
  }
}

/// Horizontal row of compact selectable option chips.
class LearnChipSelector extends StatelessWidget {
  final List<String> labels;
  final int selectedIndex;
  final Function onSelected;

  const LearnChipSelector({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++) ...[
            if (i > 0) const SizedBox(width: 6),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelected(i),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: selectedIndex == i ? theme.primary : theme.card,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: selectedIndex == i ? theme.primary : theme.border,
                    width: 1,
                  ),
                ),
                child: Text(
                  labels[i],
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: selectedIndex == i
                        ? theme.primaryForeground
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

/// Tappable circular color swatches for interactive color editing.
class LearnColorSwatches extends StatelessWidget {
  final List<Color> colors;
  final int selectedIndex;
  final Function onSelected;

  const LearnColorSwatches({
    super.key,
    required this.colors,
    required this.selectedIndex,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < colors.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelected(i),
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: colors[i],
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selectedIndex == i
                        ? theme.foreground
                        : theme.border,
                    width: selectedIndex == i ? 2.5 : 1,
                  ),
                ),
                child: selectedIndex == i
                    ? const Center(
                        child: Icon(
                          CupertinoIcons.checkmark_alt,
                          size: 16,
                          color: Color(0xFFFFFFFF),
                        ),
                      )
                    : null,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Compact themed text field for editing titles, descriptions, URLs, or text
/// live inside an interactive [LearnPreviewCard].
class LearnTextInput extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final Function onChanged;
  final String? hintText;

  const LearnTextInput({
    super.key,
    required this.label,
    required this.controller,
    required this.onChanged,
    this.hintText,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return LearnControlGroup(
      label: label,
      child: Container(
        decoration: BoxDecoration(
          color: theme.card,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: theme.border, width: 1),
        ),
        child: TextField(
          controller: controller,
          style: TextStyle(
            fontSize: 13,
            color: theme.foreground,
          ),
          cursorColor: theme.primary,
          decoration: InputDecoration(
            hintText: hintText ?? label,
            hintStyle: TextStyle(
              fontSize: 13,
              color: theme.mutedForeground,
            ),
            filled: false,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 11,
              vertical: 10,
            ),
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
          ),
          onChanged: (value) => onChanged(value),
        ),
      ),
    );
  }
}

/// Status banner shown inside plugin/dialog previews to display return values
/// or error details clearly.
class LearnStatusBox extends StatelessWidget {
  final String text;
  final IconData icon;

  const LearnStatusBox({
    super.key,
    required this.text,
    this.icon = CupertinoIcons.info_circle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: theme.muted,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.border, width: 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              icon,
              size: 15,
              color: theme.primary,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.35,
                color: theme.foreground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Formats a single-quoted Dart string literal safely for live code snippets.
String escapeDartSingleQuoted(String raw) {
  return raw
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll('\n', r'\n');
}
