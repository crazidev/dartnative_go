import 'package:dartnative_go/src/cli/server/agent_control.dart';
import 'package:test/test.dart';

void main() {
  group('AgentControl', () {
    test('starts idle', () {
      final agent = AgentControl();
      expect(agent.isWorking, isFalse);
      expect(agent.task, isNull);
      expect(agent.snapshot.toJson()['working'], isFalse);
    });

    test('start records the task and finish clears it', () {
      final agent = AgentControl();
      final started = agent.start('  Wire agent banner  ');

      expect(started.working, isTrue);
      expect(started.task, 'Wire agent banner');
      expect(agent.isWorking, isTrue);
      expect(agent.task, 'Wire agent banner');
      expect(agent.startedAt, isNotNull);

      final finished = agent.finish();
      expect(finished, 'Wire agent banner');
      expect(agent.isWorking, isFalse);
      expect(agent.task, isNull);
      expect(agent.startedAt, isNull);
    });

    test('blank task names fall back to a readable label', () {
      final agent = AgentControl();
      expect(agent.start('   ').task, 'Agent task');
      expect(agent.start(null).task, 'Agent task');
    });

    test('restarting keeps the original start time', () {
      final agent = AgentControl();
      agent.start('first');
      final startedAt = agent.startedAt;
      agent.start('second');

      expect(agent.task, 'second');
      expect(agent.startedAt, same(startedAt));
    });

    test('completion message keeps the finished task name', () {
      final agent = AgentControl()..start('Animate the note');
      final finished = agent.finish();

      final json = agent.snapshot.toJson(
        completed: true,
        completedTask: finished,
      );
      expect(json['working'], isFalse);
      expect(json['task'], 'Animate the note');
      expect(json['completed'], isTrue);
    });

    test('snapshot serializes completion state for the app', () {
      final agent = AgentControl()..start('Task');
      final json = agent.snapshot.toJson(completed: true);

      expect(json['type'], 'agent_state');
      expect(json['working'], isTrue);
      expect(json['task'], 'Task');
      expect(json['completed'], isTrue);
    });
  });
}
