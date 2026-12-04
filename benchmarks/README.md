# Benchmarks

Both benchmarks live here, each as a self-contained sub-project.

| Sub-project | What it measures | Run it |
| :--- | :--- | :--- |
| [`interpreter/`](interpreter/README.md) | **Interpreter throughput.** 22 deterministic workloads (loops, sorting, small calls, JSON) sourced from canonical GitHub Dart benchmarks, compared across native JIT, native AOT, and the DartNative Go AST interpreter (`tom_d4rt_ast`) on JIT and AOT. | `dart run tool/benchmark_interpreter.dart` |
| [`silly_benchmark/`](silly_benchmark/VENDORED.md) | **End-to-end UI frame rate.** The vendored [`dn-silly-benchmark`](https://github.com/Chinmay-KB/dn-silly-benchmark) bouncing-balls app: every ball is a real native view driven by a guest-owned frame clock. | `dngo start --project=benchmarks/silly_benchmark` |

Headless coverage for both is under [`test/benchmarks/`](../test/benchmarks):

```sh
dn test test/benchmarks/interpreter       # checksum parity, JIT vs Go AST
dn test test/benchmarks/silly_benchmark   # boot, render, metrics clock (both engines)
```

Entry points that need the root package's dependencies stay in [`tool/`](../tool):
`benchmark_interpreter.dart` (headless four-engine runner), `benchmark_device_app.dart`
(simulator / physical device app) and `build_device_bench_bundle.dart`.

Architecture notes: [`docs/architecture/benchmarks.md`](../docs/architecture/benchmarks.md).
