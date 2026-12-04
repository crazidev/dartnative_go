import 'dart:convert';
import 'dart:typed_data';

import 'package:dartnative/dartnative.dart';
import 'package:dngo_api/host_api.dart';

import '../theme/host_ui_theme.dart';

/// Decodes a manifest icon. Accepts raw base64 or a data URL.
Uint8List? _decodeIcon(String? encoded) {
  if (encoded == null) return null;
  var raw = encoded.trim();
  if (raw.isEmpty) return null;
  final comma = raw.indexOf(',');
  if (raw.startsWith('data:') && comma != -1) {
    raw = raw.substring(comma + 1).trim();
  }
  try {
    final bytes = base64Decode(raw);
    if (!_isRasterIcon(bytes)) return null;
    return bytes;
  } catch (_) {
    return null;
  }
}

bool _isRasterIcon(Uint8List bytes) {
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return true;
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return true;
  }
  if (bytes.length >= 6 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38) {
    return true;
  }
  return bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50;
}

enum ProjectPosition {
  first,
  firstAndLast,
  middle,
  last;

  /// Row position for [index] in a list of [length] items.
  static ProjectPosition at(int index, int length) {
    if (length <= 1) return ProjectPosition.firstAndLast;
    if (index == 0) return ProjectPosition.first;
    if (index == length - 1) return ProjectPosition.last;
    return ProjectPosition.middle;
  }
}

/// Card item representing a discovered or recent project.
///
/// Pressed state scales slightly and tints the row for click feedback.
class ProjectCard extends StatefulWidget {
  final DartGoProject project;

  /// `Function`, not `ValueChanged`: guest closures are `dynamic Function()`.
  final Function onTap;

  /// Optional long-press handler (project actions / DevTools sheet).
  final Function? onLongPress;

  /// When true and [project.isActive], shows the Online pill. Recent lists
  /// pass false so status lives only in the active-servers section.
  final bool showActiveBadge;

  final ProjectPosition position;

  const ProjectCard({
    super.key,
    required this.project,
    required this.onTap,
    this.onLongPress,
    this.showActiveBadge = true,
    required this.position,
  });

  @override
  State<ProjectCard> createState() => _ProjectCardState();
}

class _ProjectCardState extends State<ProjectCard> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  /// App icon from the manifest's base64 payload, then the icon URL, then
  /// the host logo. The base64 value changes with the content hash, so a
  /// replaced icon paints on the next project snapshot.
  Widget _projectImage(DartGoProject project) {
    final bytes = _decodeIcon(project.iconBase64);
    if (bytes != null) {
      return Image.memory(
        bytes,
        key: ValueKey('${project.url}|${project.iconBase64.hashCode}'),
        width: 42,
        height: 42,
        fit: BoxFit.cover,
      );
    }
    final iconUrl = project.iconUrl;
    if (iconUrl != null && iconUrl.isNotEmpty) {
      return Image.network(
        iconUrl,
        key: ValueKey(iconUrl),
        width: 42,
        height: 42,
        fit: BoxFit.cover,
        cachePolicy: ImageCachePolicy.standard,
      );
    }
    return Image.asset(
      'assets/dn-logo.png',
      width: 42,
      height: 42,
      fit: BoxFit.contain,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final project = widget.project;
    final showOnline = widget.showActiveBadge && project.isActive;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      onTap: () => widget.onTap(project),
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              _setPressed(false);
              widget.onLongPress!(project);
            },
      child: AnimatedScale(
        scale: _pressed ? 0.98 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: ClipRRect(
          borderRadius: widget.position == ProjectPosition.firstAndLast
              ? BorderRadius.circular(15)
              : BorderRadius.vertical(
                  bottom: widget.position == ProjectPosition.last
                      ? Radius.circular(20)
                      : Radius.circular(0),
                  top: widget.position == ProjectPosition.first
                      ? Radius.circular(20)
                      : Radius.circular(0),
                ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
            decoration: BoxDecoration(
              // color: _pressed ? theme.muted.withOpacity(0.55) : null,
              color: theme.secondary,
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 42,
                    height: 42,
                    child: _projectImage(project),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        project.appName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: theme.cardForeground,
                          letterSpacing: -0.1,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        project.url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontFamily: 'Courier',
                          color: theme.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                if (showOnline)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x1F34C759),
                      borderRadius: theme.radius.full,
                      border: Border.all(
                        color: const Color(0x4034C759),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: Color(0xFF34C759),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Text(
                          'Online',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF34C759),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Icon(
                    CupertinoIcons.chevron_right,
                    size: 20,
                    color: theme.mutedForeground,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
