# Vendored: dn-silly-benchmark

Upstream: <https://github.com/Chinmay-KB/dn-silly-benchmark>
Vendored commit: `5eaec14` (2026-11-28)
Applied upstream PR: [`Chinmay-KB/dn-silly-benchmark#1`](https://github.com/Chinmay-KB/dn-silly-benchmark/pull/1)
("One Stack for all the balls", 2026-11-29)

The bouncing-balls benchmark is kept here as a second headless fixture, beside
`playground/` (now under `benchmarks/silly_benchmark/`): where the playground proves *breadth* (every first-party plugin,
43 routes), this proves *depth* — a guest that keeps its own frame clock alive,
reads `ProcessInfo.currentRss` every 500 ms and calls `clock()` through
`dart:ffi` to compute CPU%.

## Applied upstream changes

PR #1 is applied verbatim (`git apply` from the upstream diff):

| File | Change | Why |
| :--- | :--- | :--- |
| `lib/bench/arena.dart` | balls go back in one `Stack`; the grouped `Stack`s of `BenchController.batch` are gone | DartNative 1.10.1 fixes the slow view adds the groups worked around |
| `README.md` | findings relabelled as 1.10.0 measurements; run instructions now say 1.10.1+ | upstream's wording, numbers unchanged |

**Version caveat:** PR #1 was written for DartNative 1.10.1, which is not
available here (`dn releases` tops out at 1.10.0; this repo pins 1.8.0). On
these versions the slow adds return, so the benchmark will not hold 60 fps at
high ball counts. It was applied anyway for source parity with upstream; the
headless suites exercise layout, not frame rate.

## Changes from upstream

Only what is needed to run it in this repo:

| File | Change | Why |
| :--- | :--- | :--- |
| `pubspec.yaml` | `environment.sdk` widened from `^3.12.0-192.0.dev` to `>=3.9.0 <4.0.0` | match the SDK this repo builds against, so `dn pub get` resolves here |
| `dn_plugins.lock` | rewritten by `dn pub get` (records DartNative 1.8.0) | normal side effect of resolving against the installed SDK |

Outside `lib/bench/arena.dart` (PR #1), `lib/`, `assets/`, `ios/` and
`android/` are untouched.

## Running it

```sh
cd benchmarks/silly_benchmark && dn pub get
dngo start --project=benchmarks/silly_benchmark   # dev server, hot reload
dn test test/benchmarks/silly_benchmark              # headless coverage, both engines
```

Headless coverage lives outside this directory, in
`test/benchmarks/silly_benchmark/` — the app itself stays a faithful copy of upstream.
