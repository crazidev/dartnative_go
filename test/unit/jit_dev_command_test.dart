import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/cli/commands/command_line.dart';
import 'package:dartnative_go/src/cli/commands/jit_dev_command.dart';
import 'package:dartnative_go/src/cli/diagnostics/dn_device.dart';
import 'package:test/test.dart';

void main() {
  group('formatJitLaunchBanner', () {
    test('mentions network attach and no bridges', () {
      final text = formatJitLaunchBanner(
        device: const DnDevice(
          id: 'sim-1',
          name: 'iPhone 17 Pro',
          platform: 'ios',
          isSimulator: true,
        ),
        projectDir: Directory('/tmp/app'),
        host: '192.168.1.10',
        unsupportedPlugins: const ['native_camera'],
      );
      expect(text, contains('[JIT]'));
      expect(text, contains('no Go bridges'));
      expect(text, contains('network'));
      expect(text, contains('native_camera'));
      expect(text, contains('192.168.1.10'));
    });
  });

  group('runJitDevCommand', () {
    test('fails clearly when dn is missing', () async {
      final messages = <String>[];
      final errors = StringBuffer();
      final code = await runJitDevCommand(
        DartGoCommandLine.parse(['run'], currentDir: Directory.systemTemp),
        runProcess: (executable, args) async {
          if (executable == 'which' || executable == 'where') {
            return ProcessResult(0, 1, '', 'not found');
          }
          return ProcessResult(0, 1, '', '');
        },
        log: messages.add,
        stderrOverride: _BufferSink(errors),
      );
      expect(code, 1);
      expect(errors.toString(), contains('`dn` was not found'));
    });

    test('launches dn run on the preferred simulator', () async {
      final launched = <List<String>>[];
      final code = await runJitDevCommand(
        DartGoCommandLine.parse(
          ['run', '--dn=/fake/dn', '--device=sim-1', '--host=10.0.0.2'],
          currentDir: Directory.systemTemp,
        ),
        runProcess: (executable, args) async {
          if (args.isNotEmpty && args.first == 'devices') {
            return ProcessResult(
              0,
              0,
              jsonEncode([
                {
                  'id': 'sim-1',
                  'name': 'iPhone 17 Pro',
                  'platform': 'ios',
                  'emulator': true,
                  'isAvailable': true,
                },
              ]),
              '',
            );
          }
          return ProcessResult(0, 0, '', '');
        },
        startProcess:
            (
              executable,
              args, {
              String? workingDirectory,
              bool runInShell = false,
            }) async {
              launched.add([executable, ...args]);
              return _FakeProcess(0);
            },
        log: (_) {},
        stdoutOverride: _BufferSink(StringBuffer()),
        stderrOverride: _BufferSink(StringBuffer()),
      );
      expect(code, 0);
      expect(launched, hasLength(1));
      expect(launched.single[0], '/fake/dn');
      expect(launched.single, containsAllInOrder(['run', '-d', 'sim-1']));
      expect(
        launched.single,
        contains('--dart-define=DARTNATIVE_DEV_HOST=10.0.0.2'),
      );
    });
  });
}

class _BufferSink implements IOSink {
  _BufferSink(this.buffer);

  final StringBuffer buffer;

  @override
  Encoding encoding = utf8;

  @override
  void add(List<int> data) => buffer.write(utf8.decode(data));

  @override
  void write(Object? object) => buffer.write(object);

  @override
  void writeAll(Iterable objects, [String separator = '']) =>
      buffer.writeAll(objects, separator);

  @override
  void writeln([Object? object = '']) => buffer.writeln(object);

  @override
  void writeCharCode(int charCode) => buffer.writeCharCode(charCode);

  @override
  Future addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      add(chunk);
    }
  }

  @override
  Future flush() async {}

  @override
  Future close() async {}

  @override
  Future get done => Future.value();
}

class _FakeProcess implements Process {
  _FakeProcess(this._exitCode);

  final int _exitCode;

  @override
  Stream<List<int>> get stdout => const Stream.empty();

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  IOSink get stdin => _BufferSink(StringBuffer());

  @override
  Future<int> get exitCode async => _exitCode;

  @override
  int get pid => 1;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}
