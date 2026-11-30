/// Frequent small function-call benchmarks sourced from:
/// - Classic recursive Fibonacci (`hetu-script/benchmark/fib.hts`,
///   `dart-lang/sdk/benchmarks/IsolateFibonacci`)
/// - `dart-lang/sdk/benchmarks/Calls/dart/Calls.dart` (sync call suite)
/// - `hanabi1224/Programming-Language-Benchmarks/bench/algorithm/binarytrees/1.dart`
library;

import '../harness.dart';

// ---------------------------------------------------------------------------
// 1. Recursive Fibonacci
// ---------------------------------------------------------------------------

@pragma('vm:never-inline')
int _fib(int n) {
  if (n <= 1) return n;
  return _fib(n - 1) + _fib(n - 2);
}

/// Classic recursive Fibonacci (`fib(20)` = 6,765; 21,891 recursive calls).
///
/// Sourced from `hetu-script/benchmark/fib.hts` &
/// `dart-lang/sdk/benchmarks/IsolateFibonacci`.
class FibonacciBench extends BenchCase {
  final int n;

  FibonacciBench({this.n = 20})
    : super(
        name: 'fibonacci_20',
        category: BenchCategory.smallCalls,
        source:
            'hetu-script/benchmark/fib.hts & dart-lang/sdk/benchmarks/IsolateFibonacci',
        description:
            'Recursive fib(20): 21,891 small function calls (pure call-frame overhead)',
      );

  @override
  int run() => _fib(n);
}

// ---------------------------------------------------------------------------
// 2. Dart SDK `Calls` sync micro-benchmarks
//    (`dart-lang/sdk/benchmarks/Calls/dart/Calls.dart`)
// ---------------------------------------------------------------------------

const int _callsSyncLimit = 5000;
const int _callsSyncExpectedSum = _callsSyncLimit * (_callsSyncLimit - 1) ~/ 2;

@pragma('vm:never-inline')
int _returnSync(int i) => i;

class _CallTarget {
  @pragma('vm:never-inline')
  int returnSync(int i) => i;
}

class _CallTarget2 extends _CallTarget {
  @override
  @pragma('vm:never-inline')
  int returnSync(int i) => i;
}

class _CallTarget3 extends _CallTarget {
  @override
  @pragma('vm:never-inline')
  int returnSync(int i) => i;
}

@pragma('vm:never-inline')
int _performSyncCalls() {
  var sum = 0;
  for (var i = 0; i < _callsSyncLimit; ++i) {
    sum += _returnSync(i);
  }
  if (sum != _callsSyncExpectedSum) throw StateError('BUG');
  return sum;
}

@pragma('vm:never-inline')
int _performSyncCallsClosureTarget(int Function(int) fun) {
  var sum = 0;
  for (var i = 0; i < _callsSyncLimit; ++i) {
    sum += fun(i);
  }
  if (sum != _callsSyncExpectedSum) throw StateError('BUG');
  return sum;
}

@pragma('vm:never-inline')
int _performSyncCallsInstanceTargetPolymorphic(_CallTarget target) {
  var sum = 0;
  for (var i = 0; i < _callsSyncLimit; ++i) {
    sum += target.returnSync(i);
  }
  if (sum != _callsSyncExpectedSum) throw StateError('BUG');
  return sum;
}

/// Direct top-level sync function calls (`Calls.SyncCall`).
class CallsSyncDirectBench extends BenchCase {
  CallsSyncDirectBench()
    : super(
        name: 'calls_sync_direct',
        category: BenchCategory.smallCalls,
        source: 'dart-lang/sdk/benchmarks/Calls/dart/Calls.dart (SyncCall)',
        description: '5,000 direct top-level function calls in a tight loop',
      );

  @override
  int run() => _performSyncCalls();
}

/// Closure/tear-off target sync calls (`Calls.SyncCallClosureTarget`).
class CallsSyncClosureBench extends BenchCase {
  CallsSyncClosureBench()
    : super(
        name: 'calls_sync_closure',
        category: BenchCategory.smallCalls,
        source:
            'dart-lang/sdk/benchmarks/Calls/dart/Calls.dart (SyncCallClosureTarget)',
        description: '5,000 indirect closure/tear-off calls in a tight loop',
      );

  @override
  int run() => _performSyncCallsClosureTarget(_returnSync);
}

/// Polymorphic instance method calls (`Calls.SyncCallInstanceTargetPolymorphic`).
class CallsSyncPolymorphicBench extends BenchCase {
  final _target1 = _CallTarget();
  final _target2 = _CallTarget2();
  final _target3 = _CallTarget3();

  CallsSyncPolymorphicBench()
    : super(
        name: 'calls_sync_polymorphic',
        category: BenchCategory.smallCalls,
        source:
            'dart-lang/sdk/benchmarks/Calls/dart/Calls.dart (SyncCallInstanceTargetPolymorphic)',
        description:
            '5,000 polymorphic instance method dispatches across 3 subclasses',
      );

  @override
  void setup() {
    // Prime polymorphic call site with all 3 targets (mirrors upstream Calls.dart).
    _performSyncCallsInstanceTargetPolymorphic(_target1);
    _performSyncCallsInstanceTargetPolymorphic(_target2);
    _performSyncCallsInstanceTargetPolymorphic(_target3);
  }

  @override
  int run() => _performSyncCallsInstanceTargetPolymorphic(_target1);
}

// ---------------------------------------------------------------------------
// 3. BinaryTrees (`hanabi1224/Programming-Language-Benchmarks/bench/algorithm/binarytrees/1.dart`)
// ---------------------------------------------------------------------------

class _TreeNode {
  final _TreeNode? left;
  final _TreeNode? right;

  _TreeNode(this.left, this.right);

  static _TreeNode create(int depth) => depth > 0
      ? _TreeNode(create(depth - 1), create(depth - 1))
      : _TreeNode(null, null);

  int check() {
    var r = 1;
    final l = left;
    if (l != null) r += l.check();
    final rt = right;
    if (rt != null) r += rt.check();
    return r;
  }
}

/// Computer Language Benchmarks Game `binarytrees` (`maxDepth = 8`).
///
/// Sourced from:
/// `hanabi1224/Programming-Language-Benchmarks/bench/algorithm/binarytrees/1.dart`.
/// Exercises frequent small recursive constructor/static calls, instance
/// method recursion, and object field reads.
class BinaryTreesBench extends BenchCase {
  static const int _minDepth = 4;
  final int maxDepth;

  BinaryTreesBench({this.maxDepth = 8})
    : super(
        name: 'binary_trees_8',
        category: BenchCategory.smallCalls,
        source:
            'hanabi1224/Programming-Language-Benchmarks/bench/algorithm/binarytrees/1.dart',
        description:
            'BinaryTrees (depth 8): recursive object allocation + tree check() calls',
      );

  @override
  int run() {
    var checksum = 0;
    final stretchDepth = maxDepth + 1;
    final stretchTree = _TreeNode.create(stretchDepth);
    checksum = (checksum + stretchTree.check()) & 0x3fffffff;

    final longLivedTree = _TreeNode.create(maxDepth);

    for (var depth = _minDepth; depth <= maxDepth; depth += 2) {
      final iterations = 1 << (maxDepth - depth + _minDepth);
      var sum = 0;
      for (var i = 0; i < iterations; i++) {
        final tree = _TreeNode.create(depth);
        sum += tree.check();
      }
      checksum = (checksum + sum) & 0x3fffffff;
    }
    checksum = (checksum + longLivedTree.check()) & 0x3fffffff;
    return checksum;
  }
}
