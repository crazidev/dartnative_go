# Dart SDK Conformance Report (`tom_d4rt_ast`)

- **Upstream `dart-lang/sdk` commit:** `39251cc9a906`
- **Host Dart SDK:** `3.14.0`
- **Run duration:** `80.8s`
- **Generated (UTC):** `2026-12-26T09:00:44.955928Z`

## Summary

| Suite | Executed | Pass | Pass % | Compile Fail | Expect Fail | Runtime Fail | Reload Fail | Timeout | Skipped (Static / Unsup) |
|-------|---------:|-----:|-------:|-------------:|------------:|-------------:|------------:|--------:|-------------------------:|
| `language` | 3733 | 2789 | **74.7%** | 5 | 525 | 407 | 0 | 7 | 4123 (3592 / 531) |
| `hot_reload` | 151 | 124 | **82.1%** | 0 | 23 | 3 | 1 | 0 | 21 (0 / 21) |
| **Total** | **3884** | **2913** | **75.0%** | 5 | 548 | 410 | 1 | 7 | 4144 (3592 / 552) |

## Baseline Diff

- **Regressions (pass → fail):** 2
- **Improvements (fail → pass):** 117
- **Added:** 0
- **Removed:** 0

### Regressions

- `hot_reload/tear_off_generic_super_getter` (`failRuntime`): Too many type arguments for function '<X>'. Expected at most 0, got 1.
- `language/typedef/aliased_type_literal_instantiation_test` (`failExpect`): ExpectException: Expect.identical(expected: <<class C>>, actual: <C<int>>) fails.

### Improvements

- `hot_reload/compile_base_class`
- `language/async_nested/async_nested01_test`
- `language/async_nested/async_nested02_test`
- `language/async_nested/async_nested03_test`
- `language/async_nested/async_nested04_test`
- `language/async_nested/async_nested05_test`
- `language/async_nested/async_nested06_test`
- `language/async_nested/async_nested07_test`
- `language/async_nested/async_nested08_test`
- `language/async_nested/async_nested09_test`
- `language/async_nested/async_nested10_test`
- `language/async_nested/async_nested11_test`
- `language/async_nested/async_nested12_test`
- `language/async_nested/async_nested13_test`
- `language/async_nested/async_nested14_test`
- `language/async_nested/async_nested15_test`
- `language/async_nested/async_nested16_test`
- `language/async_nested/async_nested17_test`
- `language/async_nested/async_nested18_test`
- `language/async_nested/async_nested19_test`
- `language/async_nested/async_nested20_test`
- `language/async_nested/async_nested21_test`
- `language/async_nested/async_nested22_test`
- `language/async_nested/async_nested23_test`
- `language/async_nested/async_nested24_test`
- `language/async_nested/async_nested25_test`
- `language/async_nested/async_nested26_test`
- `language/async_nested/async_nested27_test`
- `language/async_nested/async_nested28_test`
- `language/async_nested/async_nested29_test`
- `language/async_nested/async_nested30_test`
- `language/async_nested/async_nested31_test`
- `language/async_nested/async_nested32_test`
- `language/async_nested/async_nested33_test`
- `language/async_nested/async_nested34_test`
- `language/async_nested/async_nested35_test`
- `language/async_nested/async_nested36_test`
- `language/async_nested/async_nested37_test`
- `language/async_nested/async_nested38_test`
- `language/async_nested/async_nested39_test`
- `language/async_nested/async_nested40_test`
- `language/async_nested/async_nested41_test`
- `language/control_flow_collections/if_await_test`
- `language/covariant/subtyping_with_mixin_test`
- `language/dot_shorthands/equality/equality_member_test`
- `language/dot_shorthands/equality/equality_selector_chain_test`
- `language/dot_shorthands/feature_enabled_test`
- `language/extension_methods/static_extension_deferred_double_import_test`
- `language/extension_methods/static_extension_inference_test`
- `language/extension_methods/static_extension_internal_resolution_0_test`

## Top Failure Clusters

| # | Count | Failure Signature | Sample Tests |
|--:|------:|-------------------|--------------|
| 1 | 68 | `[language:failExpect] ExpectException: Expect.isTrue(false) fails.` | `language/async/await_type_check_test`, `language/await/null_aware_test`, `language/bool/has_environment_test` |
| 2 | 46 | `[language:failExpect] ExpectException: Expect.isFalse(true) fails.` | `language/async/congruence_top_level_test`, `language/call/method_implicit_tear_off_test/02`, `language/call/method_implicit_tear_off_test/04` |
| 3 | 24 | `[language:failExpect] ExpectException: Expect.throws(did not throw) fails.` | `language/call/implicit_tearoff_exceptions_test`, `language/call/method_must_not_be_field_test/03`, `language/call/method_must_not_be_getter_test/03` |
| 4 | 21 | `[language:failExpect] ExpectException: Expect.throwsTypeError(did not throw) fails.` | `language/control_flow_collections/for_runtime_error_test`, `language/covariant/field_test`, `language/function/apply_generic2_test` |
| 5 | 20 | `[language:failExpect] ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <Instance of '<X>'>) fails.` | `language/nonfunction_type_aliases/infer_aliased_instance_creation_01_test`, `language/nonfunction_type_aliases/infer_aliased_instance_creation_03_test`, `language/nonfunction_type_aliases/infer_aliased_instance_creation_04_test` |
| 6 | 19 | `[language:failRuntime] type '<X>' is not a subtype of type '<X>' of '<X>'` | `language/call/method_implicit_tear_off_test/03`, `language/function/type_this_parameter_test`, `language/nnbd/static_errors/not_assigned_local_initializer_test/none` |
| 7 | 17 | `[language:failRuntime] Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` | `language/await/for_test`, `language/closure_creation_order/legacy_test`, `language/closure_promotion_soundness/basic_disabled_test` |
| 8 | 13 | `[language:failRuntime] Runtime Error: Undefined variable: runZoned (not bridged: zones intercept the control flow, scheduling and error handling the interpreter...` | `language/async/await_test/none`, `language/async/await_test/02`, `language/async/await_test/03` |
| 9 | 12 | `[language:failRuntime] Runtime Error: Class '<X>' has no static method or named constructor named '<X>'.` | `language/call/method_implicit_invoke_static_test/09`, `language/call/method_implicit_invoke_static_test/10`, `language/call/method_implicit_invoke_static_test/11` |
| 10 | 10 | `[language:failRuntime] Runtime Error: Undefined variable: T` | `language/call/implicit_tearoff_contravariant_check_test`, `language/closure/partial_instantiation_eager_bounds_check_test`, `language/closure/tearoff_bounds_instantiation_test` |
| 11 | 9 | `[language:failExpect] ExpectException: Expect.throwsNoSuchMethodError(did not throw) fails.` | `language/closure/closure3_test`, `language/external_abstract_fields/external_fields_test`, `language/mixin/extends_field_test` |
| 12 | 9 | `[language:failExpect] ExpectException: Expect.equals(expected: <false>, actual: <true>) fails.` | `language/function/type_parameter2_test`, `language/function/type_parameter_test`, `language/generic/instanceof_test` |
| 13 | 8 | `[language:failRuntime] Runtime Error: Assigning to undefined variable '<X>'.` | `language/async_star/cancel_and_throw_in_finally_test`, `language/async_star/throw_in_catch_test`, `language/control_flow_collections/for_variable_test` |
| 14 | 8 | `[language:failExpect] ExpectException: Expect.isTrue(false, '<X>') fails.` | `language/compile_time_constant/compile_time_constant10_test/none`, `language/const/inference_test`, `language/function_subtype/call0_test` |
| 15 | 8 | `[language:failExpect] ExpectException: Expect.equals(expected: <false>, actual: <true>), '<X>' fails.` | `language/function_subtype/bound_closure2_test`, `language/function_subtype/bound_closure5_test`, `language/function_subtype/bound_closure5a_test` |
| 16 | 8 | `[language:failExpect] ExpectException: Expect.isFalse(true, '<X>') fails.` | `language/function_subtype/bound_closure1_test`, `language/function_subtype/bound_closure3_test`, `language/function_subtype/bound_closure4_test` |
| 17 | 7 | `[language:failRuntime] NoSuchMethodError: Class '<X>' has no instance method '<X>'.` | `language/await/await_with_no_context_test`, `language/constructor/explicit_instantiation_syntax_test/none`, `language/constructor/explicit_instantiation_syntax_test/17` |
| 18 | 7 | `[language:failExpect] ExpectException: Expect.equals(expected: <1>, actual: <0>) fails.` | `language/await/started_immediately_test`, `language/class_modifiers/base/base_mixin_typedef_with_test`, `language/loop/for_variable_capture_test` |
| 19 | 7 | `[language:failRuntime] Runtime Error: Failed to load import "file:///home/antigravity/crazidev/dartnative_go/tool/dart_conformance/.sdk_cache/tests/language/cla...` | `language/class_modifiers/base/base_class_implement_test`, `language/class_modifiers/base/base_class_typedef_outside_of_library_test`, `language/class_modifiers/base/base_class_typedef_test` |
| 20 | 7 | `[language:failExpect] ExpectException: Expect.equals(expected: <true>, actual: <false>) fails.` | `language/const/ct_const_test`, `language/const/map4_test`, `language/function/local3_test` |
| 21 | 7 | `[language:failRuntime] Runtime Error: Constructor execution error for '<X>': Redirecting factory target '<X>' has no constructor named '<X>'.` | `language/constructor/default_class_implicit_constructor_test`, `language/malbounded/redirecting_factory_test/none`, `language/malbounded/redirecting_factory_test/01` |
| 22 | 7 | `[language:failRuntime] Runtime Error: Undefined property or method '<X>' on InterpretedExtensionType.` | `language/dot_shorthands/equality/equality_ctor_test`, `language/dot_shorthands/member/static_method_test`, `language/dot_shorthands/simple/null_aware_element_test` |
| 23 | 6 | `[language:failExpect] ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <T>) fails.` | `language/await_type_test`, `language/generic/field_mixin2_test`, `language/generic/field_mixin5_test` |
| 24 | 6 | `[language:failRuntime] Runtime Error: Attempted to call something that is not a function and has no '<X>' extension method. Got type: InterpretedInstance` | `language/call/argument_inference_test`, `language/call/implicit_tearoff_local_assignment_test`, `language/regress/regress21793_runtime_test` |
| 25 | 6 | `[language:failRuntime] Runtime Error: Positional fields must come before named fields in record literal.` | `language/record_literal_test`, `language/records/simple/dynamic_field_access_2_test`, `language/records/simple/equals_and_hashcode_test` |

## Hot Reload Suite Breakdown (124/151 passing)

<details><summary>Passing hot_reload tests (124)</summary>

- `hot_reload/add_library_imports` (260ms)
- `hot_reload/add_new_static_field` (473ms)
- `hot_reload/bad_class` (32ms)
- `hot_reload/call_deleted_class_factory_constructor` (79ms)
- `hot_reload/call_deleted_class_factory_constructor_arity_change` (19ms)
- `hot_reload/call_deleted_class_factory_constructor_class_deleted` (17ms)
- `hot_reload/call_deleted_class_function` (19ms)
- `hot_reload/call_deleted_class_function_arity_change` (8ms)
- `hot_reload/call_deleted_class_function_evaluation_order` (39ms)
- `hot_reload/call_deleted_class_generative_constructor` (123ms)
- `hot_reload/call_deleted_class_generative_constructor_arity_change` (19ms)
- `hot_reload/call_deleted_class_generative_constructor_class_deleted` (8ms)
- `hot_reload/call_deleted_class_getter` (9ms)
- `hot_reload/call_deleted_class_setter` (11ms)
- `hot_reload/call_deleted_class_setter_evaluation_order` (6ms)
- `hot_reload/call_deleted_instance_getter_vm` (9ms)
- `hot_reload/call_deleted_instance_method_vm` (16ms)
- `hot_reload/call_deleted_instance_setter_vm` (17ms)
- `hot_reload/call_deleted_super_field_getter` (9ms)
- `hot_reload/call_deleted_super_field_setter` (8ms)
- `hot_reload/call_deleted_super_function` (19ms)
- `hot_reload/call_deleted_super_function_arity_change` (24ms)
- `hot_reload/call_deleted_super_getter` (22ms)
- `hot_reload/call_deleted_super_setter` (118ms)
- `hot_reload/call_deleted_top_level_add_type_arguments` (12ms)
- `hot_reload/call_deleted_top_level_function` (9ms)
- `hot_reload/call_deleted_top_level_function_arity_change` (14ms)
- `hot_reload/call_deleted_top_level_function_evaluation_order` (11ms)
- `hot_reload/call_deleted_top_level_function_library_deleted` (8ms)
- `hot_reload/call_deleted_top_level_getter` (10ms)
- `hot_reload/call_deleted_top_level_missing_passing_type_arguments` (18ms)
- `hot_reload/call_deleted_top_level_remove_type_arguments` (13ms)
- `hot_reload/call_deleted_top_level_setter` (10ms)
- `hot_reload/call_deleted_top_level_setter_evaluation_order` (17ms)
- `hot_reload/call_instance_getter_return_change_vm` (23ms)
- `hot_reload/call_instance_method_return_change_vm` (5ms)
- `hot_reload/change_instance_format0` (51ms)
- `hot_reload/change_instance_format1` (111ms)
- `hot_reload/change_instance_format3` (10ms)
- `hot_reload/change_instance_format4` (12ms)
- `hot_reload/change_instance_format5_vm` (4ms)
- `hot_reload/change_instance_format6` (3ms)
- `hot_reload/change_instance_format7` (2ms)
- `hot_reload/change_instance_format8` (7ms)
- `hot_reload/change_instance_format9` (24ms)
- `hot_reload/change_mixin_member_body` (31ms)
- `hot_reload/class_added` (12ms)
- `hot_reload/class_field_added` (8ms)
- `hot_reload/class_field_removed` (7ms)
- `hot_reload/class_removed` (19ms)
- `hot_reload/compile_base_class` (40ms)
- `hot_reload/compile_generics` (244ms)
- `hot_reload/const_field_update` (14ms)
- `hot_reload/const_to_non_const_class` (8ms)
- `hot_reload/const_to_non_const_class_empty` (8ms)
- `hot_reload/constructor_changed` (22ms)
- `hot_reload/cross_module_super` (9ms)
- `hot_reload/delete_static_field` (15ms)
- `hot_reload/dynamic_call_deleted_instance_getter` (31ms)
- `hot_reload/dynamic_call_instance_getter_return_change` (23ms)
- `hot_reload/enum_addition` (63ms)
- `hot_reload/enum_delete` (16ms)
- `hot_reload/enum_equality` (5ms)
- `hot_reload/enum_identical` (3ms)
- `hot_reload/enum_identity_reload` (65ms)
- `hot_reload/enum_in_main_library_modified` (178ms)
- `hot_reload/enum_reorder_identical` (5ms)
- `hot_reload/enum_retained_hash` (35ms)
- `hot_reload/enum_shape_change` (6ms)
- `hot_reload/enum_shape_change_add` (8ms)
- `hot_reload/enum_shape_change_remove` (4ms)
- `hot_reload/enum_to_not_enum` (4ms)
- `hot_reload/enum_values_to_string` (6ms)
- `hot_reload/enum_with_set` (15ms)
- `hot_reload/existing_field_changes_type` (8ms)
- `hot_reload/existing_field_changes_type_no_initializer` (19ms)
- `hot_reload/function_replacement` (4ms)
- `hot_reload/general_test` (70ms)
- `hot_reload/implicit_constructor_changed` (16ms)
- `hot_reload/imported_mixin_function` (41ms)
- `hot_reload/library_hide` (265ms)
- `hot_reload/library_import_added` (20ms)
- `hot_reload/library_import_removed` (8ms)
- `hot_reload/library_show` (19ms)
- `hot_reload/main_only` (12ms)
- `hot_reload/not_enum_to_enum` (6ms)
- `hot_reload/not_typedef_to_typedef` (35ms)
- `hot_reload/patch_static_initializer_with_closure` (16ms)
- `hot_reload/run_new_field_initializers` (4ms)
- `hot_reload/run_new_field_initializers_cyclic_initialization` (6ms)
- `hot_reload/run_new_field_initializers_lazy` (6ms)
- `hot_reload/run_new_field_initializers_lazy_const` (7ms)
- `hot_reload/run_new_field_initializers_lazy_transitive` (13ms)
- `hot_reload/run_new_field_initializers_reference_static_field` (11ms)
- `hot_reload/run_new_field_initializers_super_class` (12ms)
- `hot_reload/run_new_field_initializers_syntax_error` (18ms)
- `hot_reload/run_new_field_initializers_syntax_error2` (9ms)
- `hot_reload/run_new_field_initializers_throws` (28ms)
- `hot_reload/saved_closure` (15ms)
- `hot_reload/shape_change_const_add_slot` (142ms)
- `hot_reload/shape_change_const_remove_slot` (11ms)
- `hot_reload/shape_change_mutual_reference` (7ms)
- `hot_reload/shape_change_retains_hash` (5ms)
- `hot_reload/shape_change_retains_hash_const` (10ms)
- `hot_reload/simple_const_field_update` (10ms)
- `hot_reload/static_field_initial_value_does_not_change` (5ms)
- `hot_reload/static_target_arity_change` (8ms)
- `hot_reload/static_tear_off_retains_hash` (9ms)
- `hot_reload/static_value_preserved` (4ms)
- `hot_reload/super_call_regress_59628` (10ms)
- `hot_reload/super_class_changed` (3ms)
- `hot_reload/super_getter_rebound_to_method` (7ms)
- `hot_reload/tear_off_add_arguments` (7ms)
- `hot_reload/tear_off_add_arguments2` (15ms)
- `hot_reload/tear_off_add_arguments3` (10ms)
- `hot_reload/tear_off_library_identity` (5ms)
- `hot_reload/tear_off_remove` (10ms)
- `hot_reload/tear_off_super_getter` (94ms)
- `hot_reload/timer_test` (411ms)
- `hot_reload/top_level_field_added` (94ms)
- `hot_reload/top_level_parse_error` (98ms)
- `hot_reload/type_identity_parameter` (5ms)
- `hot_reload/typedef_add_parameter` (93ms)
- `hot_reload/typedef_to_not_typedef` (6ms)

</details>

<details><summary>Failing hot_reload tests (27)</summary>

| Test | Status | Error |
|------|--------|-------|
| `hot_reload/async_call_deleted_top_level_function_vm` | `failExpect` | `ExpectException: Expect.isTrue(false) fails.` |
| `hot_reload/async_call_top_level_function_parameters_change_vm` | `failExpect` | `ExpectException: Expect.isTrue(false) fails.` |
| `hot_reload/call_instance_method_parameters_change_vm` | `failExpect` | `ExpectException: Expect.throws<NoSuchMethodError>(actual: <type '<X>' is not a subtype of type '<X>' of '<X>'> of type D4rtTypeError) fails.` |
| `hot_reload/call_instance_setter_type_change_vm` | `failExpect` | `ExpectException: Expect.throws<NoSuchMethodError>(actual: <type '<X>' is not a subtype of type '<X>' of '<X>'> of type D4rtTypeError) fails.` |
| `hot_reload/change_instance_format2` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/complex_inheritance_change` | `failExpect` | `ExpectException: Expect.type(<<instance of B>> is C) fails.` |
| `hot_reload/constant_identical` | `failExpect` | `ExpectException: Expect.identical(expected: <<instance of Fruit>>, actual: <<instance of Fruit>>) fails.` |
| `hot_reload/constant_nonidentical` | `failExpect` | `ExpectException: Expect.identical(expected: <<instance of Fruit>>, actual: <<instance of Fruit>>) fails.` |
| `hot_reload/enum_referent_shape_change_add` | `failReload` | `HotReloadConformanceException: Generation 1 reload failed: Runtime Error: Class '<X>' does not have an unnamed constructor that accepts a...` |
| `hot_reload/existing_field_changes_type_indirect` | `failExpect` | `ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <<instance of B>>) fails.` |
| `hot_reload/existing_field_changes_type_indirect_function` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/existing_field_changes_type_indirect_generic` | `failExpect` | `ExpectException: Expect.contains(expected: <type '<X>' is not a subtype of type '<X>'>, actual: <[]>) fails.` |
| `hot_reload/existing_static_field_changes_type` | `failExpect` | `ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <<instance of A>>) fails.` |
| `hot_reload/existing_static_field_changes_type_indirect` | `failExpect` | `ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <<instance of B>>) fails.` |
| `hot_reload/existing_static_field_changes_type_indirect_function` | `failExpect` | `ExpectException: Expect.contains(expected: <Closure: (A) => bool>, actual: <<fn <anonymous>>>) fails.` |
| `hot_reload/existing_static_field_changes_type_indirect_generic` | `failExpect` | `ExpectException: Expect.contains(expected: <type '<X>' is not a subtype of type '<X>'>, actual: <[]>) fails.` |
| `hot_reload/generic_constructor_tear_off` | `failRuntime` | `Runtime Error: Undefined property or method '<X>' on AppliedRuntimeType.` |
| `hot_reload/mixin_changed` | `failExpect` | `ExpectException: Expect.equals(expected: <mixin2>, actual: <mixin1>) fails.` |
| `hot_reload/run_new_field_initializers_with_consts` | `failExpect` | `ExpectException: Expect.identical(expected: <<instance of C>>, actual: <<instance of C>>) fails.` |
| `hot_reload/run_new_field_initializers_with_generics` | `failExpect` | `ExpectException: Expect.type(<null> is String) fails.` |
| `hot_reload/tear_off_class_identity` | `failRuntime` | `Runtime Error: Undefined static field '<X>' on class '<X>'.` |
| `hot_reload/tear_off_generic_super_getter` | `failRuntime` | `Too many type arguments for function '<X>'. Expected at most 0, got 1.` |
| `hot_reload/tear_off_instance_equality` | `failExpect` | `ExpectException: Expect.notIdentical(unexpected: <<fn foo>>, actual: <<fn foo>>) fails.` |
| `hot_reload/tear_off_list_set` | `failExpect` | `ExpectException: Expect.notIdentical(unexpected: <<fn foo>>, actual: <<fn foo>>) fails.` |
| `hot_reload/tear_off_parameter_count_mismatch` | `failExpect` | `ExpectException: Expect.throws<ArgumentError>(actual: <NoSuchMethodError: No static method '<X>' declared in class '<X>'.> of type D4rtNo...` |
| `hot_reload/type_identity` | `failExpect` | `ExpectException: Expect.identical(expected: <<class T>>, actual: <<class T>>) fails.` |
| `hot_reload/type_identity_generic` | `failExpect` | `ExpectException: Expect.identical(expected: <T<int>>, actual: <T<int>>) fails.` |

</details>

## Language Suite by Category

| Category | Executed | Pass | Pass % | Failed | Skipped |
|----------|---------:|-----:|-------:|-------:|--------:|
| `abstract` | 5 | 5 | 100.0% | 0 | 8 |
| `accessor_conflict` | 6 | 0 | 0.0% | 6 | 0 |
| `anonymous_methods` | 0 | 0 | 0.0% | 0 | 27 |
| `argument` | 3 | 3 | 100.0% | 0 | 2 |
| `assert` | 7 | 2 | 28.6% | 5 | 4 |
| `assign` | 2 | 2 | 100.0% | 0 | 3 |
| `async` | 112 | 90 | 80.4% | 22 | 70 |
| `async_nested` | 41 | 41 | 100.0% | 0 | 0 |
| `async_star` | 37 | 13 | 35.1% | 24 | 4 |
| `await` | 16 | 7 | 43.8% | 9 | 1 |
| `bool` | 5 | 1 | 20.0% | 4 | 1 |
| `call` | 103 | 78 | 75.7% | 25 | 29 |
| `canonicalize` | 9 | 1 | 11.1% | 8 | 0 |
| `cascade` | 7 | 6 | 85.7% | 1 | 1 |
| `class` | 15 | 15 | 100.0% | 0 | 57 |
| `class_modifiers` | 45 | 31 | 68.9% | 14 | 55 |
| `closure` | 59 | 44 | 74.6% | 15 | 11 |
| `closure_creation_order` | 1 | 0 | 0.0% | 1 | 13 |
| `closure_promotion_soundness` | 1 | 0 | 0.0% | 1 | 1 |
| `compile_time_constant` | 29 | 22 | 75.9% | 7 | 42 |
| `const` | 80 | 59 | 73.8% | 21 | 101 |
| `const_functions` | 0 | 0 | 0.0% | 0 | 39 |
| `constants_2018` | 14 | 6 | 42.9% | 8 | 46 |
| `constructor` | 50 | 37 | 74.0% | 13 | 113 |
| `control_flow_collections` | 26 | 10 | 38.5% | 16 | 137 |
| `covariant` | 36 | 30 | 83.3% | 6 | 52 |
| `covariant_override` | 2 | 1 | 50.0% | 1 | 0 |
| `deferred` | 35 | 27 | 77.1% | 8 | 21 |
| `dot_shorthands` | 42 | 10 | 23.8% | 32 | 25 |
| `double` | 12 | 12 | 100.0% | 0 | 2 |
| `double_literals` | 3 | 1 | 33.3% | 2 | 280 |
| `dynamic` | 9 | 4 | 44.4% | 5 | 3 |
| `enum` | 9 | 7 | 77.8% | 2 | 20 |
| `exception` | 47 | 38 | 80.9% | 9 | 27 |
| `export` | 13 | 9 | 69.2% | 4 | 5 |
| `extension_methods` | 35 | 10 | 28.6% | 25 | 22 |
| `extension_type` | 22 | 8 | 36.4% | 14 | 12 |
| `external_abstract_fields` | 4 | 2 | 50.0% | 2 | 40 |
| `factory` | 7 | 6 | 85.7% | 1 | 33 |
| `field` | 28 | 22 | 78.6% | 6 | 20 |
| `final` | 8 | 7 | 87.5% | 1 | 11 |
| `function` | 35 | 20 | 57.1% | 15 | 74 |
| `function_subtype` | 63 | 21 | 33.3% | 42 | 0 |
| `function_type` | 100 | 100 | 100.0% | 0 | 0 |
| `generic` | 122 | 82 | 67.2% | 40 | 43 |
| `generic_methods` | 43 | 26 | 60.5% | 17 | 7 |
| `getter` | 13 | 8 | 61.5% | 5 | 12 |
| `identifier` | 18 | 15 | 83.3% | 3 | 132 |
| `identity` | 11 | 11 | 100.0% | 0 | 4 |
| `if` | 4 | 4 | 100.0% | 0 | 0 |
| `if_null` | 16 | 16 | 100.0% | 0 | 32 |
| `implicit_creation` | 53 | 39 | 73.6% | 14 | 35 |
| `implicit_downcast_during` | 0 | 0 | 0.0% | 0 | 41 |
| `import` | 14 | 8 | 57.1% | 6 | 9 |
| `inference` | 8 | 3 | 37.5% | 5 | 5 |
| `inference_update_1` | 0 | 0 | 0.0% | 0 | 9 |
| `inference_update_2` | 0 | 0 | 0.0% | 0 | 50 |
| `inference_update_3` | 0 | 0 | 0.0% | 0 | 52 |
| `inference_update_4` | 0 | 0 | 0.0% | 0 | 8 |
| `inference_using_bounds` | 4 | 4 | 100.0% | 0 | 6 |
| `initializing_formal` | 4 | 2 | 50.0% | 2 | 3 |
| `instance` | 4 | 3 | 75.0% | 1 | 3 |
| `instantiate_to_bound` | 1 | 1 | 100.0% | 0 | 0 |
| `interceptor` | 8 | 8 | 100.0% | 0 | 0 |
| `interface` | 5 | 4 | 80.0% | 1 | 13 |
| `invalid_returns` | 2 | 0 | 0.0% | 2 | 74 |
| `is` | 12 | 9 | 75.0% | 3 | 6 |
| `label` | 1 | 1 | 100.0% | 0 | 4 |
| `lazy` | 10 | 6 | 60.0% | 4 | 0 |
| `least_upper_bound` | 3 | 2 | 66.7% | 1 | 4 |
| `library` | 11 | 8 | 72.7% | 3 | 7 |
| `list` | 18 | 15 | 83.3% | 3 | 16 |
| `loop` | 23 | 18 | 78.3% | 5 | 4 |
| `main` | 14 | 11 | 78.6% | 3 | 3 |
| `malbounded` | 2 | 0 | 0.0% | 2 | 10 |
| `malformed` | 2 | 2 | 100.0% | 0 | 19 |
| `map` | 18 | 16 | 88.9% | 2 | 13 |
| `metadata` | 13 | 12 | 92.3% | 1 | 3 |
| `method` | 11 | 8 | 72.7% | 3 | 13 |
| `mixin` | 99 | 80 | 80.8% | 19 | 67 |
| `mixin_constructor_forwarding` | 5 | 4 | 80.0% | 1 | 12 |
| `mixin_declaration` | 44 | 40 | 90.9% | 4 | 99 |
| `mixin_legacy` | 0 | 0 | 0.0% | 0 | 106 |
| `named_arguments_anywhere` | 2 | 0 | 0.0% | 2 | 1 |
| `new` | 1 | 1 | 100.0% | 0 | 6 |
| `nnbd` | 307 | 250 | 81.4% | 57 | 243 |
| `no_such_method` | 18 | 9 | 50.0% | 9 | 1 |
| `nonfunction_type_aliases` | 65 | 28 | 43.1% | 37 | 24 |
| `nosuchmethod_forwarding` | 10 | 5 | 50.0% | 5 | 1 |
| `null` | 10 | 7 | 70.0% | 3 | 3 |
| `null_aware` | 7 | 4 | 57.1% | 3 | 5 |
| `null_aware_elements` | 8 | 3 | 37.5% | 5 | 9 |
| `number` | 9 | 8 | 88.9% | 1 | 5 |
| `operator` | 52 | 41 | 78.8% | 11 | 23 |
| `optimize` | 61 | 54 | 88.5% | 7 | 1 |
| `override` | 297 | 296 | 99.7% | 1 | 211 |
| `parameter` | 27 | 24 | 88.9% | 3 | 19 |
| `part` | 7 | 5 | 71.4% | 2 | 30 |
| `patterns` | 63 | 44 | 69.8% | 19 | 52 |
| `prefix` | 24 | 20 | 83.3% | 4 | 17 |
| `primary_constructors` | 0 | 0 | 0.0% | 0 | 61 |
| `private` | 12 | 4 | 33.3% | 8 | 6 |
| `private_named_parameters` | 6 | 1 | 16.7% | 5 | 8 |
| `promotion_chain_intersection_join` | 4 | 4 | 100.0% | 0 | 2 |
| `propagate` | 8 | 7 | 87.5% | 1 | 0 |
| `records` | 24 | 6 | 25.0% | 18 | 2 |
| `redirecting` | 12 | 5 | 41.7% | 7 | 8 |
| `reg_exp` | 4 | 4 | 100.0% | 0 | 0 |
| `regress` | 265 | 212 | 80.0% | 53 | 93 |
| `remove_old_function_syntax` | 0 | 0 | 0.0% | 0 | 4 |
| `resolution` | 3 | 3 | 100.0% | 0 | 0 |
| `return` | 3 | 3 | 100.0% | 0 | 1 |
| `rewrite` | 16 | 16 | 100.0% | 0 | 1 |
| `root` | 10 | 3 | 30.0% | 7 | 6 |
| `scaling` | 1 | 1 | 100.0% | 0 | 0 |
| `script` | 1 | 1 | 100.0% | 0 | 2 |
| `sealed_class` | 7 | 5 | 71.4% | 2 | 9 |
| `set_literals` | 8 | 5 | 62.5% | 3 | 31 |
| `setter` | 14 | 11 | 78.6% | 3 | 10 |
| `sound_flow_analysis` | 28 | 26 | 92.9% | 2 | 0 |
| `spread_collections` | 14 | 8 | 57.1% | 6 | 50 |
| `stack_trace` | 0 | 0 | 0.0% | 0 | 10 |
| `static` | 24 | 20 | 83.3% | 4 | 25 |
| `string` | 43 | 38 | 88.4% | 5 | 20 |
| `subtyping_static` | 3 | 0 | 0.0% | 3 | 0 |
| `super` | 44 | 28 | 63.6% | 16 | 19 |
| `superinterface_variance` | 6 | 6 | 100.0% | 0 | 193 |
| `switch` | 29 | 21 | 72.4% | 8 | 17 |
| `symbol` | 4 | 1 | 25.0% | 3 | 1 |
| `sync_star` | 22 | 9 | 40.9% | 13 | 17 |
| `syntax` | 8 | 8 | 100.0% | 0 | 62 |
| `test_runner` | 0 | 0 | 0.0% | 0 | 5 |
| `this` | 20 | 18 | 90.0% | 2 | 32 |
| `this_promotion` | 3 | 0 | 0.0% | 3 | 6 |
| `top_level` | 10 | 9 | 90.0% | 1 | 9 |
| `type` | 15 | 8 | 53.3% | 7 | 9 |
| `type_object` | 15 | 5 | 33.3% | 10 | 3 |
| `type_promotion` | 22 | 18 | 81.8% | 4 | 7 |
| `type_variable` | 23 | 17 | 73.9% | 6 | 23 |
| `typedef` | 7 | 5 | 71.4% | 2 | 17 |
| `unsorted` | 151 | 123 | 81.5% | 28 | 234 |
| `value_class` | 2 | 0 | 0.0% | 2 | 2 |
| `variable` | 30 | 27 | 90.0% | 3 | 29 |
| `variance` | 0 | 0 | 0.0% | 0 | 58 |
| `void` | 25 | 20 | 80.0% | 5 | 23 |
| `why_not_promoted` | 0 | 0 | 0.0% | 0 | 14 |
| `wildcard_variables` | 20 | 10 | 50.0% | 10 | 7 |

