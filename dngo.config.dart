// DartNative Go host shell — native project configuration.
//
// `dngo prebuild` reads this file and syncs android/ and ios/ from it:
// identity, versions, iOS usage strings and Android permissions. Entries it
// does not manage (the app group, the dev-server local-network string, the
// deep-link intent filter) are left untouched.
//
// This shell runs guest apps, so it declares every capability those guests can
// reach instead of only the ones its own Dart code calls.
import 'package:dngo_config/dngo.dart';

DngoConfig get dngoConfig => DngoConfig(
  app: AppConfig(
    name: 'DartNative Go',
    bundleId: BundleId(
      ios: 'com.beatcodestudio.dartnativego',
      android: 'com.beatcodestudio.dngo',
    ),
    version: AppVersion(name: '0.1.0', buildNumber: 1),
  ),
  platforms: PlatformsConfig(
    ios: IosConfig(
      minimumDeploymentTarget: IosVersion(16, 1),
      supportedOrientations: IosOrientation.defaults,
      appGroup: 'group.beatcode.studio.dartnative',
      // Probed with canOpenURL(_:) by the launcher and url_launcher.
      querySchemes: {'dngo', 'dartnativego'},
      // Handled by the app: `dartnativego://open?url=host:port`.
      urlSchemes: {'dartnativego', 'dngo'},
      supportsLiveActivities: true,
      // iOS keeps one purpose string per permission for the whole app, so
      // this is the single place that explains every capability a guest app
      // can use. No plugin entry is needed: the plugins compiled into this
      // shell ship no `build_config.dart`, and these strings cover them all.
      permissions: {
        'NSCameraUsageDescription':
            'Scan a QR code or take a photo to use in an app.',
        'NSMicrophoneUsageDescription':
            'Record audio, including video sound, in apps that use the microphone.',
        'NSPhotoLibraryUsageDescription':
            'Pick photos and videos to use in an app.',
        'NSPhotoLibraryAddUsageDescription':
            'Save photos and videos you create in an app.',
        'NSFaceIDUsageDescription':
            'Unlock saved passwords and confirm it is you.',
        'NSContactsUsageDescription': 'Let apps you open read your contacts.',
        'NSLocationWhenInUseUsageDescription':
            'Let apps you open use your location while you are using them.',
        'NSLocationAlwaysAndWhenInUseUsageDescription':
            'Let apps you open use your location, including in the background.',
      },
    ),
    android: AndroidConfig(
      minSdk: 26,
      // The union of what the supported plugins and dartnative_permissions
      // can request. A permission a guest never uses is inert until it asks.
      permissions: {
        AndroidPermission.internet,
        AndroidPermission.accessNetworkState,
        AndroidPermission.accessWifiState,
        AndroidPermission.changeWifiState,
        AndroidPermission.camera,
        AndroidPermission.recordAudio,
        AndroidPermission.readMediaImages,
        AndroidPermission.readMediaVideo,
        AndroidPermission.readExternalStorage,
        AndroidPermission.writeExternalStorage,
        AndroidPermission.postNotifications,
        AndroidPermission.postPromotedNotifications,
        AndroidPermission.vibrate,
        AndroidPermission.wakeLock,
        AndroidPermission.foregroundService,
        AndroidPermission.useBiometric,
        AndroidPermission.accessCoarseLocation,
        AndroidPermission.accessFineLocation,
        AndroidPermission.accessBackgroundLocation,
        AndroidPermission.readContacts,
        AndroidPermission.requestIgnoreBatteryOptimizations,
      },
    ),
  ),
);
