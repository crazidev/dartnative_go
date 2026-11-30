/// Sorting & list-operation benchmarks sourced from:
/// - `TheAlgorithms/Dart/sort/quick_Sort.dart` (allocating quicksort)
/// - Classic in-place Hoare quicksort (pure Dart loops + list swaps + recursion)
/// - Native `List.sort()` vs `List.sort(customComparator)` (host->guest boundary)
/// - `dart-lang/sdk/benchmarks/ListCopy` & Dart collection-for / pipeline ops
library;

import 'dart:math';

import '../harness.dart';

List<int> _makeDeterministicInts(int count, int seed) {
  final rnd = Random(seed);
  return List<int>.generate(count, (_) => rnd.nextInt(1000000));
}

int _verifySortedChecksum(List<int> data) {
  var hash = 0;
  for (var i = 0; i < data.length; i++) {
    if (i > 0 && data[i] < data[i - 1]) {
      throw StateError('List not sorted at index $i');
    }
    hash = ((hash * 31) + data[i]) & 0x3fffffff;
  }
  return hash;
}

/// In-place Hoare Quicksort in pure Dart (2,000 deterministic ints).
/// Exercises tight `while` loops, indexed list reads/writes, and recursion.
class QuickSortInPlaceBench extends BenchCase {
  late List<int> _template;

  QuickSortInPlaceBench()
    : super(
        name: 'quicksort_inplace_2k',
        category: BenchCategory.sorting,
        source: 'Classic Hoare in-place Quicksort (Dart)',
        description:
            'In-place Hoare quicksort on 2,000 ints (while loops, swaps, recursion)',
      );

  @override
  void setup() {
    _template = _makeDeterministicInts(2000, 42);
  }

  void _qsort(List<int> a, int lo, int hi) {
    if (lo >= hi) return;
    final pivot = a[(lo + hi) >> 1];
    var i = lo;
    var j = hi;
    while (i <= j) {
      while (a[i] < pivot) {
        i++;
      }
      while (a[j] > pivot) {
        j--;
      }
      if (i <= j) {
        final tmp = a[i];
        a[i] = a[j];
        a[j] = tmp;
        i++;
        j--;
      }
    }
    if (lo < j) _qsort(a, lo, j);
    if (i < hi) _qsort(a, i, hi);
  }

  @override
  int run() {
    final copy = List<int>.of(_template);
    _qsort(copy, 0, copy.length - 1);
    return _verifySortedChecksum(copy);
  }
}

/// Allocating Quicksort directly adapted from:
/// `TheAlgorithms/Dart/sort/quick_Sort.dart`.
/// Stresses list allocation, `add`, `for-in`, list concatenation `+`, recursion.
class QuickSortAllocBench extends BenchCase {
  late List<int> _template;

  QuickSortAllocBench()
    : super(
        name: 'quicksort_alloc_1k',
        category: BenchCategory.sorting,
        source: 'TheAlgorithms/Dart/sort/quick_Sort.dart',
        description:
            'Allocating quicksort on 1,000 ints (list alloc, add, concat, recursion)',
      );

  @override
  void setup() {
    _template = _makeDeterministicInts(1000, 1337);
  }

  List<int> _quickSort(List<int> a) {
    if (a.length < 2) {
      return a;
    }
    final pivot = a[0];
    final less = <int>[];
    final greater = <int>[];
    for (var idx = 1; idx < a.length; idx++) {
      final v = a[idx];
      if (v <= pivot) {
        less.add(v);
      } else {
        greater.add(v);
      }
    }
    final out = <int>[];
    out.addAll(_quickSort(less));
    out.add(pivot);
    out.addAll(_quickSort(greater));
    return out;
  }

  @override
  int run() {
    final sorted = _quickSort(_template);
    return _verifySortedChecksum(sorted);
  }
}

/// Native `List.sort()` (no custom comparator) on 5,000 ints.
/// Baseline showing pure bridged native sort throughput.
class ListSortNativeBench extends BenchCase {
  late List<int> _template;

  ListSortNativeBench()
    : super(
        name: 'list_sort_native_5k',
        category: BenchCategory.sorting,
        source: 'dart:core List.sort() (default native comparator)',
        description:
            'Built-in List.sort() on 5,000 ints (pure native bridge execution)',
      );

  @override
  void setup() {
    _template = _makeDeterministicInts(5000, 99);
  }

  @override
  int run() {
    final copy = List<int>.of(_template);
    copy.sort();
    return _verifySortedChecksum(copy);
  }
}

/// Native `List.sort((a, b) => b.compareTo(a))` on 2,000 ints.
/// Stresses the host->guest callback boundary (~22,000 interpreted comparator
/// invocations per run).
class ListSortCustomBench extends BenchCase {
  late List<int> _template;

  ListSortCustomBench()
    : super(
        name: 'list_sort_custom_2k',
        category: BenchCategory.sorting,
        source: 'dart:core List.sort(comparator) (host->guest callback)',
        description:
            'List.sort with Dart closure comparator on 2,000 ints (~22k callbacks)',
      );

  @override
  void setup() {
    _template = _makeDeterministicInts(2000, 42);
  }

  @override
  int run() {
    final copy = List<int>.of(_template);
    copy.sort((a, b) => a - b);
    return _verifySortedChecksum(copy);
  }
}

/// List copy + transform pipeline inspired by `dart-lang/sdk/benchmarks/ListCopy`
/// and idiomatic Dart collection pipelines (`List.generate`, `List.of`,
/// `where`, `map`, `fold`).
class ListOpsPipelineBench extends BenchCase {
  late List<int> _base;

  ListOpsPipelineBench()
    : super(
        name: 'list_ops_pipeline_2k',
        category: BenchCategory.loopsAndLists,
        source: 'dart-lang/sdk/benchmarks/ListCopy + Iterable pipeline',
        description:
            'List.of + where + map + toList + fold over 2,000 ints (closure callbacks)',
      );

  @override
  void setup() {
    _base = _makeDeterministicInts(2000, 77);
  }

  @override
  int run() {
    final copy = List<int>.of(_base);
    final filtered = copy
        .where((x) => (x & 1) == 0)
        .map((x) => (x * 3 + 1) & 0xffff)
        .toList();
    return filtered.fold<int>(0, (acc, x) => (acc + x) & 0x3fffffff);
  }
}

/// Collection-`for` list building (`[for (final x in list) ...]`), which
/// directly exercises `AstFastCompiler.tryRunSingleForList` / `SForElement`.
class ListCollectionForBench extends BenchCase {
  late List<int> _base;

  ListCollectionForBench()
    : super(
        name: 'list_collection_for_2k',
        category: BenchCategory.loopsAndLists,
        source: 'Dart collection-for list literal benchmark',
        description:
            'Collection-for `[for (final x in list) ...]` over 2,000 ints',
      );

  @override
  void setup() {
    _base = _makeDeterministicInts(2000, 77);
  }

  @override
  int run() {
    final transformed = <int>[for (final x in _base) (x * 3 + 1) & 0xffff];
    var sum = 0;
    for (var i = 0; i < transformed.length; i++) {
      sum = (sum + transformed[i]) & 0x3fffffff;
    }
    return sum;
  }
}
