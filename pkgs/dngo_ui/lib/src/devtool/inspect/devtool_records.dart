import 'dart:convert';
import 'dart:typed_data';

/// How many header rows the detail view shows before "View all".
const int devToolHeaderPreviewCount = 5;

/// How many body lines the detail view shows before "View all".
const int devToolBodyPreviewLines = 10;

enum DevToolBodyKind { empty, text, json, form, multipart, image, font, binary }

enum DevToolLogLevel { debug, info, warning, error }

/// Whether a call is an API request or a fetched asset.
enum NetworkKindFilter { all, requests, assets }

/// Status chip. [any] leaves the status alone.
enum NetworkStatusFilter { any, success, failed, active }

/// List order. Date uses [DevToolNetworkCall.startedAt]. Size is both sides.
enum NetworkSort { newest, oldest, largest, smallest }

/// One header. Order is the order captured on the wire.
class DevToolHeader {
  final String name;
  final String value;

  const DevToolHeader(this.name, this.value);
}

/// A query or form field. Duplicates are kept.
class DevToolField {
  final String name;
  final String value;

  const DevToolField(this.name, this.value);
}

/// One part of a `multipart/form-data` body.
class DevToolBodyPart {
  final String name;
  final String? filename;
  final String? contentType;
  final DevToolBodyKind kind;
  final String? text;
  final Uint8List? bytes;
  final DevToolFontInfo? font;

  const DevToolBodyPart({
    required this.name,
    required this.kind,
    this.filename,
    this.contentType,
    this.text,
    this.bytes,
    this.font,
  });

  int get byteLength {
    if (bytes != null) return bytes!.length;
    if (text == null) return 0;
    return utf8.encode(text!).length;
  }
}

/// Family and face read from a font file. The specimen is drawn by the UI.
class DevToolFontInfo {
  final String format;
  final String? family;
  final String? subfamily;
  final String? fullName;
  final int? glyphCount;

  const DevToolFontInfo({
    required this.format,
    this.family,
    this.subfamily,
    this.fullName,
    this.glyphCount,
  });
}

/// Request or response message. [kind] is detected from the type and bytes.
class DevToolHttpMessage {
  final List<DevToolHeader> headers;
  final List<DevToolField> query;
  final String? contentType;
  final DevToolBodyKind kind;
  final String? text;
  final Uint8List? bytes;
  final List<DevToolField> fields;
  final List<DevToolBodyPart> parts;
  final DevToolFontInfo? font;

  const DevToolHttpMessage({
    required this.headers,
    required this.query,
    required this.contentType,
    required this.kind,
    this.text,
    this.bytes,
    this.fields = const [],
    this.parts = const [],
    this.font,
  });

  int get byteLength {
    if (bytes != null) return bytes!.length;
    if (text == null) return 0;
    return utf8.encode(text!).length;
  }

  /// Pretty JSON when [kind] is json, otherwise the raw text.
  String? get displayText {
    if (text == null) return null;
    if (kind != DevToolBodyKind.json) return text;
    try {
      return prettyJson(text!);
    } catch (_) {
      return text;
    }
  }
}

/// One captured exchange. [response] is null when the call failed.
class DevToolNetworkCall {
  final String id;
  final String method;
  final String url;
  final int? status;
  final Duration? duration;
  final DateTime startedAt;
  final DevToolHttpMessage request;
  final DevToolHttpMessage? response;
  final String? error;

  const DevToolNetworkCall({
    required this.id,
    required this.method,
    required this.url,
    required this.startedAt,
    required this.request,
    this.status,
    this.duration,
    this.response,
    this.error,
  });
}

/// One host or guest log line.
class DevToolLogEntry {
  final DateTime time;
  final DevToolLogLevel level;
  final String message;
  final String? stack;

  const DevToolLogEntry({
    required this.time,
    required this.level,
    required this.message,
    this.stack,
  });
}

/// A slice of text for the collapsed body preview.
class DevToolTextWindow {
  final String visible;
  final bool hasMore;

  const DevToolTextWindow(this.visible, this.hasMore);
}

DevToolHttpMessage describeHttpMessage({
  List<DevToolHeader> headers = const [],
  List<DevToolField> query = const [],
  Uint8List? bytes,
  String? text,
}) {
  final contentType = headerValue(headers, 'content-type');
  final rawText = text ?? _tryUtf8(bytes);
  final kind = classifyBody(
    contentType: contentType,
    bytes: bytes,
    text: rawText,
  );
  final fields = kind == DevToolBodyKind.form
      ? parseFormBody(rawText ?? '')
      : const <DevToolField>[];
  final parts = kind == DevToolBodyKind.multipart && bytes != null
      ? parseMultipart(bytes, contentType)
      : const <DevToolBodyPart>[];
  final font = kind == DevToolBodyKind.font && bytes != null
      ? parseFont(bytes)
      : null;
  return DevToolHttpMessage(
    headers: headers,
    query: query,
    contentType: contentType,
    kind: kind,
    text: rawText,
    bytes: bytes,
    fields: fields,
    parts: parts,
    font: font,
  );
}

String? headerValue(List<DevToolHeader> headers, String name) {
  final needle = name.toLowerCase();
  for (final header in headers) {
    if (header.name.toLowerCase() == needle) return header.value;
  }
  return null;
}

bool isSensitiveHeader(String name) {
  switch (name.toLowerCase()) {
    case 'authorization':
    case 'cookie':
    case 'set-cookie':
      return true;
    default:
      return false;
  }
}

/// Leaves the last four characters visible when the value is long enough.
String maskHeaderValue(String value) {
  if (value.length <= 4) return '••••';
  return '••••${value.substring(value.length - 4)}';
}

DevToolBodyKind classifyBody({
  String? contentType,
  Uint8List? bytes,
  String? text,
}) {
  final type = contentType?.toLowerCase() ?? '';
  final payload = text?.trim() ?? '';
  if (bytes == null && payload.isEmpty && !type.contains('multipart/')) {
    return DevToolBodyKind.empty;
  }
  if (type.startsWith('image/') || isImageBytes(bytes)) {
    return DevToolBodyKind.image;
  }
  if (_isFontType(type) || isFontBytes(bytes)) {
    return DevToolBodyKind.font;
  }
  if (type.contains('multipart/form-data')) return DevToolBodyKind.multipart;
  if (type.contains('application/x-www-form-urlencoded')) {
    return DevToolBodyKind.form;
  }
  final asText = payload.isNotEmpty ? payload : _tryUtf8(bytes)?.trim();
  if (_isJsonText(asText)) return DevToolBodyKind.json;
  if (type.contains('json')) return DevToolBodyKind.text;
  if (bytes != null && asText == null) return DevToolBodyKind.binary;
  if (asText == null || asText.isEmpty) return DevToolBodyKind.empty;
  return DevToolBodyKind.text;
}

bool isImageBytes(Uint8List? bytes) {
  if (bytes == null || bytes.length < 4) return false;
  if (bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return true;
  }
  if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return true;
  if (bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38) {
    return true;
  }
  if (bytes.length >= 12 &&
      bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return true;
  }
  return false;
}

bool isFontBytes(Uint8List? bytes) => fontFormat(bytes) != null;

String? fontFormat(Uint8List? bytes) {
  if (bytes == null || bytes.length < 4) return null;
  if (bytes[0] == 0x00 &&
      bytes[1] == 0x01 &&
      bytes[2] == 0x00 &&
      bytes[3] == 0x00) {
    return 'TTF';
  }
  if (bytes[0] == 0x4F &&
      bytes[1] == 0x54 &&
      bytes[2] == 0x54 &&
      bytes[3] == 0x4F) {
    return 'OTF';
  }
  if (bytes[0] == 0x74 &&
      bytes[1] == 0x72 &&
      bytes[2] == 0x75 &&
      bytes[3] == 0x65) {
    return 'TTF';
  }
  if (bytes[0] == 0x77 &&
      bytes[1] == 0x4F &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46) {
    return 'WOFF';
  }
  if (bytes[0] == 0x77 &&
      bytes[1] == 0x4F &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x32) {
    return 'WOFF2';
  }
  return null;
}

bool _isFontType(String type) {
  return type.contains('font/') ||
      type.contains('font-sfnt') ||
      type.contains('font-woff') ||
      type.contains('x-font');
}

bool _isJsonText(String? text) {
  if (text == null) return false;
  final trimmed = text.trim();
  if (trimmed.isEmpty) return false;
  final start = trimmed.codeUnitAt(0);
  if (start != 0x7B && start != 0x5B) return false;
  try {
    jsonDecode(trimmed);
    return true;
  } catch (_) {
    return false;
  }
}

String? _tryUtf8(Uint8List? bytes) {
  if (bytes == null || bytes.isEmpty) return null;
  try {
    return utf8.decode(bytes);
  } catch (_) {
    return null;
  }
}

String prettyJson(String raw) {
  final decoded = jsonDecode(raw);
  return const JsonEncoder.withIndent('  ').convert(decoded);
}

DevToolTextWindow windowText(
  String text, {
  required int maxLines,
  required bool expanded,
}) {
  final lines = text.split('\n');
  final hasMore = lines.length > maxLines;
  final visible = !hasMore || expanded ? text : lines.take(maxLines).join('\n');
  return DevToolTextWindow(visible, hasMore);
}

/// Query pairs from [url], in order, including repeated keys.
List<DevToolField> parseQuery(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasQuery) return const [];
  return parseFormBody(uri.query);
}

List<DevToolField> parseFormBody(String body) {
  if (body.isEmpty) return const [];
  final fields = <DevToolField>[];
  for (final part in body.split('&')) {
    if (part.isEmpty) continue;
    final eq = part.indexOf('=');
    if (eq < 0) {
      fields.add(DevToolField(_decodeQuery(part), ''));
    } else {
      fields.add(
        DevToolField(
          _decodeQuery(part.substring(0, eq)),
          _decodeQuery(part.substring(eq + 1)),
        ),
      );
    }
  }
  return fields;
}

String _decodeQuery(String value) {
  try {
    return Uri.decodeQueryComponent(value);
  } catch (_) {
    return value;
  }
}

String? multipartBoundary(String? contentType) {
  if (contentType == null) return null;
  final match = RegExp(
    r'boundary="?([^";]+)"?',
    caseSensitive: false,
  ).firstMatch(contentType);
  return match?.group(1);
}

List<DevToolBodyPart> parseMultipart(Uint8List bytes, String? contentType) {
  final boundary = multipartBoundary(contentType);
  if (boundary == null || boundary.isEmpty) return const [];
  final marker = utf8.encode('--$boundary');
  final indexes = <int>[];
  for (var i = 0; i + marker.length <= bytes.length; i++) {
    if (_startsWith(bytes, i, marker)) indexes.add(i);
  }
  if (indexes.isEmpty) return const [];
  final parts = <DevToolBodyPart>[];
  for (var n = 0; n < indexes.length; n++) {
    final after = indexes[n] + marker.length;
    if (after + 1 < bytes.length &&
        bytes[after] == 0x2D &&
        bytes[after + 1] == 0x2D) {
      break;
    }
    final end = n + 1 < indexes.length ? indexes[n + 1] : bytes.length;
    if (after > end) continue;
    var slice = bytes.sublist(after, end);
    slice = _stripLeadingNewline(slice);
    slice = _stripTrailingNewline(slice);
    parts.add(_partFromSlice(slice));
  }
  return parts;
}

DevToolBodyPart _partFromSlice(Uint8List slice) {
  final split = _splitHeaders(slice);
  final headerText = split.$1;
  final body = split.$2;
  String? name = 'part';
  String? filename;
  String? contentType;
  for (final line in headerText.split(RegExp(r'\r\n|\n'))) {
    final colon = line.indexOf(':');
    if (colon < 0) continue;
    final key = line.substring(0, colon).trim().toLowerCase();
    final value = line.substring(colon + 1).trim();
    if (key == 'content-disposition') {
      name = _dispositionParam(value, 'name') ?? name;
      filename = _dispositionParam(value, 'filename');
    } else if (key == 'content-type') {
      contentType = value;
    }
  }
  final text = _tryUtf8(body);
  final kind = classifyBody(contentType: contentType, bytes: body, text: text);
  return DevToolBodyPart(
    name: name ?? 'part',
    filename: filename,
    contentType: contentType,
    kind: kind,
    text: kind == DevToolBodyKind.image || kind == DevToolBodyKind.font
        ? null
        : text,
    bytes: body,
    font: kind == DevToolBodyKind.font ? parseFont(body) : null,
  );
}

(String, Uint8List) _splitHeaders(Uint8List slice) {
  final crlf = [13, 10, 13, 10];
  final lf = [10, 10];
  var index = _indexOf(slice, crlf);
  var width = 4;
  if (index < 0) {
    index = _indexOf(slice, lf);
    width = 2;
  }
  if (index < 0) {
    return ('', slice);
  }
  final headers = latin1.decode(slice.sublist(0, index));
  return (headers, slice.sublist(index + width));
}

String? _dispositionParam(String header, String key) {
  final quoted = RegExp(
    '$key="([^"]*)"',
    caseSensitive: false,
  ).firstMatch(header);
  if (quoted != null) return quoted.group(1);
  final bare = RegExp(
    '$key=([^;\\s]+)',
    caseSensitive: false,
  ).firstMatch(header);
  return bare?.group(1);
}

bool _startsWith(Uint8List bytes, int offset, List<int> marker) {
  if (offset + marker.length > bytes.length) return false;
  for (var i = 0; i < marker.length; i++) {
    if (bytes[offset + i] != marker[i]) return false;
  }
  return true;
}

int _indexOf(Uint8List bytes, List<int> marker) {
  for (var i = 0; i + marker.length <= bytes.length; i++) {
    if (_startsWith(bytes, i, marker)) return i;
  }
  return -1;
}

Uint8List _stripLeadingNewline(Uint8List bytes) {
  if (bytes.length >= 2 && bytes[0] == 13 && bytes[1] == 10) {
    return bytes.sublist(2);
  }
  if (bytes.isNotEmpty && bytes[0] == 10) return bytes.sublist(1);
  return bytes;
}

Uint8List _stripTrailingNewline(Uint8List bytes) {
  if (bytes.length >= 2 &&
      bytes[bytes.length - 2] == 13 &&
      bytes[bytes.length - 1] == 10) {
    return bytes.sublist(0, bytes.length - 2);
  }
  if (bytes.isNotEmpty && bytes.last == 10) {
    return bytes.sublist(0, bytes.length - 1);
  }
  return bytes;
}

/// Reads the name and maxp tables of a TrueType or OpenType file.
///
/// WOFF and WOFF2 are recognized by magic only. Their tables are compressed,
/// and the guest has no font loader, so the family is left empty.
DevToolFontInfo? parseFont(Uint8List bytes) {
  final format = fontFormat(bytes);
  if (format == null) return null;
  if (format == 'WOFF' || format == 'WOFF2') {
    return DevToolFontInfo(format: format);
  }
  if (bytes.length < 12) return DevToolFontInfo(format: format);
  final numTables = _u16(bytes, 4);
  if (numTables < 0 || 12 + numTables * 16 > bytes.length) {
    return DevToolFontInfo(format: format);
  }
  int? nameOffset;
  int? nameLength;
  int? maxpOffset;
  int? maxpLength;
  for (var i = 0; i < numTables; i++) {
    final record = 12 + i * 16;
    final tag = latin1.decode(bytes.sublist(record, record + 4));
    final offset = _u32(bytes, record + 8);
    final length = _u32(bytes, record + 12);
    if (tag == 'name') {
      nameOffset = offset;
      nameLength = length;
    } else if (tag == 'maxp') {
      maxpOffset = offset;
      maxpLength = length;
    }
  }
  final names = nameOffset == null || nameLength == null
      ? const <int, String>{}
      : _readNameTable(bytes, nameOffset, nameLength);
  int? glyphs;
  if (maxpOffset != null &&
      maxpLength != null &&
      maxpLength >= 6 &&
      maxpOffset + 6 <= bytes.length) {
    glyphs = _u16(bytes, maxpOffset + 4);
  }
  return DevToolFontInfo(
    format: format,
    family: names[1],
    subfamily: names[2],
    fullName: names[4],
    glyphCount: glyphs,
  );
}

/// A tiny TrueType file whose name table carries [family] and [subfamily].
///
/// Used by the demo feed. It is not a drawable face: the inspector reads the
/// name table and draws the specimen with the UI font.
Uint8List buildTrueTypeFont({
  required String family,
  required String subfamily,
  int glyphCount = 128,
}) {
  final names = <int, String>{
    1: family,
    2: subfamily,
    4: '$family $subfamily',
    6: '${family.replaceAll(' ', '')}-$subfamily',
  };
  final nameTable = _buildNameTable(names);
  final maxp = Uint8List(32);
  final maxpView = ByteData.sublistView(maxp);
  maxpView.setUint32(0, 0x00010000);
  maxpView.setUint16(4, glyphCount);

  const numTables = 2;
  const directory = 12 + numTables * 16;
  final maxpOffset = directory;
  final nameOffset = maxpOffset + maxp.length;
  final out = Uint8List(nameOffset + nameTable.length);
  final view = ByteData.sublistView(out);
  view.setUint32(0, 0x00010000);
  view.setUint16(4, numTables);
  view.setUint16(6, 32);
  view.setUint16(8, 1);
  view.setUint16(10, 0);
  _writeTableRecord(out, 12, 'maxp', maxpOffset, maxp.length);
  _writeTableRecord(out, 28, 'name', nameOffset, nameTable.length);
  out.setRange(maxpOffset, maxpOffset + maxp.length, maxp);
  out.setRange(nameOffset, nameOffset + nameTable.length, nameTable);
  return out;
}

Uint8List _buildNameTable(Map<int, String> names) {
  final ids = names.keys.toList()..sort();
  final records = BytesBuilder();
  final strings = BytesBuilder();
  for (final id in ids) {
    final encoded = _utf16be(names[id]!);
    records.add(_u16Bytes(3));
    records.add(_u16Bytes(1));
    records.add(_u16Bytes(0x0409));
    records.add(_u16Bytes(id));
    records.add(_u16Bytes(encoded.length));
    records.add(_u16Bytes(strings.length));
    strings.add(encoded);
  }
  final recordBytes = records.toBytes();
  final out = BytesBuilder();
  out.add(_u16Bytes(0));
  out.add(_u16Bytes(ids.length));
  out.add(_u16Bytes(6 + recordBytes.length));
  out.add(recordBytes);
  out.add(strings.toBytes());
  return out.toBytes();
}

List<int> _utf16be(String value) {
  final units = value.codeUnits;
  final bytes = <int>[];
  for (final unit in units) {
    bytes.add((unit >> 8) & 0xFF);
    bytes.add(unit & 0xFF);
  }
  return bytes;
}

List<int> _u16Bytes(int value) => [(value >> 8) & 0xFF, value & 0xFF];

void _writeTableRecord(
  Uint8List out,
  int offset,
  String tag,
  int tableOffset,
  int length,
) {
  final view = ByteData.sublistView(out);
  final codes = latin1.encode(tag);
  out.setRange(offset, offset + 4, codes);
  view.setUint32(offset + 4, 0);
  view.setUint32(offset + 8, tableOffset);
  view.setUint32(offset + 12, length);
}

Map<int, String> _readNameTable(Uint8List bytes, int offset, int length) {
  if (offset < 0 || length < 6 || offset + 6 > bytes.length) return const {};
  final count = _u16(bytes, offset + 2);
  final stringOffset = _u16(bytes, offset + 4);
  final best = <int, ({int score, String text})>{};
  for (var i = 0; i < count; i++) {
    final record = offset + 6 + i * 12;
    if (record + 12 > bytes.length || record + 12 > offset + length) break;
    final platform = _u16(bytes, record);
    final encoding = _u16(bytes, record + 2);
    final nameId = _u16(bytes, record + 6);
    final size = _u16(bytes, record + 8);
    final stringAt = _u16(bytes, record + 10);
    final start = offset + stringOffset + stringAt;
    if (size < 0 || start < 0 || start + size > bytes.length) continue;
    final text = _decodeName(bytes, start, size, platform, encoding);
    if (text == null || text.isEmpty) continue;
    final score = _nameScore(platform, encoding);
    final current = best[nameId];
    if (current == null || score > current.score) {
      best[nameId] = (score: score, text: text);
    }
  }
  return {for (final entry in best.entries) entry.key: entry.value.text};
}

int _nameScore(int platform, int encoding) {
  if (platform == 3 && (encoding == 1 || encoding == 10)) return 3;
  if (platform == 1 && encoding == 0) return 2;
  if (platform == 0) return 1;
  return 0;
}

String? _decodeName(
  Uint8List bytes,
  int start,
  int length,
  int platform,
  int encoding,
) {
  if (platform == 3 || platform == 0 || (platform == 1 && encoding == 1)) {
    if (length.isOdd) return null;
    final units = <int>[];
    for (var i = 0; i < length; i += 2) {
      units.add((bytes[start + i] << 8) | bytes[start + i + 1]);
    }
    return String.fromCharCodes(units);
  }
  return latin1.decode(bytes.sublist(start, start + length));
}

int _u16(Uint8List bytes, int offset) {
  if (offset < 0 || offset + 2 > bytes.length) return -1;
  return (bytes[offset] << 8) | bytes[offset + 1];
}

int _u32(Uint8List bytes, int offset) {
  if (offset < 0 || offset + 4 > bytes.length) return -1;
  return (bytes[offset] << 24) |
      (bytes[offset + 1] << 16) |
      (bytes[offset + 2] << 8) |
      bytes[offset + 3];
}

String formatDevToolTime(DateTime time) {
  final local = time.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
}

String formatDuration(Duration? duration) {
  if (duration == null) return '—';
  final ms = duration.inMilliseconds;
  if (ms < 1000) return '$ms ms';
  return '${(ms / 1000).toStringAsFixed(1)} s';
}

String formatByteSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String statusLabel(DevToolNetworkCall call) {
  if (call.status != null) return '${call.status}';
  return 'Failed';
}

String displayPath(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  if (uri.path.isEmpty) return '/';
  return uri.path;
}

String displayHost(String url) => Uri.tryParse(url)?.host ?? '';

String logCopyText(DevToolLogEntry entry) {
  final buffer = StringBuffer()
    ..writeln(entry.level.name.toUpperCase())
    ..writeln(formatDevToolTime(entry.time))
    ..writeln(entry.message);
  final stack = entry.stack;
  if (stack != null && stack.isNotEmpty) buffer.writeln(stack);
  return buffer.toString().trimRight();
}

/// `host:port`, using the scheme default when the URL omits a port.
String displayEndpoint(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host.isEmpty) return url;
  return '${uri.host}:${uri.port}';
}

/// Hour and minute in local time, matching a connection row.
String formatDevToolClock(DateTime time) {
  final local = time.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)}';
}

/// 1-based chronological index. The earliest call is 1.
int networkCallSequence(List<DevToolNetworkCall> calls, int index) {
  var older = 0;
  final call = calls[index];
  for (var i = 0; i < calls.length; i++) {
    if (i == index) continue;
    final compared = calls[i].startedAt.compareTo(call.startedAt);
    if (compared < 0 || (compared == 0 && i < index)) older++;
  }
  return older + 1;
}

bool networkCallIsActive(DevToolNetworkCall call) {
  return call.response == null && (call.error == null || call.error!.isEmpty);
}

bool networkCallIsFailed(DevToolNetworkCall call) {
  if (call.error != null && call.error!.isNotEmpty) return true;
  final status = call.status;
  return status != null && status >= 400;
}

bool _messageHasKind(DevToolHttpMessage? message, DevToolBodyKind kind) {
  if (message == null) return false;
  if (message.kind == kind) return true;
  for (final part in message.parts) {
    if (part.kind == kind) return true;
  }
  return false;
}

bool _callHasKind(DevToolNetworkCall call, DevToolBodyKind kind) {
  return _messageHasKind(call.request, kind) ||
      _messageHasKind(call.response, kind);
}

bool networkCallIsAsset(DevToolNetworkCall call) {
  return _callHasKind(call, DevToolBodyKind.image) ||
      _callHasKind(call, DevToolBodyKind.font);
}

bool networkCallMatchesKind(DevToolNetworkCall call, NetworkKindFilter kind) {
  switch (kind) {
    case NetworkKindFilter.all:
      return true;
    case NetworkKindFilter.requests:
      return !networkCallIsAsset(call);
    case NetworkKindFilter.assets:
      return networkCallIsAsset(call);
  }
}

bool networkCallMatchesStatus(
  DevToolNetworkCall call,
  NetworkStatusFilter status,
) {
  switch (status) {
    case NetworkStatusFilter.any:
      return true;
    case NetworkStatusFilter.success:
      final code = call.status;
      return code != null && code < 400 && !networkCallIsFailed(call);
    case NetworkStatusFilter.failed:
      return networkCallIsFailed(call);
    case NetworkStatusFilter.active:
      return networkCallIsActive(call);
  }
}

/// Request bytes plus response bytes. A missing response counts as zero.
int networkCallTransferSize(DevToolNetworkCall call) {
  return call.request.byteLength + (call.response?.byteLength ?? 0);
}

/// Negative when [a] should appear before [b].
int networkCallSortCompare(
  DevToolNetworkCall a,
  DevToolNetworkCall b,
  NetworkSort sort,
) {
  switch (sort) {
    case NetworkSort.newest:
      return b.startedAt.compareTo(a.startedAt);
    case NetworkSort.oldest:
      return a.startedAt.compareTo(b.startedAt);
    case NetworkSort.largest:
      return networkCallTransferSize(b).compareTo(networkCallTransferSize(a));
    case NetworkSort.smallest:
      return networkCallTransferSize(a).compareTo(networkCallTransferSize(b));
  }
}

bool networkCallMatchesHost(DevToolNetworkCall call, String? host) {
  if (host == null || host.isEmpty) return true;
  return displayHost(call.url).toLowerCase() == host.toLowerCase();
}

bool networkCallMatchesQuery(DevToolNetworkCall call, String query) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return true;
  final status = call.status?.toString() ?? '';
  final haystack =
      '${call.method} ${call.url} $status ${call.error ?? ''} ${displayHost(call.url)}'
          .toLowerCase();
  return haystack.contains(needle);
}

String bodyKindLabel(DevToolBodyKind kind) {
  switch (kind) {
    case DevToolBodyKind.empty:
      return 'Empty';
    case DevToolBodyKind.text:
      return 'Text';
    case DevToolBodyKind.json:
      return 'JSON';
    case DevToolBodyKind.form:
      return 'Form';
    case DevToolBodyKind.multipart:
      return 'Multipart';
    case DevToolBodyKind.image:
      return 'Image';
    case DevToolBodyKind.font:
      return 'Font';
    case DevToolBodyKind.binary:
      return 'Binary';
  }
}
