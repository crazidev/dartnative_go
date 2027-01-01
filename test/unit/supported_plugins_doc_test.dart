import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('SUPPORTED_PLUGINS.md matches the lockfiles', () {
    final root = _repoRoot();
    final doc = File('${root.path}/SUPPORTED_PLUGINS.md').readAsStringSync();
    final sections = _pluginTables(doc);

    final dartnative = sections['DartNative'];
    final community = sections['Community'];
    expect(dartnative, isNotNull, reason: 'missing ## DartNative table');
    expect(community, isNotNull, reason: 'missing ## Community table');

    final locked = _lockVersions(File('${root.path}/dn_plugins.lock'));
    expect(locked, isNotEmpty);
    for (final entry in locked.entries) {
      expect(
        dartnative![entry.key],
        entry.value,
        reason: '${entry.key} must list the dn_plugins.lock version',
      );
    }

    const cores = {
      'dartnative': '1.0.0',
      'dartnative_android': '1.0.0',
      'dartnative_ios': '1.0.0',
    };
    for (final entry in cores.entries) {
      expect(dartnative![entry.key], entry.value);
    }
    // Declared in pubspec.yaml and the iOS Podfile, but `dn pub get` does not
    // write it to dn_plugins.lock. The Podfile is the resolved version.
    final skia = _podVersion(
      File('${root.path}/ios/Podfile.lock').readAsStringSync(),
      'dartnative_skia',
    );
    expect(dartnative!['dartnative_skia'], skia);
    expect(
      dartnative.keys.toSet(),
      {...locked.keys, ...cores.keys, 'dartnative_skia'},
      reason:
          'DartNative table must be the lock, the three cores, and dartnative_skia',
    );

    final pubspecLock = File('${root.path}/pubspec.lock').readAsStringSync();
    const communityNames = [
      'app_links_kit',
      'crypto',
      'dio',
      'local_auth_kit',
      'native_bottomsheet',
      'quick_actions_kit',
      'riverpod',
      'riverpod_kit',
    ];
    expect(community!.keys.toSet(), communityNames.toSet());
    for (final name in communityNames) {
      expect(
        community[name],
        _pubspecLockVersion(pubspecLock, name),
        reason: '$name must list the pubspec.lock version',
      );
    }
  });
}

Directory _repoRoot() {
  var dir = Directory.current;
  while (true) {
    if (File('${dir.path}/dn_plugins.lock').existsSync() &&
        File('${dir.path}/SUPPORTED_PLUGINS.md').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      fail('repo root not found from ${Directory.current.path}');
    }
    dir = parent;
  }
}

Map<String, String> _lockVersions(File file) {
  final versions = <String, String>{};
  for (final raw in file.readAsLinesSync()) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final split = line.split(':');
    if (split.length != 2) continue;
    versions[split[0].trim()] = split[1].trim();
  }
  return versions;
}

String _podVersion(String podfile, String name) {
  final match = RegExp('- $name \\(([^)]+)\\)').firstMatch(podfile);
  if (match == null) fail('$name is missing from ios/Podfile.lock');
  return match.group(1)!;
}

String _pubspecLockVersion(String lock, String name) {
  final lines = lock.split('\n');
  final header = '  $name:';
  for (var i = 0; i < lines.length; i++) {
    if (lines[i] != header) continue;
    for (var j = i + 1; j < lines.length; j++) {
      if (lines[j].startsWith('  ') && !lines[j].startsWith('    ')) break;
      final match = RegExp(r'''^\s+version:\s+"?([^"\s]+)"?''').firstMatch(
        lines[j],
      );
      if (match != null) return match.group(1)!;
    }
  }
  fail('$name is missing from pubspec.lock');
}

/// Plugin name to version, per `##` section. Rejects a row whose platform
/// cell names neither Android nor iOS.
Map<String, Map<String, String>> _pluginTables(String markdown) {
  final sections = <String, Map<String, String>>{};
  String? section;
  for (final line in markdown.split('\n')) {
    if (line.startsWith('## ')) {
      section = line.substring(3).trim();
      sections[section] = {};
      continue;
    }
    if (section == null || !line.startsWith('|')) continue;
    final cells = line
        .split('|')
        .map((cell) => cell.trim())
        .where((cell) => cell.isNotEmpty)
        .toList();
    if (cells.length < 3 || cells.length > 4) continue;
    if (cells[0] == 'Plugin' || cells[0].startsWith(':-')) continue;
    final platforms = cells[2];
    expect(
      platforms.contains('Android') || platforms.contains('iOS'),
      isTrue,
      reason: '${cells[0]} needs an Android or iOS platform',
    );
    sections[section]![cells[0]] = cells[1];
  }
  return sections;
}
