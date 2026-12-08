/// "Agent is working" state for the dev server.
///
/// AI agents edit files in bursts. Reloading on every save can evaluate an
/// incomplete tree and surface errors the agent is about to fix. While a task
/// is marked working, the server defers file-change reloads and tells every
/// connected app to show an "Agent is working: `<task>`" banner. Finishing the
/// task clears the banner and flushes one reload for all deferred changes.
library;

/// A snapshot of the agent state, safe to serialize to JSON/WebSocket.
class AgentSnapshot {
  final bool working;
  final String? task;
  final DateTime? startedAt;

  const AgentSnapshot({
    required this.working,
    this.task,
    this.startedAt,
  });

  /// [completedTask] names the task on the terminal message: the control is
  /// already cleared by then, so the app needs it to say "Agent finished:
  /// `<task>`".
  Map<String, dynamic> toJson({bool? completed, String? completedTask}) => {
    'type': 'agent_state',
    'working': working,
    'task': working ? task : completedTask,
    'startedAt': startedAt?.toUtc().toIso8601String(),
    'completed': ?completed,
  };
}

/// Tracks the currently running agent task (at most one at a time).
class AgentControl {
  bool _working = false;
  String? _task;
  DateTime? _startedAt;

  bool get isWorking => _working;
  String? get task => _task;
  DateTime? get startedAt => _startedAt;

  AgentSnapshot get snapshot => AgentSnapshot(
    working: _working,
    task: _task,
    startedAt: _startedAt,
  );

  /// Marks a task as working. Re-starting while an earlier task is running
  /// replaces its name instead of queueing a second session.
  AgentSnapshot start(String? task) {
    final clean = task?.trim();
    _working = true;
    _task = (clean == null || clean.isEmpty) ? 'Agent task' : clean;
    _startedAt ??= DateTime.now();
    return snapshot;
  }

  /// Clears the working state and returns the task that just finished.
  String? finish() {
    final finishedTask = _task;
    _working = false;
    _task = null;
    _startedAt = null;
    return finishedTask;
  }
}
