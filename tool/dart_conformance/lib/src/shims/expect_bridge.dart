/// Native-speed `package:expect` & `package:meta` bridges for `D4rtRunner`.
///
/// Covers:
/// - `package:expect/expect.dart` (`Expect.*`, `ExpectException`,
///   `hasSoundNullSafety`, `hasUnsoundNullSafety`)
/// - `package:expect/async_helper.dart` and `package:async_helper/async_helper.dart`
///   (`asyncStart`, `asyncEnd`, `asyncSuccess`, `asyncTest`, `asyncExpectThrows`,
///   `asyncExpectThrowsWhen`)
/// - `package:expect/variations.dart` (sound-null-safety VM configuration flags)
/// - `package:expect/config.dart` (VM configuration constants)
/// - `package:meta/meta.dart` (common annotations used in language tests)
library;

import 'dart:async';

import 'package:tom_d4rt_ast/runtime.dart';

/// Host-typed exception thrown on any `Expect.*` assertion failure so the
/// runner classifies assertion mismatches cleanly as `failExpect`.
class ConformanceExpectException implements Exception {
  final String message;

  ConformanceExpectException(this.message);

  @override
  String toString() => 'ExpectException: $message';
}

/// Tracks pending `asyncStart()` / `asyncEnd()` operations for one test run.
class AsyncTestTracker {
  bool _initialized = false;
  int _pending = 0;
  final Completer<void> _done = Completer<void>();

  bool get isActive => _initialized;
  int get pendingCount => _pending;
  Future<void> get done => _done.future;

  void start([int count = 1]) {
    if (count <= 0) return;
    if (_initialized && _pending == 0) {
      throw ConformanceExpectException(
        'asyncStart() called after async test already completed.',
      );
    }
    _initialized = true;
    _pending += count;
  }

  void end() {
    if (_pending <= 0) {
      if (!_initialized) {
        throw ConformanceExpectException(
          'asyncEnd() called before asyncStart().',
        );
      }
      throw ConformanceExpectException(
        'asyncEnd() called more times than asyncStart().',
      );
    }
    _pending--;
    if (_pending == 0 && !_done.isCompleted) {
      _done.complete();
    }
  }
}

/// Registers `package:expect/*`, `package:async_helper/*`, and
/// `package:meta/meta.dart` bridges onto [runner].
void registerExpectBridges(
  D4rtRunner runner, {
  required AsyncTestTracker asyncTracker,
}) {
  const expectLib = 'package:expect/expect.dart';

  // `ExpectException` class (so tests can `catch (e) on ExpectException`).
  final expectExceptionClass = BridgedClass(
    nativeType: ConformanceExpectException,
    name: 'ExpectException',
    constructors: {
      '': (visitor, positional, named) {
        final msg = positional.isNotEmpty ? '${positional[0]}' : '';
        return ConformanceExpectException(msg);
      },
    },
    getters: {
      'message': (visitor, target) =>
          (target as ConformanceExpectException).message,
    },
    methods: {
      'toString': (visitor, target, positional, named, typeArgs) =>
          (target as ConformanceExpectException).toString(),
    },
    staticMethods: {
      'setTestNameCallback': (visitor, positional, named, typeArgs) => null,
    },
  );
  runner.registerBridgedClass(expectExceptionClass, expectLib);

  // `Expect` class with static assertion methods.
  final expectClass = BridgedClass(
    nativeType: _ExpectNamespace,
    name: 'Expect',
    staticMethods: {
      'equals': (visitor, pos, named, typeArgs) {
        final expected = pos[0];
        final actual = pos[1];
        final reason = pos.length > 2 ? _asReason(pos[2]) : '';
        if (!_interpEquals(visitor, expected, actual)) {
          _fail(
            'Expect.equals(expected: <$expected>, actual: <$actual>)$reason fails.',
          );
        }
        return null;
      },
      'notEquals': (visitor, pos, named, typeArgs) {
        final unexpected = pos[0];
        final actual = pos[1];
        final reason = pos.length > 2 ? _asReason(pos[2]) : '';
        if (_interpEquals(
          visitor,
          unexpected,
          actual,
          treatNaNAsEqual: false,
          allowIdentityShortcut: false,
        )) {
          _fail(
            'Expect.notEquals(unexpected: <$unexpected>, actual: <$actual>)$reason fails.',
          );
        }
        return null;
      },
      'isTrue': (visitor, pos, named, typeArgs) {
        final actual = _unwrap(pos[0]);
        final reason = pos.length > 1 ? _asReason(pos[1]) : '';
        if (!identical(actual, true)) {
          _fail('Expect.isTrue($actual$reason) fails.');
        }
        return null;
      },
      'isFalse': (visitor, pos, named, typeArgs) {
        final actual = _unwrap(pos[0]);
        final reason = pos.length > 1 ? _asReason(pos[1]) : '';
        if (!identical(actual, false)) {
          _fail('Expect.isFalse($actual$reason) fails.');
        }
        return null;
      },
      'isNull': (visitor, pos, named, typeArgs) {
        final actual = _unwrap(pos[0]);
        final reason = pos.length > 1 ? _asReason(pos[1]) : '';
        if (actual != null) {
          _fail('Expect.isNull(actual: <$actual>$reason) fails.');
        }
        return null;
      },
      'isNotNull': (visitor, pos, named, typeArgs) {
        final actual = _unwrap(pos[0]);
        final reason = pos.length > 1 ? _asReason(pos[1]) : '';
        if (actual == null) {
          _fail('Expect.isNotNull(actual: <$actual>$reason) fails.');
        }
        return null;
      },
      'isEmpty': (visitor, pos, named, typeArgs) {
        final actual = pos[0];
        final reason = pos.length > 1 ? _asReason(pos[1]) : '';
        final empty = _interpIsEmpty(visitor, actual);
        if (!empty) {
          _fail('Expect.isEmpty(actual: <$actual>$reason) fails.');
        }
        return null;
      },
      'isNotEmpty': (visitor, pos, named, typeArgs) {
        final actual = pos[0];
        final reason = pos.length > 1 ? _asReason(pos[1]) : '';
        final empty = _interpIsEmpty(visitor, actual);
        if (empty) {
          _fail('Expect.isNotEmpty(actual: <$actual>$reason) fails.');
        }
        return null;
      },
      'identical': (visitor, pos, named, typeArgs) {
        final a = _unwrap(pos[0]);
        final b = _unwrap(pos[1]);
        final reason = pos.length > 2 ? _asReason(pos[2]) : '';
        // pkg:expect's identical() is Dart's identical() — ask the
        // interpreter's guest identity (Type canonicalisation across
        // carriers/generations, proxy unwrapping), not host identical()
        // on internal carrier objects.
        if (!d4rtGuestIdentical(a, b)) {
          _fail('Expect.identical(expected: <$a>, actual: <$b>$reason) fails.');
        }
        return null;
      },
      'notIdentical': (visitor, pos, named, typeArgs) {
        final a = _unwrap(pos[0]);
        final b = _unwrap(pos[1]);
        final reason = pos.length > 2 ? _asReason(pos[2]) : '';
        if (d4rtGuestIdentical(a, b)) {
          _fail(
            'Expect.notIdentical(unexpected: <$a>, actual: <$b>$reason) fails.',
          );
        }
        return null;
      },
      'allIdentical': (visitor, pos, named, typeArgs) {
        final list = (_unwrap(pos[0]) as List).map(_unwrap).toList();
        final reason = pos.length > 1 ? _asReason(pos[1]) : '';
        if (list.length > 1) {
          final first = list.first;
          for (var i = 1; i < list.length; i++) {
            if (!d4rtGuestIdentical(first, list[i])) {
              _fail('Expect.allIdentical($list$reason) fails at index $i.');
            }
          }
        }
        return null;
      },
      'allDistinct': (visitor, pos, named, typeArgs) {
        final list = (_unwrap(pos[0]) as List).map(_unwrap).toList();
        final reason = pos.length > 1 ? _asReason(pos[1]) : '';
        for (var i = 0; i < list.length; i++) {
          for (var j = i + 1; j < list.length; j++) {
            if (d4rtGuestIdentical(list[i], list[j])) {
              _fail(
                'Expect.allDistinct($list$reason) fails: indices $i and $j are identical.',
              );
            }
          }
        }
        return null;
      },
      'fail': (visitor, pos, named, typeArgs) {
        final msg = pos.isNotEmpty ? '${pos[0]}' : '';
        _fail('Expect.fail(\'$msg\')');
      },
      'testError': (visitor, pos, named, typeArgs) {
        final msg = pos.isNotEmpty ? '${pos[0]}' : '';
        _fail('Test error: $msg');
      },
      'approxEquals': (visitor, pos, named, typeArgs) {
        final expected = (_unwrap(pos[0]) as num).toDouble();
        final actual = (_unwrap(pos[1]) as num).toDouble();
        var tolerance = pos.length > 2 && pos[2] != null
            ? (_unwrap(pos[2]) as num).toDouble()
            : -1.0;
        final reason = pos.length > 3 ? _asReason(pos[3]) : '';
        if (tolerance < 0) {
          tolerance = (expected / 1e4).abs();
        }
        if ((expected - actual).abs() > tolerance) {
          _fail(
            'Expect.approxEquals(expected:<$expected>, actual:<$actual>, '
            'tolerance:<$tolerance>$reason) fails',
          );
        }
        return null;
      },
      'listEquals': (visitor, pos, named, typeArgs) {
        final expected = _unwrap(pos[0]) as List;
        final actual = _unwrap(pos[1]) as List;
        final reason = pos.length > 2 ? _asReason(pos[2]) : '';
        if (expected.length != actual.length) {
          _fail(
            'Expect.listEquals(length expected:${expected.length}, '
            'actual:${actual.length}$reason) fails',
          );
        }
        for (var i = 0; i < expected.length; i++) {
          if (!_interpEquals(visitor, expected[i], actual[i])) {
            _fail(
              'Expect.listEquals(at index $i, expected:<${expected[i]}>, '
              'actual:<${actual[i]}>$reason) fails',
            );
          }
        }
        return null;
      },
      'mapEquals': (visitor, pos, named, typeArgs) {
        final expected = _unwrap(pos[0]) as Map;
        final actual = _unwrap(pos[1]) as Map;
        final reason = pos.length > 2 ? _asReason(pos[2]) : '';
        if (expected.length != actual.length) {
          _fail(
            'Expect.mapEquals(length expected:${expected.length}, '
            'actual:${actual.length}$reason) fails',
          );
        }
        for (final key in expected.keys) {
          if (!actual.containsKey(key) ||
              !_interpEquals(visitor, expected[key], actual[key])) {
            _fail(
              'Expect.mapEquals(at key <$key>, expected:<${expected[key]}>, '
              'actual:<${actual[key]}>$reason) fails',
            );
          }
        }
        return null;
      },
      'setEquals': (visitor, pos, named, typeArgs) {
        final expected = (_unwrap(pos[0]) as Iterable).toList();
        final actual = (_unwrap(pos[1]) as Iterable).toList();
        final reason = pos.length > 2 ? _asReason(pos[2]) : '';
        for (final e in expected) {
          if (!actual.any((a) => _interpEquals(visitor, e, a))) {
            _fail('Expect.setEquals(missing <$e>$reason) fails');
          }
        }
        for (final a in actual) {
          if (!expected.any((e) => _interpEquals(visitor, e, a))) {
            _fail('Expect.setEquals(unexpected <$a>$reason) fails');
          }
        }
        return null;
      },
      'deepEquals': (visitor, pos, named, typeArgs) {
        _deepEquals(visitor, pos[0], pos[1], <Object>[]);
        return null;
      },
      'stringEquals': (visitor, pos, named, typeArgs) {
        final expected = _unwrap(pos[0]) as String?;
        final actual = _unwrap(pos[1]) as String?;
        final reason = pos.length > 2 ? _asReason(pos[2]) : '';
        if (expected != actual) {
          _fail(
            'Expect.stringEquals(expected: <$expected>, actual: <$actual>$reason) fails.',
          );
        }
        return null;
      },
      'contains': (visitor, pos, named, typeArgs) {
        final needle = _unwrap(pos[0]) as Pattern;
        final actual = _unwrap(pos[1]) as String;
        final reason = pos.length > 2 ? _asReason(pos[2]) : '';
        if (!actual.contains(needle)) {
          _fail(
            'Expect.contains(expected: <$needle>, actual: <$actual>$reason) fails.',
          );
        }
        return null;
      },
      'containsAny': (visitor, pos, named, typeArgs) {
        final needles = (_unwrap(pos[0]) as Iterable)
            .map(_unwrap)
            .cast<Pattern>();
        final actual = _unwrap(pos[1]) as String;
        final reason = pos.length > 2 ? _asReason(pos[2]) : '';
        if (!needles.any(actual.contains)) {
          _fail(
            'Expect.containsAny(expected any of: <$needles>, actual: <$actual>$reason) fails.',
          );
        }
        return null;
      },
      'containsInOrder': (visitor, pos, named, typeArgs) {
        final needles = (_unwrap(pos[0]) as Iterable)
            .map(_unwrap)
            .cast<Pattern>();
        final actual = _unwrap(pos[1]) as String;
        final reason = pos.length > 2 ? _asReason(pos[2]) : '';
        var idx = 0;
        for (final needle in needles) {
          final m = needle.allMatches(actual, idx).firstOrNull;
          if (m == null) {
            _fail(
              'Expect.containsInOrder(missing <$needle> after $idx in <$actual>$reason) fails.',
            );
          }
          idx = m.end;
        }
        return null;
      },
      'throws': (visitor, pos, named, typeArgs) {
        final computation = pos[0];
        final check = pos.length > 1 ? pos[1] : null;
        final reason = pos.length > 2 ? _asReason(pos[2]) : '';
        final expectedType = (typeArgs != null && typeArgs.isNotEmpty)
            ? typeArgs.first
            : null;
        return _expectThrows(
          visitor,
          computation,
          expectedType: expectedType,
          check: check,
          reason: reason,
        );
      },
      'throwsWhen': (visitor, pos, named, typeArgs) {
        final condition = identical(_unwrap(pos[0]), true);
        final computation = pos[1];
        final check = pos.length > 2 ? pos[2] : null;
        final reason = pos.length > 3 ? _asReason(pos[3]) : '';
        if (!condition) {
          _invokeCallable(visitor, computation, const []);
          return null;
        }
        final expectedType = (typeArgs != null && typeArgs.isNotEmpty)
            ? typeArgs.first
            : null;
        return _expectThrows(
          visitor,
          computation,
          expectedType: expectedType,
          check: check,
          reason: reason,
        );
      },
      'throwsArgumentError': (visitor, pos, named, typeArgs) =>
          _expectThrowsNative<ArgumentError>(visitor, pos),
      'throwsAssertionError': (visitor, pos, named, typeArgs) =>
          _expectThrowsNative<AssertionError>(visitor, pos),
      'throwsFormatException': (visitor, pos, named, typeArgs) =>
          _expectThrowsNative<FormatException>(visitor, pos),
      'throwsNoSuchMethodError': (visitor, pos, named, typeArgs) =>
          _expectThrowsNative<NoSuchMethodError>(visitor, pos),
      'throwsRangeError': (visitor, pos, named, typeArgs) =>
          _expectThrowsNative<RangeError>(visitor, pos),
      'throwsStateError': (visitor, pos, named, typeArgs) =>
          _expectThrowsNative<StateError>(visitor, pos),
      'throwsTypeError': (visitor, pos, named, typeArgs) =>
          _expectThrowsNative<TypeError>(visitor, pos),
      'throwsTypeErrorWhen': (visitor, pos, named, typeArgs) {
        final condition = identical(_unwrap(pos[0]), true);
        if (!condition) {
          _invokeCallable(visitor, pos[1], const []);
          return null;
        }
        return _expectThrowsNative<TypeError>(visitor, pos.sublist(1));
      },
      'throwsUnsupportedError': (visitor, pos, named, typeArgs) =>
          _expectThrowsNative<UnsupportedError>(visitor, pos),
      'type': (visitor, pos, named, typeArgs) {
        final value = pos[0];
        final reason = pos.length > 1 ? _asReason(pos[1]) : '';
        if (typeArgs != null && typeArgs.isNotEmpty) {
          if (!_valueMatchesRuntimeType(visitor, value, typeArgs.first)) {
            _fail(
              'Expect.type(<$value> is ${typeArgs.first.name}$reason) fails.',
            );
          }
        }
        return null;
      },
      'notType': (visitor, pos, named, typeArgs) {
        final value = pos[0];
        final reason = pos.length > 1 ? _asReason(pos[1]) : '';
        if (typeArgs != null && typeArgs.isNotEmpty) {
          if (_valueMatchesRuntimeType(visitor, value, typeArgs.first)) {
            _fail(
              'Expect.notType(<$value> is! ${typeArgs.first.name}$reason) fails.',
            );
          }
        }
        return null;
      },
      'subtype': (visitor, pos, named, typeArgs) {
        if (typeArgs != null && typeArgs.length >= 2) {
          if (!typeArgs[0].isSubtypeOf(typeArgs[1])) {
            _fail(
              'Expect.subtype<${typeArgs[0].name}, ${typeArgs[1].name}>() fails.',
            );
          }
        }
        return null;
      },
      'runtimeSubtype': (visitor, pos, named, typeArgs) {
        if (typeArgs != null && typeArgs.length >= 2) {
          if (!typeArgs[0].isSubtypeOf(typeArgs[1])) {
            _fail(
              'Expect.runtimeSubtype<${typeArgs[0].name}, ${typeArgs[1].name}>() fails.',
            );
          }
        }
        return null;
      },
      'notSubtype': (visitor, pos, named, typeArgs) {
        if (typeArgs != null && typeArgs.length >= 2) {
          if (typeArgs[0].isSubtypeOf(typeArgs[1])) {
            _fail(
              'Expect.notSubtype<${typeArgs[0].name}, ${typeArgs[1].name}>() fails.',
            );
          }
        }
        return null;
      },
    },
  );
  runner.registerBridgedClass(expectClass, expectLib);
  runner.registerGlobalGetter('hasSoundNullSafety', () => true, expectLib);
  runner.registerGlobalGetter('hasUnsoundNullSafety', () => false, expectLib);

  // `package:expect/async_helper.dart` & `package:async_helper/async_helper.dart`
  for (final asyncLib in const [
    'package:expect/async_helper.dart',
    'package:async_helper/async_helper.dart',
  ]) {
    runner.registerTopLevelFunction('asyncStart', (
      visitor,
      pos,
      named,
      typeArgs,
    ) {
      final count = pos.isNotEmpty && pos[0] != null
          ? _unwrap(pos[0]) as int
          : 1;
      asyncTracker.start(count);
      return null;
    }, asyncLib);
    runner.registerTopLevelFunction('asyncEnd', (
      visitor,
      pos,
      named,
      typeArgs,
    ) {
      asyncTracker.end();
      return null;
    }, asyncLib);
    runner.registerTopLevelFunction('asyncSuccess', (
      visitor,
      pos,
      named,
      typeArgs,
    ) {
      asyncTracker.end();
      return null;
    }, asyncLib);
    runner.registerTopLevelFunction('asyncTest', (
      visitor,
      pos,
      named,
      typeArgs,
    ) {
      asyncTracker.start();
      final res = _invokeCallable(visitor, pos[0], const []);
      if (res is Future) {
        return res.then((_) => asyncTracker.end());
      }
      asyncTracker.end();
      return Future<void>.value();
    }, asyncLib);
    runner.registerTopLevelFunction('asyncExpectThrows', (
      visitor,
      pos,
      named,
      typeArgs,
    ) {
      asyncTracker.start();
      final expectedType = (typeArgs != null && typeArgs.isNotEmpty)
          ? typeArgs.first
          : null;
      final reason = pos.length > 1 ? _asReason(pos[1]) : '';
      final rawFuture = _unwrap(pos[0]);
      if (rawFuture is! Future) {
        _fail('asyncExpectThrows expected a Future, got $rawFuture');
      }
      return rawFuture.then<Object?>(
        (val) {
          _fail(
            'asyncExpectThrows$reason: Future completed with value <$val> instead of throwing.',
          );
        },
        onError: (Object error, StackTrace st) {
          final actual = _unwrapThrown(error);
          if (actual is ConformanceExpectException) throw actual;
          if (expectedType != null &&
              !_valueMatchesRuntimeType(visitor, actual, expectedType)) {
            _fail(
              'asyncExpectThrows<${expectedType.name}>$reason: '
              'got <$actual> (${actual.runtimeType}).',
            );
          }
          asyncTracker.end();
          return actual;
        },
      );
    }, asyncLib);
    runner.registerTopLevelFunction('asyncExpectThrowsWhen', (
      visitor,
      pos,
      named,
      typeArgs,
    ) {
      final condition = identical(_unwrap(pos[0]), true);
      final rawFuture = _unwrap(pos[1]);
      if (rawFuture is! Future) {
        _fail('asyncExpectThrowsWhen expected a Future, got $rawFuture');
      }
      if (!condition) {
        asyncTracker.start();
        return rawFuture.then<Object?>((_) {
          asyncTracker.end();
          return null;
        });
      }
      asyncTracker.start();
      final expectedType = (typeArgs != null && typeArgs.isNotEmpty)
          ? typeArgs.first
          : null;
      final reason = pos.length > 2 ? _asReason(pos[2]) : '';
      return rawFuture.then<Object?>(
        (val) {
          _fail('asyncExpectThrowsWhen$reason: Future completed with <$val>.');
        },
        onError: (Object error, StackTrace st) {
          final actual = _unwrapThrown(error);
          if (actual is ConformanceExpectException) throw actual;
          if (expectedType != null &&
              !_valueMatchesRuntimeType(visitor, actual, expectedType)) {
            _fail(
              'asyncExpectThrowsWhen<${expectedType.name}>$reason: '
              'got <$actual>.',
            );
          }
          asyncTracker.end();
          return actual;
        },
      );
    }, asyncLib);
  }

  // `package:expect/variations.dart` (Dart VM sound null safety defaults).
  const variationsLib = 'package:expect/variations.dart';
  var assertsEnabled = false;
  assert(() {
    assertsEnabled = true;
    return true;
  }());
  runner.registerGlobalVariable(
    'enabledAsserts',
    assertsEnabled,
    variationsLib,
  );
  runner.registerGlobalVariable('unsoundNullSafety', false, variationsLib);
  runner.registerGlobalVariable('jsNumbers', false, variationsLib);
  runner.registerGlobalGetter('readableTypeStrings', () => true, variationsLib);
  runner.registerGlobalGetter('minifiedSymbols', () => false, variationsLib);
  runner.registerGlobalGetter(
    'symbolicUnminifiedStackTraces',
    () => true,
    variationsLib,
  );
  runner.registerGlobalGetter(
    'preciseErrorsWithDetails',
    () => true,
    variationsLib,
  );
  runner.registerGlobalGetter(
    'errorsHaveStackTrace',
    () => true,
    variationsLib,
  );
  runner.registerGlobalGetter('checkedParameters', () => true, variationsLib);
  runner.registerGlobalGetter(
    'checkedImplicitDowncasts',
    () => true,
    variationsLib,
  );
  runner.registerGlobalGetter(
    'rtiOptimizationsDisabled',
    () => true,
    variationsLib,
  );
  runner.registerGlobalGetter(
    'checkedExplicitCasts',
    () => true,
    variationsLib,
  );

  // `package:expect/config.dart`
  const configLib = 'package:expect/config.dart';
  runner.registerGlobalGetter('isVmConfiguration', () => true, configLib);
  runner.registerGlobalGetter('isVmAotConfiguration', () => false, configLib);
  runner.registerGlobalGetter('isVmJitConfiguration', () => true, configLib);
  runner.registerGlobalGetter('isDdcConfiguration', () => false, configLib);
  runner.registerGlobalGetter('isDart2jsConfiguration', () => false, configLib);
  runner.registerGlobalGetter(
    'isDart2wasmConfiguration',
    () => false,
    configLib,
  );
  runner.registerGlobalGetter(
    'configAsString',
    () => 'vm-linux-release-x64',
    configLib,
  );

  // `package:meta/meta.dart` — lightweight annotation constants & classes.
  const metaLib = 'package:meta/meta.dart';
  for (final name in const [
    'alwaysThrows',
    'checked',
    'doNotStore',
    'doNotSubmit',
    'experimental',
    'factory',
    'immutable',
    'internal',
    'invalidType',
    'isTest',
    'isTestGroup',
    'literal',
    'mustBeConst',
    'mustBeOverridden',
    'mustCallSuper',
    'nonVirtual',
    'optionalTypeArgs',
    'protected',
    'redeclare',
    'reopen',
    'required',
    'sealed',
    'useResult',
    'visibleForOverriding',
    'visibleForTesting',
  ]) {
    runner.registerGlobalVariable(name, const _MetaAnnotation(), metaLib);
  }
  runner.registerBridgedClass(
    BridgedClass(
      nativeType: _MetaAnnotation,
      name: 'Immutable',
      constructors: {'': (v, p, n) => const _MetaAnnotation()},
    ),
    metaLib,
  );
  runner.registerBridgedClass(
    BridgedClass(
      nativeType: _MetaAnnotation,
      name: 'Required',
      constructors: {'': (v, p, n) => const _MetaAnnotation()},
    ),
    metaLib,
  );
  runner.registerBridgedClass(
    BridgedClass(
      nativeType: _MetaAnnotation,
      name: 'UseResult',
      constructors: {
        '': (v, p, n) => const _MetaAnnotation(),
        'unless': (v, p, n) => const _MetaAnnotation(),
      },
    ),
    metaLib,
  );
}

class _ExpectNamespace {}

class _MetaAnnotation {
  const _MetaAnnotation();
}

Never _fail(String message) => throw ConformanceExpectException(message);

String _asReason(Object? raw) {
  final s = _unwrap(raw);
  if (s == null || s == '') return '';
  return ", '$s'";
}

Object? _unwrap(Object? v) => v is BridgedInstance ? v.nativeObject : v;

Object? _invokeCallable(
  InterpreterVisitor visitor,
  Object? fn,
  List<Object?> positional,
) {
  if (fn is Callable) {
    return fn.call(visitor, positional, const {});
  }
  if (fn is Function) {
    return Function.apply(fn, positional);
  }
  throw RuntimeD4rtException(
    'Expected callable function, got ${fn.runtimeType}',
  );
}

bool _interpEquals(
  InterpreterVisitor visitor,
  Object? a,
  Object? b, {
  bool treatNaNAsEqual = true,
  bool allowIdentityShortcut = true,
}) {
  if (a == null || b == null) return a == null && b == null;
  if (a is InterpretedRecord && b is InterpretedRecord) {
    if (a.positionalFields.length != b.positionalFields.length ||
        a.namedFields.length != b.namedFields.length) {
      return false;
    }
    for (var i = 0; i < a.positionalFields.length; i++) {
      if (!_interpEquals(
        visitor,
        a.positionalFields[i],
        b.positionalFields[i],
        treatNaNAsEqual: false,
        allowIdentityShortcut: false,
      )) {
        return false;
      }
    }
    for (final key in a.namedFields.keys) {
      if (!b.namedFields.containsKey(key) ||
          !_interpEquals(
            visitor,
            a.namedFields[key],
            b.namedFields[key],
            treatNaNAsEqual: false,
            allowIdentityShortcut: false,
          )) {
        return false;
      }
    }
    return true;
  }
  if (a is InterpretedInstance) {
    final op = a.klass.findOperator('==');
    if (op != null) {
      final res = op.bind(a).call(visitor, [b], const {});
      return identical(_unwrap(res), true);
    }
    return identical(a, b);
  }
  final ua = _unwrap(a);
  final ub = _unwrap(b);
  if (ua is double && ub is double && ua.isNaN && ub.isNaN) {
    return treatNaNAsEqual;
  }
  if (allowIdentityShortcut && identical(a, b)) return true;
  return ua == ub;
}

bool _interpIsEmpty(InterpreterVisitor visitor, Object? target) {
  if (target is InterpretedInstance) {
    final getter = target.klass.findInstanceGetter('isEmpty');
    if (getter != null) {
      final res = getter.bind(target).call(visitor, const [], const {});
      return identical(_unwrap(res), true);
    }
  }
  final u = _unwrap(target);
  if (u is Iterable) return u.isEmpty;
  if (u is Map) return u.isEmpty;
  if (u is String) return u.isEmpty;
  throw RuntimeD4rtException(
    'Expect.isEmpty/isNotEmpty expected Iterable, got ${u.runtimeType}',
  );
}

void _deepEquals(
  InterpreterVisitor visitor,
  Object? expected,
  Object? actual,
  List<Object> path,
) {
  final ue = _unwrap(expected);
  final ua = _unwrap(actual);
  if (ue is List && ua is List) {
    if (ue.length != ua.length) {
      _fail(
        'Expect.deepEquals(at $path, length expected:${ue.length}, actual:${ua.length})',
      );
    }
    for (var i = 0; i < ue.length; i++) {
      _deepEquals(visitor, ue[i], ua[i], [...path, i]);
    }
    return;
  }
  if (ue is Map && ua is Map) {
    if (ue.length != ua.length) {
      _fail(
        'Expect.deepEquals(at $path, map length expected:${ue.length}, actual:${ua.length})',
      );
    }
    for (final k in ue.keys) {
      if (!ua.containsKey(k)) {
        _fail('Expect.deepEquals(at $path, missing key <$k>)');
      }
      _deepEquals(visitor, ue[k], ua[k], [...path, k as Object]);
    }
    return;
  }
  if (!_interpEquals(visitor, expected, actual)) {
    _fail(
      'Expect.deepEquals(at $path, expected:<$expected>, actual:<$actual>)',
    );
  }
}

Object _unwrapThrown(Object rawError) {
  var current = unwrapScriptError(rawError);
  while (current is RuntimeD4rtException && current.originalException != null) {
    current = unwrapScriptError(current.originalException!);
  }
  return current;
}

Object? _expectThrows(
  InterpreterVisitor visitor,
  Object? computation, {
  RuntimeType? expectedType,
  Object? check,
  required String reason,
}) {
  try {
    _invokeCallable(visitor, computation, const []);
  } catch (rawError) {
    final thrown = _unwrapThrown(rawError);
    // Re-throw internal ExpectException only if expectedType wasn't explicitly
    // expecting ExpectException itself.
    if (thrown is ConformanceExpectException &&
        (expectedType == null || expectedType.name != 'ExpectException')) {
      rethrow;
    }
    if (expectedType != null &&
        !_valueMatchesRuntimeType(visitor, thrown, expectedType)) {
      _fail(
        'Expect.throws<${expectedType.name}>(actual: <$thrown> '
        'of type ${thrown.runtimeType}$reason) fails.',
      );
    }
    if (check != null) {
      final ok = _invokeCallable(visitor, check, [thrown]);
      if (!identical(_unwrap(ok), true)) {
        _fail('Expect.throws(check failed for <$thrown>$reason) fails.');
      }
    }
    return thrown;
  }
  _fail('Expect.throws(did not throw$reason) fails.');
}

Object? _expectThrowsNative<T extends Object>(
  InterpreterVisitor visitor,
  List<Object?> pos,
) {
  final computation = pos[0];
  final reason = pos.length > 1 ? _asReason(pos[1]) : '';
  try {
    _invokeCallable(visitor, computation, const []);
  } catch (rawError) {
    final thrown = _unwrapThrown(rawError);
    if (thrown is ConformanceExpectException) rethrow;
    final unwrapped = _unwrap(thrown);
    if (unwrapped is T) return unwrapped;
    if (T == Error && unwrapped is LateInitializationError) return unwrapped;
    // Also match common runtime exception names from tom_d4rt_ast where
    // interpreter throws RuntimeD4rtException wrapping TypeError/NoSuchMethodError/etc.
    if (_matchesExpectedErrorByName(T, unwrapped)) {
      return unwrapped;
    }
    _fail(
      'Expect.throws$T(actual: <$unwrapped> of type ${unwrapped.runtimeType}$reason) fails.',
    );
  }
  _fail('Expect.throws$T(did not throw$reason) fails.');
}

bool _matchesExpectedErrorByName(Type expectedNative, Object? thrown) {
  if (thrown == null) return false;
  if (thrown is InterpretedInstance) {
    return thrown.klass.name == expectedNative.toString();
  }
  return false;
}

bool _valueMatchesRuntimeType(
  InterpreterVisitor visitor,
  Object? value,
  RuntimeType targetType,
) {
  final targetName = targetType.name;
  if (targetName == 'dynamic' || targetName == 'Object') {
    return targetName == 'dynamic' || value != null;
  }
  if (value == null) {
    return targetName == 'Null' || targetName.endsWith('?');
  }
  if (value is InterpretedInstance) {
    return value.klass.isSubtypeOf(targetType, value: value);
  }
  final unwrapped = _unwrap(value);
  if (targetType is BridgedClass) {
    final nt = targetType.nativeType;
    if (nt == Object) return unwrapped != null;
    if (nt == int) return unwrapped is int;
    if (nt == double) return unwrapped is double;
    if (nt == num) return unwrapped is num;
    if (nt == String) return unwrapped is String;
    if (nt == bool) return unwrapped is bool;
    if (nt == List) return unwrapped is List;
    if (nt == Map) return unwrapped is Map;
    if (nt == Set) return unwrapped is Set;
    if (nt == Iterable) return unwrapped is Iterable;
    if (nt == Function) return unwrapped is Function || value is Callable;
    if (nt == TypeError) return unwrapped is TypeError;
    if (nt == ArgumentError) return unwrapped is ArgumentError;
    if (nt == RangeError) return unwrapped is RangeError;
    if (nt == StateError) return unwrapped is StateError;
    if (nt == FormatException) return unwrapped is FormatException;
    if (nt == NoSuchMethodError) return unwrapped is NoSuchMethodError;
    if (nt == UnsupportedError) return unwrapped is UnsupportedError;
    if (nt == AssertionError) return unwrapped is AssertionError;
    if (nt == Error) {
      return unwrapped is Error || unwrapped is LateInitializationError;
    }
    if (nt == Exception) return unwrapped is Exception;
    if (nt == ConformanceExpectException) {
      return unwrapped is ConformanceExpectException;
    }
  }
  if (targetType is AppliedRuntimeType &&
      (unwrapped is List || unwrapped is Set || unwrapped is Map)) {
    final written = writtenCollectionTypeArgumentsOf(unwrapped);
    if (written != null && written.isNotEmpty) {
      final base = visitor.environment.getRuntimeType(value);
      if (base != null) {
        return AppliedRuntimeType(base, written).isSubtypeOf(
          targetType,
          value: value,
        );
      }
    }
  }
  if (targetType is AppliedRuntimeType ||
      targetType is NullableRuntimeType ||
      targetType is FunctionRuntimeType ||
      targetType is RecordRuntimeType ||
      targetType is FutureOrRuntimeType) {
    final valueType =
        visitor.environment.appliedRuntimeTypeOf(value) ??
        visitor.environment.getRuntimeType(value);
    return valueType != null && isDartSubtype(valueType, targetType);
  }
  final valueType = visitor.environment.getRuntimeType(value);
  return valueType?.isSubtypeOf(targetType, value: value) ?? false;
}
