import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:dartnative/dartnative.dart';
import 'package:dn_interpreter_benchmarks/suite.dart';
import 'package:tom_d4rt_ast/runtime.dart';
import 'package:tom_d4rt_ast/src/runtime/native_vm_ffi_stub.dart'
    if (dart.library.ffi) 'package:tom_d4rt_ast/src/runtime/native_vm_ffi_io.dart';

import 'benchmarks_ast_bundle_data.g.dart';

/// Temporary in-app benchmark overlay for real-device AOT vs Go verification.
/// Remove this file and its 2-line hook in `lib/main.dart` once confirmed.
class InAppBenchmarkGate extends StatefulWidget {
  const InAppBenchmarkGate({super.key, required this.child});

  final Widget child;

  @override
  State<InAppBenchmarkGate> createState() => _InAppBenchmarkGateState();
}

class _BenchRow {
  final String name;
  final String category;
  final double aotUs;
  final double goUs;
  final int aotChecksum;
  final int goChecksum;

  const _BenchRow({
    required this.name,
    required this.category,
    required this.aotUs,
    required this.goUs,
    required this.aotChecksum,
    required this.goChecksum,
  });

  double get ratio => aotUs > 0 ? goUs / aotUs : 0;
  bool get checksumOk => aotChecksum == goChecksum;
}

class _InAppBenchmarkGateState extends State<InAppBenchmarkGate> {
  bool _dismissed = false;
  bool _running = true;
  String _status = 'Starting benchmarks...';
  String? _error;
  List<_BenchRow> _rows = const [];
  double _overallGeomean = 0;
  Map<String, double> _catGeomeans = const {};
  final List<String> _logs = <String>[];

  void _log(String msg) {
    if (!mounted) return;
    setState(() {
      _logs.add(msg);
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _runBenchmarks());
  }

  Future<void> _runBenchmarks() async {
    setState(() {
      _running = true;
      _error = null;
      _rows = const [];
      _logs.clear();
      _status = 'Running Native AOT suite...';
    });
    _log('[bench] NativeVmFfi.isAvailable = ${NativeVmFfi.isAvailable}');
    await Future<void>.delayed(const Duration(milliseconds: 50));

    try {
      _log('[bench] Running Native AOT (22 workloads)...');
      final aotRaw = runSuiteAsJson(
        warmupMs: 60,
        minSampleMs: 20,
        sampleCount: 5,
      );
      final aotMap = jsonDecode(aotRaw) as Map<String, dynamic>;
      final aotList = (aotMap['results'] as List).cast<Map<String, dynamic>>();
      _log('[bench] Native AOT done (${aotList.length} results)');

      if (!mounted) return;
      setState(() => _status = 'Decoding AST bundle & running Go VM...');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final bytes = loadEmbeddedBenchmarkAstBytes();
      _log('[bench] Embedded AST bundle: ${bytes.length} bytes');
      final bundle = AstBundle.fromZip(bytes);
      final runner = D4rtRunner();
      _log('[bench] Running Go VM (runBenchmarksJson)...');
      final goRaw = runner.executeBundleAs<String>(
        bundle,
        name: 'runBenchmarksJson',
        positionalArgs: <Object?>['', 60, 20, 5],
      );
      final goMap = jsonDecode(goRaw) as Map<String, dynamic>;
      final goList = (goMap['results'] as List).cast<Map<String, dynamic>>();
      _log('[bench] Go VM done (${goList.length} results)');

      final goByName = <String, Map<String, dynamic>>{
        for (final r in goList) r['name'] as String: r,
      };

      final rows = <_BenchRow>[];
      final catLogs = <String, List<double>>{};
      final allLogs = <double>[];

      for (final a in aotList) {
        final name = a['name'] as String;
        final cat = a['category'] as String;
        final g = goByName[name];
        if (g == null) continue;
        final aUs = (a['medianUs'] as num).toDouble();
        final gUs = (g['medianUs'] as num).toDouble();
        final row = _BenchRow(
          name: name,
          category: cat,
          aotUs: aUs,
          goUs: gUs,
          aotChecksum: (a['checksum'] as num).toInt(),
          goChecksum: (g['checksum'] as num).toInt(),
        );
        rows.add(row);
        if (row.ratio > 0) {
          final l = math.log(row.ratio);
          allLogs.add(l);
          (catLogs[cat] ??= <double>[]).add(l);
        }
      }

      double geomean(List<double> logs) =>
          logs.isEmpty ? 0 : math.exp(logs.reduce((a, b) => a + b) / logs.length);

      if (!mounted) return;
      setState(() {
        _rows = rows;
        _overallGeomean = geomean(allLogs);
        _catGeomeans = {
          for (final e in catLogs.entries) e.key: geomean(e.value),
        };
        _running = false;
        _status = 'Done (${rows.length} benchmarks)';
      });
      _log('[bench] Overall Go/AOT: ${_overallGeomean.toStringAsFixed(2)}x');
    } catch (e, st) {
      _log('[bench] ERROR: $e');
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = '$e\n$st';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed) return widget.child;
    final allOk = _rows.isNotEmpty && _rows.every((r) => r.checksumOk);
    final vmOk = NativeVmFfi.isAvailable;
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: Container(
            color: const Color(0xFF111318),
            child: SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'DartNative Go — Real Device Benchmark',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                        GestureDetector(
                          onTap: _running ? null : _runBenchmarks,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF2563EB),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'Re-run',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        GestureDetector(
                          onTap: () => setState(() => _dismissed = true),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF334155),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'Close',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Tier 2 C++ VM (d4rt_vm): ${vmOk ? "ACTIVE" : "INACTIVE (Tier 1 only)"}',
                      style: TextStyle(
                        color: vmOk ? const Color(0xFF4ADE80) : const Color(0xFFF87171),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _running
                          ? _status
                          : 'Overall Go/AOT: ${_overallGeomean.toStringAsFixed(2)}x  |  '
                              'Checksums: ${allOk ? "ALL PASS" : "MISMATCH"}',
                      style: TextStyle(
                        color: allOk ? const Color(0xFF4ADE80) : const Color(0xFFFACC15),
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    if (_catGeomeans.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        _catGeomeans.entries
                            .map((e) => '${e.key}: ${e.value.toStringAsFixed(2)}x')
                            .join('  •  '),
                        style: const TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 11,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0B0D11),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFF1E293B)),
                      ),
                      child: Text(
                        _logs.join('\n'),
                        style: const TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 10,
                          fontFamily: 'monospace',
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (_error != null)
                      Text(
                        _error!,
                        style: const TextStyle(
                          color: Color(0xFFF87171),
                          fontSize: 11,
                          decoration: TextDecoration.none,
                        ),
                      )
                    else ...[
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        decoration: const BoxDecoration(
                          border: Border(
                            bottom: BorderSide(color: Color(0xFF334155)),
                          ),
                        ),
                        child: const Row(
                          children: [
                            Expanded(
                              flex: 4,
                              child: Text(
                                'Benchmark',
                                style: TextStyle(
                                  color: Color(0xFF94A3B8),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                'AOT',
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  color: Color(0xFF94A3B8),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                'Go',
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  color: Color(0xFF94A3B8),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                            Expanded(
                              flex: 2,
                              child: Text(
                                'Go/AOT',
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  color: Color(0xFF94A3B8),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      for (final r in _rows)
                        Container(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          decoration: const BoxDecoration(
                            border: Border(
                              bottom: BorderSide(color: Color(0xFF1E293B)),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                flex: 4,
                                child: Text(
                                  r.name,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ),
                              Expanded(
                                flex: 2,
                                child: Text(
                                  '${r.aotUs.toStringAsFixed(0)}µs',
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    color: Color(0xFF94A3B8),
                                    fontSize: 11,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ),
                              Expanded(
                                flex: 2,
                                child: Text(
                                  '${r.goUs.toStringAsFixed(0)}µs',
                                  textAlign: TextAlign.right,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ),
                              Expanded(
                                flex: 2,
                                child: Text(
                                  '${r.ratio.toStringAsFixed(1)}x ${r.checksumOk ? "✓" : "✗"}',
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    color: r.checksumOk
                                        ? (r.ratio <= 2.5
                                            ? const Color(0xFF4ADE80)
                                            : const Color(0xFF38BDF8))
                                        : const Color(0xFFF87171),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
