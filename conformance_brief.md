# Dart SDK Conformance Triage Brief

- **Baseline:** `3177/3908` passing (`81.29%`), `731` failing
- **Suite scope:** `language`
- **Target filter:** `^(language/(regress|nnbd)/)`
- **Matching fixable failures:** `692`

## Top Remaining Categories in Scope

| Category | Failing | Sample Test IDs |
| :--- | ---: | :--- |
| `regress` | 47 | `language/regress/regress10321_test`, `language/regress/regress13673_test`, `language/regress/regress14242_test` |
| `nnbd` | 44 | `language/nnbd/boolean_conversion/boolean_conversion_strong_test`, `language/nnbd/const/potentially_constant_types_test`, `language/nnbd/constant_null_safety_mode_test` |
| `generic` | 34 | `language/generic/closure_test/01`, `language/generic/closure_test/none`, `language/generic/deep_test` |
| `extension_methods` | 25 | `language/extension_methods/basic_static_extension_test`, `language/extension_methods/extension_operation_in_const_test/none`, `language/extension_methods/null_aware_promotion_test` |
| `unsorted` | 21 | `language/unsorted/bottom_test`, `language/unsorted/callable_runtime_test`, `language/unsorted/checked_method_error_order_test` |
| `function_subtype` | 20 | `language/function_subtype/bound_closure7_test`, `language/function_subtype/call0_test`, `language/function_subtype/call1_test` |
| `dot_shorthands` | 19 | `language/dot_shorthands/constructor/constructor_cascade_test`, `language/dot_shorthands/constructor/constructor_collection_literal_test`, `language/dot_shorthands/equality/equality_context_type_test` |
| `mixin` | 19 | `language/mixin/and_extension_member_test`, `language/mixin/bound_test`, `language/mixin/covariant_mixin_stub_test` |

## Target Failure Details (Focus Here)

### 1. (12 tests) `type '<X>' is not a subtype of type '<X>' of '<X>'`
- `language/nnbd/extreme_bounds/glb_futureor_test` (`failRuntime`) — `.sdk_cache/tests/language/nnbd/extreme_bounds/glb_futureor_test.dart`
- `language/nnbd/static_errors/not_assigned_local_initializer_test/02` (`failRuntime`) — `.sdk_cache/tests/language/nnbd/static_errors/not_assigned_local_initializer_test.dart`
- `language/nnbd/static_errors/not_assigned_local_initializer_test/03` (`failRuntime`) — `.sdk_cache/tests/language/nnbd/static_errors/not_assigned_local_initializer_test.dart`
- `language/nnbd/static_errors/not_assigned_local_initializer_test/05` (`failRuntime`) — `.sdk_cache/tests/language/nnbd/static_errors/not_assigned_local_initializer_test.dart`
- `language/nnbd/static_errors/not_assigned_local_initializer_test/06` (`failRuntime`) — `.sdk_cache/tests/language/nnbd/static_errors/not_assigned_local_initializer_test.dart`
- `language/nnbd/static_errors/not_assigned_local_initializer_test/07` (`failRuntime`) — `.sdk_cache/tests/language/nnbd/static_errors/not_assigned_local_initializer_test.dart`
- _...and 6 more_

### 2. (7 tests) `ExpectException: Expect.isTrue(false) fails.`
- `language/regress/regress13673_test` (`failExpect`) — `.sdk_cache/tests/language/regress/regress13673_test.dart`
- `language/regress/regress179942377_test` (`failExpect`) — `.sdk_cache/tests/language/regress/regress179942377_test.dart`
- `language/regress/regress28341_test` (`failExpect`) — `.sdk_cache/tests/language/regress/regress28341_test.dart`
- `language/regress/regress51910_test` (`failExpect`) — `.sdk_cache/tests/language/regress/regress51910_test.dart`
- `language/regress/regress52243_test` (`failExpect`) — `.sdk_cache/tests/language/regress/regress52243_test.dart`
- `language/nnbd/normalization/future_or_never_normalization_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/normalization/future_or_never_normalization_test.dart`
- _...and 1 more_

### 3. (6 tests) `ExpectException: Expect.throwsTypeError(did not throw) fails.`
- `language/regress/regress31591_test` (`failExpect`) — `.sdk_cache/tests/language/regress/regress31591_test.dart`
- `language/regress/regress34147_test` (`failExpect`) — `.sdk_cache/tests/language/regress/regress34147_test.dart`
- `language/regress/regress40066_test` (`failExpect`) — `.sdk_cache/tests/language/regress/regress40066_test.dart`
- `language/nnbd/never/never_null_assignability_strong_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/never/never_null_assignability_strong_test.dart`
- `language/nnbd/required_named_parameters/required_named_args_strong_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/required_named_parameters/required_named_args_strong_test.dart`
- `language/nnbd/subtyping/type_casts_strong_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/subtyping/type_casts_strong_test.dart`

### 4. (4 tests) `ExpectException: Expect.isFalse(true) fails.`
- `language/regress/regress24567_test` (`failExpect`) — `.sdk_cache/tests/language/regress/regress24567_test.dart`
- `language/regress/regress31436_test` (`failExpect`) — `.sdk_cache/tests/language/regress/regress31436_test.dart`
- `language/nnbd/subtyping/function_type_bounds_strong_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/subtyping/function_type_bounds_strong_test.dart`
- `language/nnbd/type_object/equality_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/type_object/equality_test.dart`

### 5. (3 tests) `ExpectException: Expect.notEquals(unexpected: <Function>, actual: <Function>) fails.`
- `language/nnbd/subtyping/function_type_required_params_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/subtyping/function_type_required_params_test.dart`
- `language/nnbd/type_equality/function_type_equality_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/type_equality/function_type_equality_test.dart`
- `language/nnbd/type_equality/generic_function_type_equality_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/type_equality/generic_function_type_equality_test.dart`

### 6. (2 tests) `ExpectException: Expect.equals(expected: <false>, actual: <true>) fails.`
- `language/nnbd/constant_null_safety_mode_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/constant_null_safety_mode_test.dart`
- `language/nnbd/subtyping/function_type_bounds_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/subtyping/function_type_bounds_test.dart`

### 7. (2 tests) `ExpectException: Expect.notType(<[null]> is! List) fails.`
- `language/nnbd/subtyping/future_or_nullable_not_subtype_of_object_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/subtyping/future_or_nullable_not_subtype_of_object_test.dart`
- `language/nnbd/syntax/nullable_type_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/syntax/nullable_type_test.dart`

### 8. (2 tests) `ExpectException: Expect.throws(did not throw) fails.`
- `language/nnbd/late/generic_covariant_instance_field_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/late/generic_covariant_instance_field_test.dart`
- `language/nnbd/syntax/late_modifier_global_var_test` (`failExpect`) — `.sdk_cache/tests/language/nnbd/syntax/late_modifier_global_var_test.dart`

### 9. (2 tests) `Runtime Error: Constructor execution error for '<X>': Type '<X>' not found for instantiation.`
- `language/regress/regress21957_float32x4_test` (`failRuntime`) — `.sdk_cache/tests/language/regress/regress21957_float32x4_test.dart`
- `language/regress/regress21957_float64x2_test` (`failRuntime`) — `.sdk_cache/tests/language/regress/regress21957_float64x2_test.dart`

### 10. (2 tests) `Runtime Error: Instance of '<X>' has a non-callable member named '<X>'.`
- `language/regress/regress30121_test` (`failRuntime`) — `.sdk_cache/tests/language/regress/regress30121_test.dart`
- `language/regress/regress36084_test` (`failRuntime`) — `.sdk_cache/tests/language/regress/regress36084_test.dart`

### 11. (2 tests) `Runtime Error: LateInitializationError: Late final variable '<X>' has already been assigned.`
- `language/regress/regress28268_test/none` (`failRuntime`) — `.sdk_cache/tests/language/regress/regress28268_test.dart`
- `language/nnbd/syntax/late_modifier_final_field_test` (`failRuntime`) — `.sdk_cache/tests/language/nnbd/syntax/late_modifier_final_field_test.dart`

### 12. (2 tests) `Runtime Error: Native error during static bridged method call '<X>' on Expect: ExpectException: Expect.isTrue(false) fails.`
- `language/regress/regress28498_test` (`failExpect`) — `.sdk_cache/tests/language/regress/regress28498_test.dart`
- `language/regress/regress30339_test` (`failExpect`) — `.sdk_cache/tests/language/regress/regress30339_test.dart`

## Fast Iteration Commands (run inside `tool/dart_conformance/`)

```bash
dart run bin/run_conformance.dart --suite language --filter "^(language/(regress|nnbd)/)" -v
# Cross-check failures against host Dart VM:
dart run bin/run_conformance.dart --suite language --filter "^(language/(regress|nnbd)/)" --diff failures -v
# Fast harness self-test (~2s):
dart test test/conformance_harness_test.dart
```
