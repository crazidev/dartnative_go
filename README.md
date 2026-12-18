<p align="center">
  <img src="assets/dn-logo.png" width="120" alt="DartNative Go">
</p>

<h1 align="center">DartNative Go</h1>

<p align="center">
  A development sandbox for <a href="https://dartpub.dev">DartNative</a>.<br>
  Inspired by <a href="https://expo.dev/go">Expo Go</a>: a learning environment for getting started, on a real device.
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-111111"></a>
  <a href="https://github.com/crazidev/dartnative_go/releases"><img alt="Public beta" src="https://img.shields.io/badge/status-public%20beta-111111"></a>
</p>

<p align="center">
  <a href="#use">Use it</a>
  &nbsp;·&nbsp;
  <a href="CONTRIBUTING.md">Contribute</a>
  &nbsp;·&nbsp;
  <a href="docs/README.md">Docs</a>
  &nbsp;·&nbsp;
  <a href="SUPPORTED_PLUGINS.md">Plugins</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/crazidev/dartnative_go/releases">Releases</a>
</p>

---

DartNative Go is a learning environment and a development sandbox for getting started with DartNative.

The **shell** is a native iOS and Android app you install once. It carries the sandbox and the native plugins for this release. **`dngo`** runs on your computer, watches your project, and serves a bundle over Wi-Fi. The phone runs that bundle and draws it with real native views. Save a file and the screen updates, with the app's state still in place.

You rebuild the shell when the native surface changes. Everyday Dart edits skip Xcode and Gradle.

**DartNative Go 1.0 is in public beta.** The app and the CLI ship together. Install the pair from the same release so the plugin versions match.

## Contents

- [Introduction](#introduction)
- [Why it exists](#why-it-exists)
- [Features](#features)
- [Use](#use)
  - [Download](#download)
  - [Build from source](#build-from-source)
  - [Run a project](#run-a-project)
- [Documentation](#documentation)
- [Attribution](#attribution)
- [License](#license)

## Introduction

Two processes share the work.

| | What it does |
| :--- | :--- |
| **Shell** | The native iOS and Android app. The development sandbox, plugins, launcher, and DevTools. Installed once. |
| **`dngo`** | The dev server on your computer. Watches the project, builds the bundle, serves it, and prints the QR code. |

```mermaid
flowchart LR
  editor["Your editor<br/>lib/*.dart"]
  dngo["dngo start<br/>watch, bundle, serve<br/>QR code and discovery"]
  phone["DartNative Go<br/>development sandbox<br/>native views"]

  editor -->|save| dngo
  dngo -->|bundle| phone
  phone -->|logs| dngo
```

Three people use it:

- **Learners and app developers** try a DartNative UI on a device or simulator, and hand someone a QR code or a URL when the screen is worth opening.
- **Plugin authors** ship native setup in `build_config.dart` and confirm a package against the shell with `dngo doctor`.
- **Contributors** work on the sandbox, the CLI, the bridges, and the host UI in this repository. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Why it exists

Getting started with a native app usually means waiting on a compile. [Expo Go](https://expo.dev/go) showed a simpler start for React Native: one client, already full of native modules, and your project reloads inside it.

DartNative Go is that environment for DartNative. It is a development sandbox for learning the framework and trying an app on a device, before a store build is part of the loop.

## Features

- **A sandbox you install once.** Open a project from the LAN, a QR code, a URL, or a `dartnativego://` link.
- **Hot reload that keeps state.** Save a file. Providers, widget state, and scroll position stay. `r` reloads. `R` restarts.
- **Real native UI.** The shell draws native views and runs the plugins it was built with. `dngo doctor` checks that your project matches.
- **A dev server with a small surface.** `dngo start` rebuilds the bundle, serves assets, prints a QR code, and lists the project in the launcher.
- **A project that fits.** `dngo create` scaffolds an app this shell can run. `dngo prebuild` syncs `android/` and `ios/` from `dngo.config.dart`.
- **A preview you can send.** `dngo build preview` writes a bundle any static host can serve. Open that URL in the shell.
- **DevTools on the device.** Logs, errors, and reload controls sit over the running app.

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

Newer tags are listed on the [releases page](https://github.com/crazidev/dartnative_go/releases). Keep the CLI on the same version as the app. Plugin versions for this shell are in [SUPPORTED_PLUGINS.md](SUPPORTED_PLUGINS.md).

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
dn run
```

That install is the shell. Run it again when native code or bridges change. Guest Dart reloads inside the shell you already have.

Release artifacts from a checkout:

```sh
dn build apk --release --no-tree-shake-icons
dn build ipa
```

Icon-font tree shaking stays off in [`android/app/build.gradle.kts`](android/app/build.gradle.kts) and [`ios/DartNative/Release.xcconfig`](ios/DartNative/Release.xcconfig). The sandbox creates `IconData` from code points while the guest runs, and a shaken font draws those icons as empty boxes. Keep the flag, and pass `--no-tree-shake-icons` on a release build you invoke yourself.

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
| `R` | Hot restart, in a fresh sandbox session |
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

## Documentation

| | |
| :--- | :--- |
| [Contributing](CONTRIBUTING.md) | Install the tree and make a first change |
| [Documentation index](docs/README.md) | Every guide, and the short version of the loop |
| [Getting started](docs/getting_started.md) | CLI, shell, first connection, first reload |
| [CLI reference](docs/cli.md) | Every `dngo` command, flag, and interactive key |
| [Architecture](docs/architecture.md) | The orientation page |
| [Architecture by feature](docs/architecture/README.md) | Ownership, flows, and invariants |
| [Deep dive](ARCHITECTURE.md) | Bridges and the reload pipeline |
| [Hot reload](docs/hot_reload.md) | How state survives a reload |
| [Runtime modes](docs/runtime_modes.md) | Bundle mode and source mode |
| [Dev server](docs/dev_server.md) | HTTP, WebSocket, discovery |
| [Prebuild](docs/prebuild.md) | `dngo.config.dart` and plugin `build_config.dart` |
| [Static preview](docs/preview_bundle.md) | `dngo build preview` |
| [Testing](docs/architecture/testing.md) | Suites, the harness, device runs |
| [CI and releases](docs/ci.md) | Workflows, secrets, and how a tag becomes a release |
| [Supported plugins](SUPPORTED_PLUGINS.md) | Version and platform matrix |
| [Changelog](CHANGELOG.md) | Release history |

## Attribution

The client-runtime idea — one installed app that opens the project you are writing — comes from [Expo Go](https://expo.dev/go).

The development sandbox is built on [`tom_d4rt`](https://github.com/al-the-bear/tom_d4rt), created and maintained by [al-the-bear](https://github.com/al-the-bear). `tom_d4rt`'s own notice describes it as an extended clone of the original D4rt project by **Moustapha Kodjo Amadou**, first published in 2025. This repository vendors that family under `third_party/` so the patches we ship stay with the app.

- [tom_d4rt](https://github.com/al-the-bear/tom_d4rt)
- [Original D4rt attribution](https://github.com/al-the-bear/tom_d4rt#readme)

## License

[MIT](LICENSE) © 2026 Beatcode Studio.
