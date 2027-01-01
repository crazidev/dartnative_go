# Changelog

All notable changes to **DartNative Go** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

---

## [Unreleased]

## [1.0-beta2] - 2026-12-31

### Changed
- Upgraded DartNative SDK from `1.10.1` to `1.17.0` with updated native bridges ([#47](https://github.com/crazidev/dartnative_go/pull/47))
- Updated 15 plugins ([#43](https://github.com/crazidev/dartnative_go/pull/43), [#45](https://github.com/crazidev/dartnative_go/pull/45), [#47](https://github.com/crazidev/dartnative_go/pull/47)):
  `dartnative_audio` (`1.0.3` → `1.1.1`), `dartnative_background` (`1.0.3` → `1.0.4`), `dartnative_compressor` (`1.0.2` → `1.1.0`), `dartnative_firebase` (`1.0.2` → `1.1.0`), `dartnative_hive` (`2.0.0` → `2.0.1`), `dartnative_lottie` (`1.3.4` → `1.3.5`), `dartnative_notifications` (`1.1.0` → `1.2.0`), `dartnative_path_provider` (`1.0.0` → `1.1.0`), `dartnative_secure_storage` (`1.0.0` → `1.1.0`), `dartnative_social_sign_in` (`1.0.3` → `1.1.1`), `dartnative_splash` (`1.0.3` → `1.0.4`), `dartnative_sqlite` (`1.0.0` → `1.2.0`), `dartnative_supertonic_tts` (`1.0.3` → `1.0.4`), `dartnative_video_player` (`1.3.3` → `1.4.1`), `native_bottomsheet` (`0.1.2` → `0.1.3`)
- Passes 92.3% of the Dart full test suite (3,608 / 3,908 tests) ([#48](https://github.com/crazidev/dartnative_go/pull/48), [#50](https://github.com/crazidev/dartnative_go/pull/50), [#52](https://github.com/crazidev/dartnative_go/pull/52))
- Refreshed host UI and Settings with native bottom-sheet pickers ([#47](https://github.com/crazidev/dartnative_go/pull/47), [#51](https://github.com/crazidev/dartnative_go/pull/51))

### Added
- C++ VM and x64/ARM64 JIT: ~3.9x faster than v1.0-beta on iOS (~71% of native Dart AOT speed on iPhone 13 Pro without JIT) and ~11.6x faster on desktop with JIT (0.9x of Dart AOT / 0.7x of Dart JIT) ([#53](https://github.com/crazidev/dartnative_go/pull/53))
- Interactive Learn tab with widget and plugin lessons ([#51](https://github.com/crazidev/dartnative_go/pull/51))
- New brand logo, light/dark/monochrome app icons, and adaptive splash screens ([#49](https://github.com/crazidev/dartnative_go/pull/49))
- Published `dngo` CLI to dartpub.dev (`dart install dngo -g`, `dngo:*` entrypoints, `dngo update`) ([#42](https://github.com/crazidev/dartnative_go/pull/42))
- Firebase push notifications (`dgo_*` tokens) and Crashlytics error telemetry ([#47](https://github.com/crazidev/dartnative_go/pull/47))
- Shake to Show DevTools, floating DevTools pill toggle, and proxy/tunnel & public `--host` dev-server support ([#22](https://github.com/crazidev/dartnative_go/pull/22))

### Fixed
- iOS 26 push sheet styling, `EdgeInsets.only` compatibility, `SystemChrome` bridge export, and server annotation root lookup ([#47](https://github.com/crazidev/dartnative_go/pull/47))

## [1.1.0] - 2026-12-27

### Added
- **Go SDK 1.1 (`1.1.0`) release bump**: bumped package/app versions across the
  workspace (`pubspec.yaml`, `dngo.config.dart`, `pkgs/dngo_*`, `example/`,
  `playground/`) and rebuilt static preview bundles (`dngo_ui`, `example`,
  `playground`).
- **Firebase push notifications (`dgo_*` Go push tokens)**:
  - Devices request notification permission, retrieve an FCM token, and register
    under a locally persisted 256-bit bearer token (`dgo_<43 chars>`) in
    Firestore `push_devices/<goPushToken>` (`lib/src/push/push_device_registration.dart`),
    bridged to the UI through `dngo_api`.
  - Offline-resilient registration with local persistence, sync-status
    reporting, and automatic self-healing resync on app open.
  - Firebase Cloud Functions (`functions/src/index.ts`) implementing both the
    in-app `push_commands` Firestore trigger (`onPushCommandCreated`) and the
    external HTTP endpoint (`POST /sendPushApi`), paired with strict
    [`firestore.rules`](firestore.rules) that keep raw FCM tokens server-only.
  - Dedicated **Settings → Push Notifications** page and native bottom sheet
    (`pkgs/dngo_ui/lib/src/launcher/push_notification_page.dart`).
- **Unified telemetry & categorized crash reporting**:
  - Added `TelemetryService` (`telling_kit`) and `ErrorClassifier`
    (`lib/src/telemetry/`) to track analytics, screen views, funnels, and
    categorized errors (`interpreter.*` vs `host.network`, `host.firebase`,
    `host.app`).
  - Added `CrashlyticsReporter` (`lib/src/runner/crashlytics_reporter.dart`)
    to mirror classified interpreter and shell errors to Firebase Crashlytics
    and upload dSYMs from release builds.
- **iOS CodePush & Codemagic release pipelines**:
  - Added [`codemagic.yaml`](codemagic.yaml) (`ios-appstore`, `ios-adhoc`, and
    `ios-patch` workflows using `dn release ios` / `dn patch ios`) and
    [`.github/workflows/ios-codepush-patch.yml`](.github/workflows/ios-codepush-patch.yml),
    plus [`dn_code_push.yaml`](dn_code_push.yaml) release metadata.
  - Added iOS IPA re-signing workflow support for TestFlight and Ad Hoc builds.
- **Brand logo, adaptive icons, adaptive splash screens & `GoLogo` widget**:
  - Bundled `assets/brand-logo.png`, `assets/brand-logo-monochrome.png`, and
    `assets/brand-logo-tinted.png` in `pubspec.yaml` and `pkgs/dngo_ui/pubspec.yaml`.
  - Generated Light, Dark, and Monochrome/Tinted app icons and Light/Dark
    adaptive splash screens for iOS and Android, configured in `dngo.config.dart`.
  - Added the mark-only `GoLogo` widget (`GoLogoVariant` + `GoLogo.path()`) in
    `pkgs/dngo_ui` (re-exported via `package:dngo/go_logo.dart`).
- **Play Store privacy policy.** [`docs/privacy-policy.md`](docs/privacy-policy.md)
  is the public policy URL for the DartNative Go Android listing.
- **Cloudflare tunnel / proxy support for absolute URLs**:
  - `/manifest.json`, `/icon-fonts.json`, agent status, and screenshot URLs are
    now built from the request's `Host` (plus `X-Forwarded-Host` /
    `X-Forwarded-Proto`), so icons, splash, fonts, AST, and screenshots work
    through a `cloudflared` quick tunnel or any reverse proxy instead of
    pointing at the bound `127.0.0.1`.
- **Public/NAT `--host` support**:
  - `--host` may be a public IP that is not assigned to a local interface (a
    cloud VM behind NAT). The server binds `0.0.0.0` and advertises the given
    address instead of failing to bind.
- **Remote agent control for the dev server**:
  - New `/agent/working` and `/agent/done` endpoints mark an AI task as in
    progress. File-change reloads are deferred until the task finishes, then a
    single AST rebuild + reload flushes the batch. `/agent/cancel` clears the
    task without reloading.
  - Connected apps show a snackbar-style **“Agent is working: <task>”** banner
    (with a brief “finished · reloaded” state) over every route.
  - New `/reload` and `/restart` POST endpoints, plus `/agent/status`, so a
    remote agent can drive the app over a LAN IP or Cloudflare tunnel.
  - New `/agent/screenshot` endpoint (also `/screenshot`) captures the attached
    simulator/emulator through `dn screenshot`, saves the PNG under
    `<project>/screenshots/`, and serves it back at `/screenshots/<name>.png`.
  - New `/agent/notify` endpoint (also `/notify`) pushes a notification to every
    connected app over the same live socket. Apps deliver it as a native local
    notification through `dartnative_notifications` (`DartNativeNotifications.show`),
    including while backgrounded; DevTools → Remote notifications controls it.
  - DevTools gained a **Floating devtool** switch that hides the pill per
    project (long-press the project in the launcher to turn it back on), plus
    **Agent banner** and **Remote notifications** switches, and
    the launcher's **Settings → Background** section can keep the shell alive
    with silent audio (mixes with other apps' audio) or background location so a
    remote agent can still reach it. iOS gains the `audio`/`location` background
    modes plus Runner keep-alive hooks.

### Changed
- **DartNative SDK upgraded to `1.17.0`**:
  - Bumped `DN_RELEASE` across CI workflows, updated `dn_plugins.lock`,
    `playground/dn_plugins.lock`, and `kDartNativeVersion`, and regenerated AST
    bridges and static preview bundles.
- **Root package renamed from `dartnative_go` to `dngo`** for DartNative
  CodePush compatibility (`package:dngo/host_api.dart`, `package:dngo/go_logo.dart`,
  `package:dngo/server.dart`).
- **iOS bundle ID & capabilities**:
  - Updated iOS bundle identifier to `com.beatcodestudio.dartnativego` (Android
    stays `com.beatcodestudio.dngo`), enabled Push Notifications, Sign in with
    Apple, Associated Domains, and App Group entitlements, and declared all
    iPad orientations for multitasking.
- **Settings UI redesign**:
  - Introduced `HostSelectField` (native bottom-sheet picker), unified General
    settings layout, and renamed *Keep awaken* to **Keep Awake**.
- **Android CI builds a Play App Bundle first.** The universal APK is packaged
  from that AAB with bundletool. Manual Android runs and `v*` releases can
  upload the signed AAB to a chosen Play track (`internal`, `alpha`, `beta`,
  or `production`) and reupload a previous run's AAB without rebuilding.
- **Agentic remote control is off by default.** Screenshot, agent banner,
  notify, log pull, and HTTP reload/restart stay in the tree but the dev
  server returns `403 agentic_control_disabled` and the shell hides those
  controls until `dngo` and the app are built with
  `--dart-define=DNGO_AGENTIC_CONTROL=true`. **Keep in background** and
  **Shake to Show DevTools** stay available.

### Fixed
- **CI Firebase configuration**: accept raw or base64 `GOOGLE_SERVICES_JSON` /
  `GOOGLE_SERVICE_INFO_PLIST` secrets and bundle `GoogleService-Info.plist` in
  Codemagic iOS builds.
- **Runtime & test stability**: fixed server annotation root lookup,
  `SystemChrome` bridge export, iOS 26 push sheet background, `EdgeInsets.only`
  compatibility, ephemeral port selection in `preview_bundle_server_test`, and
  SIGSEGV-only retries for Linux `flutter_tester` host tests.

## [prerelease] - 2026-12-16

### Initial Version Features
- **DartNative Go App (iOS & Android, `1.0.0`)** — on-device client runtime and development shell with live hot reload over Wi-Fi / localhost, LAN discovery beacons, QR code connection, persistent asset/font caching, and deep-link loading.
- **DartNative Go Server (`dngo`, `1.0.0`)** — standalone CLI and dev server for macOS, Linux, and Windows (`dngo start`, `dngo doctor`, `dngo prebuild`, `dngo build preview`, `dngo use`, `dngo version`), with VS Code Debug Adapter (`dngo start --dap`) and cross-platform installers (`install.sh`, `install.ps1`).
- **DartNative 1.10.1 Runtime** — AST and source Dart interpreters (`tom_d4rt_ast` / `tom_d4rt`) with `package:dartnative/flutter_compat.dart` compatibility.

### Supported Plugins
See [SUPPORTED_PLUGINS.md](SUPPORTED_PLUGINS.md) for the full platform matrix.

- **DartNative:** `dartnative` (`1.0.0`), `dartnative_android` (`1.0.0`), `dartnative_audio` (`1.0.3`), `dartnative_background` (`1.0.3`), `dartnative_camera` (`1.1.0`), `dartnative_compressor` (`1.0.2`), `dartnative_connectivity` (`1.0.1`), `dartnative_firebase` (`1.0.2`), `dartnative_hive` (`2.0.0`), `dartnative_image_crop` (`1.0.1`), `dartnative_ios` (`1.0.0`), `dartnative_live_activities` (`0.1.2`), `dartnative_lottie` (`1.3.4`), `dartnative_media_picker` (`1.2.0`), `dartnative_notifications` (`1.1.0`), `dartnative_onnxruntime` (`1.6.7`), `dartnative_path_provider` (`1.0.0`), `dartnative_permissions` (`1.0.2`), `dartnative_secure_storage` (`1.0.0`), `dartnative_share` (`1.0.4`), `dartnative_shared_preferences` (`1.1.1`), `dartnative_skia` (`1.0.0`), `dartnative_social_sign_in` (`1.0.3`), `dartnative_splash` (`1.0.3`), `dartnative_sqlite` (`1.0.0`), `dartnative_supertonic_tts` (`1.0.3`), `dartnative_system` (`1.0.1`), `dartnative_url_launcher` (`1.0.1`), `dartnative_video_player` (`1.3.3`), `dartnative_webview` (`1.0.1`).
- **Community:** `app_links_kit` (`0.1.0`), `crypto` (`3.0.8`), `dio` (`5.11.1`), `local_auth_kit` (`0.2.0`), `native_bottomsheet` (`0.1.2`), `quick_actions_kit` (`0.1.0`), `riverpod` (`3.3.2`), `riverpod_kit` (`0.1.0`).
