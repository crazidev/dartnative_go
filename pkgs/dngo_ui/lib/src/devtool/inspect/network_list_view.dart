import 'package:dartnative/dartnative.dart';

import '../../theme/host_ui_theme.dart';
import 'devtool_records.dart';
import 'devtool_widgets.dart';

/// Scrollable list of captured calls. [onOpen] receives the index in [calls].
class NetworkListView extends StatefulWidget {
  final HostUiThemeData theme;
  final List<DevToolNetworkCall> calls;

  /// `Function`, not a typed callback: interpreted closures are dynamic.
  final Function onOpen;

  const NetworkListView({
    super.key,
    required this.theme,
    required this.calls,
    required this.onOpen,
  });

  @override
  State<NetworkListView> createState() => _NetworkListViewState();
}

class _NetworkListViewState extends State<NetworkListView> {
  final TextEditingController _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  bool _matches(DevToolNetworkCall call, String query) {
    if (query.isEmpty) return true;
    final haystack = '${call.method} ${call.url} ${statusLabel(call)}'
        .toLowerCase();
    return haystack.contains(query);
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final query = _filter.text.trim().toLowerCase();
    final visible = <int>[];
    for (var i = 0; i < widget.calls.length; i++) {
      if (_matches(widget.calls[i], query)) visible.add(i);
    }
    return Column(
      children: [
        Container(
          decoration: BoxDecoration(
            color: theme.input,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: theme.border),
          ),
          child: TextField(
            controller: _filter,
            style: TextStyle(fontSize: 13, color: theme.foreground),
            cursorColor: theme.primary,
            decoration: InputDecoration(
              hintText: 'Filter URL',
              hintStyle: TextStyle(fontSize: 13, color: theme.mutedForeground),
              filled: false,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: visible.isEmpty
              ? Align(
                  alignment: Alignment.topLeft,
                  child: Text(
                    widget.calls.isEmpty
                        ? 'No requests'
                        : 'No matching requests',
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
                    final callIndex = visible[index];
                    return _CallRow(
                      theme: theme,
                      call: widget.calls[callIndex],
                      onTap: () => widget.onOpen(callIndex),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _CallRow extends StatelessWidget {
  final HostUiThemeData theme;
  final DevToolNetworkCall call;
  final Function onTap;

  const _CallRow({
    required this.theme,
    required this.call,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final size = call.response?.byteLength;
    final meta = [
      formatDuration(call.duration),
      if (size != null) formatByteSize(size),
    ].join(' · ');
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(),
      child: DevToolCard(
        theme: theme,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        call.method,
                        style: TextStyle(
                          color: devToolMethodColor(theme, call.method),
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          displayPath(call.url),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: theme.foreground,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${displayHost(call.url)}  ·  $meta',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.mutedForeground,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              statusLabel(call),
              style: TextStyle(
                color: devToolStatusColor(theme, call),
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
