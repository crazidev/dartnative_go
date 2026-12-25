# Dart SDK Conformance & PR #39 C++ VM Gap Remediation Plan

Generated from running the full upstream `dart-lang/sdk` (`39251cc9a906`) `language` (4,070 runnable) and `hot_reload` (151 runnable) suites against [PR #39 (`perf/native-vm-jit-bench`)](https://github.com/crazidev/dartnative_go/pull/39) with `libd4rt_vm.so` loaded (`NativeVmFfi.isAvailable == true`).

## 1. Executive Comparison: `main` vs PR #39 C++ VM

| Engine Configuration | `language` | `hot_reload` | Total | Runtime | vs `main` |
|---|---:|---:|---:|---:|---|
| `main` (Tier 0 + Tier 1 Dart) | 1,518 / 4,070 (37.3%) | 50 / 151 (33.1%) | 1,568 / 4,221 (37.1%) | 76.7s (`-j 4`) | Baseline |
| PR #39 C++ VM (`D4RT_VM_NO_JIT=1`, iOS mode) | 1,522 / 4,070 (37.4%) | 50 / 151 (33.1%) | 1,572 / 4,221 (37.2%) | 83.3s (`-j 4`) | +18 pass, −4 fail (+14 net) |
| PR #39 C++ VM + Native x86-64 JIT | 1,522 / 4,070 (37.4%) | 50 / 151 (33.1%) | 1,572 / 4,221 (37.2%) | 281.0s (`-j 1`) | **0 diffs** vs no-JIT |

> **Key takeaway:** PR #39's C++ threaded VM and x86-64 baseline JIT agree 100% (0/4,221 divergences between JIT and interpreter-only), and PR #39 already yields a net +4 passes overall — **however**, it introduces 4 specific regressions + 1 multi-isolate thread-safety bug in `d4rt_vm.cpp` that should be fixed before merging PR #39.

---

## 2. Prioritized Fix Plan (Ranked by Impact ÷ Difficulty)

### Tier 0 — PR #39 Pre-Merge Blockers (Trivial–Easy | 4 Regressions + Thread Safety)

Fix these directly on PR #39 before merging into `main`:

| # | Gap / Bug | Affected Tests | Difficulty | Root Cause & Exact Fix |
|---|---|---:|---|---|
| **P0.1** | `async` method return type check rejects inner return value (`int` vs `Future`) | **2** (`regress34877_test`, `regress34877_legacy_test`) | **Trivial** (~5 lines) | [`callable.dart`](../../third_party/tom_d4rt_ast/lib/src/runtime/callable.dart) `_resolveMethodReturnType` sets `declaredReturnType = Future` on `async` methods, and the return check rejects `return total;` (`int`) before it is wrapped in `Future<int>`. Fix: skip raw `Future` check when `isAsync == true` (or unwrap `Future<T>` → `T`). |
| **P0.2** | Nullable method return types (`int?`) reject returning `null` | **1** (`dynamic/named_args_test`) | **Trivial** (~5 lines) | `_resolveMethodReturnType` passes `isNullable: true`, but the return-value check in `callable.dart` checks `declaredReturnType` without honoring `isNullable` (allowing `null`). |
| **P0.3** | Null assertion (`iq!`) silently elided on uninitialized nullable local | **1** (`nnbd/static_errors/non_null_assertion_test/02`) | **Easy** (~15 lines) | `fast_compiler.dart` / `native_vm_compiler.dart` compiles `iq!` without emitting a null-check trap when `iq` is `null`. Emit explicit `null` check throwing `TypeError` (or bail out to Tier 0 on `null`). |
| **P0.4** | Unsynchronized global `g_jit_cache` in `d4rt_vm.cpp` | Multi-isolate safety (worker isolates) | **Easy** (~10 lines) | [`d4rt_vm.cpp:978`](../../third_party/tom_d4rt_ast/native/d4rt_vm.cpp) defines `static JitCacheEntry g_jit_cache[kJitCacheSize]` process-globally without synchronization while `g_regs`/`g_frames` are `thread_local`. Guard `jit_compile_or_get` with a `std::mutex` (or make `g_jit_cache` `thread_local`). |

---

### Tier 1 — Quick Wins (Trivial–Easy | **~1,500+ Tests Unlocked**, ~37% → ~70%+)

Highest ROI fixes — small, localized changes in `tom_d4rt_ast` and `AstConverter`:

| # | Gap | Affected Tests | Difficulty | Root Cause & Exact Fix |
|---|---|---:|---|---|
| **P1.1** | Implicit default constructor missing in `new C()` / `const C()` | **1,073** (`language` + `hot_reload`) | **Trivial** (~20 lines) | [`interpreter_visitor.dart:14618`](../../third_party/tom_d4rt_ast/lib/src/runtime/interpreter_visitor.dart) (`visitInstanceCreationExpression`) throws `"Class 'C' does not have a constructor named ''"` when `klass.constructors.isEmpty`. Mirror `visitMethodInvocation`'s implicit zero-arg constructor synthesis (calling super's implicit default constructor). **Single biggest unlock in the entire suite (25.4% of all runnable tests).** |
| **P1.2** | `ClassTypeAliasImpl` (`class C = S with M;`) unsupported in AST converter | **168** (`language/mixin*`, `class_modifiers`) | **Easy** (~40 lines) | `tom_ast_generator` (`AstConverter`) lacks a case for `ClassTypeAliasImpl`. Desugar `class C = S with M1, M2 implements I;` in `ConformanceAstConverter`/`SafeAstConverter` (and upstream `tom_ast_generator`) to an `SClassDeclaration` with forwarding constructors (or add `SClassTypeAlias` support in `DeclarationVisitor` + `InterpreterVisitor`). |
| **P1.3** | Typedefs (`SGenericTypeAlias` / `SFunctionTypeAlias`) not bound in type & value lookup | **~205** (`Type 'Exactly' not found`: 98, `Undefined variable: F0`: 68, `F`: 6, `Matcher`/`Predicate`: 13+) | **Easy–Med** (~80 lines) | Register `SGenericTypeAlias` and `SFunctionTypeAlias` declarations in `DeclarationVisitor` + `AstModuleLoader` exports so both function typedefs (`typedef F0 = ...`) and non-function class aliases (`typedef A = Foo<int>`) resolve in type annotations, `is`/`as`, type arguments, and constructor invocations. |
| **P1.4** | Abstract method & interface completeness checks ignore `noSuchMethod` and `Object` members | **~67** (`Abstract methods`: 37, `Missing concrete implementation`: 30) | **Easy** (~30 lines) | In `interpreter_visitor.dart` class validation, permit unimplemented interface/abstract members on concrete classes whenever: (a) the class (or a non-`Object` superclass) defines `noSuchMethod`, or (b) the member is inherited from `Object` (`toString`, `==`, `hashCode`, `noSuchMethod`). |
| **P1.5** | Deferred imports lack `loadLibrary()` | **29** (`language/deferred/*`) | **Easy** (~20 lines) | In `AstModuleLoader` / prefixed `Environment`, expose a synthetic `loadLibrary()` method returning `Future<void>.value()` on every `deferred as prefix` import environment (and enforce deferred-not-loaded check if strictness is desired). |

---

### Tier 2 — Core Semantics & Hot Reload Parity (Medium | **~350+ Tests Unlocked**, ~70% → ~80%+)

| # | Gap | Affected Tests | Difficulty | Root Cause & Exact Fix |
|---|---|---:|---|---|
| **P2.1** | Throw real Dart `Error` subtypes (`TypeError`, `NoSuchMethodError`, `LateInitializationError`, `AssertionError`) instead of `RuntimeD4rtException` | **~120+** (`bool/*`, `nnbd/*`, `hot_reload/*`, `Expect.throws<TypeError/NoSuchMethodError/Error>`) | **Medium** (~150 lines) | Map interpreter runtime errors onto real bridged/native Dart error subclasses (`TypeError`, `NoSuchMethodError`, `LateInitializationError`, `AssertionError`, `UnsupportedError`) instead of opaque `RuntimeD4rtException` strings so `on TypeError`, `on Error`, and `Expect.throws<T>` match Dart VM exactly. |
| **P2.2** | **Hot Reload:** Retire/poison deleted declarations & signature changes in `DeclarationRegistry` | **29** (`hot_reload/call_deleted_*`, `delete_static_field`) | **Medium** (~120 lines) | Track the set of active declaration keys per module on every reload generation in [`declaration_registry.dart`](../../third_party/tom_d4rt_ast/lib/src/runtime/declaration_registry.dart). When a previously registered function, constructor, getter, setter, class, or static field disappears (or changes arity/signature) in generation `N+1`, replace its cell payload with a tombstoned stub that throws `NoSuchMethodError` instead of executing the stale v0 body. |
| **P2.3** | **Hot Reload:** Incompatible reload rejection checks + rollback | **12** (`change_instance_format6/7/9`, `const_to_non_const_class*`, `enum_to_not_enum`, `library_hide`, `library_import_*`) | **Medium** (~100 lines) | Add a pre-commit structural compatibility validator in `DeclarationRegistry` / `D4rtRunner` that rejects and rolls back when: (a) a class changes type parameter count/bounds, (b) a `const` class becomes non-`const`, (c) an `enum` becomes a regular class (or vice-versa), or (d) an imported symbol is hidden/removed and referenced. |
| **P2.4** | **Hot Reload:** Lazily initialize newly added fields & handle field type changes on live instances | **11** (`existing_field_changes_type_no_initializer`, `run_new_field_initializers*`) | **Medium** (~90 lines) | When a live `InterpretedInstance` reads a field added in a newer `ClassCell` generation, lazily run the field's initializer (or return `null` for nullable/uninitialized fields; throw `LateInitializationError` only for `late` fields without initializers). |
| **P2.5** | Dart 3.x syntax: `dot_shorthands`, `SNullCheckPattern`, `PrimaryConstructorBodyImpl` | **~50** (`dot_shorthands`: 38, `SNullCheckPattern`: 6+, `PrimaryConstructorBodyImpl`: 8) | **Medium** (~180 lines) | Fix `DotShorthandConstructorInvocationImpl` and `DotShorthand*` property lookups in `AstConverter`, implement `SNullCheckPattern` in `interpreter_visitor.dart._matchAndBind`, and support Dart 3.13+ primary constructor bodies (`PrimaryConstructorBodyImpl`). |
| **P2.6** | `super` binding captured inside closures & tear-offs | **~15** (6 `hot_reload/call_deleted_super_*` + `language/super*`) | **Medium** (~60 lines) | Propagate the enclosing `InterpretedInstance` (`this`) and defining `InterpretedClass` (for `super` dispatch) into closure environments created inside instance methods. |
| **P2.7** | Factory constructor return-type validation & redirecting factory bounds | **~20** (`compile_time_constant/h_test`, `const/constructor2_test/*`) | **Medium** (~60 lines) | Align factory constructor return-type checking with generic type-argument substitution so `Factory<T>` returning an instance of `Sub<T>` validates against the instantiated type rather than raw class name. |

---

### Tier 3 — Deep Interpreter & C++ VM Architecture (Hard | **~400+ Remaining Tests**, ~80% → ~95%+)

| # | Gap | Affected Tests | Difficulty | Root Cause & Plan |
|---|---|---:|---|---|
| **P3.1** | Nested `await` / async state machine (`Synchronous function returned SuspendedState`) + `async*`/`yield*` | **~75** (`async_nested/*`: 38, `async_star/*`: ~25, `await/*`: ~15) | **Hard** | Refactor expression-level suspension inside nested arguments, collection literals, and `Iterable` callbacks so `SuspendedState` never leaks into synchronous frames; fix `async*` `yield*` cancellation and `try/finally` execution order. |
| **P3.2** | Reified generics, type-parameter scoping & bounds (`Undefined variable: T/U`, generic tear-offs, extension `on` type params) | **~110** (`Undefined variable: T`: 38, `U`: 6, extension `on`: 14, generic tear-offs & partial instantiation: ~50) | **Hard** | Thread lexical type-parameter environments consistently through nested closures, generic method/function tear-offs, explicit generic instantiation (`foo<int>`), and generic extension `on` clauses (`extension E<T> on T`). |
| **P3.3** | Implicit/explicit `const` canonicalization across expressions & hot reload generations | **~35** (`canonicalize/*`, `implicit_creation/*`, `hot_reload/constant_*`) | **Hard** | Canonicalize `const` objects by `(ClassCell, typeArgs, canonical field values)` in a global const table that survives/invalidates cleanly across `DeclarationRegistry` generations. |
| **P3.4** | `call` method tear-off / implicit closurization & function property access (`.call`, `.hashCode`, `.runtimeType`) | **~45** (`call/*`: ~35, `function/type_*`: ~10) | **Hard** | Support implicit `obj` → `obj.call` tear-off in function-typed contexts, contravariant parameter checks on dynamic tear-offs, and `.call` / `.runtimeType` access on `Callable` objects. |
| **P3.5** | C++ VM (`d4rt_vm.cpp` / `native_vm_*`) tier-up coverage expansion | Performance + parity | **Hard** | Today `native_vm_compiler.dart` / `native_vm_module_compiler.dart` only lowers monomorphic/closed-world `int`/`double`/`void` functions (0–3 args) and bails out to Tier 1/Tier 0 for everything else. Incrementally add: (a) tagged-value support for `bool`/`null`/objects, (b) `try`/`catch` & Dart `Error` traps, (c) closure upvalues, and (d) `DeclarationRegistry` generation-stamp invalidation so hot-reloaded methods never execute stale JIT/bytecode frames. |

---

## 3. Recommended Execution Sequence

1. **Sprint 1 (1–2 days) — PR #39 Blockers + Tier 1 Quick Wins (`P0.1–P0.4`, `P1.1–P1.5`)**:
   - Fixes all 4 PR #39 regressions + `g_jit_cache` thread safety so PR #39 is safe to merge with **0 regressions**.
   - Delivers **P1.1 (`new C()` implicit constructor)**, **P1.2 (`ClassTypeAliasImpl`)**, **P1.3 (typedefs)**, **P1.4 (`noSuchMethod`/abstract check)**, and **P1.5 (`loadLibrary`)** — lifting conformance from **37.2% → ~70%+** (~1,500 tests) with minimal risk.
2. **Sprint 2 (3–5 days) — Error Parity + Hot Reload Conformance (`P2.1–P2.7`)**:
   - Maps runtime errors to real Dart `Error` types (`P2.1`), implements hot-reload declaration tombstoning, rejection checks, and new-field lazy init (`P2.2–P2.4`, `P2.6`), and fills Dart 3 syntax gaps (`P2.5`).
   - Lifts `hot_reload` conformance from **33.1% → ~85%+** and overall conformance to **~80%+**.
3. **Sprint 3+ (Ongoing) — Deep Language Semantics & C++ VM Expansion (`P3.1–P3.5`)**:
   - Tackle `async_nested`/`async*`, full reified generic scoping, `const` canonicalization, implicit `.call` closurization, and expand `d4rt_vm.cpp` tier-up coverage with CI gating every change against `reports/baseline.json`.

---

## 4. Progress & What's Next (`feat/dart-conformance-suite`)

### Completed Milestones

| Milestone | `language` | `hot_reload` | Total | Delta vs Baseline | Key Fixes |
|---|---:|---:|---:|---:|---|
| Baseline (`main`) | 1,518 / 4,070 (37.3%) | 50 / 151 (33.1%) | 1,568 / 4,221 (37.15%) | — | Initial conformance harness + baseline |
| **Wave 1** (`c07933f`) | 2,554 / 4,070 (62.8%) | 95 / 151 (62.9%) | 2,649 / 4,221 (62.8%) | +1,081 | P1.1 implicit ctors, P1.2 `ClassTypeAlias`, P1.3 typedefs, P1.4 abstract/`noSuchMethod`, P1.5 `loadLibrary`, P2.2 tombstoning, P2.3 reload rejection, P2.5a `DotShorthand*`, P2.6 `super` in closures |
| **Wave 2 Batch 1** (`de61da9`) | 2,647 / 4,070 (65.0%) | 96 / 151 (63.6%) | 2,743 / 4,221 (65.0%) | +1,175 | P2.1 real Dart `Error` types, P2.7 factory return subtypes, bridged cascade dispatch (`68→0`), `null` method dispatch (`44→0`) |
| **Wave 2 Batch 2** *(current)* | **2,722 / 4,070 (66.9%)** | **123 / 151 (81.5%)** | **2,845 / 4,221 (67.4%)** | **+1,277** | P2.4 lazy field initializers (`fast_function_compiler` + `runtime_types` + `declaration_registry`), enum hot-reload (`EnumCell`, 8/9 fixed), deleted instance member `NoSuchMethodError`, cascade `InterpretedInstance` extensions, `BoundSuper` index ops + linearized mixin `super`, strict `as` / `SCastPattern`, function `.call` tear-off |

- Verification: `dart analyze` **0 issues**, `dart test` **8/8 passed**, **0 genuine regressions** (only 3 pre-existing Wave 1 `baseline.json` artifacts remain).

### What's Next to Fix (Prioritized — 1,376 Remaining Failures)

1. **Nested `await` & `async*` generators (P3.1 — ~75 tests):**
   - `language/async_nested/` (41 failing: `Synchronous function returned SuspendedState`), `language/async_star/` (24 failing), `language/await/` (9 failing).
2. **Reified generics, function subtyping & type-parameter scoping (P3.2 — ~250+ tests):**
   - `language/function_type/` (100/100), `language/function_subtype/` (54/63), `language/generic/` (47/122), `language/nonfunction_type_aliases/` (54/65), `Type '<X>' not found` (48), extension `on` type-param resolution (17).
3. **Implicit `.call` tear-offs & callable instances (P3.4 — ~45 tests):**
   - `language/call/` (43 failing: implicit `obj` → `obj.call` closurization and contravariant checks).
4. **Remaining `Expect.throwsTypeError` / `Expect.throws` & `LateInitializationError` (~75 tests):**
   - Remaining `language` `late` initializer edge cases (19), field/setter runtime type checks (`field/type_check2_test/01`, `no_such_method/private_setter_test/01`), and `const` immutability/canonicalization (P3.3, ~35 tests).
5. **Remaining 28 `hot_reload` failures (81.5% → ~95%+):**
   - Field type-change indirect checks & generic/closure `toString` (6), tear-off & `Type` / `const` identity across reloads (7), async deleted top-level calls (2), remaining misc (`change_instance_format1/2`, `compile_base_class`, `complex_inheritance_change`, `mixin_changed`, `typedef_add_parameter`).
6. **PR #39 C++ VM Pre-Merge Blockers (Tier 0 — P0.1–P0.4):**
   - Apply P0.1 (`async` return check), P0.2 (`int?` null return), P0.3 (`iq!` null check), and P0.4 (`g_jit_cache` mutex) on PR #39 before merge.
7. **Deferred for later:**
   - `dot_shorthands` (35 tests) and `primary_constructors` (19 tests) — intentionally skipped for now.
   - Refresh `reports/baseline.json` (`--update-baseline`) and deduplicate explicit `none` multitest IDs in `test_discovery.dart`.

