# Changelog

All notable changes to **DartNative Go** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased]

---

## [prerelease] - 2026-12-16

### Initial Version Features
- **DartNative Go App (iOS & Android, `1.0.0`)** — on-device client runtime and development shell with live hot reload over Wi-Fi / localhost, LAN discovery beacons, QR code connection, persistent asset/font caching, and deep-link loading.
- **DartNative Go Server (`dngo`, `1.0.0`)** — standalone CLI and dev server for macOS, Linux, and Windows (`dngo start`, `dngo doctor`, `dngo prebuild`, `dngo build preview`, `dngo use`, `dngo version`), with VS Code Debug Adapter (`dngo start --dap`) and cross-platform installers (`install.sh`, `install.ps1`).
- **DartNative 1.10.1 Runtime** — AST and source Dart interpreters (`tom_d4rt_ast` / `tom_d4rt`) with `package:dartnative/flutter_compat.dart` compatibility.

### Supported Plugins
See [SUPPORTED_PLUGINS.md](SUPPORTED_PLUGINS.md) for the full platform matrix.

- **DartNative:** `dartnative` (`1.0.0`), `dartnative_android` (`1.0.0`), `dartnative_audio` (`1.0.3`), `dartnative_background` (`1.0.3`), `dartnative_camera` (`1.1.0`), `dartnative_compressor` (`1.0.2`), `dartnative_connectivity` (`1.0.1`), `dartnative_firebase` (`1.0.2`), `dartnative_hive` (`2.0.0`), `dartnative_image_crop` (`1.0.1`), `dartnative_ios` (`1.0.0`), `dartnative_live_activities` (`0.1.2`), `dartnative_lottie` (`1.3.4`), `dartnative_media_picker` (`1.2.0`), `dartnative_notifications` (`1.1.0`), `dartnative_onnxruntime` (`1.6.7`), `dartnative_path_provider` (`1.0.0`), `dartnative_permissions` (`1.0.2`), `dartnative_secure_storage` (`1.0.0`), `dartnative_share` (`1.0.4`), `dartnative_shared_preferences` (`1.1.1`), `dartnative_skia` (`1.0.0`), `dartnative_social_sign_in` (`1.0.3`), `dartnative_splash` (`1.0.3`), `dartnative_sqlite` (`1.0.0`), `dartnative_supertonic_tts` (`1.0.3`), `dartnative_system` (`1.0.1`), `dartnative_url_launcher` (`1.0.1`), `dartnative_video_player` (`1.3.3`), `dartnative_webview` (`1.0.1`).
- **Community:** `app_links_kit` (`0.1.0`), `crypto` (`3.0.8`), `dio` (`5.11.1`), `local_auth_kit` (`0.2.0`), `native_bottomsheet` (`0.1.2`), `quick_actions_kit` (`0.1.0`), `riverpod` (`3.3.2`), `riverpod_kit` (`0.1.0`).
