import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/runner/live_connection.dart';
import 'package:test/test.dart';

void main() {
  test('LiveConnection forwards agent_state to onAgentState', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final serverSub = server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add(jsonEncode({'type': 'set_verbose', 'enabled': false}));
      socket.add(
        jsonEncode({
          'type': 'agent_state',
          'working': true,
          'task': 'Fix the banner',
        }),
      );
      socket.add(
        jsonEncode({
          'type': 'agent_state',
          'working': false,
          'task': 'Fix the banner',
          'completed': true,
        }),
      );
    });

    final states = <(bool, String?, bool)>[];
    final gotBoth = Completer<void>();
    final connection = LiveConnection(
      serverUrl: 'http://127.0.0.1:${server.port}',
      autoReconnect: false,
      onAgentState: (working, task, {bool completed = false}) {
        states.add((working, task, completed));
        if (states.length == 2 && !gotBoth.isCompleted) gotBoth.complete();
      },
    );

    try {
      await connection.connect();
      await gotBoth.future.timeout(const Duration(seconds: 5));

      expect(states[0], (true, 'Fix the banner', false));
      expect(states[1], (false, 'Fix the banner', true));
    } finally {
      connection.disconnect();
      await serverSub.cancel();
      await server.close(force: true);
    }
  });
}
