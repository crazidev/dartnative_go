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
    version: AppVersion(name: '1.1.0', buildNumber: 14),
    icon: AppIcon(
      source: 'assets/brand-logo.png',
      androidBackground: ColorValue('#FFFFFF'),
      androidMonochrome: 'assets/brand-logo-monochrome.png',
      androidRound: true,
      androidForegroundFormat: IconForegroundFormat.raster,
      androidThemed: AndroidThemedIcon(
        light: 'assets/brand-logo.png',
        dark: 'assets/brand-logo.png',
        background: ColorValue('#FFFFFF'),
        backgroundDark: ColorValue('#090B0C'),
      ),
      iosBackground: ColorValue('#FFFFFF'),
      iosDark: 'assets/brand-logo.png',
      iosBackgroundDark: ColorValue('#090B0C'),
      iosTinted: 'assets/brand-logo-tinted.png',
    ),
    splash: SplashConfig(
      image: 'assets/brand-logo.png',
      backgroundColor: ColorValue('#FFFFFF'),
      backgroundDark: ColorValue('#090B0C'),
    ),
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
            'Let DartNative Go scan QR codes and allow previewed projects and examples to use the camera.',
        'NSMicrophoneUsageDescription':
            'Let DartNative Go previewed projects and examples use the microphone to record audio and video sound.',
        'NSPhotoLibraryUsageDescription':
            'Let DartNative Go previewed projects and examples access your photo library to pick photos and videos.',
        'NSPhotoLibraryAddUsageDescription':
            'Let DartNative Go previewed projects and examples save photos and videos to your photo library.',
        'NSFaceIDUsageDescription':
            'Let DartNative Go previewed projects and examples use Face ID for authentication and unlocking protected data.',
        'NSContactsUsageDescription':
            'Let DartNative Go previewed projects and examples access your contacts.',
        'NSLocationWhenInUseUsageDescription':
            'Let DartNative Go previewed projects and examples use your location while the app is open.',
        'NSLocationAlwaysAndWhenInUseUsageDescription':
            'Let DartNative Go previewed projects and examples use your location, including in the background.',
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
