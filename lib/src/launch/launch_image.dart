import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Largest icon or splash embedded in a manifest (decoded).
///
/// Bigger files stay on `iconUrl` / `splashUrl` so a manifest fetch stays
/// small enough for discovery.
const int kEmbeddedLaunchImageMaxBytes = 256 * 1024;

/// Icon or splash carried inside `/manifest.json` as base64.
///
/// [hash] is the content hash. Clients keep a cached copy and replace it
/// only when this hash changes.
class LaunchImagePayload {
  final String base64;
  final String hash;
  final Uint8List bytes;

  const LaunchImagePayload({
    required this.base64,
    required this.hash,
    required this.bytes,
  });
}

/// Encodes a raster image for the manifest, or null when it is empty,
/// not a raster image, or larger than [kEmbeddedLaunchImageMaxBytes].
LaunchImagePayload? embedLaunchImageBytes(List<int> bytes) {
  if (!isLaunchImage(bytes, maxBytes: kEmbeddedLaunchImageMaxBytes)) {
    return null;
  }
  final hash = sha256.convert(bytes).toString().substring(0, 16);
  return LaunchImagePayload(
    base64: base64Encode(bytes),
    hash: hash,
    bytes: bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
  );
}

/// Reads [file] and [embedLaunchImageBytes]. Never throws.
LaunchImagePayload? embedLaunchImageFile(File? file) {
  if (file == null) return null;
  try {
    if (!file.existsSync()) return null;
    return embedLaunchImageBytes(file.readAsBytesSync());
  } catch (_) {
    return null;
  }
}

/// Decodes a manifest `iconBase64` / `splashBase64` value.
///
/// Accepts raw base64 or a `data:image/...;base64,` URL. Returns null for
/// blank, corrupt, or non-raster payloads.
LaunchImagePayload? decodeLaunchImage(String? encoded) {
  if (encoded == null) return null;
  var raw = encoded.trim();
  if (raw.isEmpty) return null;
  final comma = raw.indexOf(',');
  if (raw.startsWith('data:') && comma != -1) {
    raw = raw.substring(comma + 1).trim();
  }
  try {
    return embedLaunchImageBytes(base64Decode(raw));
  } catch (_) {
    return null;
  }
}

/// True for a PNG, JPEG, GIF, or WebP body that is not an SVG.
bool isLaunchImage(
  List<int> bytes, {
  String? contentType,
  int maxBytes = 4 * 1024 * 1024,
}) {
  if (bytes.isEmpty || bytes.length > maxBytes) return false;
  final type = contentType?.toLowerCase() ?? '';
  if (type.contains('svg')) return false;
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return true;
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return true;
  }
  if (bytes.length >= 6 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38 &&
      (bytes[4] == 0x37 || bytes[4] == 0x39) &&
      bytes[5] == 0x61) {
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
