# Silly benchmark (headless fixture)

The upstream [`Chinmay-KB/dn-silly-benchmark`](https://github.com/Chinmay-KB/dn-silly-benchmark)
app is vendored under `silly_benchmark/` (provenance and local changes in
[`silly_benchmark/VENDORED.md`](../../silly_benchmark/VENDORED.md)). It is the
bouncing-balls benchmark: every ball is a real native view in a `Stack`,
positioned by a `Ticker`, with a HUD that reports frame rate, CPU, RSS and
missed frames.

Where `playground/` proves breadth — every first-party plugin, 43 routes, both
engines — this proves *depth*: a guest that owns its own frame clock and probes
the host process.

Run it with:

```sh
dn test test/silly_benchmark
```

## Upstream PR #1

Upstream [`dn-silly-benchmark#1`](https://github.com/Chinmay-KB/dn-silly-benchmark/pull/1)
("One Stack for all the balls") is applied to `silly_benchmark/`: the balls are
back in one `Stack` and the grouped stacks of 50 are gone. PR #1 targets
DartNative 1.10.1, which fixes the slow view adds those groups worked around;
this repo pins 1.8.0 (1.10.1 is not released here), so high ball counts will
show the slow adds again. The headless suites cover layout and metrics, not
frame rate. Provenance is in
[`silly_benchmark/VENDORED.md`](../../silly_benchmark/VENDORED.md).

## Building an iOS IPA for a phone

[`.github/workflows/ios-ffi.yml`](../../.github/workflows/ios-ffi.yml) builds
**only** the iPhone IPA of this app — no Android build, no Simulator build —
and publishes it to AppDrop so the FFI PR can be installed on a real device.
It runs on manual dispatch, on pushes to `feat/silly-benchmark`, and on pull
requests touching `silly_benchmark/` or `third_party/`. The IPA is also
uploaded as the `dn-silly-benchmark-ipa-<run id>` artifact.

```sh
gh workflow run ios-ffi.yml --ref feat/silly-benchmark
```

### AppDrop link

This workflow reuses the repository's existing `APPDROP_UPDATE_LINK` secret —
the same link the official `dngo` builds update. No extra secret or AppDrop
setup is needed.

That means each benchmark build **replaces** the app on that link
(`com.chinukb.dnSillyBenchmark` instead of `com.beatcodestudio.dngo`). It is
fine while only one person is testing; do not use it alongside a `dngo` build
you expect to keep installed. The branch name is passed as the AppDrop label so
the two kinds of build can be told apart in its history.

The workflow still checks the key against the link before building, so a
misconfigured secret fails in seconds.

## What the suites prove

| Suite | Engine | Tests |
| :--- | :--- | :--- |
| `silly_benchmark_headless_test.dart` | `tom_d4rt_ast` | boot, screen build (HUD + controls + arena), arena layout, metrics clock, ball construction |
| `silly_benchmark_source_test.dart` | `tom_d4rt` | boot, screen build, metrics clock |

`initState` runs before `build`, as in the playground suite, because the screen
starts its metrics there. Each mounted screen is disposed afterwards: the
benchmark starts a `Timer.periodic` and a `Ticker` in `initState`, and a
mounted-but-undisposed screen would keep the test process alive.

## What it exercises that `playground/` does not

### `dart:ffi`

The guest opens `DynamicLibrary.process()` and looks up `clock()` to compute
CPU%:

```dart
final clock = ffi.DynamicLibrary.process()
    .lookupFunction<ffi.Long Function(), int Function()>('clock');
```

Neither engine could load a module importing `dart:ffi` before this fixture
arrived: the interpreter cannot express a *native* function type, so the loader
rejected the library outright. In the source engine that rejection happens at
module load, before the guest's `try`/`catch` can run, so the whole
`bench/metrics.dart` module was unloadable.

`third_party/{tom_d4rt,tom_d4rt_ast}/lib/src/**/stdlib/ffi.dart` fixes it:

- `DynamicLibrary` is bridged for real — `process()`, `open()` and
  `executable()` return the host library.
- `lookupFunction` maps the guest's type argument onto a real
  `lookupFunction<NativeT, DartT>`. The guest's type arrives as a
  `FunctionRuntimeType` with resolved names, so `ffi.Long Function()` is
  recognisable. A fixed signature table covers zero- and one-argument functions
  returning `int` / `double` / `bool` / `void`; anything else throws
  `UnsupportedError` **at call time**, which a guest that guards its FFI use
  (as this one does) simply catches.
- The `dart:ffi` type names a signature can mention (`Long`, `Int32`, `Pointer`,
  `NativeFunction`, …) are registered so annotations and type arguments resolve.

The suites assert CPU% is a real number, not `na`, which proves the lookup
reached the host `clock()` on both engines.

### `ProcessInfo`

`BenchMetrics` reads `ProcessInfo.currentRss` every sample. The `dart:io`
bridge for it was added for the playground's memory readout; here it is
load-bearing for the RSS column, and the suites assert it is non-zero.

### A guest-owned frame clock

`DartNativePerformance.addFrameTimingCallback` + `Timer.periodic` from
`initState`, and `Ticker(callback)..start()` constructed directly rather than
through `TickerProvider`. `BallArena` is the first fixture that does the latter.

## Known limit

`BallArena._tick` guards on `mounted`, and a state mounted outside an element
tree is never mounted, so the headless suites cannot drive the bounce loop.
They cover the ball *factory* (`_newBall` builds a circular native view) and the
metrics pipeline instead. Driving the loop needs a real element tree, which the
harness does not provide; on a device the app runs the loop normally.
