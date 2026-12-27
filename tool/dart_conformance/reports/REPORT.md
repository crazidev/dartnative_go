# Dart SDK Conformance Report (`tom_d4rt_ast`)

- **Upstream `dart-lang/sdk` commit:** `39251cc9a906`
- **Host Dart SDK:** `3.14.0`
- **Run duration:** `121.0s`
- **Generated (UTC):** `2026-12-27T19:50:18.337496Z`

## Summary

| Suite | Executed | Pass | Pass % | Compile Fail | Expect Fail | Runtime Fail | Reload Fail | Timeout | Skipped (Static / Unsup) |
|-------|---------:|-----:|-------:|-------------:|------------:|-------------:|------------:|--------:|-------------------------:|
| `language` | 3757 | 2983 | **79.4%** | 5 | 475 | 285 | 0 | 9 | 4099 (3629 / 470) |
| `hot_reload` | 151 | 126 | **83.4%** | 0 | 23 | 1 | 1 | 0 | 21 (0 / 21) |
| **Total** | **3908** | **3109** | **79.6%** | 5 | 498 | 286 | 1 | 9 | 4120 (3629 / 491) |

## Baseline Diff

- **Regressions (pass → fail):** 0
- **Improvements (fail → pass):** 0
- **Added:** 0
- **Removed:** 0

## Top Failure Clusters

| # | Count | Failure Signature | Sample Tests |
|--:|------:|-------------------|--------------|
| 1 | 54 | `[language:failExpect] ExpectException: Expect.isTrue(false) fails.` | `language/async/await_type_check_test`, `language/await/null_aware_test`, `language/bool/has_environment_test` |
| 2 | 40 | `[language:failExpect] ExpectException: Expect.isFalse(true) fails.` | `language/async/congruence_top_level_test`, `language/call/method_implicit_tear_off_test/02`, `language/call/method_implicit_tear_off_test/04` |
| 3 | 28 | `[language:failExpect] ExpectException: Expect.throwsTypeError(did not throw) fails.` | `language/call/implicit_tearoff_contravariant_check_test`, `language/closure/partial_instantiation_eager_bounds_check_test`, `language/control_flow_collections/for_runtime_error_test` |
| 4 | 24 | `[language:failExpect] ExpectException: Expect.throws(did not throw) fails.` | `language/call/implicit_tearoff_exceptions_test`, `language/call/method_must_not_be_field_test/03`, `language/call/method_must_not_be_getter_test/03` |
| 5 | 22 | `[language:failRuntime] type '<X>' is not a subtype of type '<X>' of '<X>'` | `language/call/method_implicit_tear_off_test/03`, `language/closure/partial_tearoff_instantiation_test/none`, `language/covariant/setter_test/06` |
| 6 | 20 | `[language:failExpect] ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <Instance of '<X>'>) fails.` | `language/nonfunction_type_aliases/infer_aliased_instance_creation_01_test`, `language/nonfunction_type_aliases/infer_aliased_instance_creation_03_test`, `language/nonfunction_type_aliases/infer_aliased_instance_creation_04_test` |
| 7 | 13 | `[language:failRuntime] Runtime Error: Undefined variable: runZoned (not bridged: zones intercept the control flow, scheduling and error handling the interpreter...` | `language/async/await_test/none`, `language/async/await_test/02`, `language/async/await_test/03` |
| 8 | 9 | `[language:failExpect] ExpectException: Expect.equals(expected: <false>, actual: <true>) fails.` | `language/function/type_parameter2_test`, `language/function/type_parameter_test`, `language/generic/instanceof_test` |
| 9 | 9 | `[language:failExpect] ExpectException: Expect.throwsNoSuchMethodError(did not throw) fails.` | `language/closure/closure3_test`, `language/external_abstract_fields/external_fields_test`, `language/mixin/extends_field_test` |
| 10 | 7 | `[language:failRuntime] NoSuchMethodError: Class '<X>' has no instance method '<X>'.` | `language/await/await_with_no_context_test`, `language/constructor/explicit_instantiation_syntax_test/none`, `language/constructor/explicit_instantiation_syntax_test/17` |
| 11 | 7 | `[language:failExpect] ExpectException: Expect.equals(expected: <1>, actual: <0>) fails.` | `language/await/started_immediately_test`, `language/class_modifiers/base/base_mixin_typedef_with_test`, `language/loop/for_variable_capture_test` |
| 12 | 7 | `[language:failRuntime] Null check operator used on a null value` | `language/const/factory_member_test`, `language/covariant/override_test`, `language/parameter/initializer_test` |
| 13 | 7 | `[language:failExpect] ExpectException: Expect.isTrue(false, '<X>') fails.` | `language/const/inference_test`, `language/function_subtype/call0_test`, `language/function_subtype/call1_test` |
| 14 | 6 | `[language:failExpect] ExpectException: Expect.fail('<X>')` | `language/async/divergent_flatten_test`, `language/null_aware/null_shortening_invocation_test`, `language/null_aware/null_shortening_test` |
| 15 | 6 | `[language:failExpect] ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <T>) fails.` | `language/await_type_test`, `language/generic/field_mixin2_test`, `language/generic/field_mixin5_test` |
| 16 | 6 | `[language:failExpect] ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <X>) fails.` | `language/nonfunction_type_aliases/infer_aliased_factory_invocation_01_test`, `language/nonfunction_type_aliases/infer_aliased_factory_invocation_03_test`, `language/nonfunction_type_aliases/infer_aliased_factory_invocation_04_test` |
| 17 | 5 | `[language:failRuntime] Runtime Error: Assigning to undefined variable '<X>'.` | `language/async_star/cancel_and_throw_in_finally_test`, `language/async_star/throw_in_catch_test`, `language/control_flow_collections/for_variable_test` |
| 18 | 5 | `[language:failTimeout] TimeoutException (hard kill)` | `language/canonicalize/hashing_memoize_array_test`, `language/canonicalize/hashing_shallow_collision_instance_3_test`, `language/canonicalize/hashing_shallow_collision_instance_test` |
| 19 | 5 | `[language:failRuntime] Type argument '<X>' for type parameter '<X>' does not satisfy bound '<X>' in function '<X>'` | `language/closure/type_arguments_test`, `language/generic/functions_test`, `language/generic_methods/generic_methods_test` |
| 20 | 5 | `[language:failExpect] ExpectException: Expect.equals(expected: <true>, actual: <false>) fails.` | `language/const/map4_test`, `language/function/local3_test`, `language/generic/typedef_test` |
| 21 | 5 | `[language:failRuntime] Runtime Error: Instance of '<X>' has no method named '<X>'. Error during extension lookup: Error executing extension method '<X>': type '...` | `language/extension_methods/static_extension_internal_resolution_2_test`, `language/extension_methods/static_extension_internal_resolution_3_test`, `language/extension_methods/static_extension_internal_resolution_4_test` |
| 22 | 5 | `[language:failRuntime] Runtime Error: Type argument '<X>' for type parameter '<X>' does not satisfy bound '<X>' in class '<X>'` | `language/nonfunction_type_aliases/infer_aliased_factory_invocation_08_test`, `language/nonfunction_type_aliases/infer_aliased_factory_invocation_10_test`, `language/nonfunction_type_aliases/infer_aliased_factory_invocation_11_test` |
| 23 | 4 | `[language:failRuntime] Runtime Error: Assignment target must be an instance or class for SPrefixedIdentifier, got Environment.` | `language/accessor_conflict/import_prefixed2_test`, `language/accessor_conflict/import_prefixed_test`, `language/deferred/global_test` |
| 24 | 4 | `[language:failTimeout] TimeoutException after 0:00:20.000000: Future not completed` | `language/async/error_timing_test`, `language/async_star/yield_test`, `language/async_star/yieldstar_test` |
| 25 | 4 | `[language:failRuntime] Runtime Error: Type '<X>' not found.` | `language/dot_shorthands/equality/equality_context_type_test`, `language/dot_shorthands/member/static_method_type_parameter_test`, `language/extension_type/yield_test` |

## Hot Reload Suite Breakdown (126/151 passing)

<details><summary>Passing hot_reload tests (126)</summary>

- `hot_reload/add_library_imports` (595ms)
- `hot_reload/add_new_static_field` (290ms)
- `hot_reload/bad_class` (210ms)
- `hot_reload/call_deleted_class_factory_constructor` (1177ms)
- `hot_reload/call_deleted_class_factory_constructor_arity_change` (207ms)
- `hot_reload/call_deleted_class_factory_constructor_class_deleted` (15ms)
- `hot_reload/call_deleted_class_function` (21ms)
- `hot_reload/call_deleted_class_function_arity_change` (10ms)
- `hot_reload/call_deleted_class_function_evaluation_order` (16ms)
- `hot_reload/call_deleted_class_generative_constructor` (42ms)
- `hot_reload/call_deleted_class_generative_constructor_arity_change` (44ms)
- `hot_reload/call_deleted_class_generative_constructor_class_deleted` (51ms)
- `hot_reload/call_deleted_class_getter` (40ms)
- `hot_reload/call_deleted_class_setter` (42ms)
- `hot_reload/call_deleted_class_setter_evaluation_order` (51ms)
- `hot_reload/call_deleted_instance_getter_vm` (44ms)
- `hot_reload/call_deleted_instance_method_vm` (18ms)
- `hot_reload/call_deleted_instance_setter_vm` (16ms)
- `hot_reload/call_deleted_super_field_getter` (38ms)
- `hot_reload/call_deleted_super_field_setter` (44ms)
- `hot_reload/call_deleted_super_function` (55ms)
- `hot_reload/call_deleted_super_function_arity_change` (49ms)
- `hot_reload/call_deleted_super_getter` (39ms)
- `hot_reload/call_deleted_super_setter` (19ms)
- `hot_reload/call_deleted_top_level_add_type_arguments` (25ms)
- `hot_reload/call_deleted_top_level_function` (45ms)
- `hot_reload/call_deleted_top_level_function_arity_change` (7ms)
- `hot_reload/call_deleted_top_level_function_evaluation_order` (5ms)
- `hot_reload/call_deleted_top_level_function_library_deleted` (4ms)
- `hot_reload/call_deleted_top_level_getter` (13ms)
- `hot_reload/call_deleted_top_level_missing_passing_type_arguments` (15ms)
- `hot_reload/call_deleted_top_level_remove_type_arguments` (10ms)
- `hot_reload/call_deleted_top_level_setter` (14ms)
- `hot_reload/call_deleted_top_level_setter_evaluation_order` (6ms)
- `hot_reload/call_instance_getter_return_change_vm` (18ms)
- `hot_reload/call_instance_method_return_change_vm` (24ms)
- `hot_reload/change_instance_format0` (19ms)
- `hot_reload/change_instance_format1` (43ms)
- `hot_reload/change_instance_format3` (29ms)
- `hot_reload/change_instance_format4` (26ms)
- `hot_reload/change_instance_format5_vm` (13ms)
- `hot_reload/change_instance_format6` (13ms)
- `hot_reload/change_instance_format7` (8ms)
- `hot_reload/change_instance_format8` (17ms)
- `hot_reload/change_instance_format9` (23ms)
- `hot_reload/change_mixin_member_body` (36ms)
- `hot_reload/class_added` (13ms)
- `hot_reload/class_field_added` (31ms)
- `hot_reload/class_field_removed` (35ms)
- `hot_reload/class_removed` (17ms)
- `hot_reload/compile_base_class` (50ms)
- `hot_reload/compile_generics` (40ms)
- `hot_reload/const_field_update` (20ms)
- `hot_reload/const_to_non_const_class` (12ms)
- `hot_reload/const_to_non_const_class_empty` (14ms)
- `hot_reload/constructor_changed` (64ms)
- `hot_reload/cross_module_super` (17ms)
- `hot_reload/delete_static_field` (42ms)
- `hot_reload/dynamic_call_deleted_instance_getter` (17ms)
- `hot_reload/dynamic_call_instance_getter_return_change` (20ms)
- `hot_reload/enum_addition` (97ms)
- `hot_reload/enum_delete` (100ms)
- `hot_reload/enum_equality` (19ms)
- `hot_reload/enum_identical` (12ms)
- `hot_reload/enum_identity_reload` (27ms)
- `hot_reload/enum_in_main_library_modified` (18ms)
- `hot_reload/enum_reorder_identical` (13ms)
- `hot_reload/enum_retained_hash` (86ms)
- `hot_reload/enum_shape_change` (43ms)
- `hot_reload/enum_shape_change_add` (23ms)
- `hot_reload/enum_shape_change_remove` (5ms)
- `hot_reload/enum_to_not_enum` (783ms)
- `hot_reload/enum_values_to_string` (8ms)
- `hot_reload/enum_with_set` (22ms)
- `hot_reload/existing_field_changes_type` (10ms)
- `hot_reload/existing_field_changes_type_no_initializer` (8ms)
- `hot_reload/function_replacement` (3ms)
- `hot_reload/general_test` (64ms)
- `hot_reload/implicit_constructor_changed` (7ms)
- `hot_reload/imported_mixin_function` (20ms)
- `hot_reload/library_hide` (37ms)
- `hot_reload/library_import_added` (14ms)
- `hot_reload/library_import_removed` (5ms)
- `hot_reload/library_show` (11ms)
- `hot_reload/main_only` (7ms)
- `hot_reload/not_enum_to_enum` (5ms)
- `hot_reload/not_typedef_to_typedef` (5ms)
- `hot_reload/patch_static_initializer_with_closure` (5ms)
- `hot_reload/run_new_field_initializers` (5ms)
- `hot_reload/run_new_field_initializers_cyclic_initialization` (27ms)
- `hot_reload/run_new_field_initializers_lazy` (21ms)
- `hot_reload/run_new_field_initializers_lazy_const` (30ms)
- `hot_reload/run_new_field_initializers_lazy_transitive` (48ms)
- `hot_reload/run_new_field_initializers_reference_static_field` (19ms)
- `hot_reload/run_new_field_initializers_super_class` (97ms)
- `hot_reload/run_new_field_initializers_syntax_error` (23ms)
- `hot_reload/run_new_field_initializers_syntax_error2` (87ms)
- `hot_reload/run_new_field_initializers_throws` (34ms)
- `hot_reload/saved_closure` (14ms)
- `hot_reload/shape_change_const_add_slot` (47ms)
- `hot_reload/shape_change_const_remove_slot` (17ms)
- `hot_reload/shape_change_mutual_reference` (16ms)
- `hot_reload/shape_change_retains_hash` (12ms)
- `hot_reload/shape_change_retains_hash_const` (11ms)
- `hot_reload/simple_const_field_update` (10ms)
- `hot_reload/static_field_initial_value_does_not_change` (24ms)
- `hot_reload/static_target_arity_change` (16ms)
- `hot_reload/static_tear_off_retains_hash` (11ms)
- `hot_reload/static_value_preserved` (10ms)
- `hot_reload/super_call_regress_59628` (23ms)
- `hot_reload/super_class_changed` (9ms)
- `hot_reload/super_getter_rebound_to_method` (25ms)
- `hot_reload/tear_off_add_arguments` (17ms)
- `hot_reload/tear_off_add_arguments2` (21ms)
- `hot_reload/tear_off_add_arguments3` (15ms)
- `hot_reload/tear_off_class_identity` (17ms)
- `hot_reload/tear_off_generic_super_getter` (22ms)
- `hot_reload/tear_off_library_identity` (26ms)
- `hot_reload/tear_off_remove` (15ms)
- `hot_reload/tear_off_super_getter` (12ms)
- `hot_reload/timer_test` (413ms)
- `hot_reload/top_level_field_added` (10ms)
- `hot_reload/top_level_parse_error` (6ms)
- `hot_reload/type_identity_parameter` (7ms)
- `hot_reload/typedef_add_parameter` (8ms)
- `hot_reload/typedef_to_not_typedef` (10ms)

</details>

<details><summary>Failing hot_reload tests (25)</summary>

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
| `async` | 112 | 91 | 81.3% | 21 | 70 |
| `async_nested` | 41 | 41 | 100.0% | 0 | 0 |
| `async_star` | 37 | 14 | 37.8% | 23 | 4 |
| `await` | 16 | 8 | 50.0% | 8 | 1 |
| `bool` | 5 | 1 | 20.0% | 4 | 1 |
| `call` | 103 | 86 | 83.5% | 17 | 29 |
| `canonicalize` | 9 | 4 | 44.4% | 5 | 0 |
| `cascade` | 7 | 7 | 100.0% | 0 | 1 |
| `class` | 15 | 15 | 100.0% | 0 | 57 |
| `class_modifiers` | 45 | 43 | 95.6% | 2 | 55 |
| `closure` | 59 | 46 | 78.0% | 13 | 11 |
| `closure_creation_order` | 1 | 1 | 100.0% | 0 | 13 |
| `closure_promotion_soundness` | 1 | 0 | 0.0% | 1 | 1 |
| `compile_time_constant` | 29 | 29 | 100.0% | 0 | 42 |
| `const` | 80 | 64 | 80.0% | 16 | 101 |
| `const_functions` | 0 | 0 | 0.0% | 0 | 39 |
| `constants_2018` | 14 | 10 | 71.4% | 4 | 46 |
| `constructor` | 50 | 40 | 80.0% | 10 | 113 |
| `control_flow_collections` | 26 | 10 | 38.5% | 16 | 137 |
| `covariant` | 36 | 30 | 83.3% | 6 | 52 |
| `covariant_override` | 2 | 1 | 50.0% | 1 | 0 |
| `deferred` | 35 | 28 | 80.0% | 7 | 21 |
| `dot_shorthands` | 42 | 23 | 54.8% | 19 | 25 |
| `double` | 12 | 12 | 100.0% | 0 | 2 |
| `double_literals` | 3 | 1 | 33.3% | 2 | 280 |
| `dynamic` | 9 | 4 | 44.4% | 5 | 3 |
| `enum` | 9 | 7 | 77.8% | 2 | 20 |
| `exception` | 47 | 42 | 89.4% | 5 | 27 |
| `export` | 13 | 10 | 76.9% | 3 | 5 |
| `extension_methods` | 35 | 10 | 28.6% | 25 | 22 |
| `extension_type` | 22 | 10 | 45.5% | 12 | 12 |
| `external_abstract_fields` | 4 | 2 | 50.0% | 2 | 40 |
| `factory` | 7 | 6 | 85.7% | 1 | 33 |
| `field` | 28 | 22 | 78.6% | 6 | 20 |
| `final` | 8 | 7 | 87.5% | 1 | 11 |
| `function` | 35 | 23 | 65.7% | 12 | 74 |
| `function_subtype` | 63 | 43 | 68.3% | 20 | 0 |
| `function_type` | 100 | 100 | 100.0% | 0 | 0 |
| `generic` | 122 | 82 | 67.2% | 40 | 43 |
| `generic_methods` | 43 | 29 | 67.4% | 14 | 7 |
| `getter` | 13 | 10 | 76.9% | 3 | 12 |
| `identifier` | 18 | 15 | 83.3% | 3 | 132 |
| `identity` | 11 | 11 | 100.0% | 0 | 4 |
| `if` | 4 | 4 | 100.0% | 0 | 0 |
| `if_null` | 16 | 16 | 100.0% | 0 | 32 |
| `implicit_creation` | 53 | 42 | 79.2% | 11 | 35 |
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
| `lazy` | 10 | 8 | 80.0% | 2 | 0 |
| `least_upper_bound` | 3 | 2 | 66.7% | 1 | 4 |
| `library` | 11 | 8 | 72.7% | 3 | 7 |
| `list` | 18 | 16 | 88.9% | 2 | 16 |
| `loop` | 23 | 20 | 87.0% | 3 | 4 |
| `main` | 14 | 11 | 78.6% | 3 | 3 |
| `malbounded` | 2 | 2 | 100.0% | 0 | 10 |
| `malformed` | 2 | 2 | 100.0% | 0 | 19 |
| `map` | 18 | 17 | 94.4% | 1 | 13 |
| `metadata` | 13 | 13 | 100.0% | 0 | 3 |
| `method` | 11 | 10 | 90.9% | 1 | 13 |
| `mixin` | 99 | 80 | 80.8% | 19 | 67 |
| `mixin_constructor_forwarding` | 5 | 4 | 80.0% | 1 | 12 |
| `mixin_declaration` | 44 | 41 | 93.2% | 3 | 99 |
| `mixin_legacy` | 0 | 0 | 0.0% | 0 | 106 |
| `named_arguments_anywhere` | 2 | 0 | 0.0% | 2 | 1 |
| `new` | 1 | 1 | 100.0% | 0 | 6 |
| `nnbd` | 307 | 263 | 85.7% | 44 | 243 |
| `no_such_method` | 18 | 9 | 50.0% | 9 | 1 |
| `nonfunction_type_aliases` | 65 | 31 | 47.7% | 34 | 24 |
| `nosuchmethod_forwarding` | 10 | 5 | 50.0% | 5 | 1 |
| `null` | 10 | 7 | 70.0% | 3 | 3 |
| `null_aware` | 7 | 4 | 57.1% | 3 | 5 |
| `null_aware_elements` | 8 | 3 | 37.5% | 5 | 9 |
| `number` | 9 | 8 | 88.9% | 1 | 5 |
| `operator` | 52 | 43 | 82.7% | 9 | 23 |
| `optimize` | 61 | 57 | 93.4% | 4 | 1 |
| `override` | 297 | 296 | 99.7% | 1 | 211 |
| `parameter` | 27 | 25 | 92.6% | 2 | 19 |
| `part` | 7 | 5 | 71.4% | 2 | 30 |
| `patterns` | 63 | 45 | 71.4% | 18 | 52 |
| `prefix` | 24 | 20 | 83.3% | 4 | 17 |
| `primary_constructors` | 24 | 16 | 66.7% | 8 | 37 |
| `private` | 12 | 5 | 41.7% | 7 | 6 |
| `private_named_parameters` | 6 | 5 | 83.3% | 1 | 8 |
| `promotion_chain_intersection_join` | 4 | 4 | 100.0% | 0 | 2 |
| `propagate` | 8 | 7 | 87.5% | 1 | 0 |
| `records` | 24 | 8 | 33.3% | 16 | 2 |
| `redirecting` | 12 | 8 | 66.7% | 4 | 8 |
| `reg_exp` | 4 | 4 | 100.0% | 0 | 0 |
| `regress` | 265 | 217 | 81.9% | 48 | 93 |
| `remove_old_function_syntax` | 0 | 0 | 0.0% | 0 | 4 |
| `resolution` | 3 | 3 | 100.0% | 0 | 0 |
| `return` | 3 | 3 | 100.0% | 0 | 1 |
| `rewrite` | 16 | 16 | 100.0% | 0 | 1 |
| `root` | 10 | 4 | 40.0% | 6 | 6 |
| `scaling` | 1 | 1 | 100.0% | 0 | 0 |
| `script` | 1 | 1 | 100.0% | 0 | 2 |
| `sealed_class` | 7 | 7 | 100.0% | 0 | 9 |
| `set_literals` | 8 | 5 | 62.5% | 3 | 31 |
| `setter` | 14 | 11 | 78.6% | 3 | 10 |
| `sound_flow_analysis` | 28 | 26 | 92.9% | 2 | 0 |
| `spread_collections` | 14 | 8 | 57.1% | 6 | 50 |
| `stack_trace` | 0 | 0 | 0.0% | 0 | 10 |
| `static` | 24 | 22 | 91.7% | 2 | 25 |
| `string` | 43 | 38 | 88.4% | 5 | 20 |
| `subtyping_static` | 3 | 0 | 0.0% | 3 | 0 |
| `super` | 44 | 29 | 65.9% | 15 | 19 |
| `superinterface_variance` | 6 | 6 | 100.0% | 0 | 193 |
| `switch` | 29 | 26 | 89.7% | 3 | 17 |
| `symbol` | 4 | 1 | 25.0% | 3 | 1 |
| `sync_star` | 22 | 10 | 45.5% | 12 | 17 |
| `syntax` | 8 | 8 | 100.0% | 0 | 62 |
| `test_runner` | 0 | 0 | 0.0% | 0 | 5 |
| `this` | 20 | 19 | 95.0% | 1 | 32 |
| `this_promotion` | 3 | 0 | 0.0% | 3 | 6 |
| `top_level` | 10 | 9 | 90.0% | 1 | 9 |
| `type` | 15 | 8 | 53.3% | 7 | 9 |
| `type_object` | 15 | 5 | 33.3% | 10 | 3 |
| `type_promotion` | 22 | 20 | 90.9% | 2 | 7 |
| `type_variable` | 23 | 17 | 73.9% | 6 | 23 |
| `typedef` | 7 | 5 | 71.4% | 2 | 17 |
| `unsorted` | 151 | 130 | 86.1% | 21 | 234 |
| `value_class` | 2 | 0 | 0.0% | 2 | 2 |
| `variable` | 30 | 29 | 96.7% | 1 | 29 |
| `variance` | 0 | 0 | 0.0% | 0 | 58 |
| `void` | 25 | 21 | 84.0% | 4 | 23 |
| `why_not_promoted` | 0 | 0 | 0.0% | 0 | 14 |
| `wildcard_variables` | 20 | 10 | 50.0% | 10 | 7 |

