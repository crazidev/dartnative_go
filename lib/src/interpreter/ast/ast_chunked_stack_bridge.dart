library;

import 'package:dartnative/dartnative.dart';
import 'package:tom_d4rt_ast/d4rt.dart';

/// Maximum direct `Positioned` children per native `Stack` before auto-chunking.
///
/// DartNative SDK < 1.10.1 exhibits O(N²) native iOS `UIView`/`CALayer` work
/// inside `IOSNativeBindings._flushBatch` when appending subviews to a single
/// large `Stack` (~0.23 µs × N² per added child, causing 200–350 ms stalls when
/// adding 50 views onto a 400–650 child Stack).
///
/// Chunking large `Positioned`-only `Stack`s into `Positioned.fill(child: Stack)`
/// groups of [_kStackChunkSize] keeps every native parent small (<= 50 children)
/// while preserving exact bounds, alignment, clip behavior, and z-order.
const int _kStackChunkSize = 50;

bool _allPositioned(List<Widget> children) {
  for (var i = 0; i < children.length; i++) {
    if (children[i] is! Positioned) return false;
  }
  return true;
}

/// Registers the auto-chunking [Stack] bridge override (last registration wins).
void registerAstChunkedStackBridge(D4rtRunner runner) {
  final stackBridge = BridgedClass(
    nativeType: Stack,
    name: 'Stack',
    isAssignable: (v) => v is Stack,
    hierarchyDepth: 1,
    constructors: {
      '': (visitor, positional, named) {
        final key = D4.getOptionalNamedArg<Key?>(named, 'key');
        final children =
            named.containsKey('children') && named['children'] != null
            ? D4.coerceList<Widget>(named['children'], 'children')
            : const <Widget>[];
        final alignment = D4.getNamedArgWithDefault<AlignmentGeometry>(
          named,
          'alignment',
          Alignment.topLeft,
        );
        final fit = D4.getNamedArgWithDefault<StackFit>(
          named,
          'fit',
          StackFit.loose,
        );
        final clipBehavior = D4.getNamedArgWithDefault<Clip>(
          named,
          'clipBehavior',
          Clip.hardEdge,
        );

        if (children.length > _kStackChunkSize && _allPositioned(children)) {
          final len = children.length;
          final groups = <Widget>[];
          for (var start = 0; start < len; start += _kStackChunkSize) {
            final end = start + _kStackChunkSize;
            groups.add(
              Positioned.fill(
                child: Stack(
                  alignment: alignment,
                  fit: fit,
                  clipBehavior: clipBehavior,
                  children: children.sublist(start, end > len ? len : end),
                ),
              ),
            );
          }
          return Stack(
            key: key,
            children: groups,
            alignment: alignment,
            fit: fit,
            clipBehavior: clipBehavior,
          );
        }

        return Stack(
          key: key,
          children: children,
          alignment: alignment,
          fit: fit,
          clipBehavior: clipBehavior,
        );
      },
    },
    getters: {
      'key': (visitor, target) => D4.validateTarget<Stack>(target, 'Stack').key,
      'children': (visitor, target) =>
          D4.validateTarget<Stack>(target, 'Stack').children,
      'alignment': (visitor, target) =>
          D4.validateTarget<Stack>(target, 'Stack').alignment,
      'fit': (visitor, target) => D4.validateTarget<Stack>(target, 'Stack').fit,
      'clipBehavior': (visitor, target) =>
          D4.validateTarget<Stack>(target, 'Stack').clipBehavior,
    },
  );

  for (final lib in const [
    'package:dartnative/dartnative.dart',
    'package:dartnative/flutter_compat.dart',
    'package:dartnative/src/widgets/stack.dart',
    'package:flutter/material.dart',
    'package:flutter/widgets.dart',
    'package:flutter/cupertino.dart',
  ]) {
    runner.registerBridgedClass(stackBridge, lib);
  }
}
