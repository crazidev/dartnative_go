import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../diagnostics/asset_detector.dart';
import '../diagnostics/icon_font_detector.dart';
import '../diagnostics/pubspec_validator.dart';
import '../diagnostics/version_info.dart';
import '../server/http_support.dart';
import 'ast_builder.dart';
import 'preview_bundle_templates.dart';
import 'preview_logs_assets.dart';

/// Default output directory for `dngo build preview`, relative to the project.
const String kPreviewBundleOutputDir = 'build/preview';

/// Marker written into a generated bundle so a later build may clean it
/// without risking unrelated user files.
const String kPreviewBundleMarker = '.dngo-preview';

/// Result of [buildPreviewBundle].
class PreviewBundleResult {
  final Directory outputDir;
  final File manifestFile;
  final String appName;
  final String? appVersion;
  final String entryPointUri;
  final int moduleCount;
  final int byteSize;
  final int assetCount;
  final int fontCount;

  const PreviewBundleResult({
    required this.outputDir,
    required this.manifestFile,
    required this.appName,
    required this.appVersion,
    required this.entryPointUri,
    required this.moduleCount,
    required this.byteSize,
    required this.assetCount,
    required this.fontCount,
  });
}

/// Builds a self-contained static web-preview directory for [projectDir].
///
/// The bundle is intentionally static: AST compilation needs the Dart analyzer
/// (`tom_ast_generator`), so `dngo build preview` runs on the workstation/CI and
/// emits files that Vercel, Netlify, or any static host can serve without a
/// Dart or Node runtime.
Future<PreviewBundleResult> buildPreviewBundle(
  Directory projectDir, {
  String? entryArg,
  String outputArg = kPreviewBundleOutputDir,
  String? baseUrl,
  bool clean = true,
  bool force = true,
}) async {
  final outputDir = Directory(
    p.isAbsolute(outputArg) ? outputArg : p.join(projectDir.path, outputArg),
  );
  _prepareOutputDir(projectDir, outputDir, clean: clean);

  final astResult = await buildGuestAstBundle(
    projectDir,
    entryArg: entryArg,
    outputArg: p.join(outputDir.path, 'guest.ast'),
    force: force,
  );
  if (!astResult.success) {
    throw StateError(astResult.error ?? 'AST bundle build failed');
  }

  final validation = PubspecValidator(projectDir).validate();
  final assets = <String>{...collectProjectAssets(projectDir)};
  final assetHashes = <String, String>{};

  for (final rel in assets) {
    final source = File(p.join(projectDir.path, rel));
    await _copyFile(source, File(p.join(outputDir.path, rel)));
    final hash = contentHash(source);
    if (hash != null) assetHashes[rel] = hash;
  }

  final detected = AssetDetector(projectDir).detect();
  String? iconUrl;
  if (detected.hasIcon) {
    final rel = _canonicalImagePath('assets/icon', detected.iconFile!);
    await _copyFile(detected.iconFile!, File(p.join(outputDir.path, rel)));
    assets.add(rel);
    final hash = contentHash(detected.iconFile!) ?? '';
    assetHashes[rel] = hash;
    iconUrl = _url(baseUrl, _versioned(rel, hash));
  }
  String? splashUrl;
  if (detected.hasSplash) {
    final rel = _canonicalImagePath('assets/splash', detected.splashFile!);
    await _copyFile(detected.splashFile!, File(p.join(outputDir.path, rel)));
    assets.add(rel);
    final hash = contentHash(detected.splashFile!) ?? '';
    assetHashes[rel] = hash;
    splashUrl = _url(baseUrl, _versioned(rel, hash));
  }

  IconFontReport fontReport;
  try {
    fontReport = IconFontDetector(projectDir).detect();
  } catch (_) {
    fontReport = const IconFontReport();
  }
  final copiedFonts = await _copyFonts(outputDir, fontReport);
  await _copyServerComponents(outputDir);

  final manifest = <String, Object?>{
    'protocol': 'dart_go',
    'appName': validation.appName,
    'packageName': validation.packageName,
    'appVersion': validation.appVersion,
    ...DngoVersionInfo.current.toJson(),
    if (baseUrl != null && baseUrl.trim().isNotEmpty)
      'serverUrl': _normalizeBase(baseUrl),
    'depMode': false,
    'hasAstBundle': true,
    'astUrl': _url(baseUrl, 'guest.ast'),
    'astPending': false,
    'astModuleFingerprints': astResult.moduleFingerprints,
    'hasIcon': detected.hasIcon,
    'iconUrl': iconUrl,
    'hasSplash': detected.hasSplash,
    'splashUrl': splashUrl,
    'splashBackgroundColor': detected.splashBackgroundColor,
    'splashBackgroundColorDark': detected.splashBackgroundColorDark,
    'assets': assets.toList()..sort(),
    // Content-addressed version tokens. Devices append `?v=<hash>` to asset
    // requests, which lets the preview server answer with an immutable cache
    // policy. `assetEtags` keeps the historical key for older clients.
    'assetEtags': assetHashes,
    'assetHashes': assetHashes,
    'assetCache': const {
      'version': 1,
      'immutable': true,
      'maxAgeSeconds': 31536000,
      'versionedUrls': true,
    },
    'iconFonts': _iconFontsJson(fontReport, copiedFonts, baseUrl),
    'iconFontsHash': fontReport.hash,
    'fonts': _customFontsJson(fontReport, copiedFonts, baseUrl),
    'profile': false,
    'supportedPlugins': validation.validSupportedPlugins,
    'unsupportedPlugins': validation.unsupportedNativePlugins,
    'versionMismatches': validation.versionMismatches
        .map(
          (m) => {
            'plugin': m.pluginName,
            'declared': m.declaredConstraint,
            'required': m.requiredConstraint,
          },
        )
        .toList(),
    ..._serverComponentsJson(outputDir, baseUrl),
    'build': {
      'generatedBy': 'dngo build preview',
      'builtAt': DateTime.now().toUtc().toIso8601String(),
      'dngoVersion': DngoVersionInfo.current.dngoVersion,
      'entryPoint': astResult.entryPointUri,
      'moduleCount': astResult.moduleCount,
      'byteSize': astResult.byteSize,
    },
  };

  final manifestFile = File(p.join(outputDir.path, 'manifest.json'));
  manifestFile.writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert(manifest),
  );

  // Static parity with the dev server's `/assets.json`, so an asset-change
  // reload can revalidate without the full manifest even on a dumb host.
  File(p.join(outputDir.path, 'assets.json')).writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert({
      'assets': assets.toList()..sort(),
      'assetEtags': assetHashes,
      'assetHashes': assetHashes,
      'assetCache': manifest['assetCache'],
    }),
  );

  _writeSupportFiles(
    outputDir,
    appName: validation.appName,
    appVersion: validation.appVersion,
    outputArg: outputArg,
  );

  return PreviewBundleResult(
    outputDir: outputDir,
    manifestFile: manifestFile,
    appName: validation.appName,
    appVersion: validation.appVersion,
    entryPointUri: astResult.entryPointUri,
    moduleCount: astResult.moduleCount,
    byteSize: astResult.byteSize,
    assetCount: assets.length,
    fontCount: copiedFonts.length,
  );
}

void _prepareOutputDir(
  Directory projectDir,
  Directory outputDir, {
  required bool clean,
}) {
  final project = p.normalize(projectDir.absolute.path);
  final output = p.normalize(outputDir.absolute.path);
  if (p.equals(project, output)) {
    throw StateError('Refusing to use the project root as the web output dir');
  }
  if (p.isWithin(output, project)) {
    throw StateError(
      'Refusing to write the web bundle into an ancestor of the project: '
      '$output',
    );
  }

  final marker = File(p.join(outputDir.path, kPreviewBundleMarker));
  if (outputDir.existsSync() && clean) {
    final entries = outputDir.listSync();
    if (entries.isNotEmpty && !marker.existsSync()) {
      throw StateError(
        'Refusing to clean non-empty directory without a $kPreviewBundleMarker '
        'marker: ${outputDir.path}\n'
        'Pass --no-clean to merge into it.',
      );
    }
    if (entries.isNotEmpty) outputDir.deleteSync(recursive: true);
  }
  outputDir.createSync(recursive: true);
  marker.writeAsStringSync(
    jsonEncode({
      'version': 1,
      'generator': 'dngo build preview',
    }),
  );
}

Future<void> _copyFile(File source, File target) async {
  if (!source.existsSync()) return;
  if (p.equals(source.absolute.path, target.absolute.path)) return;
  await target.parent.create(recursive: true);
  await source.copy(target.path);
}

Future<void> _copyDirectory(Directory source, Directory target) async {
  await target.create(recursive: true);
  await for (final entity in source.list(recursive: true)) {
    final rel = p.relative(entity.path, from: source.path);
    final dest = '${target.path}/$rel';
    if (entity is File) {
      await _copyFile(entity, File(dest));
    } else if (entity is Directory) {
      await Directory(dest).create(recursive: true);
    }
  }
}

String _canonicalImagePath(String stem, File file) {
  const allowed = {'.png', '.jpg', '.jpeg', '.gif', '.webp', '.svg'};
  var ext = p.extension(file.path).toLowerCase();
  if (!allowed.contains(ext)) ext = '.png';
  return '$stem$ext';
}

String _normalizeBase(String baseUrl) {
  var base = baseUrl.trim();
  while (base.endsWith('/')) {
    base = base.substring(0, base.length - 1);
  }
  return base;
}

String _url(String? baseUrl, String path) {
  final base = baseUrl?.trim();
  if (base == null || base.isEmpty) return path;
  final normalized = _normalizeBase(base);
  return Uri.parse('$normalized/').resolve(path).toString();
}

String _safeFontName(String family) =>
    family.replaceAll(RegExp(r'[\\/]'), '_').trim();

/// Short content hash for [file], or null when it cannot be read.
///
/// Content (not mtime) so redeploying an unchanged asset keeps its version
/// token and stays cacheable; any byte change mints a new URL.
String? contentHash(File file) {
  try {
    final bytes = file.readAsBytesSync();
    return sha256.convert(bytes).toString().substring(0, 16);
  } catch (_) {
    return null;
  }
}

String _versioned(String path, String hash) =>
    hash.isEmpty ? path : '$path?v=$hash';

Future<Map<String, _CopiedFont>> _copyFonts(
  Directory outputDir,
  IconFontReport report,
) async {
  final copied = <String, _CopiedFont>{};
  for (final entry in report.fontFiles.entries) {
    final family = entry.key.trim();
    if (family.isEmpty || family.contains('..')) continue;
    final source = File(entry.value);
    if (!source.existsSync()) continue;
    final name = _safeFontName(family);
    if (name.isEmpty) continue;
    final target = File(p.join(outputDir.path, 'fonts', '$name.ttf'));
    await _copyFile(source, target);
    copied[family] = _CopiedFont(
      url: 'fonts/${Uri.encodeComponent(name)}.ttf',
      etag: contentHash(source) ?? computeFileVersionToken(source),
    );
  }
  return copied;
}

class _CopiedFont {
  final String url;
  final String etag;

  const _CopiedFont({required this.url, required this.etag});
}

List<Map<String, dynamic>> _iconFontsJson(
  IconFontReport report,
  Map<String, _CopiedFont> copied,
  String? baseUrl,
) {
  final out = <Map<String, dynamic>>[];
  final families = report.families.toList()..sort();
  for (final family in families) {
    final names = ((report.glyphsByFamily[family] ?? const <String>{}).toList()
      ..sort());
    final codePoints =
        ((report.codePointsByFamily[family] ?? const <int>{}).toList()..sort());
    final file = copied[family];
    out.add({
      'family': family,
      'package': report.fontPackages[family],
      'builtIn': IconFontFamilies.builtIn.contains(family),
      'hasFontFile': file != null,
      'url': file == null
          ? null
          : _url(baseUrl, _versioned(file.url, file.etag)),
      if (file != null) 'etag': file.etag,
      'glyphCount': names.length + codePoints.length,
      'names': names,
      'codePoints': codePoints,
    });
  }
  return out;
}

List<Map<String, dynamic>> _customFontsJson(
  IconFontReport report,
  Map<String, _CopiedFont> copied,
  String? baseUrl,
) {
  return [
    for (final font in report.customFonts)
      {
        ...font.toJson(),
        if (copied[font.family] != null)
          'url': _url(baseUrl, copied[font.family]!.url),
      },
  ];
}

Future<void> _copyServerComponents(Directory outputDir) async {
  final source = Directory(p.join(outputDir.path, 'server_components'));
  if (!source.existsSync()) return;
  final target = Directory(p.join(outputDir.path, 'server-components'));
  if (target.existsSync()) target.deleteSync(recursive: true);
  await _copyDirectory(source, target);

  // The device fetches the hyphenated route; rewrite the copied manifest so
  // its component URLs point at the sibling files.
  final manifestFile = File(p.join(target.path, 'manifest.json'));
  if (!manifestFile.existsSync()) return;
  try {
    final raw = jsonDecode(manifestFile.readAsStringSync());
    if (raw is! Map<String, dynamic>) return;
    final components = raw['components'];
    if (components is! Map) return;
    for (final entry in components.entries) {
      final value = entry.value;
      if (value is Map) {
        value['url'] = 'server-components/${entry.key}.ast';
      }
    }
    manifestFile.writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(raw),
    );
  } catch (_) {}
}

Map<String, Object?> _serverComponentsJson(
  Directory outputDir,
  String? baseUrl,
) {
  const none = <String, Object?>{
    'hasServerComponents': false,
    'serverComponentsUrl': null,
    'serverComponents': <String, Object?>{},
  };
  final manifestFile = File(
    p.join(outputDir.path, 'server-components', 'manifest.json'),
  );
  if (!manifestFile.existsSync()) return none;
  try {
    final raw = jsonDecode(manifestFile.readAsStringSync());
    if (raw is! Map<String, dynamic>) return none;
    final components = raw['components'];
    if (components is! Map) return none;
    return {
      'hasServerComponents': true,
      'serverComponentsUrl': _url(
        baseUrl,
        'server-components/manifest.json',
      ),
      'serverComponents': {
        for (final entry in components.entries)
          if (entry.value is Map)
            entry.key: {
              'url': _url(baseUrl, 'server-components/${entry.key}.ast'),
              'fingerprint': (entry.value as Map)['fingerprint'],
            },
      },
    };
  } catch (_) {
    return none;
  }
}

void _writeSupportFiles(
  Directory outputDir, {
  required String appName,
  required String? appVersion,
  required String outputArg,
}) {
  final versionSuffix = appVersion == null || appVersion.trim().isEmpty
      ? ''
      : ' · v${appVersion.trim()}';
  File(p.join(outputDir.path, 'index.html')).writeAsStringSync(
    kPreviewIndexHtml
        .replaceAll('{{APP_NAME}}', _htmlEscape(appName))
        .replaceAll('{{APP_VERSION_SUFFIX}}', _htmlEscape(versionSuffix))
        .replaceAll(
          '{{BUILD_TIME}}',
          DateTime.now().toUtc().toIso8601String(),
        ),
  );

  File(p.join(outputDir.path, 'server.mjs')).writeAsStringSync(
    kPreviewServerMjs,
  );
  File(p.join(outputDir.path, 'logs-store.mjs')).writeAsStringSync(
    kPreviewLogsStoreMjs,
  );
  Directory(p.join(outputDir.path, 'logs')).createSync(recursive: true);
  File(p.join(outputDir.path, 'logs', 'index.html')).writeAsStringSync(
    kPreviewLogsHtml,
  );
  Directory(p.join(outputDir.path, 'api')).createSync(recursive: true);
  File(p.join(outputDir.path, 'api', 'logs.js')).writeAsStringSync(
    kPreviewLogsApiJs,
  );
  File(p.join(outputDir.path, 'package.json')).writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert({
      'name': 'dngo-preview',
      'private': true,
      'type': 'module',
      'scripts': {'start': 'node server.mjs', 'dev': 'node server.mjs'},
    }),
  );
  File(p.join(outputDir.path, 'vercel.json')).writeAsStringSync(
    const JsonEncoder.withIndent('  ').convert({
      'cleanUrls': true,
      'rewrites': [
        {'source': '/logs', 'destination': '/logs/index.html'},
      ],
    }),
  );
  File(
    p.join(outputDir.path, 'netlify.toml'),
  ).writeAsStringSync('[build]\n  publish = "."\n');
  File(p.join(outputDir.path, 'README.md')).writeAsStringSync(
    kPreviewReadme
        .replaceAll('{{APP_NAME}}', appName)
        .replaceAll('{{OUTPUT_DIR}}', outputArg),
  );
}

String _htmlEscape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
