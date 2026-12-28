# Dart SDK Conformance Report (`tom_d4rt_ast`)

- **Upstream `dart-lang/sdk` commit:** `39251cc9a906`
- **Host Dart SDK:** `3.14.0`
- **Run duration:** `83.3s`
- **Generated (UTC):** `2026-12-25T10:48:18.806596Z`

## Summary

| Suite | Executed | Pass | Pass % | Compile Fail | Expect Fail | Runtime Fail | Reload Fail | Timeout | Skipped (Static / Unsup) |
|-------|---------:|-----:|-------:|-------------:|------------:|-------------:|------------:|--------:|-------------------------:|
| `language` | 4070 | 1522 | **37.4%** | 217 | 343 | 1979 | 0 | 9 | 3924 (3744 / 180) |
| `hot_reload` | 151 | 50 | **33.1%** | 0 | 51 | 38 | 12 | 0 | 21 (0 / 21) |
| **Total** | **4221** | **1572** | **37.2%** | 217 | 394 | 2017 | 12 | 9 | 3945 (3744 / 201) |

## Baseline Diff

- **Regressions (pass → fail):** 5
- **Improvements (fail → pass):** 18
- **Added:** 0
- **Removed:** 0

### Regressions

- `language/dynamic/named_args_test` (`failRuntime`): Runtime Error: A value of type '<X>' can'<X>'test'<X>'int'.
- `language/identifier/known_usage_test/none` (`failRuntime`): Runtime Error: Undefined variable: async
- `language/nnbd/static_errors/non_null_assertion_test/02` (`failExpect`): Expected runtime error, but test completed without throwing.
- `language/regress/regress34877_legacy_test` (`failRuntime`): Runtime Error: A value of type '<X>' can'<X>'stuff'<X>'Future'.
- `language/regress/regress34877_test` (`failRuntime`): Runtime Error: A value of type '<X>' can'<X>'stuff'<X>'Future'.

### Improvements

- `language/constructor/name_test/none`
- `language/map/literal11_test/none`
- `language/mixin_declaration/mixin_declaration_invalid_usage_test/none`
- `language/nnbd/static_errors/not_assigned_local_if_then_else_else_test/none`
- `language/nnbd/static_errors/not_assigned_local_if_then_else_then_test/none`
- `language/nnbd/static_errors/not_assigned_local_if_then_test/none`
- `language/nnbd/static_errors/not_assigned_local_while_true_break_before_test/none`
- `language/nnbd/type_promotion/assignment_test/none`
- `language/nonfunction_type_aliases/infer_aliased_redirecting_factory_invocation_02_test`
- `language/nonfunction_type_aliases/infer_aliased_redirecting_factory_invocation_09_test`
- `language/redirecting/factory_bounds_test/00`
- `language/redirecting/factory_bounds_test/04`
- `language/redirecting/factory_bounds_test/none`
- `language/regress/regress32267_test`
- `language/unsorted/arg_param_trailing_comma_test/none`
- `language/void/return_future_future_or_void_async_error1_test/none`
- `language/void/return_future_or_future_or_void_sync_error2_test/none`
- `language/void/return_future_or_void_sync_error4_test/none`

## Top Failure Clusters

| # | Count | Failure Signature | Sample Tests |
|--:|------:|-------------------|--------------|
| 1 | 1052 | `[language:failRuntime] Runtime Error: Class '<X>' does not have a constructor named '<X>'.` | `language/abstract/override_adds_optional_args_test`, `language/async/backwards_compatibility_1_test`, `language/async/backwards_compatibility_2_test` |
| 2 | 179 | `[language:failCompile] Unsupported operation: Unsupported AST node '<X>' at offset <N>. The analyzer-to-mirror copier has no conversion for this node type, so t...` | `language/async/divergent_flatten_test`, `language/call/evaluation_order_test`, `language/class_modifiers/base/base_class_base_subtype_test` |
| 3 | 137 | `[language:failRuntime] Runtime Error: Type '<X>' not found.` | `language/await/await_with_dynamic_context_test`, `language/await/await_with_no_context_test`, `language/call/implicit_tearoff_assignment_test` |
| 4 | 68 | `[language:failRuntime] Runtime Error: Type check failed: Undefined variable: F0` | `language/function_type/function_type0_test`, `language/function_type/function_type10_test`, `language/function_type/function_type11_test` |
| 5 | 44 | `[language:failExpect] ExpectException: Expect.isTrue(false) fails.` | `language/await/null_aware_test`, `language/bool/has_environment_test`, `language/canonicalize/const3_test` |
| 6 | 41 | `[language:failRuntime] Runtime Error: Cannot invoke method '<X>' on null. Use '<X>' for null-aware method invocation.` | `language/async/await_flatten_test`, `language/async/await_type_check_test`, `language/extension_type/fully_covers_test` |
| 7 | 38 | `[language:failRuntime] Runtime Error: Undefined variable: T` | `language/call/implicit_tearoff_contravariant_check_test`, `language/closure/partial_instantiation_eager_bounds_check_test`, `language/closure/tearoff_bounds_instantiation_test` |
| 8 | 37 | `[language:failRuntime] Runtime Error: Abstract methods can only be declared in abstract classes. Method '<X>'.` | `language/abstract/equal_test`, `language/abstract/getter2_test`, `language/abstract/object_method_test` |
| 9 | 31 | `[language:failRuntime] type '<X>' is not a subtype of type '<X>' of '<X>'` | `language/call/implicit_tearoff_exceptions_test`, `language/call/implicit_tearoff_test`, `language/function/type_this_parameter_test` |
| 10 | 31 | `[language:failRuntime] State Error: Internal error: Synchronous function returned SuspendedState.` | `language/async_nested/async_nested01_test`, `language/async_nested/async_nested02_test`, `language/async_nested/async_nested04_test` |
| 11 | 30 | `[language:failRuntime] Runtime Error: Method '<X>' not found in imported module '<X>'. Error: Undefined variable: loadLibrary` | `language/deferred/constant_list_test`, `language/deferred/constraints_type_annotation_test/none`, `language/deferred/constraints_type_annotation_test/new` |
| 12 | 30 | `[language:failRuntime] Runtime Error: Missing concrete implementation for interface method '<X>' in class '<X>'.` | `language/generic/mock_test`, `language/no_such_method/mock_test`, `language/no_such_method/no_such_method_non_nullable_optional_test` |
| 13 | 29 | `[language:failCompile] NoSuchMethodError: Class '<X>' has no instance getter '<X>'.` | `language/dot_shorthands/constructor/constructor_abstract_class_test`, `language/dot_shorthands/constructor/constructor_cascade_test`, `language/dot_shorthands/constructor/constructor_collection_literal_test` |
| 14 | 29 | `[hot_reload:failExpect] ExpectException: Expect.throws(did not throw) fails.` | `hot_reload/call_deleted_class_factory_constructor`, `hot_reload/call_deleted_class_factory_constructor_arity_change`, `hot_reload/call_deleted_class_factory_constructor_class_deleted` |
| 15 | 24 | `[language:failExpect] ExpectException: Expect.throws(did not throw) fails.` | `language/assign/instance_method_test`, `language/const/objects_are_immutable_test`, `language/constructor/external_constructor_test` |
| 16 | 21 | `[language:failRuntime] Runtime Error: Constructor execution error for '<X>': Factory constructor '<X>' returned an instance of '<X>' but expected '<X>'.` | `language/compile_time_constant/h_test`, `language/const/constructor2_test/19`, `language/const/constructor2_test/21` |
| 17 | 14 | `[language:failRuntime] Runtime Error: Could not resolve '<X>' type '<X>' for extension '<X>': Type not found or not a recognized core type.` | `language/constructor/explicit_instantiation_syntax_test/none`, `language/constructor/explicit_instantiation_syntax_test/17`, `language/constructor/explicit_instantiation_syntax_test/19` |
| 18 | 13 | `[language:failRuntime] Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` | `language/closure_creation_order/legacy_test`, `language/closure_promotion_soundness/basic_disabled_test`, `language/inference_update_4/assignment_with_final_variables_promotion_disabled_test` |
| 19 | 13 | `[language:failExpect] ExpectException: Expect.throwsTypeError(did not throw) fails.` | `language/control_flow_collections/for_runtime_error_test`, `language/function/type_test`, `language/function_subtype/closure0_test` |
| 20 | 12 | `[language:failExpect] ExpectException: Expect.isFalse(true) fails.` | `language/async/congruence_top_level_test`, `language/closure/in_constructor_test`, `language/closure/param_null_to_object_test` |
| 21 | 12 | `[hot_reload:failReload] HotReloadConformanceException: Generation 1 was expected to be rejected (expected: "<X>") but tom_d4rt_ast accepted it.` | `hot_reload/change_instance_format6`, `hot_reload/change_instance_format7`, `hot_reload/change_instance_format9` |
| 22 | 11 | `[hot_reload:failRuntime] Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` | `hot_reload/existing_field_changes_type_no_initializer`, `hot_reload/run_new_field_initializers`, `hot_reload/run_new_field_initializers_cyclic_initialization` |
| 23 | 10 | `[language:failRuntime] Runtime Error: Failed to load import "<X>" from module "file:///home/antigravity/crazidev/dartnative_go/tool/dart_conformance/.sdk_cache/...` | `language/async_star/await_for_test`, `language/async_star/basic_test`, `language/async_star/cancel_test` |
| 24 | 9 | `[language:failRuntime] Runtime Error: Failed to load import "file:///home/antigravity/crazidev/dartnative_go/tool/dart_conformance/.sdk_cache/tests/language/non...` | `language/nonfunction_type_aliases/private_names/private_name_cast_test`, `language/nonfunction_type_aliases/private_names/private_name_creation_test`, `language/nonfunction_type_aliases/private_names/private_name_extension_test` |
| 25 | 9 | `[language:failRuntime] Runtime Error: Failed to load import "file:///home/antigravity/crazidev/dartnative_go/tool/dart_conformance/.sdk_cache/tests/language/dot...` | `language/dot_shorthands/equality/equality_test`, `language/dot_shorthands/feature_enabled_test`, `language/dot_shorthands/simple/issue60590_test` |

## Hot Reload Suite Breakdown (50/151 passing)

<details><summary>Passing hot_reload tests (50)</summary>

- `hot_reload/add_library_imports` (458ms)
- `hot_reload/add_new_static_field` (538ms)
- `hot_reload/bad_class` (106ms)
- `hot_reload/call_deleted_class_function_evaluation_order` (34ms)
- `hot_reload/call_deleted_class_setter_evaluation_order` (24ms)
- `hot_reload/call_deleted_top_level_add_type_arguments` (15ms)
- `hot_reload/call_deleted_top_level_function_evaluation_order` (13ms)
- `hot_reload/call_deleted_top_level_function_library_deleted` (6ms)
- `hot_reload/call_deleted_top_level_setter_evaluation_order` (21ms)
- `hot_reload/call_instance_getter_return_change_vm` (28ms)
- `hot_reload/call_instance_method_return_change_vm` (13ms)
- `hot_reload/change_instance_format0` (23ms)
- `hot_reload/change_instance_format3` (22ms)
- `hot_reload/change_instance_format4` (23ms)
- `hot_reload/change_instance_format5_vm` (26ms)
- `hot_reload/change_instance_format8` (33ms)
- `hot_reload/change_mixin_member_body` (116ms)
- `hot_reload/class_added` (71ms)
- `hot_reload/class_field_added` (15ms)
- `hot_reload/class_field_removed` (17ms)
- `hot_reload/class_removed` (14ms)
- `hot_reload/compile_generics` (37ms)
- `hot_reload/const_field_update` (37ms)
- `hot_reload/constructor_changed` (36ms)
- `hot_reload/cross_module_super` (62ms)
- `hot_reload/dynamic_call_instance_getter_return_change` (57ms)
- `hot_reload/enum_equality` (31ms)
- `hot_reload/enum_identical` (30ms)
- `hot_reload/enum_in_main_library_modified` (38ms)
- `hot_reload/enum_reorder_identical` (14ms)
- `hot_reload/enum_values_to_string` (33ms)
- `hot_reload/existing_field_changes_type` (38ms)
- `hot_reload/function_replacement` (9ms)
- `hot_reload/implicit_constructor_changed` (12ms)
- `hot_reload/main_only` (45ms)
- `hot_reload/saved_closure` (8ms)
- `hot_reload/shape_change_const_add_slot` (18ms)
- `hot_reload/shape_change_retains_hash_const` (29ms)
- `hot_reload/simple_const_field_update` (715ms)
- `hot_reload/static_tear_off_retains_hash` (27ms)
- `hot_reload/static_value_preserved` (6ms)
- `hot_reload/super_class_changed` (95ms)
- `hot_reload/super_getter_rebound_to_method` (42ms)
- `hot_reload/tear_off_generic_super_getter` (30ms)
- `hot_reload/tear_off_library_identity` (4ms)
- `hot_reload/tear_off_super_getter` (6ms)
- `hot_reload/timer_test` (406ms)
- `hot_reload/top_level_field_added` (16ms)
- `hot_reload/top_level_parse_error` (15ms)
- `hot_reload/type_identity_parameter` (7ms)

</details>

<details><summary>Failing hot_reload tests (101)</summary>

| Test | Status | Error |
|------|--------|-------|
| `hot_reload/async_call_deleted_top_level_function_vm` | `failExpect` | `ExpectException: Expect.isTrue(false) fails.` |
| `hot_reload/async_call_top_level_function_parameters_change_vm` | `failExpect` | `ExpectException: Expect.isTrue(false) fails.` |
| `hot_reload/call_deleted_class_factory_constructor` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_class_factory_constructor_arity_change` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_class_factory_constructor_class_deleted` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_class_function` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_class_function_arity_change` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_class_generative_constructor` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_class_generative_constructor_arity_change` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_class_generative_constructor_class_deleted` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_class_getter` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_class_setter` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_instance_getter_vm` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_instance_method_vm` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_instance_setter_vm` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_super_field_getter` | `failRuntime` | `Runtime Error: '<X>' can only be used within an instance method.` |
| `hot_reload/call_deleted_super_field_setter` | `failRuntime` | `Runtime Error: '<X>' can only be used within an instance method.` |
| `hot_reload/call_deleted_super_function` | `failRuntime` | `Runtime Error: '<X>' can only be used within an instance method.` |
| `hot_reload/call_deleted_super_function_arity_change` | `failRuntime` | `Runtime Error: '<X>' can only be used within an instance method.` |
| `hot_reload/call_deleted_super_getter` | `failRuntime` | `Runtime Error: '<X>' can only be used within an instance method.` |
| `hot_reload/call_deleted_super_setter` | `failRuntime` | `Runtime Error: '<X>' can only be used within an instance method.` |
| `hot_reload/call_deleted_top_level_function` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_top_level_function_arity_change` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_top_level_getter` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_top_level_missing_passing_type_arguments` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_deleted_top_level_remove_type_arguments` | `failExpect` | `ExpectException: Expect.throws<NoSuchMethodError>(actual: <Runtime Error: Too many type arguments for function '<X>'. Expected at most 0,...` |
| `hot_reload/call_deleted_top_level_setter` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_instance_method_parameters_change_vm` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_instance_setter_type_change_vm` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/change_instance_format1` | `failRuntime` | `Runtime Error: Undefined property '<X>' on Foo. (accessing property via SPrefixedIdentifier '<X>')` |
| `hot_reload/change_instance_format2` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/change_instance_format6` | `failReload` | `HotReloadConformanceException: Generation 1 was expected to be rejected (expected: "<X>") but tom_d4rt_ast accepted it.` |
| `hot_reload/change_instance_format7` | `failReload` | `HotReloadConformanceException: Generation 1 was expected to be rejected (expected: "<X>") but tom_d4rt_ast accepted it.` |
| `hot_reload/change_instance_format9` | `failReload` | `HotReloadConformanceException: Generation 1 was expected to be rejected (expected: "<X>") but tom_d4rt_ast accepted it.` |
| `hot_reload/compile_base_class` | `failExpect` | `ExpectException: Expect.equals(expected: <null>, actual: <42>) fails.` |
| `hot_reload/complex_inheritance_change` | `failRuntime` | `Runtime Error: Cannot invoke method '<X>' on null. Use '<X>' for null-aware method invocation.` |
| `hot_reload/const_to_non_const_class` | `failReload` | `HotReloadConformanceException: Generation 1 was expected to be rejected (expected: "<X>") but tom_d4rt_ast accepted it.` |
| `hot_reload/const_to_non_const_class_empty` | `failReload` | `HotReloadConformanceException: Generation 1 was expected to be rejected (expected: "<X>") but tom_d4rt_ast accepted it.` |
| `hot_reload/constant_identical` | `failExpect` | `ExpectException: Expect.identical(expected: <<instance of Fruit>>, actual: <<instance of Fruit>>) fails.` |
| `hot_reload/constant_nonidentical` | `failExpect` | `ExpectException: Expect.identical(expected: <<instance of Fruit>>, actual: <<instance of Fruit>>) fails.` |
| `hot_reload/delete_static_field` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/dynamic_call_deleted_instance_getter` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/enum_addition` | `failExpect` | `ExpectException: Expect.equals(expected: <2>, actual: <1>) fails.` |
| `hot_reload/enum_delete` | `failRuntime` | `Runtime Error: Error getting member '<X>' from enum value '<X>': Undefined property '<X>' on enum value '<X>'.` |
| `hot_reload/enum_identity_reload` | `failExpect` | `ExpectException: Expect.equals(expected: <null>, actual: <0>) fails.` |
| `hot_reload/enum_referent_shape_change_add` | `failRuntime` | `Runtime Error: Class '<X>' does not have a constructor named '<X>'.` |
| `hot_reload/enum_retained_hash` | `failRuntime` | `Runtime Error: Undefined static member '<X>' on enum '<X>'. Available enum values: B1, B2, B3` |
| `hot_reload/enum_shape_change` | `failRuntime` | `Runtime Error: Error getting member '<X>' from enum value '<X>': Undefined property '<X>' on enum value '<X>'.` |
| `hot_reload/enum_shape_change_add` | `failRuntime` | `Runtime Error: Error getting member '<X>' from enum value '<X>': Undefined property '<X>' on enum value '<X>'.` |
| `hot_reload/enum_shape_change_remove` | `failExpect` | `ExpectException: Expect.equals(expected: <Fruit.Deleted enum value from Fruit>, actual: <Fruit.Banana>) fails.` |
| `hot_reload/enum_to_not_enum` | `failReload` | `HotReloadConformanceException: Generation 1 was expected to be rejected (expected: "<X>") but tom_d4rt_ast accepted it.` |
| `hot_reload/enum_with_set` | `failRuntime` | `Runtime Error: Undefined static member '<X>' on enum '<X>'. Available enum values: member1, member2 (in Set literal)` |
| `hot_reload/existing_field_changes_type_indirect` | `failExpect` | `ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <<instance of B>>) fails.` |
| `hot_reload/existing_field_changes_type_indirect_function` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/existing_field_changes_type_indirect_generic` | `failExpect` | `ExpectException: Expect.contains(expected: <type '<X>' is not a subtype of type '<X>'>, actual: <[]>) fails.` |
| `hot_reload/existing_field_changes_type_no_initializer` | `failRuntime` | `Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` |
| `hot_reload/existing_static_field_changes_type` | `failExpect` | `ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <<instance of A>>) fails.` |
| `hot_reload/existing_static_field_changes_type_indirect` | `failRuntime` | `Runtime Error: Class '<X>' does not have a constructor named '<X>'.` |
| `hot_reload/existing_static_field_changes_type_indirect_function` | `failExpect` | `ExpectException: Expect.contains(expected: <Closure: (A) => bool>, actual: <<fn <anonymous>>>) fails.` |
| `hot_reload/existing_static_field_changes_type_indirect_generic` | `failExpect` | `ExpectException: Expect.contains(expected: <type '<X>' is not a subtype of type '<X>'>, actual: <[]>) fails.` |
| `hot_reload/general_test` | `failRuntime` | `Runtime Error: Undefined property '<X>' on B. (accessing property via SPrefixedIdentifier '<X>')` |
| `hot_reload/generic_constructor_tear_off` | `failRuntime` | `Runtime Error: Undefined static member '<X>' on class '<X>'.` |
| `hot_reload/imported_mixin_function` | `failRuntime` | `Runtime Error: Class '<X>' does not have a constructor named '<X>'.` |
| `hot_reload/library_hide` | `failReload` | `HotReloadConformanceException: Generation 1 was expected to be rejected (expected: "<X>") but tom_d4rt_ast accepted it.` |
| `hot_reload/library_import_added` | `failReload` | `HotReloadConformanceException: Generation 1 was expected to be rejected (expected: "<X>") but tom_d4rt_ast accepted it.` |
| `hot_reload/library_import_removed` | `failReload` | `HotReloadConformanceException: Generation 1 was expected to be rejected (expected: "<X>") but tom_d4rt_ast accepted it.` |
| `hot_reload/library_show` | `failReload` | `HotReloadConformanceException: Generation 1 was expected to be rejected (expected: "<X>") but tom_d4rt_ast accepted it.` |
| `hot_reload/mixin_changed` | `failExpect` | `ExpectException: Expect.equals(expected: <mixin2>, actual: <mixin1>) fails.` |
| `hot_reload/not_enum_to_enum` | `failReload` | `HotReloadConformanceException: Generation 1 was expected to be rejected (expected: "<X>") but tom_d4rt_ast accepted it.` |
| `hot_reload/not_typedef_to_typedef` | `failExpect` | `ExpectException: Expect.type(<<fn <anonymous>>> is Predicate) fails.` |
| `hot_reload/patch_static_initializer_with_closure` | `failRuntime` | `Runtime Error: Missing required  argument for '<X>' in function '<X>'.` |
| `hot_reload/run_new_field_initializers` | `failRuntime` | `Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` |
| `hot_reload/run_new_field_initializers_cyclic_initialization` | `failRuntime` | `Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` |
| `hot_reload/run_new_field_initializers_lazy` | `failRuntime` | `Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` |
| `hot_reload/run_new_field_initializers_lazy_const` | `failRuntime` | `Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` |
| `hot_reload/run_new_field_initializers_lazy_transitive` | `failRuntime` | `Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` |
| `hot_reload/run_new_field_initializers_reference_static_field` | `failRuntime` | `Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` |
| `hot_reload/run_new_field_initializers_super_class` | `failRuntime` | `Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` |
| `hot_reload/run_new_field_initializers_syntax_error` | `failRuntime` | `Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` |
| `hot_reload/run_new_field_initializers_syntax_error2` | `failRuntime` | `Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` |
| `hot_reload/run_new_field_initializers_throws` | `failRuntime` | `Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` |
| `hot_reload/run_new_field_initializers_with_consts` | `failRuntime` | `Runtime Error: Undefined property '<X>' on Foo. (accessing property via SPrefixedIdentifier '<X>')` |
| `hot_reload/run_new_field_initializers_with_generics` | `failExpect` | `ExpectException: Expect.type(<null> is String) fails.` |
| `hot_reload/shape_change_const_remove_slot` | `failReload` | `HotReloadConformanceException: Generation 1 was expected to be rejected (expected: "<X>") but tom_d4rt_ast accepted it.` |
| `hot_reload/shape_change_mutual_reference` | `failRuntime` | `Runtime Error: Class '<X>' does not have a constructor named '<X>'.` |
| `hot_reload/shape_change_retains_hash` | `failRuntime` | `Runtime Error: Class '<X>' does not have a constructor named '<X>'.` |
| `hot_reload/static_field_initial_value_does_not_change` | `failExpect` | `ExpectException: Expect.equals(expected: <42>, actual: <13>) fails.` |
| `hot_reload/static_target_arity_change` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/super_call_regress_59628` | `failRuntime` | `Stack Overflow` |
| `hot_reload/tear_off_add_arguments` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/tear_off_add_arguments2` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/tear_off_add_arguments3` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/tear_off_class_identity` | `failRuntime` | `Runtime Error: Undefined static field '<X>' on class '<X>'.` |
| `hot_reload/tear_off_instance_equality` | `failRuntime` | `Runtime Error: Class '<X>' does not have a constructor named '<X>'.` |
| `hot_reload/tear_off_list_set` | `failExpect` | `ExpectException: Expect.notIdentical(unexpected: <<fn foo>>, actual: <<fn foo>>) fails.` |
| `hot_reload/tear_off_parameter_count_mismatch` | `failExpect` | `ExpectException: Expect.throws<ArgumentError>(actual: <Runtime Error: '<X>' (type: null) is not callable and has no '<X>' extension metho...` |
| `hot_reload/tear_off_remove` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/type_identity` | `failExpect` | `ExpectException: Expect.identical(expected: <<class T>>, actual: <<class T>>) fails.` |
| `hot_reload/type_identity_generic` | `failExpect` | `ExpectException: Expect.identical(expected: <T<int>>, actual: <T<int>>) fails.` |
| `hot_reload/typedef_add_parameter` | `failRuntime` | `Runtime Error: Type '<X>' not found.` |
| `hot_reload/typedef_to_not_typedef` | `failRuntime` | `Runtime Error: Type '<X>' not found.` |

</details>

## Language Suite by Category

| Category | Executed | Pass | Pass % | Failed | Skipped |
|----------|---------:|-----:|-------:|-------:|--------:|
| `abstract` | 5 | 0 | 0.0% | 5 | 8 |
| `accessor_conflict` | 6 | 0 | 0.0% | 6 | 0 |
| `anonymous_methods` | 0 | 0 | 0.0% | 0 | 27 |
| `argument` | 3 | 3 | 100.0% | 0 | 2 |
| `assert` | 7 | 2 | 28.6% | 5 | 4 |
| `assign` | 2 | 1 | 50.0% | 1 | 3 |
| `async` | 112 | 83 | 74.1% | 29 | 70 |
| `async_nested` | 41 | 0 | 0.0% | 41 | 0 |
| `async_star` | 37 | 11 | 29.7% | 26 | 4 |
| `await` | 16 | 5 | 31.3% | 11 | 1 |
| `bool` | 5 | 1 | 20.0% | 4 | 1 |
| `call` | 124 | 8 | 6.5% | 116 | 26 |
| `canonicalize` | 9 | 1 | 11.1% | 8 | 0 |
| `cascade` | 7 | 3 | 42.9% | 4 | 1 |
| `class` | 15 | 6 | 40.0% | 9 | 57 |
| `class_modifiers` | 45 | 27 | 60.0% | 18 | 55 |
| `closure` | 59 | 25 | 42.4% | 34 | 11 |
| `closure_creation_order` | 1 | 0 | 0.0% | 1 | 13 |
| `closure_promotion_soundness` | 1 | 0 | 0.0% | 1 | 1 |
| `compile_time_constant` | 29 | 21 | 72.4% | 8 | 42 |
| `const` | 83 | 42 | 50.6% | 41 | 98 |
| `const_functions` | 0 | 0 | 0.0% | 0 | 39 |
| `constants_2018` | 14 | 5 | 35.7% | 9 | 46 |
| `constructor` | 50 | 33 | 66.0% | 17 | 113 |
| `control_flow_collections` | 26 | 9 | 34.6% | 17 | 137 |
| `covariant` | 36 | 0 | 0.0% | 36 | 52 |
| `covariant_override` | 2 | 0 | 0.0% | 2 | 0 |
| `deferred` | 36 | 1 | 2.8% | 35 | 21 |
| `dot_shorthands` | 42 | 0 | 0.0% | 42 | 25 |
| `double` | 12 | 12 | 100.0% | 0 | 2 |
| `double_literals` | 3 | 1 | 33.3% | 2 | 280 |
| `dynamic` | 9 | 3 | 33.3% | 6 | 3 |
| `enum` | 9 | 6 | 66.7% | 3 | 20 |
| `exception` | 47 | 32 | 68.1% | 15 | 27 |
| `export` | 13 | 6 | 46.2% | 7 | 5 |
| `extension_methods` | 35 | 6 | 17.1% | 29 | 22 |
| `extension_type` | 22 | 1 | 4.5% | 21 | 12 |
| `external_abstract_fields` | 4 | 2 | 50.0% | 2 | 40 |
| `factory` | 7 | 2 | 28.6% | 5 | 34 |
| `field` | 29 | 9 | 31.0% | 20 | 21 |
| `final` | 8 | 6 | 75.0% | 2 | 11 |
| `function` | 35 | 13 | 37.1% | 22 | 74 |
| `function_subtype` | 63 | 5 | 7.9% | 58 | 0 |
| `function_type` | 100 | 0 | 0.0% | 100 | 0 |
| `generic` | 122 | 59 | 48.4% | 63 | 43 |
| `generic_methods` | 43 | 10 | 23.3% | 33 | 7 |
| `getter` | 13 | 3 | 23.1% | 10 | 12 |
| `identifier` | 19 | 8 | 42.1% | 11 | 132 |
| `identity` | 11 | 11 | 100.0% | 0 | 4 |
| `if` | 4 | 3 | 75.0% | 1 | 0 |
| `if_null` | 16 | 1 | 6.3% | 15 | 32 |
| `implicit_creation` | 53 | 39 | 73.6% | 14 | 35 |
| `implicit_downcast_during` | 0 | 0 | 0.0% | 0 | 41 |
| `import` | 14 | 7 | 50.0% | 7 | 9 |
| `inference` | 8 | 0 | 0.0% | 8 | 5 |
| `inference_update_1` | 9 | 7 | 77.8% | 2 | 0 |
| `inference_update_2` | 41 | 16 | 39.0% | 25 | 9 |
| `inference_update_3` | 52 | 0 | 0.0% | 52 | 0 |
| `inference_update_4` | 3 | 0 | 0.0% | 3 | 5 |
| `inference_using_bounds` | 6 | 0 | 0.0% | 6 | 4 |
| `initializing_formal` | 4 | 2 | 50.0% | 2 | 3 |
| `instance` | 4 | 3 | 75.0% | 1 | 3 |
| `instantiate_to_bound` | 1 | 1 | 100.0% | 0 | 0 |
| `interceptor` | 8 | 6 | 75.0% | 2 | 0 |
| `interface` | 5 | 3 | 60.0% | 2 | 13 |
| `invalid_returns` | 2 | 0 | 0.0% | 2 | 74 |
| `is` | 12 | 4 | 33.3% | 8 | 6 |
| `label` | 1 | 1 | 100.0% | 0 | 4 |
| `lazy` | 10 | 5 | 50.0% | 5 | 0 |
| `least_upper_bound` | 3 | 1 | 33.3% | 2 | 4 |
| `library` | 11 | 7 | 63.6% | 4 | 7 |
| `list` | 18 | 13 | 72.2% | 5 | 16 |
| `loop` | 23 | 17 | 73.9% | 6 | 4 |
| `main` | 14 | 11 | 78.6% | 3 | 3 |
| `malbounded` | 2 | 0 | 0.0% | 2 | 10 |
| `malformed` | 2 | 1 | 50.0% | 1 | 19 |
| `map` | 19 | 15 | 78.9% | 4 | 13 |
| `metadata` | 13 | 11 | 84.6% | 2 | 3 |
| `method` | 11 | 2 | 18.2% | 9 | 13 |
| `mixin` | 99 | 21 | 21.2% | 78 | 67 |
| `mixin_constructor_forwarding` | 9 | 0 | 0.0% | 9 | 8 |
| `mixin_declaration` | 55 | 4 | 7.3% | 51 | 88 |
| `mixin_legacy` | 127 | 21 | 16.5% | 106 | 80 |
| `named_arguments_anywhere` | 2 | 0 | 0.0% | 2 | 1 |
| `new` | 1 | 1 | 100.0% | 0 | 6 |
| `nnbd` | 307 | 213 | 69.4% | 94 | 249 |
| `no_such_method` | 18 | 2 | 11.1% | 16 | 1 |
| `nonfunction_type_aliases` | 65 | 6 | 9.2% | 59 | 24 |
| `nosuchmethod_forwarding` | 10 | 0 | 0.0% | 10 | 1 |
| `null` | 10 | 1 | 10.0% | 9 | 3 |
| `null_aware` | 7 | 3 | 42.9% | 4 | 5 |
| `null_aware_elements` | 8 | 3 | 37.5% | 5 | 9 |
| `number` | 9 | 8 | 88.9% | 1 | 5 |
| `operator` | 52 | 33 | 63.5% | 19 | 23 |
| `optimize` | 61 | 30 | 49.2% | 31 | 1 |
| `override` | 297 | 0 | 0.0% | 297 | 211 |
| `parameter` | 27 | 16 | 59.3% | 11 | 19 |
| `part` | 7 | 5 | 71.4% | 2 | 30 |
| `patterns` | 63 | 31 | 49.2% | 32 | 52 |
| `prefix` | 24 | 15 | 62.5% | 9 | 17 |
| `primary_constructors` | 24 | 5 | 20.8% | 19 | 37 |
| `private` | 13 | 2 | 15.4% | 11 | 5 |
| `private_named_parameters` | 6 | 1 | 16.7% | 5 | 8 |
| `promotion_chain_intersection_join` | 6 | 0 | 0.0% | 6 | 0 |
| `propagate` | 8 | 4 | 50.0% | 4 | 0 |
| `records` | 24 | 3 | 12.5% | 21 | 2 |
| `redirecting` | 12 | 6 | 50.0% | 6 | 8 |
| `reg_exp` | 4 | 4 | 100.0% | 0 | 0 |
| `regress` | 275 | 127 | 46.2% | 148 | 84 |
| `remove_old_function_syntax` | 0 | 0 | 0.0% | 0 | 4 |
| `resolution` | 3 | 2 | 66.7% | 1 | 0 |
| `return` | 3 | 0 | 0.0% | 3 | 1 |
| `rewrite` | 16 | 14 | 87.5% | 2 | 1 |
| `root` | 10 | 0 | 0.0% | 10 | 6 |
| `scaling` | 1 | 0 | 0.0% | 1 | 0 |
| `script` | 1 | 1 | 100.0% | 0 | 2 |
| `sealed_class` | 7 | 5 | 71.4% | 2 | 9 |
| `set_literals` | 8 | 5 | 62.5% | 3 | 31 |
| `setter` | 14 | 3 | 21.4% | 11 | 10 |
| `sound_flow_analysis` | 28 | 10 | 35.7% | 18 | 0 |
| `spread_collections` | 14 | 6 | 42.9% | 8 | 50 |
| `stack_trace` | 11 | 1 | 9.1% | 10 | 0 |
| `static` | 24 | 17 | 70.8% | 7 | 25 |
| `string` | 43 | 35 | 81.4% | 8 | 20 |
| `subtyping_static` | 3 | 0 | 0.0% | 3 | 0 |
| `super` | 47 | 5 | 10.6% | 42 | 16 |
| `superinterface_variance` | 7 | 5 | 71.4% | 2 | 192 |
| `switch` | 30 | 21 | 70.0% | 9 | 16 |
| `symbol` | 4 | 1 | 25.0% | 3 | 1 |
| `sync_star` | 22 | 5 | 22.7% | 17 | 17 |
| `syntax` | 8 | 7 | 87.5% | 1 | 62 |
| `test_runner` | 4 | 0 | 0.0% | 4 | 1 |
| `this` | 20 | 15 | 75.0% | 5 | 32 |
| `this_promotion` | 3 | 0 | 0.0% | 3 | 6 |
| `top_level` | 10 | 9 | 90.0% | 1 | 9 |
| `type` | 15 | 4 | 26.7% | 11 | 9 |
| `type_object` | 15 | 1 | 6.7% | 14 | 3 |
| `type_promotion` | 22 | 1 | 4.5% | 21 | 7 |
| `type_variable` | 23 | 3 | 13.0% | 20 | 23 |
| `typedef` | 7 | 3 | 42.9% | 4 | 17 |
| `unsorted` | 152 | 84 | 55.3% | 68 | 234 |
| `value_class` | 2 | 0 | 0.0% | 2 | 2 |
| `variable` | 31 | 12 | 38.7% | 19 | 29 |
| `variance` | 0 | 0 | 0.0% | 0 | 58 |
| `void` | 26 | 15 | 57.7% | 11 | 25 |
| `why_not_promoted` | 0 | 0 | 0.0% | 0 | 14 |
| `wildcard_variables` | 20 | 9 | 45.0% | 11 | 7 |

