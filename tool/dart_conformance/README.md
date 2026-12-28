# Dart SDK Conformance Suite (`language` & `hot_reload`)

Runs the official upstream [`dart-lang/sdk`](https://github.com/dart-lang/sdk/tree/main/tests)
**`tests/language`** (~4,300 tests) and **`tests/hot_reload`** (172 tests) suites directly against
DartNative Go's vendored AST interpreter (`third_party/tom_d4rt_ast`), with optional differential
comparison against the host `dart` VM and baseline regression tracking.

## Quick Start

```sh
cd tool/dart_conformance

# 1. Install pure-Dart dependencies (no dart:ui / dn SDK required)
dart pub get

# 2. Fetch the pinned dart-lang/sdk test checkout into .sdk_cache/ (gitignored)
dart run bin/sync_sdk_tests.dart

# 3. Run harness self-tests
dart test test/conformance_harness_test.dart

# 4. Run full language + hot_reload suite and verify zero regressions vs baseline
dart run bin/run_conformance.dart --suite all --check-baseline
```

## Common Commands

```sh
# Hot reload suite only (fast, ~5s)
dart run bin/run_conformance.dart --suite hot_reload -v

# Specific language category (regex filter on test ID)
dart run bin/run_conformance.dart --suite language --filter "^language/(closure|patterns|records)/"

# Differential verification against the host `dart` VM
dart run bin/run_conformance.dart --suite language --filter "^language/bool/" --diff all

# Cross-check only interpreter failures against the host `dart` VM
dart run bin/run_conformance.dart --suite language --filter "^language/async/" --diff failures

# Update reports/baseline.json and reports/REPORT.md after fixing interpreter bugs
dart run bin/run_conformance.dart --suite all --update-baseline --report-md reports/REPORT.md

# Run via package:test
CONFORMANCE_SUITE=hot_reload dart test test/dart_sdk_suite_test.dart

# Bump pinned dart-lang/sdk commit
dart run bin/sync_sdk_tests.dart --update
```

## How It Works

- **Pinned sparse checkout (`sdk_pin.json` + `bin/sync_sdk_tests.dart`)**: Clones only
  `tests/language`, `tests/hot_reload`, `pkg/expect`, `pkg/async_helper`, and `pkg/meta` at a
  pinned commit into `.sdk_cache/` (gitignored) so git stays lean and runs stay reproducible.
- **Native-speed test shims (`lib/src/shims/`)**:
  - `expect_bridge.dart`: Native bridges for `package:expect/expect.dart`,
    `package:expect/async_helper.dart`, `package:async_helper/async_helper.dart`,
    `package:expect/variations.dart`, `package:expect/config.dart`, and `package:meta/meta.dart`,
    with interpreted `operator ==` and `RuntimeType` support plus `AsyncTestTracker`.
  - `reload_test_bridge.dart`: Native bridge for `package:reload_test/reload_test_utils.dart`
    (`hotReload()`, `hotReload(expectRejection: true)`, `hotRestart()`, `hotReloadGeneration`)
    that compiles generation `N+1` into an `AstBundle` and applies it to the live `D4rtRunner` +
    `DeclarationRegistry` while `main()` stays suspended at `await hotReload()`.
  - Pure-Dart helper libraries (`package:expect/static_type_helper.dart`, `minitest.dart`,
    `async_minitest.dart`) are parsed once per worker isolate and cached in memory.
- **Supervisor isolate pool (`parallel_executor.dart`)**: Runs tests concurrently across worker
  isolates with a hard supervisor watchdog that kills and respawns any worker caught in a
  synchronous infinite loop or stack overflow.
- **Differential VM runner (`vm_diff_runner.dart`)**: Runs tests against the host `dart` VM with a
  synthesized `package_config.json` to separate true interpreter gaps (`interpreterGap`) from
  tests that also fail on the host Dart SDK (`matchFail`).
- **Reports & CI gating (`reports/baseline.json`, `reports/REPORT.md`)**: Tracks exact per-test
  outcomes and clusters failures by normalized error signature. `.github/workflows/dart-conformance.yml`
  runs on changes to `third_party/tom_d4rt_ast/` or `tool/dart_conformance/` and fails if any
  previously passing test regresses.
