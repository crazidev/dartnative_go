library;

import 'package:dartnative/dartnative.dart';
import 'package:tom_d4rt_ast/d4rt.dart';

bool _fastWidgetCtorsRegistered = false;

@pragma('vm:prefer-inline')
double _toDouble(Object? v, String name) {
  if (v is double) return v;
  if (v is int) return v.toDouble();
  return D4.extractBridgedArg<double>(v, name);
}

@pragma('vm:prefer-inline')
double? _toNullableDouble(Object? v, String name) {
  if (v == null) return null;
  if (v is double) return v;
  if (v is int) return v.toDouble();
  return D4.extractBridgedArg<double?>(v, name);
}

@pragma('vm:prefer-inline')
Key? _toNullableKey(Object? v) {
  if (v == null) return null;
  if (v is Key) return v;
  if (v is BridgedInstance && v.nativeObject is Key) {
    return v.nativeObject as Key;
  }
  return D4.extractBridgedArg<Key?>(v, 'key');
}

@pragma('vm:prefer-inline')
Widget _toWidget(Object? v, String name) {
  if (v is Widget) return v;
  if (v is BridgedInstance && v.nativeObject is Widget) {
    return v.nativeObject as Widget;
  }
  return D4.extractBridgedArg<Widget>(v, name);
}

@pragma('vm:prefer-inline')
Widget? _toNullableWidget(Object? v, String name) {
  if (v == null) return null;
  if (v is Widget) return v;
  if (v is BridgedInstance && v.nativeObject is Widget) {
    return v.nativeObject as Widget;
  }
  return D4.extractBridgedArg<Widget?>(v, name);
}

@pragma('vm:prefer-inline')
Offset _toOffset(Object? v) {
  if (v is Offset) return v;
  if (v is BridgedInstance && v.nativeObject is Offset) {
    return v.nativeObject as Offset;
  }
  return D4.extractBridgedArg<Offset>(v, 'offset');
}

@pragma('vm:prefer-inline')
EdgeInsetsGeometry _toEdgeInsets(Object? v) {
  if (v is EdgeInsetsGeometry) return v;
  if (v is BridgedInstance && v.nativeObject is EdgeInsetsGeometry) {
    return v.nativeObject as EdgeInsetsGeometry;
  }
  return D4.extractBridgedArg<EdgeInsetsGeometry>(v, 'padding');
}

@pragma('vm:prefer-inline')
Color _toColor(Object? v) {
  if (v is Color) return v;
  if (v is BridgedInstance && v.nativeObject is Color) {
    return v.nativeObject as Color;
  }
  return D4.extractBridgedArg<Color>(v, 'color');
}

@pragma('vm:prefer-inline')
bool _toBool(Object? v, String name) {
  if (v is bool) return v;
  return D4.extractBridgedArg<bool>(v, name);
}

@pragma('vm:prefer-inline')
FilterQuality? _toNullableFilterQuality(Object? v) {
  if (v == null) return null;
  if (v is FilterQuality) return v;
  if (v is BridgedEnumValue && v.nativeValue is FilterQuality) {
    return v.nativeValue as FilterQuality;
  }
  return D4.extractBridgedArg<FilterQuality?>(v, 'filterQuality');
}

/// Registers direct, zero-map constructor fast paths with [AstFastCompiler]
/// for hot DartNative widget and geometry types (`Offset`, `Transform.translate`,
/// `Positioned`, `Positioned.fill`, `Padding`, `SizedBox`, `ColoredBox`).
///
/// Called once per process from [AstInterpreterRunner.initRunner]; idempotent.
void registerAstFastWidgetCtors() {
  if (_fastWidgetCtorsRegistered) return;
  _fastWidgetCtorsRegistered = true;

  // Offset(dx, dy)
  AstFastCompiler.registerFastCtor(Offset, '', (posFns, namedNames, namedFns) {
    if (posFns.length != 2 || namedNames.isNotEmpty) return null;
    final dxFn = posFns[0];
    final dyFn = posFns[1];
    return (v, frame, thisVal) => Offset(
      _toDouble(dxFn(v, frame, thisVal), 'dx'),
      _toDouble(dyFn(v, frame, thisVal), 'dy'),
    );
  });

  // Transform.translate({Key? key, required Offset offset,
  //   bool transformHitTests = true, FilterQuality? filterQuality,
  //   required Widget? child})
  AstFastCompiler.registerFastCtor(Transform, 'translate', (
    posFns,
    namedNames,
    namedFns,
  ) {
    if (posFns.isNotEmpty) return null;
    FastExprFn? keyFn;
    FastExprFn? offsetFn;
    FastExprFn? hitTestsFn;
    FastExprFn? filterQualityFn;
    FastExprFn? childFn;
    for (var i = 0; i < namedNames.length; i++) {
      switch (namedNames[i]) {
        case 'key':
          keyFn = namedFns[i];
        case 'offset':
          offsetFn = namedFns[i];
        case 'transformHitTests':
          hitTestsFn = namedFns[i];
        case 'filterQuality':
          filterQualityFn = namedFns[i];
        case 'child':
          childFn = namedFns[i];
        default:
          return null;
      }
    }
    if (offsetFn == null || childFn == null) return null;
    final reqOffset = offsetFn;
    final reqChild = childFn;
    if (keyFn == null && hitTestsFn == null && filterQualityFn == null) {
      return (v, frame, thisVal) => Transform.translate(
        offset: _toOffset(reqOffset(v, frame, thisVal)),
        child: _toNullableWidget(reqChild(v, frame, thisVal), 'child'),
      );
    }
    return (v, frame, thisVal) => Transform.translate(
      key: keyFn != null ? _toNullableKey(keyFn(v, frame, thisVal)) : null,
      offset: _toOffset(reqOffset(v, frame, thisVal)),
      transformHitTests: hitTestsFn != null
          ? _toBool(hitTestsFn(v, frame, thisVal), 'transformHitTests')
          : true,
      filterQuality: filterQualityFn != null
          ? _toNullableFilterQuality(filterQualityFn(v, frame, thisVal))
          : null,
      child: _toNullableWidget(reqChild(v, frame, thisVal), 'child'),
    );
  });

  // Positioned({Key? key, double? left, double? top, double? right,
  //   double? bottom, double? width, double? height, required Widget child})
  AstFastCompiler.registerFastCtor(Positioned, '', (
    posFns,
    namedNames,
    namedFns,
  ) {
    if (posFns.isNotEmpty) return null;
    FastExprFn? keyFn;
    FastExprFn? leftFn;
    FastExprFn? topFn;
    FastExprFn? rightFn;
    FastExprFn? bottomFn;
    FastExprFn? widthFn;
    FastExprFn? heightFn;
    FastExprFn? childFn;
    for (var i = 0; i < namedNames.length; i++) {
      switch (namedNames[i]) {
        case 'key':
          keyFn = namedFns[i];
        case 'left':
          leftFn = namedFns[i];
        case 'top':
          topFn = namedFns[i];
        case 'right':
          rightFn = namedFns[i];
        case 'bottom':
          bottomFn = namedFns[i];
        case 'width':
          widthFn = namedFns[i];
        case 'height':
          heightFn = namedFns[i];
        case 'child':
          childFn = namedFns[i];
        default:
          return null;
      }
    }
    if (childFn == null) return null;
    final reqChild = childFn;
    if (keyFn == null &&
        rightFn == null &&
        bottomFn == null &&
        widthFn == null &&
        heightFn == null &&
        leftFn != null &&
        topFn != null) {
      final lFn = leftFn;
      final tFn = topFn;
      return (v, frame, thisVal) => Positioned(
        left: _toNullableDouble(lFn(v, frame, thisVal), 'left'),
        top: _toNullableDouble(tFn(v, frame, thisVal), 'top'),
        child: _toWidget(reqChild(v, frame, thisVal), 'child'),
      );
    }
    return (v, frame, thisVal) => Positioned(
      key: keyFn != null ? _toNullableKey(keyFn(v, frame, thisVal)) : null,
      left: leftFn != null
          ? _toNullableDouble(leftFn(v, frame, thisVal), 'left')
          : null,
      top: topFn != null
          ? _toNullableDouble(topFn(v, frame, thisVal), 'top')
          : null,
      right: rightFn != null
          ? _toNullableDouble(rightFn(v, frame, thisVal), 'right')
          : null,
      bottom: bottomFn != null
          ? _toNullableDouble(bottomFn(v, frame, thisVal), 'bottom')
          : null,
      width: widthFn != null
          ? _toNullableDouble(widthFn(v, frame, thisVal), 'width')
          : null,
      height: heightFn != null
          ? _toNullableDouble(heightFn(v, frame, thisVal), 'height')
          : null,
      child: _toWidget(reqChild(v, frame, thisVal), 'child'),
    );
  });

  // Positioned.fill({Key? key, required Widget child})
  AstFastCompiler.registerFastCtor(Positioned, 'fill', (
    posFns,
    namedNames,
    namedFns,
  ) {
    if (posFns.isNotEmpty) return null;
    FastExprFn? keyFn;
    FastExprFn? childFn;
    for (var i = 0; i < namedNames.length; i++) {
      switch (namedNames[i]) {
        case 'key':
          keyFn = namedFns[i];
        case 'child':
          childFn = namedFns[i];
        default:
          return null;
      }
    }
    if (childFn == null) return null;
    final reqChild = childFn;
    return (v, frame, thisVal) => Positioned.fill(
      key: keyFn != null ? _toNullableKey(keyFn(v, frame, thisVal)) : null,
      child: _toWidget(reqChild(v, frame, thisVal), 'child'),
    );
  });

  // Padding({Key? key, required EdgeInsetsGeometry padding, required Widget child})
  AstFastCompiler.registerFastCtor(Padding, '', (posFns, namedNames, namedFns) {
    if (posFns.isNotEmpty) return null;
    FastExprFn? keyFn;
    FastExprFn? paddingFn;
    FastExprFn? childFn;
    for (var i = 0; i < namedNames.length; i++) {
      switch (namedNames[i]) {
        case 'key':
          keyFn = namedFns[i];
        case 'padding':
          paddingFn = namedFns[i];
        case 'child':
          childFn = namedFns[i];
        default:
          return null;
      }
    }
    if (paddingFn == null || childFn == null) return null;
    final reqPadding = paddingFn;
    final reqChild = childFn;
    if (keyFn == null) {
      return (v, frame, thisVal) => Padding(
        padding: _toEdgeInsets(reqPadding(v, frame, thisVal)),
        child: _toWidget(reqChild(v, frame, thisVal), 'child'),
      );
    }
    final kFn = keyFn;
    return (v, frame, thisVal) => Padding(
      key: _toNullableKey(kFn(v, frame, thisVal)),
      padding: _toEdgeInsets(reqPadding(v, frame, thisVal)),
      child: _toWidget(reqChild(v, frame, thisVal), 'child'),
    );
  });

  // SizedBox({Key? key, double? width, double? height, Widget? child})
  AstFastCompiler.registerFastCtor(SizedBox, '', (
    posFns,
    namedNames,
    namedFns,
  ) {
    if (posFns.isNotEmpty) return null;
    FastExprFn? keyFn;
    FastExprFn? widthFn;
    FastExprFn? heightFn;
    FastExprFn? childFn;
    for (var i = 0; i < namedNames.length; i++) {
      switch (namedNames[i]) {
        case 'key':
          keyFn = namedFns[i];
        case 'width':
          widthFn = namedFns[i];
        case 'height':
          heightFn = namedFns[i];
        case 'child':
          childFn = namedFns[i];
        default:
          return null;
      }
    }
    if (keyFn == null &&
        widthFn != null &&
        heightFn != null &&
        childFn != null) {
      final wFn = widthFn;
      final hFn = heightFn;
      final cFn = childFn;
      return (v, frame, thisVal) => SizedBox(
        width: _toNullableDouble(wFn(v, frame, thisVal), 'width'),
        height: _toNullableDouble(hFn(v, frame, thisVal), 'height'),
        child: _toNullableWidget(cFn(v, frame, thisVal), 'child'),
      );
    }
    return (v, frame, thisVal) => SizedBox(
      key: keyFn != null ? _toNullableKey(keyFn(v, frame, thisVal)) : null,
      width: widthFn != null
          ? _toNullableDouble(widthFn(v, frame, thisVal), 'width')
          : null,
      height: heightFn != null
          ? _toNullableDouble(heightFn(v, frame, thisVal), 'height')
          : null,
      child: childFn != null
          ? _toNullableWidget(childFn(v, frame, thisVal), 'child')
          : null,
    );
  });

  // ColoredBox({Key? key, required Color color, Widget? child})
  AstFastCompiler.registerFastCtor(ColoredBox, '', (
    posFns,
    namedNames,
    namedFns,
  ) {
    if (posFns.isNotEmpty) return null;
    FastExprFn? keyFn;
    FastExprFn? colorFn;
    FastExprFn? childFn;
    for (var i = 0; i < namedNames.length; i++) {
      switch (namedNames[i]) {
        case 'key':
          keyFn = namedFns[i];
        case 'color':
          colorFn = namedFns[i];
        case 'child':
          childFn = namedFns[i];
        default:
          return null;
      }
    }
    if (colorFn == null) return null;
    final reqColor = colorFn;
    if (keyFn == null && childFn == null) {
      return (v, frame, thisVal) =>
          ColoredBox(color: _toColor(reqColor(v, frame, thisVal)));
    }
    return (v, frame, thisVal) => ColoredBox(
      key: keyFn != null ? _toNullableKey(keyFn(v, frame, thisVal)) : null,
      color: _toColor(reqColor(v, frame, thisVal)),
      child: childFn != null
          ? _toNullableWidget(childFn(v, frame, thisVal), 'child')
          : null,
    );
  });
}
