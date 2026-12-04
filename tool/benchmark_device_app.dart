/// On-Simulator & Real-Device DartNative Go Interpreter Benchmark App.
///
/// Runs the exact same 22 benchmarks from `benchmarks/interpreter/lib/suite.dart` both:
///   1. Natively on the device/simulator (`JIT` in `--debug`, `AOT` in
///      `--profile` / `--release`), AND
///   2. Inside the DartNative Go AST interpreter (`tom_d4rt_ast`) using the
///      embedded `benchmarks.ast` bundle,
/// verifying 100% checksum parity and emitting structured `[BENCH_DEVICE]`
/// logs + a live native UI summary table.
///
/// Usage:
///   1. Refresh embedded bundle (whenever `benchmarks/interpreter/` changes):
///      `dart run tool/build_device_bench_bundle.dart`
///   2. Run on iOS Simulator (JIT vs Go-JIT):
///      `dn run -t tool/benchmark_device_app.dart -d <SIMULATOR_ID>`
///   3. Run on real iPhone / Android in performance mode (AOT vs Go-AOT):
///      `dn run -t tool/benchmark_device_app.dart -d <DEVICE_ID> --release`
///      (or `--profile` to keep stdout logs attached)
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_go/dartnative_plugin_registrant.dart';
import 'package:dartnative_go/src/runner/ast_bundle_codec.dart';
import 'package:tom_d4rt_ast/d4rt.dart';

// ignore_for_file: avoid_relative_lib_imports
import '../benchmarks/interpreter/lib/suite.dart';
import 'benchmarks_ast_bundle_data.g.dart';

const bool _kIsRelease = bool.fromEnvironment('dart.vm.product');
const bool _kIsProfile = bool.fromEnvironment('dart.vm.profile');

String get _buildMode =>
    _kIsRelease ? 'release_aot' : (_kIsProfile ? 'profile_aot' : 'debug_jit');

String get _nativeEngineLabel =>
    (_kIsRelease || _kIsProfile) ? 'AOT' : 'JIT';

String get _goEngineLabel =>
    (_kIsRelease || _kIsProfile) ? 'Go-AOT' : 'Go-JIT';

void main() {
  DartNativePluginRegistrant.registerAll();
  runApp(const _DeviceBenchmarkApp());
}

class _RowResult {
  final String name;
  final String category;
  final double nativeUs;
  final double goUs;
  final int nativeChecksum;
  final int goChecksum;

  const _RowResult({
    required this.name,
    required this.category,
    required this.nativeUs,
    required this.goUs,
    required this.nativeChecksum,
    required this.goChecksum,
  });

  double get ratio => nativeUs > 0 ? goUs / nativeUs : 0;
  bool get checksumOk => nativeChecksum == goChecksum;
}

class _DeviceBenchmarkApp extends StatefulWidget {
  const _DeviceBenchmarkApp();

  @override
  State<_DeviceBenchmarkApp> createState() => _DeviceBenchmarkAppState();
}

class _DeviceBenchmarkAppState extends State<_DeviceBenchmarkApp> {
  bool _running = false;
  String _status = 'Preparing benchmark suite...';
  double _decodeMs = 0;
  double _initMs = 0;
  double _nativeTotalMs = 0;
  double _goTotalMs = 0;
  double _overallGeomean = 0;
  Map<String, double> _categoryGeomean = const {};
  List<_RowResult> _rows = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    // Schedule right after first frame paints so the native UI is live.
    Timer(const Duration(milliseconds: 250), _runBenchmarks);
  }

  Future<void> _runBenchmarks() async {
    if (_running) return;
    setState(() {
      _running = true;
      _error = null;
      _rows = const [];
      _status = 'Running $_nativeEngineLabel native benchmarks (22 cases)...';
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));

    try {
      const warmupMs = 100;
      const minSampleMs = 25;
      const sampleCount = 5;

      // 1. Run Native (JIT in debug, AOT in profile/release).
      final nativeSw = Stopwatch()..start();
      final nativeResults = runBenchmarkSuite(
        warmupMs: warmupMs,
        minSampleMs: minSampleMs,
        sampleCount: sampleCount,
      );
      nativeSw.stop();
      final nativeTotalMs = nativeSw.elapsedMicroseconds / 1000.0;

      if (!mounted) return;
      setState(() {
        _nativeTotalMs = nativeTotalMs;
        _status =
            'Native done (${nativeTotalMs.toStringAsFixed(0)} ms). '
            'Decoding AST & running $_goEngineLabel...';
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // 2. Decode embedded AST bundle & run Go AST interpreter (tom_d4rt_ast).
      final rawBytes = loadEmbeddedBenchmarkAstBytes();
      final decodeSw = Stopwatch()..start();
      final bundle = decodeAstBundleBytes(rawBytes);
      decodeSw.stop();
      final decodeMs = decodeSw.elapsedMicroseconds / 1000.0;

      final initSw = Stopwatch()..start();
      final runner = D4rtRunner();
      initSw.stop();
      final initMs = initSw.elapsedMicroseconds / 1000.0;

      final goSw = Stopwatch()..start();
      final goJsonStr = runner.executeBundleAs<String>(
        bundle,
        name: 'runBenchmarksJson',
        positionalArgs: <Object?>['', warmupMs, minSampleMs, sampleCount],
      );
      goSw.stop();
      final goTotalMs = goSw.elapsedMicroseconds / 1000.0;

      final goDecoded = jsonDecode(goJsonStr) as Map<String, dynamic>;
      final goList = (goDecoded['results'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final goByName = <String, Map<String, dynamic>>{
        for (final m in goList) m['name'] as String: m,
      };

      final rows = <_RowResult>[];
      final byCat = <String, List<double>>{};
      final allRatios = <double>[];
      var mismatches = 0;

      for (final nr in nativeResults) {
        final gm = goByName[nr.name]!;
        final goUs = (gm['medianUs'] as num).toDouble();
        final goChecksum = (gm['checksum'] as num).toInt();
        final row = _RowResult(
          name: nr.name,
          category: nr.category,
          nativeUs: nr.medianUs,
          goUs: goUs,
          nativeChecksum: nr.checksum,
          goChecksum: goChecksum,
        );
        rows.add(row);
        if (!row.checksumOk) mismatches++;
        if (row.ratio > 0) {
          allRatios.add(row.ratio);
          byCat.putIfAbsent(row.category, () => <double>[]).add(row.ratio);
        }
      }

      double geomean(List<double> vals) {
        if (vals.isEmpty) return 0;
        var sum = 0.0;
        for (final v in vals) {
          sum += math.log(v);
        }
        return math.exp(sum / vals.length);
      }

      final catGm = <String, double>{
        for (final e in byCat.entries) e.key: geomean(e.value),
      };
      final overallGm = geomean(allRatios);

      // Emit structured logs so host CLI / simulator logs capture everything cleanly.
      final payload = <String, Object?>{
        'timestampUtc': DateTime.now().toUtc().toIso8601String(),
        'platform': Platform.operatingSystem,
        'osVersion': Platform.operatingSystemVersion,
        'processors': Platform.numberOfProcessors,
        'buildMode': _buildMode,
        'nativeEngine': _nativeEngineLabel,
        'goEngine': _goEngineLabel,
        'astBytes': kBenchAstByteLength,
        'astModules': kBenchAstModuleCount,
        'decodeMs': decodeMs,
        'initMs': initMs,
        'nativeTotalMs': nativeTotalMs,
        'goTotalMs': goTotalMs,
        'overallGeomean': overallGm,
        'categoryGeomean': catGm,
        'checksumMismatches': mismatches,
        'results': [
          for (final r in rows)
            {
              'name': r.name,
              'category': r.category,
              'nativeUs': r.nativeUs,
              'goUs': r.goUs,
              'ratio': r.ratio,
              'checksumOk': r.checksumOk,
              'checksum': r.nativeChecksum,
            },
        ],
      };

      print('[BENCH_DEVICE] ================================================');
      print(
        '[BENCH_DEVICE] Mode=$_buildMode (${Platform.operatingSystem}) | '
        '$_goEngineLabel / $_nativeEngineLabel Geomean: '
        '${overallGm.toStringAsFixed(1)}x | '
        'Decode: ${decodeMs.toStringAsFixed(1)} ms | '
        'Mismatches: $mismatches',
      );
      for (final e in catGm.entries) {
        print(
          '[BENCH_DEVICE]   category ${e.key.padRight(16)}: '
          '${e.value.toStringAsFixed(1)}x',
        );
      }
      for (final r in rows) {
        print(
          '[BENCH_DEVICE]   ${r.name.padRight(24)} '
          '${_fmtUs(r.nativeUs).padLeft(10)} vs ${_fmtUs(r.goUs).padLeft(10)} '
          '(${r.ratio.toStringAsFixed(1)}x) '
          '${r.checksumOk ? "OK" : "MISMATCH"}',
        );
      }
      print('<<<BENCH_DEVICE_JSON_START>>>');
      final encoded = jsonEncode(payload);
      // Chunk at 400 chars so iOS syslog / NSLog never truncates long lines.
      for (var i = 0; i < encoded.length; i += 400) {
        final end = i + 400 < encoded.length ? i + 400 : encoded.length;
        print('[BENCH_JSON] ${encoded.substring(i, end)}');
      }
      print('<<<BENCH_DEVICE_JSON_END>>>');

      if (!mounted) return;
      setState(() {
        _running = false;
        _decodeMs = decodeMs;
        _initMs = initMs;
        _nativeTotalMs = nativeTotalMs;
        _goTotalMs = goTotalMs;
        _overallGeomean = overallGm;
        _categoryGeomean = catGm;
        _rows = rows;
        _status =
            'Done ($_buildMode) — Geomean: ${overallGm.toStringAsFixed(1)}x '
            '(${mismatches == 0 ? "22/22 parity OK" : "$mismatches MISMATCH"})';
      });
    } catch (e, st) {
      print('[BENCH_DEVICE] ERROR: $e\n$st');
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = '$e';
        _status = 'Benchmark failed';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: const Color(0xFF0E1117),
      brightness: Brightness.dark,
      body: Padding(
        padding: EdgeInsets.only(
          top: pad.top + 12,
          bottom: pad.bottom + 12,
          left: 14,
          right: 14,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'DartNative Go Benchmarks',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                    Text(
                      _rows.isEmpty
                          ? '$_nativeEngineLabel vs $_goEngineLabel • $_buildMode'
                          : '$_nativeEngineLabel vs $_goEngineLabel • '
                              'Geomean ${_overallGeomean.toStringAsFixed(1)}x',
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                  ],
                ),
                GestureDetector(
                  onTap: _running ? null : _runBenchmarks,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: _running
                          ? const Color(0xFF334155)
                          : const Color(0xFF16B47E),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _running ? 'Running...' : 'Re-run',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF161B26),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _status,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF34D399),
                    ),
                  ),
                  if (_rows.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Decode: ${_decodeMs.toStringAsFixed(1)} ms | '
                      'Init: ${_initMs.toStringAsFixed(2)} ms | '
                      'Native: ${_nativeTotalMs.toStringAsFixed(0)} ms | '
                      'Go: ${_goTotalMs.toStringAsFixed(0)} ms',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _categoryGeomean.entries
                          .map((e) => '${e.key}: ${e.value.toStringAsFixed(1)}x')
                          .join(' • '),
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFFCBD5E1),
                      ),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      _error!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFFF87171),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final r in _rows)
                      Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF161B26),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              flex: 3,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    r.name,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFFF1F5F9),
                                    ),
                                  ),
                                  Text(
                                    r.category,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: Color(0xFF64748B),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                _fmtUs(r.nativeUs),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                _fmtUs(r.goUs),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: Color(0xFFE2E8F0),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 58,
                              child: Text(
                                '${r.ratio.toStringAsFixed(1)}x ${r.checksumOk ? "✓" : "✗"}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: r.ratio <= 10
                                      ? const Color(0xFF34D399)
                                      : (r.ratio <= 40
                                            ? const Color(0xFFFBBF24)
                                            : const Color(0xFFF87171)),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _fmtUs(double us) {
  if (us >= 1000000) return '${(us / 1000000).toStringAsFixed(2)} s';
  if (us >= 1000) return '${(us / 1000).toStringAsFixed(2)} ms';
  return '${us.toStringAsFixed(1)} µs';
}
