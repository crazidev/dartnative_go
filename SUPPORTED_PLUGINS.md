# Supported plugins

Plugins compiled into this DartNative Go shell. The version is the one in
this build (`dn_plugins.lock` for DartNative plugins, `pubspec.lock` for
community plugins), resolved against DartNative 1.10.1. `dartnative_skia`
is the version in `ios/Podfile.lock`. A guest constraint must allow that
version.

`dartnative_social_sign_in` signs in with Google on Android and iOS. Sign in
with Apple is iOS only. `dartnative_skia` is the iOS Skia plugin in this
shell. The Android APK does not ship `libdartnative_skia.so`.

## DartNative

| Plugin | Version | Platforms |
| :--- | :--- | :--- |
| dartnative | 1.0.0 | Android, iOS |
| dartnative_android | 1.0.0 | Android |
| dartnative_audio | 1.0.3 | Android, iOS |
| dartnative_background | 1.0.3 | Android, iOS |
| dartnative_camera | 1.1.0 | Android, iOS |
| dartnative_compressor | 1.0.2 | Android, iOS |
| dartnative_connectivity | 1.0.1 | Android, iOS |
| dartnative_firebase | 1.0.2 | Android, iOS |
| dartnative_hive | 2.0.0 | Android, iOS |
| dartnative_image_crop | 1.0.1 | Android, iOS |
| dartnative_ios | 1.0.0 | iOS |
| dartnative_live_activities | 0.1.2 | Android, iOS |
| dartnative_lottie | 1.3.4 | Android, iOS |
| dartnative_media_picker | 1.2.0 | Android, iOS |
| dartnative_notifications | 1.1.0 | Android, iOS |
| dartnative_onnxruntime | 1.6.7 | Android, iOS |
| dartnative_path_provider | 1.0.0 | Android, iOS |
| dartnative_permissions | 1.0.2 | Android, iOS |
| dartnative_secure_storage | 1.0.0 | Android, iOS |
| dartnative_share | 1.0.4 | Android, iOS |
| dartnative_shared_preferences | 1.1.1 | Android, iOS |
| dartnative_skia | 1.0.0 | iOS |
| dartnative_social_sign_in | 1.0.3 | Android, iOS |
| dartnative_splash | 1.0.3 | Android, iOS |
| dartnative_sqlite | 1.0.0 | Android, iOS |
| dartnative_supertonic_tts | 1.0.3 | Android, iOS |
| dartnative_system | 1.0.1 | Android, iOS |
| dartnative_url_launcher | 1.0.1 | Android, iOS |
| dartnative_video_player | 1.3.3 | Android, iOS |
| dartnative_webview | 1.0.1 | Android, iOS |

## Community

Community plugins, plus the pub.dev packages bridged into the shell (`crypto`,
`dio`, `riverpod`).

| Plugin | Version | Platforms |
| :--- | :--- | :--- |
| app_links_kit | 0.1.0 | Android, iOS |
| crypto | 3.0.8 | Android, iOS |
| dio | 5.11.1 | Android, iOS |
| local_auth_kit | 0.2.0 | Android, iOS |
| native_bottomsheet | 0.1.2 | Android, iOS |
| quick_actions_kit | 0.1.0 | Android, iOS |
| riverpod | 3.3.2 | Android, iOS |
| riverpod_kit | 0.1.0 | Android, iOS |
