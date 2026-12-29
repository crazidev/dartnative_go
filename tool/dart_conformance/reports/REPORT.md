# Dart SDK Conformance Report (`tom_d4rt_ast`)

- **Upstream `dart-lang/sdk` commit:** `39251cc9a906`
- **Host Dart SDK:** `3.14.4`
- **Run duration:** `199.4s`
- **Generated (UTC):** `2026-12-29T18:53:17.350347Z`

## Summary

| Suite | Executed | Pass | Pass % | Compile Fail | Expect Fail | Runtime Fail | Reload Fail | Timeout | Skipped (Static / Unsup) |
|-------|---------:|-----:|-------:|-------------:|------------:|-------------:|------------:|--------:|-------------------------:|
| `language` | 3757 | 3458 | **92.0%** | 3 | 212 | 72 | 0 | 12 | 4099 (3629 / 470) |
| `hot_reload` | 151 | 150 | **99.3%** | 0 | 1 | 0 | 0 | 0 | 21 (0 / 21) |
| **Total** | **3908** | **3608** | **92.3%** | 3 | 213 | 72 | 0 | 12 | 4120 (3629 / 491) |

## Baseline Diff

- **Regressions (pass → fail):** 1
- **Improvements (fail → pass):** 53
- **Added:** 0
- **Removed:** 0

### Regressions

- `language/closure/parameter_default_type_inference_test` (`failTimeout`): TimeoutException (hard kill)

### Improvements

- `language/accessor_conflict/export2_test`
- `language/accessor_conflict/export_test`
- `language/accessor_conflict/import2_test`
- `language/accessor_conflict/import_prefixed2_test`
- `language/accessor_conflict/import_prefixed_test`
- `language/accessor_conflict/import_test`
- `language/assert/initializer_test`
- `language/assert/with_message_test`
- `language/async_star/basic_test`
- `language/async_star/regression_fisk_test`
- `language/async_star/yield_expressions_test`
- `language/async_star/zone_test`
- `language/await/null_aware_test`
- `language/call/method_must_not_be_field_test/03`
- `language/call/method_must_not_be_getter_test/03`
- `language/const/objects_are_immutable_test`
- `language/constructor/unnamed_new_test`
- `language/control_flow_collections/for_runtime_error_test`
- `language/deferred/not_loaded_check_test`
- `language/deferred/redirecting_factory_test`
- `language/dynamic/set_test`
- `language/exception/finally8_test`
- `language/exception/finally9_test`
- `language/field/type_check2_test/01`
- `language/function/type_parameter2_test`
- `language/getter/setter_in_lib_test`
- `language/mixin/covariant_mixin_stub_test`
- `language/mixin/extends_field_test`
- `language/mixin/field_test`
- `language/mixin/forwarding_stub_set_test`
- `language/mixin/lib_extends_field_test`
- `language/mixin/type_parameters_mixin_extends_test`
- `language/mixin/type_parameters_mixin_test`
- `language/mixin/type_parameters_super_extends_test`
- `language/mixin/type_parameters_super_test`
- `language/nnbd/syntax/late_modifier_runtime_error_test`
- `language/no_such_method/private_setter_test/01`
- `language/null_aware/opt_test`
- `language/operator/equality_test`
- `language/prefix/prefix101_test`
- `language/records/equality_non_reflexive_test`
- `language/records/simple/dynamic_field_access_2_test`
- `language/records/simple/dynamic_field_access_test`
- `language/records/simple/equals_and_hashcode_test`
- `language/records/simple/overridden_runtimetype_test`
- `language/records/simple/positional_field_access_start_from_1_test`
- `language/redirecting/factory_upcast_test/01`
- `language/regress/regress23408_test`
- `language/spread_collections/runtime_error_test`
- `language/unsorted/hello_script_test`

## Top Failure Clusters

| # | Count | Failure Signature | Sample Tests |
|--:|------:|-------------------|--------------|
| 1 | 19 | `[language:failExpect] ExpectException: Expect.isTrue(false) fails.` | `language/bool/has_environment_test`, `language/canonicalize/const3_test`, `language/const/nested_test` |
| 2 | 11 | `[language:failExpect] ExpectException: Expect.throwsTypeError(did not throw) fails.` | `language/closure/partial_instantiation_eager_bounds_check_test`, `language/covariant/subtyping_test`, `language/extension_type/covariant_contravariant_check_test` |
| 3 | 10 | `[language:failExpect] ExpectException: Expect.throws(did not throw) fails.` | `language/call/implicit_tearoff_exceptions_test`, `language/constructor/external_constructor_test`, `language/covariant/callable_class_field_getter_test` |
| 4 | 9 | `[language:failExpect] ExpectException: Expect.isFalse(true) fails.` | `language/async/congruence_top_level_test`, `language/closure/param_null_to_object_test`, `language/function_subtype/bound_closure7_test` |
| 5 | 8 | `[language:failExpect] ExpectException: Expect.throwsNoSuchMethodError(did not throw) fails.` | `language/closure/closure3_test`, `language/external_abstract_fields/external_fields_test`, `language/identifier/naming_test` |
| 6 | 7 | `[language:failTimeout] TimeoutException (hard kill)` | `language/async/await_flatten_test`, `language/async/await_type_check_test`, `language/async/derive_future_type_test` |
| 7 | 6 | `[language:failRuntime] type '<X>' is not a subtype of type '<X>' of '<X>'` | `language/constructor/tear_off_test`, `language/named_arguments_anywhere/order_side_effects_ok_test`, `language/records/closure_flow_test` |
| 8 | 5 | `[language:failTimeout] TimeoutException after 0:00:15.000000: Future not completed` | `language/async_star/cancel_and_throw_in_finally_test`, `language/async_star/yield_test`, `language/async_star/yieldstar_test` |
| 9 | 5 | `[language:failExpect] ExpectException: Expect.equals(expected: <int>, actual: <dynamic>) fails.` | `language/await_type_test`, `language/nonfunction_type_aliases/infer_aliased_factory_invocation_06_test`, `language/nonfunction_type_aliases/infer_aliased_instance_creation_06_test` |
| 10 | 4 | `[language:failExpect] ExpectException: Expect.equals(expected: <1>, actual: <0>) fails.` | `language/class_modifiers/base/base_mixin_typedef_with_test`, `language/loop/for_variable_capture_test`, `language/regress/regress46867_test` |
| 11 | 4 | `[language:failExpect] ExpectException: Expect.equals(expected: <false>, actual: <true>) fails.` | `language/generic_methods/generic_class_tearoff_test`, `language/is/is2_test`, `language/list/is_test` |
| 12 | 3 | `[language:failExpect] Runtime Error: Native error during static bridged method call '<X>' on Expect: ExpectException: Expect.equals(expected: <42>, actual: <3>...` | `language/async/await_test/none`, `language/async/await_test/02`, `language/async/await_test/03` |
| 13 | 3 | `[language:failRuntime] Assertion failed: "<X>"` | `language/closure/identity_equality_tearoff_test`, `language/nnbd/normalization/generic_function_transitive_never_bound_test`, `language/null_aware_elements/const_literals_5_test` |
| 14 | 3 | `[language:failRuntime] type '<X>' is not a subtype of type '<X>' in type cast` | `language/extension_type/yield_test`, `language/inference/issue_33298_test`, `language/library/juxtaposition_test` |
| 15 | 3 | `[language:failExpect] ExpectException: Expect.equals(expected: <(B) => B>, actual: <(Object?) => dynamic>) fails.` | `language/mixin/type_parameter_inference_previous_mixin_test`, `language/mixin/type_parameter_inference_test/none`, `language/mixin/type_parameter_inference_test/01` |
| 16 | 3 | `[language:failRuntime] Runtime Error: Class '<X>' does not have an unnamed constructor that accepts arguments.` | `language/mixin_constructor_forwarding/mixin_constructor_parameter_forwarding_test`, `language/value_class/creates_constructor_test`, `language/value_class/creates_equals_test` |
| 17 | 2 | `[language:failCompile] AstCompileException: Parse error at /home/antigravity/crazidev/dartnative_go/tool/dart_conformance/.sdk_cache/tests/language/unsorted/par...` | `language/unsorted/parse_function_named_Function_test`, `language/unsorted/parse_function_named_builtin_async_test` |
| 18 | 2 | `[language:failExpect] ExpectException: Expect.equals(expected: <42>, actual: <-1>) fails.` | `language/async/cascade_test`, `language/super/call2_test` |
| 19 | 2 | `[language:failRuntime] Unimplemented Error: An '<X>' in the initializer of a '<X>' loop that declares more than one variable is not supported (for example 'for ...` | `language/async/continue_label_test/await_in_init`, `language/async/continue_label_test/await_in_update` |
| 20 | 2 | `[language:failExpect] Runtime Error: Native error during static bridged method call '<X>' on Expect: ExpectException: Expect.equals(expected: <null>, actual: <...` | `language/async/throw_in_catch_test/none`, `language/async/throw_in_catch_test/forceAwait` |
| 21 | 2 | `[language:failExpect] Runtime Error: Native error during static bridged method call '<X>' on Expect: ExpectException: Expect.deepEquals(at [], length expected:...` | `language/async_star/cancel_test`, `language/async_star/cancel_while_paused_at_yield_test` |
| 22 | 2 | `[language:failRuntime] NoSuchMethodError: Class '<X>' has no instance method '<X>'.` | `language/await/await_with_no_context_test`, `language/no_such_method/no_such_method_test` |
| 23 | 2 | `[language:failExpect] Runtime Error: Native error during static bridged method call '<X>' on Expect: ExpectException: Expect.equals(expected: <42>, actual: <nu...` | `language/async/await_catch_regression_test`, `language/unsorted/invocation_mirror_test` |
| 24 | 2 | `[language:failExpect] Runtime Error: Native error during static bridged method call '<X>' on Expect: ExpectException: Expect.isTrue(false) fails.` | `language/exception/sync_throw_ref_test`, `language/regress/regress30339_test` |
| 25 | 2 | `[language:failExpect] ExpectException: Expect.equals(expected: <b.a.>, actual: <a.b.>) fails.` | `language/field/initialization_order_test/none`, `language/final/field_initialization_order_test` |

## Hot Reload Suite Breakdown (150/151 passing)

<details><summary>Passing hot_reload tests (150)</summary>

- `hot_reload/add_library_imports` (61ms)
- `hot_reload/add_new_static_field` (28ms)
- `hot_reload/async_call_deleted_top_level_function_vm` (34ms)
- `hot_reload/async_call_top_level_function_parameters_change_vm` (24ms)
- `hot_reload/bad_class` (61ms)
- `hot_reload/call_deleted_class_factory_constructor` (37ms)
- `hot_reload/call_deleted_class_factory_constructor_arity_change` (12ms)
- `hot_reload/call_deleted_class_factory_constructor_class_deleted` (6ms)
- `hot_reload/call_deleted_class_function` (58ms)
- `hot_reload/call_deleted_class_function_arity_change` (22ms)
- `hot_reload/call_deleted_class_function_evaluation_order` (40ms)
- `hot_reload/call_deleted_class_generative_constructor` (11ms)
- `hot_reload/call_deleted_class_generative_constructor_arity_change` (7ms)
- `hot_reload/call_deleted_class_generative_constructor_class_deleted` (14ms)
- `hot_reload/call_deleted_class_getter` (6ms)
- `hot_reload/call_deleted_class_setter` (16ms)
- `hot_reload/call_deleted_class_setter_evaluation_order` (13ms)
- `hot_reload/call_deleted_instance_getter_vm` (33ms)
- `hot_reload/call_deleted_instance_method_vm` (17ms)
- `hot_reload/call_deleted_instance_setter_vm` (15ms)
- `hot_reload/call_deleted_super_field_getter` (67ms)
- `hot_reload/call_deleted_super_field_setter` (68ms)
- `hot_reload/call_deleted_super_function` (8ms)
- `hot_reload/call_deleted_super_function_arity_change` (13ms)
- `hot_reload/call_deleted_super_getter` (5ms)
- `hot_reload/call_deleted_super_setter` (9ms)
- `hot_reload/call_deleted_top_level_add_type_arguments` (22ms)
- `hot_reload/call_deleted_top_level_function` (5ms)
- `hot_reload/call_deleted_top_level_function_arity_change` (8ms)
- `hot_reload/call_deleted_top_level_function_evaluation_order` (18ms)
- `hot_reload/call_deleted_top_level_function_library_deleted` (10ms)
- `hot_reload/call_deleted_top_level_getter` (13ms)
- `hot_reload/call_deleted_top_level_missing_passing_type_arguments` (12ms)
- `hot_reload/call_deleted_top_level_remove_type_arguments` (11ms)
- `hot_reload/call_deleted_top_level_setter` (14ms)
- `hot_reload/call_deleted_top_level_setter_evaluation_order` (21ms)
- `hot_reload/call_instance_getter_return_change_vm` (26ms)
- `hot_reload/call_instance_method_parameters_change_vm` (14ms)
- `hot_reload/call_instance_method_return_change_vm` (13ms)
- `hot_reload/call_instance_setter_type_change_vm` (8ms)
- `hot_reload/change_instance_format0` (14ms)
- `hot_reload/change_instance_format1` (8ms)
- `hot_reload/change_instance_format2` (7ms)
- `hot_reload/change_instance_format3` (5ms)
- `hot_reload/change_instance_format4` (15ms)
- `hot_reload/change_instance_format5_vm` (10ms)
- `hot_reload/change_instance_format6` (12ms)
- `hot_reload/change_instance_format7` (7ms)
- `hot_reload/change_instance_format8` (9ms)
- `hot_reload/change_instance_format9` (16ms)
- `hot_reload/change_mixin_member_body` (26ms)
- `hot_reload/class_added` (18ms)
- `hot_reload/class_field_added` (12ms)
- `hot_reload/class_field_removed` (6ms)
- `hot_reload/class_removed` (15ms)
- `hot_reload/compile_base_class` (13ms)
- `hot_reload/compile_generics` (11ms)
- `hot_reload/complex_inheritance_change` (25ms)
- `hot_reload/const_field_update` (12ms)
- `hot_reload/const_to_non_const_class` (8ms)
- `hot_reload/const_to_non_const_class_empty` (14ms)
- `hot_reload/constant_identical` (20ms)
- `hot_reload/constant_nonidentical` (31ms)
- `hot_reload/constructor_changed` (24ms)
- `hot_reload/cross_module_super` (14ms)
- `hot_reload/delete_static_field` (62ms)
- `hot_reload/dynamic_call_deleted_instance_getter` (8ms)
- `hot_reload/dynamic_call_instance_getter_return_change` (10ms)
- `hot_reload/enum_addition` (83ms)
- `hot_reload/enum_delete` (50ms)
- `hot_reload/enum_equality` (5ms)
- `hot_reload/enum_identical` (15ms)
- `hot_reload/enum_identity_reload` (11ms)
- `hot_reload/enum_in_main_library_modified` (14ms)
- `hot_reload/enum_referent_shape_change_add` (9ms)
- `hot_reload/enum_reorder_identical` (4ms)
- `hot_reload/enum_retained_hash` (67ms)
- `hot_reload/enum_shape_change` (6ms)
- `hot_reload/enum_shape_change_add` (6ms)
- `hot_reload/enum_shape_change_remove` (4ms)
- `hot_reload/enum_to_not_enum` (3ms)
- `hot_reload/enum_values_to_string` (6ms)
- `hot_reload/enum_with_set` (9ms)
- `hot_reload/existing_field_changes_type` (6ms)
- `hot_reload/existing_field_changes_type_indirect` (15ms)
- `hot_reload/existing_field_changes_type_indirect_function` (58ms)
- `hot_reload/existing_field_changes_type_indirect_generic` (35ms)
- `hot_reload/existing_field_changes_type_no_initializer` (19ms)
- `hot_reload/existing_static_field_changes_type` (19ms)
- `hot_reload/existing_static_field_changes_type_indirect` (16ms)
- `hot_reload/existing_static_field_changes_type_indirect_function` (7ms)
- `hot_reload/existing_static_field_changes_type_indirect_generic` (11ms)
- `hot_reload/function_replacement` (3ms)
- `hot_reload/general_test` (48ms)
- `hot_reload/generic_constructor_tear_off` (29ms)
- `hot_reload/implicit_constructor_changed` (7ms)
- `hot_reload/imported_mixin_function` (33ms)
- `hot_reload/library_hide` (35ms)
- `hot_reload/library_import_added` (13ms)
- `hot_reload/library_import_removed` (5ms)
- `hot_reload/library_show` (25ms)
- `hot_reload/main_only` (7ms)
- `hot_reload/mixin_changed` (22ms)
- `hot_reload/not_enum_to_enum` (7ms)
- `hot_reload/not_typedef_to_typedef` (12ms)
- `hot_reload/patch_static_initializer_with_closure` (4ms)
- `hot_reload/run_new_field_initializers` (15ms)
- `hot_reload/run_new_field_initializers_cyclic_initialization` (11ms)
- `hot_reload/run_new_field_initializers_lazy` (16ms)
- `hot_reload/run_new_field_initializers_lazy_const` (11ms)
- `hot_reload/run_new_field_initializers_lazy_transitive` (23ms)
- `hot_reload/run_new_field_initializers_reference_static_field` (4ms)
- `hot_reload/run_new_field_initializers_super_class` (17ms)
- `hot_reload/run_new_field_initializers_syntax_error` (10ms)
- `hot_reload/run_new_field_initializers_syntax_error2` (18ms)
- `hot_reload/run_new_field_initializers_throws` (6ms)
- `hot_reload/run_new_field_initializers_with_consts` (7ms)
- `hot_reload/run_new_field_initializers_with_generics` (33ms)
- `hot_reload/saved_closure` (16ms)
- `hot_reload/shape_change_const_add_slot` (11ms)
- `hot_reload/shape_change_const_remove_slot` (8ms)
- `hot_reload/shape_change_mutual_reference` (11ms)
- `hot_reload/shape_change_retains_hash` (11ms)
- `hot_reload/shape_change_retains_hash_const` (7ms)
- `hot_reload/simple_const_field_update` (5ms)
- `hot_reload/static_field_initial_value_does_not_change` (5ms)
- `hot_reload/static_target_arity_change` (10ms)
- `hot_reload/static_tear_off_retains_hash` (6ms)
- `hot_reload/static_value_preserved` (4ms)
- `hot_reload/super_call_regress_59628` (5ms)
- `hot_reload/super_class_changed` (7ms)
- `hot_reload/super_getter_rebound_to_method` (5ms)
- `hot_reload/tear_off_add_arguments` (7ms)
- `hot_reload/tear_off_add_arguments2` (11ms)
- `hot_reload/tear_off_add_arguments3` (22ms)
- `hot_reload/tear_off_class_identity` (5ms)
- `hot_reload/tear_off_generic_super_getter` (7ms)
- `hot_reload/tear_off_instance_equality` (9ms)
- `hot_reload/tear_off_library_identity` (5ms)
- `hot_reload/tear_off_list_set` (41ms)
- `hot_reload/tear_off_remove` (5ms)
- `hot_reload/tear_off_super_getter` (4ms)
- `hot_reload/timer_test` (405ms)
- `hot_reload/top_level_field_added` (13ms)
- `hot_reload/top_level_parse_error` (19ms)
- `hot_reload/type_identity` (14ms)
- `hot_reload/type_identity_generic` (14ms)
- `hot_reload/type_identity_parameter` (12ms)
- `hot_reload/typedef_add_parameter` (18ms)
- `hot_reload/typedef_to_not_typedef` (25ms)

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
| `accessor_conflict` | 6 | 6 | 100.0% | 0 | 0 |
| `anonymous_methods` | 0 | 0 | 0.0% | 0 | 27 |
| `argument` | 3 | 3 | 100.0% | 0 | 2 |
| `assert` | 7 | 7 | 100.0% | 0 | 4 |
| `assign` | 2 | 2 | 100.0% | 0 | 3 |
| `async` | 112 | 91 | 81.3% | 21 | 70 |
| `async_nested` | 41 | 41 | 100.0% | 0 | 0 |
| `async_star` | 37 | 22 | 59.5% | 15 | 4 |
| `await` | 16 | 11 | 68.8% | 5 | 1 |
| `bool` | 5 | 4 | 80.0% | 1 | 1 |
| `call` | 103 | 100 | 97.1% | 3 | 29 |
| `canonicalize` | 9 | 7 | 77.8% | 2 | 0 |
| `cascade` | 7 | 7 | 100.0% | 0 | 1 |
| `class` | 15 | 15 | 100.0% | 0 | 57 |
| `class_modifiers` | 45 | 43 | 95.6% | 2 | 55 |
| `closure` | 59 | 51 | 86.4% | 8 | 11 |
| `closure_creation_order` | 1 | 1 | 100.0% | 0 | 13 |
| `closure_promotion_soundness` | 1 | 0 | 0.0% | 1 | 1 |
| `compile_time_constant` | 29 | 29 | 100.0% | 0 | 42 |
| `const` | 80 | 73 | 91.3% | 7 | 101 |
| `const_functions` | 0 | 0 | 0.0% | 0 | 39 |
| `constants_2018` | 14 | 14 | 100.0% | 0 | 46 |
| `constructor` | 50 | 48 | 96.0% | 2 | 113 |
| `control_flow_collections` | 26 | 19 | 73.1% | 7 | 137 |
| `covariant` | 36 | 33 | 91.7% | 3 | 52 |
| `covariant_override` | 2 | 1 | 50.0% | 1 | 0 |
| `deferred` | 35 | 31 | 88.6% | 4 | 21 |
| `dot_shorthands` | 42 | 37 | 88.1% | 5 | 25 |
| `double` | 12 | 12 | 100.0% | 0 | 2 |
| `double_literals` | 3 | 1 | 33.3% | 2 | 280 |
| `dynamic` | 9 | 7 | 77.8% | 2 | 3 |
| `enum` | 9 | 7 | 77.8% | 2 | 20 |
| `exception` | 47 | 44 | 93.6% | 3 | 27 |
| `export` | 13 | 12 | 92.3% | 1 | 5 |
| `extension_methods` | 35 | 35 | 100.0% | 0 | 22 |
| `extension_type` | 22 | 18 | 81.8% | 4 | 12 |
| `external_abstract_fields` | 4 | 2 | 50.0% | 2 | 40 |
| `factory` | 7 | 6 | 85.7% | 1 | 33 |
| `field` | 28 | 24 | 85.7% | 4 | 20 |
| `final` | 8 | 7 | 87.5% | 1 | 11 |
| `function` | 35 | 32 | 91.4% | 3 | 74 |
| `function_subtype` | 63 | 59 | 93.7% | 4 | 0 |
| `function_type` | 100 | 100 | 100.0% | 0 | 0 |
| `generic` | 122 | 121 | 99.2% | 1 | 43 |
| `generic_methods` | 43 | 39 | 90.7% | 4 | 7 |
| `getter` | 13 | 11 | 84.6% | 2 | 12 |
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
| `mixin` | 99 | 92 | 92.9% | 7 | 67 |
| `mixin_constructor_forwarding` | 5 | 4 | 80.0% | 1 | 12 |
| `mixin_declaration` | 44 | 42 | 95.5% | 2 | 99 |
| `mixin_legacy` | 0 | 0 | 0.0% | 0 | 106 |
| `named_arguments_anywhere` | 2 | 0 | 0.0% | 2 | 1 |
| `new` | 1 | 1 | 100.0% | 0 | 6 |
| `nnbd` | 307 | 296 | 96.4% | 11 | 243 |
| `no_such_method` | 18 | 15 | 83.3% | 3 | 1 |
| `nonfunction_type_aliases` | 65 | 58 | 89.2% | 7 | 24 |
| `nosuchmethod_forwarding` | 10 | 5 | 50.0% | 5 | 1 |
| `null` | 10 | 9 | 90.0% | 1 | 3 |
| `null_aware` | 7 | 5 | 71.4% | 2 | 5 |
| `null_aware_elements` | 8 | 5 | 62.5% | 3 | 9 |
| `number` | 9 | 8 | 88.9% | 1 | 5 |
| `operator` | 52 | 47 | 90.4% | 5 | 23 |
| `optimize` | 61 | 58 | 95.1% | 3 | 1 |
| `override` | 297 | 296 | 99.7% | 1 | 211 |
| `parameter` | 27 | 25 | 92.6% | 2 | 19 |
| `part` | 7 | 5 | 71.4% | 2 | 30 |
| `patterns` | 63 | 63 | 100.0% | 0 | 52 |
| `prefix` | 24 | 23 | 95.8% | 1 | 17 |
| `primary_constructors` | 24 | 23 | 95.8% | 1 | 37 |
| `private` | 12 | 6 | 50.0% | 6 | 6 |
| `private_named_parameters` | 6 | 5 | 83.3% | 1 | 8 |
| `promotion_chain_intersection_join` | 4 | 4 | 100.0% | 0 | 2 |
| `propagate` | 8 | 7 | 87.5% | 1 | 0 |
| `records` | 24 | 19 | 79.2% | 5 | 2 |
| `redirecting` | 12 | 10 | 83.3% | 2 | 8 |
| `reg_exp` | 4 | 4 | 100.0% | 0 | 0 |
| `regress` | 265 | 237 | 89.4% | 28 | 93 |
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
| `spread_collections` | 14 | 10 | 71.4% | 4 | 50 |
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
| `unsorted` | 151 | 142 | 94.0% | 9 | 234 |
| `value_class` | 2 | 0 | 0.0% | 2 | 2 |
| `variable` | 30 | 29 | 96.7% | 1 | 29 |
| `variance` | 0 | 0 | 0.0% | 0 | 58 |
| `void` | 25 | 25 | 100.0% | 0 | 23 |
| `why_not_promoted` | 0 | 0 | 0.0% | 0 | 14 |
| `wildcard_variables` | 20 | 18 | 90.0% | 2 | 7 |

