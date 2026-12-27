/// Actions the DartNative Go shell exposes to its UI.
///
/// Import this library from host UI code:
///
/// ```dart
/// import 'package:dngo_api/host_api.dart';
///
/// final projects = await DartGoHost.discover();
/// await DartGoHost.openProject(projects.first);
/// ```
///
/// The same surface is re-exported as `package:dartnative_go/host_api.dart`.
/// The UI package imports this library directly so the shell can depend on
/// the UI without a package cycle. Interpreted guests never execute this
/// file: the shell bridges these URIs and forwards each call to the binding
/// it installed at startup.
library;

import 'features.dart';
import 'version.dart';

export 'features.dart';

/// Library URIs the interpreter bridge and the AST bundler agree on.
///
/// A guest that imports any of these gets the host implementation, not a
/// bundled copy of this file (whose [DartGoHost.binding] would be a
/// different static).
const Set<String> kDartGoHostApiUris = {
  'package:dngo_api/host_api.dart',
  'package:dngo_api/dngo_api.dart',
  'package:dngo/host_api.dart',
  'package:dartnative_go/host_api.dart',
};

/// A dev server the shell has discovered or the user has opened.
class DartGoProject {
  final String appName;
  final String url;
  final bool isActive;
  final String? appVersion;
  final String? iconUrl;

  /// Base64-encoded app icon from the manifest. Painted immediately; a new
  /// value replaces the previous icon when the server content hash changes.
  final String? iconBase64;

  const DartGoProject({
    required this.appName,
    required this.url,
    this.isActive = false,
    this.appVersion,
    this.iconUrl,
    this.iconBase64,
  });

  Map<String, Object?> toJson() => {
    'appName': appName,
    'url': url,
    'isActive': isActive,
    'appVersion': appVersion,
    'iconUrl': iconUrl,
    'iconBase64': iconBase64,
  };

  factory DartGoProject.fromJson(Map<String, Object?> json) {
    return DartGoProject(
      appName: json['appName'] as String? ?? 'DartNative Project',
      url: json['url'] as String? ?? '',
      isActive: json['isActive'] as bool? ?? false,
      appVersion: json['appVersion'] as String?,
      iconUrl: json['iconUrl'] as String?,
      iconBase64: json['iconBase64'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DartGoProject &&
      other.url == url &&
      other.appName == appName &&
      other.iconBase64 == iconBase64;

  @override
  int get hashCode => Object.hash(url, appName, iconBase64);
}

/// Result of registering this device's FCM token under its Go push token.
class DartGoPushRegistration {
  /// The device's Go push token (`dgo_…`), also the Firestore doc id.
  final String goPushToken;

  /// Whether this registration minted the token (first time on device).
  final bool isNewToken;

  /// Whether Firestore acknowledged the write (false when queued offline).
  final bool synced;

  const DartGoPushRegistration({
    required this.goPushToken,
    required this.isNewToken,
    required this.synced,
  });

  Map<String, Object?> toJson() => {
    'goPushToken': goPushToken,
    'isNewToken': isNewToken,
    'synced': synced,
  };

  factory DartGoPushRegistration.fromJson(Map<String, Object?> json) {
    return DartGoPushRegistration(
      goPushToken: json['goPushToken'] as String? ?? '',
      isNewToken: json['isNewToken'] as bool? ?? false,
      synced: json['synced'] as bool? ?? false,
    );
  }
}

/// What the shell must implement for [DartGoHost].
///
/// The native shell installs one of these at startup. Interpreted UI code
/// does not see this type; the bridge calls the installed binding.
abstract class DartGoHostBinding {
  /// Ensures discovery is running and returns the projects known so far.
  Future<List<DartGoProject>> discover();

  /// Forces a network rescan and returns the projects found.
  Future<List<DartGoProject>> refresh();

  /// Projects from the latest discovery snapshot (active + recent).
  List<DartGoProject> get projects;

  /// Projects the user has opened (persisted recents), not mere discoveries.
  List<DartGoProject> get recentProjects;

  /// True while a scan is in flight.
  bool get isScanning;

  /// Opens [project] in the host preview route.
  Future<void> openProject(DartGoProject project);

  /// Drops [project] from the recent/discovered list and storage.
  Future<void> removeProject(DartGoProject project);

  /// Opens a server URL or a `dartnativego://` link.
  Future<void> openWithLink(String link);

  /// Cycles system → light → dark → system. Returns the new preference name.
  Future<String> toggleTheme();

  /// Current theme preference: `system`, `light`, or `dark`.
  String get theme;

  /// Opens the host DevTools sheet.
  Future<void> openDevTools();

  /// Tells the shell that this UI renders its own DevTools.
  ///
  /// `dngo_ui` calls this from its preview entrypoint: the shell hides
  /// its floating DevTools pill and sheet so the guest's editable copy is the
  /// only one on screen. The shell restores its own DevTools on release or
  /// when the preview tears down.
  Future<void> claimDevTools();

  /// Releases the DevTools claimed with [claimDevTools].
  Future<void> releaseDevTools();

  /// Whether verbose host logs are on.
  bool get verbose;

  /// Turns verbose host logs on or off.
  Future<void> setVerbose(bool enabled);

  /// Restarts the mounted guest (DevTools Reload).
  Future<void> reload();

  /// Pops the preview route and returns to the launcher.
  Future<void> goHome();

  /// Label of the active runtime mode, for the launcher menu.
  String get runtimeModeLabel;

  /// Labels of the runtime modes this build can run, in selector order.
  List<String> get runtimeModes;

  /// Selects a runtime mode by label (`Source` / `AST`).
  Future<void> setRuntimeMode(String label);

  /// Cycles the host runtime mode (Source / AST) when more than one exists.
  Future<void> cycleRuntimeMode();

  /// Selects a theme preference by name (`system`, `light`, `dark`).
  Future<String> setTheme(String mode);

  /// Name of the project currently previewed (or the last one opened).
  String get appName;

  /// Version reported by the previewed project's manifest, when known.
  String? get appVersion;

  /// Dev server URL of the previewed project, empty on the launcher.
  String get serverUrl;

  /// Whether the live reload socket for the previewed project is connected.
  bool get isConnected;

  /// Human-readable dependency cache size, e.g. `1.2 MB (4 packages)`.
  String get dependencyCacheLabel;

  /// Empties the on-device dependency cache.
  Future<void> clearDependencyCache();

  /// Whether the in-app "Agent is working" banner is shown.
  bool get agentBannerEnabled;

  /// Shows or hides the agent banner.
  Future<void> setAgentBannerEnabled(bool enabled);

  /// Whether dev-server pushes also raise a native OS notification.
  bool get remoteNotificationsEnabled;

  /// Enables native notifications (asks for permission the first time).
  Future<void> setRemoteNotificationsEnabled(bool enabled);

  /// How the shell keeps the app alive in the background: `off`,
  /// `silentAudio`, or `location`.
  String get keepAliveMode;

  /// Selectable keep-alive modes, in display order.
  List<String> get keepAliveModes;

  /// Selects a keep-alive mode by name.
  Future<void> setKeepAliveMode(String mode);

  /// Whether agentic remote control is enabled (master toggle).
  ///
  /// When turned on, background keep-alive defaults to `Silent audio` if
  /// currently off. When turned off, background keep-alive is stopped and
  /// remote screenshot capture is denied.
  bool get agenticRemoteControlEnabled;

  /// Turns agentic remote control on or off.
  Future<void> setAgenticRemoteControlEnabled(bool enabled);

  /// Whether remote agents may capture a screenshot of the current app window.
  ///
  /// Off by default. Screenshot capture also requires
  /// [agenticRemoteControlEnabled] to be true.
  bool get allowScreenshotEnabled;

  /// Turns remote screenshot capture on or off.
  Future<void> setAllowScreenshotEnabled(bool enabled);

  /// Whether runtime/console logs are forwarded to the dev server over WS.
  ///
  /// On by default.
  bool get readRuntimeLogsEnabled;

  /// Turns runtime/console log forwarding on or off.
  Future<void> setReadRuntimeLogsEnabled(bool enabled);

  /// Whether the floating DevTools pill is shown for the project at
  /// [projectUrl]. True by default.
  bool devtoolVisibleFor(String projectUrl);

  /// Shows or hides the floating DevTools pill for the project at
  /// [projectUrl]. The choice is stored per project.
  Future<void> setDevtoolVisibleFor(String projectUrl, bool visible);

  /// Whether shaking the device opens the DevTools sheet. True by default.
  bool get shakeToShowDevtoolsEnabled;

  /// Enables or disables shake-to-open DevTools.
  Future<void> setShakeToShowDevtoolsEnabled(bool enabled);

  /// Persisted push notification permission flag, or null if never recorded.
  Future<bool?> loadPushPermissionGranted();

  /// Persisted Go push token (`dgo_…`), or null before first registration.
  Future<String?> loadGoPushToken();

  /// Registers [fcmToken] under this device's Go push token in Firestore.
  Future<DartGoPushRegistration> registerPushDevice({
    required String fcmToken,
    required bool permissionGranted,
  });

  /// Re-uploads the last seen FCM token under the existing Go push token.
  Future<DartGoPushRegistration?> resyncPushDevice();

  /// Queues a test push command for [goPushToken] and returns the command id.
  Future<String> queuePushCommand({
    required String goPushToken,
    required String title,
    required String body,
  });

  /// Records an explicit screen view for host telemetry.
  void trackScreenView(String screenName, {String? previousScreen});

  /// Tracks a custom analytics event for host telemetry.
  void trackEvent(String name, {Map<String, dynamic>? properties});

  /// Records and flushes a fatal test crash to Telling before triggering a
  /// native Crashlytics crash.
  Future<void> recordTestFatalCrash({String? reason});

  /// Notified when projects, theme, verbose, or the runtime mode change.
  void addListener(void Function() listener);

  /// Drops a listener registered with [addListener].
  void removeListener(void Function() listener);
}

/// Facade the host UI calls. The shell installs the implementation with [bind].
class DartGoHost {
  DartGoHost._();

  static DartGoHostBinding? _binding;

  /// The binding the shell installed, or null before startup / after dispose.
  static DartGoHostBinding? get binding => _binding;

  /// Installs [implementation] as the process-wide host API.
  static void bind(DartGoHostBinding implementation) {
    _binding = implementation;
  }

  /// Drops [implementation] if it is still the active binding.
  static void unbind([DartGoHostBinding? implementation]) {
    if (implementation == null || identical(_binding, implementation)) {
      _binding = null;
    }
  }

  static DartGoHostBinding get _api {
    final binding = _binding;
    if (binding == null) {
      throw StateError(
        'DartGoHost is not bound. The dartnative_go shell installs the '
        'binding at startup; interpreted guests reach it through the host '
        'API bridge.',
      );
    }
    return binding;
  }

  static Future<List<DartGoProject>> discover() => _api.discover();

  static Future<List<DartGoProject>> refresh() => _api.refresh();

  static List<DartGoProject> get projects => _api.projects;

  static List<DartGoProject> get recentProjects => _api.recentProjects;

  static bool get isScanning => _api.isScanning;

  static Future<void> openProject(DartGoProject project) =>
      _api.openProject(project);

  static Future<void> removeProject(DartGoProject project) =>
      _api.removeProject(project);

  static Future<void> openWithLink(String link) => _api.openWithLink(link);

  static Future<String> toggleTheme() => _api.toggleTheme();

  static String get theme => _api.theme;

  static Future<void> openDevTools() => _api.openDevTools();

  /// True when this UI runs as an interpreted guest previewed by the shell.
  ///
  /// The interpreter bridge overrides this getter and returns `true`; the
  /// shell's embedded copy reads the facade's `false`. UI code uses it to
  /// decide whether to render its own DevTools.
  static bool get isPreviewed => false;

  /// DartNative Go CLI / shell version compiled into this build.
  ///
  /// Available without a binding so UI and guests can check compatibility
  /// against a project's `/manifest.json` `dartGoVersion`.
  static String get dngoVersion => kDartGoVersion;

  /// DartNative SDK version this shell was built against.
  ///
  /// Compare with `/manifest.json` `dartnativeVersion` to detect skew
  /// between the running shell and the project's dev server.
  static String get dartNativeVersion => kDartNativeVersion;

  /// DartNative Go mobile runtime version compiled into this build.
  static String get runtimeVersion => kDartGoRuntimeVersion;

  /// Whether screenshot, agent banner, notify, log pull, and HTTP
  /// reload/restart are available. Background keep-alive and shake-to-show
  /// DevTools stay available when this is false.
  ///
  /// Does not require a binding: it is the compile-time
  /// [kAgenticRemoteControlEnabled] flag.
  static bool get agenticRemoteControlAvailable => kAgenticRemoteControlEnabled;

  static Future<void> claimDevTools() => _api.claimDevTools();

  static Future<void> releaseDevTools() => _api.releaseDevTools();

  static bool get verbose => _api.verbose;

  static Future<void> setVerbose(bool enabled) => _api.setVerbose(enabled);

  static Future<bool> toggleVerbose() async {
    final next = !verbose;
    await setVerbose(next);
    return next;
  }

  static Future<void> reload() => _api.reload();

  static Future<void> goHome() => _api.goHome();

  static String get runtimeModeLabel => _api.runtimeModeLabel;

  static List<String> get runtimeModes => _api.runtimeModes;

  static Future<void> setRuntimeMode(String label) =>
      _api.setRuntimeMode(label);

  static Future<void> cycleRuntimeMode() => _api.cycleRuntimeMode();

  static Future<String> setTheme(String mode) => _api.setTheme(mode);

  static String get appName => _api.appName;

  static String? get appVersion => _api.appVersion;

  static String get serverUrl => _api.serverUrl;

  static bool get isConnected => _api.isConnected;

  static String get dependencyCacheLabel => _api.dependencyCacheLabel;

  static Future<void> clearDependencyCache() => _api.clearDependencyCache();

  static bool get agentBannerEnabled => _api.agentBannerEnabled;

  static Future<void> setAgentBannerEnabled(bool enabled) =>
      _api.setAgentBannerEnabled(enabled);

  static bool get remoteNotificationsEnabled => _api.remoteNotificationsEnabled;

  static Future<void> setRemoteNotificationsEnabled(bool enabled) =>
      _api.setRemoteNotificationsEnabled(enabled);

  static String get keepAliveMode => _api.keepAliveMode;

  static List<String> get keepAliveModes => _api.keepAliveModes;

  static Future<void> setKeepAliveMode(String mode) =>
      _api.setKeepAliveMode(mode);

  static bool get agenticRemoteControlEnabled =>
      _api.agenticRemoteControlEnabled;

  static Future<void> setAgenticRemoteControlEnabled(bool enabled) =>
      _api.setAgenticRemoteControlEnabled(enabled);

  static bool get allowScreenshotEnabled => _api.allowScreenshotEnabled;

  static Future<void> setAllowScreenshotEnabled(bool enabled) =>
      _api.setAllowScreenshotEnabled(enabled);

  static bool get readRuntimeLogsEnabled => _api.readRuntimeLogsEnabled;

  static Future<void> setReadRuntimeLogsEnabled(bool enabled) =>
      _api.setReadRuntimeLogsEnabled(enabled);

  static bool devtoolVisibleFor(String projectUrl) =>
      _api.devtoolVisibleFor(projectUrl);

  static Future<void> setDevtoolVisibleFor(
    String projectUrl,
    bool visible,
  ) => _api.setDevtoolVisibleFor(projectUrl, visible);

  static bool get shakeToShowDevtoolsEnabled => _api.shakeToShowDevtoolsEnabled;

  static Future<void> setShakeToShowDevtoolsEnabled(bool enabled) =>
      _api.setShakeToShowDevtoolsEnabled(enabled);

  static Future<bool?> loadPushPermissionGranted() =>
      _api.loadPushPermissionGranted();

  static Future<String?> loadGoPushToken() => _api.loadGoPushToken();

  static Future<DartGoPushRegistration> registerPushDevice({
    required String fcmToken,
    required bool permissionGranted,
  }) => _api.registerPushDevice(
    fcmToken: fcmToken,
    permissionGranted: permissionGranted,
  );

  static Future<DartGoPushRegistration?> resyncPushDevice() =>
      _api.resyncPushDevice();

  static Future<String> queuePushCommand({
    required String goPushToken,
    required String title,
    required String body,
  }) => _api.queuePushCommand(
    goPushToken: goPushToken,
    title: title,
    body: body,
  );

  static void trackScreenView(String screenName, {String? previousScreen}) {
    _binding?.trackScreenView(screenName, previousScreen: previousScreen);
  }

  static void trackEvent(String name, {Map<String, dynamic>? properties}) {
    _binding?.trackEvent(name, properties: properties);
  }

  static Future<void> recordTestFatalCrash({String? reason}) async {
    await _binding?.recordTestFatalCrash(reason: reason);
  }

  static void addListener(void Function() listener) =>
      _api.addListener(listener);

  static void removeListener(void Function() listener) =>
      _api.removeListener(listener);
}
