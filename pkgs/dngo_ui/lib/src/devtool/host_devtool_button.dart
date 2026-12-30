import 'dart:async';

import 'package:dartnative/dartnative.dart';

import '../theme/host_ui_theme.dart';

/// Icon choices for the Floating Tool Button.
enum FloatingToolIcon { gear, tool, bug }

const List<FloatingToolIcon> kFloatingToolIcons = [
  FloatingToolIcon.gear,
  FloatingToolIcon.tool,
  FloatingToolIcon.bug,
];

String floatingToolIconLabel(FloatingToolIcon icon) {
  switch (icon) {
    case FloatingToolIcon.gear:
      return 'Gear';
    case FloatingToolIcon.tool:
      return 'Tool';
    case FloatingToolIcon.bug:
      return 'Bug';
  }
}

IconData floatingToolIconData(FloatingToolIcon icon) {
  switch (icon) {
    case FloatingToolIcon.gear:
      return CupertinoIcons.gear_alt_fill;
    case FloatingToolIcon.tool:
      return Icons.handyman_rounded;
    case FloatingToolIcon.bug:
      return Icons.bug_report_rounded;
  }
}

FloatingToolIcon floatingToolIconFromName(
  String? name, {
  FloatingToolIcon fallback = FloatingToolIcon.gear,
}) {
  if (name == null) return fallback;
  for (final icon in kFloatingToolIcons) {
    if (icon.name == name) return icon;
  }
  return fallback;
}

/// Actions that can be assigned to Floating Tool Button gestures.
enum DevToolGestureAction {
  none,
  reload,
  toggleTheme,
  openDevTools,
  goHome,
  toggleVerbose,
}

const List<DevToolGestureAction> kDevToolGestureActions = [
  DevToolGestureAction.none,
  DevToolGestureAction.reload,
  DevToolGestureAction.toggleTheme,
  DevToolGestureAction.openDevTools,
  DevToolGestureAction.goHome,
  DevToolGestureAction.toggleVerbose,
];

String devToolGestureActionLabel(DevToolGestureAction action) {
  switch (action) {
    case DevToolGestureAction.none:
      return 'None';
    case DevToolGestureAction.reload:
      return 'Reload';
    case DevToolGestureAction.toggleTheme:
      return 'Toggle Theme';
    case DevToolGestureAction.openDevTools:
      return 'Open Tool Menu';
    case DevToolGestureAction.goHome:
      return 'Go Home';
    case DevToolGestureAction.toggleVerbose:
      return 'Toggle Verbose Logs';
  }
}

String devToolGestureActionDescription(DevToolGestureAction action) {
  switch (action) {
    case DevToolGestureAction.none:
      return 'Do nothing for this gesture.';
    case DevToolGestureAction.reload:
      return 'Reload the currently running project.';
    case DevToolGestureAction.toggleTheme:
      return 'Cycle between System, Light, and Dark themes.';
    case DevToolGestureAction.openDevTools:
      return 'Open the Tool Menu bottom sheet.';
    case DevToolGestureAction.goHome:
      return 'Return to the DartNative Go home screen.';
    case DevToolGestureAction.toggleVerbose:
      return 'Turn verbose runtime logging on or off.';
  }
}

DevToolGestureAction devToolGestureActionFromName(
  String? name, {
  DevToolGestureAction fallback = DevToolGestureAction.none,
}) {
  if (name == null) return fallback;
  for (final action in kDevToolGestureActions) {
    if (action.name == name) return action;
  }
  return fallback;
}

/// A floating, draggable Tool Button that can be moved anywhere on screen.
///
/// Lives in this package (not the shell) so `dart_go start` can preview and
/// hot-reload the Tool Menu UI. The shell embeds the same widget for a normal
/// preview; a previewed UI that claims Tool Menu renders it instead.
///
/// Features:
/// - Freeform positioning from pan gestures, following the finger 1:1.
/// - Elastic edges: dragging past the safe area (or AppBar / bottom navbar
///   insets) stretches the button with resistance instead of stopping dead, and
///   releasing springs it back to the nearest in-bounds position (keeping the
///   release velocity).
/// - Always snaps to an edge: released anywhere in the middle of the screen,
///   the button springs to the closer side (left or right) instead of resting
///   where it was dropped. Only the vertical position is kept, clamped to the
///   allowed bounds.
/// - Distinct tap, double-tap, triple-tap, long-press, and drag detection.
/// - Can be minimized to an edge icon ('+') or expanded back to full button.
///
/// The button positions itself against [MediaQuery] screen coordinates, so its
/// parent must be a full-screen [Stack] — not a [Scaffold] body, whose origin
/// sits below the app bar and would push the default bottom-right corner off
/// the bottom edge.
class HostDevToolButton extends StatefulWidget {
  /// Palette resolved by the caller; the button may sit above a route and cannot
  /// rely on the ambient [HostUiTheme] scope.
  final HostUiThemeData theme;
  final Function onTap;
  final Function? onDoubleTap;
  final Function? onLongPress;
  final Function? onTripleTap;
  final bool isConnected;
  final bool showConnectionStatus;
  final FloatingToolIcon icon;

  /// Extra clearance below [MediaQuery.padding.top] (e.g. AppBar + large title)
  /// so the button cannot rest over the navigation title.
  final double topInset;

  /// Extra clearance above [MediaQuery.padding.bottom] (e.g. bottom navbar)
  /// so the button cannot rest over the tab bar.
  final double bottomInset;

  const HostDevToolButton({
    super.key,
    required this.theme,
    required this.onTap,
    this.onDoubleTap,
    this.onLongPress,
    this.onTripleTap,
    required this.isConnected,
    this.showConnectionStatus = true,
    this.icon = FloatingToolIcon.gear,
    this.topInset = 0,
    this.bottomInset = 0,
  });

  @override
  State<HostDevToolButton> createState() => _HostDevToolButtonState();
}

class _HostDevToolButtonState extends State<HostDevToolButton> {
  /// Where the pill is drawn, in screen coordinates.
  Offset? _position;

  /// Finger-following position while dragging, before edge resistance.
  ///
  /// Kept separately from [_position] so the elastic pull is derived from the
  /// raw finger travel: the pill tracks the finger exactly inside the safe
  /// area, and easing back in resumes from the same place.
  Offset _rawPosition = Offset.zero;

  bool _isDragging = false;
  bool _isMinimized = false;
  Offset _dragDeltaAccumulator = Offset.zero;

  /// Multi-tap and long-press gesture state.
  int _tapCount = 0;
  Timer? _tapTimer;
  Timer? _longPressTimer;
  bool _longPressFired = false;

  /// Idle dimming state.
  bool _isDimmed = false;
  Timer? _dimTimer;

  /// Drives the spring-back after an out-of-bounds release; null when idle.
  Timer? _springTimer;
  Offset _springVelocity = Offset.zero;

  /// In-bounds resting area, refreshed from [MediaQuery] on every build.
  Offset _minBounds = const Offset(_margin, _margin);
  Offset _maxBounds = const Offset(_margin, _margin);

  // Approximate dimensions for boundary clamping
  static const double _pillWidth = 52.0;
  static const double _pillHeight = 52.0;
  static const double _minimizedWidth = 36.0;
  static const double _minimizedHeight = 36.0;
  static const double _margin = 12.0;

  /// Idle time before dimming the floating button (15s initially, then 5s).
  static const Duration _initialDimDelay = Duration(seconds: 15);
  static const Duration _dimDelay = Duration(seconds: 5);
  static const double _dimmedOpacity = 0.45;

  /// Window to wait for a subsequent tap before dispatching single/double tap.
  /// Delays opening DevTools on single tap so double/triple taps are detected.
  static const Duration _multiTapWindow = Duration(milliseconds: 380);

  /// Hold duration before triggering the long-press action.
  static const Duration _longPressDelay = Duration(milliseconds: 500);

  /// Movement threshold before a touch becomes a drag and cancels tap/hold.
  static const double _dragThreshold = 6.0;

  /// How far past a safe-area edge the pill can stretch while dragging.
  static const double _overshoot = 56.0;

  /// Spring constants. Slightly under-damped, so the return settles with a
  /// crisp iOS-like spring rather than snapping dead.
  static const double _springStiffness = 240.0;
  static const double _springDamping = 24.0;
  static const double _springStep = 1 / 60;
  static const double _maxFling = 2400.0;
  static const Duration _springInterval = Duration(milliseconds: 16);

  @override
  void initState() {
    super.initState();
    _scheduleDim(initial: true);
  }

  @override
  void dispose() {
    _cancelDimTimer();
    _cancelTapTimer();
    _cancelLongPressTimer();
    _stopSpring();
    super.dispose();
  }

  void _cancelDimTimer() {
    _dimTimer?.cancel();
    _dimTimer = null;
  }

  void _scheduleDim({bool initial = false}) {
    _cancelDimTimer();
    _dimTimer = Timer(initial ? _initialDimDelay : _dimDelay, () {
      if (!mounted || _isDragging) return;
      setState(() => _isDimmed = true);
    });
  }

  void _resetIdleTimer() {
    if (_isDimmed && mounted) {
      setState(() => _isDimmed = false);
    }
    _scheduleDim();
  }

  void _cancelTapTimer() {
    _tapTimer?.cancel();
    _tapTimer = null;
    _tapCount = 0;
  }

  void _cancelLongPressTimer() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
  }

  void _triggerHaptic({bool strong = false, bool heavy = false}) {
    try {
      if (heavy) {
        HapticFeedback.heavyImpact();
      } else if (strong) {
        HapticFeedback.mediumImpact();
      } else {
        HapticFeedback.lightImpact();
      }
    } catch (_) {}
  }

  void _fireLongPress() {
    if (_longPressFired ||
        _isDragging ||
        _dragDeltaAccumulator.distance > _dragThreshold) {
      return;
    }
    _longPressFired = true;
    _cancelLongPressTimer();
    _cancelTapTimer();
    _resetIdleTimer();
    if (_isMinimized) {
      setState(() {
        _isMinimized = false;
      });
      return;
    }
    _triggerHaptic(strong: true);
    widget.onLongPress?.call();
  }

  void _handleTapDown(TapDownDetails _) {
    _resetIdleTimer();
    _longPressFired = false;
    _dragDeltaAccumulator = Offset.zero;
    _cancelLongPressTimer();
    _longPressTimer = Timer(_longPressDelay, () {
      if (!mounted) return;
      _fireLongPress();
    });
  }

  void _handleTapUp(TapUpDetails _) {
    _cancelLongPressTimer();
  }

  void _handleTapCancel() {
    _cancelLongPressTimer();
  }

  void _handleTap() {
    _cancelLongPressTimer();
    if (_longPressFired) {
      _longPressFired = false;
      return;
    }
    _resetIdleTimer();
    if (_isMinimized) {
      _cancelTapTimer();
      setState(() {
        _isMinimized = false;
      });
      return;
    }

    _tapCount += 1;
    _tapTimer?.cancel();
    _tapTimer = null;

    if (_tapCount >= 3) {
      _tapCount = 0;
      _triggerHaptic(heavy: true);
      widget.onTripleTap?.call();
      return;
    }

    _tapTimer = Timer(_multiTapWindow, () {
      final count = _tapCount;
      _tapCount = 0;
      _tapTimer = null;
      if (!mounted) return;
      if (count == 1) {
        _triggerHaptic();
        widget.onTap();
      } else if (count == 2) {
        _triggerHaptic(strong: true);
        if (widget.onDoubleTap != null) {
          widget.onDoubleTap!();
        } else {
          widget.onTap();
        }
      }
    });
  }

  void _handleLongPress() {
    _fireLongPress();
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);

    final targetWidth = _isMinimized ? _minimizedWidth : _pillWidth;
    final targetHeight = _isMinimized ? _minimizedHeight : _pillHeight;

    final topBound = padding.top + widget.topInset + _margin;
    final bottomLimit =
        screenSize.height -
        targetHeight -
        padding.bottom -
        widget.bottomInset -
        _margin;

    _minBounds = Offset(_margin, topBound);
    _maxBounds = Offset(
      (screenSize.width - targetWidth - _margin).clamp(
        _margin,
        double.infinity,
      ),
      bottomLimit.clamp(topBound, double.infinity),
    );

    if (_position == null) {
      // Default corner: bottom-right, safely above the bottom navbar.
      _position = Offset(
        _maxBounds.dx,
        (_maxBounds.dy - 16).clamp(_minBounds.dy, _maxBounds.dy),
      );
    } else if (!_isDragging && _springTimer == null) {
      // A rotation or inset change may leave the resting spot out of bounds.
      _position = _clampToBounds(_position!);
    }

    final currentPos = _position!;

    return Positioned(
      left: currentPos.dx,
      top: currentPos.dy,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: _handleTapDown,
        onTapUp: _handleTapUp,
        onTapCancel: _handleTapCancel,
        onPanStart: (_) {
          _resetIdleTimer();
          _stopSpring();
          _dragDeltaAccumulator = Offset.zero;
          _isDragging = false;
          _springVelocity = Offset.zero;
          _rawPosition = _position!;
        },
        onPanUpdate: (details) {
          _dragDeltaAccumulator = _dragDeltaAccumulator + details.delta;
          if (_dragDeltaAccumulator.distance > _dragThreshold) {
            _isDragging = true;
            _cancelLongPressTimer();
            _cancelTapTimer();
          }
          _rawPosition = _rawPosition + details.delta;
          setState(() {
            // Elastic edges: past the allowed bounds the pill keeps following
            // the finger, but with increasing resistance instead of a hard stop.
            _position = _rubberBand(_rawPosition);
          });
        },
        onPanEnd: (details) {
          _isDragging = false;
          _longPressFired = false;
          _cancelLongPressTimer();
          _resetIdleTimer();
          _startSpring(details.velocity.pixelsPerSecond);
        },
        onTap: _handleTap,
        onLongPress: _handleLongPress,
        child: AnimatedOpacity(
          opacity: _isDimmed ? _dimmedOpacity : 1.0,
          duration: const Duration(milliseconds: 300),
          child: _isMinimized ? _buildMinimizedPill() : _buildFullPill(),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Elastic edges
  // ---------------------------------------------------------------------------

  /// Applies edge resistance to a raw finger position.
  Offset _rubberBand(Offset raw) {
    return Offset(
      _rubberBandAxis(raw.dx, _minBounds.dx, _maxBounds.dx),
      _rubberBandAxis(raw.dy, _minBounds.dy, _maxBounds.dy),
    );
  }

  double _rubberBandAxis(double value, double min, double max) {
    if (value < min) return min - _resist(min - value);
    if (value > max) return max + _resist(value - max);
    return value;
  }

  /// Asymptotic pull: 1:1 at the edge, easing to at most [_overshoot] past it.
  ///
  /// `overshoot * over / (over + overshoot)` has slope 1 at `over == 0`, so
  /// crossing the edge never jumps, and it saturates, so the pill can never be
  /// dragged far enough to lose the finger.
  double _resist(double over) {
    if (over <= 0) return 0;
    return _overshoot * over / (over + _overshoot);
  }

  Offset _clampToBounds(Offset value) {
    return Offset(
      value.dx.clamp(_minBounds.dx, _maxBounds.dx),
      value.dy.clamp(_minBounds.dy, _maxBounds.dy),
    );
  }

  /// Whether [value] differs from [target] by more than [slack].
  bool _away(double value, double target, double slack) {
    final diff = value - target;
    return diff > slack || diff < -slack;
  }

  // ---------------------------------------------------------------------------
  // Spring-back
  // ---------------------------------------------------------------------------

  /// Springs the pill to the closer side of the screen.
  ///
  /// The pill always rests against an edge: released in the middle of the
  /// screen it springs left or right (whichever is nearer) rather than staying
  /// where it was dropped. The vertical position is kept, clamped to the safe
  /// area, so the pill stays at the height the user chose. [fling] (screen
  /// pixels per second) is carried into the motion when it points the same way
  /// as the snap, so a flick feels thrown instead of eased.
  void _startSpring(Offset fling) {
    _stopSpring();
    final position = _position;
    if (position == null) return;

    final middle = (_minBounds.dx + _maxBounds.dx) / 2;
    final targetX = position.dx <= middle ? _minBounds.dx : _maxBounds.dx;
    final target = Offset(
      targetX,
      position.dy.clamp(_minBounds.dy, _maxBounds.dy),
    );

    final needsSpring =
        _away(position.dx, target.dx, 0.5) ||
        _away(position.dy, target.dy, 0.5);
    if (!needsSpring) {
      _springVelocity = Offset.zero;
      _position = target;
      return;
    }

    _springVelocity = Offset(
      _flingAxis(fling.dx, position.dx, target.dx),
      _flingAxis(fling.dy, position.dy, target.dy),
    );
    _springTimer = Timer.periodic(_springInterval, (_) => _stepSpring(target));
  }

  /// Keeps a fling only when it does not fight the spring's direction.
  double _flingAxis(double velocity, double value, double target) {
    if (value < target && velocity < 0) return 0;
    if (value > target && velocity > 0) return 0;
    return velocity.clamp(-_maxFling, _maxFling);
  }

  /// One integration step of a damped spring toward [target].
  void _stepSpring(Offset target) {
    final position = _position;
    if (!mounted || position == null) {
      _stopSpring();
      return;
    }

    const dt = _springStep;
    double vx = _springVelocity.dx;
    double vy = _springVelocity.dy;
    vx =
        vx +
        ((target.dx - position.dx) * _springStiffness - vx * _springDamping) *
            dt;
    vy =
        vy +
        ((target.dy - position.dy) * _springStiffness - vy * _springDamping) *
            dt;
    final nextX = position.dx + vx * dt;
    final nextY = position.dy + vy * dt;

    final settled =
        !_away(nextX, target.dx, 0.5) &&
        !_away(nextY, target.dy, 0.5) &&
        !_away(vx, 0, 12) &&
        !_away(vy, 0, 12);
    if (settled) {
      _stopSpring();
      setState(() {
        _springVelocity = Offset.zero;
        _position = target;
      });
      return;
    }

    setState(() {
      _springVelocity = Offset(vx, vy);
      _position = Offset(nextX, nextY);
    });
  }

  void _stopSpring() {
    final timer = _springTimer;
    _springTimer = null;
    timer?.cancel();
  }

  // ---------------------------------------------------------------------------
  // Visuals
  // ---------------------------------------------------------------------------

  Widget _buildFullPill() {
    final theme = widget.theme;
    const haloColor = Color(0x4D8E8E93);

    const double innerSize = _pillWidth - 10;
    const double iconSize = 27.93;
    final iconColor = theme.brightness == Brightness.dark
        ? const Color(0xFFFFFFFF)
        : const Color(0xFF000000);

    final innerButton = Container(
      width: innerSize,
      height: innerSize,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        color: Color(0xFF8E8E93),
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Center(
        child: SizedBox(
          width: iconSize,
          height: iconSize,
          child: Icon(
            floatingToolIconData(widget.icon),
            size: iconSize,
            color: iconColor,
          ),
        ),
      ),
    );

    if (isIOS26) {
      return GlassEffectContainer(
        borderRadius: BorderRadius.circular(100),
        interactive: false,
        brightness: theme.brightness,
        tint: haloColor,
        child: Container(
          width: _pillWidth,
          height: _pillHeight,
          padding: const EdgeInsets.all(5),
          child: innerButton,
        ),
      );
    }

    return Container(
      width: _pillWidth,
      height: _pillHeight,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: haloColor,
        shape: BoxShape.circle,
        boxShadow: const [
          BoxShadow(
            color: Color(0x2E000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: innerButton,
    );
  }

  Widget _buildMinimizedPill() {
    final theme = widget.theme;
    return Container(
      width: _minimizedWidth,
      height: _minimizedHeight,
      decoration: BoxDecoration(
        color: theme.card,
        shape: BoxShape.circle,
        border: Border.all(color: theme.border, width: 0.8),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 10,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Center(
        child: Text(
          '+',
          style: TextStyle(fontSize: 16, color: theme.cardForeground),
        ),
      ),
    );
  }
}
