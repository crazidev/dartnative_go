import 'dart:async';
import 'package:tom_d4rt_ast/runtime.dart';

/// Bridge for `dart:async`'s [Zone].
///
/// Deliberately tight: only the ambient observation and delegation members
/// (`current`, `handleUncaughtError`, `run`/`runUnary`/`runBinary`, `fork`,
/// `parent`). These execute honestly atop the host zone —
/// guest async code already runs on host microtasks/timers, so `Zone.current`
/// inside a guest callback is a real zone and routing an error through it
/// (dio's interceptor error path) behaves as on the VM.
///
/// The interception members (`runZoned`, `runZonedGuarded`) stay unbridged:
/// a guest-installed zone would claim control flow, scheduling and error
/// handling the interpreter owns, so a bridge there could only be a no-op
/// shell. See `unbridged_reasons.dart`.
class ZoneAsync {
  static void register(Environment environment) {
    environment.defineBridge(definition);
    environment.define(
      'runZoned',
      NativeFunction((visitor, positionalArgs, namedArgs, _) {
        if (positionalArgs.isEmpty) {
          throw RuntimeD4rtException('runZoned expects a body function.');
        }
        final body = positionalArgs[0];
        Map<Object?, Object?>? zoneValues;
        final zv = namedArgs['zoneValues'];
        if (zv is Map) zoneValues = zv;
        ZoneSpecification? zoneSpec;
        final zs = namedArgs['zoneSpecification'];
        if (zs is ZoneSpecification) zoneSpec = zs;
        return runZoned<Object?>(
          () {
            if (body is Callable) {
              return body.call(visitor, const [], const {});
            }
            if (body is Function) return body();
            throw RuntimeD4rtException('runZoned body must be a function.');
          },
          zoneValues: zoneValues,
          zoneSpecification: zoneSpec,
        );
      }, arity: 1, name: 'runZoned'),
    );
    environment.define(
      'runZonedGuarded',
      NativeFunction((visitor, positionalArgs, namedArgs, _) {
        if (positionalArgs.length < 2) {
          throw RuntimeD4rtException(
            'runZonedGuarded expects (body, onError) functions.',
          );
        }
        final body = positionalArgs[0];
        final onError = positionalArgs[1];
        Map<Object?, Object?>? zoneValues;
        final zv = namedArgs['zoneValues'];
        if (zv is Map) zoneValues = zv;
        ZoneSpecification? zoneSpec;
        final zs = namedArgs['zoneSpecification'];
        if (zs is ZoneSpecification) zoneSpec = zs;
        return runZonedGuarded<Object?>(
          () {
            if (body is Callable) {
              return body.call(visitor, const [], const {});
            }
            if (body is Function) return body();
            throw RuntimeD4rtException(
              'runZonedGuarded body must be a function.',
            );
          },
          (Object error, StackTrace stack) {
            if (onError is Callable) {
              onError.call(visitor, [error, stack], const {});
            } else if (onError is Function) {
              onError(error, stack);
            }
          },
          zoneValues: zoneValues,
          zoneSpecification: zoneSpec,
        );
      }, arity: 2, name: 'runZonedGuarded'),
    );
  }

  static BridgedClass get definition => BridgedClass(
    nativeType: Zone,
    name: 'Zone',
    isAssignable: (v) => v is Zone,
    staticGetters: {
      'current': (visitor) => Zone.current,
      'root': (visitor) => Zone.root,
    },
    methods: {
      'handleUncaughtError': (visitor, target, positionalArgs, namedArgs, _) {
        if (positionalArgs.length != 2) {
          throw RuntimeD4rtException(
            'Zone.handleUncaughtError expects (Object error, StackTrace stackTrace).',
          );
        }
        (target as Zone).handleUncaughtError(
          positionalArgs[0]!,
          positionalArgs[1] as StackTrace,
        );
        return null;
      },
      'run': (visitor, target, positionalArgs, namedArgs, _) {
        if (positionalArgs.length != 1) {
          throw RuntimeD4rtException(
            'Zone.run expects one function argument.',
          );
        }
        final fn = positionalArgs[0];
        if (fn is Callable) {
          return (target as Zone).run(() => fn.call(visitor, []));
        }
        if (fn is Function) return (target as Zone).run(() => fn());
        throw RuntimeD4rtException(
          'Argument to Zone.run must be a function.',
        );
      },
      'runUnary': (visitor, target, positionalArgs, namedArgs, _) {
        if (positionalArgs.length != 2) {
          throw RuntimeD4rtException(
            'Zone.runUnary expects (function, argument).',
          );
        }
        final fn = positionalArgs[0];
        final arg = positionalArgs[1];
        if (fn is Callable) {
          return (target as Zone).runUnary((a) => fn.call(visitor, [a]), arg);
        }
        if (fn is Function) {
          return (target as Zone).runUnary((a) => fn(a), arg);
        }
        throw RuntimeD4rtException(
          'Argument to Zone.runUnary must be a function.',
        );
      },
      'runBinary': (visitor, target, positionalArgs, namedArgs, _) {
        if (positionalArgs.length != 3) {
          throw RuntimeD4rtException(
            'Zone.runBinary expects (function, arg1, arg2).',
          );
        }
        final fn = positionalArgs[0];
        if (fn is Callable) {
          return (target as Zone).runBinary(
            (a, b) => fn.call(visitor, [a, b]),
            positionalArgs[1],
            positionalArgs[2],
          );
        }
        if (fn is Function) {
          return (target as Zone).runBinary(
            (a, b) => fn(a, b),
            positionalArgs[1],
            positionalArgs[2],
          );
        }
        throw RuntimeD4rtException(
          'Argument to Zone.runBinary must be a function.',
        );
      },
      'fork': (visitor, target, positionalArgs, namedArgs, _) {
        // Named zone-specification parameters mirror the SDK; values pass
        // through to the host zone untouched.
        ZoneSpecification? specification;
        final spec = namedArgs['specification'];
        if (spec is ZoneSpecification) specification = spec;
        Map<dynamic, dynamic>? zoneValues;
        final values = namedArgs['zoneValues'];
        if (values is Map) zoneValues = values;
        return (target as Zone).fork(
          specification: specification,
          zoneValues: zoneValues,
        );
      },
      '[]': (visitor, target, positionalArgs, namedArgs, _) {
        if (positionalArgs.length != 1) {
          throw RuntimeD4rtException('Zone.[] expects one key argument.');
        }
        return (target as Zone)[positionalArgs[0]];
      },
      'inSameErrorZone': (visitor, target, positionalArgs, namedArgs, _) {
        if (positionalArgs.length != 1 || positionalArgs[0] is! Zone) {
          throw RuntimeD4rtException(
            'Zone.inSameErrorZone expects one Zone argument.',
          );
        }
        return (target as Zone).inSameErrorZone(positionalArgs[0] as Zone);
      },
      'scheduleMicrotask': (visitor, target, positionalArgs, namedArgs, _) {
        if (positionalArgs.length != 1) {
          throw RuntimeD4rtException(
            'Zone.scheduleMicrotask expects one function argument.',
          );
        }
        final fn = positionalArgs[0];
        if (fn is Callable) {
          (target as Zone).scheduleMicrotask(
            () => fn.call(visitor, const [], const {}),
          );
          return null;
        }
        if (fn is Function) {
          (target as Zone).scheduleMicrotask(() => fn());
          return null;
        }
        throw RuntimeD4rtException(
          'Argument to Zone.scheduleMicrotask must be a function.',
        );
      },
      'createTimer': (visitor, target, positionalArgs, namedArgs, _) {
        if (positionalArgs.length != 2 || positionalArgs[0] is! Duration) {
          throw RuntimeD4rtException(
            'Zone.createTimer expects (Duration, Function).',
          );
        }
        final duration = positionalArgs[0] as Duration;
        final fn = positionalArgs[1];
        if (fn is Callable) {
          return (target as Zone).createTimer(
            duration,
            () => fn.call(visitor, const [], const {}),
          );
        }
        if (fn is Function) {
          return (target as Zone).createTimer(duration, () => fn());
        }
        throw RuntimeD4rtException(
          'Second argument to Zone.createTimer must be a function.',
        );
      },
      'createPeriodicTimer': (visitor, target, positionalArgs, namedArgs, _) {
        if (positionalArgs.length != 2 || positionalArgs[0] is! Duration) {
          throw RuntimeD4rtException(
            'Zone.createPeriodicTimer expects (Duration, Function).',
          );
        }
        final duration = positionalArgs[0] as Duration;
        final fn = positionalArgs[1];
        if (fn is Callable) {
          return (target as Zone).createPeriodicTimer(
            duration,
            (t) => fn.call(visitor, [t], const {}),
          );
        }
        if (fn is Function) {
          return (target as Zone).createPeriodicTimer(duration, (t) => fn(t));
        }
        throw RuntimeD4rtException(
          'Second argument to Zone.createPeriodicTimer must be a function.',
        );
      },
      'runGuarded': (visitor, target, positionalArgs, namedArgs, _) {
        if (positionalArgs.length != 1) {
          throw RuntimeD4rtException(
            'Zone.runGuarded expects one function argument.',
          );
        }
        final fn = positionalArgs[0];
        if (fn is Callable) {
          (target as Zone).runGuarded(
            () => fn.call(visitor, const [], const {}),
          );
          return null;
        }
        if (fn is Function) {
          (target as Zone).runGuarded(() => fn());
          return null;
        }
        throw RuntimeD4rtException(
          'Argument to Zone.runGuarded must be a function.',
        );
      },
      'runUnaryGuarded': (visitor, target, positionalArgs, namedArgs, _) {
        if (positionalArgs.length != 2) {
          throw RuntimeD4rtException(
            'Zone.runUnaryGuarded expects (function, arg).',
          );
        }
        final fn = positionalArgs[0];
        final arg = positionalArgs[1];
        if (fn is Callable) {
          (target as Zone).runUnaryGuarded(
            (a) => fn.call(visitor, [a], const {}),
            arg,
          );
          return null;
        }
        if (fn is Function) {
          (target as Zone).runUnaryGuarded((a) => fn(a), arg);
          return null;
        }
        throw RuntimeD4rtException(
          'Argument to Zone.runUnaryGuarded must be a function.',
        );
      },
      'bindCallback': (visitor, target, positionalArgs, namedArgs, _) {
        final fn = positionalArgs[0];
        final zone = target as Zone;
        return zone.bindCallback(() {
          if (fn is Callable) return fn.call(visitor, const [], const {});
          if (fn is Function) return fn();
          throw RuntimeD4rtException('Zone.bindCallback expects a function.');
        });
      },
      'bindUnaryCallback': (visitor, target, positionalArgs, namedArgs, _) {
        final fn = positionalArgs[0];
        final zone = target as Zone;
        return zone.bindUnaryCallback((arg) {
          if (fn is Callable) return fn.call(visitor, [arg], const {});
          if (fn is Function) return fn(arg);
          throw RuntimeD4rtException(
            'Zone.bindUnaryCallback expects a function.',
          );
        });
      },
      'bindCallbackGuarded': (visitor, target, positionalArgs, namedArgs, _) {
        final fn = positionalArgs[0];
        final zone = target as Zone;
        return zone.bindCallbackGuarded(() {
          if (fn is Callable) fn.call(visitor, const [], const {});
          if (fn is Function) fn();
        });
      },
    },
    getters: {
      'parent': (visitor, target) => (target as Zone).parent,
      'hashCode': (visitor, target) => (target as Zone).hashCode,
      'runtimeType': (visitor, target) => (target as Zone).runtimeType,
    },
  );
}
