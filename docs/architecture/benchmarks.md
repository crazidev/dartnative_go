# Benchmarks and interpreter performance

Two complementary benchmarks live under [`benchmarks/`](../../benchmarks), each in its
own sub-project. Together they cover the interpreter from a micro level (isolated
workloads with exact checksums) to a macro level (a real native UI at 1,000+ views).

| | [`benchmarks/interpreter`](../../benchmarks/interpreter/README.md) | [`benchmarks/silly_benchmark`](../../benchmarks/silly_benchmark/VENDORED.md) |
| :--- | :--- | :--- |
| Scope | 22 pure-Dart workloads | Bouncing-balls UI app (vendored upstream) |
| Metric | Median time per `run()`, Go ÷ native | Frames per second, CPU, RSS, missed frames |
| Correctness | Deterministic checksum per workload, asserted equal across engines | Headless boot / render / metrics tests on both engines |
| Engines | Native JIT, native AOT, Go (AST on JIT), Go (AST on AOT) | Go AST interpreter driving native views |
| Targets | Headless host, iOS Simulator, physical device | Simulator, physical device |

## Interpreter benchmark

Workloads are taken from canonical sources (`dart-lang/sdk/benchmarks`,
Benchmarks Game, `hanabi1224/Programming-Language-Benchmarks`) and are grouped into
loops and lists, sorting, frequent small calls (Fibonacci, Calls, BinaryTrees,
Richards) and JSON. The harness warms up, auto-calibrates the batch size and verifies
that every engine returns the identical checksum before any timing is trusted.

```sh
dart run tool/benchmark_interpreter.dart                       # headless, four engines
dart run tool/benchmark_interpreter.dart --compare=<json>      # delta against a baseline
dn run -t tool/benchmark_device_app.dart -d <device> --profile # physical device, AOT
```

Logs (JSON, CSV, Markdown) are written to `.dart_tool/benchmarks/logs/`. Regenerate the
embedded bundle used by the device app with `dart run tool/build_device_bench_bundle.dart`.

### Results

Go-AOT ÷ native AOT, geometric mean over the 22 workloads, checksums identical everywhere:

| Environment | Before | After |
| :--- | ---: | ---: |
| Headless host (macOS) | 317.0x | **11.1x – 12.6x** |
| Suite wall time, Go-AOT | 64.3 s | **7.6 – 8.1 s** (native AOT: 7.3 s) |
| iPhone, iOS 27.0 (`--profile`, Go-AOT ÷ AOT) | – | **12.9x** (AST decode 11.9 ms) |
| iPhone 17 Pro Simulator (`--debug`, Go-JIT ÷ JIT) | – | **11.6x** |

| Category (headless, Go-AOT ÷ AOT) | Before | After |
| :--- | ---: | ---: |
| `json` | 2.2x | 1.0x – 1.7x |
| `sorting` | 91.7x | 5.5x – 5.8x |
| `loops_and_lists` | 530.8x | 19.6x – 20.2x |
| `small_calls` | 9,881x | 41x – 42x |

## Interpreter optimizations

All changes are general-purpose and live in `third_party/tom_d4rt_ast`. None is keyed
to a benchmark, and every inline cache is guarded so bridges, hot reload and Dart
semantics are preserved.

- **Closure compiler** (`fast_compiler.dart`, `fast_function_compiler.dart`).
  Eligible hot loops and whole synchronous functions are compiled once, cached per
  hot-reload-safe `FunctionCode`, into native closures over flat slot frames. Frames
  are pooled by recursion depth, calls bypass argument lists via `invoke0..3`, and
  instance calls use a four-entry polymorphic inline cache.
- **Hidden-class field slots** (`runtime_types.dart`). Instance fields are stored in
  dense arrays with monomorphic inline caches; simple classes are constructed without
  an intermediate environment.
- **Zero-throw control flow** (`interpreter_visitor.dart`, `callable.dart`).
  `return`, `break` and `continue` no longer unwind through exceptions outside
  `try` / `switch` / labeled / async scopes, and `this` lookup no longer relies on a
  caught exception.
- **Superinstructions.** Fused integer `for` loops with hoisted limits and steps,
  operand-folded arithmetic and comparisons, fused `list[i]` reads and writes,
  expression-body reduction for pure `return` trees, and typed `List<T>.filled` / `of`.
- **Cheaper type checks.** Integer type tags for parameter and return checks,
  pre-filled immutable outer bindings, and caches for `late` fields and `static const`
  values.
- **Callback trampolines** (`stdlib/core/list.dart`, `iterable.dart`). `forEach`,
  `sort`, `map`, `where` and `fold` invoke compiled callbacks directly.
- **Bridge fast paths** (`ast_fast_widget_ctors.dart`, `ast_chunked_stack_bridge.dart`,
  `d4.dart`). Zero-map constructors for hot widgets, int-to-double promotion without
  thrown `TypeError`s, and transparent chunking of very large positioned `Stack`s.

Safety properties preserved: bridged instances and enums are unwrapped exactly as in
the interpreter, generic-constructor overrides are honoured, and every inline cache
is invalidated when a `FunctionCell` is swapped by hot reload.

## Silly benchmark

See [silly-benchmark.md](silly-benchmark.md) for the fixture, its `dart:ffi` bridge and
what the headless suites prove. On a release build on an iPhone 13 Pro the app
averages **118 fps with 1,400 balls**. On the iPhone 17 Pro Simulator (JIT) profiling
at 500 balls took the interpreter from about 250 ms to 3.4 ms per frame
(2 fps to 48 – 53 fps).
