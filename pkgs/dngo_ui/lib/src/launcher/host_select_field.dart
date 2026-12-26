import 'package:dartnative/dartnative.dart';
import 'package:native_bottomsheet/native_bottomsheet.dart';

import '../theme/host_ui_theme.dart';

/// One choice in a [HostSelectField].
class HostSelectOption<T> {
  final T value;
  final String label;

  const HostSelectOption({required this.value, required this.label});
}

/// Cross-platform replacement for `DropdownButton`.
///
/// Renders the current label with an up/down chevron; tapping opens the
/// options in a native bottom sheet so the picker looks the same on
/// Android and iOS.
class HostSelectField<T> extends StatefulWidget {
  final HostUiThemeData theme;
  final String title;
  final T value;
  final List<HostSelectOption<T>> options;
  final ValueChanged<T> onChanged;

  const HostSelectField({
    super.key,
    required this.theme,
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  @override
  State<HostSelectField<T>> createState() => _HostSelectFieldState<T>();
}

class _HostSelectFieldState<T> extends State<HostSelectField<T>> {
  DNSheetController? _sheet;

  @override
  void dispose() {
    _sheet?.dismiss();
    super.dispose();
  }

  String get _currentLabel {
    for (final o in widget.options) {
      if (o.value == widget.value) return o.label;
    }
    return '';
  }

  void _open() {
    if (_sheet != null) return;
    _sheet = showBottomSheet(
      context,
      detents: const [DNSheetDetent.medium],
      initialDetent: DNSheetDetent.medium,
      showGrabber: true,
      cornerRadius: 30,
      builder: (ctx, controller) => _HostSelectSheet<T>(
        theme: widget.theme,
        title: widget.title,
        value: widget.value,
        options: widget.options,
        onSelected: (v) {
          controller.dismiss();
          widget.onChanged(v);
        },
      ),
      onDismissed: () => _sheet = null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _open,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _currentLabel,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w500,
              color: theme.foreground,
            ),
          ),
          const SizedBox(width: 4),
          Icon(
            CupertinoIcons.chevron_up_chevron_down,
            size: 14,
            color: theme.primary,
          ),
        ],
      ),
    );
  }
}

class _HostSelectSheet<T> extends StatelessWidget {
  final HostUiThemeData theme;
  final String title;
  final T value;
  final List<HostSelectOption<T>> options;
  final ValueChanged<T> onSelected;

  const _HostSelectSheet({
    required this.theme,
    required this.title,
    required this.value,
    required this.options,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(
        minHeight: MediaQuery.of(context).size.height * 0.5,
      ),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: theme.foreground,
                ),
              ),
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: theme.secondary,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  children: [
                    for (var i = 0; i < options.length; i++) ...[
                      if (i > 0)
                        Divider(color: theme.border, height: 1, thickness: 1),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onSelected(options[i].value),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  options[i].label,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                    color: theme.foreground,
                                  ),
                                ),
                              ),
                              if (options[i].value == value)
                                Icon(
                                  CupertinoIcons.checkmark_alt,
                                  size: 20,
                                  color: theme.primary,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
