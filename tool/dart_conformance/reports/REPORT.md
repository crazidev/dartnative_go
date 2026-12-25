# Dart SDK Conformance Report (`tom_d4rt_ast`)

- **Upstream `dart-lang/sdk` commit:** `39251cc9a906`
- **Host Dart SDK:** `3.14.0`
- **Run duration:** `94.0s`
- **Generated (UTC):** `2026-12-25T16:26:58.794154Z`

## Summary

| Suite | Executed | Pass | Pass % | Compile Fail | Expect Fail | Runtime Fail | Reload Fail | Timeout | Skipped (Static / Unsup) |
|-------|---------:|-----:|-------:|-------------:|------------:|-------------:|------------:|--------:|-------------------------:|
| `language` | 4070 | 2722 | **66.9%** | 17 | 660 | 663 | 0 | 8 | 3924 (3744 / 180) |
| `hot_reload` | 151 | 123 | **81.5%** | 0 | 25 | 2 | 1 | 0 | 21 (0 / 21) |
| **Total** | **4221** | **2845** | **67.4%** | 17 | 685 | 665 | 1 | 8 | 3945 (3744 / 201) |

## Baseline Diff

- **Regressions (pass → fail):** 3
- **Improvements (fail → pass):** 1289
- **Added:** 0
- **Removed:** 0

### Regressions

- `language/field/type_check2_test/01` (`failExpect`): Expected runtime error, but test completed without throwing.
- `language/identifier/known_usage_test/none` (`failRuntime`): Runtime Error: Undefined variable: async
- `language/no_such_method/private_setter_test/01` (`failExpect`): Expected runtime error, but test completed without throwing.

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
- `hot_reload/call_deleted_instance_getter_vm`
- `hot_reload/call_deleted_instance_method_vm`
- `hot_reload/call_deleted_instance_setter_vm`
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
- `hot_reload/change_instance_format1`
- `hot_reload/change_instance_format6`
- `hot_reload/change_instance_format7`
- `hot_reload/change_instance_format9`
- `hot_reload/const_to_non_const_class`
- `hot_reload/const_to_non_const_class_empty`
- `hot_reload/delete_static_field`
- `hot_reload/dynamic_call_deleted_instance_getter`
- `hot_reload/enum_addition`
- `hot_reload/enum_delete`
- `hot_reload/enum_identity_reload`
- `hot_reload/enum_retained_hash`
- `hot_reload/enum_shape_change`
- `hot_reload/enum_shape_change_add`
- `hot_reload/enum_shape_change_remove`
- `hot_reload/enum_to_not_enum`
- `hot_reload/enum_with_set`
- `hot_reload/existing_field_changes_type_no_initializer`
- `hot_reload/general_test`
- `hot_reload/imported_mixin_function`
- `hot_reload/library_hide`
- `hot_reload/library_import_added`
- `hot_reload/library_import_removed`
- `hot_reload/library_show`
- `hot_reload/not_enum_to_enum`

## Top Failure Clusters

| # | Count | Failure Signature | Sample Tests |
|--:|------:|-------------------|--------------|
| 1 | 132 | `[language:failExpect] ExpectException: Expect.isFalse(true) fails.` | `language/async/congruence_top_level_test`, `language/call/method_implicit_tear_off_test/02`, `language/call/method_implicit_tear_off_test/04` |
| 2 | 84 | `[language:failExpect] ExpectException: Expect.isTrue(false) fails.` | `language/async/await_type_check_test`, `language/await/null_aware_test`, `language/bool/has_environment_test` |
| 3 | 56 | `[language:failRuntime] type '<X>' is not a subtype of type '<X>' of '<X>'` | `language/call/implicit_tearoff_exceptions_test`, `language/call/implicit_tearoff_test`, `language/call/method_implicit_tear_off_test/01` |
| 4 | 48 | `[language:failRuntime] Runtime Error: Type '<X>' not found.` | `language/closure/nested_generic_closure_test`, `language/dot_shorthands/equality/equality_context_type_test`, `language/dot_shorthands/member/static_method_type_parameter_test` |
| 5 | 31 | `[language:failRuntime] State Error: Internal error: Synchronous function returned SuspendedState.` | `language/async_nested/async_nested01_test`, `language/async_nested/async_nested02_test`, `language/async_nested/async_nested04_test` |
| 6 | 29 | `[language:failExpect] ExpectException: Expect.throwsTypeError(did not throw) fails.` | `language/call/method_as_cast_legacy_test/04`, `language/call/method_as_cast_legacy_test/05`, `language/control_flow_collections/for_runtime_error_test` |
| 7 | 28 | `[language:failExpect] ExpectException: Expect.throws(did not throw) fails.` | `language/call/method_must_not_be_field_test/03`, `language/call/method_must_not_be_getter_test/03`, `language/const/objects_are_immutable_test` |
| 8 | 26 | `[language:failRuntime] Runtime Error: Failed to load import "file:///home/antigravity/crazidev/dartnative_go/tool/dart_conformance/.sdk_cache/tests/language/dot...` | `language/dot_shorthands/constructor/constructor_cascade_test`, `language/dot_shorthands/constructor/constructor_collection_literal_test`, `language/dot_shorthands/constructor/constructor_future_or_test` |
| 9 | 25 | `[language:failExpect] ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <Instance of '<X>'>) fails.` | `language/mixin/generic_test`, `language/mixin_legacy/generic_test`, `language/mixin_legacy/mixin4_test` |
| 10 | 19 | `[language:failRuntime] Runtime Error: LateInitializationError: Late variable '<X>' without initializer is accessed before being assigned.` | `language/await/for_test`, `language/closure_creation_order/legacy_test`, `language/closure_promotion_soundness/basic_disabled_test` |
| 11 | 19 | `[language:failExpect] ExpectException: Expect.isFalse(true, '<X>') fails.` | `language/function_subtype/bound_closure0_test`, `language/function_subtype/bound_closure1_test`, `language/function_subtype/bound_closure2_test` |
| 12 | 17 | `[language:failRuntime] Runtime Error: Could not resolve '<X>' type '<X>' for extension '<X>': Type not found or not a recognized core type.` | `language/constructor/explicit_instantiation_syntax_test/none`, `language/constructor/explicit_instantiation_syntax_test/17`, `language/constructor/explicit_instantiation_syntax_test/19` |
| 13 | 16 | `[language:failRuntime] Anything` | `language/nonfunction_type_aliases/generic_usage_class_test`, `language/nonfunction_type_aliases/generic_usage_dynamic_test`, `language/nonfunction_type_aliases/generic_usage_function_test` |
| 14 | 13 | `[language:failRuntime] Runtime Error: Undefined variable: runZoned (not bridged: zones intercept the control flow, scheduling and error handling the interpreter...` | `language/async/await_test/none`, `language/async/await_test/02`, `language/async/await_test/03` |
| 15 | 12 | `[language:failRuntime] Runtime Error: Class '<X>' has no static method or named constructor named '<X>'.` | `language/call/method_implicit_invoke_static_test/09`, `language/call/method_implicit_invoke_static_test/10`, `language/call/method_implicit_invoke_static_test/11` |
| 16 | 11 | `[language:failExpect] ExpectException: Expect.equals(expected: <false>, actual: <true>) fails.` | `language/function/type_parameter2_test`, `language/function/type_parameter_test`, `language/generic/instanceof_test` |
| 17 | 11 | `[language:failExpect] ExpectException: Expect.throwsNoSuchMethodError(did not throw) fails.` | `language/closure/closure3_test`, `language/external_abstract_fields/external_fields_test`, `language/mixin/extends_field_test` |
| 18 | 10 | `[language:failRuntime] Runtime Error: Undefined variable: T` | `language/call/implicit_tearoff_contravariant_check_test`, `language/closure/partial_instantiation_eager_bounds_check_test`, `language/closure/tearoff_bounds_instantiation_test` |
| 19 | 9 | `[language:failExpect] ExpectException: Expect.equals(expected: <true>, actual: <false>) fails.` | `language/const/ct_const_test`, `language/const/map4_test`, `language/function/local3_test` |
| 20 | 8 | `[language:failExpect] ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <T>) fails.` | `language/await_type_test`, `language/mixin_legacy/mixin2_test`, `language/mixin_legacy/mixin3_test` |
| 21 | 8 | `[language:failCompile] Unsupported operation: Unsupported AST node '<X>' at offset <N>. The analyzer-to-mirror copier has no conversion for this node type, so t...` | `language/primary_constructors/const/potentially_constant_test`, `language/primary_constructors/const/super_initializer_test`, `language/primary_constructors/header/in_body_initializer_test` |
| 22 | 8 | `[language:failExpect] Runtime Error: Native error during static bridged method call '<X>' on Expect: ExpectException: Expect.isTrue(false) fails.` | `language/assert/with_message_test`, `language/await/for_cancel_test`, `language/regress/regress28498_test` |
| 23 | 8 | `[language:failRuntime] Runtime Error: Undefined variable: T (Original error: Undefined property '<X>' on C.)` | `language/mixin/mixin4_test`, `language/mixin/mixin5_test`, `language/mixin/mixin6_test` |
| 24 | 8 | `[language:failRuntime] Runtime Error: Assigning to undefined variable '<X>'.` | `language/async_star/cancel_and_throw_in_finally_test`, `language/async_star/throw_in_catch_test`, `language/control_flow_collections/for_variable_test` |
| 25 | 7 | `[language:failRuntime] Runtime Error: Constructor execution error for '<X>': Redirecting factory target '<X>' has no constructor named '<X>'.` | `language/constructor/default_class_implicit_constructor_test`, `language/malbounded/redirecting_factory_test/none`, `language/malbounded/redirecting_factory_test/01` |

## Hot Reload Suite Breakdown (123/151 passing)

<details><summary>Passing hot_reload tests (123)</summary>

- `hot_reload/add_library_imports` (381ms)
- `hot_reload/add_new_static_field` (563ms)
- `hot_reload/bad_class` (80ms)
- `hot_reload/call_deleted_class_factory_constructor` (1731ms)
- `hot_reload/call_deleted_class_factory_constructor_arity_change` (372ms)
- `hot_reload/call_deleted_class_factory_constructor_class_deleted` (66ms)
- `hot_reload/call_deleted_class_function` (80ms)
- `hot_reload/call_deleted_class_function_arity_change` (42ms)
- `hot_reload/call_deleted_class_function_evaluation_order` (16ms)
- `hot_reload/call_deleted_class_generative_constructor` (11ms)
- `hot_reload/call_deleted_class_generative_constructor_arity_change` (12ms)
- `hot_reload/call_deleted_class_generative_constructor_class_deleted` (15ms)
- `hot_reload/call_deleted_class_getter` (52ms)
- `hot_reload/call_deleted_class_setter` (61ms)
- `hot_reload/call_deleted_class_setter_evaluation_order` (32ms)
- `hot_reload/call_deleted_instance_getter_vm` (98ms)
- `hot_reload/call_deleted_instance_method_vm` (22ms)
- `hot_reload/call_deleted_instance_setter_vm` (100ms)
- `hot_reload/call_deleted_super_field_getter` (172ms)
- `hot_reload/call_deleted_super_field_setter` (48ms)
- `hot_reload/call_deleted_super_function` (488ms)
- `hot_reload/call_deleted_super_function_arity_change` (20ms)
- `hot_reload/call_deleted_super_getter` (26ms)
- `hot_reload/call_deleted_super_setter` (16ms)
- `hot_reload/call_deleted_top_level_add_type_arguments` (32ms)
- `hot_reload/call_deleted_top_level_function` (19ms)
- `hot_reload/call_deleted_top_level_function_arity_change` (35ms)
- `hot_reload/call_deleted_top_level_function_evaluation_order` (34ms)
- `hot_reload/call_deleted_top_level_function_library_deleted` (18ms)
- `hot_reload/call_deleted_top_level_getter` (20ms)
- `hot_reload/call_deleted_top_level_missing_passing_type_arguments` (41ms)
- `hot_reload/call_deleted_top_level_remove_type_arguments` (19ms)
- `hot_reload/call_deleted_top_level_setter` (49ms)
- `hot_reload/call_deleted_top_level_setter_evaluation_order` (48ms)
- `hot_reload/call_instance_getter_return_change_vm` (35ms)
- `hot_reload/call_instance_method_return_change_vm` (26ms)
- `hot_reload/change_instance_format0` (27ms)
- `hot_reload/change_instance_format1` (26ms)
- `hot_reload/change_instance_format3` (18ms)
- `hot_reload/change_instance_format4` (36ms)
- `hot_reload/change_instance_format5_vm` (45ms)
- `hot_reload/change_instance_format6` (11ms)
- `hot_reload/change_instance_format7` (14ms)
- `hot_reload/change_instance_format8` (10ms)
- `hot_reload/change_instance_format9` (20ms)
- `hot_reload/change_mixin_member_body` (80ms)
- `hot_reload/class_added` (20ms)
- `hot_reload/class_field_added` (28ms)
- `hot_reload/class_field_removed` (51ms)
- `hot_reload/class_removed` (11ms)
- `hot_reload/compile_generics` (9ms)
- `hot_reload/const_field_update` (61ms)
- `hot_reload/const_to_non_const_class` (32ms)
- `hot_reload/const_to_non_const_class_empty` (635ms)
- `hot_reload/constructor_changed` (17ms)
- `hot_reload/cross_module_super` (5ms)
- `hot_reload/delete_static_field` (46ms)
- `hot_reload/dynamic_call_deleted_instance_getter` (27ms)
- `hot_reload/dynamic_call_instance_getter_return_change` (34ms)
- `hot_reload/enum_addition` (1135ms)
- `hot_reload/enum_delete` (226ms)
- `hot_reload/enum_equality` (167ms)
- `hot_reload/enum_identical` (19ms)
- `hot_reload/enum_identity_reload` (39ms)
- `hot_reload/enum_in_main_library_modified` (29ms)
- `hot_reload/enum_reorder_identical` (16ms)
- `hot_reload/enum_retained_hash` (97ms)
- `hot_reload/enum_shape_change` (20ms)
- `hot_reload/enum_shape_change_add` (25ms)
- `hot_reload/enum_shape_change_remove` (23ms)
- `hot_reload/enum_to_not_enum` (14ms)
- `hot_reload/enum_values_to_string` (35ms)
- `hot_reload/enum_with_set` (68ms)
- `hot_reload/existing_field_changes_type` (24ms)
- `hot_reload/existing_field_changes_type_no_initializer` (11ms)
- `hot_reload/function_replacement` (10ms)
- `hot_reload/general_test` (167ms)
- `hot_reload/implicit_constructor_changed` (30ms)
- `hot_reload/imported_mixin_function` (26ms)
- `hot_reload/library_hide` (64ms)
- `hot_reload/library_import_added` (22ms)
- `hot_reload/library_import_removed` (28ms)
- `hot_reload/library_show` (65ms)
- `hot_reload/main_only` (61ms)
- `hot_reload/not_enum_to_enum` (16ms)
- `hot_reload/not_typedef_to_typedef` (12ms)
- `hot_reload/patch_static_initializer_with_closure` (18ms)
- `hot_reload/run_new_field_initializers` (45ms)
- `hot_reload/run_new_field_initializers_cyclic_initialization` (23ms)
- `hot_reload/run_new_field_initializers_lazy` (34ms)
- `hot_reload/run_new_field_initializers_lazy_const` (38ms)
- `hot_reload/run_new_field_initializers_lazy_transitive` (36ms)
- `hot_reload/run_new_field_initializers_reference_static_field` (29ms)
- `hot_reload/run_new_field_initializers_super_class` (43ms)
- `hot_reload/run_new_field_initializers_syntax_error` (15ms)
- `hot_reload/run_new_field_initializers_syntax_error2` (14ms)
- `hot_reload/run_new_field_initializers_throws` (28ms)
- `hot_reload/saved_closure` (28ms)
- `hot_reload/shape_change_const_add_slot` (30ms)
- `hot_reload/shape_change_const_remove_slot` (27ms)
- `hot_reload/shape_change_mutual_reference` (14ms)
- `hot_reload/shape_change_retains_hash` (29ms)
- `hot_reload/shape_change_retains_hash_const` (18ms)
- `hot_reload/simple_const_field_update` (25ms)
- `hot_reload/static_field_initial_value_does_not_change` (17ms)
- `hot_reload/static_target_arity_change` (30ms)
- `hot_reload/static_tear_off_retains_hash` (17ms)
- `hot_reload/static_value_preserved` (23ms)
- `hot_reload/super_call_regress_59628` (34ms)
- `hot_reload/super_class_changed` (17ms)
- `hot_reload/super_getter_rebound_to_method` (35ms)
- `hot_reload/tear_off_add_arguments` (28ms)
- `hot_reload/tear_off_add_arguments2` (29ms)
- `hot_reload/tear_off_add_arguments3` (50ms)
- `hot_reload/tear_off_generic_super_getter` (15ms)
- `hot_reload/tear_off_library_identity` (11ms)
- `hot_reload/tear_off_remove` (24ms)
- `hot_reload/tear_off_super_getter` (17ms)
- `hot_reload/timer_test` (421ms)
- `hot_reload/top_level_field_added` (11ms)
- `hot_reload/top_level_parse_error` (3ms)
- `hot_reload/type_identity_parameter` (9ms)
- `hot_reload/typedef_to_not_typedef` (5ms)

</details>

<details><summary>Failing hot_reload tests (28)</summary>

| Test | Status | Error |
|------|--------|-------|
| `hot_reload/async_call_deleted_top_level_function_vm` | `failExpect` | `ExpectException: Expect.isTrue(false) fails.` |
| `hot_reload/async_call_top_level_function_parameters_change_vm` | `failExpect` | `ExpectException: Expect.isTrue(false) fails.` |
| `hot_reload/call_instance_method_parameters_change_vm` | `failExpect` | `ExpectException: Expect.throws<NoSuchMethodError>(actual: <type '<X>' is not a subtype of type '<X>' of '<X>'> of type D4rtTypeError) fails.` |
| `hot_reload/call_instance_setter_type_change_vm` | `failExpect` | `ExpectException: Expect.throws<NoSuchMethodError>(actual: <type '<X>' is not a subtype of type '<X>' of '<X>'> of type D4rtTypeError) fails.` |
| `hot_reload/change_instance_format2` | `failExpect` | `ExpectException: Expect.throws(did not throw) fails.` |
| `hot_reload/compile_base_class` | `failExpect` | `ExpectException: Expect.equals(expected: <null>, actual: <42>) fails.` |
| `hot_reload/complex_inheritance_change` | `failExpect` | `ExpectException: Expect.type(<<instance of B>> is C) fails.` |
| `hot_reload/constant_identical` | `failExpect` | `ExpectException: Expect.identical(expected: <<instance of Fruit>>, actual: <<instance of Fruit>>) fails.` |
| `hot_reload/constant_nonidentical` | `failExpect` | `ExpectException: Expect.identical(expected: <<instance of Fruit>>, actual: <<instance of Fruit>>) fails.` |
| `hot_reload/enum_referent_shape_change_add` | `failReload` | `HotReloadConformanceException: Generation 1 reload failed: Runtime Error: Class '<X>' does not have an unnamed constructor that accepts a...` |
| `hot_reload/existing_field_changes_type_indirect` | `failExpect` | `ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <<instance of B>>) fails.` |
| `hot_reload/existing_field_changes_type_indirect_function` | `failExpect` | `ExpectException: Expect.throws(check failed for <type '<X>' is not a subtype of type '<X>' of '<X>'>) fails.` |
| `hot_reload/existing_field_changes_type_indirect_generic` | `failExpect` | `ExpectException: Expect.contains(expected: <type '<X>' is not a subtype of type '<X>'>, actual: <[]>) fails.` |
| `hot_reload/existing_static_field_changes_type` | `failExpect` | `ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <<instance of A>>) fails.` |
| `hot_reload/existing_static_field_changes_type_indirect` | `failExpect` | `ExpectException: Expect.equals(expected: <Instance of '<X>'>, actual: <<instance of B>>) fails.` |
| `hot_reload/existing_static_field_changes_type_indirect_function` | `failExpect` | `ExpectException: Expect.contains(expected: <Closure: (A) => bool>, actual: <<fn <anonymous>>>) fails.` |
| `hot_reload/existing_static_field_changes_type_indirect_generic` | `failExpect` | `ExpectException: Expect.contains(expected: <type '<X>' is not a subtype of type '<X>'>, actual: <[]>) fails.` |
| `hot_reload/generic_constructor_tear_off` | `failRuntime` | `Runtime Error: Undefined static member '<X>' on class '<X>'.` |
| `hot_reload/mixin_changed` | `failExpect` | `ExpectException: Expect.equals(expected: <mixin2>, actual: <mixin1>) fails.` |
| `hot_reload/run_new_field_initializers_with_consts` | `failExpect` | `ExpectException: Expect.identical(expected: <<instance of C>>, actual: <<instance of C>>) fails.` |
| `hot_reload/run_new_field_initializers_with_generics` | `failExpect` | `ExpectException: Expect.type(<null> is String) fails.` |
| `hot_reload/tear_off_class_identity` | `failRuntime` | `Runtime Error: Undefined static field '<X>' on class '<X>'.` |
| `hot_reload/tear_off_instance_equality` | `failExpect` | `ExpectException: Expect.notIdentical(unexpected: <<fn foo>>, actual: <<fn foo>>) fails.` |
| `hot_reload/tear_off_list_set` | `failExpect` | `ExpectException: Expect.notIdentical(unexpected: <<fn foo>>, actual: <<fn foo>>) fails.` |
| `hot_reload/tear_off_parameter_count_mismatch` | `failExpect` | `ExpectException: Expect.throws<ArgumentError>(actual: <NoSuchMethodError: No static method '<X>' declared in class '<X>'.> of type D4rtNo...` |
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
| `call` | 124 | 96 | 77.4% | 28 | 26 |
| `canonicalize` | 9 | 1 | 11.1% | 8 | 0 |
| `cascade` | 7 | 6 | 85.7% | 1 | 1 |
| `class` | 15 | 15 | 100.0% | 0 | 57 |
| `class_modifiers` | 45 | 31 | 68.9% | 14 | 55 |
| `closure` | 59 | 43 | 72.9% | 16 | 11 |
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
| `deferred` | 36 | 27 | 75.0% | 9 | 21 |
| `dot_shorthands` | 42 | 7 | 16.7% | 35 | 25 |
| `double` | 12 | 12 | 100.0% | 0 | 2 |
| `double_literals` | 3 | 1 | 33.3% | 2 | 280 |
| `dynamic` | 9 | 4 | 44.4% | 5 | 3 |
| `enum` | 9 | 7 | 77.8% | 2 | 20 |
| `exception` | 47 | 38 | 80.9% | 9 | 27 |
| `export` | 13 | 9 | 69.2% | 4 | 5 |
| `extension_methods` | 35 | 6 | 17.1% | 29 | 22 |
| `extension_type` | 22 | 8 | 36.4% | 14 | 12 |
| `external_abstract_fields` | 4 | 2 | 50.0% | 2 | 40 |
| `factory` | 7 | 3 | 42.9% | 4 | 34 |
| `field` | 29 | 22 | 75.9% | 7 | 21 |
| `final` | 8 | 7 | 87.5% | 1 | 11 |
| `function` | 35 | 19 | 54.3% | 16 | 74 |
| `function_subtype` | 63 | 9 | 14.3% | 54 | 0 |
| `function_type` | 100 | 0 | 0.0% | 100 | 0 |
| `generic` | 122 | 75 | 61.5% | 47 | 43 |
| `generic_methods` | 43 | 25 | 58.1% | 18 | 7 |
| `getter` | 13 | 8 | 61.5% | 5 | 12 |
| `identifier` | 19 | 16 | 84.2% | 3 | 132 |
| `identity` | 11 | 11 | 100.0% | 0 | 4 |
| `if` | 4 | 4 | 100.0% | 0 | 0 |
| `if_null` | 16 | 16 | 100.0% | 0 | 32 |
| `implicit_creation` | 53 | 39 | 73.6% | 14 | 35 |
| `implicit_downcast_during` | 0 | 0 | 0.0% | 0 | 41 |
| `import` | 14 | 8 | 57.1% | 6 | 9 |
| `inference` | 8 | 3 | 37.5% | 5 | 5 |
| `inference_update_1` | 9 | 9 | 100.0% | 0 | 0 |
| `inference_update_2` | 41 | 27 | 65.9% | 14 | 9 |
| `inference_update_3` | 52 | 17 | 32.7% | 35 | 0 |
| `inference_update_4` | 3 | 0 | 0.0% | 3 | 5 |
| `inference_using_bounds` | 6 | 5 | 83.3% | 1 | 4 |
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
| `list` | 18 | 15 | 83.3% | 3 | 16 |
| `loop` | 23 | 18 | 78.3% | 5 | 4 |
| `main` | 14 | 11 | 78.6% | 3 | 3 |
| `malbounded` | 2 | 0 | 0.0% | 2 | 10 |
| `malformed` | 2 | 2 | 100.0% | 0 | 19 |
| `map` | 19 | 16 | 84.2% | 3 | 13 |
| `metadata` | 13 | 12 | 92.3% | 1 | 3 |
| `method` | 11 | 7 | 63.6% | 4 | 13 |
| `mixin` | 99 | 62 | 62.6% | 37 | 67 |
| `mixin_constructor_forwarding` | 9 | 8 | 88.9% | 1 | 8 |
| `mixin_declaration` | 55 | 51 | 92.7% | 4 | 88 |
| `mixin_legacy` | 127 | 89 | 70.1% | 38 | 80 |
| `named_arguments_anywhere` | 2 | 0 | 0.0% | 2 | 1 |
| `new` | 1 | 1 | 100.0% | 0 | 6 |
| `nnbd` | 307 | 248 | 80.8% | 59 | 249 |
| `no_such_method` | 18 | 9 | 50.0% | 9 | 1 |
| `nonfunction_type_aliases` | 65 | 12 | 18.5% | 53 | 24 |
| `nosuchmethod_forwarding` | 10 | 4 | 40.0% | 6 | 1 |
| `null` | 10 | 7 | 70.0% | 3 | 3 |
| `null_aware` | 7 | 4 | 57.1% | 3 | 5 |
| `null_aware_elements` | 8 | 3 | 37.5% | 5 | 9 |
| `number` | 9 | 8 | 88.9% | 1 | 5 |
| `operator` | 52 | 39 | 75.0% | 13 | 23 |
| `optimize` | 61 | 53 | 86.9% | 8 | 1 |
| `override` | 297 | 296 | 99.7% | 1 | 211 |
| `parameter` | 27 | 24 | 88.9% | 3 | 19 |
| `part` | 7 | 5 | 71.4% | 2 | 30 |
| `patterns` | 63 | 34 | 54.0% | 29 | 52 |
| `prefix` | 24 | 19 | 79.2% | 5 | 17 |
| `primary_constructors` | 24 | 5 | 20.8% | 19 | 37 |
| `private` | 13 | 5 | 38.5% | 8 | 5 |
| `private_named_parameters` | 6 | 1 | 16.7% | 5 | 8 |
| `promotion_chain_intersection_join` | 6 | 4 | 66.7% | 2 | 0 |
| `propagate` | 8 | 7 | 87.5% | 1 | 0 |
| `records` | 24 | 5 | 20.8% | 19 | 2 |
| `redirecting` | 12 | 4 | 33.3% | 8 | 8 |
| `reg_exp` | 4 | 4 | 100.0% | 0 | 0 |
| `regress` | 275 | 206 | 74.9% | 69 | 84 |
| `remove_old_function_syntax` | 0 | 0 | 0.0% | 0 | 4 |
| `resolution` | 3 | 3 | 100.0% | 0 | 0 |
| `return` | 3 | 3 | 100.0% | 0 | 1 |
| `rewrite` | 16 | 16 | 100.0% | 0 | 1 |
| `root` | 10 | 3 | 30.0% | 7 | 6 |
| `scaling` | 1 | 1 | 100.0% | 0 | 0 |
| `script` | 1 | 1 | 100.0% | 0 | 2 |
| `sealed_class` | 7 | 5 | 71.4% | 2 | 9 |
| `set_literals` | 8 | 5 | 62.5% | 3 | 31 |
| `setter` | 14 | 9 | 64.3% | 5 | 10 |
| `sound_flow_analysis` | 28 | 16 | 57.1% | 12 | 0 |
| `spread_collections` | 14 | 7 | 50.0% | 7 | 50 |
| `stack_trace` | 11 | 1 | 9.1% | 10 | 0 |
| `static` | 24 | 20 | 83.3% | 4 | 25 |
| `string` | 43 | 38 | 88.4% | 5 | 20 |
| `subtyping_static` | 3 | 0 | 0.0% | 3 | 0 |
| `super` | 47 | 29 | 61.7% | 18 | 16 |
| `superinterface_variance` | 7 | 7 | 100.0% | 0 | 192 |
| `switch` | 30 | 22 | 73.3% | 8 | 16 |
| `symbol` | 4 | 1 | 25.0% | 3 | 1 |
| `sync_star` | 22 | 9 | 40.9% | 13 | 17 |
| `syntax` | 8 | 8 | 100.0% | 0 | 62 |
| `test_runner` | 4 | 0 | 0.0% | 4 | 1 |
| `this` | 20 | 17 | 85.0% | 3 | 32 |
| `this_promotion` | 3 | 0 | 0.0% | 3 | 6 |
| `top_level` | 10 | 9 | 90.0% | 1 | 9 |
| `type` | 15 | 11 | 73.3% | 4 | 9 |
| `type_object` | 15 | 5 | 33.3% | 10 | 3 |
| `type_promotion` | 22 | 18 | 81.8% | 4 | 7 |
| `type_variable` | 23 | 15 | 65.2% | 8 | 23 |
| `typedef` | 7 | 5 | 71.4% | 2 | 17 |
| `unsorted` | 152 | 124 | 81.6% | 28 | 234 |
| `value_class` | 2 | 0 | 0.0% | 2 | 2 |
| `variable` | 31 | 22 | 71.0% | 9 | 29 |
| `variance` | 0 | 0 | 0.0% | 0 | 58 |
| `void` | 26 | 20 | 76.9% | 6 | 25 |
| `why_not_promoted` | 0 | 0 | 0.0% | 0 | 14 |
| `wildcard_variables` | 20 | 9 | 45.0% | 11 | 7 |

