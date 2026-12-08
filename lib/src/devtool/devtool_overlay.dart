import 'package:dartnative/dartnative.dart';
import 'package:dngo_ui/dngo_ui.dart';
import 'package:native_bottomsheet/native_bottomsheet.dart';
import 'package:riverpod_kit/riverpod_kit.dart';

import '../theme/theme_providers.dart';
import 'shake_detector.dart';

/// Opens the DevTools sheet from the host API without a widget callback.
class DevToolsHost {
  static void Function()? _open;

  static void register(void Function() open) => _open = open;

  static void unregister(void Function() open) {
    if (identical(_open, open)) _open = null;
  }

  static void open() => _open?.call();
}

/// Overlay widget wrapped around the mounted guest app.
///
/// Provides:
/// 1. A floating, draggable DevTools button that can be moved anywhere on screen.
/// 2. Physical device shake detection to open the native DevTools bottomsheet.
/// 3. Native bottomsheet powered by `native_bottomsheet` (`showBottomSheet`).
///
/// The pill and sheet live in `dngo_ui` so `dngo start` can preview
/// and hot-reload them. When the previewed UI claims DevTools for itself
/// (`DartGoHost.claimDevTools`), the shell disables this overlay.
class DevToolOverlay extends ConsumerStatefulWidget {
  final Widget child;
  final String appName;
  final String? appVersion;
  final String serverUrl;
  final bool isConnected;
  final Function onGoHome;
  final Function onReload;
  final String? cacheLabel;
  final Function? onClearCache;

  /// Runtime mode labels in selector order.
  final List<String> runtimeModes;

  /// Index into [runtimeModes] of the active mode.
  final int selectedRuntimeModeIndex;
  final Function? onSelectRuntimeMode;

  /// Whether verbose benchmark & diagnostic logs are enabled.
  final bool verboseLogs;
  final Function? onToggleVerbose;

  /// True when the active project is served by a live dev server (`dngo start`),
  /// false for static previews (`dngo build preview`).
  final bool isDevServer;

  /// Whether Agentic remote control is enabled globally in Settings.
  final bool globalAgenticControlEnabled;

  /// Whether Agentic control is enabled for this dev-server session.
  final bool agenticControlEnabled;
  final Function? onToggleAgenticControl;

  /// Whether remote agents may capture screenshots of the running app.
  final bool allowScreenshot;
  final Function? onToggleAllowScreenshot;

  /// Whether runtime/console logs are shared with the dev server.
  final bool shareLogs;
  final Function? onToggleShareLogs;

  /// Whether the in-app "Agent is working" banner is shown.
  final bool agentBannerEnabled;
  final Function? onToggleAgentBanner;

  /// Whether dev-server pushes also raise a native OS notification.
  final bool remoteNotificationsEnabled;
  final Function? onToggleRemoteNotifications;

  /// Whether the floating DevTools pill is drawn. Hiding it keeps shake-to-open
  /// and the host API working; the choice is per project and re-enabled from
  /// the project's long-press sheet.
  final bool showFloatingButton;
  final Function? onToggleFloatingButton;

  /// Shell-only section (the AST bundle explorer) rendered after the runtime
  /// selector. Null for non-profile sessions.
  final Widget? extraSection;

  /// Whether the floating controls are active (gated until guest app mounts).
  final bool isEnabled;

  /// Whether shaking the device opens the DevTools sheet.
  final bool shakeEnabled;

  /// Guest failure surface (banner or error view) drawn above the routes but
  /// below the floating button, so DevTools stays reachable while an error is
  /// on screen. Positioned children are fine: this is a `Stack`.
  final Widget? errorSurface;

  /// Agent activity snackbar, drawn above the routes while a remote agent is
  /// editing this project. Also a positioned child.
  final Widget? agentSurface;

  /// Host warning notice, drawn above the routes. Also positioned.
  final Widget? noticeSurface;

  const DevToolOverlay({
    super.key,
    required this.child,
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
    required this.onGoHome,
    required this.onReload,
    this.isEnabled = true,
    this.shakeEnabled = true,
    this.cacheLabel,
    this.onClearCache,
    this.runtimeModes = const ['AST'],
    this.selectedRuntimeModeIndex = 0,
    this.onSelectRuntimeMode,
    this.verboseLogs = false,
    this.onToggleVerbose,
    this.agentBannerEnabled = true,
    this.onToggleAgentBanner,
    this.remoteNotificationsEnabled = false,
    this.onToggleRemoteNotifications,
    this.showFloatingButton = true,
    this.onToggleFloatingButton,
    this.extraSection,
    this.errorSurface,
    this.agentSurface,
    this.noticeSurface,
  });

  @override
  ConsumerState<DevToolOverlay> createState() => _DevToolOverlayState();
}

class _DevToolOverlayState extends ConsumerState<DevToolOverlay> {
  late ShakeDetector _shakeDetector;
  DNSheetController? _sheet;

  @override
  void initState() {
    super.initState();
    DevToolsHost.register(_openFromHost);
    _shakeDetector = ShakeDetector(
      onShake: () {
        if (mounted) {
          showDevtools(context);
        }
      },
    );
    if (widget.isEnabled && widget.shakeEnabled) _shakeDetector.start();
  }

  @override
  void didUpdateWidget(covariant DevToolOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasShakeActive = oldWidget.isEnabled && oldWidget.shakeEnabled;
    final isShakeActive = widget.isEnabled && widget.shakeEnabled;
    if (wasShakeActive != isShakeActive) {
      if (isShakeActive) {
        _shakeDetector.start();
      } else {
        _shakeDetector.stop();
      }
    }
    if (oldWidget.isEnabled != widget.isEnabled && !widget.isEnabled) {
      // Leaving the guest (Go Home, teardown, or a previewed UI that owns
      // DevTools): close any open sheet so it cannot outlive the surface it
      // belongs to.
      _sheet?.dismiss();
      _sheet = null;
    }
  }

  @override
  void dispose() {
    DevToolsHost.unregister(_openFromHost);
    _shakeDetector.dispose();
    super.dispose();
  }

  void _openFromHost() {
    if (!mounted) return;
    showDevtools(context, force: true);
  }

  /// Opens the native bottom sheet with DevTools controls.
  ///
  /// [force] skips the "guest is mounted" gate so the host API can open the
  /// sheet from the launcher as well as from a previewed UI.
  void showDevtools(BuildContext context, {bool force = false}) {
    if (_sheet != null) return;
    if (!force && !widget.isEnabled) return;

    _sheet = showBottomSheet(
      context,
      detents: const [DNSheetDetent.medium, DNSheetDetent.large],
      initialDetent: DNSheetDetent.medium,
      showGrabber: true,
      // No `Consumer` here: `showBottomSheet` attaches this builder's widget as
      // the root of its own reconciler tree, which sits outside the app's
      // `ProviderScope`, so a `Consumer` inside it cannot resolve a container
      // and the sheet presents blank. Read the preference once from this
      // state's own `ref` (validly scoped) and hand the value down;
      // `HostDevToolSheet` keeps the selection in its own `State` and repaints
      // itself, so it needs no reactive rebuild.
      builder: (ctx, controller) => HostDevToolSheet(
        controller: controller,
        appName: widget.appName,
        appVersion: widget.appVersion,
        serverUrl: widget.serverUrl,
        isConnected: widget.isConnected,
        isDevServer: widget.isDevServer,
        globalAgenticControlEnabled: widget.globalAgenticControlEnabled,
        agenticControlEnabled: widget.agenticControlEnabled,
        onToggleAgenticControl: widget.onToggleAgenticControl,
        allowScreenshot: widget.allowScreenshot,
        onToggleAllowScreenshot: widget.onToggleAllowScreenshot,
        shareLogs: widget.shareLogs,
        onToggleShareLogs: widget.onToggleShareLogs,
        runtimeModes: widget.runtimeModes,
        selectedRuntimeModeIndex: widget.selectedRuntimeModeIndex,
        onSelectRuntimeMode: widget.onSelectRuntimeMode,
        themeModes: const ['System', 'Light', 'Dark'],
        selectedThemeIndex: ThemePreference.values.indexOf(
          ref.read(themePreferenceProvider),
        ),
        onSelectTheme: (index) => ref
            .read(themePreferenceProvider.notifier)
            .setPreference(ThemePreference.values[index]),
        verbose: widget.verboseLogs,
        onToggleVerbose: widget.onToggleVerbose,
        agentBanner: widget.agentBannerEnabled,
        onToggleAgentBanner: widget.onToggleAgentBanner,
        remoteNotifications: widget.remoteNotificationsEnabled,
        onToggleRemoteNotifications: widget.onToggleRemoteNotifications,
        devtoolButtonVisible: widget.showFloatingButton,
        onToggleDevtoolButton: widget.onToggleFloatingButton,
        cacheLabel: widget.cacheLabel,
        onClearCache: widget.onClearCache,
        onGoHome: widget.onGoHome,
        onReload: widget.onReload,
        extraSection: widget.extraSection,
      ),
      onDismissed: () {
        if (mounted) {
          setState(() {
            _sheet = null;
          });
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final preference = ref.watch(themePreferenceProvider);
    final theme = resolveHostUiTheme(preference.name, context);
    return Stack(
      fit: StackFit.expand,
      children: [
        // 1. Guest App root
        widget.child,

        // 2. Guest failure surface: above the routes (so a failure on a screen
        //    the guest pushed is visible), below the button.
        ?widget.errorSurface,

        // 2b. Agent activity snackbar.
        ?widget.agentSurface,

        // 2c. Host warning notice.
        ?widget.noticeSurface,

        // 3. Floating, draggable DevTools button (only once a guest is up).
        //    `showFloatingButton` hides it for projects that opted out; shake
        //    and `DevToolsHost.open()` still reach the sheet.
        if (widget.isEnabled && widget.showFloatingButton)
          HostDevToolButton(
            theme: theme,
            isConnected: widget.isConnected,
            onTap: () => showDevtools(context),
          ),
      ],
    );
  }
}
