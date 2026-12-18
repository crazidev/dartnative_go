<p align="center">
  <img src="assets/dn-logo.png" width="120" alt="DartNative Go">
</p>

<h1 align="center">DartNative Go</h1>

<p align="center">
  The client runtime for <a href="https://dartpub.dev">DartNative</a>.<br>
  Inspired by <a href="https://expo.dev/go">Expo Go</a>: install one native shell, then open, preview, and hot-reload Dart projects on a real device.
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-111111"></a>
  <a href="SUPPORTED_PLUGINS.md"><img alt="Platforms: iOS and Android" src="https://img.shields.io/badge/platforms-iOS%20%7C%20Android-111111"></a>
  <a href="https://github.com/crazidev/dartnative_go/releases"><img alt="Public beta" src="https://img.shields.io/badge/status-public%20beta-111111"></a>
</p>

<p align="center">
  <a href="#use">Use it</a>
  &nbsp;·&nbsp;
  <a href="#contributing">Contribute</a>
  &nbsp;·&nbsp;
  <a href="docs/README.md">Docs</a>
  &nbsp;·&nbsp;
  <a href="SUPPORTED_PLUGINS.md">Plugins</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/crazidev/dartnative_go/releases">Releases</a>
</p>

---

DartNative Go is two programs that turn a DartNative project into a live app.

The **shell** is a native iOS and Android app you install once. It carries a Dart interpreter and the native plugins for this release. The **`dngo` CLI** runs on your computer, watches your project, and serves it over Wi-Fi. The phone interprets that code and draws it with real native views. Save a file and the screen updates, with the app's state still in place.

You rebuild the shell when the native surface changes. Everyday Dart edits skip Xcode and Gradle.

**DartNative Go 1.0 is in public beta.** The app and the CLI ship together. Install the pair from the same release so the plugin versions match.

## Contents

- [Introduction](#introduction)
- [Why it exists](#why-it-exists)
- [Features](#features)
- [Supported platforms](#supported-platforms)
- [Use](#use)
  - [Download](#download)
  - [Build from source](#build-from-source)
  - [Run a project](#run-a-project)
- [Contributing](#contributing)
  - [Installation](#installation)
  - [Getting started](#getting-started)
- [Documentation](#documentation)
- [Attribution](#attribution)
- [License](#license)

## Introduction

Two processes share the work.

| | What it does |
| :--- | :--- |
| **Shell** | The native iOS and Android app. Interpreter, plugins, launcher, and DevTools. Installed once. |
| **`dngo`** | The dev server on your computer. Watches the project, builds the bundle, serves it, and prints the QR code. |

```text
  your editor                    your computer                        your phone
┌──────────────┐   save   ┌─────────────────────────┐   Wi-Fi   ┌─────────────────────┐
│ lib/*.dart   │ ───────► │ dngo start              │ ────────► │ DartNative Go       │
└──────────────┘          │ watch, bundle, serve    │ guest.ast │ interpret, render   │
                          │ QR code, LAN discovery  │ ◄──────── │ real native views   │
                          └─────────────────────────┘   logs    └─────────────────────┘
```

Three people use it:

- **App developers** iterate on a DartNative UI on a device or simulator, and hand someone a QR code or a URL when the screen is worth opening.
- **Plugin authors** ship native setup in `build_config.dart` and confirm a package against the shell with `dngo doctor`.
- **Contributors** work on the runtime, the CLI, the bridges, and the host UI in this repository.

## Why it exists

A DartNative app is a native app. Widgets, plugins, and platform projects compile to iOS and Android, which is what makes the UI feel like the platform. The ordinary loop — edit, compile, install — spends most of its time in that toolchain.

[Expo Go](https://expo.dev/go) showed a better split for React Native. You install one app, and that app already contains the native modules. You open a project from your computer, a QR code, or a link. The next edit reloads in the client you already have. The store build stays where it belongs: on release day.

DartNative deserved the same shape. DartNative Go is that client.

The shell you install is an ordinary DartNative application. Inside it is [`tom_d4rt`](https://github.com/al-the-bear/tom_d4rt), the interpreter this project builds on, plus the native plugins listed in [SUPPORTED_PLUGINS.md](SUPPORTED_PLUGINS.md). Camera, notifications, storage, web views, and the rest run as the real plugins, because they were compiled into the shell. Your own widgets are interpreted, then inflated into real DartNative views by the reconciler.

On your computer, `dngo` compiles the project into an AST bundle with the Dart analyzer and serves that bundle to the phone. The default runtime is analyzer-free on device, which is what makes reload fast and what makes a static preview possible. A save rebuilds a small patch. The phone applies it and keeps Riverpod state, `State` objects, and scroll position. A save that fails to compile leaves the last good version running and prints the error in the terminal.

A new native plugin, or a change to the iOS or Android project, belongs in a new shell. Pure Dart travels with the project: the dev server ships it as source and the interpreter runs it beside your app. `dngo doctor` tells you, before you connect, whether the project's plugins are the versions this shell was built with.

## Features

- **One install, many projects.** The shell is the runtime. Each DartNative project is loaded into it, from the LAN, a QR code, a typed URL, or a `dartnativego://` deep link.
- **Hot reload that keeps state.** Function bodies swap in place. Providers, widget state, and scroll position survive. `r` reloads, `R` restarts from a clean interpreter.
- **Real native UI.** Interpreted widgets become native views. Plugins in the shell are the production implementations, at the versions in the compatibility matrix.
- **A dev server with a small surface.** `dngo start` watches the project, rebuilds the AST bundle, serves assets and icon fonts, prints a QR code, and broadcasts a discovery beacon so the app lists the project on its own.
- **A compatibility check.** `dngo doctor` compares `pubspec.yaml` with the plugins compiled into the shell, and finds the icon and splash the launcher should show.
- **Projects that match the shell.** `dngo create` scaffolds an app with `dn create`, lets you pick native plugins this shell already ships, and writes `dngo.config.dart`.
- **Native projects generated from Dart.** `dngo prebuild` syncs `android/` and `ios/` from `dngo.config.dart`. Plugin packages contribute permissions and platform config through `build_config.dart`.
- **A preview you can host.** `dngo build preview` writes a static directory — AST bundle, assets, fonts, manifest — that any static host can serve. Open that URL in the shell.
- **DevTools on the device.** Logs, errors, theme, runtime mode, and an AST bundle explorer (`dngo start --profile`) live in an overlay on top of the running guest.
- **Room for tooling.** The dev server accepts reload, restart, screenshot, and notify requests over HTTP, so a script can drive a connected simulator or device.

## Supported platforms

The shell and the CLI are released together. Use a CLI from the same version as the app on the device.

| | Where it runs |
| :--- | :--- |
| **DartNative Go app** | iOS 16.1 or later, on a device or the Simulator. Android 8.0 or later (API 26), on a device or an emulator. The release APK is a universal `arm64-v8a` and `x86_64` build. |
| **`dngo` CLI** | macOS (Apple silicon and Intel), Linux (`x64` and `arm64`), and Windows (`x64` and `arm64`). |

Guest projects talk to the plugins compiled into that shell. The matrix below is the kind of product surface a project can use today. Versions, and the few platform exceptions, are in [SUPPORTED_PLUGINS.md](SUPPORTED_PLUGINS.md).

| Area | In the shell |
| :--- | :--- |
| App UI | DartNative widgets, splash, system UI, Lottie |
| Device | Camera, media picker, image crop, compression, audio, video, notifications, permissions, connectivity, background work, live activities |
| Data | SQLite, Hive, shared preferences, secure storage, paths |
| Identity | Social sign-in, biometrics, Firebase |
| Platform | Share, URL launcher, web view, app links, quick actions, native bottom sheets |
| On device | ONNX Runtime, speech (Supertonic), Skia on iOS |
| Dart libraries | Riverpod, Dio, `crypto`, and other pure-Dart packages shipped with the project |

Google sign-in runs on Android and iOS. Sign in with Apple and `dartnative_skia` run on iOS. Pure-Dart packages outside the bridged set are packaged as source and interpreted with the guest. A native plugin reaches a device in a shell build that includes it.

Check a project against the running CLI:

```sh
dngo doctor
dngo version
```

## Use

Install the released app and CLI, or build the shell from this repository. Then point `dngo` at a DartNative project.

### Download

The current public build is the **1.0-beta** pre-release. Pin that version until a stable release is marked Latest on GitHub. The installers refuse to guess when Latest is empty.

**CLI, macOS and Linux**

```sh
curl -fsSL https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.sh | DNGO_VERSION=v1.0-beta sh
```

**CLI, Windows (PowerShell)**

```powershell
$env:DNGO_VERSION='v1.0-beta'; irm https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.ps1 | iex
```

When the release includes a checksum, the installer verifies it. The binary is cached under `~/.dngo/versions/` and linked onto your PATH (`%USERPROFILE%\.dngo\bin` on Windows). Open a new terminal, then:

```sh
dngo version
dngo use --list
```

Switch or refresh a cached version without a reinstall:

```sh
dngo use 1.0-beta
dngo use 1.0-beta --force
```

Once a stable release exists, omit `DNGO_VERSION` and the same scripts install Latest. Archives for every OS and CPU are also attached to the [release](https://github.com/crazidev/dartnative_go/releases/tag/v1.0-beta) if you prefer to unpack `dngo` yourself.

**App**

| Platform | Install |
| :--- | :--- |
| **iOS** | [Install with AppDrop](https://appdrop.app/d/5d4ci6urr3). AppDrop signs the build with the Apple ID of the person installing it. Each published release updates this same link. |
| **iOS, signing it yourself** | [`dngo-v1.0-beta-unsigned.ipa`](https://github.com/crazidev/dartnative_go/releases/download/v1.0-beta/dngo-v1.0-beta-unsigned.ipa) |
| **Android** | [`dngo-v1.0-beta-universal.apk`](https://github.com/crazidev/dartnative_go/releases/download/v1.0-beta/dngo-v1.0-beta-universal.apk). Install it directly. A newer APK installs over the existing app. |

Newer tags are listed on the [releases page](https://github.com/crazidev/dartnative_go/releases). Keep the CLI on the same version as the app.

### Build from source

Build the shell when you want a simulator or emulator build, a device you sign yourself, or a change that has not shipped yet.

| Requirement | Notes |
| :--- | :--- |
| [DartNative CLI (`dn`)](https://dartpub.dev) | Fetches packages and builds the shell. Use `dn` for `pub`, `run`, and `build`. |
| A DartNative license | Subscribe at [dartpub.dev/framework](https://dartpub.dev/framework), then `dn config --license-key dnk_...`. Per run, `dn run --dart-define=DN_LICENSE_KEY=dnk_...` also works. |
| iOS | Xcode, and an iOS 16.1+ device or Simulator. |
| Android | Android SDK, and a device or emulator on API 26+. |
| Network | The phone and the computer on the same Wi-Fi. A QR code or a typed URL still works when the network blocks UDP broadcast. |

```sh
git clone https://github.com/crazidev/dartnative_go.git
cd dartnative_go
dn config --license-key dnk_...
dn pub get
dn devices
dn run -d <device-id>
```

That install is the shell. Run it again when native code or bridges change. Guest Dart reloads inside the shell you already have.

Release artifacts from a checkout:

```sh
dn build apk --release --no-tree-shake-icons
dn build ipa
```

Icon-font tree shaking stays off in [`android/app/build.gradle.kts`](android/app/build.gradle.kts) and [`ios/DartNative/Release.xcconfig`](ios/DartNative/Release.xcconfig). The interpreter creates `IconData` from code points while the guest runs, and a shaken font draws those icons as empty boxes. Keep the flag, and pass `--no-tree-shake-icons` on a release build you invoke yourself.

How CI signs and publishes the IPA and APK is in [docs/ci.md](docs/ci.md).

**CLI from this checkout**

The CLI is plain Dart. Compiling it needs no license key.

```sh
dart run tool/install_global.dart
dngo version
```

Without a global install, from the repository root:

```sh
dart run bin/dngo.dart version
dart run bin/dngo.dart start --project=example
```

### Run a project

With the shell installed and `dngo` on your PATH, serve any compatible DartNative project:

```sh
cd path/to/your_app
dngo doctor
dngo start
```

The terminal prints the server URL and a QR code. On a network that allows broadcast, the project appears in the launcher on its own. Tap it, scan the code, or type the URL. The shell downloads the bundle, runs `main()`, and mounts your app.

Edit `lib/main.dart` and save. The device reloads. A file that fails to compile leaves the previous version on the device, and the terminal prints the error in red.

While the server is running:

| Key | Action |
| :--- | :--- |
| `r` | Hot reload on every connected device |
| `R` | Hot restart, from a fresh interpreter |
| `q` | Print the QR code again |
| `v` | Verbose logs |
| `c` | Clear the terminal |
| `h` | Help |

Open a server you already know:

```sh
dngo open --url=192.168.1.10:8088 --qr       # scan from a phone
dngo open --url=192.168.1.10:8088 --device   # iOS Simulator or adb
```

Publish a preview the shell can open from a URL:

```sh
dngo build preview
dngo build preview --serve
```

**A new project** needs the DartNative toolchain as well as `dngo`, because create delegates to `dn create`:

```sh
dngo create
cd <your-app>
dngo start
```

**The bundled example** is a plugin gallery and the shortest path through a real multi-file app. From a checkout of this repository:

```sh
cd example
dngo start
```

The command reference is [docs/cli.md](docs/cli.md). The long walkthrough, including hot reload on a device, is [docs/getting_started.md](docs/getting_started.md).

## Contributing

DartNative Go is [MIT](LICENSE) licensed. Pull requests are welcome for the shell, the CLI, the interpreter bridges, plugin coverage, tests, and docs.

Issues and pull requests belong on [crazidev/dartnative_go](https://github.com/crazidev/dartnative_go). Please keep license keys out of issues, commits, and logs.

### Installation

Contributors work from a checkout. The release binaries are the product; this tree is the runtime.

You need the same toolchain as [Build from source](#build-from-source): the `dn` CLI, a DartNative license, and Xcode or the Android SDK for the platform you run.

```sh
git clone https://github.com/crazidev/dartnative_go.git
cd dartnative_go
dn config --license-key dnk_...
dn pub get
```

Install the CLI from this tree so the commands below match the code you are editing:

```sh
dart run tool/install_global.dart
```

Confirm the checkout before changing anything:

```sh
dn analyze
dn test test/
```

`dn test` is the test runner. Device-only groups skip themselves on the host. To exercise real native code:

```sh
dn devices
dn test -d <device-id> --dart-define=DN_DEVICE_TEST=true test/plugins
```

Suites live in `test/unit` (pure logic), `test/server` (the dev server), `test/runner` (interpreter flows), and `test/plugins` (one suite per native plugin). The harness is `test/test_lab`. [docs/architecture/testing.md](docs/architecture/testing.md) is the map.

### Getting started

1. **Run the shell** on a device or simulator:

   ```sh
   dn run -d <device-id>
   ```

   The launcher lists discovered dev servers and accepts a URL by hand. You only reinstall when native code or bridges change.

2. **Serve the example** in a second terminal:

   ```sh
   cd example
   dngo start
   ```

   Connect from the launcher, or scan the QR code. The app should mount the plugin gallery.

3. **Reload something small.** Change a string in `example/lib/main.dart` and save. The device updates, and the terminal prints the reload. Introduce a syntax error on purpose: the device should keep the last good screen, and the terminal should show the error. Fix it and save again.

4. **Read the map before a wide change.**

   | Start here | Then |
   | :--- | :--- |
   | [docs/architecture.md](docs/architecture.md) | How the dev server, the interpreter, and the shell fit together |
   | [docs/architecture/README.md](docs/architecture/README.md) | Which directory owns which feature |
   | [docs/hot_reload.md](docs/hot_reload.md) | How state survives a reload |
   | [ARCHITECTURE.md](ARCHITECTURE.md) | Bridges, widget proxies, and the reload pipeline |
   | [docs/prebuild.md](docs/prebuild.md) | App config and plugin `build_config.dart` |

5. **Try the host UI loop.** With the shell already installed, the launcher itself can be developed as a guest:

   ```sh
   cd pkgs/dngo_ui
   dngo start
   ```

   Open that server in the shell. Edits to the launcher hot-reload, and the buttons call the real host API (`discover`, `openProject`, `toggleTheme`, and the rest).

A few agreements keep the tree coherent:

- `lib/src/cli/` runs on the computer as plain Dart. Keep `dart:ui` and DartNative UI out of that tree.
- Guest-facing bridges exist twice: `tom_d4rt` (source mode) and `tom_d4rt_ast` (AST mode, the default, under `lib/src/interpreter/ast/`). Change both.
- Files named `*.b.dart` are generated. Regenerate them with the bridge tools; the generator owns those files.
- The `tom_d4rt` family is vendored in `third_party/` and path-overridden from the root `pubspec.yaml`. Keep local patches small, and list them in that package's `pubspec.yaml`, so an upstream sync stays mechanical.
- Log through `DartGoLogger`. Status prefixes are ASCII (`[OK]`, `[ERROR]`, `[RELOAD]`).

**Pull requests** should say what changed, why, and how you tested it. Host tests are the baseline. A device or simulator note belongs on anything a person can see. Call out plugin-matrix or dev-server protocol changes explicitly: published apps depend on both, and [SUPPORTED_PLUGINS.md](SUPPORTED_PLUGINS.md) has to move with the shell.

## Documentation

| | |
| :--- | :--- |
| [Documentation index](docs/README.md) | Every guide, and the short version of the loop |
| [Getting started](docs/getting_started.md) | CLI, shell, first connection, first reload |
| [CLI reference](docs/cli.md) | Every `dngo` command, flag, and interactive key |
| [Architecture](docs/architecture.md) | The orientation page |
| [Architecture by feature](docs/architecture/README.md) | Ownership, flows, and invariants |
| [Deep dive](ARCHITECTURE.md) | Bridge internals and the reload pipeline |
| [Hot reload](docs/hot_reload.md) | Declaration cells, generations, patches |
| [Runtime modes](docs/runtime_modes.md) | AST mode and source mode |
| [Dev server](docs/dev_server.md) | HTTP, WebSocket, discovery |
| [Prebuild](docs/prebuild.md) | `dngo.config.dart` and plugin `build_config.dart` |
| [Static preview](docs/preview_bundle.md) | `dngo build preview` |
| [Testing](docs/architecture/testing.md) | Suites, the harness, device runs |
| [CI and releases](docs/ci.md) | Workflows, secrets, and how a tag becomes a release |
| [Supported plugins](SUPPORTED_PLUGINS.md) | Version and platform matrix |
| [Changelog](CHANGELOG.md) | Release history |

## Attribution

The client-runtime idea — one installed app that opens the project you are writing — comes from [Expo Go](https://expo.dev/go).

The interpreter is [`tom_d4rt`](https://github.com/al-the-bear/tom_d4rt), created and maintained by [al-the-bear](https://github.com/al-the-bear). `tom_d4rt`'s own notice describes it as an extended clone of the original D4rt project by **Moustapha Kodjo Amadou**, first published in 2025. This repository vendors that family under `third_party/` so the patches we ship stay with the app.

- [tom_d4rt](https://github.com/al-the-bear/tom_d4rt)
- [Original D4rt attribution](https://github.com/al-the-bear/tom_d4rt#readme)

## License

[MIT](LICENSE) © 2026 Beatcode Studio.
