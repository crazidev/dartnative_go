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

/// Registers the auto-chunking [Stack] bridge override (last registration wins).
void registerAstChunkedStackBridge(D4rtRunner runner) {
  final stackBridge = BridgedClass(
    nativeType: Stack,
    name: 'Stack',
    isAssignable: (v) => v is Stack,
    hierarchyDepth: 1,
    constructors: {
      '': (visitor, positional, named) {
        final key = named.containsKey('key')
            ? D4.getOptionalNamedArg<Key?>(named, 'key')
            : null;
        final alignment = named.containsKey('alignment')
            ? D4.getNamedArgWithDefault<AlignmentGeometry>(
                named,
                'alignment',
                Alignment.topLeft,
              )
            : Alignment.topLeft;
        final fit = named.containsKey('fit')
            ? D4.getNamedArgWithDefault<StackFit>(named, 'fit', StackFit.loose)
            : StackFit.loose;
        final clipBehavior = named.containsKey('clipBehavior')
            ? D4.getNamedArgWithDefault<Clip>(
                named,
                'clipBehavior',
                Clip.hardEdge,
              )
            : Clip.hardEdge;

        final rawChildren = named['children'];
        if (rawChildren == null) {
          return Stack(
            key: key,
            alignment: alignment,
            fit: fit,
            clipBehavior: clipBehavior,
          );
        }

        // Single-pass zero-copy chunking for large Positioned-only Stacks:
        // verifies all elements are `Positioned` and slices directly into
        // fixed-size 50-element `List<Widget>` chunks, avoiding both the
        // intermediate 500-element `D4.coerceList<Widget>` copy and the 10x
        // `children.sublist` copies.
        final unwrapped = rawChildren is BridgedInstance
            ? rawChildren.nativeObject
            : rawChildren;
        if (unwrapped is List && unwrapped.length > _kStackChunkSize) {
          final len = unwrapped.length;
          var allPos = true;
          for (var i = 0; i < len; i++) {
            final item = unwrapped[i];
            if (item is! Positioned &&
                !(item is BridgedInstance && item.nativeObject is Positioned)) {
              allPos = false;
              break;
            }
          }
          if (allPos) {
            final numChunks = (len + _kStackChunkSize - 1) ~/ _kStackChunkSize;
            final groups = List<Widget>.generate(numChunks, (c) {
              final start = c * _kStackChunkSize;
              final end = start + _kStackChunkSize;
              final chunkLen = (end > len ? len : end) - start;
              final chunk = List<Widget>.generate(chunkLen, (j) {
                final item = unwrapped[start + j];
                return item is Positioned
                    ? item
                    : (item as BridgedInstance).nativeObject as Positioned;
              }, growable: false);
              return Positioned.fill(
                child: Stack(
                  alignment: alignment,
                  fit: fit,
                  clipBehavior: clipBehavior,
                  children: chunk,
                ),
              );
            }, growable: false);
            return Stack(
              key: key,
              children: groups,
              alignment: alignment,
              fit: fit,
              clipBehavior: clipBehavior,
            );
          }
        }

        final children = D4.coerceList<Widget>(rawChildren, 'children');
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
