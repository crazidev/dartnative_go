import 'dart:io';

import 'package:dartnative_go/src/cli/commands/command_line.dart';
import 'package:dartnative_go/src/cli/commands/update_command.dart';
import 'package:dartnative_go/src/cli/commands/use_command.dart';
import 'package:test/test.dart';

void main() {
  group('runUpdateCommand', () {
    setUp(() {
      exitCode = 0;
    });

    test('uses dn install dngo -g when running from Dart VM and dn exists', () async {
      String? calledExe;
      List<String>? calledArgs;
      final cli = DartGoCommandLine.parse(['update']);

      await runUpdateCommand(
        cli,
        runningFromDartVm: true,
        hasExecutable: (exe) => exe == 'dn',
        runProcess: (exe, args) async {
          calledExe = exe;
          calledArgs = args;
          return 0;
        },
      );

      expect(calledExe, 'dn');
      expect(calledArgs, ['install', 'dngo', '-g']);
      expect(exitCode, 0);
    });

    test('propagates non-zero exit code from dn install dngo -g', () async {
      final cli = DartGoCommandLine.parse(['update', '--dn']);

      await runUpdateCommand(
        cli,
        runningFromDartVm: false,
        hasExecutable: (_) => false,
        runProcess: (_, _) async => 42,
      );

      expect(exitCode, 42);
    });

    test('rejects passing both --dn and --standalone', () async {
      final cli = DartGoCommandLine.parse(['update', '--dn', '--standalone']);

      await runUpdateCommand(cli);

      expect(exitCode, 2);
    });

    test('uses DngoVersionManager when --standalone is passed', () async {
      final tempDir = Directory.systemTemp.createTempSync('dngo_update_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final fakeManager = _FakeVersionManager(installDir: tempDir);
      final cli = DartGoCommandLine.parse([
        'update',
        '--standalone',
        '--version=1.2.3',
        '--force',
      ]);

      await runUpdateCommand(
        cli,
        runningFromDartVm: true,
        hasExecutable: (_) => true,
        versionManager: fakeManager,
      );

      expect(fakeManager.requestedVersion, '1.2.3');
      expect(fakeManager.forceUsed, isTrue);
      expect(exitCode, 0);
    });
  });
}

class _FakeVersionManager extends DngoVersionManager {
  _FakeVersionManager({required super.installDir});

  String? requestedVersion;
  bool? forceUsed;

  @override
  Future<DngoUseResult> use(
    String requestedVersion, {
    bool force = false,
  }) async {
    this.requestedVersion = requestedVersion;
    forceUsed = force;
    return DngoUseResult(
      tag: 'v$requestedVersion',
      binaryPath: File('${installDir.path}/versions/v$requestedVersion/dngo'),
      activeBinaryPath: File('${installDir.path}/bin/dngo'),
      reusedCache: false,
    );
  }
}
