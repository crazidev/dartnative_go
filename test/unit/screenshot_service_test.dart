import 'dart:io';

import 'package:dartnative_go/src/cli/server/screenshot_service.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('ScreenshotService', () {
    late Directory projectDir;

    setUp(() {
      projectDir = Directory.systemTemp.createTempSync('dngo_shot_');
    });

    tearDown(() {
      try {
        projectDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('captures into <project>/screenshots with a safe name', () async {
      final service = ScreenshotService(
        projectDir,
        runner: (executable, args) async {
          expect(executable, 'dn');
          expect(args, containsAll(['screenshot', '--type', 'device']));
          final out = args[args.indexOf('--out') + 1];
          File(out)
            ..createSync(recursive: true)
            ..writeAsBytesSync([0x89, 0x50, 0x4E, 0x47]);
          return ProcessResult(1, 0, 'saved', '');
        },
      );

      final shot = await service.capture(name: '../Agent Shot 1');

      expect(shot.relativePath, 'screenshots/Agent-Shot-1.png');
      expect(shot.bytes, 4);
      expect(
        File(p.join(projectDir.path, shot.relativePath)).existsSync(),
        isTrue,
      );
    });

    test('passes an explicit device id to dn', () async {
      final service = ScreenshotService(
        projectDir,
        runner: (executable, args) async {
          expect(args, containsAll(['--device-id', 'iPhone 15']));
          final out = args[args.indexOf('--out') + 1];
          File(out)
            ..createSync(recursive: true)
            ..writeAsBytesSync([1]);
          return ProcessResult(1, 0, '', '');
        },
      );

      await service.capture(name: 'shot', device: 'iPhone 15');
    });

    test('surfaces command failures with stderr', () async {
      final service = ScreenshotService(
        projectDir,
        runner: (executable, args) async =>
            ProcessResult(1, 2, '', 'no devices found'),
      );

      await expectLater(
        service.capture(),
        throwsA(
          isA<ScreenshotException>().having(
            (e) => '$e',
            'message',
            contains('no devices found'),
          ),
        ),
      );
    });

    test('rejects traversal names when resolving saved files', () async {
      final service = ScreenshotService(projectDir);
      service.directory.createSync(recursive: true);
      File(p.join(service.directory.path, 'ok.png')).writeAsBytesSync([1]);
      File(p.join(projectDir.path, 'secret.png')).writeAsBytesSync([2]);

      expect(service.resolve('ok.png'), isNotNull);
      expect(service.resolve('../secret.png'), isNull);
      expect(service.resolve('nested/ok.png'), isNull);
    });

    test('lists screenshots newest first', () async {
      final service = ScreenshotService(projectDir);
      service.directory.createSync(recursive: true);
      final older = File(p.join(service.directory.path, 'a.png'))
        ..writeAsBytesSync([1]);
      older.setLastModifiedSync(
        DateTime.now().subtract(const Duration(hours: 1)),
      );
      File(p.join(service.directory.path, 'b.png')).writeAsBytesSync([1, 2]);

      final listed = service.list(urlPrefix: 'http://host:8088');
      expect(listed.map((e) => e['name']).toList(), ['b.png', 'a.png']);
      expect(listed.first['url'], 'http://host:8088/screenshots/b.png');
    });
  });
}
