import 'dart:async';

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_camera/dartnative_camera.dart';
import 'package:dartnative_connectivity/connectivity.dart';
import 'package:dartnative_media_picker/dartnative_media_picker.dart';
import 'package:dartnative_notifications/dartnative_notifications.dart';
import 'package:dartnative_share/dartnative_share.dart';
import 'package:dartnative_shared_preferences/dartnative_shared_preferences.dart';
import 'package:dartnative_url_launcher/dartnative_url_launcher.dart';
import 'package:dartnative_webview/dartnative_webview.dart';
import 'package:local_auth_kit/local_auth_kit.dart';
import 'package:quick_actions_kit/quick_actions_kit.dart';

import '../theme/host_ui_theme.dart';
import 'learn_widgets.dart';

/// Registry of interactive native plugin examples bundled with DartNative Go.
List<LearnExampleEntry> buildPluginLearnExamples() {
  return [
    LearnExampleEntry(
      id: 'plugin_camera',
      title: 'Camera',
      subtitle: 'Live hardware preview, flash & photo capture',
      description:
          'Streams a hardware camera feed into CameraPreview (AVFoundation on '
          'iOS, CameraX on Android) with lens switching, flash, and JPEG capture.',
      category: LearnCategory.plugins,
      packageName: 'dartnative_camera',
      icon: CupertinoIcons.camera,
      builder: (String themeMode) => const CameraPluginExample(),
    ),
    LearnExampleEntry(
      id: 'plugin_media_picker',
      title: 'Media Picker',
      subtitle: 'Pick images & videos from native gallery',
      description:
          'Opens the system photo and video picker via showMediaPicker and '
          'returns selected file names, types, and local paths.',
      category: LearnCategory.plugins,
      packageName: 'dartnative_media_picker',
      icon: CupertinoIcons.photo_on_rectangle,
      builder: (String themeMode) => const MediaPickerPluginExample(),
    ),
    LearnExampleEntry(
      id: 'plugin_notifications',
      title: 'Push & Local Notifications',
      subtitle: 'Permission request, alerts & tap payload stream',
      description:
          'Requests notification permission, dispatches system notifications '
          'with custom payloads, and listens for notification tap events.',
      category: LearnCategory.plugins,
      packageName: 'dartnative_notifications',
      icon: CupertinoIcons.bell,
      builder: (String themeMode) => const NotificationsPluginExample(),
    ),
    LearnExampleEntry(
      id: 'plugin_share',
      title: 'Share Sheet',
      subtitle: 'Native iOS/Android share sheet with completion status',
      description:
          'Invokes UIActivityViewController on iOS and Intent.ACTION_SEND on '
          'Android to share text, links, or picked media files.',
      category: LearnCategory.plugins,
      packageName: 'dartnative_share',
      icon: CupertinoIcons.square_arrow_up,
      builder: (String themeMode) => const SharePluginExample(),
    ),
    LearnExampleEntry(
      id: 'plugin_webview',
      title: 'WebView',
      subtitle: 'Embedded WKWebView / Android WebView with progress',
      description:
          'Embeds a native in-app browser surface using WebViewController and '
          'WebViewWidget with JavaScript and navigation progress callbacks.',
      category: LearnCategory.plugins,
      packageName: 'dartnative_webview',
      icon: CupertinoIcons.globe,
      builder: (String themeMode) => const WebViewPluginExample(),
    ),
    LearnExampleEntry(
      id: 'plugin_connectivity',
      title: 'Connectivity',
      subtitle: 'Live internet reachability & transport type',
      description:
          'Monitors active network transport (Wi-Fi, cellular, none) and '
          'verified internet reachability in real time.',
      category: LearnCategory.plugins,
      packageName: 'dartnative_connectivity',
      icon: CupertinoIcons.wifi,
      builder: (String themeMode) => const ConnectivityPluginExample(),
    ),
    LearnExampleEntry(
      id: 'plugin_local_auth',
      title: 'Biometric Auth',
      subtitle: 'Face ID, Touch ID, fingerprint & device passcode',
      description:
          'Checks enrolled biometric hardware and authenticates the user '
          'through the native OS biometric or passcode prompt.',
      category: LearnCategory.plugins,
      packageName: 'local_auth_kit',
      icon: CupertinoIcons.lock_shield,
      builder: (String themeMode) => const LocalAuthPluginExample(),
    ),
    LearnExampleEntry(
      id: 'plugin_url_launcher',
      title: 'URL Launcher',
      subtitle: 'Open external web links, mailto & phone schemes',
      description:
          'Validates and opens deep links, web URLs, email, or phone schemes '
          'in the target system application.',
      category: LearnCategory.plugins,
      packageName: 'dartnative_url_launcher',
      icon: CupertinoIcons.arrow_up_right_square,
      builder: (String themeMode) => const UrlLauncherPluginExample(),
    ),
    LearnExampleEntry(
      id: 'plugin_quick_actions',
      title: 'Quick Actions',
      subtitle: 'Dynamic home-screen app icon shortcuts',
      description:
          'Installs long-press home-screen icon shortcuts on iOS and Android '
          'and handles shortcut launch callbacks.',
      category: LearnCategory.plugins,
      packageName: 'quick_actions_kit',
      icon: CupertinoIcons.bolt_horizontal_circle,
      builder: (String themeMode) => const QuickActionsPluginExample(),
    ),
    LearnExampleEntry(
      id: 'plugin_shared_preferences',
      title: 'Shared Preferences',
      subtitle: 'Persistent key-value storage on device',
      description:
          'Reads and writes persistent key-value primitives backed by '
          'NSUserDefaults on iOS and SharedPreferences on Android.',
      category: LearnCategory.plugins,
      packageName: 'dartnative_shared_preferences',
      icon: CupertinoIcons.tray_full,
      builder: (String themeMode) => const SharedPrefsPluginExample(),
    ),
  ];
}

// ─────────────────────────────────────────────────────────────────────────────
// 1. Camera (dartnative_camera)
// ─────────────────────────────────────────────────────────────────────────────

class CameraPluginExample extends StatefulWidget {
  const CameraPluginExample({super.key});

  @override
  State<CameraPluginExample> createState() => _CameraPluginExampleState();
}

class _CameraPluginExampleState extends State<CameraPluginExample> {
  static const List<FlashMode> _flashModes = [
    FlashMode.off,
    FlashMode.auto,
    FlashMode.always,
  ];
  static const List<String> _flashNames = ['off', 'auto', 'always'];
  static const List<ResolutionPreset> _presets = [
    ResolutionPreset.medium,
    ResolutionPreset.high,
  ];
  static const List<String> _presetNames = ['medium', 'high'];

  CameraController? _controller;
  int _lensIndex = 0; // 0 = first (back), 1 = second (front)
  int _flashIndex = 0;
  int _presetIndex = 0;
  bool _busy = false;
  String _status = 'Tap "Open Camera" to start the live hardware preview';

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  String get _code {
    final preset = _presetNames[_presetIndex];
    final flash = _flashNames[_flashIndex];
    final camSelect = _lensIndex == 0 ? 'cameras.first' : 'cameras.last';

    return '''
// 1. Open device camera with selected resolution & flash
final cameras = await DartNativeCamera.availableCameras();
final controller = CameraController($camSelect, ResolutionPreset.$preset);
await controller.initialize();
controller.setFlashMode(FlashMode.$flash);

// 2. Render live feed inside an explicit height box
SizedBox(
  height: 220,
  child: CameraPreview(controller: controller),
);

// 3. Capture photo to local JPEG path
final path = await controller.takePicture();''';
  }

  Future<void> _openCamera() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final cameras = await DartNativeCamera.availableCameras();
      if (!mounted) return;
      if (cameras.isEmpty) {
        setState(() => _status = 'No cameras reported on this device.');
        return;
      }
      final target = _lensIndex == 1 && cameras.length > 1
          ? cameras[1]
          : cameras.first;
      final next = CameraController(target, _presets[_presetIndex]);
      await next.initialize();
      if (!mounted) {
        next.dispose();
        return;
      }
      next.setFlashMode(_flashModes[_flashIndex]);
      final prev = _controller;
      setState(() {
        _controller = next;
        _status = 'Camera streaming (${_presetNames[_presetIndex]})';
      });
      prev?.dispose();
    } catch (e) {
      if (mounted) {
        setState(() => _status = 'Camera error: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _takePhoto() async {
    final controller = _controller;
    if (controller == null || _busy) return;
    setState(() => _busy = true);
    try {
      final path = await controller.takePicture();
      if (!mounted) return;
      setState(() => _status = 'Captured JPEG: $path');
    } catch (e) {
      if (mounted) setState(() => _status = 'Capture error: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _closeCamera() {
    final prev = _controller;
    setState(() {
      _controller = null;
      _status = 'Camera closed';
    });
    prev?.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_controller != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    height: 220,
                    child: CameraPreview(controller: _controller!),
                  ),
                )
              else
                Container(
                  height: 120,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: theme.muted,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.border, width: 1),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        CupertinoIcons.camera,
                        size: 28,
                        color: theme.mutedForeground,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Camera preview idle',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: theme.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Button(
                      title: _controller == null ? 'Open Camera' : 'Take Photo',
                      variant: ButtonVariant.filled,
                      onPressed:
                          _controller == null ? _openCamera : _takePhoto,
                    ),
                  ),
                  if (_controller != null) ...[
                    const SizedBox(width: 8),
                    Button(
                      title: 'Close',
                      variant: ButtonVariant.tinted,
                      onPressed: _closeCamera,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              LearnStatusBox(
                text: _status,
                icon: CupertinoIcons.camera,
              ),
            ],
          ),
          controls: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: LearnControlGroup(
                      label: 'Camera Lens',
                      child: LearnChipSelector(
                        labels: const ['Back', 'Front'],
                        selectedIndex: _lensIndex,
                        onSelected: (int i) {
                          setState(() => _lensIndex = i);
                          if (_controller != null) _openCamera();
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LearnControlGroup(
                      label: 'Resolution',
                      child: LearnChipSelector(
                        labels: _presetNames,
                        selectedIndex: _presetIndex,
                        onSelected: (int i) {
                          setState(() => _presetIndex = i);
                          if (_controller != null) _openCamera();
                        },
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              LearnControlGroup(
                label: 'Flash Mode',
                child: LearnChipSelector(
                  labels: _flashNames,
                  selectedIndex: _flashIndex,
                  onSelected: (int i) {
                    setState(() => _flashIndex = i);
                    _controller?.setFlashMode(_flashModes[i]);
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 2. Media Picker (dartnative_media_picker)
// ─────────────────────────────────────────────────────────────────────────────

class MediaPickerPluginExample extends StatefulWidget {
  const MediaPickerPluginExample({super.key});

  @override
  State<MediaPickerPluginExample> createState() =>
      _MediaPickerPluginExampleState();
}

class _MediaPickerPluginExampleState extends State<MediaPickerPluginExample> {
  static const List<MediaPickerType> _types = [
    MediaPickerType.images,
    MediaPickerType.videos,
    MediaPickerType.imagesAndVideos,
  ];
  static const List<String> _typeLabels = ['Images', 'Videos', 'Both'];
  static const List<String> _typeEnumNames = [
    'images',
    'videos',
    'imagesAndVideos',
  ];
  static const List<int> _limits = [1, 3, 5];

  int _typeIndex = 2;
  int _limitIndex = 1;
  String _status = 'No media picked yet';

  String get _code {
    final typeName = _typeEnumNames[_typeIndex];
    final maxSel = _limits[_limitIndex];

    return '''
// Open native system photo/video picker
final files = await showMediaPicker(
  type: MediaPickerType.$typeName, // filter media kind
  maxSelection: $maxSel, // max items user can pick
);

// Inspect picked MediaFile entries (type, name, path)
for (final file in files) {
  print('\${file.type}: \${file.name} -> \${file.path}');
}''';
  }

  Future<void> _pickMedia() async {
    try {
      final files = await showMediaPicker(
        type: _types[_typeIndex],
        maxSelection: _limits[_limitIndex],
      );
      if (!mounted) return;
      setState(() {
        _status = files.isEmpty
            ? 'Selection cancelled'
            : 'Picked ${files.length} item(s):\n'
                '${files.map((f) => '• ${f.type}: ${f.name}').join('\n')}';
      });
    } catch (e) {
      if (mounted) setState(() => _status = 'Media picker error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Button(
                title: 'Open Media Picker',
                variant: ButtonVariant.filled,
                onPressed: _pickMedia,
              ),
              const SizedBox(height: 10),
              LearnStatusBox(
                text: _status,
                icon: CupertinoIcons.photo_on_rectangle,
              ),
            ],
          ),
          controls: Row(
            children: [
              Expanded(
                child: LearnControlGroup(
                  label: 'Media Type',
                  child: LearnChipSelector(
                    labels: _typeLabels,
                    selectedIndex: _typeIndex,
                    onSelected: (int i) => setState(() => _typeIndex = i),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              LearnControlGroup(
                label: 'Max Selection',
                child: LearnChipSelector(
                  labels: const ['1', '3', '5'],
                  selectedIndex: _limitIndex,
                  onSelected: (int i) => setState(() => _limitIndex = i),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 3. Push & Local Notifications (dartnative_notifications)
// ─────────────────────────────────────────────────────────────────────────────

class NotificationsPluginExample extends StatefulWidget {
  const NotificationsPluginExample({super.key});

  @override
  State<NotificationsPluginExample> createState() =>
      _NotificationsPluginExampleState();
}

class _NotificationsPluginExampleState
    extends State<NotificationsPluginExample> {
  late final TextEditingController _titleController = TextEditingController(
    text: 'New Deployment',
  );
  late final TextEditingController _bodyController = TextEditingController(
    text: 'Your DartNative Go preview is ready to test!',
  );
  StreamSubscription<String>? _tapSub;
  String _status = 'Request permission, then send a notification';

  @override
  void initState() {
    super.initState();
    try {
      _tapSub = DartNativeNotifications.onTap.listen((payload) {
        if (mounted) {
          setState(() => _status = 'Tapped notification payload: $payload');
        }
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _tapSub?.cancel();
    _titleController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  String get _code {
    final title = escapeDartSingleQuoted(
      _titleController.text.isEmpty ? 'Notification' : _titleController.text,
    );
    final body = escapeDartSingleQuoted(_bodyController.text);

    return '''
// 1. Request OS notification permission & listen for taps
final granted = await DartNativeNotifications.requestPermission();
DartNativeNotifications.onTap.listen((payload) => print(payload));

// 2. Dispatch notification with custom payload
if (granted) {
  DartNativeNotifications.show(
    id: 'preview-1',
    title: '$title',
    body: '$body',
    payload: '{"screen":"learn"}',
  );
}''';
  }

  Future<void> _requestPermission() async {
    try {
      final granted = await DartNativeNotifications.requestPermission();
      if (!mounted) return;
      setState(() {
        _status = granted
            ? 'Notification permission granted ✓'
            : 'Notification permission denied';
      });
    } catch (e) {
      if (mounted) setState(() => _status = 'Permission check failed: $e');
    }
  }

  void _sendNotification() {
    final title = _titleController.text.isEmpty
        ? 'Notification'
        : _titleController.text;
    try {
      DartNativeNotifications.show(
        id: 'learn-demo-1',
        title: title,
        body: _bodyController.text,
        payload: '{"source":"dngo_learn"}',
      );
      setState(() {
        _status = 'Sent "$title" — background the app or check notification tray';
      });
    } catch (e) {
      setState(() => _status = 'Send failed: $e');
    }
  }

  void _cancelAll() {
    try {
      DartNativeNotifications.cancelAll();
      setState(() => _status = 'Cleared all delivered notifications');
    } catch (e) {
      setState(() => _status = 'Cancel failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Button(
                      title: '1. Permit',
                      variant: ButtonVariant.tinted,
                      onPressed: _requestPermission,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Button(
                      title: '2. Send Alert',
                      variant: ButtonVariant.filled,
                      onPressed: _sendNotification,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Button(
                title: 'Cancel All Notifications',
                variant: ButtonVariant.plain,
                onPressed: _cancelAll,
              ),
              const SizedBox(height: 6),
              LearnStatusBox(
                text: _status,
                icon: CupertinoIcons.bell,
              ),
            ],
          ),
          controls: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LearnTextInput(
                label: 'Notification Title',
                controller: _titleController,
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              LearnTextInput(
                label: 'Notification Body',
                controller: _bodyController,
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 4. Share Sheet (dartnative_share)
// ─────────────────────────────────────────────────────────────────────────────

class SharePluginExample extends StatefulWidget {
  const SharePluginExample({super.key});

  @override
  State<SharePluginExample> createState() => _SharePluginExampleState();
}

class _SharePluginExampleState extends State<SharePluginExample> {
  late final TextEditingController _textController = TextEditingController(
    text: 'Try DartNative Go for instant native previews! https://dartnative.com',
  );
  String _status = 'Edit share text below and open the native share sheet';

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  String get _code {
    final text = escapeDartSingleQuoted(
      _textController.text.isEmpty ? 'Hello!' : _textController.text,
    );

    return '''
// Present native share sheet and await completion status
final result = await Share.shareWithResult(
  '$text',
);

print('Share finished: \${result.status}');''';
  }

  Future<void> _shareText() async {
    final text = _textController.text.isEmpty ? 'Hello!' : _textController.text;
    try {
      final result = await Share.shareWithResult(text);
      if (!mounted) return;
      setState(() => _status = 'Share result: ${result.status}');
    } catch (e) {
      if (mounted) setState(() => _status = 'Share error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Button(
                title: 'Open Share Sheet',
                variant: ButtonVariant.filled,
                onPressed: _shareText,
              ),
              const SizedBox(height: 10),
              LearnStatusBox(
                text: _status,
                icon: CupertinoIcons.square_arrow_up,
              ),
            ],
          ),
          controls: LearnTextInput(
            label: 'Share Message / Link',
            controller: _textController,
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 5. WebView (dartnative_webview)
// ─────────────────────────────────────────────────────────────────────────────

class WebViewPluginExample extends StatefulWidget {
  const WebViewPluginExample({super.key});

  @override
  State<WebViewPluginExample> createState() => _WebViewPluginExampleState();
}

class _WebViewPluginExampleState extends State<WebViewPluginExample> {
  static const List<String> _presets = [
    'https://dart.dev',
    'https://example.com',
  ];

  WebViewController? _controller;
  int _presetIndex = 0;
  int _progress = 0;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  String get _code {
    final url = _presets[_presetIndex];
    return '''
// Configure native WebViewController and load a URL
final controller = WebViewController()
  ..setJavaScriptMode(JavaScriptMode.unrestricted)
  ..loadRequest(Uri.parse('$url'));

// Mount inside a bounded height container or Expanded
SizedBox(
  height: 220,
  child: WebViewWidget(controller: controller),
);''';
  }

  void _loadPreset(int index) {
    setState(() {
      _presetIndex = index;
      _progress = 0;
    });
    final existing = _controller;
    if (existing != null) {
      existing.loadRequest(Uri.parse(_presets[index]));
      return;
    }
    try {
      final c = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setNavigationDelegate(
          NavigationDelegate(
            onProgress: (p) {
              if (mounted) setState(() => _progress = p);
            },
          ),
        )
        ..loadRequest(Uri.parse(_presets[index]));
      setState(() => _controller = c);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_controller != null) ...[
                if (_progress < 100)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      'Loading ${_presets[_presetIndex]} ($_progress%)…',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: theme.mutedForeground,
                      ),
                    ),
                  ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    height: 220,
                    child: WebViewWidget(controller: _controller!),
                  ),
                ),
              ] else
                Container(
                  height: 120,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: theme.muted,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.border, width: 1),
                  ),
                  child: Text(
                    'Tap "Load WebView" to mount native browser view',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: theme.mutedForeground,
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              Button(
                title: _controller == null ? 'Load WebView' : 'Reload Page',
                variant: ButtonVariant.filled,
                onPressed: () => _loadPreset(_presetIndex),
              ),
            ],
          ),
          controls: LearnControlGroup(
            label: 'Target URL',
            child: LearnChipSelector(
              labels: _presets,
              selectedIndex: _presetIndex,
              onSelected: (int i) {
                if (_controller != null) {
                  _loadPreset(i);
                } else {
                  setState(() => _presetIndex = i);
                }
              },
            ),
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 6. Connectivity (dartnative_connectivity)
// ─────────────────────────────────────────────────────────────────────────────

class ConnectivityPluginExample extends StatefulWidget {
  const ConnectivityPluginExample({super.key});

  @override
  State<ConnectivityPluginExample> createState() =>
      _ConnectivityPluginExampleState();
}

class _ConnectivityPluginExampleState extends State<ConnectivityPluginExample> {
  StreamSubscription<bool>? _internetSub;
  StreamSubscription<ConnectivityType>? _typeSub;
  String _status = 'Tap "Check Network" to query transport & internet status';

  @override
  void initState() {
    super.initState();
    try {
      _internetSub = InternetConnection().onInternetChanged.listen((online) {
        if (mounted) {
          setState(() {
            _status = 'Live change → ${online ? "Online ✓" : "Offline"}';
          });
        }
      });
      _typeSub = Connectivity().onConnectivityTypeChanged.listen((type) {
        if (mounted) {
          setState(() => _status = 'Transport changed → ${type.name}');
        }
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _internetSub?.cancel();
    _typeSub?.cancel();
    super.dispose();
  }

  String get _code => '''
// One-shot transport & reachability checks
final type = await Connectivity().checkConnectivityType();
final online = await InternetConnection().hasInternet;

// Reactive stream for live Wi-Fi / cellular / offline changes
InternetConnection().onInternetChanged.listen((isOnline) {
  print('Online: \$isOnline (transport: \${type.name})');
});''';

  Future<void> _checkNow() async {
    try {
      final type = await Connectivity().checkConnectivityType();
      final online = await InternetConnection().hasInternet;
      if (!mounted) return;
      setState(() {
        _status =
            'Transport: ${type.name} • Internet: ${online ? "Online ✓" : "Offline"}';
      });
    } catch (e) {
      if (mounted) setState(() => _status = 'Connectivity check error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Button(
                title: 'Check Network Now',
                variant: ButtonVariant.filled,
                onPressed: _checkNow,
              ),
              const SizedBox(height: 10),
              LearnStatusBox(
                text: _status,
                icon: CupertinoIcons.wifi,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 7. Biometric Auth (local_auth_kit)
// ─────────────────────────────────────────────────────────────────────────────

class LocalAuthPluginExample extends StatefulWidget {
  const LocalAuthPluginExample({super.key});

  @override
  State<LocalAuthPluginExample> createState() => _LocalAuthPluginExampleState();
}

class _LocalAuthPluginExampleState extends State<LocalAuthPluginExample> {
  final LocalAuthentication _auth = LocalAuthentication();
  late final TextEditingController _reasonController = TextEditingController(
    text: 'Verify your identity to unlock workspace secrets',
  );
  String _status = 'Tap Check Hardware or Authenticate';

  @override
  void dispose() {
    _reasonController.dispose();
    super.dispose();
  }

  String get _code {
    final reason = escapeDartSingleQuoted(
      _reasonController.text.isEmpty
          ? 'Authenticate to continue'
          : _reasonController.text,
    );

    return '''
// Check enrolled biometrics and trigger OS prompt
final auth = LocalAuthentication();
final canCheck = await auth.canCheckBiometrics;

if (canCheck) {
  final didPass = await auth.authenticate(
    localizedReason: '$reason',
  );
}''';
  }

  Future<void> _checkHardware() async {
    try {
      final supported = await _auth.isDeviceSupported();
      final canCheck = await _auth.canCheckBiometrics;
      final types = await _auth.getAvailableBiometrics();
      if (!mounted) return;
      setState(() {
        _status =
            'Supported: $supported • Enrolled: $canCheck '
            '(${types.map((e) => e.name).join(", ")})';
      });
    } catch (e) {
      if (mounted) setState(() => _status = 'Biometric check failed: $e');
    }
  }

  Future<void> _authenticate() async {
    final reason = _reasonController.text.isEmpty
        ? 'Authenticate to continue'
        : _reasonController.text;
    try {
      final ok = await _auth.authenticate(localizedReason: reason);
      if (!mounted) return;
      setState(() {
        _status = ok ? 'Authenticated ✓' : 'Authentication cancelled / failed';
      });
    } catch (e) {
      if (mounted) setState(() => _status = 'Auth error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Button(
                      title: 'Check Hardware',
                      variant: ButtonVariant.tinted,
                      onPressed: _checkHardware,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Button(
                      title: 'Authenticate',
                      variant: ButtonVariant.filled,
                      onPressed: _authenticate,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              LearnStatusBox(
                text: _status,
                icon: CupertinoIcons.lock_shield,
              ),
            ],
          ),
          controls: LearnTextInput(
            label: 'Prompt Reason',
            controller: _reasonController,
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 8. URL Launcher (dartnative_url_launcher)
// ─────────────────────────────────────────────────────────────────────────────

class UrlLauncherPluginExample extends StatefulWidget {
  const UrlLauncherPluginExample({super.key});

  @override
  State<UrlLauncherPluginExample> createState() =>
      _UrlLauncherPluginExampleState();
}

class _UrlLauncherPluginExampleState extends State<UrlLauncherPluginExample> {
  static const List<String> _presets = [
    'https://dartnative.com',
    'mailto:hello@dartnative.com',
    'tel:+15550109999',
  ];

  late final TextEditingController _urlController = TextEditingController(
    text: _presets[0],
  );
  int _presetIndex = 0;
  String _status = 'Pick or type a URL scheme, then tap Launch';

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  String get _code {
    final url = escapeDartSingleQuoted(
      _urlController.text.isEmpty ? _presets[0] : _urlController.text,
    );

    return '''
// Verify scheme handler exists, then open externally
const url = '$url';
if (DartNativeUrlLauncher.canLaunch(url)) {
  await DartNativeUrlLauncher.launch(url);
}''';
  }

  Future<void> _launch() async {
    final url =
        _urlController.text.isEmpty ? _presets[0] : _urlController.text.trim();
    try {
      final canOpen = DartNativeUrlLauncher.canLaunch(url);
      if (!canOpen) {
        setState(() => _status = 'No app registered for "$url"');
        return;
      }
      final launched = await DartNativeUrlLauncher.launch(url);
      if (!mounted) return;
      setState(() {
        _status = launched ? 'Launched "$url" ✓' : 'Could not open "$url"';
      });
    } catch (e) {
      if (mounted) setState(() => _status = 'Launch error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Button(
                title: 'Launch URL',
                variant: ButtonVariant.filled,
                onPressed: _launch,
              ),
              const SizedBox(height: 10),
              LearnStatusBox(
                text: _status,
                icon: CupertinoIcons.arrow_up_right_square,
              ),
            ],
          ),
          controls: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LearnControlGroup(
                label: 'Scheme Presets',
                child: LearnChipSelector(
                  labels: const ['https://', 'mailto:', 'tel:'],
                  selectedIndex: _presetIndex,
                  onSelected: (int i) {
                    setState(() {
                      _presetIndex = i;
                      _urlController.text = _presets[i];
                    });
                  },
                ),
              ),
              const SizedBox(height: 10),
              LearnTextInput(
                label: 'URL',
                controller: _urlController,
                onChanged: (_) => setState(() {}),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 9. Quick Actions (quick_actions_kit)
// ─────────────────────────────────────────────────────────────────────────────

class QuickActionsPluginExample extends StatefulWidget {
  const QuickActionsPluginExample({super.key});

  @override
  State<QuickActionsPluginExample> createState() =>
      _QuickActionsPluginExampleState();
}

class _QuickActionsPluginExampleState extends State<QuickActionsPluginExample> {
  final QuickActions _quickActions = QuickActions();
  late final TextEditingController _titleController = TextEditingController(
    text: 'Scan QR Server',
  );
  String _status = 'Install a shortcut, then long-press the app icon';

  @override
  void initState() {
    super.initState();
    _initQuickActions();
  }

  Future<void> _initQuickActions() async {
    try {
      await _quickActions.initialize((type) {
        if (mounted) {
          setState(() => _status = 'Opened from home shortcut: $type');
        }
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    try {
      _quickActions.dispose();
    } catch (_) {}
    _titleController.dispose();
    super.dispose();
  }

  String get _code {
    final title = escapeDartSingleQuoted(
      _titleController.text.isEmpty ? 'Open Scanner' : _titleController.text,
    );

    return '''
// Listen for shortcut launches and register home-screen items
final quickActions = QuickActions();
await quickActions.initialize((type) => print('Tapped: \$type'));

await quickActions.setShortcutItems(const [
  ShortcutItem(type: 'open_action', localizedTitle: '$title'),
]);''';
  }

  Future<void> _installShortcut() async {
    final title = _titleController.text.isEmpty
        ? 'Open Scanner'
        : _titleController.text;
    try {
      await _quickActions.setShortcutItems([
        ShortcutItem(
          type: 'learn_quick_action',
          localizedTitle: title,
          localizedSubtitle: 'Created from Learn tab',
        ),
      ]);
      if (!mounted) return;
      setState(() => _status = 'Installed "$title" — long-press app icon');
    } catch (e) {
      if (mounted) setState(() => _status = 'Shortcut error: $e');
    }
  }

  Future<void> _clearShortcuts() async {
    try {
      await _quickActions.clearShortcutItems();
      if (!mounted) return;
      setState(() => _status = 'Cleared all dynamic home-screen shortcuts');
    } catch (e) {
      if (mounted) setState(() => _status = 'Clear error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Button(
                      title: 'Set Shortcut',
                      variant: ButtonVariant.filled,
                      onPressed: _installShortcut,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Button(
                      title: 'Clear',
                      variant: ButtonVariant.tinted,
                      onPressed: _clearShortcuts,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              LearnStatusBox(
                text: _status,
                icon: CupertinoIcons.bolt_horizontal_circle,
              ),
            ],
          ),
          controls: LearnTextInput(
            label: 'Shortcut Title',
            controller: _titleController,
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 10. Shared Preferences (dartnative_shared_preferences)
// ─────────────────────────────────────────────────────────────────────────────

class SharedPrefsPluginExample extends StatefulWidget {
  const SharedPrefsPluginExample({super.key});

  @override
  State<SharedPrefsPluginExample> createState() =>
      _SharedPrefsPluginExampleState();
}

class _SharedPrefsPluginExampleState extends State<SharedPrefsPluginExample> {
  static const String _prefKey = 'dngo_learn_demo_note';

  late final TextEditingController _valueController = TextEditingController(
    text: 'Saved across app restarts',
  );
  String _status = 'Save a value to persist it on device storage';

  @override
  void dispose() {
    _valueController.dispose();
    super.dispose();
  }

  String get _code {
    final val = escapeDartSingleQuoted(_valueController.text);
    return '''
// Write and read persistent key-value strings
final prefs = await SharedPreferences.getInstance();
await prefs.setString('$_prefKey', '$val');

final saved = prefs.getString('$_prefKey');''';
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, _valueController.text);
      if (!mounted) return;
      setState(() => _status = 'Saved "${_valueController.text}" ✓');
    } catch (e) {
      if (mounted) setState(() => _status = 'Save error: $e');
    }
  }

  Future<void> _read() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final val = prefs.getString(_prefKey);
      if (!mounted) return;
      setState(() {
        _status = val == null
            ? 'No value stored for "$_prefKey"'
            : 'Read stored value: "$val"';
      });
    } catch (e) {
      if (mounted) setState(() => _status = 'Read error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LearnPreviewCard(
          preview: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Button(
                      title: 'Save Value',
                      variant: ButtonVariant.filled,
                      onPressed: _save,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Button(
                      title: 'Read Stored',
                      variant: ButtonVariant.tinted,
                      onPressed: _read,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              LearnStatusBox(
                text: _status,
                icon: CupertinoIcons.tray_full,
              ),
            ],
          ),
          controls: LearnTextInput(
            label: 'Value for "$_prefKey"',
            controller: _valueController,
            onChanged: (_) => setState(() {}),
          ),
        ),
        const SizedBox(height: 18),
        LearnCodeCard(code: _code),
      ],
    );
  }
}
