# Dart SDK Conformance Report (`tom_d4rt_ast`)

- **Upstream `dart-lang/sdk` commit:** `39251cc9a906`
- **Host Dart SDK:** `3.14.0`
- **Run duration:** `106.4s`
- **Generated (UTC):** `2026-12-25T15:45:44.686054Z`

## Summary

| Suite | Executed | Pass | Pass % | Compile Fail | Expect Fail | Runtime Fail | Reload Fail | Timeout | Skipped (Static / Unsup) |
|-------|---------:|-----:|-------:|-------------:|------------:|-------------:|------------:|--------:|-------------------------:|
| `language` | 4070 | 2647 | **65.0%** | 17 | 673 | 725 | 0 | 8 | 3924 (3744 / 180) |
| `hot_reload` | 151 | 96 | **63.6%** | 0 | 30 | 25 | 0 | 0 | 21 (0 / 21) |
| **Total** | **4221** | **2743** | **65.0%** | 17 | 703 | 750 | 0 | 8 | 3945 (3744 / 201) |

## Baseline Diff

- **Regressions (pass → fail):** 7
- **Improvements (fail → pass):** 1191
- **Added:** 0
- **Removed:** 0

### Regressions

- `language/field/type_check2_test/01` (`failExpect`): Expected runtime error, but test completed without throwing.
- `language/identifier/known_usage_test/none` (`failRuntime`): Runtime Error: Undefined variable: async
- `language/list/literal4_test/02` (`failExpect`): Expected runtime error, but test completed without throwing.
- `language/no_such_method/private_setter_test/01` (`failExpect`): Expected runtime error, but test completed without throwing.
- `language/sound_flow_analysis/pattern_not_matching_non_nullable_test` (`failExpect`): ExpectException: Expect.throws(did not throw) fails.
- `language/unsorted/cast_test/01` (`failExpect`): Expected runtime error, but test completed without throwing.
- `language/unsorted/cast_test/10` (`failExpect`): Expected runtime error, but test completed without throwing.

### Improvements

- `hot_reload/call_deleted_class_factory_constructor`
- `hot_reload/call_deleted_class_factory_constructor_arity_change`
- `hot_reload/call_deleted_class_factory_constructor_class_deleted`
- `hot_reload/call_deleted_class_function`
- `hot_reload/call_deleted_class_function_arity_change`
- `hot_reload/call_deleted_class_generative_constructor`
- `hot_reload/call_deleted_class_generative_constructor_arity_change`
- `hot_reload/call_deleted_class_generative_constructor_class_deleted`
- `hot_reload/call_deleted_class_getter`
- `hot_reload/call_deleted_class_setter`
- `hot_reload/call_deleted_super_field_getter`
- `hot_reload/call_deleted_super_field_setter`
- `hot_reload/call_deleted_super_function`
- `hot_reload/call_deleted_super_function_arity_change`
- `hot_reload/call_deleted_super_getter`
- `hot_reload/call_deleted_super_setter`
- `hot_reload/call_deleted_top_level_function`
- `hot_reload/call_deleted_top_level_function_arity_change`
- `hot_reload/call_deleted_top_level_getter`
- `hot_reload/call_deleted_top_level_missing_passing_type_arguments`
- `hot_reload/call_deleted_top_level_remove_type_arguments`
- `hot_reload/call_deleted_top_level_setter`
- `hot_reload/change_instance_format6`
- `hot_reload/change_instance_format7`
- `hot_reload/change_instance_format9`
- `hot_reload/const_to_non_const_class`
- `hot_reload/const_to_non_const_class_empty`
- `hot_reload/delete_static_field`
- `hot_reload/dynamic_call_deleted_instance_getter`
- `hot_reload/enum_to_not_enum`
- `hot_reload/library_hide`
- `hot_reload/library_import_added`
- `hot_reload/library_import_removed`
- `hot_reload/library_show`
- `hot_reload/not_enum_to_enum`
- `hot_reload/not_typedef_to_typedef`
- `hot_reload/shape_change_const_remove_slot`
- `hot_reload/shape_change_mutual_reference`
- `hot_reload/shape_change_retains_hash`
- `hot_reload/static_target_arity_change`
- `hot_reload/super_call_regress_59628`
- `hot_reload/tear_off_add_arguments`
- `hot_reload/tear_off_add_arguments2`
- `hot_reload/tear_off_add_arguments3`
- `hot_reload/tear_off_remove`
- `hot_reload/typedef_to_not_typedef`
- `language/abstract/equal_test`
- `language/abstract/getter2_test`
- `language/abstract/method_test`
- `language/abstract/object_method_test`

## Top Failure Clusters

| # | Count | Failure Signature | Sample Tests |
|--:|------:|-------------------|--------------|
| 1 | 131 | `[language:failExpect] ExpectException: Expect.isFalse(true) fails.` | `language/async/congruence_top_level_test`, `language/call/method_implicit_tear_off_test/02`, `language/call/method_implicit_tear_off_test/04` |
| 2 | 83 | `[language:failExpect] ExpectException: Expect.isTrue(false) fails.` | `language/async/await_type_check_test`, `language/await/null_aware_test`, `language/bool/has_environment_test` |
| 3 | 48 | `[language:failRuntime] Runtime Error: Type '<X>' not found.` | `language/closure/nested_generic_closure_test`, `language/dot_shorthands/equality/equality_context_type_test`, `language/dot_shorthands/member/static_method_type_parameter_test` |
| 4 | 44 | `[language:failRuntime] type '<X>' is not a subtype of type '<X>' of '<X>'` | `language/call/implicit_tearoff_exceptions_test`, `language/call/implicit_tearoff_test`, `language/call/method_implicit_tear_off_test/01` |
| 5 | 42 | `[language:failExpect] ExpectException: Expect.throwsTypeError(did not throw) fails.` | `language/call/method_as_cast_legacy_test/01`, `language/call/method_as_cast_legacy_test/02`, `language/call/method_as_cast_legacy_test/03` |
| 6 | 34 | `[language:failExpect] ExpectException: Expect.throws(did not throw) fails.` | `language/call/method_must_not_be_field_test/03`, `language/call/method_must_not_be_getter_test/03`, `language/const/objects_are_immutable_test` |
| 7 | 33 | `[language:failRuntime] Instance of '<X>' has no method named '<X>' in cascade.` | `language/call/implicit_tearoff_assignment_test`, `language/inference_update_2/cascaded_field_promotion_unstable_target_test`, `language/inference_update_3/conditional_expression_test` |
| 8 | 31 | `[language:failRuntime] State Error: Internal error: Synchronous function returned SuspendedState.` | `language/async_nested/async_nested01_test`, `language/async_nested/async_nested02_test`, `language/async_nested/async_nested04_test` |
| 9 | 26 | `[language:failRuntime] Runtime Error: Failed to load import "file:///home/antigravity/crazidev/dartnative_go/tool/dart_conformance/.sdk_cache/tests/language/dot...` | `language/dot_shorthands/constructor/constructor_cascade_test`, `language/dot_shorthands/constructor/constructor_collection_literal_test`, `language/dot_shorthands/constructor/constructor_future_or_test` |
| 10 | 25 | `[language:failExpect] ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <Instance of '<X>'>) fails.` | `language/mixin/generic_test`, `language/mixin_legacy/generic_test`, `language/mixin_legacy/mixin4_test` |
| 11 | 19 | `[language:failRuntime] Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` | `language/await/for_test`, `language/closure_creation_order/legacy_test`, `language/closure_promotion_soundness/basic_disabled_test` |
| 12 | 19 | `[language:failExpect] ExpectException: Expect.isFalse(true, '<X>') fails.` | `language/function_subtype/bound_closure0_test`, `language/function_subtype/bound_closure1_test`, `language/function_subtype/bound_closure2_test` |
| 13 | 17 | `[language:failRuntime] Runtime Error: Could not resolve '<X>' type '<X>' for extension '<X>': Type not found or not a recognized core type.` | `language/constructor/explicit_instantiation_syntax_test/none`, `language/constructor/explicit_instantiation_syntax_test/17`, `language/constructor/explicit_instantiation_syntax_test/19` |
| 14 | 16 | `[language:failRuntime] Anything` | `language/nonfunction_type_aliases/generic_usage_class_test`, `language/nonfunction_type_aliases/generic_usage_dynamic_test`, `language/nonfunction_type_aliases/generic_usage_function_test` |
| 15 | 13 | `[language:failRuntime] Runtime Error: Undefined variable: runZoned (not bridged: zones intercept the control flow, scheduling and error handling the interpreter...` | `language/async/await_test/none`, `language/async/await_test/02`, `language/async/await_test/03` |
| 16 | 12 | `[language:failRuntime] Runtime Error: Class '<X>' has no static method or named constructor named '<X>'.` | `language/call/method_implicit_invoke_static_test/09`, `language/call/method_implicit_invoke_static_test/10`, `language/call/method_implicit_invoke_static_test/11` |
| 17 | 11 | `[language:failExpect] ExpectException: Expect.equals(expected: <false>, actual: <true>) fails.` | `language/function/type_parameter2_test`, `language/function/type_parameter_test`, `language/generic/instanceof_test` |
| 18 | 11 | `[hot_reload:failRuntime] Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` | `hot_reload/existing_field_changes_type_no_initializer`, `hot_reload/run_new_field_initializers`, `hot_reload/run_new_field_initializers_cyclic_initialization` |
| 19 | 11 | `[language:failExpect] ExpectException: Expect.throwsNoSuchMethodError(did not throw) fails.` | `language/closure/closure3_test`, `language/external_abstract_fields/external_fields_test`, `language/mixin/extends_field_test` |
| 20 | 10 | `[language:failRuntime] Runtime Error: Undefined variable: T` | `language/call/implicit_tearoff_contravariant_check_test`, `language/closure/partial_instantiation_eager_bounds_check_test`, `language/closure/tearoff_bounds_instantiation_test` |
| 21 | 10 | `[language:failRuntime] Runtime Error: Class '<X>' does not have a standard or bridged superclass, cannot use '<X>'.` | `language/mixin/super_2_test`, `language/mixin/super_test`, `language/mixin/super_use_test` |
| 22 | 9 | `[language:failRuntime] Runtime Error: Cannot access property '<X>' on function. Functions only support '<X>', '<X>', and '<X>'.` | `language/call/closurization_test`, `language/call/method_function_typed_value_test/02`, `language/call/method_function_typed_value_test/04` |
| 23 | 9 | `[language:failExpect] ExpectException: Expect.equals(expected: <true>, actual: <false>) fails.` | `language/const/ct_const_test`, `language/const/map4_test`, `language/function/local3_test` |
| 24 | 8 | `[language:failExpect] ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <T>) fails.` | `language/await_type_test`, `language/mixin_legacy/mixin2_test`, `language/mixin_legacy/mixin3_test` |
| 25 | 8 | `[language:failRuntime] Runtime Error: Unsupported target for index assignment: _LexicalBoundSuper` | `language/inference_update_1/super_index_set_not_deferred_test`, `language/super/operator_index2_test`, `language/super/operator_index3_test` |

## Hot Reload Suite Breakdown (96/151 passing)

<details><summary>Passing hot_reload tests (96)</summary>

- `hot_reload/add_library_imports` (298ms)
- `hot_reload/add_new_static_field` (299ms)
- `hot_reload/bad_class` (96ms)
- `hot_reload/call_deleted_class_factory_constructor` (81ms)
- `hot_reload/call_deleted_class_factory_constructor_arity_change` (80ms)
- `hot_reload/call_deleted_class_factory_constructor_class_deleted` (40ms)
- `hot_reload/call_deleted_class_function` (32ms)
- `hot_reload/call_deleted_class_function_arity_change` (22ms)
- `hot_reload/call_deleted_class_function_evaluation_order` (43ms)
- `hot_reload/call_deleted_class_generative_constructor` (26ms)
- `hot_reload/call_deleted_class_generative_constructor_arity_change` (14ms)
- `hot_reload/call_deleted_class_generative_constructor_class_deleted` (8ms)
- `hot_reload/call_deleted_class_getter` (14ms)
- `hot_reload/call_deleted_class_setter` (17ms)
- `hot_reload/call_deleted_class_setter_evaluation_order` (49ms)
- `hot_reload/call_deleted_super_field_getter` (29ms)
- `hot_reload/call_deleted_super_field_setter` (25ms)
- `hot_reload/call_deleted_super_function` (49ms)
- `hot_reload/call_deleted_super_function_arity_change` (59ms)
- `hot_reload/call_deleted_super_getter` (47ms)
- `hot_reload/call_deleted_super_setter` (64ms)
- `hot_reload/call_deleted_top_level_add_type_arguments` (32ms)
- `hot_reload/call_deleted_top_level_function` (55ms)
- `hot_reload/call_deleted_top_level_function_arity_change` (42ms)
- `hot_reload/call_deleted_top_level_function_evaluation_order` (21ms)
- `hot_reload/call_deleted_top_level_function_library_deleted` (20ms)
- `hot_reload/call_deleted_top_level_getter` (46ms)
- `hot_reload/call_deleted_top_level_missing_passing_type_arguments` (41ms)
- `hot_reload/call_deleted_top_level_remove_type_arguments` (30ms)
- `hot_reload/call_deleted_top_level_setter` (32ms)
- `hot_reload/call_deleted_top_level_setter_evaluation_order` (23ms)
- `hot_reload/call_instance_getter_return_change_vm` (17ms)
- `hot_reload/call_instance_method_return_change_vm` (13ms)
- `hot_reload/change_instance_format0` (10ms)
- `hot_reload/change_instance_format3` (13ms)
- `hot_reload/change_instance_format4` (8ms)
- `hot_reload/change_instance_format5_vm` (9ms)
- `hot_reload/change_instance_format6` (23ms)
- `hot_reload/change_instance_format7` (4ms)
- `hot_reload/change_instance_format8` (7ms)
- `hot_reload/change_instance_format9` (9ms)
- `hot_reload/change_mixin_member_body` (76ms)
- `hot_reload/class_added` (9ms)
- `hot_reload/class_field_added` (12ms)
- `hot_reload/class_field_removed` (19ms)
- `hot_reload/class_removed` (62ms)
- `hot_reload/compile_generics` (25ms)
- `hot_reload/const_field_update` (1791ms)
- `hot_reload/const_to_non_const_class` (26ms)
- `hot_reload/const_to_non_const_class_empty` (40ms)
- `hot_reload/constructor_changed` (48ms)
- `hot_reload/cross_module_super` (152ms)
- `hot_reload/delete_static_field` (244ms)
- `hot_reload/dynamic_call_deleted_instance_getter` (74ms)
- `hot_reload/dynamic_call_instance_getter_return_change` (47ms)
- `hot_reload/enum_equality` (51ms)
- `hot_reload/enum_identical` (34ms)
- `hot_reload/enum_in_main_library_modified` (70ms)
- `hot_reload/enum_reorder_identical` (10ms)
- `hot_reload/enum_to_not_enum` (13ms)
- `hot_reload/enum_values_to_string` (35ms)
- `hot_reload/existing_field_changes_type` (24ms)
- `hot_reload/function_replacement` (19ms)
- `hot_reload/implicit_constructor_changed` (54ms)
- `hot_reload/library_hide` (44ms)
- `hot_reload/library_import_added` (31ms)
- `hot_reload/library_import_removed` (25ms)
- `hot_reload/library_show` (52ms)
- `hot_reload/main_only` (34ms)
- `hot_reload/not_enum_to_enum` (16ms)
- `hot_reload/not_typedef_to_typedef` (11ms)
- `hot_reload/saved_closure` (27ms)
- `hot_reload/shape_change_const_add_slot` (23ms)
- `hot_reload/shape_change_const_remove_slot` (23ms)
- `hot_reload/shape_change_mutual_reference` (46ms)
- `hot_reload/shape_change_retains_hash` (36ms)
- `hot_reload/shape_change_retains_hash_const` (20ms)
- `hot_reload/simple_const_field_update` (13ms)
- `hot_reload/static_target_arity_change` (36ms)
- `hot_reload/static_tear_off_retains_hash` (16ms)
- `hot_reload/static_value_preserved` (32ms)
- `hot_reload/super_call_regress_59628` (34ms)
- `hot_reload/super_class_changed` (15ms)
- `hot_reload/super_getter_rebound_to_method` (31ms)
- `hot_reload/tear_off_add_arguments` (30ms)
- `hot_reload/tear_off_add_arguments2` (47ms)
- `hot_reload/tear_off_add_arguments3` (63ms)
- `hot_reload/tear_off_generic_super_getter` (22ms)
- `hot_reload/tear_off_library_identity` (9ms)
- `hot_reload/tear_off_remove` (17ms)
- `hot_reload/tear_off_super_getter` (19ms)
- `hot_reload/timer_test` (411ms)
- `hot_reload/top_level_field_added` (4ms)
- `hot_reload/top_level_parse_error` (3ms)
- `hot_reload/type_identity_parameter` (15ms)
- `hot_reload/typedef_to_not_typedef` (16ms)

</details>

<details><summary>Failing hot_reload tests (55)</summary>

| Test | Status | Error |
|------|--------|-------|
| `hot_reload/async_call_deleted_top_level_function_vm` | `failExpect` | `ExpectException: Expect.isTrue(false) fails.` |
| `hot_reload/async_call_top_level_function_parameters_change_vm` | `failExpect` | `ExpectException: Expect.isTrue(false) fails.` |
| `hot_reload/call_deleted_instance_getter_vm` | `failExpect` | `ExpectException: Expect.throws(check failed for <Runtime Error: Undefined property '<X>' on C.>) fails.` |
| `hot_reload/call_deleted_instance_method_vm` | `failExpect` | `ExpectException: Expect.throws(check failed for <Instance of '<X>' has no method named '<X>' and no suitable extension method found. Orig...` |
| `hot_reload/call_deleted_instance_setter_vm` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/call_instance_method_parameters_change_vm` | `failExpect` | `ExpectException: Expect.throws<NoSuchMethodError>(actual: <type '<X>' is not a subtype of type '<X>' of '<X>'> of type D4rtTypeError) fails.` |
| `hot_reload/call_instance_setter_type_change_vm` | `failExpect` | `ExpectException: Expect.throws<NoSuchMethodError>(actual: <type '<X>' is not a subtype of type '<X>' of '<X>'> of type D4rtTypeError) fails.` |
| `hot_reload/change_instance_format1` | `failRuntime` | `Runtime Error: Undefined property '<X>' on Foo. (accessing property via SPrefixedIdentifier '<X>')` |
| `hot_reload/change_instance_format2` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/compile_base_class` | `failExpect` | `ExpectException: Expect.equals(expected: <null>, actual: <42>) fails.` |
| `hot_reload/complex_inheritance_change` | `failRuntime` | `Cannot invoke method '<X>' on null. Use '<X>' for null-aware method invocation.` |
| `hot_reload/constant_identical` | `failExpect` | `ExpectException: Expect.identical(expected: <<instance of Fruit>>, actual: <<instance of Fruit>>) fails.` |
| `hot_reload/constant_nonidentical` | `failExpect` | `ExpectException: Expect.identical(expected: <<instance of Fruit>>, actual: <<instance of Fruit>>) fails.` |
| `hot_reload/enum_addition` | `failExpect` | `ExpectException: Expect.equals(expected: <2>, actual: <1>) fails.` |
| `hot_reload/enum_delete` | `failRuntime` | `Runtime Error: Error getting member '<X>' from enum value '<X>': Undefined property '<X>' on enum value '<X>'.` |
| `hot_reload/enum_identity_reload` | `failExpect` | `ExpectException: Expect.equals(expected: <null>, actual: <0>) fails.` |
| `hot_reload/enum_referent_shape_change_add` | `failRuntime` | `Runtime Error: Class '<X>' does not have an unnamed constructor that accepts arguments.` |
| `hot_reload/enum_retained_hash` | `failRuntime` | `Runtime Error: Undefined static member '<X>' on enum '<X>'. Available enum values: B1, B2, B3` |
| `hot_reload/enum_shape_change` | `failRuntime` | `Runtime Error: Error getting member '<X>' from enum value '<X>': Undefined property '<X>' on enum value '<X>'.` |
| `hot_reload/enum_shape_change_add` | `failRuntime` | `Runtime Error: Error getting member '<X>' from enum value '<X>': Undefined property '<X>' on enum value '<X>'.` |
| `hot_reload/enum_shape_change_remove` | `failExpect` | `ExpectException: Expect.equals(expected: <Fruit.Deleted enum value from Fruit>, actual: <Fruit.Banana>) fails.` |
| `hot_reload/enum_with_set` | `failRuntime` | `Runtime Error: Undefined static member '<X>' on enum '<X>'. Available enum values: member1, member2 (in Set literal)` |
| `hot_reload/existing_field_changes_type_indirect` | `failExpect` | `ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <<instance of B>>) fails.` |
| `hot_reload/existing_field_changes_type_indirect_function` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/existing_field_changes_type_indirect_generic` | `failExpect` | `ExpectException: Expect.contains(expected: <type '<X>' is not a subtype of type '<X>'>, actual: <[]>) fails.` |
| `hot_reload/existing_field_changes_type_no_initializer` | `failRuntime` | `Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` |
| `hot_reload/existing_static_field_changes_type` | `failExpect` | `ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <<instance of A>>) fails.` |
| `hot_reload/existing_static_field_changes_type_indirect` | `failExpect` | `ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <<instance of B>>) fails.` |
| `hot_reload/existing_static_field_changes_type_indirect_function` | `failExpect` | `ExpectException: Expect.contains(expected: <Closure: (A) => bool>, actual: <<fn <anonymous>>>) fails.` |
| `hot_reload/existing_static_field_changes_type_indirect_generic` | `failExpect` | `ExpectException: Expect.contains(expected: <type '<X>' is not a subtype of type '<X>'>, actual: <[]>) fails.` |
| `hot_reload/general_test` | `failRuntime` | `Runtime Error: Undefined property '<X>' on B. (accessing property via SPrefixedIdentifier '<X>')` |
| `hot_reload/generic_constructor_tear_off` | `failRuntime` | `Runtime Error: Undefined static member '<X>' on class '<X>'.` |
| `hot_reload/imported_mixin_function` | `failRuntime` | `Runtime Error: '<X>' (type: null) is not callable and has no '<X>' extension method.` |
| `hot_reload/mixin_changed` | `failExpect` | `ExpectException: Expect.equals(expected: <mixin2>, actual: <mixin1>) fails.` |
| `hot_reload/patch_static_initializer_with_closure` | `failRuntime` | `Missing required  argument for '<X>' in function '<X>'.` |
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
| `hot_reload/static_field_initial_value_does_not_change` | `failExpect` | `ExpectException: Expect.equals(expected: <42>, actual: <13>) fails.` |
| `hot_reload/tear_off_class_identity` | `failRuntime` | `Runtime Error: Undefined static field '<X>' on class '<X>'.` |
| `hot_reload/tear_off_instance_equality` | `failExpect` | `ExpectException: Expect.notIdentical(unexpected: <<fn foo>>, actual: <<fn foo>>) fails.` |
| `hot_reload/tear_off_list_set` | `failExpect` | `ExpectException: Expect.notIdentical(unexpected: <<fn foo>>, actual: <<fn foo>>) fails.` |
| `hot_reload/tear_off_parameter_count_mismatch` | `failExpect` | `ExpectException: Expect.throws<ArgumentError>(actual: <Runtime Error: '<X>' (type: null) is not callable and has no '<X>' extension metho...` |
| `hot_reload/type_identity` | `failExpect` | `ExpectException: Expect.identical(expected: <<class T>>, actual: <<class T>>) fails.` |
| `hot_reload/type_identity_generic` | `failExpect` | `ExpectException: Expect.identical(expected: <T<int>>, actual: <T<int>>) fails.` |
| `hot_reload/typedef_add_parameter` | `failExpect` | `ExpectException: Expect.notType(<<fn foo>> is! Predicate) fails.` |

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
| `async_nested` | 41 | 0 | 0.0% | 41 | 0 |
| `async_star` | 37 | 13 | 35.1% | 24 | 4 |
| `await` | 16 | 7 | 43.8% | 9 | 1 |
| `bool` | 5 | 1 | 20.0% | 4 | 1 |
| `call` | 124 | 81 | 65.3% | 43 | 26 |
| `canonicalize` | 9 | 1 | 11.1% | 8 | 0 |
| `cascade` | 7 | 6 | 85.7% | 1 | 1 |
| `class` | 15 | 15 | 100.0% | 0 | 57 |
| `class_modifiers` | 45 | 31 | 68.9% | 14 | 55 |
| `closure` | 59 | 42 | 71.2% | 17 | 11 |
| `closure_creation_order` | 1 | 0 | 0.0% | 1 | 13 |
| `closure_promotion_soundness` | 1 | 0 | 0.0% | 1 | 1 |
| `compile_time_constant` | 29 | 22 | 75.9% | 7 | 42 |
| `const` | 83 | 59 | 71.1% | 24 | 98 |
| `const_functions` | 0 | 0 | 0.0% | 0 | 39 |
| `constants_2018` | 14 | 6 | 42.9% | 8 | 46 |
| `constructor` | 50 | 37 | 74.0% | 13 | 113 |
| `control_flow_collections` | 26 | 9 | 34.6% | 17 | 137 |
| `covariant` | 36 | 30 | 83.3% | 6 | 52 |
| `covariant_override` | 2 | 1 | 50.0% | 1 | 0 |
| `deferred` | 36 | 25 | 69.4% | 11 | 21 |
| `dot_shorthands` | 42 | 7 | 16.7% | 35 | 25 |
| `double` | 12 | 12 | 100.0% | 0 | 2 |
| `double_literals` | 3 | 1 | 33.3% | 2 | 280 |
| `dynamic` | 9 | 4 | 44.4% | 5 | 3 |
| `enum` | 9 | 7 | 77.8% | 2 | 20 |
| `exception` | 47 | 38 | 80.9% | 9 | 27 |
| `export` | 13 | 9 | 69.2% | 4 | 5 |
| `extension_methods` | 35 | 6 | 17.1% | 29 | 22 |
| `extension_type` | 22 | 7 | 31.8% | 15 | 12 |
| `external_abstract_fields` | 4 | 2 | 50.0% | 2 | 40 |
| `factory` | 7 | 3 | 42.9% | 4 | 34 |
| `field` | 29 | 22 | 75.9% | 7 | 21 |
| `final` | 8 | 7 | 87.5% | 1 | 11 |
| `function` | 35 | 19 | 54.3% | 16 | 74 |
| `function_subtype` | 63 | 9 | 14.3% | 54 | 0 |
| `function_type` | 100 | 0 | 0.0% | 100 | 0 |
| `generic` | 122 | 75 | 61.5% | 47 | 43 |
| `generic_methods` | 43 | 24 | 55.8% | 19 | 7 |
| `getter` | 13 | 8 | 61.5% | 5 | 12 |
| `identifier` | 19 | 16 | 84.2% | 3 | 132 |
| `identity` | 11 | 11 | 100.0% | 0 | 4 |
| `if` | 4 | 4 | 100.0% | 0 | 0 |
| `if_null` | 16 | 16 | 100.0% | 0 | 32 |
| `implicit_creation` | 53 | 39 | 73.6% | 14 | 35 |
| `implicit_downcast_during` | 0 | 0 | 0.0% | 0 | 41 |
| `import` | 14 | 8 | 57.1% | 6 | 9 |
| `inference` | 8 | 2 | 25.0% | 6 | 5 |
| `inference_update_1` | 9 | 8 | 88.9% | 1 | 0 |
| `inference_update_2` | 41 | 24 | 58.5% | 17 | 9 |
| `inference_update_3` | 52 | 3 | 5.8% | 49 | 0 |
| `inference_update_4` | 3 | 0 | 0.0% | 3 | 5 |
| `inference_using_bounds` | 6 | 0 | 0.0% | 6 | 4 |
| `initializing_formal` | 4 | 2 | 50.0% | 2 | 3 |
| `instance` | 4 | 3 | 75.0% | 1 | 3 |
| `instantiate_to_bound` | 1 | 1 | 100.0% | 0 | 0 |
| `interceptor` | 8 | 8 | 100.0% | 0 | 0 |
| `interface` | 5 | 4 | 80.0% | 1 | 13 |
| `invalid_returns` | 2 | 0 | 0.0% | 2 | 74 |
| `is` | 12 | 9 | 75.0% | 3 | 6 |
| `label` | 1 | 1 | 100.0% | 0 | 4 |
| `lazy` | 10 | 5 | 50.0% | 5 | 0 |
| `least_upper_bound` | 3 | 1 | 33.3% | 2 | 4 |
| `library` | 11 | 8 | 72.7% | 3 | 7 |
| `list` | 18 | 14 | 77.8% | 4 | 16 |
| `loop` | 23 | 18 | 78.3% | 5 | 4 |
| `main` | 14 | 11 | 78.6% | 3 | 3 |
| `malbounded` | 2 | 0 | 0.0% | 2 | 10 |
| `malformed` | 2 | 2 | 100.0% | 0 | 19 |
| `map` | 19 | 16 | 84.2% | 3 | 13 |
| `metadata` | 13 | 12 | 92.3% | 1 | 3 |
| `method` | 11 | 7 | 63.6% | 4 | 13 |
| `mixin` | 99 | 61 | 61.6% | 38 | 67 |
| `mixin_constructor_forwarding` | 9 | 8 | 88.9% | 1 | 8 |
| `mixin_declaration` | 55 | 48 | 87.3% | 7 | 88 |
| `mixin_legacy` | 127 | 88 | 69.3% | 39 | 80 |
| `named_arguments_anywhere` | 2 | 0 | 0.0% | 2 | 1 |
| `new` | 1 | 1 | 100.0% | 0 | 6 |
| `nnbd` | 307 | 245 | 79.8% | 62 | 249 |
| `no_such_method` | 18 | 9 | 50.0% | 9 | 1 |
| `nonfunction_type_aliases` | 65 | 11 | 16.9% | 54 | 24 |
| `nosuchmethod_forwarding` | 10 | 4 | 40.0% | 6 | 1 |
| `null` | 10 | 7 | 70.0% | 3 | 3 |
| `null_aware` | 7 | 4 | 57.1% | 3 | 5 |
| `null_aware_elements` | 8 | 4 | 50.0% | 4 | 9 |
| `number` | 9 | 8 | 88.9% | 1 | 5 |
| `operator` | 52 | 39 | 75.0% | 13 | 23 |
| `optimize` | 61 | 53 | 86.9% | 8 | 1 |
| `override` | 297 | 296 | 99.7% | 1 | 211 |
| `parameter` | 27 | 24 | 88.9% | 3 | 19 |
| `part` | 7 | 5 | 71.4% | 2 | 30 |
| `patterns` | 63 | 32 | 50.8% | 31 | 52 |
| `prefix` | 24 | 19 | 79.2% | 5 | 17 |
| `primary_constructors` | 24 | 5 | 20.8% | 19 | 37 |
| `private` | 13 | 5 | 38.5% | 8 | 5 |
| `private_named_parameters` | 6 | 1 | 16.7% | 5 | 8 |
| `promotion_chain_intersection_join` | 6 | 0 | 0.0% | 6 | 0 |
| `propagate` | 8 | 7 | 87.5% | 1 | 0 |
| `records` | 24 | 5 | 20.8% | 19 | 2 |
| `redirecting` | 12 | 4 | 33.3% | 8 | 8 |
| `reg_exp` | 4 | 4 | 100.0% | 0 | 0 |
| `regress` | 275 | 205 | 74.5% | 70 | 84 |
| `remove_old_function_syntax` | 0 | 0 | 0.0% | 0 | 4 |
| `resolution` | 3 | 3 | 100.0% | 0 | 0 |
| `return` | 3 | 3 | 100.0% | 0 | 1 |
| `rewrite` | 16 | 16 | 100.0% | 0 | 1 |
| `root` | 10 | 2 | 20.0% | 8 | 6 |
| `scaling` | 1 | 1 | 100.0% | 0 | 0 |
| `script` | 1 | 1 | 100.0% | 0 | 2 |
| `sealed_class` | 7 | 5 | 71.4% | 2 | 9 |
| `set_literals` | 8 | 5 | 62.5% | 3 | 31 |
| `setter` | 14 | 9 | 64.3% | 5 | 10 |
| `sound_flow_analysis` | 28 | 12 | 42.9% | 16 | 0 |
| `spread_collections` | 14 | 7 | 50.0% | 7 | 50 |
| `stack_trace` | 11 | 1 | 9.1% | 10 | 0 |
| `static` | 24 | 20 | 83.3% | 4 | 25 |
| `string` | 43 | 38 | 88.4% | 5 | 20 |
| `subtyping_static` | 3 | 0 | 0.0% | 3 | 0 |
| `super` | 47 | 23 | 48.9% | 24 | 16 |
| `superinterface_variance` | 7 | 7 | 100.0% | 0 | 192 |
| `switch` | 30 | 22 | 73.3% | 8 | 16 |
| `symbol` | 4 | 1 | 25.0% | 3 | 1 |
| `sync_star` | 22 | 9 | 40.9% | 13 | 17 |
| `syntax` | 8 | 8 | 100.0% | 0 | 62 |
| `test_runner` | 4 | 0 | 0.0% | 4 | 1 |
| `this` | 20 | 17 | 85.0% | 3 | 32 |
| `this_promotion` | 3 | 0 | 0.0% | 3 | 6 |
| `top_level` | 10 | 9 | 90.0% | 1 | 9 |
| `type` | 15 | 10 | 66.7% | 5 | 9 |
| `type_object` | 15 | 5 | 33.3% | 10 | 3 |
| `type_promotion` | 22 | 18 | 81.8% | 4 | 7 |
| `type_variable` | 23 | 14 | 60.9% | 9 | 23 |
| `typedef` | 7 | 5 | 71.4% | 2 | 17 |
| `unsorted` | 152 | 122 | 80.3% | 30 | 234 |
| `value_class` | 2 | 0 | 0.0% | 2 | 2 |
| `variable` | 31 | 22 | 71.0% | 9 | 29 |
| `variance` | 0 | 0 | 0.0% | 0 | 58 |
| `void` | 26 | 20 | 76.9% | 6 | 25 |
| `why_not_promoted` | 0 | 0 | 0.0% | 0 | 14 |
| `wildcard_variables` | 20 | 9 | 45.0% | 11 | 7 |

