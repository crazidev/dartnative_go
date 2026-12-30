import 'dart:async';
import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_camera/dartnative_camera.dart';

/// Full-screen interactive camera demo powered by `dartnative_camera`.
///
/// Features:
/// - Live back-camera viewfinder via [CameraPreview]
/// - Flash mode toggle (`off` -> `auto` -> `on`)
/// - Circular shutter button using [CameraController.takePicture]
/// - Last captured photo thumbnail that opens a full-screen preview
class CameraDemoPage extends StatefulWidget {
  const CameraDemoPage({super.key});

  @override
  State<CameraDemoPage> createState() => _CameraDemoPageState();
}

class _CameraDemoPageState extends State<CameraDemoPage> {
  CameraController? _controller;
  bool _ready = false;
  bool _capturing = false;
  String? _error;
  FlashMode _flashMode = FlashMode.off;
  String? _lastPhotoPath;
  bool _viewingPhoto = false;

  @override
  void initState() {
    super.initState();
    unawaited(_initCamera());
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await DartNativeCamera.availableCameras();
      if (cameras.isEmpty) {
        if (!mounted) return;
        setState(() => _error = 'No camera available on this device.');
        return;
      }
      CameraDescription selected = cameras.first;
      for (final cam in cameras) {
        if (cam.lensDirection == CameraLensDirection.back) {
          selected = cam;
          break;
        }
      }
      final controller = CameraController(selected, ResolutionPreset.high);
      await controller.initialize();
      if (!mounted) {
        controller.dispose();
        return;
      }
      _controller = controller;
      setState(() => _ready = true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Unable to start camera: $e');
    }
  }

  void _cycleFlash() {
    final c = _controller;
    if (c == null || !_ready) return;
    final next = _flashMode == FlashMode.off
        ? FlashMode.auto
        : _flashMode == FlashMode.auto
            ? FlashMode.torch
            : FlashMode.off;
    try {
      c.setFlashMode(next);
      setState(() => _flashMode = next);
    } catch (_) {}
  }

  IconData _flashIcon() {
    if (_flashMode == FlashMode.auto) return CupertinoIcons.bolt_badge_a_fill;
    if (_flashMode == FlashMode.torch) return CupertinoIcons.bolt_fill;
    return CupertinoIcons.bolt_slash_fill;
  }

  String _flashLabel() {
    if (_flashMode == FlashMode.auto) return 'Auto';
    if (_flashMode == FlashMode.torch) return 'On';
    return 'Off';
  }

  Future<void> _takePicture() async {
    final c = _controller;
    if (c == null || !_ready || _capturing) return;
    setState(() => _capturing = true);
    try {
      final path = await c.takePicture();
      if (!mounted) return;
      setState(() {
        _lastPhotoPath = path;
        _viewingPhoto = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Capture failed: $e');
    } finally {
      if (mounted) {
        setState(() => _capturing = false);
      }
    }
  }

  @override
  void dispose() {
    final c = _controller;
    _controller = null;
    if (c != null) {
      try {
        c.dispose();
      } catch (_) {}
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final topPad = MediaQuery.paddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;

    if (_viewingPhoto && _lastPhotoPath != null) {
      return Scaffold(
        backgroundColor: const Color(0xFF000000),
        body: Stack(
          fit: StackFit.expand,
          children: [
            Image.file(
              File(_lastPhotoPath!),
              fit: BoxFit.contain,
              width: double.infinity,
              height: double.infinity,
            ),
            Positioned(
              top: topPad + 12,
              left: 16,
              right: 16,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _roundOverlayButton(
                    icon: CupertinoIcons.chevron_back,
                    onTap: () => setState(() => _viewingPhoto = false),
                  ),
                  Text(
                    _lastPhotoPath!.split('/').last,
                    style: const TextStyle(
                      color: Color(0xFFFFFFFF),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  _roundOverlayButton(
                    icon: CupertinoIcons.xmark,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Positioned(
              bottom: bottomPad + 24,
              left: 24,
              right: 24,
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _viewingPhoto = false),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        decoration: BoxDecoration(
                          color: const Color(0x33FFFFFF),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: const Color(0x55FFFFFF),
                            width: 1,
                          ),
                        ),
                        child: const Center(
                          child: Text(
                            'Retake',
                            style: TextStyle(
                              color: Color(0xFFFFFFFF),
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => Navigator.of(context).pop(),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFFFF),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Center(
                          child: Text(
                            'Done',
                            style: TextStyle(
                              color: Color(0xFF000000),
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (_ready && controller != null)
            CameraPreview(controller: controller)
          else if (_error != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 14,
                  ),
                ),
              ),
            )
          else
            const Center(
              child: Text(
                'Starting camera…',
                style: TextStyle(color: Color(0xAAFFFFFF), fontSize: 14),
              ),
            ),
          // Top controls
          Positioned(
            top: topPad + 12,
            left: 16,
            right: 16,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _roundOverlayButton(
                  icon: CupertinoIcons.xmark,
                  onTap: () => Navigator.of(context).pop(),
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _cycleFlash,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x66000000),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: const Color(0x33FFFFFF),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _flashIcon(),
                          size: 16,
                          color: _flashMode == FlashMode.off
                              ? const Color(0xFFFFFFFF)
                              : const Color(0xFFFFD60A),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _flashLabel(),
                          style: const TextStyle(
                            color: Color(0xFFFFFFFF),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Bottom shutter bar
          Positioned(
            bottom: bottomPad + 28,
            left: 28,
            right: 28,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Thumbnail preview of last capture
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _lastPhotoPath != null
                      ? () => setState(() => _viewingPhoto = true)
                      : null,
                  child: Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: const Color(0x33FFFFFF),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: const Color(0x55FFFFFF),
                        width: 1.5,
                      ),
                    ),
                    child: _lastPhotoPath != null
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.file(
                              File(_lastPhotoPath!),
                              fit: BoxFit.cover,
                            ),
                          )
                        : const Center(
                            child: Icon(
                              CupertinoIcons.photo,
                              size: 20,
                              color: Color(0xAAFFFFFF),
                            ),
                          ),
                  ),
                ),
                // Shutter button
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _takePicture,
                  child: Container(
                    width: 76,
                    height: 76,
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: const Color(0xFFFFFFFF),
                        width: 4,
                      ),
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _capturing
                            ? const Color(0x88FFFFFF)
                            : const Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
                // Spacer to keep shutter centered
                const SizedBox(width: 52, height: 52),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _roundOverlayButton({
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: const Color(0x66000000),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0x33FFFFFF), width: 1),
        ),
        child: Center(
          child: Icon(icon, size: 18, color: const Color(0xFFFFFFFF)),
        ),
      ),
    );
  }
}
