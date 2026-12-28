import 'dart:async';

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_camera/dartnative_camera.dart';

/// Full-screen QR code scanner powered by `dartnative_camera`.
///
/// Opens the back camera, runs native QR code recognition via
/// [CameraController.startCodeScan] (defaults to `CodeFormat.qr`), pops on the
/// first non-empty code, and invokes [onScanned] with the scanned value.
class QrScannerPage extends StatefulWidget {
  /// `Function`, not `ValueChanged`: guest closures are `dynamic Function()`.
  final Function onScanned;

  const QrScannerPage({super.key, required this.onScanned});

  @override
  State<QrScannerPage> createState() => _QrScannerPageState();
}

class _QrScannerPageState extends State<QrScannerPage> {
  CameraController? _controller;
  bool _ready = false;
  bool _torchOn = false;
  bool _handled = false;
  String? _error;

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
      for (final camera in cameras) {
        if (camera.lensDirection == CameraLensDirection.back) {
          selected = camera;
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
      await controller.startCodeScan(onCode: _onCode);
      if (!mounted) return;
      setState(() => _ready = true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'Unable to start camera: $e');
    }
  }

  Future<void> _onCode(ScannedCode code) async {
    if (_handled || !mounted) return;
    final value = code.value.trim();
    if (value.isEmpty) return;
    _handled = true;
    try {
      await _controller?.stopCodeScan();
    } catch (_) {}
    if (!mounted) return;
    Navigator.of(context).pop();
    widget.onScanned(value);
  }

  Future<void> _toggleTorch() async {
    final c = _controller;
    if (c == null || !_ready) return;
    final next = !_torchOn;
    try {
      c.setFlashMode(next ? FlashMode.torch : FlashMode.off);
      if (mounted) setState(() => _torchOn = next);
    } catch (_) {}
  }

  @override
  void dispose() {
    final c = _controller;
    _controller = null;
    if (c != null) {
      try {
        unawaited(c.stopCodeScan());
      } catch (_) {}
      try {
        c.dispose();
      } catch (_) {}
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        brightness: Brightness.dark,
        leading: BarButtonItem(
          icon: 'xmark',
          fontIcon: CupertinoIcons.xmark,
          titleStyle: const TextStyle(color: Color(0xFFFFFFFF)),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text(
          'Scan QR Code',
          style: TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 17,
            fontWeight: FontWeight.w600,
          ),
        ),
        actions: [
          if (_ready)
            BarButtonItem(
              icon: _torchOn ? 'flashlight.on.fill' : 'flashlight.off.fill',
              fontIcon: _torchOn
                  ? CupertinoIcons.bolt_fill
                  : CupertinoIcons.bolt_slash,
              titleStyle: const TextStyle(color: Color(0xFFFFFFFF)),
              onPressed: _toggleTorch,
            ),
        ],
      ),
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      CupertinoIcons.camera,
                      size: 44,
                      color: Color(0x99FFFFFF),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Color(0xFFFFFFFF),
                        fontSize: 15,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : !_ready || controller == null
          ? const Center(
              child: CircularProgressIndicator(color: Color(0xFFFFFFFF)),
            )
          : Stack(
              fit: StackFit.expand,
              children: [
                CameraPreview(controller: controller),
                IgnorePointer(
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 240,
                          height: 240,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: const Color(0xCCFFFFFF),
                              width: 2.5,
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x88000000),
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: const Text(
                            'Point at a DartNative Go QR code',
                            style: TextStyle(
                              color: Color(0xFFFFFFFF),
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
