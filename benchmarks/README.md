# DartNative Go Interpreter Benchmark Suite

Pure-Dart benchmark suite designed to compare **Dart JIT**, **Dart AOT**, and
**DartNative Go (`tom_d4rt_ast`)** across headless host runs, iOS/Android
simulators, and physical devices using identical workload code.

## Workloads & GitHub Provenance

### 1. Loops & List Operations (`loops_and_lists`)
| Benchmark | Source | What it stresses |
| :--- | :--- | :--- |
| `for_loop` | [`dart-lang/sdk/benchmarks/ForLoop`](https://github.com/dart-lang/sdk/tree/main/benchmarks/ForLoop) | Indexed `for` loop calling `fn(list[i])` over 1,000 ints |
| `for_loop_inline` | `dart-lang/sdk/benchmarks/ForLoop` (inline variant) | Tight 10,000-iteration indexed `for` loop with zero call overhead (`AstFastCompiler` target) |
| `for_in_loop` | [`dart-lang/sdk/benchmarks/ForInLoop`](https://github.com/dart-lang/sdk/tree/main/benchmarks/ForInLoop) | `for (var item in list)` over 1,000 ints |
| `for_each_loop` | [`dart-lang/sdk/benchmarks/ForEachLoop`](https://github.com/dart-lang/sdk/tree/main/benchmarks/ForEachLoop) | `list.forEach(fn)` host→guest callback dispatch |
| `sieve_50k` | Benchmarks Game `nsieve` (Sieve of Eratosthenes) | Nested `for` loops + `List<bool>` indexed reads/writes up to 50,000 |
| `fannkuch_redux_7` | [`hanabi1224/Programming-Language-Benchmarks/bench/algorithm/fannkuch-redux/2.dart`](https://github.com/hanabi1224/Programming-Language-Benchmarks/blob/main/bench/algorithm/fannkuch-redux/2.dart) | 5,040 permutations: nested `do`/`while` + `for` loops, list swaps & reversals |
| `list_ops_pipeline_2k` | [`dart-lang/sdk/benchmarks/ListCopy`](https://github.com/dart-lang/sdk/tree/main/benchmarks/ListCopy) + Iterable pipeline | `List.of` → `.where` → `.map` → `.toList` → `.fold` (closure callbacks) |
| `list_collection_for_2k` | Collection-`for` list literal | `[for (final x in list) ...]` (`AstFastCompiler.tryRunSingleForList` target) |

### 2. Sorting (`sorting`)
| Benchmark | Source | What it stresses |
| :--- | :--- | :--- |
| `quicksort_inplace_2k` | Classic Hoare in-place Quicksort | `while` loops, indexed list swaps, recursive partitioning on 2,000 ints |
| `quicksort_alloc_1k` | [`TheAlgorithms/Dart/sort/quick_Sort.dart`](https://github.com/TheAlgorithms/Dart/blob/master/sort/quick_Sort.dart) | Allocating partition lists (`add`, `addAll`) + recursion on 1,000 ints |
| `list_sort_native_5k` | `dart:core` `List.sort()` | Pure native bridged sort baseline on 5,000 ints |
| `list_sort_custom_2k` | `dart:core` `List.sort((a, b) => a - b)` | Native sort invoking interpreted comparator closure ~22,000 times |

### 3. Frequent Small Function Calls (`small_calls`)
| Benchmark | Source | What it stresses |
| :--- | :--- | :--- |
| `fibonacci_20` | [`hetu-script/benchmark/fib.hts`](https://github.com/hetu-script/hetu-script/blob/master/benchmark/fib.hts) & [`dart-lang/sdk/benchmarks/IsolateFibonacci`](https://github.com/dart-lang/sdk/tree/main/benchmarks/IsolateFibonacci) | Recursive `fib(20)`: 21,891 small function call frames |
| `calls_sync_direct` | [`dart-lang/sdk/benchmarks/Calls/dart/Calls.dart`](https://github.com/dart-lang/sdk/blob/main/benchmarks/Calls/dart/Calls.dart) | 5,000 direct top-level function calls |
| `calls_sync_closure` | `dart-lang/sdk/benchmarks/Calls/dart/Calls.dart` | 5,000 indirect closure/tear-off calls |
| `calls_sync_polymorphic` | `dart-lang/sdk/benchmarks/Calls/dart/Calls.dart` | 5,000 polymorphic instance method dispatches across 3 subclasses |
| `binary_trees_8` | [`hanabi1224/Programming-Language-Benchmarks/bench/algorithm/binarytrees/1.dart`](https://github.com/hanabi1224/Programming-Language-Benchmarks/blob/main/bench/algorithm/binarytrees/1.dart) | Recursive tree construction (`_TreeNode.create`) + recursive `check()` + field reads |
| `richards` | [`dart-lang/sdk/benchmarks/Richards/dart/Richards.dart`](https://github.com/dart-lang/sdk/blob/main/benchmarks/Richards/dart/Richards.dart) | V8/Dart classic OS scheduler: polymorphic OOP dispatch, field updates, linked packets |

### 4. JSON Processing (`json`)
| Benchmark | Source | What it stresses |
| :--- | :--- | :--- |
| `json_decode_native` | [`dart-lang/sdk/benchmarks/EventLoopLatencyJson/dart/json_benchmark.dart`](https://github.com/dart-lang/sdk/blob/main/benchmarks/EventLoopLatencyJson/dart/json_benchmark.dart) | Pure native `jsonDecode()` on ~90 KB nested tree (`dart:convert` bridge) |
| `json_encode_native` | `EventLoopLatencyJson/dart/json_benchmark.dart` | Pure native `jsonEncode()` on ~90 KB decoded graph |
| `json_roundtrip` | `EventLoopLatencyJson` + [`json-serde/1.dart`](https://github.com/hanabi1224/Programming-Language-Benchmarks/blob/main/bench/algorithm/json-serde/1.dart) | `jsonDecode` + `jsonEncode` roundtrip |
| `json_parse_transform` | Realistic API payload pipeline | `jsonDecode` 500 records → interpreted `fromJson` → filter/group/sum → `jsonEncode` |

## Running Headless

### Full JIT vs AOT vs Go-JIT vs Go-AOT Comparison (with persisted logs)
```sh
dart run tool/benchmark_interpreter.dart
```
Persists JSON, CSV, and Markdown logs to `.dart_tool/benchmarks/logs/`.

Compare against a previous baseline after making interpreter optimizations:
```sh
dart run tool/benchmark_interpreter.dart --compare=.dart_tool/benchmarks/logs/latest.json
```

### Headless `dn test` Parity & Smoke Suite
```sh
dn test test/benchmarks/ --reporter expanded
```
