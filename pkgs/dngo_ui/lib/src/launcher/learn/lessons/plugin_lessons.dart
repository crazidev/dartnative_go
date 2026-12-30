import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_media_picker/dartnative_media_picker.dart';
import 'package:dartnative_notifications/dartnative_notifications.dart';
import 'package:native_bottomsheet/native_bottomsheet.dart';

import '../../../theme/host_ui_theme.dart';
import '../../../theme/shadcn_theme.dart' show ShadcnThemeData;
import '../learn_models.dart';
import 'camera_demo_page.dart';
import 'gallery_demo_page.dart';

List<LearnLesson> buildPluginLessons() {
  return [
    _nativeBottomSheetLesson(),
    _cameraLesson(),
    _photoPickerLesson(),
    _notificationLesson(),
  ];
}

class _PluginSignalBuilder extends StatefulWidget {
  const _PluginSignalBuilder({
    required this.signal,
    required this.builder,
  });

  final Signal signal;
  final WidgetBuilder builder;

  @override
  State<_PluginSignalBuilder> createState() => _PluginSignalBuilderState();
}

class _PluginSignalBuilderState extends State<_PluginSignalBuilder> {
  VoidCallback? _disposer;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(covariant _PluginSignalBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.signal != widget.signal) {
      _disposer?.call();
      _subscribe();
    }
  }

  void _subscribe() {
    _disposer = effect(() {
      widget.signal.value;
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _disposer?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(context);
  }
}

Widget _demoButton(
  ShadcnThemeData theme, {
  required String label,
  required VoidCallback onTap,
  bool primary = true,
}) {
  return SizedBox(
    width: double.infinity,
    child: Button(
      title: label,
      variant:
          primary ? ButtonVariant.prominentGlass : ButtonVariant.bordered,
      shape: primary
          ? null
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(100),
            ),
      padding: const EdgeInsets.symmetric(vertical: 12),
      onPressed: onTap,
    ),
  );
}

const _detentLabels = <String>['contentFit', 'medium', 'large'];
const _detentValues = <DNSheetDetent>[
  DNSheetDetent.contentFit,
  DNSheetDetent.medium,
  DNSheetDetent.large,
];

void _openDetentSheet({
  required BuildContext context,
  required int initialIndex,
  required void Function(int index) onSelect,
}) {
  final theme = context.theme;
  final selectedSignal = signal(initialIndex);
  showBottomSheet(
    context,
    detents: const [DNSheetDetent.contentFit],
    initialDetent: DNSheetDetent.contentFit,
    showGrabber: true,
    cornerRadius: isIOS26 ? null : 30,
    backgroundColor: isIOS26 ? null : theme.popover,
    builder: (sheetCtx, controller) => _PluginSignalBuilder(
      signal: selectedSignal,
      builder: (_) {
        final selected = selectedSignal.value;
        return Padding(
          padding: const EdgeInsets.fromLTRB(22, 30, 22, 30),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: theme.secondary,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: theme.border, width: 1),
                  ),
                  child: Text(
                    'DNSheetDetent',
                    style: TextStyle(
                      fontFamily: 'Menlo',
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: theme.mutedForeground,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Change initialDetent',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: theme.foreground,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Pick the starting height when the sheet opens.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13.5,
                    color: theme.mutedForeground,
                  ),
                ),
                const SizedBox(height: 30),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (int i = 0; i < _detentLabels.length; i++)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          selectedSignal.value = i;
                          onSelect(i);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: i == selected
                                ? theme.foreground
                                : theme.secondary,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: i == selected
                                  ? theme.foreground
                                  : theme.border,
                              width: 1,
                            ),
                          ),
                          child: Text(
                            '.${_detentLabels[i]}',
                            style: TextStyle(
                              fontFamily: 'Menlo',
                              fontSize: 13.5,
                              fontWeight: i == selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: i == selected
                                  ? theme.background
                                  : theme.foreground,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  'DNSheetDetent.${_detentLabels[selected]}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'Menlo',
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: theme.mutedForeground,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

final Signal _bsStep1Detent = signal(0);
final Signal _bsStep2Detent = signal(1);
final Signal _bsStep3Detent = signal(1);
final Signal _bsStep4Detent = signal(1);

LearnLesson _nativeBottomSheetLesson() {
  return LearnLesson(
    id: 'native_bottomsheet',
    title: 'native_bottomsheet',
    subtitle: 'Fit content, snap detents, non-dismissable & scrollable',
    icon: CupertinoIcons.square_stack_3d_up_fill,
    category: LearnCategory.plugins,
    previewMode: LearnPreviewMode.dialog,
    stepsBuilder: (context, state, updateState) {
      final d1Idx = _bsStep1Detent.value;
      final d2Idx = _bsStep2Detent.value;
      final d3Idx = _bsStep3Detent.value;
      final d4Idx = _bsStep4Detent.value;

      final d1Name = _detentLabels[d1Idx];
      final d2Name = _detentLabels[d2Idx];
      final d3Name = _detentLabels[d3Idx];
      final d4Name = _detentLabels[d4Idx];

      final d1Val = _detentValues[d1Idx];
      final d2Val = _detentValues[d2Idx];
      final d3Val = _detentValues[d3Idx];
      final d4Val = _detentValues[d4Idx];

      void editDetent(BuildContext ctx, String key) {
        if (key == 'initialDetent1') {
          _openDetentSheet(
            context: ctx,
            initialIndex: d1Idx,
            onSelect: (i) => updateState(() => _bsStep1Detent.value = i),
          );
        } else if (key == 'initialDetent2') {
          _openDetentSheet(
            context: ctx,
            initialIndex: d2Idx,
            onSelect: (i) => updateState(() => _bsStep2Detent.value = i),
          );
        } else if (key == 'initialDetent3') {
          _openDetentSheet(
            context: ctx,
            initialIndex: d3Idx,
            onSelect: (i) => updateState(() => _bsStep3Detent.value = i),
          );
        } else if (key == 'initialDetent4') {
          _openDetentSheet(
            context: ctx,
            initialIndex: d4Idx,
            onSelect: (i) => updateState(() => _bsStep4Detent.value = i),
          );
        }
      }

      return [
        // 1/4 Fit Content & Detents
        LearnStep(
          title: 'Fit Content & Detents',
          description:
              'Tap initialDetent below to change the opening height of the sheet.',
          previewActionLabel: 'Open Fit-to-Content Sheet',
          stepKey: 'bs1_$d1Idx',
          onEditValue: editDetent,
          codeLines: [
            const LearnCodeLine('showBottomSheet('),
            const LearnCodeLine('  context,'),
            LearnCodeLine('  detents: [DNSheetDetent.$d1Name],'),
            LearnCodeLine(
              '  initialDetent: DNSheetDetent.$d1Name,',
              editable: true,
              editKey: 'initialDetent1',
            ),
            const LearnCodeLine('  builder: (ctx, c) => Container('),
            const LearnCodeLine('    height: height,'),
            const LearnCodeLine('    child: Column('),
            const LearnCodeLine('      children: ['),
            const LearnCodeLine("        Text('Fit to Content'),"),
            const LearnCodeLine("        Button(title: 'Toggle Next Size'),"),
            const LearnCodeLine('      ],'),
            const LearnCodeLine('    ),'),
            const LearnCodeLine('  ),'),
            const LearnCodeLine(');'),
          ],
          openDialogBuilder: (ctx) async {
            final theme = ctx.theme;
            final step = signal(0);
            showBottomSheet(
              ctx,
              detents: [d1Val],
              initialDetent: d1Val,
              showGrabber: true,
              cornerRadius: isIOS26 ? null : 30,
              backgroundColor: isIOS26 ? null : theme.popover,
              builder: (sheetCtx, controller) => _PluginSignalBuilder(
                signal: step,
                builder: (_) {
                  final s = step.value;
                  final h = s == 0 ? 210.0 : (s == 1 ? 330.0 : 460.0);
                  final label = s == 0
                      ? 'Compact (210px)'
                      : (s == 1 ? 'Medium (330px)' : 'Expanded (460px)');
                  return Container(
                    width: double.infinity,
                    height: d1Val == DNSheetDetent.contentFit ? h : null,
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Fit to Content',
                                  style: TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w700,
                                    color: theme.foreground,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Current Height: ${h.round()}px ($label)',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF34C759),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                            GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => controller.dismiss(),
                              child: Icon(
                                CupertinoIcons.xmark_circle_fill,
                                size: 26,
                                color: theme.mutedForeground,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 30),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _demoButton(
                                theme,
                                label: 'Toggle Next Size (Step ${(s + 1) % 3})',
                                onTap: () => step.value = (s + 1) % 3,
                              ),
                              if (s >= 1) ...[
                                const SizedBox(height: 12),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: theme.secondary,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        CupertinoIcons.checkmark_seal_fill,
                                        color: Color(0xFF34C759),
                                        size: 18,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Auto-animation triggered! Height expanded to 330px.',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: theme.foreground,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              if (s == 2) ...[
                                const SizedBox(height: 10),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: theme.secondary,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        CupertinoIcons.sparkles,
                                        color: Color(0xFFFFD60A),
                                        size: 18,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Max step reached!',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: theme.foreground,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            );
          },
          previewBuilder: (ctx) => const SizedBox.shrink(),
        ),
        // 2/4 Change Detent
        LearnStep(
          title: 'Change Detent',
          description:
              'Snap programmatically between medium, fraction(0.65), and large with controller.snapTo().',
          previewActionLabel: 'Try Detent Controls',
          stepKey: 'bs2_$d2Idx',
          onEditValue: editDetent,
          codeLines: [
            const LearnCodeLine('showBottomSheet('),
            const LearnCodeLine('  context,'),
            const LearnCodeLine('  detents: ['),
            const LearnCodeLine('    DNSheetDetent.medium,'),
            const LearnCodeLine('    DNSheetDetent.fraction(0.65),'),
            const LearnCodeLine('    DNSheetDetent.large,'),
            const LearnCodeLine('  ],'),
            LearnCodeLine(
              '  initialDetent: DNSheetDetent.$d2Name,',
              editable: true,
              editKey: 'initialDetent2',
            ),
            const LearnCodeLine('  builder: (ctx, c) => Column('),
            const LearnCodeLine('    children: ['),
            const LearnCodeLine('      Row('),
            const LearnCodeLine('        children: ['),
            const LearnCodeLine(
              "          Button(title: 'Medium', onPressed: () => c.snapTo(DNSheetDetent.medium)),",
            ),
            const LearnCodeLine(
              "          Button(title: '65%', onPressed: () => c.snapTo(DNSheetDetent.fraction(0.65))),",
            ),
            const LearnCodeLine(
              "          Button(title: 'Large', onPressed: () => c.snapTo(DNSheetDetent.large)),",
            ),
            const LearnCodeLine('        ],'),
            const LearnCodeLine('      ),'),
            const LearnCodeLine(
              "      Button(title: 'Close Sheet', onPressed: () => c.dismiss()),",
            ),
            const LearnCodeLine('    ],'),
            const LearnCodeLine('  ),'),
            const LearnCodeLine(');'),
          ],
          openDialogBuilder: (ctx) async {
            final theme = ctx.theme;
            final midFraction = const DNSheetDetent.fraction(0.65);
            final detents = <DNSheetDetent>[
              if (d2Val == DNSheetDetent.contentFit) DNSheetDetent.contentFit,
              DNSheetDetent.medium,
              midFraction,
              DNSheetDetent.large,
            ];
            final activeLabel = signal(d2Val.label);
            showBottomSheet(
              ctx,
              detents: detents,
              initialDetent: d2Val,
              showGrabber: true,
              cornerRadius: isIOS26 ? null : 30,
              backgroundColor: isIOS26 ? null : theme.popover,
              onDetentChanged: (d) {
                activeLabel.value = d.label;
              },
              builder: (sheetCtx, controller) => SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 28, 22, 28),
                  child: _PluginSignalBuilder(
                    signal: activeLabel,
                    builder: (_) => Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text(
                          'Programmatic Detents',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            color: theme.foreground,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Active: ${activeLabel.value}',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: 'Menlo',
                            fontSize: 13,
                            color: theme.mutedForeground,
                          ),
                        ),
                        const SizedBox(height: 30),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: _demoButton(
                                      theme,
                                      label: 'Medium',
                                      primary: activeLabel.value ==
                                          DNSheetDetent.medium.label,
                                      onTap: () {
                                        activeLabel.value =
                                            DNSheetDetent.medium.label;
                                        controller.snapTo(DNSheetDetent.medium);
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _demoButton(
                                      theme,
                                      label: '65%',
                                      primary: activeLabel.value ==
                                          midFraction.label,
                                      onTap: () {
                                        activeLabel.value = midFraction.label;
                                        controller.snapTo(midFraction);
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: _demoButton(
                                      theme,
                                      label: 'Large',
                                      primary: activeLabel.value ==
                                          DNSheetDetent.large.label,
                                      onTap: () {
                                        activeLabel.value =
                                            DNSheetDetent.large.label;
                                        controller.snapTo(DNSheetDetent.large);
                                      },
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              _demoButton(
                                theme,
                                label: 'Close Sheet',
                                primary: false,
                                onTap: () => controller.dismiss(),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
          previewBuilder: (ctx) => const SizedBox.shrink(),
        ),
        // 3/4 Non-Dismissable
        LearnStep(
          title: 'Non-Dismissable Sheet',
          description:
              'Prevent swipe-to-dismiss with isDismissable: false and close explicitly via controller.dismiss().',
          previewActionLabel: 'Open Locked Sheet',
          stepKey: 'bs3_$d3Idx',
          onEditValue: editDetent,
          codeLines: [
            const LearnCodeLine('showBottomSheet('),
            const LearnCodeLine('  context,'),
            LearnCodeLine('  detents: [DNSheetDetent.$d3Name],'),
            LearnCodeLine(
              '  initialDetent: DNSheetDetent.$d3Name,',
              editable: true,
              editKey: 'initialDetent3',
            ),
            const LearnCodeLine(
              '  isDismissable: false,',
              kind: LearnLineKind.added,
            ),
            const LearnCodeLine('  onDismissAttempted: () => attempts.value++,'),
            const LearnCodeLine('  builder: (ctx, c) => Column('),
            const LearnCodeLine('    children: ['),
            const LearnCodeLine("      Text('Action Required'),"),
            const LearnCodeLine(
              "      Button(title: 'Dismiss Sheet', color: Color(0xFFEF4444), onPressed: () => c.dismiss()),",
            ),
            const LearnCodeLine('    ],'),
            const LearnCodeLine('  ),'),
            const LearnCodeLine(');'),
          ],
          openDialogBuilder: (ctx) async {
            final theme = ctx.theme;
            final attempts = signal(0);
            showBottomSheet(
              ctx,
              detents: [d3Val],
              initialDetent: d3Val,
              showGrabber: true,
              isDismissable: false,
              cornerRadius: isIOS26 ? null : 30,
              backgroundColor: isIOS26 ? null : theme.popover,
              onDismissAttempted: () {
                attempts.value = attempts.value + 1;
              },
              builder: (sheetCtx, controller) => SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(22, 30, 22, 30),
                  child: _PluginSignalBuilder(
                    signal: attempts,
                    builder: (_) => Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Icon(
                          CupertinoIcons.lock_fill,
                          size: 28,
                          color: theme.foreground,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Action Required',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            color: theme.foreground,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          attempts.value == 0
                              ? 'Try swiping down — swipe dismiss is disabled.'
                              : 'Dismiss blocked ${attempts.value} time${attempts.value == 1 ? '' : 's'}.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: attempts.value == 0
                                ? theme.mutedForeground
                                : const Color(0xFFF59E0B),
                          ),
                        ),
                        const SizedBox(height: 30),
                        Expanded(
                          child: Center(
                            child: SizedBox(
                              width: double.infinity,
                              child: Button(
                                title: 'Dismiss Sheet',
                                variant: ButtonVariant.prominentGlass,
                                color: const Color(0xFFEF4444),
                                foregroundColor: const Color(0xFFFFFFFF),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                onPressed: () => controller.dismiss(),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
          previewBuilder: (ctx) => const SizedBox.shrink(),
        ),
        // 4/4 Scrollable Content
        LearnStep(
          title: 'Scrollable ListView',
          description:
              'Combine scrollExpandsSheet: true with a Scaffold, soft scroll edge blur, and FastList.',
          previewActionLabel: 'Open Scrollable Sheet',
          stepKey: 'bs4_$d4Idx',
          onEditValue: editDetent,
          codeLines: [
            const LearnCodeLine('showBottomSheet('),
            const LearnCodeLine('  context,'),
            const LearnCodeLine('  detents: const ['),
            const LearnCodeLine('    DNSheetDetent.medium,'),
            const LearnCodeLine('    DNSheetDetent.large,'),
            const LearnCodeLine('  ],'),
            LearnCodeLine(
              '  initialDetent: DNSheetDetent.$d4Name,',
              editable: true,
              editKey: 'initialDetent4',
            ),
            const LearnCodeLine(
              '  scrollExpandsSheet: true,',
              kind: LearnLineKind.added,
            ),
            const LearnCodeLine('  builder: (ctx, c) => Scaffold('),
            const LearnCodeLine('    ios: const ScaffoldIOSConfig('),
            const LearnCodeLine(
              '      scrollEdgeEffectStyle: ScrollEdgeEffectStyle.soft,',
            ),
            const LearnCodeLine('    ),'),
            const LearnCodeLine('    body: Column('),
            const LearnCodeLine('      children: ['),
            const LearnCodeLine(
              '        CustomHeader(onClose: () => c.dismiss(), onExpand: _toggleDetent),',
            ),
            const LearnCodeLine('        Expanded('),
            const LearnCodeLine('          child: FastList('),
            const LearnCodeLine('            itemCount: 100,'),
            const LearnCodeLine('            showScrollBar: true,'),
            const LearnCodeLine(
              "            itemBuilder: (_, i) => Text('Row \$i'),",
            ),
            const LearnCodeLine('          ),'),
            const LearnCodeLine('        ),'),
            const LearnCodeLine('      ],'),
            const LearnCodeLine('    ),'),
            const LearnCodeLine('  ),'),
            const LearnCodeLine(');'),
          ],
          openDialogBuilder: (ctx) async {
            final theme = ctx.theme;
            final detents = <DNSheetDetent>[
              if (d4Val == DNSheetDetent.contentFit) DNSheetDetent.contentFit,
              DNSheetDetent.medium,
              DNSheetDetent.large,
            ];
            showBottomSheet(
              ctx,
              detents: detents,
              initialDetent: d4Val,
              showGrabber: true,
              scrollExpandsSheet: true,
              cornerRadius: isIOS26 ? null : 30,
              backgroundColor: isIOS26 ? null : theme.popover,
              builder: (sheetCtx, controller) =>
                  _LearnScrollableSheet(controller: controller),
            );
          },
          previewBuilder: (ctx) => const SizedBox.shrink(),
        ),
      ];
    },
  );
}

class _LearnScrollableSheet extends StatefulWidget {
  const _LearnScrollableSheet({required this.controller});

  final DNSheetController controller;

  @override
  State<_LearnScrollableSheet> createState() => _LearnScrollableSheetState();
}

class _LearnScrollableSheetState extends State<_LearnScrollableSheet> {
  DNSheetDetent _activeDetent = DNSheetDetent.medium;

  @override
  void initState() {
    super.initState();
    widget.controller.addDetentListener(_handleDetentChanged);
  }

  @override
  void dispose() {
    widget.controller.removeDetentListener(_handleDetentChanged);
    super.dispose();
  }

  void _handleDetentChanged(DNSheetDetent detent) {
    if (mounted) {
      setState(() => _activeDetent = detent);
    }
  }

  void _toggleDetent() {
    final next = _activeDetent == DNSheetDetent.medium
        ? DNSheetDetent.large
        : DNSheetDetent.medium;
    setState(() => _activeDetent = next);
    widget.controller.snapTo(next);
  }

  Widget _buildBarButton({
    required ShadcnThemeData theme,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    final content = SizedBox(
      width: 44,
      height: 44,
      child: Center(
        child: Icon(icon, size: 20, color: theme.foreground),
      ),
    );

    final button = isIOS26
        ? GlassEffectContainer(
            borderRadius: BorderRadius.circular(999),
            interactive: true,
            brightness: theme.brightness,
            child: content,
          )
        : Container(
            decoration: BoxDecoration(
              color: theme.secondary,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: theme.border, width: 1),
            ),
            child: content,
          );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: button,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Scaffold(
      brightness: theme.brightness,
      backgroundColor: isIOS26 ? null : theme.popover,
      ios: const ScaffoldIOSConfig(
        scrollEdgeEffectStyle: ScrollEdgeEffectStyle.soft,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: Row(
              children: [
                _buildBarButton(
                  theme: theme,
                  icon: CupertinoIcons.xmark,
                  onTap: () => widget.controller.dismiss(),
                ),
                Expanded(
                  child: Text(
                    'Scrollable Content',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: theme.foreground,
                    ),
                  ),
                ),
                _buildBarButton(
                  theme: theme,
                  icon: _activeDetent == DNSheetDetent.medium
                      ? CupertinoIcons.rectangle_expand_vertical
                      : CupertinoIcons.rectangle_compress_vertical,
                  onTap: _toggleDetent,
                ),
              ],
            ),
          ),
          Expanded(
            child: FastList(
              itemCount: 100,
              showScrollBar: true,
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              itemBuilder: (_, index) {
                return Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: theme.border, width: 0.5),
                    ),
                  ),
                  child: Text(
                    'Row $index',
                    style: TextStyle(color: theme.foreground, fontSize: 15),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

LearnLesson _cameraLesson() {
  return LearnLesson(
    id: 'camera',
    title: 'dartnative_camera',
    subtitle: 'Live viewfinder, flash & photo capture',
    icon: CupertinoIcons.camera_fill,
    category: LearnCategory.plugins,
    previewMode: LearnPreviewMode.fullScreen,
    stepsBuilder: (context, state, updateState) {
      return [
        // 1/2 Initialize & Preview
        LearnStep(
          title: 'Initialize & Preview',
          description:
              'Discover available cameras, initialize a controller, and render the live CameraPreview.',
          previewActionLabel: 'Open Camera App',
          codeLines: const [
            LearnCodeLine('final cams = await DartNativeCamera.availableCameras();'),
            LearnCodeLine('final controller = CameraController('),
            LearnCodeLine('  cams.first,'),
            LearnCodeLine('  ResolutionPreset.high,'),
            LearnCodeLine(');'),
            LearnCodeLine('await controller.initialize();'),
            LearnCodeLine('CameraPreview(controller);'),
          ],
          previewBuilder: (_) => const CameraDemoPage(),
        ),
        // 2/2 Take Picture & Flash
        LearnStep(
          title: 'Take Picture & Flash',
          description:
              'Cycle flash modes and capture a photo file with takePicture(), then display it with Image.file.',
          previewActionLabel: 'Open Camera App',
          codeLines: const [
            LearnCodeLine('controller.setFlashMode(FlashMode.auto);'),
            LearnCodeLine('final path = await controller.takePicture();'),
            LearnCodeLine('Image.file('),
            LearnCodeLine('  File(path),'),
            LearnCodeLine('  fit: BoxFit.contain,'),
            LearnCodeLine(');'),
          ],
          previewBuilder: (_) => const CameraDemoPage(),
        ),
      ];
    },
  );
}

LearnLesson _photoPickerLesson() {
  final avatarRev = signal(0);
  return LearnLesson(
    id: 'photo_picker',
    title: 'dartnative_media_picker',
    subtitle: 'Profile avatar picker & multi-select gallery app',
    icon: CupertinoIcons.photo_on_rectangle,
    category: LearnCategory.plugins,
    previewMode: LearnPreviewMode.splitView,
    stepsBuilder: (context, state, updateState) {
      return [
        // 1/2 Profile Photo Picker
        LearnStep(
          title: 'Profile Photo Picker',
          description:
              'Pick a single image from the gallery and display it inside a circular avatar.',
          codeLines: const [
            LearnCodeLine('final files = await showMediaPicker('),
            LearnCodeLine('  type: MediaPickerType.images,'),
            LearnCodeLine('  maxSelection: 1,'),
            LearnCodeLine('  source: MediaSource.gallery,'),
            LearnCodeLine(');'),
            LearnCodeLine('if (files.isNotEmpty) {'),
            LearnCodeLine('  ClipOval(child: Image.file(File(files.first.path)));'),
            LearnCodeLine('}'),
          ],
          previewBuilder: (ctx) {
            return _PluginSignalBuilder(
              signal: avatarRev,
              builder: (innerCtx) {
                final theme = innerCtx.theme;
                final pickedPath = state.selectedImagePath;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () async {
                        try {
                          final files = await showMediaPicker(
                            type: MediaPickerType.images,
                            maxSelection: 1,
                            source: MediaSource.gallery,
                          );
                          if (files.isNotEmpty) {
                            state.selectedImagePath = files.first.path;
                            state.statusMessage = '';
                            avatarRev.value = avatarRev.value + 1;
                          }
                        } catch (e) {
                          state.statusMessage = 'Picker error: $e';
                          avatarRev.value = avatarRev.value + 1;
                        }
                      },
                      child: SizedBox(
                        width: 120,
                        height: 120,
                        child: Stack(
                          children: [
                            Container(
                              width: 120,
                              height: 120,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: theme.secondary,
                                border: Border.all(
                                  color: theme.border,
                                  width: 2,
                                ),
                              ),
                              child: pickedPath != null
                                  ? ClipRRect(
                                      borderRadius: BorderRadius.circular(60),
                                      child: Image.file(
                                        File(pickedPath),
                                        width: 120,
                                        height: 120,
                                        fit: BoxFit.cover,
                                      ),
                                    )
                                  : Center(
                                      child: Icon(
                                        CupertinoIcons.person_fill,
                                        size: 48,
                                        color: theme.mutedForeground,
                                      ),
                                    ),
                            ),
                            Positioned(
                              right: 2,
                              bottom: 2,
                              child: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: theme.foreground,
                                  border: Border.all(
                                    color: theme.background,
                                    width: 2.5,
                                  ),
                                ),
                                child: Center(
                                  child: Icon(
                                    CupertinoIcons.camera_fill,
                                    size: 15,
                                    color: theme.background,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      pickedPath != null
                          ? pickedPath.split('/').last
                          : (state.statusMessage.isEmpty
                              ? 'Tap the avatar to pick a profile photo'
                              : state.statusMessage),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: theme.mutedForeground,
                      ),
                    ),
                    if (pickedPath != null) ...[
                      const SizedBox(height: 12),
                      SizedBox(
                        width: 140,
                        child: _demoButton(
                          theme,
                          label: 'Remove Photo',
                          primary: false,
                          onTap: () {
                            state.selectedImagePath = null;
                            avatarRev.value = avatarRev.value + 1;
                          },
                        ),
                      ),
                    ],
                  ],
                );
              },
            );
          },
        ),
        // 2/2 Gallery App
        LearnStep(
          title: 'Gallery App',
          description:
              'Pick multiple photos at once and browse them in a full-screen 3-column gallery viewer.',
          previewActionLabel: 'Open Gallery App',
          fullScreenCustomScaffold: true,
          fullScreenBuilder: (_) => const GalleryDemoPage(),
          codeLines: const [
            LearnCodeLine('final files = await showMediaPicker('),
            LearnCodeLine('  type: MediaPickerType.images,'),
            LearnCodeLine('  maxSelection: 12,'),
            LearnCodeLine('  source: MediaSource.gallery,'),
            LearnCodeLine(');'),
            LearnCodeLine('GridView.count('),
            LearnCodeLine('  crossAxisCount: 3,'),
            LearnCodeLine('  children: files.map((f) => Image.file(File(f.path))),'),
            LearnCodeLine(');'),
          ],
          previewBuilder: (ctx) {
            final theme = ctx.theme;
            return Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: theme.secondary,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: theme.border, width: 1),
              ),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: theme.background,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: theme.border, width: 1),
                    ),
                    child: Center(
                      child: Icon(
                        CupertinoIcons.square_grid_3x2_fill,
                        size: 22,
                        color: theme.foreground,
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Multi-Select Gallery',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: theme.foreground,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Pick up to 12 photos, view full screen, and delete.',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: theme.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ];
    },
  );
}

LearnLesson _notificationLesson() {
  final notifRev = signal(0);
  return LearnLesson(
    id: 'notification',
    title: 'dartnative_notifications',
    subtitle: 'Request permission & show local alerts',
    icon: CupertinoIcons.bell_fill,
    category: LearnCategory.plugins,
    previewMode: LearnPreviewMode.splitView,
    stepsBuilder: (context, state, updateState) {
      return [
        // 1/2 Request & Send
        LearnStep(
          title: 'Local Notification',
          description:
              'Ask for notification permission, then send an immediate local alert.',
          codeLines: const [
            LearnCodeLine(
              'final granted = await DartNativeNotifications.requestPermission();',
            ),
            LearnCodeLine('if (granted) {'),
            LearnCodeLine('  DartNativeNotifications.show('),
            LearnCodeLine("    id: 'learn_demo',"),
            LearnCodeLine("    title: 'DartNative Go',"),
            LearnCodeLine("    body: 'Hello from the Learn tab!',"),
            LearnCodeLine('  );'),
            LearnCodeLine('}'),
          ],
          previewBuilder: (ctx) {
            return _PluginSignalBuilder(
              signal: notifRev,
              builder: (innerCtx) {
                final theme = innerCtx.theme;
                final message = state.statusMessage.isEmpty
                    ? 'Send a test notification to your device.'
                    : state.statusMessage;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: theme.secondary,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: theme.border, width: 1),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            state.permissionGranted
                                ? CupertinoIcons.bell_fill
                                : CupertinoIcons.bell,
                            size: 22,
                            color: theme.foreground,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              message,
                              style: TextStyle(
                                fontSize: 13.5,
                                color: theme.foreground,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    _demoButton(
                      theme,
                      label: 'Request & Send',
                      onTap: () async {
                        try {
                          final ok = await DartNativeNotifications
                              .requestPermission();
                          if (ok) {
                            DartNativeNotifications.show(
                              id: 'learn_demo',
                              title: 'DartNative Go',
                              body: 'Hello from the Learn tab!',
                            );
                            state.permissionGranted = true;
                            state.statusMessage = 'Notification sent!';
                          } else {
                            state.statusMessage = 'Permission denied.';
                          }
                        } catch (e) {
                          state.statusMessage = 'Error: $e';
                        }
                        notifRev.value = notifRev.value + 1;
                      },
                    ),
                  ],
                );
              },
            );
          },
        ),
        // 2/2 Custom Alert
        LearnStep(
          title: 'Custom Alert',
          description:
              'Trigger a notification with a distinct id, title, and body message.',
          codeLines: const [
            LearnCodeLine('DartNativeNotifications.show('),
            LearnCodeLine("  id: 'reminder_1',"),
            LearnCodeLine("  title: 'Task Reminder',"),
            LearnCodeLine("  body: 'Review your DartNative widgets today!',"),
            LearnCodeLine(');'),
          ],
          previewBuilder: (ctx) {
            return _PluginSignalBuilder(
              signal: notifRev,
              builder: (innerCtx) {
                final theme = innerCtx.theme;
                return _demoButton(
                  theme,
                  label: 'Send Reminder Alert',
                  onTap: () async {
                    try {
                      final ok =
                          await DartNativeNotifications.requestPermission();
                      if (ok) {
                        DartNativeNotifications.show(
                          id: 'reminder_1',
                          title: 'Task Reminder',
                          body: 'Review your DartNative widgets today!',
                        );
                        state.permissionGranted = true;
                        state.statusMessage = 'Reminder sent!';
                      } else {
                        state.statusMessage = 'Permission denied.';
                      }
                    } catch (e) {
                      state.statusMessage = 'Error: $e';
                    }
                    notifRev.value = notifRev.value + 1;
                  },
                );
              },
            );
          },
        ),
      ];
    },
  );
}

