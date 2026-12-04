import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'http_support.dart';

/// Default 4-digit PIN for the preview `/logs` page and `/api/logs` reads.
///
/// Override with `DNGO_LOGS_PIN`. The PIN is required for GET / DELETE /
/// export; POSTs from the device are open so static previews can ingest
/// without embedding secrets in the app bundle.
const String kDefaultLogsPin = '2468';

/// Caps retained log lines so a chatty guest cannot fill the disk.
const int kPreviewLogsMaxEntries = 5000;

/// One device log line stored by a preview host.
class PreviewLogEntry {
  PreviewLogEntry({
    required this.id,
    required this.level,
    required this.message,
    required this.timestamp,
  });

  final int id;
  final String level;
  final String message;
  final int timestamp;

  Map<String, dynamic> toJson() => {
    'id': id,
    'level': level,
    'message': message,
    'timestamp': timestamp,
  };

  factory PreviewLogEntry.fromJson(Map<String, dynamic> json) {
    return PreviewLogEntry(
      id: (json['id'] as num?)?.toInt() ?? 0,
      level: (json['level'] ?? 'INFO').toString(),
      message: (json['message'] ?? '').toString(),
      timestamp:
          (json['timestamp'] as num?)?.toInt() ??
          DateTime.now().toUtc().millisecondsSinceEpoch,
    );
  }
}

/// Append-only JSONL log store for static preview hosts.
class PreviewLogsStore {
  PreviewLogsStore({Directory? root, String? pin, int? maxEntries})
    : pin = _normalizePin(pin ?? Platform.environment['DNGO_LOGS_PIN']),
      maxEntries = maxEntries ?? kPreviewLogsMaxEntries,
      _file = File(
        '${(root ?? Directory.systemTemp).path}'
        '${Platform.pathSeparator}.dngo-logs'
        '${Platform.pathSeparator}device-logs.jsonl',
      );

  final String pin;
  final int maxEntries;
  final File _file;
  final List<PreviewLogEntry> _entries = [];
  int _nextId = 1;
  bool _loaded = false;

  static String _normalizePin(String? value) {
    final raw = (value ?? '').trim();
    if (RegExp(r'^\d{4}$').hasMatch(raw)) return raw;
    return kDefaultLogsPin;
  }

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    if (!_file.existsSync()) return;
    try {
      final lines = await _file.readAsLines();
      for (final line in lines) {
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;
        final decoded = jsonDecode(trimmed);
        if (decoded is! Map) continue;
        final entry = PreviewLogEntry.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        _entries.add(entry);
        if (entry.id >= _nextId) _nextId = entry.id + 1;
      }
      _trim();
    } catch (_) {
      _entries.clear();
    }
  }

  void _trim() {
    if (_entries.length <= maxEntries) return;
    _entries.removeRange(0, _entries.length - maxEntries);
  }

  Future<void> _rewrite() async {
    await _file.parent.create(recursive: true);
    final sink = _file.openWrite();
    for (final entry in _entries) {
      sink.writeln(jsonEncode(entry.toJson()));
    }
    await sink.close();
  }

  Future<List<PreviewLogEntry>> append(List<PreviewLogEntry> incoming) async {
    await _ensureLoaded();
    final accepted = <PreviewLogEntry>[];
    for (final raw in incoming) {
      final entry = PreviewLogEntry(
        id: _nextId++,
        level: raw.level.isEmpty ? 'INFO' : raw.level,
        message: raw.message,
        timestamp: raw.timestamp,
      );
      _entries.add(entry);
      accepted.add(entry);
    }
    _trim();
    await _file.parent.create(recursive: true);
    final sink = _file.openWrite(mode: FileMode.append);
    for (final entry in accepted) {
      sink.writeln(jsonEncode(entry.toJson()));
    }
    await sink.close();
    // Rewrite when trimming dropped older lines so the file stays bounded.
    if (_entries.length == maxEntries && accepted.isNotEmpty) {
      await _rewrite();
    }
    return accepted;
  }

  Future<List<PreviewLogEntry>> list({int? sinceId}) async {
    await _ensureLoaded();
    if (sinceId == null) return List.unmodifiable(_entries);
    return List.unmodifiable(
      _entries.where((entry) => entry.id > sinceId),
    );
  }

  Future<void> clear() async {
    await _ensureLoaded();
    _entries.clear();
    if (_file.existsSync()) {
      await _file.writeAsString('');
    }
  }

  bool checkPin(String? candidate) {
    final value = (candidate ?? '').trim();
    return value == pin;
  }
}

/// Parses ingest payloads from the device (`{entries:[…]}` or a single entry).
List<PreviewLogEntry> parsePreviewLogPayload(Object? decoded) {
  final now = DateTime.now().toUtc().millisecondsSinceEpoch;
  if (decoded is List) {
    return [
      for (final item in decoded)
        if (item is Map)
          PreviewLogEntry(
            id: 0,
            level: (item['level'] ?? 'INFO').toString(),
            message: (item['message'] ?? item['msg'] ?? '').toString(),
            timestamp: (item['timestamp'] as num?)?.toInt() ?? now,
          ),
    ].where((e) => e.message.isNotEmpty).toList();
  }
  if (decoded is! Map) return const [];
  final map = Map<String, dynamic>.from(decoded);
  final entries = map['entries'];
  if (entries is List) {
    return parsePreviewLogPayload(entries);
  }
  final message = (map['message'] ?? map['msg'] ?? '').toString();
  if (message.isEmpty) return const [];
  return [
    PreviewLogEntry(
      id: 0,
      level: (map['level'] ?? 'INFO').toString(),
      message: message,
      timestamp: (map['timestamp'] as num?)?.toInt() ?? now,
    ),
  ];
}

String? readLogsPin(HttpRequest request) {
  final header = request.headers.value('x-dngo-logs-pin');
  if (header != null && header.trim().isNotEmpty) return header.trim();
  final query = request.uri.queryParameters['pin'];
  if (query != null && query.trim().isNotEmpty) return query.trim();
  return null;
}

/// Handles `/api/logs` for [PreviewBundleServer] and tests.
Future<bool> handlePreviewLogsApi(
  HttpRequest request,
  PreviewLogsStore store,
) async {
  final path = request.uri.path;
  if (path != '/api/logs' && path != '/api/logs/') return false;

  if (request.method == 'OPTIONS') {
    request.response
      ..statusCode = HttpStatus.noContent
      ..headers.add('Access-Control-Allow-Origin', '*')
      ..headers.add(
        'Access-Control-Allow-Methods',
        'GET, POST, DELETE, OPTIONS',
      )
      ..headers.add(
        'Access-Control-Allow-Headers',
        'Content-Type, X-Dngo-Logs-Pin',
      )
      ..headers.add('Access-Control-Max-Age', '86400');
    await request.response.close();
    return true;
  }

  if (request.method == 'POST') {
    final body = await utf8.decoder.bind(request).join();
    Object? decoded;
    try {
      decoded = body.isEmpty ? <String, dynamic>{} : jsonDecode(body);
    } catch (error) {
      sendText(request, HttpStatus.badRequest, 'Invalid JSON: $error');
      return true;
    }
    final parsed = parsePreviewLogPayload(decoded);
    if (parsed.isEmpty) {
      sendJson(request, {'ok': true, 'accepted': 0, 'entries': []});
      return true;
    }
    final accepted = await store.append(parsed);
    sendJson(request, {
      'ok': true,
      'accepted': accepted.length,
      'entries': [for (final e in accepted) e.toJson()],
    });
    return true;
  }

  if (!store.checkPin(readLogsPin(request))) {
    sendText(request, HttpStatus.unauthorized, 'Invalid or missing PIN');
    return true;
  }

  if (request.method == 'DELETE') {
    await store.clear();
    sendJson(request, {'ok': true, 'cleared': true});
    return true;
  }

  if (request.method == 'GET' || request.method == 'HEAD') {
    final sinceRaw = request.uri.queryParameters['since'];
    final sinceId = int.tryParse(sinceRaw ?? '');
    final entries = await store.list(sinceId: sinceId);
    final format = (request.uri.queryParameters['format'] ?? 'json')
        .toLowerCase();
    if (format == 'txt' || format == 'text') {
      final text = entries
          .map((e) {
            final time = DateTime.fromMillisecondsSinceEpoch(
              e.timestamp,
              isUtc: true,
            ).toIso8601String();
            return '[$time] [${e.level}] ${e.message}';
          })
          .join('\n');
      final payload = text.isEmpty ? '' : '$text\n';
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType('text', 'plain', charset: 'utf-8')
        ..headers.add('Access-Control-Allow-Origin', '*')
        ..headers.add('Cache-Control', 'no-store')
        ..headers.add(
          'Content-Disposition',
          'attachment; filename="dngo-device-logs.txt"',
        )
        ..write(request.method == 'HEAD' ? '' : payload);
      await request.response.close();
      return true;
    }

    sendJson(request, {
      'ok': true,
      'count': entries.length,
      'entries': [for (final e in entries) e.toJson()],
    });
    return true;
  }

  sendText(request, HttpStatus.methodNotAllowed, 'Method not allowed');
  return true;
}
