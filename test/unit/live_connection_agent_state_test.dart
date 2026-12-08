import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartnative_go/src/runner/live_connection.dart';
import 'package:test/test.dart';

void main() {
  test('LiveConnection forwards agent_state and notify messages', () async {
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
      socket.add(
        jsonEncode({
          'type': 'notify',
          'id': 'n1',
          'title': 'Build finished',
          'body': 'Checkout screen is fixed',
          'level': 'info',
        }),
      );
    });

    final states = <(bool, String?, bool)>[];
    final notifications = <RemoteNotification>[];
    final gotAll = Completer<void>();
    void maybeDone() {
      if (states.length == 2 && notifications.length == 1) {
        if (!gotAll.isCompleted) gotAll.complete();
      }
    }

    final connection = LiveConnection(
      serverUrl: 'http://127.0.0.1:${server.port}',
      autoReconnect: false,
      onAgentState: (working, task, {bool completed = false}) {
        states.add((working, task, completed));
        maybeDone();
      },
      onNotification: (notification) {
        notifications.add(notification);
        maybeDone();
      },
    );

    try {
      await connection.connect();
      await gotAll.future.timeout(const Duration(seconds: 5));

      expect(states[0], (true, 'Fix the banner', false));
      expect(states[1], (false, 'Fix the banner', true));
      expect(notifications.single.id, 'n1');
      expect(notifications.single.title, 'Build finished');
      expect(notifications.single.body, 'Checkout screen is fixed');
      expect(notifications.single.level, 'info');
    } finally {
      connection.disconnect();
      await serverSub.cancel();
      await server.close(force: true);
    }
  });

  test(
    'LiveConnection handles screenshot_request and replies with screenshot_response',
    () async {
      final receivedByServer = <Map<String, dynamic>>[];
      final gotResponses = Completer<void>();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final serverSub = server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.listen((raw) {
          final msg = jsonDecode(raw as String) as Map<String, dynamic>;
          if (msg['type'] == 'screenshot_response') {
            receivedByServer.add(msg);
            if (receivedByServer.length == 2 && !gotResponses.isCompleted) {
              gotResponses.complete();
            }
          }
        });
        socket.add(
          jsonEncode({'type': 'screenshot_request', 'requestId': 'req-ok'}),
        );
        socket.add(
          jsonEncode({'type': 'screenshot_request', 'requestId': 'req-deny'}),
        );
      });

      late final LiveConnection connection;
      connection = LiveConnection(
        serverUrl: 'http://127.0.0.1:${server.port}',
        autoReconnect: false,
        onScreenshotRequest: (requestId) {
          if (requestId == 'req-ok') {
            connection.sendScreenshotResponse(
              requestId,
              ok: true,
              pngBase64: 'iVBORw==',
              width: 390,
              height: 844,
            );
          } else {
            connection.sendScreenshotResponse(
              requestId,
              ok: false,
              error: 'screenshot_disabled',
              message: 'Screenshots are disabled in Settings.',
            );
          }
        },
      );

      try {
        await connection.connect();
        await gotResponses.future.timeout(const Duration(seconds: 5));

        expect(receivedByServer, hasLength(2));
        expect(receivedByServer[0]['requestId'], 'req-ok');
        expect(receivedByServer[0]['ok'], isTrue);
        expect(receivedByServer[0]['pngBase64'], 'iVBORw==');
        expect(receivedByServer[0]['width'], 390);
        expect(receivedByServer[0]['height'], 844);

        expect(receivedByServer[1]['requestId'], 'req-deny');
        expect(receivedByServer[1]['ok'], isFalse);
        expect(receivedByServer[1]['error'], 'screenshot_disabled');
        expect(
          receivedByServer[1]['message'],
          'Screenshots are disabled in Settings.',
        );
      } finally {
        connection.disconnect();
        await serverSub.cancel();
        await server.close(force: true);
      }
    },
  );

  test('LiveConnection gates sendDeviceLog with canSendLogs', () async {
    final receivedLogs = <Map<String, dynamic>>[];
    final gotAllowedLog = Completer<void>();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final serverSub = server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((raw) {
        final msg = jsonDecode(raw as String) as Map<String, dynamic>;
        if (msg['type'] == 'log') {
          receivedLogs.add(msg);
          if (!gotAllowedLog.isCompleted) gotAllowedLog.complete();
        }
      });
    });

    var allowLogs = false;
    final connection = LiveConnection(
      serverUrl: 'http://127.0.0.1:${server.port}',
      autoReconnect: false,
      canSendLogs: () => allowLogs,
    );

    try {
      await connection.connect();
      connection.sendDeviceLog('blocked line', level: 'INFO');
      allowLogs = true;
      connection.sendDeviceLog('allowed line', level: 'WARN');

      await gotAllowedLog.future.timeout(const Duration(seconds: 5));
      expect(receivedLogs, hasLength(1));
      expect(receivedLogs.single['message'], 'allowed line');
      expect(receivedLogs.single['level'], 'WARN');
    } finally {
      connection.disconnect();
      await serverSub.cancel();
      await server.close(force: true);
    }
  });

  test('LiveConnection parses optional imageUrl and imageBase64 on notify', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final serverSub = server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add(
        jsonEncode({
          'type': 'notify',
          'id': 'n-plain',
          'title': 'Plain',
          'body': 'No image here',
        }),
      );
      socket.add(
        jsonEncode({
          'type': 'notify',
          'id': 'n-url',
          'title': 'With URL',
          'body': 'Preview ready',
          'imageUrl': 'https://example.com/preview.png',
        }),
      );
      socket.add(
        jsonEncode({
          'type': 'notify',
          'id': 'n-b64',
          'title': 'With Base64',
          'body': 'Inline preview',
          'imageBase64': 'data:image/png;base64,iVBORw==',
        }),
      );
      socket.add(
        jsonEncode({
          'type': 'notify',
          'id': 'n-blank',
          'title': 'Blank image fields',
          'body': 'Treated as absent',
          'imageUrl': '   ',
          'imageBase64': '',
        }),
      );
    });

    final notifications = <RemoteNotification>[];
    final gotAll = Completer<void>();
    final connection = LiveConnection(
      serverUrl: 'http://127.0.0.1:${server.port}',
      autoReconnect: false,
      onNotification: (notification) {
        notifications.add(notification);
        if (notifications.length == 4 && !gotAll.isCompleted) {
          gotAll.complete();
        }
      },
    );

    try {
      await connection.connect();
      await gotAll.future.timeout(const Duration(seconds: 5));

      expect(notifications[0].id, 'n-plain');
      expect(notifications[0].imageUrl, isNull);
      expect(notifications[0].imageBase64, isNull);
      expect(notifications[0].hasImage, isFalse);

      expect(notifications[1].id, 'n-url');
      expect(notifications[1].imageUrl, 'https://example.com/preview.png');
      expect(notifications[1].imageBase64, isNull);
      expect(notifications[1].hasImage, isTrue);

      expect(notifications[2].id, 'n-b64');
      expect(notifications[2].imageUrl, isNull);
      expect(notifications[2].imageBase64, 'data:image/png;base64,iVBORw==');
      expect(notifications[2].hasImage, isTrue);

      expect(notifications[3].id, 'n-blank');
      expect(notifications[3].imageUrl, isNull);
      expect(notifications[3].imageBase64, isNull);
      expect(notifications[3].hasImage, isFalse);
    } finally {
      connection.disconnect();
      await serverSub.cancel();
      await server.close(force: true);
    }
  });
}
