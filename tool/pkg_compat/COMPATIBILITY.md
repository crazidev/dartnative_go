# Dart Package Compatibility Report (`tom_d4rt_ast`)

Auto-updated by the `Package Compatibility Check` workflow (`tool/pkg_compat/bin/check_package.dart`).

**Totals:** `15` checked — `5` passing, `1` partial, `9` failing.

| Package | Registry | Version | Status | Entries | Error Category | Summary | Checked (UTC) |
| --- | --- | --- | --- | --- | --- | --- | --- |
| [characters](https://pub.dev/packages/characters) | `pub.dev` | `1.4.1` | PASS | `1/1` | `-` | All 1/1 example run(s) passed | `2026-12-22` |
| [code_builder](https://pub.dev/packages/code_builder) | `pub.dev` | `4.13.0` | FAIL | `0/1` | `missing_stdlib_or_bridge` | 0/1 passed; missing_stdlib_or_bridge: Bad state: Cannot resolve import "package:dart_style/dart_style.dart" from ../../home/runner/.pub-cache/hosted/pub.dev/code_builder-4.13.0/example/example.dart: Package import "package:dart_style/dar... | `2026-12-22` |
| [cron](https://pub.dev/packages/cron) | `pub.dev` | `0.6.3` | PASS | `1/1` | `-` | All 1/1 example run(s) passed | `2026-12-22` |
| [html_unescape](https://pub.dev/packages/html_unescape) | `pub.dev` | `2.0.0` | PARTIAL | `1/2` | `runtime_error` | 1/2 passed; runtime_error: Runtime Error: 'HtmlUnescape' inherits 'Converter.bind' from the bridged class 'Converter' but has no native object to run it on: 'Converter' has no constructor the interpreter can call, so a script subclass ge... | `2026-12-22` |
| [logging](https://pub.dev/packages/logging) | `pub.dev` | `1.3.0` | PASS | `1/1` | `-` | All 1/1 example run(s) passed | `2026-12-22` |
| [maps_toolkit](https://pub.dev/packages/maps_toolkit) | `pub.dev` | `3.1.0` | PASS | `1/1` | `-` | All 1/1 example run(s) passed | `2026-12-22` |
| [math_expressions](https://pub.dev/packages/math_expressions) | `pub.dev` | `3.2.1` | FAIL | `0/1` | `parser_gap` | 0/1 passed; parser_gap: FormatException: Parse errors in package:petitparser/src/core/context.dart: | `2026-12-22` |
| [petitparser](https://pub.dev/packages/petitparser) | `pub.dev` | `7.3.0` | FAIL | `0/1` | `parser_gap` | 0/1 passed; parser_gap: FormatException: Parse errors in package:petitparser/src/core/context.dart: | `2026-12-22` |
| [platform](https://pub.dev/packages/platform) | `pub.dev` | `3.2.0` | FAIL | `0/8` | `runtime_error` | 0/8 passed; runtime_error: Runtime Error: Failed to load import "package:platform/src/platform_specific/io_native_platform.dart" from module "package:platform/src/platform_specific/io_platform.dart": Superclass 'NativePlatformBase' not f... | `2026-12-22` |
| [pool](https://pub.dev/packages/pool) | `pub.dev` | `1.5.3` | FAIL | `0/1` | `runtime_error` | 0/1 passed; runtime_error: Runtime Error: LateInitializationError: Late variable 'controller' without initializer is accessed before being assigned. | `2026-12-22` |
| [process_run](https://pub.dev/packages/process_run) | `pub.dev` | `1.4.4+3` | FAIL | `0/17` | `runtime_error` | 0/17 passed; runtime_error: Runtime Error: Failed to load export "package:process_run/src/build_runner.dart" from module "package:process_run/cmd_run.dart": Superclass 'PubRunCmd' not found for class 'PbrCmd'. Ensure it's defined. | `2026-12-22` |
| [stop_watch_timer](https://pub.dev/packages/stop_watch_timer) | `pub.dev` | `3.2.2` | FAIL | `0/1` | `platform_or_ffi_dep` | 0/1 passed; platform_or_ffi_dep: Bad state: Cannot resolve import "package:flutter/material.dart" from ../../home/runner/.pub-cache/hosted/pub.dev/stop_watch_timer-3.2.2/example/lib/main.dart: Package import "package:flutter/material.dar... | `2026-12-22` |
| [talker](https://pub.dev/packages/talker) | `pub.dev` | `5.4.1` | FAIL | `0/1` | `runtime_error` | 0/1 passed; runtime_error: Runtime Error: Failed to load export "package:talker_logger/src/filter/loglevel_logger_filter.dart" from module "package:talker_logger/src/filter/filter.dart": Interface 'LoggerFilter' not found for class 'LogL... | `2026-12-22` |
| [uuid](https://pub.dev/packages/uuid) | `pub.dev` | `4.7.0` | PASS | `1/1` | `-` | All 1/1 example run(s) passed | `2026-12-22` |
| [yaml](https://pub.dev/packages/yaml) | `pub.dev` | `3.1.4` | FAIL | `0/1` | `runtime_error` | 0/1 passed; runtime_error: Runtime Error: Failed to load import "package:yaml/src/yaml_node_wrapper.dart" from module "package:yaml/src/yaml_node.dart": Mixin 'UnmodifiableMapMixin' not found during lookup for class 'YamlMapWrapper'. Ens... | `2026-12-22` |

## Error Details

### `pub.dev/code_builder` (`4.13.0`)
- **example/example.dart** (`fail` / `missing_stdlib_or_bridge`):
```
Bad state: Cannot resolve import "package:dart_style/dart_style.dart" from ../../home/runner/.pub-cache/hosted/pub.dev/code_builder-4.13.0/example/example.dart: Package import "package:dart_style/dart_style.dart" is not bridged and not in the same package. Either add it to bridgedLibraries or provide it via explicitSources.
```

### `pub.dev/html_unescape` (`2.0.0`)
- **example/posix_converter.dart** (`fail` / `runtime_error`):
```
Runtime Error: 'HtmlUnescape' inherits 'Converter.bind' from the bridged class 'Converter' but has no native object to run it on: 'Converter' has no constructor the interpreter can call, so a script subclass gets no native super-object, and no receiver proxy is marked for it (register an interface proxy for 'Converter' and mark it with D4.markProxyIsReceiver).
```

### `pub.dev/math_expressions` (`3.2.1`)
- **example/main.dart** (`fail` / `parser_gap`):
```
FormatException: Parse errors in package:petitparser/src/core/context.dart:
  This requires the 'primary-constructors' language feature to be enabled. (offset 253)
```

### `pub.dev/petitparser` (`7.3.0`)
- **example/calc.dart** (`fail` / `parser_gap`):
```
FormatException: Parse errors in package:petitparser/src/core/context.dart:
  This requires the 'primary-constructors' language feature to be enabled. (offset 253)
```

### `pub.dev/platform` (`3.2.0`)
- **example/bin/platform.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:platform/src/platform_specific/io_native_platform.dart" from module "package:platform/src/platform_specific/io_platform.dart": Superclass 'NativePlatformBase' not found for class 'NativePlatform'. Ensure it's defined.
```
- **example/bin/platform_using_switch.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:platform/src/platform_specific/io_native_platform.dart" from module "package:platform/src/platform_specific/io_platform.dart": Superclass 'NativePlatformBase' not found for class 'NativePlatform'. Ensure it's defined.
```
- **example/bin/tree_shake.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:platform/src/platform_specific/io_native_platform.dart" from module "package:platform/src/platform_specific/io_platform.dart": Superclass 'NativePlatformBase' not found for class 'NativePlatform'. Ensure it's defined.
```
- **example/bin/tree_shake_nullaware.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:platform/src/platform_specific/io_native_platform.dart" from module "package:platform/src/platform_specific/io_platform.dart": Superclass 'NativePlatformBase' not found for class 'NativePlatform'. Ensure it's defined.
```
- **example/bin/tree_shake_pattern_const.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:platform/src/platform_specific/io_native_platform.dart" from module "package:platform/src/platform_specific/io_platform.dart": Superclass 'NativePlatformBase' not found for class 'NativePlatform'. Ensure it's defined.
```
- **example/bin/tree_shake_pattern_equals.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:platform/src/platform_specific/io_native_platform.dart" from module "package:platform/src/platform_specific/io_platform.dart": Superclass 'NativePlatformBase' not found for class 'NativePlatform'. Ensure it's defined.
```
- **example/bin/tree_shake_pattern_when.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:platform/src/platform_specific/io_native_platform.dart" from module "package:platform/src/platform_specific/io_platform.dart": Superclass 'NativePlatformBase' not found for class 'NativePlatform'. Ensure it's defined.
```
- **example/bin/tree_shake_shorthand.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:platform/src/platform_specific/io_native_platform.dart" from module "package:platform/src/platform_specific/io_platform.dart": Superclass 'NativePlatformBase' not found for class 'NativePlatform'. Ensure it's defined.
```

### `pub.dev/pool` (`1.5.3`)
- **example/example.dart** (`fail` / `runtime_error`):
```
Runtime Error: LateInitializationError: Late variable 'controller' without initializer is accessed before being assigned.
```

### `pub.dev/process_run` (`1.4.4+3`)
- **example/demo_sync.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load export "package:process_run/src/build_runner.dart" from module "package:process_run/cmd_run.dart": Superclass 'PubRunCmd' not found for class 'PbrCmd'. Ensure it's defined.
```
- **example/my_script.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:yaml/src/yaml_node_wrapper.dart" from module "package:yaml/src/yaml_node.dart": Mixin 'UnmodifiableMapMixin' not found during lookup for class 'YamlMapWrapper'. Ensure it's defined (as a mixin or class mixin).
```
- **example/shell/env_file_location_new.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```
- **example/shell/env_file_location_old.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```
- **example/shell/get_var_now.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```
- **example/shell/prepend_path_dummy.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```
- **example/shell/set_alias_ll.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```
- **example/shell/set_var_now.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```
- **example/shell/shared_stdin.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```
- **example/shell/shared_stdin_not_used.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```
- **example/shell/shell_common.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```
- **example/shell/shell_info.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```
- **example/shell/shell_info_dump.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```
- **example/shell/simple_pipe.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```
- **example/shell_bin.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```
- **example/shell_stdio_lines_grouper.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```
- **example/sudo_example.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:process_run/src/shell.dart" from module "package:process_run/src/shell_context_common.dart": Superclass 'ProcessCmd' not found for class '_ProcessCmd'. Ensure it's defined.
```

### `pub.dev/stop_watch_timer` (`3.2.2`)
- **example/lib/main.dart** (`fail` / `platform_or_ffi_dep`):
```
Bad state: Cannot resolve import "package:flutter/material.dart" from ../../home/runner/.pub-cache/hosted/pub.dev/stop_watch_timer-3.2.2/example/lib/main.dart: Package import "package:flutter/material.dart" is not bridged and not in the same package. Either add it to bridgedLibraries or provide it via explicitSources.
```

### `pub.dev/talker` (`5.4.1`)
- **example/talker_example.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load export "package:talker_logger/src/filter/loglevel_logger_filter.dart" from module "package:talker_logger/src/filter/filter.dart": Interface 'LoggerFilter' not found for class 'LogLevelFilter'. Ensure it's defined.
```

### `pub.dev/yaml` (`3.1.4`)
- **example/example.dart** (`fail` / `runtime_error`):
```
Runtime Error: Failed to load import "package:yaml/src/yaml_node_wrapper.dart" from module "package:yaml/src/yaml_node.dart": Mixin 'UnmodifiableMapMixin' not found during lookup for class 'YamlMapWrapper'. Ensure it's defined (as a mixin or class mixin).
```

