# Contributing to DartNative Go

DartNative Go is a learning environment and a development sandbox for DartNative. It is [MIT](LICENSE) licensed.

Open issues and pull requests on [crazidev/dartnative_go](https://github.com/crazidev/dartnative_go). Keep license keys out of issues, commits, and logs.

## Installation

You need the [DartNative CLI (`dn`)](https://dartpub.dev), a [license](https://dartpub.dev/framework), and Xcode or the Android SDK for the platform you run. The same setup is in [Build from source](README.md#build-from-source).

```sh
git clone https://github.com/crazidev/dartnative_go.git
cd dartnative_go
dn config --license-key dnk_...
dn pub get
dart run tool/install_global.dart
```

Check the tree:

```sh
dn analyze
dn test test/
```

`dn test` is the test runner. Device-only groups skip themselves on the host. See [docs/architecture/testing.md](docs/architecture/testing.md).

## Getting started

Run the shell:

```sh
dn run
```

In a second terminal, serve the example:

```sh
cd example
dngo start
```

Open it from the launcher or the QR code. You only reinstall the shell when native code or bridges change.

Read these before a wide change:

| | |
| :--- | :--- |
| [Architecture](docs/architecture.md) | How the dev server, the sandbox, and the shell fit together |
| [Architecture by feature](docs/architecture/README.md) | Which directory owns which feature |
| [Prebuild](docs/prebuild.md) | App config and plugin `build_config.dart` |

A few rules:

- `lib/src/cli/` is plain Dart. Keep `dart:ui` and DartNative UI out of it.
- Bridges exist for source mode and for bundle mode. Change both.
- `*.b.dart` files are generated. The generator owns them.
- `tom_d4rt` is vendored in `third_party/`. Keep patches small and list them in that package's `pubspec.yaml`.

## Pull requests

Say what changed, why, and how you tested it. If the plugin list or the dev-server protocol changes, update [SUPPORTED_PLUGINS.md](SUPPORTED_PLUGINS.md) with the shell.
