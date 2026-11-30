/// JSON processing benchmarks sourced from:
/// - `dart-lang/sdk/benchmarks/EventLoopLatencyJson/dart/json_benchmark.dart`
///   (deterministic nested Map/List JSON tree generator + `jsonDecode`/`jsonEncode`)
/// - `hanabi1224/Programming-Language-Benchmarks/bench/algorithm/json-serde/1.dart`
/// - Realistic Flutter/DartNative API payload decode -> model deserialization ->
///   filter/group/aggregate -> encode pipeline
///
/// Crucially separates:
/// 1. Pure native `jsonDecode` / `jsonEncode` (`dart:convert` bridge boundary)
/// 2. Interpreted Dart traversal + model mapping over decoded JSON objects
library;

import 'dart:convert';
import 'dart:math';

import '../harness.dart';

/// Deterministic tree generator adapted from:
/// `dart-lang/sdk/benchmarks/EventLoopLatencyJson/dart/json_benchmark.dart`.
///
/// Depth 4 with seed 42 produces a ~90 KB deeply nested Map/List JSON string.
String _buildSdkJsonTree(int depth) {
  final rnd = Random(42);
  Object? buildTree(int d) {
    final coin = rnd.nextInt(1000);
    if (d == 0) {
      if (coin % 2 == 0) return coin;
      return 'foo-$coin';
    }
    if (coin % 2 == 0) {
      final map = <String, Object?>{};
      final length = rnd.nextInt(12) + 2;
      for (var i = 0; i < length; ++i) {
        map['bar-$i'] = buildTree(d - 1);
      }
      return map;
    } else {
      final list = <Object?>[];
      final length = rnd.nextInt(12) + 2;
      for (var i = 0; i < length; ++i) {
        list.add(buildTree(d - 1));
      }
      return list;
    }
  }

  return jsonEncode(<String, Object?>{'data': buildTree(depth)});
}

/// Pure native `jsonDecode` on ~90 KB nested tree from `EventLoopLatencyJson`.
class JsonDecodeNativeBench extends BenchCase {
  late String _payload;

  JsonDecodeNativeBench()
    : super(
        name: 'json_decode_native',
        category: BenchCategory.json,
        source:
            'dart-lang/sdk/benchmarks/EventLoopLatencyJson/dart/json_benchmark.dart',
        description:
            'Pure jsonDecode() on ~90 KB nested JSON tree (tests native dart:convert bridge)',
      );

  @override
  void setup() {
    _payload = _buildSdkJsonTree(4);
  }

  @override
  int run() {
    final decoded = jsonDecode(_payload) as Map<String, dynamic>;
    final data = decoded['data'];
    if (data is Map) return data.length;
    if (data is List) return data.length;
    return 1;
  }
}

/// Pure native `jsonEncode` on the decoded ~90 KB tree.
class JsonEncodeNativeBench extends BenchCase {
  late Object _decoded;

  JsonEncodeNativeBench()
    : super(
        name: 'json_encode_native',
        category: BenchCategory.json,
        source:
            'dart-lang/sdk/benchmarks/EventLoopLatencyJson/dart/json_benchmark.dart',
        description:
            'Pure jsonEncode() on ~90 KB nested object graph (tests native dart:convert bridge)',
      );

  @override
  void setup() {
    _decoded = jsonDecode(_buildSdkJsonTree(4)) as Object;
  }

  @override
  int run() {
    final out = jsonEncode(_decoded);
    return out.length;
  }
}

/// Full `jsonDecode` + `jsonEncode` roundtrip (`EventLoopLatencyJson` / `json-serde`).
class JsonRoundTripBench extends BenchCase {
  late String _payload;

  JsonRoundTripBench()
    : super(
        name: 'json_roundtrip',
        category: BenchCategory.json,
        source:
            'dart-lang/sdk/benchmarks/EventLoopLatencyJson + Programming-Language-Benchmarks/json-serde',
        description:
            'jsonDecode + jsonEncode round-trip on ~90 KB nested JSON payload',
      );

  @override
  void setup() {
    _payload = _buildSdkJsonTree(4);
  }

  @override
  int run() {
    final decoded = jsonDecode(_payload);
    final out = jsonEncode(decoded);
    if (out.codeUnitAt(0) != _payload.codeUnitAt(0)) {
      throw StateError('json conversion error');
    }
    return out.length;
  }
}

/// Realistic API response model parsed in interpreted Dart.
class _OrderItem {
  final int id;
  final String category;
  final double price;
  final int quantity;
  final bool active;

  _OrderItem({
    required this.id,
    required this.category,
    required this.price,
    required this.quantity,
    required this.active,
  });

  factory _OrderItem.fromJson(Map<String, dynamic> map) {
    return _OrderItem(
      id: map['id'] as int,
      category: map['category'] as String,
      price: (map['price'] as num).toDouble(),
      quantity: map['qty'] as int,
      active: map['active'] as bool,
    );
  }

  double get subtotal => price * quantity;
}

/// Real-world mobile JSON workload:
/// 1. Native `jsonDecode` of 500 structured API order objects (~65 KB)
/// 2. Interpreted Dart `fromJson` model deserialization
/// 3. Filter active items + group/aggregate totals by category in a `Map`
/// 4. Re-encode summary map via native `jsonEncode`
class JsonParseTransformBench extends BenchCase {
  late String _apiPayload;

  JsonParseTransformBench()
    : super(
        name: 'json_parse_transform',
        category: BenchCategory.json,
        source: 'Realistic API JSON decode -> Model.fromJson -> aggregate -> encode',
        description:
            'jsonDecode 500 records + interpreted fromJson/filter/group/sum + jsonEncode',
      );

  @override
  void setup() {
    final rnd = Random(2026);
    const categories = <String>[
      'books',
      'electronics',
      'home',
      'sports',
      'music',
      'toys',
    ];
    final items = <Map<String, Object?>>[];
    for (var i = 0; i < 500; i++) {
      items.add(<String, Object?>{
        'id': i + 1,
        'title': 'Product Item #$i',
        'category': categories[i % categories.length],
        'price': (rnd.nextInt(9900) + 100) / 100.0,
        'qty': rnd.nextInt(5) + 1,
        'active': (i % 5) != 0,
        'tags': <String>['t${i % 7}', 'g${i % 3}'],
      });
    }
    _apiPayload = jsonEncode(<String, Object?>{
      'status': 'ok',
      'count': items.length,
      'items': items,
    });
  }

  @override
  int run() {
    final root = jsonDecode(_apiPayload) as Map<String, dynamic>;
    final rawItems = root['items'] as List<dynamic>;

    final totalsByCategory = <String, double>{};
    var activeCount = 0;
    for (var i = 0; i < rawItems.length; i++) {
      final item = _OrderItem.fromJson(rawItems[i] as Map<String, dynamic>);
      if (!item.active) continue;
      activeCount++;
      final prev = totalsByCategory[item.category] ?? 0.0;
      totalsByCategory[item.category] = prev + item.subtotal;
    }

    final summary = <String, Object?>{
      'activeCount': activeCount,
      'categories': totalsByCategory.length,
      'totals': totalsByCategory,
    };
    final encoded = jsonEncode(summary);
    return activeCount * 10000 + encoded.length;
  }
}
