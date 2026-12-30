import 'dart:async';
import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_shared_preferences/dartnative_shared_preferences.dart';
import 'package:dngo_api/host_api.dart';
import 'package:native_bottomsheet/native_bottomsheet.dart';

import '../devtool/host_devtool_button.dart';
import '../devtool/host_devtool_sheet.dart';
import '../theme/host_ui_theme.dart';
import '../widgets/go_logo.dart';
import 'launcher_app_bar.dart';
import 'learn_tab.dart';
import 'project_card.dart';
import 'qr_scanner_page.dart';
import 'recent_projects_list.dart';
import 'settings_tab.dart';

/// Launcher the shell embeds, and the root widget `dart_go start` previews.
///
/// Every action goes through [DartGoHost]. When this widget is interpreted,
/// those calls hit the shell bridge; when the shell embeds it, they hit the
/// binding the shell installed.
///
/// The launcher owns its floating DevTools pill and sheet when it is previewed
/// as a guest, so the host actions (rescan, theme, mode, verbose, cache,
/// reload, home) are edited and hot-reloaded with the rest of this package. A
/// previewed copy also asks the shell to hide its overlay; the shell overlay
/// still serves guest projects that do not contain this package.
///
/// On the shell's home route there is no preview in progress, so the launcher
/// renders no pill — DevTools appears only once a project is being previewed,
/// exactly as before.
class HostLauncher extends StatefulWidget {
  const HostLauncher({super.key});

  @override
  State<HostLauncher> createState() => _HostLauncherState();
}

class _HostLauncherState extends State<HostLauncher>
    with WidgetsBindingObserver {
  static const List<String> _themeNames = ['system', 'light', 'dark'];
  static const List<String> _themeLabels = [
    'System (Automatic)',
    'Light',
    'Dark',
  ];
  static const List<IconData> _themeIcons = [
    CupertinoIcons.circle_lefthalf_fill,
    CupertinoIcons.sun_max_fill,
    CupertinoIcons.moon_stars_fill,
  ];
  static const List<String> _statLabels = [
    'DartNative Version',
    'Go SDK',
    'App Version',
  ];

  /// Go SDK in Settings is the two-number version this release is on
  /// (`1.0.0` and `1.0.0+1` both show as `1.0`).
  static String _sdkVersionLabel(String version) {
    final core = version.split('+').first.trim();
    final parts = core.split('.');
    if (parts.length >= 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
      return '${parts[0]}.${parts[1]}';
    }
    return core;
  }

  final TextEditingController _urlController = TextEditingController();
  List<DartGoProject> _projects = const [];
  List<DartGoProject> _recentProjects = const [];
  bool _loading = true;
  String _theme = 'system';
  bool _verbose = false;
  String _appName = 'DartNative App';
  String? _appVersion;
  String _serverUrl = '';
  bool _isConnected = false;
  List<String> _runtimeModes = const ['AST'];
  int _runtimeModeIndex = 0;
  String _cacheLabel = '0 B (0 packages)';
  bool _agentBanner = true;
  bool _remoteNotifications = false;
  bool _agenticRemoteControl = false;
  bool _allowScreenshot = false;
  bool _readRuntimeLogs = false;
  String _keepAliveMode = 'Off';
  bool _devtoolVisible = true;
  bool _shakeToShowDevtools = true;
  int currentTab = 0;

  static const String _kDoubleTapGestureKey = 'dngo_devtool_double_tap_action';
  static const String _kLongPressGestureKey = 'dngo_devtool_long_press_action';
  static const String _kTripleTapGestureKey = 'dngo_devtool_triple_tap_action';
  static const String _kFloatingToolIconKey = 'dngo_floating_tool_icon';

  FloatingToolIcon _floatingToolIcon = FloatingToolIcon.gear;
  DevToolGestureAction _doubleTapAction = DevToolGestureAction.reload;
  DevToolGestureAction _longPressAction = DevToolGestureAction.toggleTheme;
  DevToolGestureAction _tripleTapAction = DevToolGestureAction.goHome;

  /// True when this copy runs as an interpreted guest previewed by the shell.
  bool _isPreviewed = false;

  /// True while this guest currently owns the shell DevTools overlay claim.
  /// Released whenever the floating button is hidden so the shell's native
  /// shake detector stays active.
  bool _hasClaimedDevTools = false;

  /// Normalized URLs detected as static preview servers via manifest.json.
  final List<String> _previewUrls = <String>[];

  /// Normalized URLs whose manifests have already been checked.
  final List<String> _probedUrls = <String>[];

  /// True when the currently open guest server is a static preview server.
  bool _currentServerIsPreview = false;

  /// Single sheet for floating DevTools and project long-press / inactive tap.
  DNSheetController? _sheet;

  @override
  void initState() {
    super.initState();
    try {
      WidgetsBinding.instance.addObserver(this);
    } catch (_) {}
    _isPreviewed = DartGoHost.isPreviewed;
    DartGoHost.addListener(_syncFromHost);
    DartGoHost.trackScreenView('launcher_home');
    _bootstrap();
  }

  @override
  void didChangePlatformBrightness() {
    if (!mounted) return;
    if (_theme == 'system') {
      setState(() {});
    }
  }

  @override
  void dispose() {
    try {
      WidgetsBinding.instance.removeObserver(this);
    } catch (_) {}
    if (_isPreviewed && _hasClaimedDevTools) {
      _hasClaimedDevTools = false;
      unawaited(_releaseDevTools());
    }
    try {
      _sheet?.dismiss();
    } catch (_) {}
    _sheet = null;
    DartGoHost.removeListener(_syncFromHost);
    _urlController.dispose();
    super.dispose();
  }

  void _syncDevToolsClaim() {
    if (!_isPreviewed) return;
    if (_devtoolVisible && !_hasClaimedDevTools) {
      _hasClaimedDevTools = true;
      unawaited(_claimDevTools());
    } else if (!_devtoolVisible && _hasClaimedDevTools) {
      _hasClaimedDevTools = false;
      unawaited(_releaseDevTools());
    }
  }

  /// Claims DevTools, tolerating an unbound host (standalone `dart run`).
  Future<void> _claimDevTools() async {
    try {
      await DartGoHost.claimDevTools();
    } catch (_) {}
  }

  /// Releases DevTools, tolerating a host that already tore down.
  Future<void> _releaseDevTools() async {
    try {
      await DartGoHost.releaseDevTools();
    } catch (_) {}
  }

  /// Copies the host snapshot into this widget's fields. Call inside setState.
  void _readHostState() {
    _loading = DartGoHost.isScanning;
    _theme = DartGoHost.theme;
    _verbose = DartGoHost.verbose;
    _runtimeModes = DartGoHost.runtimeModes;
    final modeIndex = _runtimeModes.indexOf(DartGoHost.runtimeModeLabel);
    _runtimeModeIndex = modeIndex < 0 ? 0 : modeIndex;
    _appName = DartGoHost.appName;
    _appVersion = DartGoHost.appVersion;
    _serverUrl = DartGoHost.serverUrl;
    _isConnected = DartGoHost.isConnected;
    _cacheLabel = DartGoHost.dependencyCacheLabel;
    _agentBanner = DartGoHost.agentBannerEnabled;
    _remoteNotifications = DartGoHost.remoteNotificationsEnabled;
    _agenticRemoteControl = DartGoHost.agenticRemoteControlEnabled;
    _allowScreenshot = DartGoHost.allowScreenshotEnabled;
    _readRuntimeLogs = DartGoHost.readRuntimeLogsEnabled;
    _keepAliveMode = DartGoHost.keepAliveMode;
    _devtoolVisible = _devtoolVisibleFor(_serverUrl);
    _shakeToShowDevtools = _readShakeToShowDevtools();
  }

  /// Per-project floating pill visibility, tolerating an unbound host.
  bool _devtoolVisibleFor(String url) {
    try {
      return DartGoHost.devtoolVisibleFor(url);
    } catch (_) {
      return true;
    }
  }

  bool _readShakeToShowDevtools() {
    try {
      return DartGoHost.shakeToShowDevtoolsEnabled;
    } catch (_) {
      return true;
    }
  }

  void _toggleShakeToShowDevtools(bool enabled) {
    setState(() {
      _shakeToShowDevtools = enabled;
    });
    _run(() => DartGoHost.setShakeToShowDevtoolsEnabled(enabled));
  }

  int get _themeIndex {
    final index = _themeNames.indexOf(_theme);
    return index < 0 ? 0 : index;
  }

  void _selectTheme(int index) {
    final nextTheme = _themeNames[index];
    if (_theme == nextTheme) return;
    setState(() {
      _theme = nextTheme;
    });
    _run(() => DartGoHost.setTheme(nextTheme));
  }

  void _toggleAgenticRemoteControl(bool enabled) {
    setState(() {
      _agenticRemoteControl = enabled;
      if (enabled && _keepAliveMode.trim().toLowerCase() == 'off') {
        _keepAliveMode = 'Silent audio';
      } else if (!enabled) {
        _keepAliveMode = 'Off';
      }
    });
    _run(() => DartGoHost.setAgenticRemoteControlEnabled(enabled));
  }

  void _selectKeepAliveMode(String mode) {
    if (_keepAliveMode == mode && _agenticRemoteControl) return;
    setState(() {
      _keepAliveMode = mode;
      if (mode.trim().toLowerCase() != 'off') {
        _agenticRemoteControl = true;
      }
    });
    _run(() => DartGoHost.setKeepAliveMode(mode));
  }

  void _toggleAllowScreenshot(bool enabled) {
    setState(() {
      _allowScreenshot = enabled;
    });
    _run(() => DartGoHost.setAllowScreenshotEnabled(enabled));
  }

  void _toggleReadRuntimeLogs(bool enabled) {
    setState(() {
      _readRuntimeLogs = enabled;
    });
    _run(() => DartGoHost.setReadRuntimeLogsEnabled(enabled));
  }

  Future<void> _bootstrap() async {
    _syncFromHost();
    await _loadGestureActions();
  }

  Future<void> _loadGestureActions() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final icon = floatingToolIconFromName(
        prefs.getString(_kFloatingToolIconKey),
      );
      final doubleTap = devToolGestureActionFromName(
        prefs.getString(_kDoubleTapGestureKey),
        fallback: DevToolGestureAction.reload,
      );
      final longPress = devToolGestureActionFromName(
        prefs.getString(_kLongPressGestureKey),
        fallback: DevToolGestureAction.toggleTheme,
      );
      final tripleTap = devToolGestureActionFromName(
        prefs.getString(_kTripleTapGestureKey),
        fallback: DevToolGestureAction.goHome,
      );
      if (!mounted) return;
      setState(() {
        _floatingToolIcon = icon;
        _doubleTapAction = doubleTap;
        _longPressAction = longPress;
        _tripleTapAction = tripleTap;
      });
    } catch (_) {}
  }

  Future<void> _savePreferenceString(String key, String value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    } catch (_) {}
  }

  void _toggleShowFloatingToolButton(bool visible) {
    final autoEnableShake = !visible && !_shakeToShowDevtools;
    setState(() {
      _devtoolVisible = visible;
      if (autoEnableShake) {
        _shakeToShowDevtools = true;
      }
    });
    _syncDevToolsClaim();
    _run(() async {
      await DartGoHost.setDevtoolVisibleFor(_serverUrl, visible);
      if (autoEnableShake) {
        await DartGoHost.setShakeToShowDevtoolsEnabled(true);
      }
    });
  }

  void _selectFloatingToolIcon(FloatingToolIcon icon) {
    setState(() => _floatingToolIcon = icon);
    unawaited(_savePreferenceString(_kFloatingToolIconKey, icon.name));
  }

  void _selectDoubleTapAction(DevToolGestureAction action) {
    setState(() => _doubleTapAction = action);
    unawaited(_savePreferenceString(_kDoubleTapGestureKey, action.name));
  }

  void _selectLongPressAction(DevToolGestureAction action) {
    setState(() => _longPressAction = action);
    unawaited(_savePreferenceString(_kLongPressGestureKey, action.name));
  }

  void _selectTripleTapAction(DevToolGestureAction action) {
    setState(() => _tripleTapAction = action);
    unawaited(_savePreferenceString(_kTripleTapGestureKey, action.name));
  }

  void _runGestureAction(DevToolGestureAction action) {
    switch (action) {
      case DevToolGestureAction.none:
        break;
      case DevToolGestureAction.openDevTools:
        _openSheet();
        break;
      case DevToolGestureAction.reload:
        _run(() => DartGoHost.reload());
        break;
      case DevToolGestureAction.toggleTheme:
        final nextIndex = (_themeIndex + 1) % _themeNames.length;
        _selectTheme(nextIndex);
        break;
      case DevToolGestureAction.goHome:
        _run(() => DartGoHost.goHome());
        break;
      case DevToolGestureAction.toggleVerbose:
        final next = !_verbose;
        setState(() => _verbose = next);
        _run(() => DartGoHost.setVerbose(next));
        break;
    }
  }

  void _syncFromHost() {
    if (!mounted) return;
    setState(() {
      try {
        _readHostState();
        _projects = DartGoHost.projects;
        _recentProjects = DartGoHost.recentProjects;
      } catch (_) {}
    });
    _syncDevToolsClaim();
    _probePreviewServers();
  }

  bool _isPreviewUrl(String url) =>
      _previewUrls.contains(ProjectCard.normalizeUrl(url));

  void _onPreviewDetected(dynamic url) {
    final normalized = ProjectCard.normalizeUrl(url.toString());
    if (normalized.isEmpty || _previewUrls.contains(normalized)) return;
    if (!mounted) return;
    setState(() {
      _previewUrls.add(normalized);
      if (ProjectCard.normalizeUrl(_serverUrl) == normalized) {
        _currentServerIsPreview = true;
      }
    });
  }

  void _probePreviewServers() {
    final urls = <String>[
      for (final p in _projects) p.url,
      for (final p in _recentProjects) p.url,
      if (_serverUrl.isNotEmpty) _serverUrl,
    ];
    for (final rawUrl in urls) {
      final normalized = ProjectCard.normalizeUrl(rawUrl);
      if (normalized.isEmpty || _probedUrls.contains(normalized)) continue;
      _probedUrls.add(normalized);
      unawaited(_checkPreviewUrl(rawUrl, normalized));
    }
  }

  Future<void> _checkPreviewUrl(String rawUrl, String normalized) async {
    final isPreview = await ProjectCard.isStaticPreviewServer(rawUrl);
    if (!mounted || !isPreview) return;
    setState(() {
      if (!_previewUrls.contains(normalized)) {
        _previewUrls.add(normalized);
      }
      if (ProjectCard.normalizeUrl(_serverUrl) == normalized) {
        _currentServerIsPreview = true;
      }
    });
  }

  /// Runs [action], swallows a bridge failure, then re-reads the host state.
  ///
  /// [action] is `Function`, not a typed closure: interpreted callbacks are
  /// `dynamic Function(...)` and an annotated parameter would reject them.
  Future<void> _run(Function action) async {
    try {
      await action();
    } catch (_) {}
    _syncFromHost();
  }

  List<DartGoProject> get _activeProjects => [
    for (final project in _projects)
      if (project.isActive && !_isPreviewUrl(project.url)) project,
  ];

  /// Recents list including any active preview servers not already listed.
  List<DartGoProject> get _recentsProjects {
    final seen = <String>[];
    final result = <DartGoProject>[];
    for (final project in _recentProjects) {
      final key = ProjectCard.normalizeUrl(project.url);
      if (!seen.contains(key)) {
        seen.add(key);
        result.add(project);
      }
    }
    for (final project in _projects) {
      if (_isPreviewUrl(project.url)) {
        final key = ProjectCard.normalizeUrl(project.url);
        if (!seen.contains(key)) {
          seen.add(key);
          result.add(project);
        }
      }
    }
    return result;
  }

  /// Tap on a recent row: open when online, otherwise show the sheet.
  void _onRecentProjectTap(DartGoProject project) {
    if (project.isActive) {
      _run(() => DartGoHost.openProject(project));
      return;
    }
    _openSheet(project: project);
  }

  /// Opens the shared DevTools sheet.
  ///
  /// With [project], secondary/primary become Remove / Open Project. Without,
  /// they stay Go Home / Reload for the floating pill (preview mode).
  void _openSheet({DartGoProject? project}) {
    if (_sheet != null) return;
    final forProject = project != null;
    final sheetUrl = forProject ? project.url : _serverUrl;
    final isDevServer = forProject
        ? !_isPreviewUrl(project.url)
        : !_currentServerIsPreview;
    _sheet = showBottomSheet(
      context,
      detents: const [DNSheetDetent.medium, DNSheetDetent.large],
      initialDetent: DNSheetDetent.medium,
      showGrabber: true,
      cornerRadius: 30,
      backgroundColor: resolveHostUiTheme(_theme, context).popover,
      builder: (ctx, controller) => HostDevToolSheet(
        controller: controller,
        appName: forProject ? project.appName : _appName,
        appVersion: forProject
            ? project.appVersion ?? _appVersion
            : _appVersion,
        serverUrl: forProject ? project.url : _serverUrl,
        isConnected: forProject ? project.isActive : _isConnected,
        isDevServer: isDevServer,
        globalAgenticControlEnabled: _agenticRemoteControl,
        agenticControlEnabled: _agenticRemoteControl,
        onToggleAgenticControl: (value) => _run(
          () => DartGoHost.setAgenticRemoteControlEnabled(value == true),
        ),
        allowScreenshot: _allowScreenshot,
        onToggleAllowScreenshot: (value) =>
            _run(() => DartGoHost.setAllowScreenshotEnabled(value == true)),
        shareLogs: _readRuntimeLogs,
        onToggleShareLogs: (value) =>
            _run(() => DartGoHost.setReadRuntimeLogsEnabled(value == true)),
        runtimeModes: _runtimeModes,
        selectedRuntimeModeIndex: _runtimeModeIndex,
        onSelectRuntimeMode: (index) => _run(() async {
          await DartGoHost.setRuntimeMode(_runtimeModes[index]);
        }),
        themeModes: const ['System', 'Light', 'Dark'],
        selectedThemeIndex: _themeIndex,
        onSelectTheme: (index) => _run(() async {
          await DartGoHost.setTheme(_themeNames[index]);
        }),
        verbose: _verbose,
        onToggleVerbose: (value) => _run(() => DartGoHost.setVerbose(value)),
        agentBanner: _agentBanner,
        onToggleAgentBanner: (value) =>
            _run(() => DartGoHost.setAgentBannerEnabled(value)),
        remoteNotifications: _remoteNotifications,
        onToggleRemoteNotifications: (value) =>
            _run(() => DartGoHost.setRemoteNotificationsEnabled(value)),
        devtoolButtonVisible: _devtoolVisibleFor(sheetUrl),
        onToggleDevtoolButton: (value) => _run(
          () => DartGoHost.setDevtoolVisibleFor(sheetUrl, value == true),
        ),
        cacheLabel: _cacheLabel,
        onClearCache: () => _run(() => DartGoHost.clearDependencyCache()),
        onRescan: () => _run(() async {
          await DartGoHost.refresh();
        }),
        secondaryActionIsRemove: forProject,
        primaryActionTitle: forProject
            ? (isDevServer ? 'Open Project' : 'Preview')
            : 'Reload',
        onGoHome: () => _run(
          () => forProject
              ? DartGoHost.removeProject(project)
              : DartGoHost.goHome(),
        ),
        onReload: () => _run(
          () => forProject
              ? DartGoHost.openProject(project)
              : DartGoHost.reload(),
        ),
      ),
      onDismissed: () {
        _sheet = null;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return HostUiTheme(
      mode: _theme,
      child: Builder(
        builder: (context) {
          final theme = context.theme;
          // The pill sits in a full-screen stack above the Scaffold, not in the
          // body: `MediaQuery` reports the screen, and inside the body its
          // origin is shifted down by the app bar, which pushed the default
          // bottom-right corner past the body's bottom edge (the pill then
          // never showed).
          final launcher = Scaffold(
            backgroundColor: theme.background,
            extendBodyBehindAppBar: true,
            extendBody: true,
            ios: const ScaffoldIOSConfig(
              scrollEdgeEffectStyle: ScrollEdgeEffectStyle.soft,
            ),
            appBar: buildLauncherAppBar(
              context,
              title: switch (currentTab) {
                1 => "Learn",
                2 => "Settings",
                _ => "Home",
              },
              onScanQr: currentTab == 0
                  ? () {
                      Navigator.of(context).push(
                        PageRoute(
                          builder: (_) => QrScannerPage(
                            onScanned: (link) => _run(
                              () => DartGoHost.openWithLink(link.toString()),
                            ),
                          ),
                        ),
                      );
                    }
                  : null,
            ),
            bottomNavigationBar: BottomNavigationBar(
              currentIndex: currentTab,
              labelFontStyle: const TextStyle(fontSize: 0),
              selectedLabelFontStyle: const TextStyle(fontSize: 0),
              iconColor: theme.mutedForeground,
              selectedIconColor: theme.foreground,
              onTap: (value) {
                setState(
                  () {
                    currentTab = value;
                  },
                );
                DartGoHost.trackScreenView(switch (value) {
                  1 => 'launcher_learn',
                  2 => 'launcher_settings',
                  _ => 'launcher_home',
                });
              },
              items: [
                BottomNavigationBarItem(
                  label: "Home",
                  icon: Icon(GoLogo.icon, size: 25.2),
                  activeIcon: Icon(GoLogo.icon, size: 25.2),
                ),
                BottomNavigationBarItem(
                  label: "Learn",
                  icon: Icon(CupertinoIcons.book, size: 25.2),
                  activeIcon: Icon(CupertinoIcons.book_fill, size: 25.2),
                ),
                BottomNavigationBarItem(
                  label: "Settings",
                  icon: Icon(CupertinoIcons.gear_alt, size: 25.2),
                  activeIcon: Icon(CupertinoIcons.gear_alt_fill, size: 25.2),
                ),
              ],
            ),
            body: switch (currentTab) {
              0 => SingleChildScrollView(
                  padding: EdgeInsets.only(
                    left: 14,
                    right: 14,
                    top: MediaQuery.paddingOf(context).top +
                        (Platform.isIOS ? 108 : 56),
                    bottom: Platform.isIOS
                        ? 66 + MediaQuery.paddingOf(context).bottom
                        : 20,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Text(
                          'DEVELOPMENT SERVER',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.6,
                            color: theme.mutedForeground,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (_activeProjects.isEmpty) ...[
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: theme.secondary,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Start a local development server with:',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: theme.foreground,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Icon(
                                    Icons.terminal_2,
                                    color: theme.mutedForeground,
                                    size: 22,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    'dngo start',
                                    style: TextStyle(
                                      color: theme.foreground,
                                      fontSize: 14,
                                      fontFamily: 'AndaleMono',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ] else
                        Container(
                          decoration: BoxDecoration(
                            color: theme.secondary,
                            borderRadius: BorderRadius.circular(18),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: ListView.separated(
                              itemCount: _activeProjects.length,
                              shrinkWrap: true,
                              padding: EdgeInsets.zero,
                              physics: const NeverScrollableScrollPhysics(),
                              separatorBuilder: (context, index) => Divider(
                                color: theme.border,
                                height: 1,
                                thickness: 1,
                              ),
                              itemBuilder: (context, index) {
                                final project = _activeProjects[index];
                                return ProjectCard(
                                  project: project,
                                  position: ProjectPosition.at(
                                    index,
                                    _activeProjects.length,
                                  ),
                                  showActiveBadge: true,
                                  isPreview: _isPreviewUrl(project.url),
                                  onPreviewDetected: _onPreviewDetected,
                                  onTap: (selected) => _run(
                                    () => DartGoHost.openProject(selected),
                                  ),
                                  onLongPress: (p) => _openSheet(project: p),
                                );
                              },
                            ),
                          ),
                        ),
                      const SizedBox(height: 28),
                      RecentProjectsList(
                        projects: _recentsProjects,
                        isLoading: _loading,
                        previewUrls: _previewUrls,
                        onPreviewDetected: _onPreviewDetected,
                        onSelectProject: _onRecentProjectTap,
                        onLongPressProject: (p) => _openSheet(project: p),
                        onRemoveProject: (p) => _run(
                          () => DartGoHost.removeProject(p),
                        ),
                      ),
                    ],
                  ),
                ),

                1 => const HostLearnTab(),

                2 => HostSettingsTab(
                  themeIndex: _themeIndex,
                  themeLabels: _themeLabels,
                  themeIcons: _themeIcons,
                  onSelectTheme: _selectTheme,
                  agenticRemoteControl: _agenticRemoteControl,
                  onToggleAgenticRemoteControl: _toggleAgenticRemoteControl,
                  keepAliveMode: _keepAliveMode,
                  onSelectKeepAliveMode: _selectKeepAliveMode,
                  allowScreenshot: _allowScreenshot,
                  onToggleAllowScreenshot: _toggleAllowScreenshot,
                  readRuntimeLogs: _readRuntimeLogs,
                  onToggleReadRuntimeLogs: _toggleReadRuntimeLogs,
                  agentBanner: _agentBanner,
                  onToggleAgentBanner: (v) => _run(
                    () => DartGoHost.setAgentBannerEnabled(v == true),
                  ),
                  remoteNotifications: _remoteNotifications,
                  onToggleRemoteNotifications: (v) => _run(
                    () => DartGoHost.setRemoteNotificationsEnabled(v == true),
                  ),
                  showFloatingToolButton: _devtoolVisible,
                  onToggleShowFloatingToolButton: _toggleShowFloatingToolButton,
                  floatingToolIcon: _floatingToolIcon,
                  onSelectFloatingToolIcon: _selectFloatingToolIcon,
                  shakeToShowDevtools: _shakeToShowDevtools,
                  onToggleShakeToShowDevtools: _toggleShakeToShowDevtools,
                  doubleTapAction: _doubleTapAction,
                  longPressAction: _longPressAction,
                  tripleTapAction: _tripleTapAction,
                  onSelectDoubleTapAction: _selectDoubleTapAction,
                  onSelectLongPressAction: _selectLongPressAction,
                  onSelectTripleTapAction: _selectTripleTapAction,
                  onRunGestureAction: _runGestureAction,
                  statLabels: _statLabels,
                  statValues: [
                    DartGoHost.dartNativeVersion,
                    _sdkVersionLabel(DartGoHost.dngoVersion),
                    DartGoHost.runtimeVersion,
                  ],
                ),
              _ => const SizedBox.shrink(),
            },
          );
          // DevTools belongs to a preview in progress: the shell's home route
          // shows no pill, matching the shell overlay, which only appears once
          // a guest is mounted. A previewed copy renders and claims its own.
          final children = _isPreviewed && _devtoolVisible
              ? <Widget>[
                  launcher,
                  HostDevToolButton(
                    theme: theme,
                    isConnected: _isConnected,
                    showConnectionStatus: !_currentServerIsPreview,
                    icon: _floatingToolIcon,
                    topInset: Platform.isIOS ? 96.0 : 56.0,
                    bottomInset: Platform.isIOS ? 66.0 : 56.0,
                    onTap: _openSheet,
                    onDoubleTap: () => _runGestureAction(_doubleTapAction),
                    onLongPress: () => _runGestureAction(_longPressAction),
                    onTripleTap: () => _runGestureAction(_tripleTapAction),
                  ),
                ]
              : <Widget>[launcher];
          return Stack(fit: StackFit.expand, children: children);
        },
      ),
    );
  }
}
