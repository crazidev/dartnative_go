/// Richards OS task-dispatcher benchmark sourced directly from:
/// `dart-lang/sdk/benchmarks/Richards/dart/Richards.dart`
/// (originally by Martin Richards; V8/Dart port).
///
/// Exercises polymorphic virtual method dispatch, small OOP helper methods,
/// object field mutation, bitwise ops, and linked-list packet queues.
library;

import '../harness.dart';

class RichardsBench extends BenchCase {
  RichardsBench()
    : super(
        name: 'richards',
        category: BenchCategory.smallCalls,
        source: 'dart-lang/sdk/benchmarks/Richards/dart/Richards.dart',
        description:
            'V8/Dart SDK Richards OS scheduler (polymorphic OOP method dispatch)',
      );

  static const int dataSize = 4;
  static const int count = 1000;
  static const int expectedQueueCount = 2322;
  static const int expectedHoldCount = 928;

  static const int idIdle = 0;
  static const int idWorker = 1;
  static const int idHandlerA = 2;
  static const int idHandlerB = 3;
  static const int idDeviceA = 4;
  static const int idDeviceB = 5;
  static const int numberOfIds = 6;

  static const int kindDevice = 0;
  static const int kindWork = 1;

  @override
  int run() {
    final scheduler = _Scheduler();
    scheduler.addIdleTask(idIdle, 0, null, count);

    var queue = _Packet(null, idWorker, kindWork);
    queue = _Packet(queue, idWorker, kindWork);
    scheduler.addWorkerTask(idWorker, 1000, queue);

    queue = _Packet(null, idDeviceA, kindDevice);
    queue = _Packet(queue, idDeviceA, kindDevice);
    queue = _Packet(queue, idDeviceA, kindDevice);
    scheduler.addHandlerTask(idHandlerA, 2000, queue);

    queue = _Packet(null, idDeviceB, kindDevice);
    queue = _Packet(queue, idDeviceB, kindDevice);
    queue = _Packet(queue, idDeviceB, kindDevice);
    scheduler.addHandlerTask(idHandlerB, 3000, queue);

    scheduler.addDeviceTask(idDeviceA, 4000, null);
    scheduler.addDeviceTask(idDeviceB, 5000, null);

    scheduler.schedule();

    if (scheduler.queueCount != expectedQueueCount ||
        scheduler.holdCount != expectedHoldCount) {
      throw StateError(
        'Richards mismatch: queueCount=${scheduler.queueCount}, '
        'holdCount=${scheduler.holdCount}',
      );
    }
    return scheduler.queueCount * 10000 + scheduler.holdCount;
  }
}

class _Scheduler {
  int queueCount = 0;
  int holdCount = 0;
  _TaskControlBlock? currentTcb;
  int currentId = RichardsBench.idIdle;
  _TaskControlBlock? list;
  final List<_TaskControlBlock?> blocks = List<_TaskControlBlock?>.filled(
    RichardsBench.numberOfIds,
    null,
  );

  void addIdleTask(int id, int priority, _Packet? queue, int count) {
    addRunningTask(id, priority, queue, _IdleTask(this, 1, count));
  }

  void addWorkerTask(int id, int priority, _Packet? queue) {
    addTask(
      id,
      priority,
      queue,
      _WorkerTask(this, RichardsBench.idHandlerA, 0),
    );
  }

  void addHandlerTask(int id, int priority, _Packet? queue) {
    addTask(id, priority, queue, _HandlerTask(this));
  }

  void addDeviceTask(int id, int priority, _Packet? queue) {
    addTask(id, priority, queue, _DeviceTask(this));
  }

  void addRunningTask(int id, int priority, _Packet? queue, _Task task) {
    addTask(id, priority, queue, task);
    currentTcb!.setRunning();
  }

  void addTask(int id, int priority, _Packet? queue, _Task task) {
    currentTcb = _TaskControlBlock(list, id, priority, queue, task);
    list = currentTcb;
    blocks[id] = currentTcb;
  }

  void schedule() {
    currentTcb = list;
    while (currentTcb != null) {
      if (currentTcb!.isHeldOrSuspended()) {
        currentTcb = currentTcb!.link;
      } else {
        currentId = currentTcb!.id;
        currentTcb = currentTcb!.run();
      }
    }
  }

  _TaskControlBlock? release(int id) {
    final tcb = blocks[id];
    if (tcb == null) return tcb;
    tcb.markAsNotHeld();
    if (tcb.priority > currentTcb!.priority) return tcb;
    return currentTcb;
  }

  _TaskControlBlock? holdCurrent() {
    holdCount++;
    currentTcb!.markAsHeld();
    return currentTcb!.link;
  }

  _TaskControlBlock suspendCurrent() {
    currentTcb!.markAsSuspended();
    return currentTcb!;
  }

  _TaskControlBlock? queue(_Packet packet) {
    final t = blocks[packet.id];
    if (t == null) return t;
    queueCount++;
    packet.link = null;
    packet.id = currentId;
    return t.checkPriorityAdd(currentTcb!, packet);
  }
}

class _TaskControlBlock {
  _TaskControlBlock? link;
  int id;
  int priority;
  _Packet? queue;
  _Task task;
  int state;

  _TaskControlBlock(this.link, this.id, this.priority, this.queue, this.task)
    : state = queue == null ? stateSuspended : stateSuspendedRunnable;

  static const int stateRunning = 0;
  static const int stateRunnable = 1;
  static const int stateSuspended = 2;
  static const int stateHeld = 4;
  static const int stateSuspendedRunnable = stateSuspended | stateRunnable;
  static const int stateNotHeld = ~stateHeld;

  void setRunning() {
    state = stateRunning;
  }

  void markAsNotHeld() {
    state = state & stateNotHeld;
  }

  void markAsHeld() {
    state = state | stateHeld;
  }

  bool isHeldOrSuspended() {
    return (state & stateHeld) != 0 || (state == stateSuspended);
  }

  void markAsSuspended() {
    state = state | stateSuspended;
  }

  void markAsRunnable() {
    state = state | stateRunnable;
  }

  _TaskControlBlock? run() {
    _Packet? packet;
    if (state == stateSuspendedRunnable) {
      packet = queue;
      queue = packet!.link;
      state = queue == null ? stateRunning : stateRunnable;
    } else {
      packet = null;
    }
    return task.run(packet);
  }

  _TaskControlBlock checkPriorityAdd(_TaskControlBlock task, _Packet packet) {
    if (queue == null) {
      queue = packet;
      markAsRunnable();
      if (priority > task.priority) return this;
    } else {
      queue = packet.addTo(queue);
    }
    return task;
  }
}

abstract class _Task {
  _Scheduler scheduler;
  _Task(this.scheduler);
  _TaskControlBlock? run(_Packet? packet);
}

class _IdleTask extends _Task {
  int v1;
  int count;

  _IdleTask(super.scheduler, this.v1, this.count);

  @override
  _TaskControlBlock? run(_Packet? packet) {
    count--;
    if (count == 0) return scheduler.holdCurrent();
    if ((v1 & 1) == 0) {
      v1 = v1 >> 1;
      return scheduler.release(RichardsBench.idDeviceA);
    }
    v1 = (v1 >> 1) ^ 0xD008;
    return scheduler.release(RichardsBench.idDeviceB);
  }
}

class _DeviceTask extends _Task {
  _Packet? v1;

  _DeviceTask(super.scheduler);

  @override
  _TaskControlBlock? run(_Packet? packet) {
    if (packet == null) {
      if (v1 == null) return scheduler.suspendCurrent();
      final v = v1!;
      v1 = null;
      return scheduler.queue(v);
    }
    v1 = packet;
    return scheduler.holdCurrent();
  }
}

class _WorkerTask extends _Task {
  int v1;
  int v2;

  _WorkerTask(super.scheduler, this.v1, this.v2);

  @override
  _TaskControlBlock? run(_Packet? packet) {
    if (packet == null) {
      return scheduler.suspendCurrent();
    }
    if (v1 == RichardsBench.idHandlerA) {
      v1 = RichardsBench.idHandlerB;
    } else {
      v1 = RichardsBench.idHandlerA;
    }
    packet.id = v1;
    packet.a1 = 0;
    for (var i = 0; i < RichardsBench.dataSize; i++) {
      v2++;
      if (v2 > 26) v2 = 1;
      packet.a2[i] = v2;
    }
    return scheduler.queue(packet);
  }
}

class _HandlerTask extends _Task {
  _Packet? v1;
  _Packet? v2;

  _HandlerTask(super.scheduler);

  @override
  _TaskControlBlock? run(_Packet? packet) {
    if (packet != null) {
      if (packet.kind == RichardsBench.kindWork) {
        v1 = packet.addTo(v1);
      } else {
        v2 = packet.addTo(v2);
      }
    }
    if (v1 != null) {
      final count = v1!.a1;
      if (count < RichardsBench.dataSize) {
        if (v2 != null) {
          final v = v2!;
          v2 = v.link;
          v.a1 = v1!.a2[count];
          v1!.a1 = count + 1;
          return scheduler.queue(v);
        }
      } else {
        final v = v1!;
        v1 = v.link;
        return scheduler.queue(v);
      }
    }
    return scheduler.suspendCurrent();
  }
}

class _Packet {
  _Packet? link;
  int id;
  int kind;
  int a1 = 0;
  List<int> a2 = List<int>.filled(RichardsBench.dataSize, 0);

  _Packet(this.link, this.id, this.kind);

  _Packet addTo(_Packet? queue) {
    link = null;
    if (queue == null) return this;
    _Packet? peek;
    var next = queue;
    while ((peek = next.link) != null) {
      next = peek!;
    }
    next.link = this;
    return queue;
  }
}
