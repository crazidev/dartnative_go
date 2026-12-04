import 'dart:convert';

import 'package:tom_d4rt_ast/runtime.dart' as ast;

/// Decodes bundle bytes served as `/guest.ast`, mirroring the
/// auto-detection in `AstBundle.fromFile` (which we can't use — the bytes
/// arrive over HTTP, not disk).
///
/// - ZIP magic `PK\x03\x04` → [ast.AstBundle.fromZip] (what
///   `AstBundler` + `saveToFile`/`toZip` produce for `.ast` files).
/// - Gzip magic `\x1f\x8b` → [ast.AstBundle.fromBytes] (gzip JSON from
///   `toBytes()`, also used for delta patches).
/// - A leading `{` → plain JSON (an uncompressed bundle).
/// - Anything else → a descriptive [ast.ArgumentD4rtException].
///
/// The last case matters in practice: a deployment behind Vercel Deployment
/// Protection (or a misconfigured output directory) answers `/guest.ast` with
/// an HTML page and `200 OK`, and the old code handed those bytes to the gzip
/// decoder, producing the opaque `Invalid GZip Signature`. Naming the actual
/// payload turns a mystery crash into an actionable message.
///
/// Kept dependency-free (no `dartnative` import) so host-side tests can
/// run under plain `dart`, where `dart:ui` is unavailable.
ast.AstBundle decodeAstBundleBytes(List<int> bytes) {
  if (_isZip(bytes)) {
    return ast.AstBundle.fromZip(bytes);
  }
  if (_isGzip(bytes)) {
    return ast.AstBundle.fromBytes(bytes);
  }
  if (_looksLikeJson(bytes)) {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw ast.ArgumentD4rtException(
        'Invalid bundle JSON: expected an object, got ${decoded.runtimeType}',
      );
    }
    return ast.AstBundle.fromJson(decoded);
  }
  throw ast.ArgumentD4rtException(describeUnusableBundleBytes(bytes));
}

bool _isZip(List<int> bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x50 &&
    bytes[1] == 0x4B &&
    bytes[2] == 0x03 &&
    bytes[3] == 0x04;

bool _isGzip(List<int> bytes) =>
    bytes.length >= 2 && bytes[0] == 0x1F && bytes[1] == 0x8B;

bool _looksLikeJson(List<int> bytes) {
  for (final byte in bytes.take(64)) {
    // Skip UTF-8 BOM and whitespace before the first structural character.
    if (byte == 0xEF || byte == 0xBB || byte == 0xBF) continue;
    if (byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D) continue;
    return byte == 0x7B; // '{'
  }
  return false;
}

/// Human-readable diagnosis for bytes that are not an AST bundle.
///
/// Names the likely cause (HTML error/auth page vs. an unknown payload) and
/// includes a short snippet so the failing response is identifiable from a
/// device log alone.
String describeUnusableBundleBytes(List<int> bytes) {
  if (bytes.isEmpty) {
    return 'Empty AST bundle response (0 bytes)';
  }
  final head = bytes.take(120).toList();
  final hex = head.take(8).map(_hex).join(' ');
  final text = _printablePrefix(head);

  if (text.trimLeft().toLowerCase().startsWith('<!doctype html') ||
      text.trimLeft().toLowerCase().startsWith('<html')) {
    return 'AST bundle response is an HTML page, not bundle bytes '
        '(first bytes: $hex). The host served an error or login page — check '
        'Vercel Deployment Protection (preview URLs require authentication) '
        'and that the output directory contains guest.ast.\n'
        'Body: ${_snippet(text)}';
  }
  if (text.trimLeft().startsWith('<')) {
    return 'AST bundle response is markup, not bundle bytes '
        '(first bytes: $hex).\nBody: ${_snippet(text)}';
  }
  return 'Unrecognized AST bundle bytes (first bytes: $hex, '
      'length: ${bytes.length}). Expected a ZIP (PK\\x03\\x04), gzip '
      '(\\x1f\\x8b) or JSON payload.\nBody: ${_snippet(text)}';
}

String _hex(int byte) => byte.toRadixString(16).padLeft(2, '0');

String _printablePrefix(List<int> bytes) {
  final buffer = StringBuffer();
  for (final byte in bytes) {
    buffer.write(
      byte >= 0x20 && byte < 0x7F ? String.fromCharCode(byte) : '.',
    );
  }
  return buffer.toString();
}

String _snippet(String text) {
  final trimmed = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (trimmed.isEmpty) return '(binary)';
  return trimmed.length <= 100 ? trimmed : '${trimmed.substring(0, 100)}…';
}

/// Resolves the module URI to execute.
///
/// [requested] is an explicit override (module URI, e.g. `lib/main.dart`).
/// Falls back to the bundle's own [ast.AstBundle.entryPointUri] when absent or
/// unknown — the manifest once sent the *function* name `"main"` here, which
/// is never a module key. Returns the effective entry URI.
String resolveBundleEntry(ast.AstBundle bundle, String? requested) {
  if (requested != null && bundle.modules.containsKey(requested)) {
    return requested;
  }
  return bundle.entryPointUri;
}
