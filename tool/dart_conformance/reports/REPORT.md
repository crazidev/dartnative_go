# Dart SDK Conformance Report (`tom_d4rt_ast`)

- **Upstream `dart-lang/sdk` commit:** `39251cc9a906`
- **Host Dart SDK:** `3.14.4`
- **Run duration:** `221.5s`
- **Generated (UTC):** `2026-12-29T17:51:45.368108Z`

## Summary

| Suite | Executed | Pass | Pass % | Compile Fail | Expect Fail | Runtime Fail | Reload Fail | Timeout | Skipped (Static / Unsup) |
|-------|---------:|-----:|-------:|-------------:|------------:|-------------:|------------:|--------:|-------------------------:|
| `language` | 3757 | 3406 | **90.7%** | 3 | 251 | 86 | 0 | 11 | 4099 (3629 / 470) |
| `hot_reload` | 151 | 150 | **99.3%** | 0 | 1 | 0 | 0 | 0 | 21 (0 / 21) |
| **Total** | **3908** | **3556** | **91.0%** | 3 | 252 | 86 | 0 | 11 | 4120 (3629 / 491) |

## Baseline Diff

- **Regressions (pass → fail):** 1
- **Improvements (fail → pass):** 190
- **Added:** 0
- **Removed:** 0

### Regressions

- `language/closure_promotion_soundness/basic_disabled_test` (`failTimeout`): TimeoutException (hard kill)

### Improvements

- `language/assert/message_test`
- `language/async_star/error_test`
- `language/async_star/regression_23116_test`
- `language/async_star/take_reyield_test`
- `language/async_star/yield_statement_context_test`
- `language/call/function_apply_test`
- `language/call/implicit_tearoff_contravariant_check_test`
- `language/call/method_implicit_tear_off_test/02`
- `language/call/method_implicit_tear_off_test/04`
- `language/call/method_implicit_tear_off_test/06`
- `language/call/regress64079_test`
- `language/call/through_null_getter_test`
- `language/call/with_no_such_method_test`
- `language/canonicalize/const_test`
- `language/canonicalize/hashing_shallow_collision_array_test`
- `language/closure/bound_closure_equality_test`
- `language/const/list_test`
- `language/const/map4_test`
- `language/constants_2018/potential_const_dynamic_test/none`
- `language/constants_2018/potential_const_dynamic_test/sh3`
- `language/constants_2018/potential_const_type_test/none`
- `language/constants_2018/potential_const_type_test/sh3`
- `language/constructor/constructor12_strong_test`
- `language/constructor/constructor12_test`
- `language/constructor/default_factory_library_test`
- `language/constructor/explicit_instantiation_syntax_test/17`
- `language/constructor/explicit_instantiation_syntax_test/19`
- `language/constructor/explicit_instantiation_syntax_test/none`
- `language/constructor/name_clash_test`
- `language/control_flow_collections/for_dynamic_null_strong_test`
- `language/control_flow_collections/for_test`
- `language/control_flow_collections/for_variable_test`
- `language/control_flow_collections/if_const_test`
- `language/control_flow_collections/if_test`
- `language/covariant/field_test`
- `language/covariant/setter_test/06`
- `language/dynamic/dynamic_test`
- `language/extension_methods/basic_static_extension_test`
- `language/extension_methods/extension_operation_in_const_test/none`
- `language/extension_methods/null_aware_promotion_test`
- `language/extension_methods/null_aware_reachability_test`
- `language/extension_methods/static_extension_constant_test`
- `language/extension_methods/static_extension_getter_setter_test`
- `language/extension_methods/static_extension_import_prefixed_show_test`
- `language/extension_methods/static_extension_import_prefixed_test`
- `language/extension_methods/static_extension_import_test`
- `language/extension_methods/static_extension_import_unprefixed_show_test`
- `language/extension_methods/static_extension_internal_basename_shadowing_test`
- `language/extension_methods/static_extension_internal_resolution_1_test`
- `language/extension_methods/static_extension_internal_resolution_2_test`

## Top Failure Clusters

| # | Count | Failure Signature | Sample Tests |
|--:|------:|-------------------|--------------|
| 1 | 21 | `[language:failExpect] ExpectException: Expect.isTrue(false) fails.` | `language/await/null_aware_test`, `language/bool/has_environment_test`, `language/canonicalize/const3_test` |
| 2 | 15 | `[language:failExpect] ExpectException: Expect.throws(did not throw) fails.` | `language/call/implicit_tearoff_exceptions_test`, `language/call/method_must_not_be_field_test/03`, `language/call/method_must_not_be_getter_test/03` |
| 3 | 15 | `[language:failExpect] ExpectException: Expect.isFalse(true) fails.` | `language/async/congruence_top_level_test`, `language/closure/param_null_to_object_test`, `language/function_subtype/bound_closure7_test` |
| 4 | 13 | `[language:failExpect] ExpectException: Expect.throwsTypeError(did not throw) fails.` | `language/closure/partial_instantiation_eager_bounds_check_test`, `language/control_flow_collections/for_runtime_error_test`, `language/covariant/subtyping_test` |
| 5 | 10 | `[language:failExpect] ExpectException: Expect.throwsNoSuchMethodError(did not throw) fails.` | `language/closure/closure3_test`, `language/external_abstract_fields/external_fields_test`, `language/mixin/extends_field_test` |
| 6 | 6 | `[language:failTimeout] TimeoutException (hard kill)` | `language/async/await_flatten_test`, `language/async/await_type_check_test`, `language/async/derive_future_type_test` |
| 7 | 5 | `[language:failTimeout] TimeoutException after 0:00:15.000000: Future not completed` | `language/async_star/cancel_and_throw_in_finally_test`, `language/async_star/yield_test`, `language/async_star/yieldstar_test` |
| 8 | 5 | `[language:failExpect] ExpectException: Expect.equals(expected: <int>, actual: <dynamic>) fails.` | `language/await_type_test`, `language/nonfunction_type_aliases/infer_aliased_factory_invocation_06_test`, `language/nonfunction_type_aliases/infer_aliased_instance_creation_06_test` |
| 9 | 5 | `[language:failExpect] ExpectException: Expect.equals(expected: <1>, actual: <0>) fails.` | `language/class_modifiers/base/base_mixin_typedef_with_test`, `language/identifier/naming_test`, `language/loop/for_variable_capture_test` |
| 10 | 5 | `[language:failExpect] ExpectException: Expect.equals(expected: <false>, actual: <true>) fails.` | `language/function/type_parameter2_test`, `language/generic_methods/generic_class_tearoff_test`, `language/is/is2_test` |
| 11 | 4 | `[language:failExpect] Runtime Error: Native error during static bridged method call '<X>' on Expect: ExpectException: Expect.deepEquals(at [], length expected:...` | `language/async_star/basic_test`, `language/async_star/cancel_test`, `language/async_star/cancel_while_paused_at_yield_test` |
| 12 | 4 | `[language:failRuntime] NoSuchMethodError: Class '<X>' has no instance method '<X>'.` | `language/await/await_with_no_context_test`, `language/no_such_method/no_such_method_test`, `language/operator/unsigned_right_shift_test/none` |
| 13 | 4 | `[language:failRuntime] type '<X>' is not a subtype of type '<X>' of '<X>'` | `language/named_arguments_anywhere/order_side_effects_ok_test`, `language/records/closure_flow_test`, `language/records/type_inference_test` |
| 14 | 3 | `[language:failExpect] Runtime Error: Native error during static bridged method call '<X>' on Expect: ExpectException: Expect.equals(expected: <42>, actual: <3>...` | `language/async/await_test/none`, `language/async/await_test/02`, `language/async/await_test/03` |
| 15 | 3 | `[language:failExpect] ExpectException: Expect.equals(expected: <(B) => B>, actual: <(Object?) => dynamic>) fails.` | `language/mixin/type_parameter_inference_previous_mixin_test`, `language/mixin/type_parameter_inference_test/none`, `language/mixin/type_parameter_inference_test/01` |
| 16 | 3 | `[language:failExpect] Runtime Error: Native error during static bridged method call '<X>' on Expect: ExpectException: Expect.isTrue(false) fails.` | `language/assert/with_message_test`, `language/exception/sync_throw_ref_test`, `language/regress/regress30339_test` |
| 17 | 3 | `[language:failRuntime] Assertion failed: "<X>"` | `language/closure/identity_equality_tearoff_test`, `language/nnbd/normalization/generic_function_transitive_never_bound_test`, `language/null_aware_elements/const_literals_5_test` |
| 18 | 3 | `[language:failRuntime] type '<X>' is not a subtype of type '<X>' in type cast` | `language/extension_type/yield_test`, `language/inference/issue_33298_test`, `language/library/juxtaposition_test` |
| 19 | 3 | `[language:failExpect] Expected runtime error, but test completed without throwing.` | `language/field/type_check2_test/01`, `language/no_such_method/private_setter_test/01`, `language/redirecting/factory_upcast_test/01` |
| 20 | 3 | `[language:failRuntime] Runtime Error: Class '<X>' does not have an unnamed constructor that accepts arguments.` | `language/mixin_constructor_forwarding/mixin_constructor_parameter_forwarding_test`, `language/value_class/creates_constructor_test`, `language/value_class/creates_equals_test` |
| 21 | 3 | `[language:failExpect] ExpectException: Expect.fail('<X>')` | `language/null_aware/null_shortening_invocation_test`, `language/null_aware/null_shortening_test`, `language/switch/type_compare_test` |
| 22 | 2 | `[language:failExpect] ExpectException: Expect.equals(expected: <null>, actual: <123>) fails.` | `language/accessor_conflict/import2_test`, `language/accessor_conflict/import_prefixed2_test` |
| 23 | 2 | `[language:failExpect] ExpectException: Expect.equals(expected: <42>, actual: <-1>) fails.` | `language/async/cascade_test`, `language/super/call2_test` |
| 24 | 2 | `[language:failRuntime] Runtime Error: Assigning to undefined variable '<X>'.` | `language/accessor_conflict/import_prefixed_test`, `language/regress/regress60409_test` |
| 25 | 2 | `[language:failRuntime] Unimplemented Error: An '<X>' in the initializer of a '<X>' loop that declares more than one variable is not supported (for example 'for ...` | `language/async/continue_label_test/await_in_init`, `language/async/continue_label_test/await_in_update` |

## Hot Reload Suite Breakdown (150/151 passing)

<details><summary>Passing hot_reload tests (150)</summary>

- `hot_reload/add_library_imports` (517ms)
- `hot_reload/add_new_static_field` (280ms)
- `hot_reload/async_call_deleted_top_level_function_vm` (144ms)
- `hot_reload/async_call_top_level_function_parameters_change_vm` (41ms)
- `hot_reload/bad_class` (29ms)
- `hot_reload/call_deleted_class_factory_constructor` (158ms)
- `hot_reload/call_deleted_class_factory_constructor_arity_change` (48ms)
- `hot_reload/call_deleted_class_factory_constructor_class_deleted` (10ms)
- `hot_reload/call_deleted_class_function` (8ms)
- `hot_reload/call_deleted_class_function_arity_change` (5ms)
- `hot_reload/call_deleted_class_function_evaluation_order` (43ms)
- `hot_reload/call_deleted_class_generative_constructor` (11ms)
- `hot_reload/call_deleted_class_generative_constructor_arity_change` (16ms)
- `hot_reload/call_deleted_class_generative_constructor_class_deleted` (9ms)
- `hot_reload/call_deleted_class_getter` (31ms)
- `hot_reload/call_deleted_class_setter` (42ms)
- `hot_reload/call_deleted_class_setter_evaluation_order` (50ms)
- `hot_reload/call_deleted_instance_getter_vm` (263ms)
- `hot_reload/call_deleted_instance_method_vm` (25ms)
- `hot_reload/call_deleted_instance_setter_vm` (18ms)
- `hot_reload/call_deleted_super_field_getter` (18ms)
- `hot_reload/call_deleted_super_field_setter` (44ms)
- `hot_reload/call_deleted_super_function` (34ms)
- `hot_reload/call_deleted_super_function_arity_change` (27ms)
- `hot_reload/call_deleted_super_getter` (28ms)
- `hot_reload/call_deleted_super_setter` (8ms)
- `hot_reload/call_deleted_top_level_add_type_arguments` (26ms)
- `hot_reload/call_deleted_top_level_function` (22ms)
- `hot_reload/call_deleted_top_level_function_arity_change` (6ms)
- `hot_reload/call_deleted_top_level_function_evaluation_order` (6ms)
- `hot_reload/call_deleted_top_level_function_library_deleted` (61ms)
- `hot_reload/call_deleted_top_level_getter` (22ms)
- `hot_reload/call_deleted_top_level_missing_passing_type_arguments` (61ms)
- `hot_reload/call_deleted_top_level_remove_type_arguments` (33ms)
- `hot_reload/call_deleted_top_level_setter` (29ms)
- `hot_reload/call_deleted_top_level_setter_evaluation_order` (13ms)
- `hot_reload/call_instance_getter_return_change_vm` (32ms)
- `hot_reload/call_instance_method_parameters_change_vm` (21ms)
- `hot_reload/call_instance_method_return_change_vm` (157ms)
- `hot_reload/call_instance_setter_type_change_vm` (43ms)
- `hot_reload/change_instance_format0` (43ms)
- `hot_reload/change_instance_format1` (69ms)
- `hot_reload/change_instance_format2` (34ms)
- `hot_reload/change_instance_format3` (19ms)
- `hot_reload/change_instance_format4` (24ms)
- `hot_reload/change_instance_format5_vm` (26ms)
- `hot_reload/change_instance_format6` (11ms)
- `hot_reload/change_instance_format7` (8ms)
- `hot_reload/change_instance_format8` (11ms)
- `hot_reload/change_instance_format9` (22ms)
- `hot_reload/change_mixin_member_body` (65ms)
- `hot_reload/class_added` (32ms)
- `hot_reload/class_field_added` (21ms)
- `hot_reload/class_field_removed` (266ms)
- `hot_reload/class_removed` (8ms)
- `hot_reload/compile_base_class` (38ms)
- `hot_reload/compile_generics` (10ms)
- `hot_reload/complex_inheritance_change` (23ms)
- `hot_reload/const_field_update` (28ms)
- `hot_reload/const_to_non_const_class` (37ms)
- `hot_reload/const_to_non_const_class_empty` (13ms)
- `hot_reload/constant_identical` (55ms)
- `hot_reload/constant_nonidentical` (40ms)
- `hot_reload/constructor_changed` (51ms)
- `hot_reload/cross_module_super` (13ms)
- `hot_reload/delete_static_field` (34ms)
- `hot_reload/dynamic_call_deleted_instance_getter` (38ms)
- `hot_reload/dynamic_call_instance_getter_return_change` (31ms)
- `hot_reload/enum_addition` (85ms)
- `hot_reload/enum_delete` (90ms)
- `hot_reload/enum_equality` (230ms)
- `hot_reload/enum_identical` (27ms)
- `hot_reload/enum_identity_reload` (61ms)
- `hot_reload/enum_in_main_library_modified` (35ms)
- `hot_reload/enum_referent_shape_change_add` (31ms)
- `hot_reload/enum_reorder_identical` (12ms)
- `hot_reload/enum_retained_hash` (101ms)
- `hot_reload/enum_shape_change` (24ms)
- `hot_reload/enum_shape_change_add` (11ms)
- `hot_reload/enum_shape_change_remove` (6ms)
- `hot_reload/enum_to_not_enum` (32ms)
- `hot_reload/enum_values_to_string` (18ms)
- `hot_reload/enum_with_set` (34ms)
- `hot_reload/existing_field_changes_type` (18ms)
- `hot_reload/existing_field_changes_type_indirect` (25ms)
- `hot_reload/existing_field_changes_type_indirect_function` (41ms)
- `hot_reload/existing_field_changes_type_indirect_generic` (93ms)
- `hot_reload/existing_field_changes_type_no_initializer` (20ms)
- `hot_reload/existing_static_field_changes_type` (10ms)
- `hot_reload/existing_static_field_changes_type_indirect` (37ms)
- `hot_reload/existing_static_field_changes_type_indirect_function` (118ms)
- `hot_reload/existing_static_field_changes_type_indirect_generic` (18ms)
- `hot_reload/function_replacement` (20ms)
- `hot_reload/general_test` (83ms)
- `hot_reload/generic_constructor_tear_off` (51ms)
- `hot_reload/implicit_constructor_changed` (8ms)
- `hot_reload/imported_mixin_function` (19ms)
- `hot_reload/library_hide` (8ms)
- `hot_reload/library_import_added` (12ms)
- `hot_reload/library_import_removed` (34ms)
- `hot_reload/library_show` (11ms)
- `hot_reload/main_only` (11ms)
- `hot_reload/mixin_changed` (9ms)
- `hot_reload/not_enum_to_enum` (4ms)
- `hot_reload/not_typedef_to_typedef` (9ms)
- `hot_reload/patch_static_initializer_with_closure` (5ms)
- `hot_reload/run_new_field_initializers` (125ms)
- `hot_reload/run_new_field_initializers_cyclic_initialization` (15ms)
- `hot_reload/run_new_field_initializers_lazy` (14ms)
- `hot_reload/run_new_field_initializers_lazy_const` (12ms)
- `hot_reload/run_new_field_initializers_lazy_transitive` (12ms)
- `hot_reload/run_new_field_initializers_reference_static_field` (6ms)
- `hot_reload/run_new_field_initializers_super_class` (7ms)
- `hot_reload/run_new_field_initializers_syntax_error` (18ms)
- `hot_reload/run_new_field_initializers_syntax_error2` (22ms)
- `hot_reload/run_new_field_initializers_throws` (9ms)
- `hot_reload/run_new_field_initializers_with_consts` (46ms)
- `hot_reload/run_new_field_initializers_with_generics` (38ms)
- `hot_reload/saved_closure` (7ms)
- `hot_reload/shape_change_const_add_slot` (7ms)
- `hot_reload/shape_change_const_remove_slot` (12ms)
- `hot_reload/shape_change_mutual_reference` (6ms)
- `hot_reload/shape_change_retains_hash` (10ms)
- `hot_reload/shape_change_retains_hash_const` (10ms)
- `hot_reload/simple_const_field_update` (25ms)
- `hot_reload/static_field_initial_value_does_not_change` (14ms)
- `hot_reload/static_target_arity_change` (15ms)
- `hot_reload/static_tear_off_retains_hash` (237ms)
- `hot_reload/static_value_preserved` (7ms)
- `hot_reload/super_call_regress_59628` (11ms)
- `hot_reload/super_class_changed` (16ms)
- `hot_reload/super_getter_rebound_to_method` (5ms)
- `hot_reload/tear_off_add_arguments` (7ms)
- `hot_reload/tear_off_add_arguments2` (8ms)
- `hot_reload/tear_off_add_arguments3` (8ms)
- `hot_reload/tear_off_class_identity` (5ms)
- `hot_reload/tear_off_generic_super_getter` (7ms)
- `hot_reload/tear_off_instance_equality` (13ms)
- `hot_reload/tear_off_library_identity` (4ms)
- `hot_reload/tear_off_list_set` (45ms)
- `hot_reload/tear_off_remove` (26ms)
- `hot_reload/tear_off_super_getter` (11ms)
- `hot_reload/timer_test` (407ms)
- `hot_reload/top_level_field_added` (8ms)
- `hot_reload/top_level_parse_error` (33ms)
- `hot_reload/type_identity` (21ms)
- `hot_reload/type_identity_generic` (14ms)
- `hot_reload/type_identity_parameter` (8ms)
- `hot_reload/typedef_add_parameter` (8ms)
- `hot_reload/typedef_to_not_typedef` (8ms)

</details>

<details><summary>Failing hot_reload tests (1)</summary>

| Test | Status | Error |
|------|--------|-------|
| `hot_reload/tear_off_parameter_count_mismatch` | `failExpect` | `ExpectException: Expect.throws<ArgumentError>(actual: <NoSuchMethodError: No static method '<X>' declared in class '<X>'.> of type D4rtNo...` |

</details>

## Language Suite by Category

| Category | Executed | Pass | Pass % | Failed | Skipped |
|----------|---------:|-----:|-------:|-------:|--------:|
| `abstract` | 5 | 5 | 100.0% | 0 | 8 |
| `accessor_conflict` | 6 | 0 | 0.0% | 6 | 0 |
| `anonymous_methods` | 0 | 0 | 0.0% | 0 | 27 |
| `argument` | 3 | 3 | 100.0% | 0 | 2 |
| `assert` | 7 | 5 | 71.4% | 2 | 4 |
| `assign` | 2 | 2 | 100.0% | 0 | 3 |
| `async` | 112 | 91 | 81.3% | 21 | 70 |
| `async_nested` | 41 | 41 | 100.0% | 0 | 0 |
| `async_star` | 37 | 18 | 48.6% | 19 | 4 |
| `await` | 16 | 10 | 62.5% | 6 | 1 |
| `bool` | 5 | 4 | 80.0% | 1 | 1 |
| `call` | 103 | 98 | 95.1% | 5 | 29 |
| `canonicalize` | 9 | 7 | 77.8% | 2 | 0 |
| `cascade` | 7 | 7 | 100.0% | 0 | 1 |
| `class` | 15 | 15 | 100.0% | 0 | 57 |
| `class_modifiers` | 45 | 43 | 95.6% | 2 | 55 |
| `closure` | 59 | 52 | 88.1% | 7 | 11 |
| `closure_creation_order` | 1 | 1 | 100.0% | 0 | 13 |
| `closure_promotion_soundness` | 1 | 0 | 0.0% | 1 | 1 |
| `compile_time_constant` | 29 | 29 | 100.0% | 0 | 42 |
| `const` | 80 | 72 | 90.0% | 8 | 101 |
| `const_functions` | 0 | 0 | 0.0% | 0 | 39 |
| `constants_2018` | 14 | 14 | 100.0% | 0 | 46 |
| `constructor` | 50 | 47 | 94.0% | 3 | 113 |
| `control_flow_collections` | 26 | 18 | 69.2% | 8 | 137 |
| `covariant` | 36 | 33 | 91.7% | 3 | 52 |
| `covariant_override` | 2 | 1 | 50.0% | 1 | 0 |
| `deferred` | 35 | 29 | 82.9% | 6 | 21 |
| `dot_shorthands` | 42 | 37 | 88.1% | 5 | 25 |
| `double` | 12 | 12 | 100.0% | 0 | 2 |
| `double_literals` | 3 | 1 | 33.3% | 2 | 280 |
| `dynamic` | 9 | 6 | 66.7% | 3 | 3 |
| `enum` | 9 | 7 | 77.8% | 2 | 20 |
| `exception` | 47 | 42 | 89.4% | 5 | 27 |
| `export` | 13 | 12 | 92.3% | 1 | 5 |
| `extension_methods` | 35 | 35 | 100.0% | 0 | 22 |
| `extension_type` | 22 | 18 | 81.8% | 4 | 12 |
| `external_abstract_fields` | 4 | 2 | 50.0% | 2 | 40 |
| `factory` | 7 | 6 | 85.7% | 1 | 33 |
| `field` | 28 | 23 | 82.1% | 5 | 20 |
| `final` | 8 | 7 | 87.5% | 1 | 11 |
| `function` | 35 | 31 | 88.6% | 4 | 74 |
| `function_subtype` | 63 | 59 | 93.7% | 4 | 0 |
| `function_type` | 100 | 100 | 100.0% | 0 | 0 |
| `generic` | 122 | 121 | 99.2% | 1 | 43 |
| `generic_methods` | 43 | 39 | 90.7% | 4 | 7 |
| `getter` | 13 | 10 | 76.9% | 3 | 12 |
| `identifier` | 18 | 16 | 88.9% | 2 | 132 |
| `identity` | 11 | 11 | 100.0% | 0 | 4 |
| `if` | 4 | 4 | 100.0% | 0 | 0 |
| `if_null` | 16 | 16 | 100.0% | 0 | 32 |
| `implicit_creation` | 53 | 52 | 98.1% | 1 | 35 |
| `implicit_downcast_during` | 0 | 0 | 0.0% | 0 | 41 |
| `import` | 14 | 10 | 71.4% | 4 | 9 |
| `inference` | 8 | 4 | 50.0% | 4 | 5 |
| `inference_update_1` | 0 | 0 | 0.0% | 0 | 9 |
| `inference_update_2` | 0 | 0 | 0.0% | 0 | 50 |
| `inference_update_3` | 0 | 0 | 0.0% | 0 | 52 |
| `inference_update_4` | 0 | 0 | 0.0% | 0 | 8 |
| `inference_using_bounds` | 4 | 4 | 100.0% | 0 | 6 |
| `initializing_formal` | 4 | 2 | 50.0% | 2 | 3 |
| `instance` | 4 | 4 | 100.0% | 0 | 3 |
| `instantiate_to_bound` | 1 | 1 | 100.0% | 0 | 0 |
| `interceptor` | 8 | 8 | 100.0% | 0 | 0 |
| `interface` | 5 | 5 | 100.0% | 0 | 13 |
| `invalid_returns` | 2 | 2 | 100.0% | 0 | 74 |
| `is` | 12 | 11 | 91.7% | 1 | 6 |
| `label` | 1 | 1 | 100.0% | 0 | 4 |
| `lazy` | 10 | 8 | 80.0% | 2 | 0 |
| `least_upper_bound` | 3 | 3 | 100.0% | 0 | 4 |
| `library` | 11 | 9 | 81.8% | 2 | 7 |
| `list` | 18 | 16 | 88.9% | 2 | 16 |
| `loop` | 23 | 22 | 95.7% | 1 | 4 |
| `main` | 14 | 14 | 100.0% | 0 | 3 |
| `malbounded` | 2 | 2 | 100.0% | 0 | 10 |
| `malformed` | 2 | 2 | 100.0% | 0 | 19 |
| `map` | 18 | 17 | 94.4% | 1 | 13 |
| `metadata` | 13 | 13 | 100.0% | 0 | 3 |
| `method` | 11 | 10 | 90.9% | 1 | 13 |
| `mixin` | 99 | 83 | 83.8% | 16 | 67 |
| `mixin_constructor_forwarding` | 5 | 4 | 80.0% | 1 | 12 |
| `mixin_declaration` | 44 | 42 | 95.5% | 2 | 99 |
| `mixin_legacy` | 0 | 0 | 0.0% | 0 | 106 |
| `named_arguments_anywhere` | 2 | 0 | 0.0% | 2 | 1 |
| `new` | 1 | 1 | 100.0% | 0 | 6 |
| `nnbd` | 307 | 295 | 96.1% | 12 | 243 |
| `no_such_method` | 18 | 14 | 77.8% | 4 | 1 |
| `nonfunction_type_aliases` | 65 | 58 | 89.2% | 7 | 24 |
| `nosuchmethod_forwarding` | 10 | 5 | 50.0% | 5 | 1 |
| `null` | 10 | 9 | 90.0% | 1 | 3 |
| `null_aware` | 7 | 4 | 57.1% | 3 | 5 |
| `null_aware_elements` | 8 | 5 | 62.5% | 3 | 9 |
| `number` | 9 | 8 | 88.9% | 1 | 5 |
| `operator` | 52 | 46 | 88.5% | 6 | 23 |
| `optimize` | 61 | 58 | 95.1% | 3 | 1 |
| `override` | 297 | 296 | 99.7% | 1 | 211 |
| `parameter` | 27 | 25 | 92.6% | 2 | 19 |
| `part` | 7 | 5 | 71.4% | 2 | 30 |
| `patterns` | 63 | 63 | 100.0% | 0 | 52 |
| `prefix` | 24 | 22 | 91.7% | 2 | 17 |
| `primary_constructors` | 24 | 23 | 95.8% | 1 | 37 |
| `private` | 12 | 6 | 50.0% | 6 | 6 |
| `private_named_parameters` | 6 | 5 | 83.3% | 1 | 8 |
| `promotion_chain_intersection_join` | 4 | 4 | 100.0% | 0 | 2 |
| `propagate` | 8 | 7 | 87.5% | 1 | 0 |
| `records` | 24 | 13 | 54.2% | 11 | 2 |
| `redirecting` | 12 | 9 | 75.0% | 3 | 8 |
| `reg_exp` | 4 | 4 | 100.0% | 0 | 0 |
| `regress` | 265 | 236 | 89.1% | 29 | 93 |
| `remove_old_function_syntax` | 0 | 0 | 0.0% | 0 | 4 |
| `resolution` | 3 | 3 | 100.0% | 0 | 0 |
| `return` | 3 | 3 | 100.0% | 0 | 1 |
| `rewrite` | 16 | 16 | 100.0% | 0 | 1 |
| `root` | 10 | 6 | 60.0% | 4 | 6 |
| `scaling` | 1 | 1 | 100.0% | 0 | 0 |
| `script` | 1 | 1 | 100.0% | 0 | 2 |
| `sealed_class` | 7 | 7 | 100.0% | 0 | 9 |
| `set_literals` | 8 | 5 | 62.5% | 3 | 31 |
| `setter` | 14 | 12 | 85.7% | 2 | 10 |
| `sound_flow_analysis` | 28 | 28 | 100.0% | 0 | 0 |
| `spread_collections` | 14 | 9 | 64.3% | 5 | 50 |
| `stack_trace` | 0 | 0 | 0.0% | 0 | 10 |
| `static` | 24 | 24 | 100.0% | 0 | 25 |
| `string` | 43 | 39 | 90.7% | 4 | 20 |
| `subtyping_static` | 3 | 1 | 33.3% | 2 | 0 |
| `super` | 44 | 40 | 90.9% | 4 | 19 |
| `superinterface_variance` | 6 | 6 | 100.0% | 0 | 193 |
| `switch` | 29 | 27 | 93.1% | 2 | 17 |
| `symbol` | 4 | 3 | 75.0% | 1 | 1 |
| `sync_star` | 22 | 20 | 90.9% | 2 | 17 |
| `syntax` | 8 | 8 | 100.0% | 0 | 62 |
| `test_runner` | 0 | 0 | 0.0% | 0 | 5 |
| `this` | 20 | 20 | 100.0% | 0 | 32 |
| `this_promotion` | 3 | 1 | 33.3% | 2 | 6 |
| `top_level` | 10 | 10 | 100.0% | 0 | 9 |
| `type` | 15 | 15 | 100.0% | 0 | 9 |
| `type_object` | 15 | 11 | 73.3% | 4 | 3 |
| `type_promotion` | 22 | 22 | 100.0% | 0 | 7 |
| `type_variable` | 23 | 23 | 100.0% | 0 | 23 |
| `typedef` | 7 | 5 | 71.4% | 2 | 17 |
| `unsorted` | 151 | 138 | 91.4% | 13 | 234 |
| `value_class` | 2 | 0 | 0.0% | 2 | 2 |
| `variable` | 30 | 29 | 96.7% | 1 | 29 |
| `variance` | 0 | 0 | 0.0% | 0 | 58 |
| `void` | 25 | 25 | 100.0% | 0 | 23 |
| `why_not_promoted` | 0 | 0 | 0.0% | 0 | 14 |
| `wildcard_variables` | 20 | 18 | 90.0% | 2 | 7 |

