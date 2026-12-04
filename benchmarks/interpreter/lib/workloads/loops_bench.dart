/// Loops & list-iteration benchmarks sourced from:
/// - `dart-lang/sdk/benchmarks/{ForLoop,ForInLoop,ForEachLoop}`
/// - `hanabi1224/Programming-Language-Benchmarks/bench/algorithm/fannkuch-redux/2.dart`
/// - Classic Sieve of Eratosthenes (`nsieve`)
library;

import '../harness.dart';

/// Shared fixture from `dart-lang/sdk/benchmarks/ForLoop/dart/ForLoop.dart`.
abstract class _SdkIterationBench extends BenchCase {
  late List<int> list;
  int r = 0;

  _SdkIterationBench({
    required super.name,
    required super.source,
    required super.description,
  }) : super(category: BenchCategory.loopsAndLists);

  @override
  void setup() {
    list = List<int>.generate(1000, (i) => i);
    r = 0;
  }

  @pragma('vm:never-inline')
  void fn(int i) {
    r = (r + 123 * i) & 0x3fffffff;
  }
}

/// Index-based `for` loop (`dart-lang/sdk/benchmarks/ForLoop/dart/ForLoop.dart`).
class ForLoopBench extends _SdkIterationBench {
  ForLoopBench()
    : super(
        name: 'for_loop',
        source: 'dart-lang/sdk/benchmarks/ForLoop',
        description: 'Indexed for-loop over 1,000 ints calling method fn(item)',
      );

  @override
  int run() {
    r = 0;
    for (var i = 0; i < list.length; i++) {
      fn(list[i]);
    }
    return r;
  }
}

/// Pure inline indexed `for` loop (no method call inside body) — isolates raw
/// loop + list indexing speed (and AstFastCompiler loop JIT efficiency).
class ForLoopInlineBench extends BenchCase {
  late List<int> list;

  ForLoopInlineBench()
    : super(
        name: 'for_loop_inline',
        category: BenchCategory.loopsAndLists,
        source: 'dart-lang/sdk/benchmarks/ForLoop (inline variant)',
        description:
            'Tight indexed for-loop summing 10,000 ints without call overhead',
      );

  @override
  void setup() {
    list = List<int>.generate(10000, (i) => (i * 31 + 7) & 0xffff);
  }

  @override
  int run() {
    var acc = 0;
    final n = list.length;
    for (var i = 0; i < n; i++) {
      acc = (acc + list[i] * 3) & 0x3fffffff;
    }
    return acc;
  }
}

/// `for-in` loop (`dart-lang/sdk/benchmarks/ForInLoop/dart/ForInLoop.dart`).
class ForInLoopBench extends _SdkIterationBench {
  ForInLoopBench()
    : super(
        name: 'for_in_loop',
        source: 'dart-lang/sdk/benchmarks/ForInLoop',
        description: 'for-in loop over 1,000 ints calling method fn(item)',
      );

  @override
  int run() {
    r = 0;
    for (var item in list) {
      fn(item);
    }
    return r;
  }
}

/// `.forEach()` loop (`dart-lang/sdk/benchmarks/ForEachLoop/dart/ForEachLoop.dart`).
class ForEachLoopBench extends _SdkIterationBench {
  ForEachLoopBench()
    : super(
        name: 'for_each_loop',
        source: 'dart-lang/sdk/benchmarks/ForEachLoop',
        description:
            'List.forEach(fn) callback dispatch over 1,000 ints (host->guest)',
      );

  @override
  int run() {
    r = 0;
    list.forEach(fn);
    return r;
  }
}

/// Classic Sieve of Eratosthenes (`nsieve` / Benchmarks Game).
/// Tight nested `for` loops + `List<bool>` indexed reads/writes.
class SieveBench extends BenchCase {
  final int limit;

  SieveBench({this.limit = 50000})
    : super(
        name: 'sieve_50k',
        category: BenchCategory.loopsAndLists,
        source: 'Benchmarks Game / nsieve (Sieve of Eratosthenes)',
        description: 'Sieve of Eratosthenes up to 50,000 (tight nested loops)',
      );

  @override
  int run() {
    final isPrime = List<bool>.filled(limit + 1, true);
    isPrime[0] = false;
    isPrime[1] = false;
    for (var p = 2; p * p <= limit; p++) {
      if (isPrime[p]) {
        for (var m = p * p; m <= limit; m += p) {
          isPrime[m] = false;
        }
      }
    }
    var count = 0;
    for (var i = 2; i <= limit; i++) {
      if (isPrime[i]) count++;
    }
    return count;
  }
}

/// Computer Language Benchmarks Game `fannkuch-redux` (`n = 7`: 5,040 perms).
///
/// Sourced directly from:
/// `hanabi1224/Programming-Language-Benchmarks/bench/algorithm/fannkuch-redux/2.dart`
/// (contributed by Jos Hirth; transliterated from Mike Pall's Lua program).
class FannkuchReduxBench extends BenchCase {
  final int n;

  FannkuchReduxBench({this.n = 7})
    : super(
        name: 'fannkuch_redux_7',
        category: BenchCategory.loopsAndLists,
        source:
            'hanabi1224/Programming-Language-Benchmarks/bench/algorithm/fannkuch-redux/2.dart',
        description:
            'Benchmarks Game fannkuch-redux(7): 5,040 permutations, nested do/while & list swaps',
      );

  List<int> _fannkuch(int n) {
    final p = List<int>.filled(n, 0);
    final q = List<int>.filled(n, 0);
    final s = List<int>.filled(n, 0);
    var sign = 1;
    var maxflips = 0;
    var sum = 0;
    final m = n - 1;
    for (var i = 0; i < n; i++) {
      p[i] = i;
      q[i] = i;
      s[i] = i;
    }
    do {
      var q0 = p[0];
      if (q0 != 0) {
        for (var i = 1; i < n; i++) {
          q[i] = p[i];
        }
        var flips = 1;
        do {
          final qq = q[q0];
          if (qq == 0) {
            sum += sign * flips;
            if (flips > maxflips) maxflips = flips;
            break;
          }
          q[q0] = q0;
          if (q0 >= 3) {
            var i = 1;
            var j = q0 - 1;
            int t;
            do {
              t = q[i];
              q[i] = q[j];
              q[j] = t;
              i++;
              j--;
            } while (i < j);
          }
          q0 = qq;
          flips++;
        } while (true);
      }
      if (sign == 1) {
        final t = p[1];
        p[1] = p[0];
        p[0] = t;
        sign = -1;
      } else {
        var t = p[1];
        p[1] = p[2];
        p[2] = t;
        sign = 1;
        for (var i = 2; i < n; i++) {
          final sx = s[i];
          if (sx != 0) {
            s[i] = sx - 1;
            break;
          }
          if (i == m) return <int>[sum, maxflips];
          s[i] = i;
          t = p[0];
          for (var j = 0; j <= i; j++) {
            p[j] = p[j + 1];
          }
          p[i + 1] = t;
        }
      }
    } while (true);
  }

  @override
  int run() {
    final res = _fannkuch(n);
    return res[0] * 100 + res[1];
  }
}
