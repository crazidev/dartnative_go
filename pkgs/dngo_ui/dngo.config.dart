// Display name, icon, and splash for the host-launcher preview.
//
// `dngo build preview` reads this file into manifest.json. The launcher uses
// that name instead of the server hostname.
import 'package:dngo_config/dngo.dart';

DngoConfig get dngoConfig => DngoConfig(
  app: AppConfig(
    name: 'dngo UI',
    bundleId: BundleId(
      ios: 'com.beatcodestudio.dngo.ui',
      android: 'com.beatcodestudio.dngo.ui',
    ),
    version: AppVersion(name: '1.1.0', buildNumber: 1),
    icon: AppIcon(source: 'assets/brand-logo.png'),
    splash: SplashConfig(
      image: 'assets/brand-logo.png',
      backgroundColor: ColorValue('#111113'),
    ),
  ),
);
