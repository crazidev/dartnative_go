# Contributing to DartNative Go

DartNative Go is a learning environment and a development sandbox for getting started with DartNative. It is [MIT](LICENSE) licensed. Pull requests are welcome for the shell, the CLI, the bridges, plugin coverage, tests, and docs.

Issues and pull requests belong on [crazidev/dartnative_go](https://github.com/crazidev/dartnative_go). Please keep license keys out of issues, commits, and logs.

## Installation

Contributors work from a checkout. The release binaries are the product; this tree is the sandbox.

You need the same toolchain as [Build from source](README.md#build-from-source): the `dn` CLI, a DartNative license, and Xcode or the Android SDK for the platform you run.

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

`dn test` is the test runner. Device-only groups skip themselves on the host. A device run is described in [docs/architecture/testing.md](docs/architecture/testing.md).

Suites live in `test/unit` (pure logic), `test/server` (the dev server), `test/runner` (sandbox flows), and `test/plugins` (one suite per native plugin). The harness is `test/test_lab`. [docs/architecture/testing.md](docs/architecture/testing.md) is the map.

## Getting started

1. **Run the shell** on a device or simulator:

   ```sh
   dn run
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
   | [docs/architecture.md](docs/architecture.md) | How the dev server, the sandbox, and the shell fit together |
   | [docs/architecture/README.md](docs/architecture/README.md) | Which directory owns which feature |
   | [docs/hot_reload.md](docs/hot_reload.md) | How state survives a reload |
   | [ARCHITECTURE.md](ARCHITECTURE.md) | Bridges and the reload pipeline |
   | [docs/prebuild.md](docs/prebuild.md) | App config and plugin `build_config.dart` |

5. **Try the host UI loop.** With the shell already installed, the launcher itself can be developed as a guest:

   ```sh
   cd pkgs/dngo_ui
   dngo start
   ```

   Open that server in the shell. Edits to the launcher hot-reload, and the buttons call the real host API (`discover`, `openProject`, `toggleTheme`, and the rest).

A few agreements keep the tree coherent:

- `lib/src/cli/` runs on the computer as plain Dart. Keep `dart:ui` and DartNative UI out of that tree.
- Guest-facing bridges exist for source mode and for bundle mode (the default). Change both.
- Files named `*.b.dart` are generated. Regenerate them with the bridge tools; the generator owns those files.
- The `tom_d4rt` family is vendored in `third_party/` and path-overridden from the root `pubspec.yaml`. Keep local patches small, and list them in that package's `pubspec.yaml`, so an upstream sync stays mechanical.
- Log through `DartGoLogger`. Status prefixes are ASCII (`[OK]`, `[ERROR]`, `[RELOAD]`).

## Pull requests

Say what changed, why, and how you tested it. Host tests are the baseline. A device or simulator note belongs on anything a person can see. Call out plugin-matrix or dev-server protocol changes explicitly: published apps depend on both, and [SUPPORTED_PLUGINS.md](SUPPORTED_PLUGINS.md) has to move with the shell.
