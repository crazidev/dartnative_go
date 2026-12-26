import 'package:dngo_api/host_api.dart';

import '../client/project_model.dart' as host;
import '../push/push_device_registration.dart';
import '../telemetry/telemetry_service.dart';

/// Adapts shell callbacks to [DartGoHostBinding].
///
/// The shell owns the scanner, navigator, and theme controller. This class
/// only forwards and notifies listeners so both the embedded UI and an
/// interpreted preview see the same snapshot.
class ShellHostBinding implements DartGoHostBinding {
  ShellHostBinding({
    required this.readProjects,
    required this.readRecentProjects,
    required this.readScanning,
    required this.discoverProjects,
    required this.refreshProjects,
    required this.openProjectAt,
    required this.removeProjectAt,
    required this.openLink,
    required this.cycleTheme,
    required this.readTheme,
    required this.writeTheme,
    required this.showDevTools,
    required this.setGuestDevTools,
    required this.readVerboseFlag,
    required this.writeVerbose,
    required this.restartGuest,
    required this.leavePreview,
    required this.readRuntimeMode,
    required this.readRuntimeModes,
    required this.selectMode,
    required this.cycleMode,
    required this.readAppName,
    required this.readAppVersion,
    required this.readServerUrl,
    required this.readConnected,
    required this.readCacheLabel,
    required this.clearCache,
    required this.readAgentBanner,
    required this.writeAgentBanner,
    required this.readRemoteNotifications,
    required this.writeRemoteNotifications,
    required this.readKeepAliveMode,
    required this.readKeepAliveModes,
    required this.writeKeepAliveMode,
    required this.readAgenticRemoteControl,
    required this.writeAgenticRemoteControl,
    required this.readAllowScreenshot,
    required this.writeAllowScreenshot,
    required this.readReadRuntimeLogs,
    required this.writeReadRuntimeLogs,
    required this.readDevtoolVisible,
    required this.writeDevtoolVisible,
    required this.readShakeToShowDevtools,
    required this.writeShakeToShowDevtools,
    PushDeviceRegistrar? pushRegistrar,
  }) : _pushRegistrar =
           pushRegistrar ??
           PushDeviceRegistrar(appVersion: DartGoHost.runtimeVersion);

  final PushDeviceRegistrar _pushRegistrar;

  final List<host.DartGoProject> Function() readProjects;
  final List<host.DartGoProject> Function() readRecentProjects;
  final bool Function() readScanning;
  final Future<List<host.DartGoProject>> Function() discoverProjects;
  final Future<List<host.DartGoProject>> Function() refreshProjects;
  final void Function(String url, {String? appName}) openProjectAt;
  final Future<void> Function(String url) removeProjectAt;
  final Future<void> Function(String link) openLink;
  final Future<String> Function() cycleTheme;
  final String Function() readTheme;
  final Future<String> Function(String mode) writeTheme;
  final void Function() showDevTools;
  final void Function(bool owns) setGuestDevTools;
  final bool Function() readVerboseFlag;
  final void Function(bool enabled) writeVerbose;
  final Future<void> Function() restartGuest;
  final void Function() leavePreview;
  final String Function() readRuntimeMode;
  final List<String> Function() readRuntimeModes;
  final void Function(String label) selectMode;
  final void Function() cycleMode;
  final String Function() readAppName;
  final String? Function() readAppVersion;
  final String Function() readServerUrl;
  final bool Function() readConnected;
  final String Function() readCacheLabel;
  final Future<void> Function() clearCache;
  final bool Function() readAgentBanner;
  final void Function(bool enabled) writeAgentBanner;
  final bool Function() readRemoteNotifications;
  final Future<void> Function(bool enabled) writeRemoteNotifications;
  final String Function() readKeepAliveMode;
  final List<String> Function() readKeepAliveModes;
  final Future<void> Function(String mode) writeKeepAliveMode;
  final bool Function() readAgenticRemoteControl;
  final Future<void> Function(bool enabled) writeAgenticRemoteControl;
  final bool Function() readAllowScreenshot;
  final Future<void> Function(bool enabled) writeAllowScreenshot;
  final bool Function() readReadRuntimeLogs;
  final Future<void> Function(bool enabled) writeReadRuntimeLogs;
  final bool Function(String projectUrl) readDevtoolVisible;
  final Future<void> Function(String projectUrl, bool visible)
  writeDevtoolVisible;
  final bool Function() readShakeToShowDevtools;
  final Future<void> Function(bool enabled) writeShakeToShowDevtools;

  final List<void Function()> _listeners = [];

  void notify() {
    for (final listener in List<void Function()>.of(_listeners)) {
      try {
        listener();
      } catch (_) {}
    }
  }

  static DartGoProject _convert(host.DartGoProject project) {
    return DartGoProject(
      appName: project.appName,
      url: project.url,
      isActive: project.isActive,
      appVersion: project.appVersion,
      iconUrl: project.iconUrl,
      iconBase64: project.iconBase64,
    );
  }

  static List<DartGoProject> _convertAll(List<host.DartGoProject> projects) {
    return [for (final project in projects) _convert(project)];
  }

  @override
  Future<List<DartGoProject>> discover() async {
    return _convertAll(await discoverProjects());
  }

  @override
  Future<List<DartGoProject>> refresh() async {
    final projects = _convertAll(await refreshProjects());
    notify();
    return projects;
  }

  @override
  List<DartGoProject> get projects => _convertAll(readProjects());

  @override
  List<DartGoProject> get recentProjects => _convertAll(readRecentProjects());

  @override
  bool get isScanning => readScanning();

  @override
  Future<void> openProject(DartGoProject project) async {
    openProjectAt(project.url, appName: project.appName);
  }

  @override
  Future<void> removeProject(DartGoProject project) async {
    await removeProjectAt(project.url);
    notify();
  }

  @override
  Future<void> openWithLink(String link) => openLink(link);

  @override
  Future<String> toggleTheme() async {
    final next = await cycleTheme();
    notify();
    return next;
  }

  @override
  String get theme => readTheme();

  @override
  Future<String> setTheme(String mode) async {
    final next = await writeTheme(mode);
    notify();
    return next;
  }

  @override
  Future<void> openDevTools() async {
    showDevTools();
  }

  @override
  Future<void> claimDevTools() async {
    setGuestDevTools(true);
  }

  @override
  Future<void> releaseDevTools() async {
    setGuestDevTools(false);
  }

  @override
  bool get verbose => readVerboseFlag();

  @override
  Future<void> setVerbose(bool enabled) async {
    writeVerbose(enabled);
    notify();
  }

  @override
  Future<void> reload() => restartGuest();

  @override
  Future<void> goHome() async {
    leavePreview();
  }

  @override
  String get runtimeModeLabel => readRuntimeMode();

  @override
  List<String> get runtimeModes => readRuntimeModes();

  @override
  Future<void> setRuntimeMode(String label) async {
    selectMode(label);
    notify();
  }

  @override
  Future<void> cycleRuntimeMode() async {
    cycleMode();
    notify();
  }

  @override
  String get appName => readAppName();

  @override
  String? get appVersion => readAppVersion();

  @override
  String get serverUrl => readServerUrl();

  @override
  bool get isConnected => readConnected();

  @override
  String get dependencyCacheLabel => readCacheLabel();

  @override
  Future<void> clearDependencyCache() async {
    await clearCache();
    notify();
  }

  @override
  bool get agentBannerEnabled => readAgentBanner();

  @override
  Future<void> setAgentBannerEnabled(bool enabled) async {
    writeAgentBanner(enabled);
    notify();
  }

  @override
  bool get remoteNotificationsEnabled => readRemoteNotifications();

  @override
  Future<void> setRemoteNotificationsEnabled(bool enabled) async {
    await writeRemoteNotifications(enabled);
    notify();
  }

  @override
  String get keepAliveMode => readKeepAliveMode();

  @override
  List<String> get keepAliveModes => readKeepAliveModes();

  @override
  Future<void> setKeepAliveMode(String mode) async {
    await writeKeepAliveMode(mode);
    notify();
  }

  @override
  bool get agenticRemoteControlEnabled => readAgenticRemoteControl();

  @override
  Future<void> setAgenticRemoteControlEnabled(bool enabled) async {
    await writeAgenticRemoteControl(enabled);
    notify();
  }

  @override
  bool get allowScreenshotEnabled => readAllowScreenshot();

  @override
  Future<void> setAllowScreenshotEnabled(bool enabled) async {
    await writeAllowScreenshot(enabled);
    notify();
  }

  @override
  bool get readRuntimeLogsEnabled => readReadRuntimeLogs();

  @override
  Future<void> setReadRuntimeLogsEnabled(bool enabled) async {
    await writeReadRuntimeLogs(enabled);
    notify();
  }

  @override
  bool devtoolVisibleFor(String projectUrl) => readDevtoolVisible(projectUrl);

  @override
  Future<void> setDevtoolVisibleFor(String projectUrl, bool visible) async {
    await writeDevtoolVisible(projectUrl, visible);
    notify();
  }

  @override
  bool get shakeToShowDevtoolsEnabled => readShakeToShowDevtools();

  @override
  Future<void> setShakeToShowDevtoolsEnabled(bool enabled) async {
    await writeShakeToShowDevtools(enabled);
    notify();
  }

  @override
  Future<bool?> loadPushPermissionGranted() =>
      PushDeviceRegistrar.loadPermissionGranted();

  @override
  Future<String?> loadGoPushToken() => PushDeviceRegistrar.loadGoPushToken();

  @override
  Future<DartGoPushRegistration> registerPushDevice({
    required String fcmToken,
    required bool permissionGranted,
  }) => _pushRegistrar.register(
    fcmToken: fcmToken,
    permissionGranted: permissionGranted,
  );

  @override
  Future<DartGoPushRegistration?> resyncPushDevice() => _pushRegistrar.resync();

  @override
  Future<String> queuePushCommand({
    required String goPushToken,
    required String title,
    required String body,
  }) => _pushRegistrar.queuePushCommand(
    goPushToken: goPushToken,
    title: title,
    body: body,
  );

  @override
  void trackScreenView(String screenName, {String? previousScreen}) {
    TelemetryService.trackScreenView(screenName, previousScreen: previousScreen);
  }

  @override
  void trackEvent(String name, {Map<String, dynamic>? properties}) {
    TelemetryService.trackEvent(name, properties: properties);
  }

  @override
  Future<void> recordTestFatalCrash({String? reason}) {
    return TelemetryService.recordTestFatalCrash(
      reason: reason ?? 'Manual fatal crash test from Push Notification screen',
    );
  }

  @override
  void addListener(void Function() listener) {
    if (!_listeners.contains(listener)) _listeners.add(listener);
  }

  @override
  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }
}
