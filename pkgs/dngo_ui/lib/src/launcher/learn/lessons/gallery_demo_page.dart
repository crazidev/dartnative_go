import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_media_picker/dartnative_media_picker.dart';

import '../../../theme/host_ui_theme.dart';

/// Full-screen multi-select gallery demo powered by `dartnative_media_picker`.
class GalleryDemoPage extends StatefulWidget {
  const GalleryDemoPage({super.key});

  @override
  State<GalleryDemoPage> createState() => _GalleryDemoPageState();
}

class _GalleryDemoPageState extends State<GalleryDemoPage> {
  final List<String> _paths = <String>[];
  String? _status;
  int? _viewingIndex;

  Future<void> _pickPhotos() async {
    try {
      final files = await showMediaPicker(
        type: MediaPickerType.images,
        maxSelection: 12,
        source: MediaSource.gallery,
      );
      if (files.isNotEmpty && mounted) {
        setState(() {
          for (final f in files) {
            if (!_paths.contains(f.path)) {
              _paths.add(f.path);
            }
          }
          _status = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _status = 'Picker error: $e');
      }
    }
  }

  void _removeAt(int index) {
    setState(() {
      _paths.removeAt(index);
      _viewingIndex = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final viewIdx = _viewingIndex;

    if (viewIdx != null && viewIdx >= 0 && viewIdx < _paths.length) {
      final topPad = MediaQuery.paddingOf(context).top;
      final bottomPad = MediaQuery.paddingOf(context).bottom;
      return Scaffold(
        backgroundColor: const Color(0xFF000000),
        body: Stack(
          fit: StackFit.expand,
          children: [
            Image.file(
              File(_paths[viewIdx]),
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
                  _darkCircleButton(
                    icon: CupertinoIcons.chevron_back,
                    onTap: () => setState(() => _viewingIndex = null),
                  ),
                  Text(
                    '${viewIdx + 1} / ${_paths.length}',
                    style: const TextStyle(
                      color: Color(0xFFFFFFFF),
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  _darkCircleButton(
                    icon: CupertinoIcons.trash,
                    onTap: () => _removeAt(viewIdx),
                  ),
                ],
              ),
            ),
            if (_paths.length > 1)
              Positioned(
                bottom: bottomPad + 24,
                left: 24,
                right: 24,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _darkCircleButton(
                      icon: CupertinoIcons.chevron_left,
                      onTap: () {
                        final prev =
                            viewIdx > 0 ? viewIdx - 1 : _paths.length - 1;
                        setState(() => _viewingIndex = prev);
                      },
                    ),
                    _darkCircleButton(
                      icon: CupertinoIcons.chevron_right,
                      onTap: () {
                        final next =
                            viewIdx < _paths.length - 1 ? viewIdx + 1 : 0;
                        setState(() => _viewingIndex = next);
                      },
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: theme.background,
      appBar: AppBar(
        brightness: theme.brightness,
        backgroundColor: Platform.isAndroid ? theme.background : null,
        automaticallyImplyLeading: true,
        title: Text(
          'Gallery (${_paths.length})',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: theme.foreground,
          ),
        ),
        actions: [
          if (_paths.isNotEmpty)
            BarButtonItem(
              title: 'Clear',
              onPressed: () => setState(() => _paths.clear()),
            ),
          BarButtonItem(
            icon: 'plus',
            fontIcon: CupertinoIcons.plus,
            onPressed: _pickPhotos,
          ),
        ],
      ),
      body: _paths.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: theme.secondary,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: theme.border, width: 1),
                      ),
                      child: Center(
                        child: Icon(
                          CupertinoIcons.photo_on_rectangle,
                          size: 30,
                          color: theme.mutedForeground,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Your gallery is empty',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: theme.foreground,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _status ??
                          'Pick up to 12 images at once from your photo library.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: theme.mutedForeground,
                      ),
                    ),
                    const SizedBox(height: 20),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _pickPhotos,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 22,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: theme.foreground,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Add Photos',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: theme.background,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : GridView.count(
              padding: const EdgeInsets.all(10),
              crossAxisCount: 3,
              crossAxisSpacing: 6,
              mainAxisSpacing: 6,
              children: [
                for (int i = 0; i < _paths.length; i++)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _viewingIndex = i),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(
                        File(_paths[i]),
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _darkCircleButton({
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
