import 'dart:async';

import 'package:dartnative/dartnative.dart';

import '../../theme/host_ui_theme.dart';
import 'devtool_records.dart';
import 'devtool_widgets.dart';

/// Every log in [logs]. Tap a row to copy the level, time, message, and stack.
class LogListView extends StatefulWidget {
  final HostUiThemeData theme;
  final List<DevToolLogEntry> logs;

  const LogListView({super.key, required this.theme, required this.logs});

  @override
  State<LogListView> createState() => _LogListViewState();
}

enum _LogFilter { all, errors, other }

class _LogListViewState extends State<LogListView> {
  _LogFilter _filter = _LogFilter.all;
  int? _copied;
  Timer? _copiedTimer;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  bool _visible(DevToolLogEntry entry) {
    switch (_filter) {
      case _LogFilter.all:
        return true;
      case _LogFilter.errors:
        return entry.level == DevToolLogLevel.error;
      case _LogFilter.other:
        return entry.level != DevToolLogLevel.error;
    }
  }

  void _copy(int index, DevToolLogEntry entry) {
    Clipboard.setData(ClipboardData(text: logCopyText(entry)));
    _copiedTimer?.cancel();
    setState(() => _copied = index);
    _copiedTimer = Timer(const Duration(milliseconds: 1200), () {
      if (!mounted) return;
      setState(() => _copied = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final visible = <int>[];
    for (var i = 0; i < widget.logs.length; i++) {
      if (_visible(widget.logs[i])) visible.add(i);
    }
    return Column(
      children: [
        Row(
          children: [
            _chip(theme, 'All', _LogFilter.all),
            const SizedBox(width: 8),
            _chip(theme, 'Errors', _LogFilter.errors),
            const SizedBox(width: 8),
            _chip(theme, 'Other', _LogFilter.other),
          ],
        ),
        const SizedBox(height: 10),
        Expanded(
          child: visible.isEmpty
              ? Align(
                  alignment: Alignment.topLeft,
                  child: Text(
                    'No logs',
                    style: TextStyle(
                      color: theme.mutedForeground,
                      fontSize: 13,
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 8),
                  itemCount: visible.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final logIndex = visible[index];
                    final entry = widget.logs[logIndex];
                    return _LogRow(
                      theme: theme,
                      entry: entry,
                      copied: _copied == logIndex,
                      onTap: () => _copy(logIndex, entry),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _chip(HostUiThemeData theme, String label, _LogFilter filter) {
    final selected = _filter == filter;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _filter = filter),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? theme.primary : theme.secondary,
          borderRadius: BorderRadius.circular(100),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? theme.primaryForeground : theme.foreground,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _LogRow extends StatelessWidget {
  final HostUiThemeData theme;
  final DevToolLogEntry entry;
  final bool copied;
  final Function onTap;

  const _LogRow({
    required this.theme,
    required this.entry,
    required this.copied,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final stack = entry.stack;
    final firstFrame = stack == null || stack.isEmpty
        ? null
        : stack.split('\n').first;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(),
      child: DevToolCard(
        theme: theme,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  entry.level.name.toUpperCase(),
                  style: TextStyle(
                    color: devToolLevelColor(theme, entry.level),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  formatDevToolTime(entry.time),
                  style: TextStyle(color: theme.mutedForeground, fontSize: 11),
                ),
                const Spacer(),
                Text(
                  copied ? 'Copied' : 'Copy',
                  style: TextStyle(
                    color: copied ? theme.primary : theme.mutedForeground,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              entry.message,
              style: TextStyle(color: theme.foreground, fontSize: 13),
            ),
            if (firstFrame != null) ...[
              const SizedBox(height: 4),
              Text(
                firstFrame,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: devToolMono(
                  theme,
                  size: 11,
                  color: theme.mutedForeground,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
