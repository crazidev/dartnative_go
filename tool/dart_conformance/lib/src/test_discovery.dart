/// Discovery, multi-test expansion, static-error classification, and
/// hot-reload generation assembly for `dart-lang/sdk/tests/{language,hot_reload}`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'models.dart';

/// A discovered, ready-to-run (or pre-classified as skipped) language test case.
class LanguageTestCase {
  final String id;
  final String category;
  final String filePath;
  final String relativePath;
  final String? subtest;

  /// Effective entry-file source (after multi-test line filtering, if any).
  final String source;

  /// True for `//# <subtest>: runtime error` / `dynamic type error` subtests.
  final bool expectRuntimeError;

  /// Non-null when this test should be skipped without execution.
  final TestStatus? skipStatus;
  final String? skipReason;

  const LanguageTestCase({
    required this.id,
    required this.category,
    required this.filePath,
    required this.relativePath,
    this.subtest,
    required this.source,
    this.expectRuntimeError = false,
    this.skipStatus,
    this.skipReason,
  });

  bool get isSkipped => skipStatus != null;

  Map<String, Object?> toWireMap() => {
        'id': id,
        'category': category,
        'filePath': filePath,
        'relativePath': relativePath,
        'subtest': subtest,
        'source': source,
        'expectRuntimeError': expectRuntimeError,
        'skipStatus': skipStatus?.wireName,
        'skipReason': skipReason,
      };

  factory LanguageTestCase.fromWireMap(Map<Object?, Object?> m) =>
      LanguageTestCase(
        id: m['id'] as String,
        category: m['category'] as String,
        filePath: m['filePath'] as String,
        relativePath: m['relativePath'] as String,
        subtest: m['subtest'] as String?,
        source: m['source'] as String,
        expectRuntimeError: m['expectRuntimeError'] as bool,
        skipStatus: m['skipStatus'] != null
            ? TestStatus.parse(m['skipStatus'] as String)
            : null,
        skipReason: m['skipReason'] as String?,
      );
}

/// A discovered hot-reload test case (`tests/hot_reload/<name>`).
class HotReloadTestCase {
  final String id;
  final String name;
  final String dirPath;
  final String relativePath;

  /// Generation index (0, 1, 2, ...) -> complete virtual project files
  /// (`main.dart`, `lib.dart`, ...).
  final Map<int, Map<String, String>> generations;

  /// Expected reload/compile error strings from `config.json`, keyed by gen.
  final Map<int, String> expectedErrors;

  /// Non-null when this test should be skipped (e.g. `exclude: ["vm"]`).
  final TestStatus? skipStatus;
  final String? skipReason;

  const HotReloadTestCase({
    required this.id,
    required this.name,
    required this.dirPath,
    required this.relativePath,
    required this.generations,
    this.expectedErrors = const {},
    this.skipStatus,
    this.skipReason,
  });

  bool get isSkipped => skipStatus != null;

  Map<String, Object?> toWireMap() => {
        'id': id,
        'name': name,
        'dirPath': dirPath,
        'relativePath': relativePath,
        'generations': generations,
        'expectedErrors': expectedErrors,
        'skipStatus': skipStatus?.wireName,
        'skipReason': skipReason,
      };

  factory HotReloadTestCase.fromWireMap(Map<Object?, Object?> m) {
    final rawGens = m['generations'] as Map<Object?, Object?>;
    final gens = <int, Map<String, String>>{};
    for (final e in rawGens.entries) {
      gens[e.key as int] = (e.value as Map<Object?, Object?>)
          .map((k, v) => MapEntry(k as String, v as String));
    }
    final rawErrs = m['expectedErrors'] as Map<Object?, Object?>;
    final errs = <int, String>{};
    for (final e in rawErrs.entries) {
      errs[e.key as int] = e.value as String;
    }
    return HotReloadTestCase(
      id: m['id'] as String,
      name: m['name'] as String,
      dirPath: m['dirPath'] as String,
      relativePath: m['relativePath'] as String,
      generations: gens,
      expectedErrors: errs,
      skipStatus: m['skipStatus'] != null
          ? TestStatus.parse(m['skipStatus'] as String)
          : null,
      skipReason: m['skipReason'] as String?,
    );
  }
}

final _staticErrorMarkerRe = RegExp(
  r'//\s*\[(analyzer|cfe|error line)',
  multiLine: true,
);
final _multiTestLineRe = RegExp(r'//#\s*([A-Za-z0-9_-]+)\s*:\s*(.*)$');
final _experimentRe = RegExp(r'--enable-experiment=([a-z0-9_,-]+)');
final _dartVersionRe = RegExp(r'^\s*//\s*@dart\s*=\s*(\d+)\.(\d+)', multiLine: true);
final _unsupportedImportRe = RegExp(
  r'''(?:import|export)\s+['"](dart:(?:mirrors|html|js|js_interop|js_util|_foreign_helper|_internal|http)|package:(?:js|dart_internal)/[^'"]*)['"]''',
);
final _reloadFileRe = RegExp(r'^([^.]+)\.(\d+)(?:\.(reject|restart))?\.dart$');

final _excludedCategories = <String, String>{
  'inference_update_1': 'static CFE/analyzer inference test (no CFE in AST interpreter)',
  'inference_update_2': 'static CFE/analyzer inference test (no CFE in AST interpreter)',
  'inference_update_3': 'static CFE/analyzer inference test (no CFE in AST interpreter)',
  'inference_update_4': 'static CFE/analyzer inference test (no CFE in AST interpreter)',
  'primary_constructors': 'deferred experimental Dart 3.13+ syntax',
  'stack_trace': 'host Dart VM stack-frame formatting',
  'test_runner': 'dart-lang/sdk test-runner meta-test',
  'mixin_legacy': 'legacy mixin suite superseded by language/mixin/',
};

/// Discovers all `tests/language/**/*_test.dart` cases under [sdkCacheDir].
List<LanguageTestCase> discoverLanguageTests(
  String sdkCacheDir, {
  String? filter,
  bool includeStaticErrors = false,
  bool includeExperiments = false,
  bool expandMultitests = true,
}) {
  final langRoot = Directory(p.join(sdkCacheDir, 'tests', 'language'));
  if (!langRoot.existsSync()) {
    throw StateError(
      'Language tests directory not found at ${langRoot.path}. '
      'Run `dart run bin/sync_sdk_tests.dart` first.',
    );
  }

  final files = <File>[];
  for (final entity in langRoot.listSync(recursive: true)) {
    if (entity is File && entity.path.endsWith('_test.dart')) {
      files.add(entity);
    }
  }
  files.sort((a, b) => a.path.compareTo(b.path));

  final filterRe = filter != null && filter.isNotEmpty ? RegExp(filter) : null;
  final cases = <LanguageTestCase>[];

  for (final file in files) {
    final relFromLang = p.posix.normalize(
      p.relative(file.path, from: langRoot.path).replaceAll('\\', '/'),
    );
    final relFromSdk = 'tests/language/$relFromLang';
    final parts = relFromLang.split('/');
    final category = parts.length > 1 ? parts.first : 'root';
    final baseId = 'language/${relFromLang.replaceAll(RegExp(r'\.dart$'), '')}';

    if (filterRe != null && !filterRe.hasMatch(baseId)) {
      continue;
    }

    final excludedReason = _excludedCategories[category] ??
        (baseId.endsWith('_legacy_test')
            ? 'legacy test variant superseded by modern equivalent'
            : null);
    if (excludedReason != null) {
      cases.add(
        LanguageTestCase(
          id: baseId,
          category: category,
          filePath: file.path,
          relativePath: relFromSdk,
          source: '',
          skipStatus: TestStatus.skipUnsupported,
          skipReason: excludedReason,
        ),
      );
      continue;
    }

    final rawSource = file.readAsStringSync();

    // Check file-level unsupported directives first.
    final unsupported = _checkUnsupported(
      rawSource,
      includeExperiments: includeExperiments,
    );
    if (unsupported != null) {
      cases.add(
        LanguageTestCase(
          id: baseId,
          category: category,
          filePath: file.path,
          relativePath: relFromSdk,
          source: rawSource,
          skipStatus: TestStatus.skipUnsupported,
          skipReason: unsupported,
        ),
      );
      continue;
    }

    // Handle multi-test files (`//# <key>: <expectation>`).
    if (expandMultitests && rawSource.contains('//#')) {
      final expanded = _expandMultiTest(
        baseId: baseId,
        category: category,
        filePath: file.path,
        relativePath: relFromSdk,
        rawSource: rawSource,
        includeStaticErrors: includeStaticErrors,
      );
      if (expanded != null) {
        cases.addAll(expanded);
        continue;
      }
    }

    // Single-test static-error detection (`// [analyzer]` / `// [cfe]`).
    if (!includeStaticErrors && _staticErrorMarkerRe.hasMatch(rawSource)) {
      cases.add(
        LanguageTestCase(
          id: baseId,
          category: category,
          filePath: file.path,
          relativePath: relFromSdk,
          source: rawSource,
          skipStatus: TestStatus.skipStaticError,
          skipReason: 'compile-time static error test ([analyzer]/[cfe])',
        ),
      );
      continue;
    }

    cases.add(
      LanguageTestCase(
        id: baseId,
        category: category,
        filePath: file.path,
        relativePath: relFromSdk,
        source: rawSource,
      ),
    );
  }

  return cases;
}

String? _checkUnsupported(
  String source, {
  required bool includeExperiments,
}) {
  final importMatch = _unsupportedImportRe.firstMatch(source);
  if (importMatch != null) {
    return 'unsupported import: ${importMatch.group(1)}';
  }

  final verMatch = _dartVersionRe.firstMatch(source);
  if (verMatch != null) {
    final major = int.parse(verMatch.group(1)!);
    final minor = int.parse(verMatch.group(2)!);
    if (major < 2 || (major == 2 && minor < 12)) {
      return 'pre-null-safety language version (@dart=$major.$minor)';
    }
  }

  if (!includeExperiments) {
    final expMatch = _experimentRe.firstMatch(source);
    if (expMatch != null) {
      return 'requires --enable-experiment=${expMatch.group(1)}';
    }
  }

  return null;
}

/// Expands a Dart SDK `//#` multi-test file into its `none` base test and
/// each named subtest. Returns null if no valid `//# <key>: <expectation>`
/// directives were found.
List<LanguageTestCase>? _expandMultiTest({
  required String baseId,
  required String category,
  required String filePath,
  required String relativePath,
  required String rawSource,
  required bool includeStaticErrors,
}) {
  final lines = rawSource.split('\n');
  final subtestOutcomes = <String, Set<String>>{};

  for (final line in lines) {
    final m = _multiTestLineRe.firstMatch(line);
    if (m == null) continue;
    final key = m.group(1)!;
    final outcome = m.group(2)!.trim().toLowerCase();
    subtestOutcomes.putIfAbsent(key, () => <String>{}).add(outcome);
  }

  if (subtestOutcomes.isEmpty) return null;

  String buildVariantSource(String? activeKey) {
    final buf = StringBuffer();
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final m = _multiTestLineRe.firstMatch(line);
      if (m == null) {
        buf.writeln(line);
      } else if (activeKey != null && m.group(1) == activeKey) {
        buf.writeln(line);
      }
    }
    return buf.toString();
  }

  final results = <LanguageTestCase>[];

  // 1. Base `none` variant (all `//#` lines stripped).
  final noneSource = buildVariantSource(null);
  final noneIsStaticErr =
      !includeStaticErrors && _staticErrorMarkerRe.hasMatch(noneSource);
  results.add(
    LanguageTestCase(
      id: '$baseId/none',
      category: category,
      filePath: filePath,
      relativePath: relativePath,
      subtest: 'none',
      source: noneSource,
      skipStatus: noneIsStaticErr ? TestStatus.skipStaticError : null,
      skipReason:
          noneIsStaticErr ? 'compile-time static error test ([analyzer]/[cfe])' : null,
    ),
  );

  // 2. Named subtests.
  final keys = subtestOutcomes.keys.toList()..sort();
  for (final key in keys) {
    if (key == 'none') continue;
    final outcomes = subtestOutcomes[key]!;
    final isCompileErr = outcomes.any(
      (o) =>
          o.contains('compile-time error') ||
          o.contains('syntax error') ||
          o.contains('static type warning'),
    );
    final isRuntimeErr = outcomes.any(
      (o) => o.contains('runtime error') || o.contains('dynamic type error'),
    );

    final variantSource = buildVariantSource(key);
    if (isCompileErr && !includeStaticErrors) {
      results.add(
        LanguageTestCase(
          id: '$baseId/$key',
          category: category,
          filePath: filePath,
          relativePath: relativePath,
          subtest: key,
          source: variantSource,
          skipStatus: TestStatus.skipStaticError,
          skipReason: 'multitest compile-time error ($key)',
        ),
      );
      continue;
    }

    results.add(
      LanguageTestCase(
        id: '$baseId/$key',
        category: category,
        filePath: filePath,
        relativePath: relativePath,
        subtest: key,
        source: variantSource,
        expectRuntimeError: isRuntimeErr,
      ),
    );
  }

  return results;
}

/// Discovers all `tests/hot_reload/<case>` directories under [sdkCacheDir].
List<HotReloadTestCase> discoverHotReloadTests(
  String sdkCacheDir, {
  String? filter,
}) {
  final reloadRoot = Directory(p.join(sdkCacheDir, 'tests', 'hot_reload'));
  if (!reloadRoot.existsSync()) {
    throw StateError(
      'Hot reload tests directory not found at ${reloadRoot.path}. '
      'Run `dart run bin/sync_sdk_tests.dart` first.',
    );
  }

  final dirs = reloadRoot
      .listSync()
      .whereType<Directory>()
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  final filterRe = filter != null && filter.isNotEmpty ? RegExp(filter) : null;
  final cases = <HotReloadTestCase>[];

  for (final dir in dirs) {
    final name = p.basename(dir.path);
    final id = 'hot_reload/$name';
    if (filterRe != null && !filterRe.hasMatch(id)) continue;

    final relPath = 'tests/hot_reload/$name';
    final expectedErrors = <int, String>{};
    var excludedOnVm = false;

    final configFile = File(p.join(dir.path, 'config.json'));
    if (configFile.existsSync()) {
      final cfg =
          jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
      final excludes =
          (cfg['exclude'] as List<dynamic>?)?.cast<String>() ?? const [];
      if (excludes.contains('vm')) {
        excludedOnVm = true;
      }
      final rawErrs = cfg['expectedErrors'] as Map<String, dynamic>?;
      if (rawErrs != null) {
        for (final entry in rawErrs.entries) {
          final gen = int.tryParse(entry.key);
          if (gen != null) {
            expectedErrors[gen] = '${entry.value}';
          }
        }
      }
    }

    if (excludedOnVm) {
      cases.add(
        HotReloadTestCase(
          id: id,
          name: name,
          dirPath: dir.path,
          relativePath: relPath,
          generations: const {},
          expectedErrors: expectedErrors,
          skipStatus: TestStatus.skipUnsupported,
          skipReason: 'excluded on VM by config.json (DDC-only)',
        ),
      );
      continue;
    }

    // Parse `<stem>.<gen>[.reject|.restart].dart` files into generations.
    final perGenEdits = <int, Map<String, String>>{};
    final rejectedGens = <int>{};
    final unversioned = <String, String>{};
    var maxGen = 0;

    for (final entity in dir.listSync()) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final fn = p.basename(entity.path);
      final src = entity.readAsStringSync();
      final m = _reloadFileRe.firstMatch(fn);
      if (m != null) {
        final stem = m.group(1)!;
        final gen = int.parse(m.group(2)!);
        final tag = m.group(3);
        if (gen > maxGen) maxGen = gen;
        (perGenEdits[gen] ??= {})['$stem.dart'] = src;
        if (tag == 'reject') {
          rejectedGens.add(gen);
        }
      } else {
        unversioned[fn] = src;
      }
    }

    // Assemble complete virtual file map per generation.
    // Rejected generations do NOT pollute subsequent accepted generations.
    final generations = <int, Map<String, String>>{};
    var lastAcceptedFiles = Map<String, String>.of(unversioned);

    for (var gen = 0; gen <= maxGen; gen++) {
      final edits = perGenEdits[gen];
      if (edits == null && gen > 0) continue;
      final snapshot = Map<String, String>.of(lastAcceptedFiles);
      if (edits != null) {
        snapshot.addAll(edits);
      }
      generations[gen] = snapshot;
      if (!rejectedGens.contains(gen)) {
        lastAcceptedFiles = snapshot;
      }
    }

    if (!generations.containsKey(0) ||
        !generations[0]!.containsKey('main.dart')) {
      cases.add(
        HotReloadTestCase(
          id: id,
          name: name,
          dirPath: dir.path,
          relativePath: relPath,
          generations: generations,
          expectedErrors: expectedErrors,
          skipStatus: TestStatus.skipUnsupported,
          skipReason: 'missing generation 0 main.dart',
        ),
      );
      continue;
    }

    cases.add(
      HotReloadTestCase(
        id: id,
        name: name,
        dirPath: dir.path,
        relativePath: relPath,
        generations: generations,
        expectedErrors: expectedErrors,
      ),
    );
  }

  return cases;
}
