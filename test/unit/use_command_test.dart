import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:dartnative_go/src/cli/commands/command_line.dart';
import 'package:dartnative_go/src/cli/commands/use_command.dart';
import 'package:test/test.dart';

List<int> _makeTarGz(String binaryContent) {
  final archive = Archive();
  final data = utf8.encode(binaryContent);
  archive.addFile(ArchiveFile('dngo/dngo', data.length, data));
  final tarBytes = TarEncoder().encode(archive);
  return GZipEncoder().encode(tarBytes)!;
}

List<int> _makeZip(String binaryContent) {
  final archive = Archive();
  final data = utf8.encode(binaryContent);
  archive.addFile(ArchiveFile('dngo/dngo.exe', data.length, data));
  return ZipEncoder().encode(archive)!;
}

void main() {
  group('normalizeDngoVersionTag', () {
    test('adds v prefix when missing', () {
      expect(normalizeDngoVersionTag('1.0'), 'v1.0');
      expect(normalizeDngoVersionTag('1.0.2'), 'v1.0.2');
      expect(normalizeDngoVersionTag('1.0-beta'), 'v1.0-beta');
      expect(normalizeDngoVersionTag('2'), 'v2');
    });

    test('preserves v prefix and latest keyword', () {
      expect(normalizeDngoVersionTag('v1.0'), 'v1.0');
      expect(normalizeDngoVersionTag('v1.2.3'), 'v1.2.3');
      expect(normalizeDngoVersionTag('v1.0-beta'), 'v1.0-beta');
      expect(normalizeDngoVersionTag('latest'), 'latest');
      expect(normalizeDngoVersionTag('LATEST'), 'latest');
    });

    test('rejects invalid version strings', () {
      expect(() => normalizeDngoVersionTag(''), throwsA(isA<DngoUseException>()));
      expect(
        () => normalizeDngoVersionTag('cli-v1.0'),
        throwsA(isA<DngoUseException>()),
      );
      expect(
        () => normalizeDngoVersionTag('abc'),
        throwsA(isA<DngoUseException>()),
      );
    });
  });

  group('detectDngoTarget', () {
    test('maps os and arch combinations', () {
      expect(detectDngoTarget(os: 'linux', arch: 'x86_64'), 'linux-x64');
      expect(detectDngoTarget(os: 'linux', arch: 'aarch64'), 'linux-arm64');
      expect(detectDngoTarget(os: 'macos', arch: 'arm64'), 'macos-arm64');
      expect(detectDngoTarget(os: 'darwin', arch: 'x86_64'), 'macos-x64');
      expect(detectDngoTarget(os: 'windows', arch: 'amd64'), 'windows-x64');
    });
  });

  group('DartGoCommandLine.parse (use)', () {
    test('parses use with version and flags', () {
      final parsed = DartGoCommandLine.parse(['use', '1.0']);
      expect(parsed.command, DartGoCommand.use);
      expect(parsed.commandArgs, ['1.0']);

      final list = DartGoCommandLine.parse(['use', '--list']);
      expect(list.command, DartGoCommand.use);
      expect(list.commandArgs, ['--list']);

      final forced = DartGoCommandLine.parse(['use', '1.0', '--force']);
      expect(forced.command, DartGoCommand.use);
      expect(forced.commandArgs, ['1.0', '--force']);
    });
  });

  group('DngoVersionManager', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('dngo_use_test_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('downloads, verifies checksum, caches, and activates tar.gz', () async {
      final requests = <Uri>[];
      final archive = _makeTarGz('binary-v1.0');
      final digest = sha256.convert(archive).toString();

      final manager = DngoVersionManager(
        installDir: tempDir,
        os: 'linux',
        arch: 'x64',
        log: (_) {},
        httpGet: (url, {bool allowNotFound = false}) async {
          requests.add(url);
          if (url.path.endsWith('dngo-linux-x64.tar.gz')) return archive;
          if (url.path.endsWith('dngo-linux-x64.tar.gz.sha256')) {
            return utf8.encode('$digest  dngo-linux-x64.tar.gz\n');
          }
          return null;
        },
      );

      final result = await manager.use('1.0');
      expect(result.tag, 'v1.0');
      expect(result.reusedCache, isFalse);
      expect(result.binaryPath.readAsStringSync(), 'binary-v1.0');
      expect(result.activeBinaryPath.readAsStringSync(), 'binary-v1.0');
      expect(manager.readCurrentTag(), 'v1.0');
      expect(requests.length, 2);
    });

    test('reuses cached version without hitting network', () async {
      var calls = 0;
      final v10 = _makeTarGz('binary-v1.0');
      final v11 = _makeTarGz('binary-v1.1');

      final manager = DngoVersionManager(
        installDir: tempDir,
        os: 'linux',
        arch: 'x64',
        log: (_) {},
        httpGet: (url, {bool allowNotFound = false}) async {
          calls++;
          if (url.path.contains('/v1.0/') && url.path.endsWith('.tar.gz')) {
            return v10;
          }
          if (url.path.contains('/v1.1/') && url.path.endsWith('.tar.gz')) {
            return v11;
          }
          return null;
        },
      );

      await manager.use('1.0');
      await manager.use('1.1');
      expect(manager.readCurrentTag(), 'v1.1');
      expect(manager.listCachedTags(), ['v1.1', 'v1.0']);

      final callsBeforeSwitchBack = calls;
      final switched = await manager.use('1.0');
      expect(switched.reusedCache, isTrue);
      expect(calls, callsBeforeSwitchBack);
      expect(manager.activeBinary.readAsStringSync(), 'binary-v1.0');
      expect(manager.readCurrentTag(), 'v1.0');
    });

    test('force re-downloads even when cached', () async {
      var downloads = 0;
      final manager = DngoVersionManager(
        installDir: tempDir,
        os: 'linux',
        arch: 'x64',
        log: (_) {},
        httpGet: (url, {bool allowNotFound = false}) async {
          if (url.path.endsWith('.tar.gz')) {
            downloads++;
            return _makeTarGz('binary-$downloads');
          }
          return null;
        },
      );

      await manager.use('1.0');
      expect(manager.activeBinary.readAsStringSync(), 'binary-1');

      final forced = await manager.use('1.0', force: true);
      expect(forced.reusedCache, isFalse);
      expect(downloads, 2);
      expect(manager.activeBinary.readAsStringSync(), 'binary-2');
    });

    test('fails cleanly on checksum mismatch', () async {
      final archive = _makeTarGz('binary-v1.0');
      final manager = DngoVersionManager(
        installDir: tempDir,
        os: 'linux',
        arch: 'x64',
        log: (_) {},
        httpGet: (url, {bool allowNotFound = false}) async {
          if (url.path.endsWith('.tar.gz')) return archive;
          if (url.path.endsWith('.sha256')) {
            return utf8.encode('deadbeef  dngo-linux-x64.tar.gz\n');
          }
          return null;
        },
      );

      await expectLater(
        () => manager.use('1.0'),
        throwsA(isA<DngoUseException>()),
      );
      expect(manager.cachedBinaryFor('v1.0').existsSync(), isFalse);
      expect(manager.activeBinary.existsSync(), isFalse);
    });

    test('extracts windows zip archives and resolves latest', () async {
      final archive = _makeZip('win-binary-v2.0');
      final manager = DngoVersionManager(
        installDir: tempDir,
        os: 'windows',
        arch: 'x64',
        log: (_) {},
        httpGet: (url, {bool allowNotFound = false}) async {
          if (url.path.endsWith('/releases/latest')) {
            return utf8.encode('{"tag_name": "v2.0"}');
          }
          if (url.path.endsWith('dngo-windows-x64.zip')) return archive;
          return null;
        },
      );

      final result = await manager.use('latest');
      expect(result.tag, 'v2.0');
      expect(result.binaryPath.readAsStringSync(), 'win-binary-v2.0');
      expect(result.activeBinaryPath.readAsStringSync(), 'win-binary-v2.0');
    });
  });
}
