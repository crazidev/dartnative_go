import 'package:dartnative/dartnative.dart';

import '../../theme/host_ui_theme.dart';
import 'devtool_records.dart';
import 'devtool_widgets.dart';

/// Connection list for the DevTools sheet.
///
/// A [Scaffold] with a large-title [AppBar], in-place search, filter chips,
/// and a [BottomNavigationBar]. [onOpen] receives the index in [calls].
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
  NetworkListFilter _filter = NetworkListFilter.all;
  String? _host;
  String _query = '';

  int get _section {
    switch (_filter) {
      case NetworkListFilter.http:
        return 1;
      case NetworkListFilter.failed:
        return 2;
      case NetworkListFilter.media:
      case NetworkListFilter.images:
      case NetworkListFilter.fonts:
        return 3;
      default:
        return 0;
    }
  }

  void _select(NetworkListFilter filter) {
    setState(() => _filter = filter);
  }

  void _selectSection(int index) {
    switch (index) {
      case 1:
        _select(NetworkListFilter.http);
      case 2:
        _select(NetworkListFilter.failed);
      case 3:
        _select(NetworkListFilter.media);
      default:
        _select(NetworkListFilter.all);
    }
  }

  List<String> get _hosts {
    final hosts = <String>[];
    for (final call in widget.calls) {
      final host = displayHost(call.url);
      if (host.isNotEmpty && !hosts.contains(host)) hosts.add(host);
    }
    return hosts;
  }

  void _cycleHost() {
    final hosts = _hosts;
    final current = _host;
    if (hosts.isEmpty) return;
    setState(() {
      if (current == null) {
        _host = hosts.first;
        return;
      }
      final index = hosts.indexOf(current);
      _host = index < 0 || index + 1 >= hosts.length ? null : hosts[index + 1];
    });
  }

  List<int> get _visible {
    final ordered = <int>[for (var i = 0; i < widget.calls.length; i++) i];
    ordered.sort((a, b) {
      final byTime = widget.calls[b].startedAt.compareTo(
        widget.calls[a].startedAt,
      );
      if (byTime != 0) return byTime;
      return b.compareTo(a);
    });
    final visible = <int>[];
    for (final index in ordered) {
      final call = widget.calls[index];
      if (!networkCallMatchesFilter(call, _filter)) continue;
      if (!networkCallMatchesHost(call, _host)) continue;
      if (!networkCallMatchesQuery(call, _query)) continue;
      visible.add(index);
    }
    return visible;
  }

  void _copyVisible() {
    final urls = [for (final index in _visible) widget.calls[index].url];
    Clipboard.setData(ClipboardData(text: urls.join('\n')));
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    // The sheet is already inside the safe area. A nested scaffold would
    // inset for the status bar and the home indicator a second time.
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        padding: EdgeInsets.zero,
        viewPadding: EdgeInsets.zero,
      ),
      child: Scaffold(
        backgroundColor: theme.background,
        brightness: theme.brightness,
        extendBody: true,
        ios: const ScaffoldIOSConfig(
          scrollEdgeEffectStyle: ScrollEdgeEffectStyle.soft,
        ),
        appBar: AppBar(
          automaticallyImplyLeading: false,
          centerTitle: false,
          brightness: theme.brightness,
          largeTitleSize: MaterialAppBarSize.large,
          leading: BackButton(
            iconColor: theme.foreground,
            onTap: () => widget.onBack(),
          ),
          title: Text(
            'Network',
            style: TextStyle(
              color: theme.foreground,
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          largeTitle: Text(
            'Network',
            style: TextStyle(
              color: theme.foreground,
              fontSize: 34,
              fontWeight: FontWeight.bold,
            ),
          ),
          subtitle: widget.demo
              ? Text(
                  'Demo',
                  style: TextStyle(color: theme.mutedForeground, fontSize: 13),
                )
              : null,
          searchBar: SearchBar(
            hintText: 'Search',
            backgroundColor: theme.input,
            surfaceColor: theme.background,
            onChanged: (value) => setState(() => _query = value),
            suggestions: _browser(theme, clearance: false),
          ),
          actions: [
            BarButtonItem(
              icon: 'ellipsis',
              fontIcon: CupertinoIcons.ellipsis,
              menu: [
                MenuAction(
                  title: 'Copy URLs',
                  icon: CupertinoIcons.doc_on_doc,
                  onTap: _copyVisible,
                ),
                if (_host != null)
                  MenuAction(
                    title: 'All hosts',
                    icon: CupertinoIcons.globe,
                    onTap: () => setState(() => _host = null),
                  ),
              ],
            ),
          ],
        ),
        bottomNavigationBar: BottomNavigationBar(
          currentIndex: _section,
          onTap: _selectSection,
          iconColor: theme.mutedForeground,
          selectedIconColor: theme.foreground,
          labelFontStyle: TextStyle(fontSize: 10, color: theme.mutedForeground),
          selectedLabelFontStyle: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: theme.foreground,
          ),
          items: const [
            BottomNavigationBarItem(
              label: 'All',
              icon: Icon(CupertinoIcons.list_bullet),
            ),
            BottomNavigationBarItem(
              label: 'HTTP',
              icon: Icon(CupertinoIcons.globe),
            ),
            BottomNavigationBarItem(
              label: 'Failed',
              icon: Icon(CupertinoIcons.exclamationmark_circle),
              activeIcon: Icon(CupertinoIcons.exclamationmark_circle_fill),
            ),
            BottomNavigationBarItem(
              label: 'Media',
              icon: Icon(CupertinoIcons.photo),
              activeIcon: Icon(CupertinoIcons.photo_fill),
            ),
          ],
        ),
        body: _browser(theme, clearance: true),
      ),
    );
  }

  Widget _browser(HostUiThemeData theme, {required bool clearance}) {
    return ColoredBox(
      color: theme.background,
      child: Column(
        children: [
          // The large-title band is drawn over the body, not the search surface.
          if (clearance) const SizedBox(height: 64),
          _filters(theme),
          Expanded(child: _list(theme)),
        ],
      ),
    );
  }

  Widget _filters(HostUiThemeData theme) {
    final chips = <Widget>[
      _chip(theme, 'All', _filter == NetworkListFilter.all, () {
        _select(NetworkListFilter.all);
      }),
      _chip(theme, 'HTTP', _filter == NetworkListFilter.http, () {
        _select(NetworkListFilter.http);
      }),
      _chip(theme, 'Active', _filter == NetworkListFilter.active, () {
        _select(NetworkListFilter.active);
      }),
      _chip(theme, 'Failed', _filter == NetworkListFilter.failed, () {
        _select(NetworkListFilter.failed);
      }),
      _chip(theme, 'Images', _filter == NetworkListFilter.images, () {
        _select(NetworkListFilter.images);
      }),
      _chip(theme, 'Fonts', _filter == NetworkListFilter.fonts, () {
        _select(NetworkListFilter.fonts);
      }),
      _chip(theme, 'JSON', _filter == NetworkListFilter.json, () {
        _select(NetworkListFilter.json);
      }),
      _chip(theme, 'Form', _filter == NetworkListFilter.form, () {
        _select(NetworkListFilter.form);
      }),
      _chip(theme, _host ?? 'Host', _host != null, _cycleHost),
    ];
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        itemCount: chips.length,
        separatorBuilder: (context, index) => const SizedBox(width: 8),
        itemBuilder: (context, index) => chips[index],
      ),
    );
  }

  Widget _chip(
    HostUiThemeData theme,
    String label,
    bool selected,
    Function onTap,
  ) {
    final fill = selected ? theme.foreground : theme.secondary;
    final ink = selected ? theme.background : theme.foreground;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(),
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: ink,
            fontSize: 13,
            fontWeight: FontWeight.w600,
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
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
          child: Text(
            message,
            style: TextStyle(color: theme.mutedForeground, fontSize: 15),
          ),
        ),
      );
    }
    return FastList(
      itemCount: visible.length,
      itemExtent: 84,
      padding: const EdgeInsets.only(bottom: 96),
      itemBuilder: (context, index) {
        final callIndex = visible[index];
        return _ConnectionRow(
          theme: theme,
          call: widget.calls[callIndex],
          sequence: networkCallSequence(widget.calls, callIndex),
          onTap: () => widget.onOpen(callIndex),
        );
      },
    );
  }
}

class _ConnectionRow extends StatelessWidget {
  final HostUiThemeData theme;
  final DevToolNetworkCall call;
  final int sequence;
  final Function onTap;

  const _ConnectionRow({
    required this.theme,
    required this.call,
    required this.sequence,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final secure = Uri.tryParse(call.url)?.scheme == 'https';
    final down = call.response?.byteLength ?? 0;
    final status = _statusLine(call);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: theme.border, width: 0.5)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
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
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: theme.secondary,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      '#$sequence',
                      style: TextStyle(
                        color: theme.mutedForeground,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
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
                  color: theme.foreground,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  _MethodBadge(method: call.method),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      status,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: networkCallIsFailed(call)
                            ? theme.foreground
                            : theme.mutedForeground,
                        fontSize: 13,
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
