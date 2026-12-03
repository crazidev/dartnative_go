# CLI Reference

`dngo` is the universal command-line tool for DartNative Go development.
It starts the dev server, validates projects against the runtime's plugin
matrix, and reports versions.

Install it globally once:

```sh
dart run tool/install_global.dart
```

Then run `dngo <command>` from anywhere. Without a global install, use
`dart run bin/dngo.dart <command>` from this repository instead.

---

## `dngo open`

Hands a project to the app through a `dartnativego://` deep link, so it opens
without scanning for a server or typing a URL.

```sh
dngo open --url=<host:port> [--name=<app>] [--device] [--qr]
dngo open dartnativego://open?url=…
```

### Options

| Flag | Default | Description |
| :--- | :--- | :--- |
| `--url=<host:port>` | — | Dev server address to open. A bare `host:port` is normalized to `http://`. |
| `--name=<app>` | — | App name shown on the splash while the project loads. |
| `--device` | off | Deliver the link with `xcrun simctl openurl booted` (iOS simulator) or `adb shell am start` (emulator/physical device). |
| `--qr` | off | Render the link as a terminal QR code for a physical device. |

The link is always printed, so a device without tooling can still be opened by
tapping it. `dngo start` prints the same link for the server it just bound.

### Link format

```text
dartnativego://open?url=http%3A%2F%2F192.168.1.10%3A8088&name=My%20App
dartnativego://open?url=192.168.1.10:8088      # bare address is normalized
dartnativego://192.168.1.10:8088               # authority form
```

Parsing lives in `lib/src/client/deep_link.dart` (`DartGoDeepLink.build` /
`tryParse`). Unknown schemes, non-`http(s)` targets and links without a target
are ignored, so the app never opens something it cannot serve.

### Platform setup

The scheme is registered in `ios/Runner/Info.plist` (`CFBundleURLTypes`) and
`android/app/src/main/AndroidManifest.xml` (a `VIEW` intent filter, with
`launchMode="singleTop"` so a warm link reaches `onNewIntent`). Incoming links
are delivered by the `app_links_kit` plugin — it hooks DartNative's scene
delegate and activity intents itself, so no Swift/Kotlin code is needed.

### Examples

```sh
dngo open --url=192.168.1.10:8088 --device     # open on a simulator
dngo open --url=192.168.1.10:8088 --qr         # scan from a phone
dngo open dartnativego://open?url=10.0.0.5%3A8088
```

---

## `dngo start`

Starts the live dev server: HTTP bundle serving, WebSocket hot reload, UDP
discovery beacon, and a terminal QR code. This is the default command, so
`dngo` alone is equivalent to `dngo start`.

```sh
dngo start [options] [project-directory]
```

### Options

| Flag | Default | Description |
| :--- | :--- | :--- |
| `-p, --port=<int>` | `8088` | Base port to listen on. The server scans upward if occupied. |
| `--port-range=<min-max>` | `8088-8098` | Range of ports to scan and broadcast across. |
| `--project=<path>` | current directory | The DartNative project to serve. A positional directory argument also works. |
| `--host=<ip>` | auto-detected | Custom host IP/interface to advertise to devices. Use when auto-detection picks the wrong network interface (VPNs, multiple NICs). |
| `--rebuild-ast` | **on** | Rebuild `.dart_tool/bundles/guest.ast` on every Dart change (AST hot reload). Unchanged sources skip the analyzer via content fingerprinting. |
| `--no-rebuild-ast` | — | Disable AST rebuild. Use only for source-mode testing. |
| `--no-broadcast` | broadcast on | Disable the UDP discovery beacon. Devices must connect by QR code or manual URL. |
| `--no-qrcode` | QR on | Disable terminal QR code rendering. |
| `-v, --verbose` | off | Verbose benchmark logs and diagnostic traces. |

### Examples

```sh
dngo start                                  # serve current directory
dngo start --project=/path/to/my_app        # serve another project
dngo start -p 8090                          # custom base port
dngo start --host=192.168.1.20              # advertise a specific interface
dngo start -v                               # verbose telemetry
dngo start --no-rebuild-ast                 # source-mode development
```

### Interactive keys

While the server runs, type into its terminal:

| Key | Action |
| :--- | :--- |
| `r` | Trigger a manual hot reload on all connected devices (state preserved) |
| `R` | Trigger a hot restart: drop interpreter state and re-evaluate the current bundle from scratch |
| `v` | Toggle verbose mode (bi-directional: also flips the in-app DevTool switch) |
| `q` | Reprint the connection QR code |
| `c` | Clear the terminal |
| `h` | Show help |
| `Ctrl+C` | Graceful shutdown |

---

## `dngo build preview`

Builds a self-contained static preview directory for the app: the compiled
AST bundle, project assets, icon fonts, and a `manifest.json`. The output can
be served by any static host (Vercel, Netlify, S3, GitHub Pages) or by the
zero-dependency `server.mjs` written next to it.

```sh
dngo build preview [options]
```

### Options

| Flag | Default | Description |
| :--- | :--- | :--- |
| `--project=<path>` | current directory | The DartNative project to build. |
| `--entry=<path>` | `lib/main.dart` | Guest entrypoint. |
| `--output=<dir>` | `build/preview` | Output directory. The build is marked with `.dngo-preview` so a later clean build only removes its own files. |
| `--base-url=<url>` | relative | Public address written into `manifest.json` for a fixed deployment. Omit it to keep URLs relative; `server.mjs` and `--serve` rebase them per request. |
| `--no-clean` | clean | Merge into an existing output directory instead of replacing it (requires the marker or an empty directory). |
| `--serve` | off | After building, serve the output locally and print a `dartnativego://` deep link. |
| `--port=<int>` | `4173` | `--serve` port. |
| `--host=<addr>` | `0.0.0.0` | `--serve` bind address. |

### What gets built

```text
build/preview/
├── manifest.json          # protocol metadata, AST URL, assets, fonts
├── assets.json            # static asset manifest (hashes + etags)
├── guest.ast              # pre-compiled AST bundle (ZIP)
├── client-module-index.json
├── assets/                # guest assets + app icon/splash
├── fonts/                 # on-demand icon/custom fonts
├── server-components/     # @ServerComponent delta bundles, when present
├── index.html             # deep-link landing page
├── server.mjs             # zero-dependency static server
├── package.json
├── vercel.json            # static-hosting hint
├── netlify.toml           # static-hosting hint
└── README.md
```

### Examples

```sh
dngo build preview
dngo build preview --serve
dngo build preview --base-url=https://preview.example.com/my-app
dngo build preview --output=dist/preview --no-clean
```

### Deploying

The output is a plain static site. A static host needs no Dart, Node, or build
step at runtime; `server.mjs` is only for local (or self-hosted) serving.

```sh
cd build/preview
vercel deploy --prod          # or: netlify deploy --dir=. --prod
```

When deploying under a subpath, either pass `--base-url` or serve the bundle
through `server.mjs`, which rewrites `manifest.json` to the request origin.

---

## `dngo doctor`

Inspects a project for DartNative Go compatibility **before** you try to run
it. Two reports:

1. **Plugin validation** — every dependency in `pubspec.yaml` is checked
   against the native plugin versions compiled into this runtime. Mismatches
   print the supported constraint so you can fix your `pubspec.yaml`. Display
   name/version prefer `dngo.config.dart` when present.
2. **Asset detection** — finds app icons and splash (from `dngo.config.dart`
   first, then `dartnative_splash` / conventional paths) so the server can
   serve `/assets/icon.png`, `/assets/splash.png`, and a correct
   `/manifest.json`.

```sh
dngo doctor                       # current directory
dngo doctor --project=/path/to/app
```

---

## `dngo prebuild`

Syncs `android/` and `ios/` from `dngo.config.dart`. Existing native folders
are patched in place (formatting and manual edits outside managed entries are
kept). Plugin `build_config.dart` files on the package graph are discovered
and merged automatically — see [Prebuild & plugin `build_config`](prebuild.md).

```sh
dngo prebuild
dngo prebuild --project=/path/to/app
dngo prebuild --clean
```

| Flag | Description |
| :--- | :--- |
| `--project=<path>` | App directory (default: current directory). |
| `--clean` | Delete `android/` and `ios/`, recreate them from the template, then sync. |

The command prints discovered plugins:

```text
Synced native projects for My App.
  plugins:         native_bottomsheet (from build_config.dart)
```

---

## `dngo prebuild:init`

Creates `dngo.config.dart` from an existing native project (pubspec version,
bundle ids, and optionally Gradle / Info.plist / Podfile / permissions).

```sh
dngo prebuild:init
dngo prebuild:init --force --sync
```

| Flag | Description |
| :--- | :--- |
| `--project=<path>` | App directory (default: current directory). |
| `--force` | Overwrite an existing `dngo.config.dart` without asking. |
| `--sync` | Copy native settings into the config without asking. |
| `--no-sync` | Write only name, version, and bundle ids. |

On a TTY, init asks before overwrite and asks whether to sync native settings.
The generated file is passed through `dart format`.

---

## `dngo version`

Prints the CLI version, the matching mobile runtime version, and the full
compatibility matrix of native plugins compiled into DartNative Go
(`dartnative`, `dartnative_share`, `dartnative_webview`, `riverpod_kit`, …)
with their supported version constraints. Core plugins are tagged `[core]`.

Aliases: `dngo --version`, `dngo -v` (only when passed alone).

---

## `dngo help`

Prints usage. Also triggered by `dngo -h` / `dngo --help`.

---

## Exit behavior

- Unknown commands print help and exit with code `1`.
- `SIGINT`/`SIGTERM` (Ctrl+C) stop the server gracefully, closing WebSocket
  connections and the UDP beacon.

## Environment notes

- The server binds the first free port in the configured range and broadcasts
  all candidate ports, so multiple dev servers can coexist on one machine.
- Device discovery uses UDP broadcast on the LAN. If your network blocks
  broadcast (many corporate/guest Wi-Fi networks do), use the QR code or
  manual URL entry in the app.
