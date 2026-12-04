import 'package:dartnative/dartnative.dart';

import '../../theme/host_ui_theme.dart';
import 'devtool_records.dart';
import 'devtool_widgets.dart';

/// Connection list for the DevTools sheet.
///
/// A compact [AppBar] (clear and sort), filter chips, grouped rows, and a
/// search field on the bottom bar. [onOpen] receives the index in [calls].
class NetworkListView extends StatefulWidget {
  final HostUiThemeData theme;
  final List<DevToolNetworkCall> calls;
  final bool demo;

  /// `Function`, not a typed callback: interpreted closures are dynamic.
  final Function onOpen;
  final Function onBack;

  const NetworkListView({
    super.key,
    required this.theme,
    required this.calls,
    required this.onOpen,
    required this.onBack,
    this.demo = false,
  });

  @override
  State<NetworkListView> createState() => _NetworkListViewState();
}

class _NetworkListViewState extends State<NetworkListView> {
  final TextEditingController _search = TextEditingController();
  NetworkKindFilter _kind = NetworkKindFilter.all;
  NetworkStatusFilter _status = NetworkStatusFilter.any;
  NetworkSort _sort = NetworkSort.newest;
  String? _host;
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<String> get _hosts {
    final hosts = <String>[];
    for (final call in widget.calls) {
      final host = displayHost(call.url);
      if (host.isNotEmpty && !hosts.contains(host)) hosts.add(host);
    }
    return hosts;
  }

  String get _statusLabel {
    switch (_status) {
      case NetworkStatusFilter.any:
        return 'Status';
      case NetworkStatusFilter.success:
        return 'Success';
      case NetworkStatusFilter.failed:
        return 'Failed';
      case NetworkStatusFilter.active:
        return 'Active';
    }
  }

  Future<void> _pickStatus() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: widget.theme.background,
      showDragHandle: true,
      builder: (sheetContext) {
        return _SelectItemsSheet(
          theme: widget.theme,
          options: const ['Any', 'Success', 'Failed', 'Active'],
          selected: _status == NetworkStatusFilter.any ? 'Any' : _statusLabel,
        );
      },
    );
    if (picked == null || !mounted) return;
    setState(() {
      switch (picked) {
        case 'Success':
          _status = NetworkStatusFilter.success;
        case 'Failed':
          _status = NetworkStatusFilter.failed;
        case 'Active':
          _status = NetworkStatusFilter.active;
        default:
          _status = NetworkStatusFilter.any;
      }
    });
  }

  Future<void> _pickHost() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: widget.theme.background,
      showDragHandle: true,
      builder: (sheetContext) {
        return _SelectItemsSheet(
          theme: widget.theme,
          options: ['Any host', ..._hosts],
          selected: _host ?? 'Any host',
        );
      },
    );
    if (picked == null || !mounted) return;
    setState(() => _host = picked == 'Any host' ? null : picked);
  }

  void _clear() {
    _search.clear();
    setState(() {
      _kind = NetworkKindFilter.all;
      _status = NetworkStatusFilter.any;
      _sort = NetworkSort.newest;
      _host = null;
      _query = '';
    });
  }

  List<int> get _visible {
    final ordered = <int>[for (var i = 0; i < widget.calls.length; i++) i];
    ordered.sort((a, b) {
      final bySort = networkCallSortCompare(
        widget.calls[a],
        widget.calls[b],
        _sort,
      );
      if (bySort != 0) return bySort;
      final newestFirst =
          _sort == NetworkSort.newest || _sort == NetworkSort.largest;
      return newestFirst ? b.compareTo(a) : a.compareTo(b);
    });
    final visible = <int>[];
    for (final index in ordered) {
      final call = widget.calls[index];
      if (!networkCallMatchesKind(call, _kind)) continue;
      if (!networkCallMatchesStatus(call, _status)) continue;
      if (!networkCallMatchesHost(call, _host)) continue;
      if (!networkCallMatchesQuery(call, _query)) continue;
      visible.add(index);
    }
    return visible;
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    // The sheet is already inside the safe area. A nested scaffold would
    // inset for the status bar a second time and push the bar down.
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        padding: EdgeInsets.zero,
        viewPadding: EdgeInsets.zero,
      ),
      child: Scaffold(
        backgroundColor: theme.background,
        brightness: theme.brightness,
        appBar: AppBar(
          automaticallyImplyLeading: false,
          centerTitle: false,
          toolbarHeight: 44,
          backgroundColor: theme.background,
          brightness: theme.brightness,
          leading: BackButton(
            iconColor: theme.foreground,
            onTap: () => widget.onBack(),
          ),
          title: Text(
            widget.demo ? 'Network · Demo' : 'Network',
            style: TextStyle(
              color: theme.foreground,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          actions: [
            BarButtonItem(
              icon: 'ellipsis',
              fontIcon: CupertinoIcons.ellipsis,
              menu: [
                MenuAction(
                  title: 'Clear',
                  icon: CupertinoIcons.xmark,
                  onTap: _clear,
                ),
                MenuAction(
                  title: 'Date',
                  icon: CupertinoIcons.clock,
                  onTap: () => setState(() => _sort = NetworkSort.newest),
                ),
                MenuAction(
                  title: 'Size',
                  icon: CupertinoIcons.arrow_up_arrow_down,
                  onTap: () => setState(() => _sort = NetworkSort.largest),
                ),
              ],
            ),
          ],
        ),
        bottomInputBar: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: TextField(
            controller: _search,
            prefixIcon: CupertinoIcons.search,
            prefixIconColor: theme.mutedForeground,
            textInputAction: TextInputAction.search,
            style: TextStyle(color: theme.foreground, fontSize: 16),
            cursorColor: theme.primary,
            decoration: InputDecoration(
              hintText: 'Search',
              hintStyle: TextStyle(color: theme.mutedForeground, fontSize: 16),
              filled: true,
              fillColor: theme.secondary,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 8,
              ),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
        ),
        body: ColoredBox(
          color: theme.background,
          child: Column(
            children: [
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
                  children: [
                    _chip(theme, 'All', _kind == NetworkKindFilter.all, () {
                      setState(() => _kind = NetworkKindFilter.all);
                    }),
                    _chip(
                      theme,
                      'Requests',
                      _kind == NetworkKindFilter.requests,
                      () {
                        setState(() => _kind = NetworkKindFilter.requests);
                      },
                    ),
                    _chip(
                      theme,
                      'Assets',
                      _kind == NetworkKindFilter.assets,
                      () {
                        setState(() => _kind = NetworkKindFilter.assets);
                      },
                    ),
                    _pickerChip(
                      theme,
                      _statusLabel,
                      _status != NetworkStatusFilter.any,
                      _pickStatus,
                    ),
                    _pickerChip(
                      theme,
                      _host ?? 'Hostname',
                      _host != null,
                      _pickHost,
                    ),
                  ],
                ),
              ),
              Expanded(child: _list(theme)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(
    HostUiThemeData theme,
    String label,
    bool selected,
    Function onTap,
  ) {
    final fill = selected ? theme.foreground : theme.muted;
    final ink = selected ? theme.background : theme.foreground;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: ink,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Widget _pickerChip(
    HostUiThemeData theme,
    String label,
    bool selected,
    Function onTap,
  ) {
    final fill = selected ? theme.foreground : theme.muted;
    final ink = selected ? theme.background : theme.foreground;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.only(left: 10, right: 8),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: ink,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 4),
              Icon(CupertinoIcons.chevron_down, size: 11, color: ink),
            ],
          ),
        ),
      ),
    );
  }

  Widget _list(HostUiThemeData theme) {
    final visible = _visible;
    if (visible.isEmpty) {
      final message = widget.calls.isEmpty
          ? 'No requests'
          : 'No matching requests';
      return Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 0),
          child: Text(
            message,
            style: TextStyle(color: theme.mutedForeground, fontSize: 15),
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
      itemCount: visible.length,
      separatorBuilder: (context, index) =>
          Divider(color: theme.background, height: 2, thickness: 2),
      itemBuilder: (context, index) {
        final callIndex = visible[index];
        return _ConnectionRow(
          theme: theme,
          call: widget.calls[callIndex],
          sequence: networkCallSequence(widget.calls, callIndex),
          radius: _groupRadius(index, visible.length),
          onTap: () => widget.onOpen(callIndex),
        );
      },
    );
  }
}

BorderRadius _groupRadius(int index, int length) {
  if (length <= 1) return BorderRadius.circular(15);
  if (index == 0) {
    return BorderRadius.vertical(top: Radius.circular(20));
  }
  if (index == length - 1) {
    return BorderRadius.vertical(bottom: Radius.circular(20));
  }
  return BorderRadius.zero;
}

class _ConnectionRow extends StatelessWidget {
  final HostUiThemeData theme;
  final DevToolNetworkCall call;
  final int sequence;
  final BorderRadius radius;
  final Function onTap;

  const _ConnectionRow({
    required this.theme,
    required this.call,
    required this.sequence,
    required this.radius,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final secure = Uri.tryParse(call.url)?.scheme == 'https';
    final down = call.response?.byteLength ?? 0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(),
      child: ClipRRect(
        borderRadius: radius,
        child: ColoredBox(
          color: theme.secondary,
          child: SizedBox(
            width: double.infinity,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: _dotColor(theme, call),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatDevToolClock(call.startedAt),
                        style: TextStyle(
                          color: theme.foreground,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '#$sequence',
                        style: TextStyle(
                          color: theme.mutedForeground,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (secure) ...[
                        const SizedBox(width: 6),
                        Icon(
                          CupertinoIcons.lock_fill,
                          size: 11,
                          color: theme.mutedForeground,
                        ),
                      ],
                      const Spacer(),
                      Icon(
                        CupertinoIcons.chevron_right,
                        size: 14,
                        color: theme.mutedForeground,
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    displayEndpoint(call.url),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: theme.cardForeground,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      _MethodBadge(method: call.method),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _statusLine(call),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: theme.mutedForeground,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      Text(
                        '↑ ${formatByteSize(call.request.byteLength)}',
                        style: TextStyle(
                          color: theme.mutedForeground,
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '↓ ${formatByteSize(down)}',
                        style: TextStyle(
                          color: theme.mutedForeground,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MethodBadge extends StatelessWidget {
  final String method;

  const _MethodBadge({required this.method});

  @override
  Widget build(BuildContext context) {
    final color = _methodColor(method);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.18),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        method.toUpperCase(),
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

Color _methodColor(String method) {
  switch (method.toUpperCase()) {
    case 'GET':
      return const Color(0xFF0A84FF);
    case 'POST':
      return const Color(0xFF30D158);
    case 'PUT':
    case 'PATCH':
      return const Color(0xFFFF9F0A);
    case 'DELETE':
      return const Color(0xFFFF453A);
    default:
      return const Color(0xFF8E8E93);
  }
}

String _statusLine(DevToolNetworkCall call) {
  final error = call.error;
  if (error != null && error.isNotEmpty) return error;
  if (call.status == null) return 'Active';
  return '${call.status}  ·  ${formatDuration(call.duration)}';
}

Color _dotColor(HostUiThemeData theme, DevToolNetworkCall call) {
  if (networkCallIsActive(call)) return const Color(0xFF0A84FF);
  return devToolStatusColor(theme, call);
}

/// Picker presented in its own sheet for status or hostname.
class _SelectItemsSheet extends StatefulWidget {
  final HostUiThemeData theme;
  final List<String> options;
  final String selected;

  const _SelectItemsSheet({
    required this.theme,
    required this.options,
    required this.selected,
  });

  @override
  State<_SelectItemsSheet> createState() => _SelectItemsSheetState();
}

class _SelectItemsSheetState extends State<_SelectItemsSheet> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<String> get _visible {
    final needle = _query.trim().toLowerCase();
    if (needle.isEmpty) return widget.options;
    return [
      for (final option in widget.options)
        if (option.toLowerCase().contains(needle)) option,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final visible = _visible;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const SizedBox(width: 28),
              Expanded(
                child: Text(
                  'Select Items',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: theme.foreground,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.pop(context),
                child: Icon(
                  CupertinoIcons.xmark,
                  size: 18,
                  color: theme.foreground,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (visible.isEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'No matches',
                  style: TextStyle(color: theme.mutedForeground, fontSize: 15),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: visible.length,
              separatorBuilder: (context, index) =>
                  Divider(color: theme.background, height: 2, thickness: 2),
              itemBuilder: (context, index) {
                final option = visible[index];
                final chosen = option == widget.selected;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.pop(context, option),
                  child: ClipRRect(
                    borderRadius: _groupRadius(index, visible.length),
                    child: ColoredBox(
                      color: theme.secondary,
                      child: SizedBox(
                        width: double.infinity,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  option,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: theme.foreground,
                                    fontSize: 16,
                                  ),
                                ),
                              ),
                              if (chosen)
                                Icon(
                                  CupertinoIcons.checkmark,
                                  size: 16,
                                  color: theme.foreground,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          const SizedBox(height: 14),
          TextField(
            controller: _search,
            prefixIcon: CupertinoIcons.search,
            prefixIconColor: theme.mutedForeground,
            textInputAction: TextInputAction.search,
            style: TextStyle(color: theme.foreground, fontSize: 16),
            cursorColor: theme.primary,
            decoration: InputDecoration(
              hintText: 'Search',
              hintStyle: TextStyle(color: theme.mutedForeground, fontSize: 16),
              filled: true,
              fillColor: theme.secondary,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 8,
              ),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
        ],
      ),
    );
  }
}
