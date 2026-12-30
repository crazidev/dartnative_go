import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:dngo_api/dngo_api.dart';
import 'package:native_bottomsheet/native_bottomsheet.dart';

import '../theme/host_ui_theme.dart';
import 'agentic_control_section.dart';

/// Major component of an Apple version string such as
/// `Version 26.4.1 (Build 23E254a)`. Returns `0` when none is present.
int _majorVersion(String version) {
  final match = RegExp(r'(\d+)').firstMatch(version);
  if (match == null) return 0;
  return int.tryParse(match.group(1)!) ?? 0;
}

/// Content panel rendered inside the native bottom sheet for DartNative
/// DevTools.
///
/// Lives in this package (not the shell) so `dart_go start` can preview and
/// hot-reload the DevTools UI. Every action is supplied by the caller: the
/// shell wires its controllers, and a previewed UI wires `DartGoHost`.
///
/// Callbacks are `Function`, not typed typedefs: interpreted guest closures
/// are `dynamic Function(...)` and the interpreter rejects them against a
/// nominal function annotation.
class HostDevToolSheet extends StatefulWidget {
  final DNSheetController controller;

  final String appName;
  final String? appVersion;
  final String serverUrl;
  final bool isConnected;

  /// Runtime mode labels in selector order.
  final List<String> runtimeModes;
  final int selectedRuntimeModeIndex;
  final Function? onSelectRuntimeMode;

  /// Theme labels in selector order (`System`, `Light`, `Dark`).
  final List<String> themeModes;
  final int selectedThemeIndex;
  final Function? onSelectTheme;

  final bool verbose;
  final Function? onToggleVerbose;

  /// True when the active project is served by a live dev server (`dngo start`).
  /// False for static previews built with `dngo build preview`, where Agentic
  /// control is hidden.
  final bool isDevServer;

  /// Whether Agentic remote control is enabled globally in DartNative Go
  /// Settings. When false, Agentic control cannot be turned on for any app.
  final bool globalAgenticControlEnabled;

  /// Whether Agentic control is currently toggled on for this app.
  final bool agenticControlEnabled;
  final Function? onToggleAgenticControl;

  /// Whether remote agents may capture screenshots of the running app.
  final bool allowScreenshot;
  final Function? onToggleAllowScreenshot;

  /// Whether runtime/console logs are shared with the dev server.
  final bool shareLogs;
  final Function? onToggleShareLogs;

  /// Whether the in-app "Agent is working" banner is shown.
  final bool agentBanner;
  final Function? onToggleAgentBanner;

  /// Whether dev-server pushes also raise a native OS notification.
  final bool remoteNotifications;
  final Function? onToggleRemoteNotifications;

  /// Whether the floating DevTools pill is shown for this project. Turning the
  /// switch off hides the pill until it is re-enabled from the project's
  /// long-press sheet.
  final bool devtoolButtonVisible;
  final Function? onToggleDevtoolButton;

  /// Formatted dependency cache summary, or null to hide the section.
  final String? cacheLabel;
  final Function? onClearCache;

  /// Rescans the local network for dev servers. Null hides the action.
  final Function? onRescan;

  final Function onGoHome;
  final Function onReload;

  /// Label for the secondary (left) action. Defaults to `Go Home`.
  final String secondaryActionTitle;

  /// Label for the primary (right) action. Defaults to `Reload`.
  final String primaryActionTitle;

  /// When true, the secondary action is a destructive trash icon instead of
  /// [secondaryActionTitle] (used by the project long-press sheet).
  final bool secondaryActionIsRemove;

  /// Shell-only section (the AST bundle explorer) rendered after the runtime
  /// selector. Null in a previewed UI.
  final Widget? extraSection;

  const HostDevToolSheet({
    super.key,
    required this.controller,
    required this.appName,
    this.appVersion,
    required this.serverUrl,
    required this.isConnected,
    this.isDevServer = true,
    this.globalAgenticControlEnabled = false,
    this.agenticControlEnabled = false,
    this.onToggleAgenticControl,
    this.allowScreenshot = false,
    this.onToggleAllowScreenshot,
    this.shareLogs = false,
    this.onToggleShareLogs,
    this.runtimeModes = const ['AST'],
    this.selectedRuntimeModeIndex = 0,
    this.onSelectRuntimeMode,
    this.themeModes = const ['System', 'Light', 'Dark'],
    this.selectedThemeIndex = 0,
    this.onSelectTheme,
    this.verbose = false,
    this.onToggleVerbose,
    this.agentBanner = true,
    this.onToggleAgentBanner,
    this.remoteNotifications = false,
    this.onToggleRemoteNotifications,
    this.devtoolButtonVisible = true,
    this.onToggleDevtoolButton,
    this.cacheLabel,
    this.onClearCache,
    this.onRescan,
    required this.onGoHome,
    required this.onReload,
    this.secondaryActionTitle = 'Go Home',
    this.primaryActionTitle = 'Reload',
    this.secondaryActionIsRemove = false,
    this.extraSection,
  });

  @override
  State<HostDevToolSheet> createState() => _HostDevToolSheetState();
}

class _HostDevToolSheetState extends State<HostDevToolSheet>
    with WidgetsBindingObserver {
  // ignore: unused_field, prefer_final_fields
  bool _isCacheCleared = false;
  late bool _verbose;
  late bool _globalAgenticControlEnabled;
  late bool _agenticControlEnabled;
  late bool _allowScreenshot;
  late bool _shareLogs;
  late bool _agentBanner;
  late bool _remoteNotifications;
  late bool _devtoolButtonVisible;
  late int _selectedModeIndex;
  late int _selectedThemeIndex;

  /// Live Connected/Offline badge. Kept in state so an open sheet (its own
  /// native DNTree) can flip when the host socket drops or reconnects without
  /// waiting for the parent builder to run again.
  late bool _isConnected;
  bool _copiedUrl = false;

  Future<void> _copyServerUrl() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.serverUrl));
    } catch (_) {}
    if (!mounted) return;
    setState(() => _copiedUrl = true);
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (!mounted) return;
      setState(() => _copiedUrl = false);
    });
  }

  @override
  void initState() {
    super.initState();
    try {
      WidgetsBinding.instance.addObserver(this);
    } catch (_) {}
    _verbose = widget.verbose;
    _globalAgenticControlEnabled = widget.globalAgenticControlEnabled;
    _agenticControlEnabled =
        widget.globalAgenticControlEnabled && widget.agenticControlEnabled;
    _allowScreenshot = widget.allowScreenshot;
    _shareLogs = widget.shareLogs;
    _agentBanner = widget.agentBanner;
    _remoteNotifications = widget.remoteNotifications;
    _devtoolButtonVisible = widget.devtoolButtonVisible;
    _selectedModeIndex = widget.selectedRuntimeModeIndex;
    _selectedThemeIndex = widget.selectedThemeIndex;
    _isConnected = widget.isConnected;
    try {
      DartGoHost.addListener(_syncFromHost);
      _isConnected = DartGoHost.isConnected;
    } catch (_) {}
  }

  @override
  void didChangePlatformBrightness() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  void didUpdateWidget(covariant HostDevToolSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedRuntimeModeIndex != widget.selectedRuntimeModeIndex) {
      _selectedModeIndex = widget.selectedRuntimeModeIndex;
    }
    if (oldWidget.verbose != widget.verbose) {
      _verbose = widget.verbose;
    }
    if (oldWidget.globalAgenticControlEnabled !=
        widget.globalAgenticControlEnabled) {
      _globalAgenticControlEnabled = widget.globalAgenticControlEnabled;
      if (!_globalAgenticControlEnabled) {
        _agenticControlEnabled = false;
      }
    }
    if (oldWidget.agenticControlEnabled != widget.agenticControlEnabled) {
      _agenticControlEnabled =
          _globalAgenticControlEnabled && widget.agenticControlEnabled;
    }
    if (oldWidget.allowScreenshot != widget.allowScreenshot) {
      _allowScreenshot = widget.allowScreenshot;
    }
    if (oldWidget.shareLogs != widget.shareLogs) {
      _shareLogs = widget.shareLogs;
    }
    if (oldWidget.agentBanner != widget.agentBanner) {
      _agentBanner = widget.agentBanner;
    }
    if (oldWidget.remoteNotifications != widget.remoteNotifications) {
      _remoteNotifications = widget.remoteNotifications;
    }
    if (oldWidget.devtoolButtonVisible != widget.devtoolButtonVisible) {
      _devtoolButtonVisible = widget.devtoolButtonVisible;
    }
    if (oldWidget.selectedThemeIndex != widget.selectedThemeIndex) {
      _selectedThemeIndex = widget.selectedThemeIndex;
    }
    if (oldWidget.isConnected != widget.isConnected) {
      _isConnected = widget.isConnected;
    }
  }

  @override
  void dispose() {
    try {
      WidgetsBinding.instance.removeObserver(this);
    } catch (_) {}
    try {
      DartGoHost.removeListener(_syncFromHost);
    } catch (_) {}
    super.dispose();
  }

  void _syncFromHost() {
    if (!mounted) return;
    try {
      final nextConnected = DartGoHost.isConnected;
      if (nextConnected == _isConnected) return;
      setState(() => _isConnected = nextConnected);
    } catch (_) {}
  }

  /// Palette for the current selection, resolved from [HostDevToolSheet.themeModes].
  ///
  /// Resolving here (instead of taking a fixed palette) means changing the
  /// theme inside the sheet repaints the sheet itself, not just the screen
  /// behind it. The sheet is its own native surface and cannot read the
  /// ambient `HostUiTheme` scope.
  HostUiThemeData _resolveTheme(BuildContext context) {
    if (widget.themeModes.isEmpty) return HostUiThemeData.light;
    var index = _selectedThemeIndex;
    if (index < 0) index = 0;
    if (index >= widget.themeModes.length) {
      index = widget.themeModes.length - 1;
    }
    return resolveHostUiTheme(
      widget.themeModes[index].toLowerCase(),
      context,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = _resolveTheme(context);
    return Container(
      color: theme.popover,
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 15, 12, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header with App Name, Icon & Status
              Row(
                children: [
                  Image.asset('assets/dn-logo.png', width: 44, height: 44),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              widget.appName,
                              style: TextStyle(
                                color: theme.foreground,
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            if (widget.isDevServer)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                margin: const EdgeInsets.only(left: 10),
                                decoration: BoxDecoration(
                                  color: _isConnected
                                      ? const Color(0x2234C759)
                                      : const Color(0x22FF9500),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: BoxDecoration(
                                        color: _isConnected
                                            ? const Color(0xFF34C759)
                                            : const Color(0xFFFF9500),
                                        shape: BoxShape.circle,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      _isConnected ? 'Connected' : 'Offline',
                                      style: TextStyle(
                                        color: _isConnected
                                            ? const Color(0xFF34C759)
                                            : const Color(0xFFFF9500),
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.appVersion != null
                              ? 'Runtime Version: ${widget.appVersion}'
                              : 'DartNative Project',
                          style: TextStyle(
                            color: theme.mutedForeground,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  GlassEffectContainer(
                    borderRadius: BorderRadius.circular(100),
                    child: IconButton(
                      icon: Icon(
                        CupertinoIcons.xmark_1,
                        color: theme.foreground,
                      ),
                      onPressed: () {
                        widget.controller.dismiss();
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // Action buttons (Go Home / Reload, or Remove / Preview)
              Row(
                children: [
                  if (widget.secondaryActionIsRemove)
                    Expanded(
                      child: Button(
                        title: 'Remove',
                        variant: ButtonVariant.bordered,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(100),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        onPressed: () async {
                          final choice = await showAlert(
                            context: context,
                            title: 'Remove Project',
                            message: 'Remove "${widget.appName}" from recents?',
                            actions: const ['Cancel', 'Remove'],
                          );
                          if (choice == 1) {
                            widget.controller.dismiss();
                            widget.onGoHome();
                          }
                        },
                      ),
                    )
                  else
                    Expanded(
                      child: Button(
                        title: widget.secondaryActionTitle,
                        variant: ButtonVariant.bordered,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(100),
                        ),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        onPressed: () {
                          widget.controller.dismiss();
                          widget.onGoHome();
                        },
                      ),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: widget.secondaryActionIsRemove && !widget.isDevServer
                        ? Button(
                            title: widget.primaryActionTitle,
                            variant: ButtonVariant.prominentGlass,
                            color: const Color(0xFFE5A00D),
                            foregroundColor: const Color(0xFF000000),
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            onPressed: () {
                              widget.controller.dismiss();
                              widget.onReload();
                            },
                          )
                        : Button(
                            title: widget.primaryActionTitle,
                            variant: ButtonVariant.prominentGlass,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            onPressed: () {
                              widget.controller.dismiss();
                              widget.onReload();
                            },
                          ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              DevToolContainers(
                theme: theme,
                children: [
                  // Server URL details with copy support
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _copyServerUrl,
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.isDevServer
                                    ? 'Development URL'
                                    : 'Preview URL',
                                style: TextStyle(
                                  color: theme.foreground,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                widget.serverUrl,
                                style: TextStyle(
                                  color: theme.mutedForeground,
                                  fontSize: 13,
                                  fontFamily: 'Courier',
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Icon(
                          _copiedUrl
                              ? CupertinoIcons.checkmark_alt
                              : CupertinoIcons.doc_on_doc,
                          size: 18,
                          color: _copiedUrl
                              ? const Color(0xFF34C759)
                              : theme.mutedForeground,
                        ),
                      ],
                    ),
                  ),

                  if (widget.runtimeModes.length > 1) ...[
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Runtime Mode',
                              style: TextStyle(
                                color: theme.foreground,
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: SegmentedControl(
                                segments: widget.runtimeModes,
                                selectedIndex: _selectedModeIndex,
                                backgroundColor: theme.muted,
                                indicatorColor: theme.background,
                                labelFontStyle: TextStyle(
                                  color: theme.mutedForeground,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                                selectedLabelFontStyle: TextStyle(
                                  color: theme.foreground,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                                onValueChanged: (index) {
                                  if (index == _selectedModeIndex) return;
                                  setState(() {
                                    _selectedModeIndex = index;
                                  });
                                  widget.onSelectRuntimeMode?.call(index);
                                },
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Theme',
                        style: TextStyle(
                          color: theme.foreground,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 24),
                      Expanded(
                        child: SegmentedControl(
                          segments: widget.themeModes,
                          selectedIndex: _selectedThemeIndex,
                          backgroundColor: theme.muted,
                          indicatorColor: theme.background,
                          labelFontStyle: TextStyle(
                            color: theme.mutedForeground,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                          selectedLabelFontStyle: TextStyle(
                            color: theme.foreground,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                          onValueChanged: (index) {
                            if (index == _selectedThemeIndex) return;
                            setState(() {
                              _selectedThemeIndex = index;
                            });
                            widget.onSelectTheme?.call(index);
                          },
                        ),
                      ),
                    ],
                  ),

                  // Dependency Cache
                  // if (widget.cacheLabel != null) ...[
                  //   Row(
                  //     children: [
                  //       Expanded(
                  //         child: Column(
                  //           crossAxisAlignment: CrossAxisAlignment.start,
                  //           children: [
                  //             Text(
                  //               'DEPENDENCY CACHE',
                  //               style: TextStyle(
                  //                 color: theme.mutedForeground,
                  //                 fontSize: 10,
                  //                 fontWeight: FontWeight.bold,
                  //                 letterSpacing: 0.5,
                  //               ),
                  //             ),
                  //             const SizedBox(height: 4),
                  //             Text(
                  //               _isCacheCleared
                  //                   ? '0 B (0 packages)'
                  //                   : widget.cacheLabel!,
                  //               style: TextStyle(
                  //                 color: theme.foreground,
                  //                 fontSize: 13,
                  //               ),
                  //             ),
                  //           ],
                  //         ),
                  //       ),
                  //       if (!_isCacheCleared)
                  //         Button(
                  //           child: const Icon(
                  //             CupertinoIcons.trash_fill,
                  //             size: 20,
                  //           ),
                  //           variant: ButtonVariant.plain,
                  //           padding: EdgeInsets.zero,
                  //           foregroundColor: theme.destructive,
                  //           onPressed: () async {
                  //             widget.onClearCache?.call();
                  //             if (mounted) {
                  //               setState(() {
                  //                 _isCacheCleared = true;
                  //               });
                  //             }
                  //           },
                  //         ),
                  //     ],
                  //   ),
                  // ],
                  if (widget.isDevServer)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Verbose Logs',
                            style: TextStyle(
                              color: theme.foreground,
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 26,
                          child: Switch(
                            value: _verbose,
                            android: AndroidSwitchStyle(checkIcon: true),
                            onChanged: (v) {
                              setState(() {
                                _verbose = v;
                              });
                              widget.onToggleVerbose?.call(v);
                            },
                          ),
                        ),
                      ],
                    ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Show Floating Tool Button',
                          style: TextStyle(
                            color: theme.foreground,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      SizedBox(
                        height: 26,
                        child: Switch(
                          value: _devtoolButtonVisible,
                          android: AndroidSwitchStyle(checkIcon: true),
                          onChanged: (v) {
                            setState(() {
                              _devtoolButtonVisible = v;
                            });
                            widget.onToggleDevtoolButton?.call(v);
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (DartGoHost.agenticRemoteControlAvailable &&
                  widget.isDevServer &&
                  _globalAgenticControlEnabled) ...[
                const SizedBox(height: 20),
                AgenticControlSection(
                  theme: theme,
                  enabled: _agenticControlEnabled,
                  onToggleEnabled: (v) {
                    setState(() {
                      _agenticControlEnabled = v == true;
                    });
                    widget.onToggleAgenticControl?.call(v == true);
                  },
                  allowScreenshot: _allowScreenshot,
                  onToggleAllowScreenshot: (v) {
                    setState(() {
                      _allowScreenshot = v == true;
                    });
                    widget.onToggleAllowScreenshot?.call(v == true);
                  },
                  allowPushNotification: _remoteNotifications,
                  onToggleAllowPushNotification: (v) {
                    setState(() {
                      _remoteNotifications = v == true;
                    });
                    widget.onToggleRemoteNotifications?.call(v == true);
                  },
                  shareLogs: _shareLogs,
                  onToggleShareLogs: (v) {
                    setState(() {
                      _shareLogs = v == true;
                    });
                    widget.onToggleShareLogs?.call(v == true);
                  },
                  agentBanner: _agentBanner,
                  onToggleAgentBanner: (v) {
                    setState(() {
                      _agentBanner = v == true;
                    });
                    widget.onToggleAgentBanner?.call(v == true);
                  },
                ),
              ],
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }
}

class DevToolContainers extends StatelessWidget {
  const DevToolContainers({super.key, required this.children, this.theme});

  final List<Widget> children;
  final HostUiThemeData? theme;

  Widget buildChild(
    BuildContext context,
    Widget child, {
    required bool isFirst,
    required HostUiThemeData resolvedTheme,
  }) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (!isFirst) ...[
          Divider(color: resolvedTheme.border, height: 1, thickness: 1),
        ],
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: child,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final resolvedTheme = theme ?? context.theme;
    return Container(
      decoration: BoxDecoration(
        color: resolvedTheme.secondary,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++)
            buildChild(
              context,
              children[i],
              isFirst: i == 0,
              resolvedTheme: resolvedTheme,
            ),
        ],
      ),
    );
  }
}
