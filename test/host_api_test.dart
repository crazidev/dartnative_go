import 'package:dngo_api/host_api.dart';
import 'package:test/test.dart';

void main() {
  late _FakeHost fake;

  setUp(() {
    fake = _FakeHost();
    DartGoHost.bind(fake);
  });

  tearDown(() {
    DartGoHost.unbind(fake);
  });

  test('discover and refresh return the binding snapshot', () async {
    fake.projects = const [
      DartGoProject(
        appName: 'Example',
        url: 'http://127.0.0.1:8088',
        isActive: true,
      ),
    ];

    final discovered = await DartGoHost.discover();
    expect(discovered.single.appName, 'Example');

    fake.projects = const [
      DartGoProject(appName: 'UI', url: 'http://127.0.0.1:8090'),
    ];
    final refreshed = await DartGoHost.refresh();
    expect(refreshed.single.url, 'http://127.0.0.1:8090');
    expect(fake.refreshed, isTrue);
    expect(DartGoHost.projects.single.appName, 'UI');
  });

  test('open, theme, verbose, reload, and go home reach the binding', () async {
    var notified = 0;
    DartGoHost.addListener(() => notified++);

    await DartGoHost.openProject(
      const DartGoProject(appName: 'Example', url: 'http://10.0.0.8:8088'),
    );
    await DartGoHost.openWithLink(
      'dartnativego://open?url=http://10.0.0.2:8088',
    );
    expect(await DartGoHost.toggleTheme(), 'light');
    expect(DartGoHost.theme, 'light');
    await DartGoHost.openDevTools();
    await DartGoHost.setVerbose(true);
    expect(DartGoHost.verbose, isTrue);
    expect(await DartGoHost.toggleVerbose(), isFalse);
    await DartGoHost.reload();
    await DartGoHost.goHome();
    await DartGoHost.cycleRuntimeMode();

    expect(fake.openedUrl, 'http://10.0.0.8:8088');
    expect(fake.link, 'dartnativego://open?url=http://10.0.0.2:8088');
    expect(fake.devToolsOpened, isTrue);
    expect(fake.reloaded, isTrue);
    expect(fake.wentHome, isTrue);
    expect(fake.cycledMode, isTrue);
    expect(fake.listeners, isNotEmpty);
    expect(notified, greaterThan(0));

    final listener = fake.listeners.single;
    DartGoHost.removeListener(listener);
    expect(fake.listeners, isEmpty);
    expect(DartGoHost.binding, same(fake));
  });

  test('agentic remote control is off unless the build flag is set', () {
    expect(DartGoHost.agenticRemoteControlAvailable, isFalse);
  });

  test('unbound calls fail clearly', () {
    DartGoHost.unbind(fake);
    expect(DartGoHost.discover, throwsStateError);
  });

  test('floating devtool visibility is per project', () async {
    expect(DartGoHost.devtoolVisibleFor('http://10.0.0.8:8088'), isTrue);

    await DartGoHost.setDevtoolVisibleFor('http://10.0.0.8:8088', false);

    expect(DartGoHost.devtoolVisibleFor('http://10.0.0.8:8088'), isFalse);
    expect(DartGoHost.devtoolVisibleFor('http://10.0.0.9:8088'), isTrue);
  });

  test('agent notice and keep-alive settings reach the binding', () async {
    await DartGoHost.setAgentBannerEnabled(false);
    await DartGoHost.setRemoteNotificationsEnabled(true);
    await DartGoHost.setKeepAliveMode('Silent audio');
    await DartGoHost.setAgenticRemoteControlEnabled(true);
    await DartGoHost.setAllowScreenshotEnabled(true);
    await DartGoHost.setReadRuntimeLogsEnabled(false);

    expect(DartGoHost.agentBannerEnabled, isFalse);
    expect(DartGoHost.remoteNotificationsEnabled, isTrue);
    expect(DartGoHost.keepAliveMode, 'Silent audio');
    expect(
      DartGoHost.keepAliveModes,
      ['Off', 'Silent audio', 'Background location'],
    );
    expect(DartGoHost.agenticRemoteControlEnabled, isTrue);
    expect(DartGoHost.allowScreenshotEnabled, isTrue);
    expect(DartGoHost.readRuntimeLogsEnabled, isFalse);
    expect(DartGoHost.shakeToShowDevtoolsEnabled, isTrue);

    await DartGoHost.setShakeToShowDevtoolsEnabled(false);
    expect(DartGoHost.shakeToShowDevtoolsEnabled, isFalse);
  });
}

class _FakeHost implements DartGoHostBinding {
  @override
  List<DartGoProject> projects = const [];

  @override
  List<DartGoProject> get recentProjects => projects;

  bool refreshed = false;
  String? openedUrl;
  String? link;
  String themeName = 'system';
  bool devToolsOpened = false;
  bool verboseFlag = false;
  bool reloaded = false;
  bool wentHome = false;
  bool cycledMode = false;
  bool agentBanner = true;
  bool remoteNotifications = false;
  String keepAlive = 'Off';
  bool agenticRemoteControl = false;
  bool allowScreenshot = false;
  bool readRuntimeLogs = true;
  bool shakeToShowDevtools = true;
  final Map<String, bool> devtoolVisible = {};
  final List<void Function()> listeners = [];

  @override
  Future<List<DartGoProject>> discover() async => projects;

  @override
  Future<List<DartGoProject>> refresh() async {
    refreshed = true;
    return projects;
  }

  @override
  bool get isScanning => false;

  @override
  Future<void> openProject(DartGoProject project) async {
    openedUrl = project.url;
  }

  @override
  Future<void> removeProject(DartGoProject project) async {
    projects = [
      for (final item in projects)
        if (item.url != project.url) item,
    ];
  }

  @override
  Future<void> openWithLink(String value) async {
    link = value;
  }

  @override
  Future<String> toggleTheme() async {
    themeName = 'light';
    return themeName;
  }

  @override
  String get theme => themeName;

  @override
  Future<void> openDevTools() async {
    devToolsOpened = true;
  }

  @override
  Future<void> claimDevTools() async {}

  @override
  Future<void> releaseDevTools() async {}

  @override
  bool get verbose => verboseFlag;

  @override
  Future<void> setVerbose(bool enabled) async {
    verboseFlag = enabled;
    for (final listener in List<void Function()>.of(listeners)) {
      listener();
    }
  }

  @override
  Future<void> reload() async {
    reloaded = true;
  }

  @override
  Future<void> goHome() async {
    wentHome = true;
  }

  @override
  String get runtimeModeLabel => 'AST';

  @override
  List<String> get runtimeModes => const ['AST'];

  @override
  Future<void> setRuntimeMode(String label) async {}

  @override
  Future<void> cycleRuntimeMode() async {
    cycledMode = true;
  }

  @override
  String get appName => 'Fake';

  @override
  String? get appVersion => null;

  @override
  String get serverUrl => '';

  @override
  bool get isConnected => false;

  @override
  String get dependencyCacheLabel => '0 B (0 packages)';

  @override
  Future<void> clearDependencyCache() async {}

  @override
  bool get agentBannerEnabled => agentBanner;

  @override
  Future<void> setAgentBannerEnabled(bool enabled) async {
    agentBanner = enabled;
  }

  @override
  bool get remoteNotificationsEnabled => remoteNotifications;

  @override
  Future<void> setRemoteNotificationsEnabled(bool enabled) async {
    remoteNotifications = enabled;
  }

  @override
  String get keepAliveMode => keepAlive;

  @override
  List<String> get keepAliveModes => const [
    'Off',
    'Silent audio',
    'Background location',
  ];

  @override
  Future<void> setKeepAliveMode(String mode) async {
    keepAlive = mode;
  }

  @override
  bool get agenticRemoteControlEnabled => agenticRemoteControl;

  @override
  Future<void> setAgenticRemoteControlEnabled(bool enabled) async {
    agenticRemoteControl = enabled;
  }

  @override
  bool get allowScreenshotEnabled => allowScreenshot;

  @override
  Future<void> setAllowScreenshotEnabled(bool enabled) async {
    allowScreenshot = enabled;
  }

  @override
  bool get readRuntimeLogsEnabled => readRuntimeLogs;

  @override
  Future<void> setReadRuntimeLogsEnabled(bool enabled) async {
    readRuntimeLogs = enabled;
  }

  @override
  bool get shakeToShowDevtoolsEnabled => shakeToShowDevtools;

  @override
  Future<void> setShakeToShowDevtoolsEnabled(bool enabled) async {
    shakeToShowDevtools = enabled;
  }

  @override
  bool devtoolVisibleFor(String projectUrl) =>
      devtoolVisible[projectUrl] ?? true;

  @override
  Future<void> setDevtoolVisibleFor(String projectUrl, bool visible) async {
    devtoolVisible[projectUrl] = visible;
  }

  @override
  Future<String> setTheme(String mode) async {
    themeName = mode;
    return themeName;
  }

  @override
  Future<bool?> loadPushPermissionGranted() async => true;

  @override
  Future<String?> loadGoPushToken() async => null;

  @override
  Future<DartGoPushRegistration> registerPushDevice({
    required String fcmToken,
    required bool permissionGranted,
  }) async => const DartGoPushRegistration(
    goPushToken: 'dgo_aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    isNewToken: true,
    synced: true,
  );

  @override
  Future<DartGoPushRegistration?> resyncPushDevice() async => null;

  @override
  Future<String> queuePushCommand({
    required String goPushToken,
    required String title,
    required String body,
  }) async => 'cmd_1';

  @override
  void trackScreenView(String screenName, {String? previousScreen}) {}

  @override
  void trackEvent(String name, {Map<String, dynamic>? properties}) {}

  @override
  Future<void> recordTestFatalCrash({String? reason}) async {}

  @override
  void addListener(void Function() listener) {
    listeners.add(listener);
  }

  @override
  void removeListener(void Function() listener) {
    listeners.remove(listener);
  }
}
