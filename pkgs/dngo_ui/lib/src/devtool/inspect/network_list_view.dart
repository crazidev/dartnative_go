import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:native_bottomsheet/native_bottomsheet.dart';

import '../../theme/host_ui_theme.dart';
import 'devtool_records.dart';
import 'devtool_widgets.dart';

int _osMajor(String version) {
  final match = RegExp(r'(\d+)').firstMatch(version);
  if (match == null) return 0;
  return int.tryParse(match.group(1)!) ?? 0;
}

bool get _sheetIsGlass =>
    Platform.isIOS && _osMajor(Platform.operatingSystemVersion) >= 26;

/// Connection list for the DevTools sheet.
///
/// A custom header (the same row the DevTools sheet uses), one scrolling
/// chip row, and grouped rows. [onOpen] receives the index in [calls].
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
  bool _searchOpen = false;
  bool _menuOpen = false;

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

  List<_PickOption> _statusOptions(HostUiThemeData theme) {
    return [
      _PickOption(
        'Any',
        'Any',
        CupertinoIcons.circle,
        theme.mutedForeground,
      ),
      _PickOption(
        'Success',
        'Success',
        CupertinoIcons.checkmark_circle_fill,
        const Color(0xFF30D158),
      ),
      _PickOption(
        'Failed',
        'Failed',
        CupertinoIcons.xmark_circle_fill,
        const Color(0xFFFF453A),
      ),
      _PickOption(
        'Active',
        'Active',
        CupertinoIcons.bolt_fill,
        const Color(0xFF0A84FF),
      ),
    ];
  }

  void _applyStatus(String picked) {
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

  void _pickStatus() {
    _openPicker(
      options: _statusOptions(widget.theme),
      selected: _status == NetworkStatusFilter.any ? 'Any' : _statusLabel,
      onPicked: _applyStatus,
    );
  }

  void _pickHost() {
    final theme = widget.theme;
    _openPicker(
      options: [
        _PickOption(
          'Any host',
          'Any host',
          CupertinoIcons.globe,
          theme.mutedForeground,
        ),
        for (final host in _hosts)
          _PickOption(host, host, CupertinoIcons.globe, theme.foreground),
      ],
      selected: _host ?? 'Any host',
      onPicked: (picked) {
        setState(() => _host = picked == 'Any host' ? null : picked);
      },
    );
  }

  void _openPicker({
    required List<_PickOption> options,
    required String selected,
    required Function onPicked,
  }) {
    String? picked;
    showBottomSheet(
      context,
      detents: const [DNSheetDetent.contentFit],
      initialDetent: DNSheetDetent.contentFit,
      showGrabber: true,
      cornerRadius: 30,
      builder: (sheetContext, controller) {
        return _SelectItemsSheet(
          theme: widget.theme,
          options: options,
          selected: selected,
          onSelect: (value) {
            picked = value;
            controller.dismiss();
          },
          onClose: () => controller.dismiss(),
        );
      },
      onDismissed: () {
        if (!mounted || picked == null) return;
        onPicked(picked);
      },
    );
  }

  void _clear() {
    _search.clear();
    setState(() {
      _kind = NetworkKindFilter.all;
      _status = NetworkStatusFilter.any;
      _sort = NetworkSort.newest;
      _host = null;
      _query = '';
      _searchOpen = false;
      _menuOpen = false;
    });
  }

  void _toggleSearch() {
    setState(() {
      _menuOpen = false;
      if (_searchOpen) {
        _search.clear();
        _query = '';
        _searchOpen = false;
      } else {
        _searchOpen = true;
      }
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
    final activeStatus = _statusOptions(theme).firstWhere(
      (option) =>
          option.value ==
          (_status == NetworkStatusFilter.any ? 'Any' : _statusLabel),
    );
    return Column(
      children: [
        _header(theme),
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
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
              _chip(theme, 'Assets', _kind == NetworkKindFilter.assets, () {
                setState(() => _kind = NetworkKindFilter.assets);
              }),
              _pickerChip(
                theme,
                activeStatus.label == 'Any' ? 'Status' : activeStatus.label,
                activeStatus.icon,
                activeStatus.color,
                _status != NetworkStatusFilter.any,
                _pickStatus,
              ),
              _pickerChip(
                theme,
                _host ?? 'Hostname',
                CupertinoIcons.globe,
                theme.foreground,
                _host != null,
                _pickHost,
              ),
            ],
          ),
        ),
        Expanded(child: _list(theme)),
      ],
    );
  }

  Widget _header(HostUiThemeData theme) {
    final dateOn = _sort == NetworkSort.newest || _sort == NetworkSort.oldest;
    final sizeOn =
        _sort == NetworkSort.largest || _sort == NetworkSort.smallest;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: Row(
        children: [
          _glassIcon(theme, CupertinoIcons.chevron_left, () => widget.onBack()),
          const SizedBox(width: 8),
          if (_searchOpen)
            Expanded(
              child: _searchField(theme, _search, (value) {
                setState(() => _query = value);
              }),
            )
          else
            Expanded(
              child: Text(
                widget.demo ? 'Network · Demo' : 'Network',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: theme.foreground,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          const SizedBox(width: 8),
          if (_menuOpen && !_searchOpen) ...[
            _glassLabel(theme, 'Clear', false, _clear),
            const SizedBox(width: 8),
            _glassLabel(theme, 'Date', dateOn, () {
              setState(() => _sort = NetworkSort.newest);
            }),
            const SizedBox(width: 8),
            _glassLabel(theme, 'Size', sizeOn, () {
              setState(() => _sort = NetworkSort.largest);
            }),
            const SizedBox(width: 8),
            _glassIcon(theme, CupertinoIcons.xmark_1, () {
              setState(() => _menuOpen = false);
            }),
          ] else ...[
            _glassIcon(
              theme,
              _searchOpen ? CupertinoIcons.xmark_1 : CupertinoIcons.search,
              _toggleSearch,
            ),
            if (!_searchOpen) ...[
              const SizedBox(width: 8),
              _glassIcon(theme, CupertinoIcons.ellipsis, () {
                setState(() => _menuOpen = true);
              }),
            ],
          ],
        ],
      ),
    );
  }

  Widget _glassIcon(HostUiThemeData theme, IconData icon, Function onTap) {
    return GlassEffectContainer(
      borderRadius: BorderRadius.circular(100),
      child: IconButton(
        padding: const EdgeInsets.all(6),
        icon: Icon(icon, color: theme.foreground, size: 18),
        onPressed: () => onTap(),
      ),
    );
  }

  Widget _glassLabel(
    HostUiThemeData theme,
    String label,
    bool selected,
    Function onTap,
  ) {
    return GlassEffectContainer(
      borderRadius: BorderRadius.circular(100),
      tint: selected ? theme.foreground.withOpacity(0.18) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Text(
            label,
            style: TextStyle(
              color: theme.foreground,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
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
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: ink,
              fontSize: 15,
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
    IconData icon,
    Color color,
    bool selected,
    Function onTap,
  ) {
    final fill = selected ? color.withOpacity(0.2) : theme.muted;
    final ink = selected ? color : theme.foreground;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.only(left: 12, right: 10),
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: ink),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  color: ink,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 4),
              Icon(CupertinoIcons.chevron_down, size: 13, color: ink),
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

class _PickOption {
  final String value;
  final String label;
  final IconData icon;
  final Color color;

  const _PickOption(this.value, this.label, this.icon, this.color);
}

Widget _searchField(
  HostUiThemeData theme,
  TextEditingController controller,
  Function onChanged, {
  bool autofocus = false,
}) {
  return TextField(
    controller: controller,
    autofocus: autofocus,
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
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
    ),
    onChanged: (value) => onChanged(value),
  );
}

/// Picker presented in its own sheet for status or hostname.
///
/// The sheet background follows the DevTools sheet: clear on iOS 26 so the
/// system glass shows through, and the theme background everywhere else.
class _SelectItemsSheet extends StatefulWidget {
  final HostUiThemeData theme;
  final List<_PickOption> options;
  final String selected;
  final Function onSelect;
  final Function onClose;

  const _SelectItemsSheet({
    required this.theme,
    required this.options,
    required this.selected,
    required this.onSelect,
    required this.onClose,
  });

  @override
  State<_SelectItemsSheet> createState() => _SelectItemsSheetState();
}

class _SelectItemsSheetState extends State<_SelectItemsSheet> {
  final TextEditingController _search = TextEditingController();
  String _query = '';
  bool _searchOpen = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<_PickOption> get _visible {
    final needle = _query.trim().toLowerCase();
    if (needle.isEmpty) return widget.options;
    return [
      for (final option in widget.options)
        if (option.label.toLowerCase().contains(needle)) option,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final visible = _visible;
    return Container(
      color: _sheetIsGlass ? null : theme.background,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (_searchOpen)
                Expanded(
                  child: _searchField(theme, _search, (value) {
                    setState(() => _query = value);
                  }, autofocus: true),
                )
              else
                Expanded(
                  child: Text(
                    'Select Items',
                    style: TextStyle(
                      color: theme.foreground,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              const SizedBox(width: 8),
              _GlassIconButton(
                theme: theme,
                icon: _searchOpen
                    ? CupertinoIcons.xmark_1
                    : CupertinoIcons.search,
                onTap: () {
                  setState(() {
                    if (_searchOpen) {
                      _search.clear();
                      _query = '';
                    }
                    _searchOpen = !_searchOpen;
                  });
                },
              ),
              const SizedBox(width: 8),
              _GlassIconButton(
                theme: theme,
                icon: CupertinoIcons.xmark_1,
                onTap: () => widget.onClose(),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (visible.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'No matches',
                style: TextStyle(color: theme.mutedForeground, fontSize: 15),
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
                final chosen = option.value == widget.selected;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onSelect(option.value),
                  child: ClipRRect(
                    borderRadius: _groupRadius(index, visible.length),
                    child: ColoredBox(
                      color: theme.secondary,
                      child: SizedBox(
                        width: double.infinity,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              Icon(option.icon, size: 18, color: option.color),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  option.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: option.color,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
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
        ],
      ),
    );
  }
}

class _GlassIconButton extends StatelessWidget {
  final HostUiThemeData theme;
  final IconData icon;
  final Function onTap;

  const _GlassIconButton({
    required this.theme,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GlassEffectContainer(
      borderRadius: BorderRadius.circular(100),
      child: IconButton(
        padding: const EdgeInsets.all(6),
        icon: Icon(icon, color: theme.foreground, size: 18),
        onPressed: () => onTap(),
      ),
    );
  }
}
