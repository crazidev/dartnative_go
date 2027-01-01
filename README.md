<p align="center">
  <img src="assets/brand-logo.png" width="120" alt="DartNative Go">
</p>

<h1 align="center">DartNative Go</h1>

<p align="center">
  <strong>Build with DartNative. Preview instantly.</strong><br>
  The fastest way to build and preview DartNative apps on real devices.
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-111111"></a>
  <a href="https://github.com/crazidev/dartnative_go/releases"><img alt="Public beta" src="https://img.shields.io/badge/status-public%20beta-111111"></a>
</p>

<p align="center">
  <a href="#get-started">Get Started</a>
  &nbsp;·&nbsp;
  <a href="#features">Features</a>
  &nbsp;·&nbsp;
  <a href="#documentation">Documentation</a>
  &nbsp;·&nbsp;
  <a href="https://github.com/crazidev/dartnative_go/releases">Releases</a>
</p>

---

DartNative Go is a prebuilt development app for running DartNative projects on iOS and Android without setting up a native development environment.

No Xcode, Android Studio, Gradle or CocoaPods installation just to preview your app.

Install the Go app, install the lightweight CLI, and start building.

Inspired by [Expo Go](https://expo.dev/), built for [DartNative](https://dartpub.dev/).

## Why DartNative Go?

Native development shouldn’t require downloading gigabytes of tools and configuring complex build environments before you can preview your first screen.

DartNative Go removes that barrier.

Install the app once, connect your project, and start previewing. Your computer handles Dart compilation while your device runs the project inside the prebuilt Go runtime.

**Edit. Save. Preview instantly.**

No native rebuild required for everyday Dart development.

## How it works

DartNative Go has two components:

- **Go App:** A prebuilt iOS and Android app containing the development runtime, native bridges and supported plugins.
- **DartNative Go CLI:** A lightweight command-line tool that compiles your project, runs the development server and connects your devices.

### Development workflow

1. Install DartNative Go on your device.
2. Install the `dngo` CLI.
3. Open your DartNative project.
4. Run `dngo start`.
5. Scan the QR code with the Go app.
6. Start coding and previewing.

Changes are delivered through hot reload while preserving application state.

## Features

- **Zero native toolchain setup** — Preview projects without installing Xcode, Android Studio, Gradle or CocoaPods.
- **Fast hot reload** — Update Dart code without rebuilding the native app.
- **State preservation** — Keep application state during reloads.
- **Native UI** — Run real native views and supported plugins.
- **Device discovery** — Connect through QR codes and automatic discovery.
- **Multi-device previews** — Connect multiple devices to one development server.
- **Built-in DevTools** — Inspect logs, errors and development controls.
- **Shareable previews** — Generate and distribute standalone preview bundles.
- **Plugin compatibility** — Check dependencies against the bundled runtime.

## Get Started

### 1. Install DartNative Go

| Platform | Installation |
| :--- | :--- |
| **iOS** | [Install with TestFlight](https://testflight.apple.com/join/W8Z5AWfu) (recommended)<br>[Install with AppDrop](https://appdrop.app/d/p4x2dzkzfi) |
| **Android** | [Download APK](https://github.com/crazidev/dartnative_go/releases/download/v1.0-beta2/dngo-v1.0-beta2-universal.apk) |

### 2. Install the CLI

**Using Dart:**

```sh
dart install 'dngo@{hosted: https://dartpub.dev}'
```

<details>
<summary>Or use the standalone installer</summary>

**macOS / Linux:**

```sh
curl -fsSL https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.sh | sh
```

**Windows PowerShell:**

```powershell
irm https://raw.githubusercontent.com/crazidev/dartnative_go/main/install.ps1 | iex
```

</details>

### 3. Run your project

```sh
cd my_app
dngo doctor
dngo start
```

Scan the displayed QR code using DartNative Go.

Your project is now running on your device.

Edit your Dart files and save to trigger hot reload.

| Key | Action |
| :--- | :--- |
| `r` | Hot reload |
| `R` | Hot restart |
| `q` | Show QR code |
| `v` | Toggle verbose logs |
| `c` | Clear terminal |
| `h` | Show help |

## Development Workflows

DartNative Go supports two workflows depending on your project’s requirements.

### 1. Prebuilt Go App (Recommended)

*Default workflow*

Use the prebuilt runtime for everyday development:

- Build and preview application screens.
- Experiment with DartNative.
- Test supported plugins.
- Preview on physical devices.
- Share project previews.

No native toolchain installation is required.

Your project must use plugin versions supported by the installed Go runtime. See [SUPPORTED_PLUGINS.md](SUPPORTED_PLUGINS.md).

### 2. Development Build

*Optional*

Need custom native plugins, additional native dependencies or runtime modifications?

Build DartNative Go from source to create your own development runtime.

```sh
git clone https://github.com/crazidev/dartnative_go.git
cd dartnative_go
dn config --license-key dnk_...
dn pub get
dn run
```

This workflow requires the appropriate native development tools.

### Migrate to DartNative Development Build

When prebuild is enabled for your project, you can migrate from the shared Go runtime to a regular DartNative development application:

```sh
dngo prebuild
dn run
```

The `prebuild` command synchronizes your native projects and plugin configurations, providing a migration path without manually recreating the native setup.

See [Prebuild Documentation](docs/prebuild.md).

## Preview and Share

Generate a standalone preview bundle:

```sh
dngo build preview
```

Or generate and serve it locally:

```sh
dngo build preview --serve
```

Deploy the generated output to static hosting providers such as Vercel, Netlify, S3 or GitHub Pages.

Others can open the preview URL directly in DartNative Go.

## CLI Reference

| Command | Description |
| :--- | :--- |
| `dngo start` | Start development server |
| `dngo open` | Open a project using its server URL |
| `dngo doctor` | Check project compatibility |
| `dngo build preview` | Generate preview bundle |
| `dngo prebuild` | Synchronize native projects |
| `dngo update` | Update CLI |
| `dngo version` | Show version information |

See the [CLI documentation](docs/cli.md) for all commands.

## Documentation

- [Getting Started](docs/getting_started.md)
- [CLI Reference](docs/cli.md)
- [Supported Plugins](SUPPORTED_PLUGINS.md)
- [Architecture](docs/architecture.md)
- [Hot Reload](docs/hot_reload.md)
- [Prebuild](docs/prebuild.md)
- [Static Preview](docs/preview_bundle.md)
- [Contributing](CONTRIBUTING.md)
- [Changelog](CHANGELOG.md)

## Contributing

Contributions, plugin integrations and bug reports are welcome.

See [CONTRIBUTING.md](CONTRIBUTING.md).

## Attribution

Inspired by [Expo Go](https://expo.dev/).

Built on [tom_d4rt](https://github.com/al-the-bear/tom_d4rt), with additional extensions and modifications.

## License

[MIT](LICENSE) © 2026 Beatcode Studio.
