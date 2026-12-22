# Dart Package Compatibility Report (`tom_d4rt_ast`)

Auto-updated by the `Package Compatibility Check` workflow (`tool/pkg_compat/bin/check_package.dart`).

**Totals:** `5` checked — `4` passing, `0` partial, `1` failing.

| Package | Registry | Version | Status | Entries | Error Category | Summary | Checked (UTC) |
| --- | --- | --- | --- | --- | --- | --- | --- |
| [characters](https://pub.dev/packages/characters) | `pub.dev` | `1.4.1` | PASS | `1/1` | `-` | All 1/1 example run(s) passed | `2026-12-22` |
| [logging](https://pub.dev/packages/logging) | `pub.dev` | `1.3.0` | PASS | `1/1` | `-` | All 1/1 example run(s) passed | `2026-12-22` |
| [maps_toolkit](https://pub.dev/packages/maps_toolkit) | `pub.dev` | `3.1.0` | PASS | `1/1` | `-` | All 1/1 example run(s) passed | `2026-12-22` |
| [petitparser](https://pub.dev/packages/petitparser) | `pub.dev` | `7.3.0` | FAIL | `0/1` | `parser_gap` | 0/1 passed; parser_gap: FormatException: Parse errors in package:petitparser/src/core/context.dart: | `2026-12-22` |
| [uuid](https://pub.dev/packages/uuid) | `pub.dev` | `4.7.0` | PASS | `1/1` | `-` | All 1/1 example run(s) passed | `2026-12-22` |

## Error Details

### `pub.dev/petitparser` (`7.3.0`)
- **example/calc.dart** (`fail` / `parser_gap`):
```
FormatException: Parse errors in package:petitparser/src/core/context.dart:
  This requires the 'primary-constructors' language feature to be enabled. (offset 253)
```

