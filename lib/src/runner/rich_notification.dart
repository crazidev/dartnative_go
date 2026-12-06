import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

typedef _MallocNative = Pointer<Void> Function(IntPtr size);
typedef _MallocDart = Pointer<Void> Function(int size);
typedef _FreeNative = Void Function(Pointer<Void> ptr);
typedef _FreeDart = void Function(Pointer<Void> ptr);

typedef _ShowRichNotificationNative =
    Int32 Function(
      Pointer<Int8> idPtr,
      Pointer<Int8> titlePtr,
      Pointer<Int8> bodyPtr,
      Pointer<Uint8> imageBytes,
      Int32 imageLen,
      Pointer<Int8> extPtr,
    );
typedef _ShowRichNotificationDart =
    int Function(
      Pointer<Int8> idPtr,
      Pointer<Int8> titlePtr,
      Pointer<Int8> bodyPtr,
      Pointer<Uint8> imageBytes,
      int imageLen,
      Pointer<Int8> extPtr,
    );

/// Signature for injecting the native rich-notification call in unit tests.
typedef NativeRichNotificationShow =
    bool Function({
      required String id,
      required String title,
      required String body,
      required Uint8List imageBytes,
      required String extension,
    });

/// Signature for injecting HTTP image fetching in unit tests.
typedef RichNotificationHttpFetch = Future<Uint8List?> Function(Uri uri);

/// Displays native rich image notifications (e.g. iOS `UNNotificationAttachment`)
/// via the `dn_show_rich_notification` C hook exported by `AppDelegate.swift`.
class RichNotification {
  RichNotification._();

  static const Duration _httpTimeout = Duration(seconds: 10);
  static final RegExp _dataUriPrefix = RegExp(
    r'^data:image\/[^;]+;base64,',
    caseSensitive: false,
  );

  /// Optional test hook overriding the native FFI call.
  static NativeRichNotificationShow? nativeShowOverride;

  /// Optional test hook overriding HTTP image downloads.
  static RichNotificationHttpFetch? httpFetchOverride;

  /// Resolves image bytes from [imageBase64] or [imageUrl] (resolved against
  /// [serverUrl] when relative) and invokes the native rich notification hook.
  ///
  /// Returns `true` if the native notification was scheduled, or `false` if no
  /// image could be resolved or the native hook is unavailable/failed so the
  /// caller can fall back to `DartNativeNotifications.show(...)`.
  static Future<bool> show({
    required String id,
    required String title,
    required String body,
    String? imageUrl,
    String? imageBase64,
    String? serverUrl,
  }) async {
    final imageBytes = await resolveImageBytes(
      imageUrl: imageUrl,
      imageBase64: imageBase64,
      serverUrl: serverUrl,
    );
    if (imageBytes == null || imageBytes.isEmpty) {
      return false;
    }

    final ext = detectImageExtension(imageBytes);
    final override = nativeShowOverride;
    if (override != null) {
      try {
        return override(
          id: id,
          title: title,
          body: body,
          imageBytes: imageBytes,
          extension: ext,
        );
      } catch (_) {
        return false;
      }
    }

    return _showNative(
      id: id,
      title: title,
      body: body,
      imageBytes: imageBytes,
      extension: ext,
    );
  }

  /// Resolves raw image bytes from [imageBase64] (preferred) or [imageUrl].
  static Future<Uint8List?> resolveImageBytes({
    String? imageUrl,
    String? imageBase64,
    String? serverUrl,
  }) async {
    if (imageBase64 != null && imageBase64.trim().isNotEmpty) {
      final decoded = decodeBase64Image(imageBase64);
      if (decoded != null && decoded.isNotEmpty) {
        return decoded;
      }
    }

    if (imageUrl != null && imageUrl.trim().isNotEmpty) {
      final uri = resolveImageUri(imageUrl, serverUrl: serverUrl);
      if (uri == null) return null;
      final fetcher = httpFetchOverride ?? _defaultHttpFetch;
      try {
        final bytes = await fetcher(uri);
        if (bytes != null && bytes.isNotEmpty) {
          return bytes;
        }
      } catch (_) {
        return null;
      }
    }

    return null;
  }

  /// Decodes a base64 image string, stripping an optional
  /// `data:image/...;base64,` data-URI prefix and whitespace.
  static Uint8List? decodeBase64Image(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final stripped = trimmed.replaceFirst(_dataUriPrefix, '');
    final compact = stripped.replaceAll(RegExp(r'\s+'), '');
    if (compact.isEmpty) return null;
    try {
      final bytes = base64Decode(base64.normalize(compact));
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  /// Resolves [imageUrl] into an HTTP(S) [Uri], using [serverUrl] as the base
  /// when [imageUrl] is relative.
  static Uri? resolveImageUri(String imageUrl, {String? serverUrl}) {
    final trimmed = imageUrl.trim();
    if (trimmed.isEmpty) return null;
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null) return null;
    if (parsed.hasScheme) {
      return (parsed.scheme == 'http' || parsed.scheme == 'https')
          ? parsed
          : null;
    }
    if (serverUrl == null || serverUrl.trim().isEmpty) return null;
    final base = Uri.tryParse(serverUrl.trim());
    if (base == null || !base.hasScheme) return null;
    final resolved = base.resolveUri(parsed);
    return (resolved.scheme == 'http' || resolved.scheme == 'https')
        ? resolved
        : null;
  }

  /// Detects an image file extension from magic bytes, defaulting to `png`.
  static String detectImageExtension(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'jpg';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38) {
      return 'gif';
    }
    return 'png';
  }

  static Future<Uint8List?> _defaultHttpFetch(Uri uri) async {
    final client = HttpClient()..connectionTimeout = _httpTimeout;
    try {
      final request = await client.getUrl(uri).timeout(_httpTimeout);
      final response = await request.close().timeout(_httpTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(_httpTimeout)) {
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Pointer<Int8> _allocUtf8(String value, _MallocDart mallocFn) {
    final encoded = utf8.encode(value);
    final raw = mallocFn(encoded.length + 1);
    if (raw == nullptr) return nullptr;
    final bytes = raw.cast<Uint8>().asTypedList(encoded.length + 1);
    bytes.setAll(0, encoded);
    bytes[encoded.length] = 0;
    return raw.cast<Int8>();
  }

  static bool _showNative({
    required String id,
    required String title,
    required String body,
    required Uint8List imageBytes,
    required String extension,
  }) {
    if (!Platform.isIOS && !Platform.isMacOS) {
      return false;
    }
    try {
      final lib = DynamicLibrary.process();
      if (!lib.providesSymbol('dn_show_rich_notification')) {
        return false;
      }

      final mallocFn = lib.lookupFunction<_MallocNative, _MallocDart>('malloc');
      final freeFn = lib.lookupFunction<_FreeNative, _FreeDart>('free');
      final showFn = lib
          .lookupFunction<
            _ShowRichNotificationNative,
            _ShowRichNotificationDart
          >('dn_show_rich_notification');

      Pointer<Int8> idPtr = nullptr;
      Pointer<Int8> titlePtr = nullptr;
      Pointer<Int8> bodyPtr = nullptr;
      Pointer<Uint8> imagePtr = nullptr;
      Pointer<Int8> extPtr = nullptr;

      try {
        idPtr = _allocUtf8(id, mallocFn);
        titlePtr = _allocUtf8(title, mallocFn);
        bodyPtr = _allocUtf8(body, mallocFn);
        extPtr = _allocUtf8(extension, mallocFn);
        final rawImg = mallocFn(imageBytes.length);
        if (idPtr == nullptr ||
            titlePtr == nullptr ||
            bodyPtr == nullptr ||
            extPtr == nullptr ||
            rawImg == nullptr) {
          if (rawImg != nullptr) freeFn(rawImg);
          return false;
        }
        imagePtr = rawImg.cast<Uint8>();
        imagePtr.asTypedList(imageBytes.length).setAll(0, imageBytes);

        final ok = showFn(
          idPtr,
          titlePtr,
          bodyPtr,
          imagePtr,
          imageBytes.length,
          extPtr,
        );
        return ok == 1;
      } finally {
        if (idPtr != nullptr) freeFn(idPtr.cast<Void>());
        if (titlePtr != nullptr) freeFn(titlePtr.cast<Void>());
        if (bodyPtr != nullptr) freeFn(bodyPtr.cast<Void>());
        if (imagePtr != nullptr) freeFn(imagePtr.cast<Void>());
        if (extPtr != nullptr) freeFn(extPtr.cast<Void>());
      }
    } catch (_) {
      return false;
    }
  }
}
