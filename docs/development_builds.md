# Development Builds (JIT on simulators)

DartNative Go has two local-run paths. Pick by target:

| | **`dngo run`** (development build) | **`dngo start`** (Go interpreter) |
| :--- | :--- | :--- |
| Best on | iOS Simulator / Android emulator | Physical devices |
| How code runs | Native Dart **JIT** debug build | AST / Source interpreter inside Go |
| Plugins | Real compiled Dart + FFI — **no bridges** | Only plugins compiled into Go + bridges |
| Attach | DartNative VM service over the **network** | Dev-server HTTP / WebSocket |
| Hot reload | `dn` JIT hot reload | Go declaration-cell / AST reload |

**Why the split?** JIT is faster on simulators. The Go interpreter is faster on
real devices (especially AOT host builds). Custom / unsupported native plugins
that are not bridged into Go still work on a simulator when you ship a
development build.

## Quick start

```sh
# 1. Sync native projects (permissions, bundle ids) if you use dngo.config.dart
dngo prebuild --project=/path/to/my_app

# 2. Boot a simulator or emulator, then:
dngo run --project=/path/to/my_app

# Optional: reuse an existing debug binary and attach over the network
dngo run --project=/path/to/my_app \
  --use-application-binary=build/ios/iphonesimulator/Runner.app
```

`dngo run` shells out to `dn run` in **debug** mode, prefers the first available
simulator/emulator, and keeps the VM service attached so DartNative can continue
JIT hot reload over the network.

## Flags

| Flag | Description |
| :--- | :--- |
| `--project=<path>` | App directory (default: cwd). |
| `-d, --device=<id>` | Pin a device id from `dn devices`. Omit to auto-pick a sim/emulator. |
| `-t, --target=<file>` | Entrypoint passed to `dn run`. |
| `--use-application-binary=<path>` | Fast path: launch a prebuilt debug `.app` / APK and attach. |
| `--host=<ip>` | LAN/NAT address advertised via `DARTNATIVE_DEV_HOST` for tooling. |
| `--dn=<path>` | Override the `dn` binary (`DN_PATH` env also works). |
| `--allow-physical` | Allow physical devices (default refuses them — use `dngo start`). |

## When to use which

- **Custom / unsupported plugins on a simulator** → `dngo run`.
- **Day-to-day guest iteration on a phone** with plugins already in Go →
  `dngo start`.
- **`dngo doctor` warns about unsupported plugins** → follow the tip and switch
  the simulator session to `dngo run`.

## Related

- [CLI Reference](cli.md) — full flag list.
- [Runtime Modes](runtime_modes.md) — AST vs Source *inside* Go.
- [Prebuild](prebuild.md) — native project sync before a development build.
- [Fast run without build](../.cursor/skills/dartnative-mcp/references/fast_run_without_build.md)
  — `useApplicationBinary` freshness rules.
