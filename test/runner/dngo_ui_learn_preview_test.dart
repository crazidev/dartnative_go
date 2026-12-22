import 'dart:convert';
import 'dart:io';

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_go/src/interpreter/ast/ast_widget_proxies.dart';
import 'package:dartnative_go/src/runner/ast_interpreter_runner.dart';
import 'package:test/test.dart';
import 'package:tom_d4rt_ast/d4rt.dart';

class _FakeBuildContext implements BuildContext {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Recursively builds interpreted [StatelessWidget] and [StatefulWidget]
/// proxies so every `build(context)` body in the Learn screen and its detail
/// examples runs against the real AST bridge table.
void _exerciseInterpretedSubtree(
  Widget widget,
  BuildContext context, {
  void Function(InterpretedStateProxy stateProxy)? onStatefulVisited,
  int depth = 0,
}) {
  if (depth > 32) return;

  if (widget is InterpretedStatelessWidget) {
    final built = widget.build(context);
    _exerciseInterpretedSubtree(
      built,
      context,
      onStatefulVisited: onStatefulVisited,
      depth: depth + 1,
    );
    return;
  }

  if (widget is InterpretedStatefulWidget) {
    final stateProxy = widget.createState() as InterpretedStateProxy;
    onStatefulVisited?.call(stateProxy);
    final built = stateProxy.build(context);
    _exerciseInterpretedSubtree(
      built,
      context,
      onStatefulVisited: onStatefulVisited,
      depth: depth + 1,
    );
    return;
  }

  if (widget is Scaffold) {
    if (widget.appBar != null) {
      _exerciseInterpretedSubtree(
        widget.appBar!,
        context,
        onStatefulVisited: onStatefulVisited,
        depth: depth + 1,
      );
    }
    if (widget.body != null) {
      _exerciseInterpretedSubtree(
        widget.body!,
        context,
        onStatefulVisited: onStatefulVisited,
        depth: depth + 1,
      );
    }
    return;
  }
  if (widget is Builder) {
    final built = widget.builder(context);
    _exerciseInterpretedSubtree(
      built,
      context,
      onStatefulVisited: onStatefulVisited,
      depth: depth + 1,
    );
    return;
  }
  if (widget is ListView) {
    final builder = widget.itemBuilder;
    final count = widget.itemCount ?? 0;
    if (builder != null) {
      for (var i = 0; i < count; i++) {
        final item = builder(context, i);
        _exerciseInterpretedSubtree(
          item,
          context,
          onStatefulVisited: onStatefulVisited,
          depth: depth + 1,
        );
      }
    }
    return;
  }
  if (widget is SingleChildScrollView && widget.child != null) {
    _exerciseInterpretedSubtree(
      widget.child!,
      context,
      onStatefulVisited: onStatefulVisited,
      depth: depth + 1,
    );
    return;
  }
  if (widget is GestureDetector && widget.child != null) {
    _exerciseInterpretedSubtree(
      widget.child!,
      context,
      onStatefulVisited: onStatefulVisited,
      depth: depth + 1,
    );
    return;
  }
  if (widget is Padding && widget.child != null) {
    _exerciseInterpretedSubtree(
      widget.child!,
      context,
      onStatefulVisited: onStatefulVisited,
      depth: depth + 1,
    );
    return;
  }
  if (widget is Center && widget.child != null) {
    _exerciseInterpretedSubtree(
      widget.child!,
      context,
      onStatefulVisited: onStatefulVisited,
      depth: depth + 1,
    );
    return;
  }
  if (widget is Container && widget.child != null) {
    _exerciseInterpretedSubtree(
      widget.child!,
      context,
      onStatefulVisited: onStatefulVisited,
      depth: depth + 1,
    );
    return;
  }
  if (widget is AnimatedContainer && widget.child != null) {
    _exerciseInterpretedSubtree(
      widget.child!,
      context,
      onStatefulVisited: onStatefulVisited,
      depth: depth + 1,
    );
    return;
  }
  if (widget is SizedBox && widget.child != null) {
    _exerciseInterpretedSubtree(
      widget.child!,
      context,
      onStatefulVisited: onStatefulVisited,
      depth: depth + 1,
    );
    return;
  }
  if (widget is ClipRRect && widget.child != null) {
    _exerciseInterpretedSubtree(
      widget.child!,
      context,
      onStatefulVisited: onStatefulVisited,
      depth: depth + 1,
    );
    return;
  }
  if (widget is Expanded) {
    _exerciseInterpretedSubtree(
      widget.child,
      context,
      onStatefulVisited: onStatefulVisited,
      depth: depth + 1,
    );
    return;
  }
  if (widget is Column) {
    for (final child in widget.children) {
      _exerciseInterpretedSubtree(
        child,
        context,
        onStatefulVisited: onStatefulVisited,
        depth: depth + 1,
      );
    }
    return;
  }
  if (widget is Row) {
    for (final child in widget.children) {
      _exerciseInterpretedSubtree(
        child,
        context,
        onStatefulVisited: onStatefulVisited,
        depth: depth + 1,
      );
    }
    return;
  }
  if (widget is Stack) {
    for (final child in widget.children) {
      _exerciseInterpretedSubtree(
        child,
        context,
        onStatefulVisited: onStatefulVisited,
        depth: depth + 1,
      );
    }
    return;
  }
  if (widget is IndexedStack) {
    for (final child in widget.children) {
      _exerciseInterpretedSubtree(
        child,
        context,
        onStatefulVisited: onStatefulVisited,
        depth: depth + 1,
      );
    }
    return;
  }
  if (widget is SliderMenuContainer) {
    _exerciseInterpretedSubtree(
      widget.sliderMenu,
      context,
      onStatefulVisited: onStatefulVisited,
      depth: depth + 1,
    );
    _exerciseInterpretedSubtree(
      widget.sliderMain,
      context,
      onStatefulVisited: onStatefulVisited,
      depth: depth + 1,
    );
    return;
  }
}

void main() {
  group('dngo_ui Learn screen preview bundle', () {
    late AstInterpreterRunner runner;
    late List<int> bundleBytes;
    late Map<String, String> fingerprints;

    setUpAll(() {
      final manifestFile = File('pkgs/dngo_ui/preview/manifest.json');
      final astFile = File('pkgs/dngo_ui/preview/guest.ast');
      expect(manifestFile.existsSync(), isTrue);
      expect(astFile.existsSync(), isTrue);

      final manifest =
          jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>;
      final rawFp =
          (manifest['moduleFingerprints'] as Map<String, dynamic>?) ?? const {};
      fingerprints = {
        for (final e in rawFp.entries) e.key: e.value.toString(),
      };
      bundleBytes = astFile.readAsBytesSync();
    });

    setUp(() {
      runner = AstInterpreterRunner();
    });

    tearDown(() {
      runner.dispose();
    });

    test(
      'evaluates preview guest.ast and builds HostLauncher, LearnScreen, and all 17 interactive examples',
      () async {
        final errors = <Object>[];
        final prevOnError = onAstGuestError;
        onAstGuestError = (err, _) => errors.add(err);
        try {
          final root = await runner.evaluateAstBundleAs<Widget>(
            bundleBytes,
            moduleFingerprints: fingerprints,
          );
          expect(root, isA<Widget>());

          final ctx = _FakeBuildContext();
          InterpretedStateProxy? learnScreenState;
          _exerciseInterpretedSubtree(
            root,
            ctx,
            onStatefulVisited: (stateProxy) {
              if (stateProxy.stateInstance.klass.name == '_LearnScreenState') {
                learnScreenState = stateProxy;
              }
            },
          );

          expect(
            learnScreenState,
            isNotNull,
            reason: 'HostLauncher IndexedStack must mount LearnScreen',
          );

          final visitor = learnScreenState!.visitor;
          final basics =
              learnScreenState!.stateInstance.get('_basicItems') as List;
          final plugins =
              learnScreenState!.stateInstance.get('_pluginItems') as List;

          expect(basics.length, 7);
          expect(plugins.length, 10);

          for (final entry in [...basics, ...plugins]) {
            final inst = entry as InterpretedInstance;
            final title = inst.get('title') as String;
            final builderFn = inst.get('builder') as InterpretedFunction;
            final rawExample = builderFn.call(visitor, ['dark'], {});
            final wrapped = wrapAstInterpretedWidget(
              rawExample,
              visitor: visitor,
            );
            expect(
              wrapped,
              isA<Widget>(),
              reason: '$title builder must return a Widget',
            );
            _exerciseInterpretedSubtree(wrapped as Widget, ctx);
          }

          expect(
            errors,
            isEmpty,
            reason: 'All 17 Learn examples must build without AST errors: $errors',
          );
        } finally {
          onAstGuestError = prevOnError;
        }
      },
    );
  });
}
