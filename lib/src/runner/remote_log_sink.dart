import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Batches device logs and POSTs them to a static preview's `/api/logs`.
///
/// Used when there is no live WebSocket (Vercel / `dngo build preview` hosts),
/// so agents and humans can still read device output at `/logs?pin=…`.
class RemoteLogSink {
  RemoteLogSink({
    required String serverUrl,
    HttpClient? client,
    this.flushInterval = const Duration(milliseconds: 400),
    this.maxBatch = 40,
  }) : _serverUrl = normalizeServerUrl(serverUrl),
       _client = client ?? HttpClient() {
    _client.connectionTimeout = const Duration(seconds: 5);
    _client.idleTimeout = const Duration(seconds: 10);
  }

  /// Strips trailing slashes so sink identity compares stably.
  static String normalizeServerUrl(String url) {
    var value = url.trim();
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  final String _serverUrl;
  final HttpClient _client;
  final Duration flushInterval;
  final int maxBatch;

  final List<Map<String, dynamic>> _queue = [];
  Timer? _timer;
  bool _flushing = false;
  bool _disposed = false;
  bool _endpointMissing = false;

  String get serverUrl => _serverUrl;

  /// Enqueues one log line for the next flush.
  void enqueue(String message, {String level = 'INFO'}) {
    if (_disposed || _endpointMissing || _serverUrl.isEmpty) return;
    _queue.add({
      'level': level,
      'message': message,
      'timestamp': DateTime.now().toUtc().millisecondsSinceEpoch,
    });
    if (_queue.length >= maxBatch) {
      unawaited(flush());
      return;
    }
    _timer ??= Timer(flushInterval, () {
      _timer = null;
      unawaited(flush());
    });
  }

  /// Sends queued entries immediately.
  Future<void> flush() async {
    _timer?.cancel();
    _timer = null;
    if (_disposed || _flushing || _queue.isEmpty || _endpointMissing) return;
    _flushing = true;
    final batch = List<Map<String, dynamic>>.from(_queue);
    _queue.clear();
    try {
      final uri = Uri.parse('$_serverUrl/api/logs');
      final request = await _client.postUrl(uri);
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      request.headers.set('Access-Control-Request-Method', 'POST');
      request.add(utf8.encode(jsonEncode({'entries': batch})));
      final response = await request.close();
      await response.drain<void>();
      if (response.statusCode == HttpStatus.notFound) {
        _endpointMissing = true;
      }
    } catch (_) {
      // Preview hosts without `/api/logs` (or offline) must not crash logging.
      // Drop this batch; later lines still try until a hard 404.
    } finally {
      _flushing = false;
      if (_queue.isNotEmpty && !_disposed && !_endpointMissing) {
        _timer ??= Timer(flushInterval, () {
          _timer = null;
          unawaited(flush());
        });
      }
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    await flush();
    _client.close(force: true);
  }
}
