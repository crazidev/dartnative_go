import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartnative/canvas.dart' as ui;
import 'package:dartnative/dartnative.dart';

/// A captured PNG screenshot of the app window.
class CapturedScreenshot {
  final Uint8List pngBytes;
  final int width;
  final int height;

  const CapturedScreenshot({
    required this.pngBytes,
    required this.width,
    required this.height,
  });

  String get pngBase64 => base64Encode(pngBytes);
}

/// Raised when a screenshot capture attempt fails on the device.
class ScreenshotCaptureException implements Exception {
  final String code;
  final String message;

  const ScreenshotCaptureException(this.code, this.message);

  @override
  String toString() => '$code: $message';
}

typedef _MallocNative = Pointer<Void> Function(IntPtr size);
typedef _MallocDart = Pointer<Void> Function(int size);
typedef _FreeNative = Void Function(Pointer<Void> ptr);
typedef _FreeDart = void Function(Pointer<Void> ptr);

typedef _CaptureScreenshotNative =
    Int32 Function(
      Pointer<Pointer<Uint8>> outBytes,
      Pointer<Int32> outLen,
      Pointer<Int32> outWidth,
      Pointer<Int32> outHeight,
    );
typedef _CaptureScreenshotDart =
    int Function(
      Pointer<Pointer<Uint8>> outBytes,
      Pointer<Int32> outLen,
      Pointer<Int32> outWidth,
      Pointer<Int32> outHeight,
    );

typedef _FreeScreenshotNative = Void Function(Pointer<Uint8> ptr);
typedef _FreeScreenshotDart = void Function(Pointer<Uint8> ptr);

/// Captures the current app window as PNG bytes.
///
/// Prefers the native `dn_capture_screenshot_png` C hook (implemented in
/// `ios/Runner/AppDelegate.swift` via `UIWindowScene` +
/// `UIGraphicsImageRenderer` + `drawHierarchy(in:afterScreenUpdates:)`), which
/// captures the entire native window including modals and sheets. When the
/// native symbol is unavailable (e.g. Android or older runner binaries), falls
/// back to DartNative's `RenderRepaintBoundary.toImage` + PNG encoder.
class ScreenshotCapturer {
  ScreenshotCapturer({
    this.repaintBoundaryKey,
    this.pixelRatio = 2.0,
    Future<CapturedScreenshot> Function()? captureOverride,
  }) : _captureOverride = captureOverride;

  final GlobalKey? repaintBoundaryKey;
  final double pixelRatio;
  final Future<CapturedScreenshot> Function()? _captureOverride;

  /// Captures the current window as PNG bytes.
  Future<CapturedScreenshot> capture() async {
    final override = _captureOverride;
    if (override != null) {
      return override();
    }

    final nativeResult = _tryNativeFfiCapture();
    if (nativeResult != null) {
      return nativeResult;
    }

    final boundaryResult = await _tryRepaintBoundaryCapture();
    if (boundaryResult != null) {
      return boundaryResult;
    }

    throw const ScreenshotCaptureException(
      'capture_unavailable',
      'Screenshot capture is unavailable on this build/platform.',
    );
  }

  CapturedScreenshot? _tryNativeFfiCapture() {
    if (!Platform.isIOS && !Platform.isAndroid && !Platform.isMacOS) {
      return null;
    }
    try {
      final lib = DynamicLibrary.process();
      if (!lib.providesSymbol('dn_capture_screenshot_png') ||
          !lib.providesSymbol('dn_capture_screenshot_free')) {
        return null;
      }

      final mallocFn = lib.lookupFunction<_MallocNative, _MallocDart>('malloc');
      final freeFn = lib.lookupFunction<_FreeNative, _FreeDart>('free');
      final captureFn = lib
          .lookupFunction<_CaptureScreenshotNative, _CaptureScreenshotDart>(
            'dn_capture_screenshot_png',
          );
      final freeBufFn = lib
          .lookupFunction<_FreeScreenshotNative, _FreeScreenshotDart>(
            'dn_capture_screenshot_free',
          );

      final outBytes = mallocFn(
        sizeOf<Pointer<Uint8>>(),
      ).cast<Pointer<Uint8>>();
      final outLen = mallocFn(sizeOf<Int32>()).cast<Int32>();
      final outWidth = mallocFn(sizeOf<Int32>()).cast<Int32>();
      final outHeight = mallocFn(sizeOf<Int32>()).cast<Int32>();

      outBytes.value = nullptr;
      outLen.value = 0;
      outWidth.value = 0;
      outHeight.value = 0;

      try {
        final ok = captureFn(outBytes, outLen, outWidth, outHeight);
        final buf = outBytes.value;
        final len = outLen.value;
        final width = outWidth.value;
        final height = outHeight.value;
        if (ok != 1 || buf == nullptr || len <= 0) {
          if (buf != nullptr) freeBufFn(buf);
          return null;
        }
        try {
          final copy = Uint8List.fromList(buf.asTypedList(len));
          return CapturedScreenshot(
            pngBytes: copy,
            width: width,
            height: height,
          );
        } finally {
          freeBufFn(buf);
        }
      } finally {
        freeFn(outBytes.cast<Void>());
        freeFn(outLen.cast<Void>());
        freeFn(outWidth.cast<Void>());
        freeFn(outHeight.cast<Void>());
      }
    } catch (_) {
      return null;
    }
  }

  Future<CapturedScreenshot?> _tryRepaintBoundaryCapture() async {
    final key = repaintBoundaryKey;
    if (key == null) return null;
    try {
      final renderObject = key.currentContext?.findRenderObject();
      if (renderObject is! RenderRepaintBoundary) return null;
      final image = await renderObject.toImage(pixelRatio: pixelRatio);
      try {
        final byteData = await image.toByteData(
          format: ui.ImageByteFormat.png,
        );
        if (byteData == null || byteData.lengthInBytes == 0) return null;
        final bytes = byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        );
        return CapturedScreenshot(
          pngBytes: Uint8List.fromList(bytes),
          width: image.width,
          height: image.height,
        );
      } finally {
        image.dispose();
      }
    } catch (_) {
      return null;
    }
  }
}
