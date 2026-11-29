import 'package:tom_d4rt_ast/runtime.dart';

/// Compiled expression evaluator operating on a flat slot array [frame].
typedef FastExprFn =
    Object? Function(
      InterpreterVisitor v,
      List<Object?> frame,
      Object? thisVal,
    );

/// Builder for a zero-map direct native constructor fast path.
///
/// Called once per call site when a bridged constructor is first resolved.
/// Returns a direct [FastExprFn] producing the unwrapped native object, or
/// `null` to fall back to the generic bridged constructor path.
typedef FastCtorBuilder =
    FastExprFn? Function(
      List<FastExprFn> posFns,
      List<String> namedNames,
      List<FastExprFn> namedFns,
    );

/// Compiled statement runner operating on a flat slot array [frame].
typedef _StmtFn =
    void Function(InterpreterVisitor v, List<Object?> frame, Object? thisVal);

/// Compiled expression evaluator operating on a flat slot array [frame].
typedef _ExprFn = FastExprFn;

/// Compiled collection-element emitter appending into [out].
typedef _ElemFn =
    void Function(
      InterpreterVisitor v,
      List<Object?> frame,
      Object? thisVal,
      List<Object?> out,
    );

/// Compiled loop entry point for `SForStatement`.
typedef CompiledForLoop = bool Function(InterpreterVisitor v);

/// Compiled collection-for entry point for `SForElement`.
typedef CompiledForElement =
    bool Function(InterpreterVisitor v, List<Object?> out);

/// Compiled single-for list literal entry point (`[for (final x in iter) expr]`).
typedef CompiledSingleForList = List<Object?>? Function(InterpreterVisitor v);

/// Lightweight closure-based JIT for hot AST loops (`SForStatement` and
/// `SForElement`) inside `tom_d4rt_ast`.
///
/// Compiles eligible loops once (cached via [Expando] on the AST node) into
/// native Dart closures operating on:
/// - flat `int`-indexed `List<Object?>` local frames (zero `Environment`/`Map`
///   allocations and zero String hashing),
/// - hidden-class `InterpretedInstance.fastGetSlot` / `fastSetSlot` with
///   monomorphic inline caches,
/// - inline-compiled 0-arg expression-body getters on `this` (e.g.
///   `double get _w => widget.width`),
/// - native Dart arithmetic/comparison/clamp/max/min fast paths,
/// - monomorphic inline-cached bridged constructors with reusable argument
///   buffers and unboxed native pass-through (zero `BridgedInstance` churn),
/// - O(1) indexed slicing for `list.skip(start).take(count)`.
///
/// If any unsupported AST construct or dynamic edge case is encountered,
/// compilation returns `null` (or execution returns `false` before side
/// effects) so the standard interpreter visitor handles it seamlessly.
class AstFastCompiler {
  AstFastCompiler._();

  static final Expando<_CacheBox<CompiledForLoop>> _forLoopCache = Expando();
  static final Expando<_CacheBox<CompiledForElement>> _forElemCache = Expando();
  static final Expando<_CacheBox<CompiledSingleForList>> _singleForListCache =
      Expando();

  /// Embedder-registered zero-map direct native constructor builders, keyed by
  /// `(nativeType, ctorName)`.
  static final Map<Type, Map<String, FastCtorBuilder>> _fastCtors = {};

  /// Registers a zero-map direct native constructor builder for [nativeType]
  /// and constructor [ctorName] (use `''` for the default unnamed constructor).
  ///
  /// Embedders use this to bypass argument map allocation and `D4` named-arg
  /// extraction for hot constructors without coupling `tom_d4rt_ast` to any
  /// specific UI framework.
  static void registerFastCtor(
    Type nativeType,
    String ctorName,
    FastCtorBuilder builder,
  ) {
    (_fastCtors[nativeType] ??= <String, FastCtorBuilder>{})[ctorName] =
        builder;
  }

  static FastCtorBuilder? _lookupFastCtor(Type nativeType, String ctorName) {
    return _fastCtors[nativeType]?[ctorName];
  }

  /// Attempts to run [node] via its compiled fast path.
  /// Returns `true` if executed, or `false` to fall back to the interpreter.
  static bool tryRunForStatement(InterpreterVisitor v, SForStatement node) {
    var box = _forLoopCache[node];
    if (box == null) {
      box = _CacheBox(_compileForStatement(node));
      _forLoopCache[node] = box;
    }
    final fn = box.value;
    if (fn == null) return false;
    return fn(v);
  }

  /// Attempts to run [node] via its compiled fast path, appending elements into
  /// [out]. Returns `true` if executed, or `false` to fall back.
  static bool tryRunForElement(
    InterpreterVisitor v,
    SForElement node,
    List<Object?> out, {
    bool unwrapNative = false,
  }) {
    // Only cache per-node for the same unwrap mode; the common case is
    // widget-list / children construction.
    var box = _forElemCache[node];
    if (box == null) {
      box = _CacheBox(_compileForElement(node, unwrapNative: unwrapNative));
      _forElemCache[node] = box;
    }
    final fn = box.value;
    if (fn == null) return false;
    return fn(v, out);
  }

  /// Attempts to evaluate a list literal `[for (final x in iter) expr]` directly
  /// into a pre-sized `List<Object?>` (eliminating `_GrowableList` resize
  /// reallocations when `iter` is a `List` or `list.skip().take()`).
  /// Returns `null` to fall back to standard list evaluation.
  static List<Object?>? tryEvalSingleForListLiteral(
    InterpreterVisitor v,
    SForElement node,
  ) {
    var box = _singleForListCache[node];
    if (box == null) {
      box = _CacheBox(_compileSingleForListLiteral(node));
      _singleForListCache[node] = box;
    }
    final fn = box.value;
    if (fn == null) return null;
    return fn(v);
  }

  // ---------------------------------------------------------------------------
  // Top-level loop compilation
  // ---------------------------------------------------------------------------

  static CompiledForLoop? _compileForStatement(SForStatement node) {
    final body = node.body;
    final parts = node.forLoopParts;
    if (body == null || parts == null) return null;

    // Collect assigned names inside the loop to keep outer-capture hoisting safe.
    final assigned = <String>{};
    if (!_scanSafety(body, assigned)) return null;

    final ctx = _CompileCtx(assignedInLoop: assigned);

    if (parts is SForEachPartsWithDeclaration) {
      if (parts.isAwait) return null;
      final varName = parts.loopVariable?.identifier?.name;
      final iterNode = parts.iterable;
      if (varName == null || iterNode == null) return null;
      if (!_scanSafety(iterNode, assigned)) return null;

      final iterExpr = _compileExpr(iterNode, ctx, unwrapNative: false);
      if (iterExpr == null) return null;

      final varSlot = ctx.declareLocal(varName, isDouble: false);
      final bodyFn = _compileStmt(body, ctx);
      if (bodyFn == null) return null;

      final frameSize = ctx.slotCount;
      final outerEntries = ctx.outerCaptures.entries.toList(growable: false);
      final reusableFrame = List<Object?>.filled(frameSize, null);
      var inUse = false;

      return (InterpreterVisitor v) {
        final thisVal = v.environment.lookup('this');
        final effectiveThis = identical(thisVal, Environment.kNotFound)
            ? null
            : thisVal;
        final frame = inUse
            ? List<Object?>.filled(frameSize, null)
            : reusableFrame;
        final prevInUse = inUse;
        inUse = true;
        final prevVisitor = D4.pushActiveVisitor(v);
        var started = false;
        try {
          if (!_loadOuterCaptures(v, frame, outerEntries)) return false;
          final rawIter = iterExpr(v, frame, effectiveThis);
          final Iterable<Object?>? iter = _asIterable(rawIter);
          if (iter == null) return false;

          if (iter is List) {
            final len = iter.length;
            for (var i = 0; i < len; i++) {
              frame[varSlot] = iter[i];
              bodyFn(v, frame, effectiveThis);
              started = true;
            }
          } else {
            for (final item in iter) {
              frame[varSlot] = item;
              bodyFn(v, frame, effectiveThis);
              started = true;
            }
          }
          return true;
        } on _BailoutException {
          if (!started) return false;
          rethrow;
        } finally {
          D4.popActiveVisitor(prevVisitor);
          inUse = prevInUse;
        }
      };
    }

    return null;
  }

  static CompiledForElement? _compileForElement(
    SForElement node, {
    required bool unwrapNative,
  }) {
    final body = node.body;
    final parts = node.forLoopParts;
    if (body == null || parts == null) return null;

    final assigned = <String>{};
    if (!_scanSafety(body, assigned)) return null;

    final ctx = _CompileCtx(assignedInLoop: assigned);
    final compiled = _compileForElementInner(
      node,
      ctx,
      unwrapNative: unwrapNative,
    );
    if (compiled == null) return null;

    final frameSize = ctx.slotCount;
    final outerEntries = ctx.outerCaptures.entries.toList(growable: false);
    final reusableFrame = List<Object?>.filled(frameSize, null);
    var inUse = false;

    return (InterpreterVisitor v, List<Object?> out) {
      final thisVal = v.environment.lookup('this');
      final effectiveThis = identical(thisVal, Environment.kNotFound)
          ? null
          : thisVal;
      final frame = inUse
          ? List<Object?>.filled(frameSize, null)
          : reusableFrame;
      final prevInUse = inUse;
      inUse = true;
      final prevVisitor = D4.pushActiveVisitor(v);
      final startLen = out.length;
      try {
        if (!_loadOuterCaptures(v, frame, outerEntries)) return false;
        compiled(v, frame, effectiveThis, out);
        return true;
      } on _BailoutException {
        out.length = startLen;
        return false;
      } finally {
        D4.popActiveVisitor(prevVisitor);
        inUse = prevInUse;
      }
    };
  }

  static CompiledSingleForList? _compileSingleForListLiteral(SForElement node) {
    final body = node.body;
    final parts = node.forLoopParts;
    if (body == null || parts == null) return null;
    if (body is SForElement || body is SIfElement) return null;
    if (parts is! SForEachPartsWithDeclaration || parts.isAwait) return null;

    final varName = parts.loopVariable?.identifier?.name;
    final iterNode = parts.iterable;
    if (varName == null || iterNode == null) return null;

    final assigned = <String>{};
    if (!_scanSafety(iterNode, assigned) || !_scanSafety(body, assigned)) {
      return null;
    }

    final ctx = _CompileCtx(assignedInLoop: assigned);
    final slice = _tryMatchSkipTake(iterNode, ctx);
    final iterExpr = slice == null
        ? _compileExpr(iterNode, ctx, unwrapNative: false)
        : null;
    if (slice == null && iterExpr == null) return null;

    ctx.pushScope();
    final varSlot = ctx.declareLocal(varName, isDouble: false);
    final bodyExpr = _compileExpr(body, ctx, unwrapNative: true);
    ctx.popScope();
    if (bodyExpr == null) return null;

    final frameSize = ctx.slotCount;
    final outerEntries = ctx.outerCaptures.entries.toList(growable: false);
    final reusableFrame = List<Object?>.filled(frameSize, null);
    var inUse = false;

    if (slice != null) {
      final (baseExpr, skipExpr, takeExpr) = slice;
      return (InterpreterVisitor v) {
        final thisVal = v.environment.lookup('this');
        final effectiveThis = identical(thisVal, Environment.kNotFound)
            ? null
            : thisVal;
        final frame = inUse
            ? List<Object?>.filled(frameSize, null)
            : reusableFrame;
        final prevInUse = inUse;
        inUse = true;
        final prevVisitor = D4.pushActiveVisitor(v);
        try {
          if (!_loadOuterCaptures(v, frame, outerEntries)) return null;
          final rawBase = baseExpr(v, frame, effectiveThis);
          final base = rawBase is BridgedInstance
              ? rawBase.nativeObject
              : rawBase;
          final rawSkip = skipExpr(v, frame, effectiveThis);
          final rawTake = takeExpr(v, frame, effectiveThis);
          if (base is List && rawSkip is int && rawTake is int) {
            final len = base.length;
            final start = rawSkip <= 0 ? 0 : (rawSkip > len ? len : rawSkip);
            final end = rawTake <= 0
                ? start
                : (start + rawTake > len ? len : start + rawTake);
            final count = end - start;
            if (count == 0) return <Object?>[];
            final out = List<Object?>.filled(count, null, growable: true);
            for (var i = 0; i < count; i++) {
              frame[varSlot] = base[start + i];
              out[i] = bodyExpr(v, frame, effectiveThis);
            }
            return out;
          }
          if (base is Iterable && rawSkip is int && rawTake is int) {
            final out = <Object?>[];
            for (final item in base.skip(rawSkip).take(rawTake)) {
              frame[varSlot] = item;
              out.add(bodyExpr(v, frame, effectiveThis));
            }
            return out;
          }
          return null;
        } on _BailoutException {
          return null;
        } finally {
          D4.popActiveVisitor(prevVisitor);
          inUse = prevInUse;
        }
      };
    }

    return (InterpreterVisitor v) {
      final thisVal = v.environment.lookup('this');
      final effectiveThis = identical(thisVal, Environment.kNotFound)
          ? null
          : thisVal;
      final frame = inUse
          ? List<Object?>.filled(frameSize, null)
          : reusableFrame;
      final prevInUse = inUse;
      inUse = true;
      final prevVisitor = D4.pushActiveVisitor(v);
      try {
        if (!_loadOuterCaptures(v, frame, outerEntries)) return null;
        final iter = _asIterable(iterExpr!(v, frame, effectiveThis));
        if (iter == null) return null;
        if (iter is List) {
          final len = iter.length;
          if (len == 0) return <Object?>[];
          final out = List<Object?>.filled(len, null, growable: true);
          for (var i = 0; i < len; i++) {
            frame[varSlot] = iter[i];
            out[i] = bodyExpr(v, frame, effectiveThis);
          }
          return out;
        }
        final out = <Object?>[];
        for (final item in iter) {
          frame[varSlot] = item;
          out.add(bodyExpr(v, frame, effectiveThis));
        }
        return out;
      } on _BailoutException {
        return null;
      } finally {
        D4.popActiveVisitor(prevVisitor);
        inUse = prevInUse;
      }
    };
  }

  static _ElemFn? _compileForElementInner(
    SForElement node,
    _CompileCtx ctx, {
    required bool unwrapNative,
  }) {
    final parts = node.forLoopParts;
    final body = node.body;
    if (parts == null || body == null) return null;

    if (parts is SForEachPartsWithDeclaration) {
      if (parts.isAwait) return null;
      final varName = parts.loopVariable?.identifier?.name;
      final iterNode = parts.iterable;
      if (varName == null || iterNode == null) return null;

      // Fast-path `base.skip(start).take(count)` on a List -> O(1) slice loop!
      final slice = _tryMatchSkipTake(iterNode, ctx);
      ctx.pushScope();
      final varSlot = ctx.declareLocal(varName, isDouble: false);
      final bodyElem = _compileElem(body, ctx, unwrapNative: unwrapNative);
      ctx.popScope();
      if (bodyElem == null) return null;

      if (slice != null) {
        final (baseExpr, skipExpr, takeExpr) = slice;
        return (v, frame, thisVal, out) {
          final rawBase = baseExpr(v, frame, thisVal);
          final base = rawBase is BridgedInstance
              ? rawBase.nativeObject
              : rawBase;
          final rawSkip = skipExpr(v, frame, thisVal);
          final rawTake = takeExpr(v, frame, thisVal);
          if (base is List && rawSkip is int && rawTake is int) {
            final len = base.length;
            final start = rawSkip <= 0 ? 0 : (rawSkip > len ? len : rawSkip);
            final end = rawTake <= 0
                ? start
                : (start + rawTake > len ? len : start + rawTake);
            for (var i = start; i < end; i++) {
              frame[varSlot] = base[i];
              bodyElem(v, frame, thisVal, out);
            }
            return;
          }
          if (base is Iterable && rawSkip is int && rawTake is int) {
            for (final item in base.skip(rawSkip).take(rawTake)) {
              frame[varSlot] = item;
              bodyElem(v, frame, thisVal, out);
            }
            return;
          }
          throw const _BailoutException();
        };
      }

      final iterExpr = _compileExpr(iterNode, ctx, unwrapNative: false);
      if (iterExpr == null) return null;
      return (v, frame, thisVal, out) {
        final iter = _asIterable(iterExpr(v, frame, thisVal));
        if (iter == null) throw const _BailoutException();
        if (iter is List) {
          final len = iter.length;
          for (var i = 0; i < len; i++) {
            frame[varSlot] = iter[i];
            bodyElem(v, frame, thisVal, out);
          }
        } else {
          for (final item in iter) {
            frame[varSlot] = item;
            bodyElem(v, frame, thisVal, out);
          }
        }
      };
    }

    if (parts is SForPartsWithDeclarations) {
      final decls = parts.variables?.variables;
      if (decls == null || decls.length != 1) return null;
      final decl = decls.first;
      final varName = decl.name?.name;
      final initNode = decl.initializer;
      final condNode = parts.condition;
      final updaters = parts.updaters;
      if (varName == null || initNode == null || condNode == null) return null;

      final initExpr = _compileExpr(initNode, ctx, unwrapNative: false);
      if (initExpr == null) return null;

      ctx.pushScope();
      final isDouble = ResolvedBinding.declaresDouble(parts.variables?.type);
      final varSlot = ctx.declareLocal(varName, isDouble: isDouble);
      final condExpr = _compileExpr(condNode, ctx, unwrapNative: false);
      if (condExpr == null) {
        ctx.popScope();
        return null;
      }
      final updFns = <_ExprFn>[];
      for (final u in updaters) {
        final uf = _compileExpr(u, ctx, unwrapNative: false);
        if (uf == null) {
          ctx.popScope();
          return null;
        }
        updFns.add(uf);
      }
      final bodyElem = _compileElem(body, ctx, unwrapNative: unwrapNative);
      ctx.popScope();
      if (bodyElem == null) return null;

      return (v, frame, thisVal, out) {
        var initVal = initExpr(v, frame, thisVal);
        if (isDouble && initVal is int) initVal = initVal.toDouble();
        frame[varSlot] = initVal;
        while (true) {
          final c = condExpr(v, frame, thisVal);
          if (c is! bool) throw const _BailoutException();
          if (!c) break;
          bodyElem(v, frame, thisVal, out);
          for (var i = 0; i < updFns.length; i++) {
            updFns[i](v, frame, thisVal);
          }
        }
      };
    }

    return null;
  }

  static (_ExprFn, _ExprFn, _ExprFn)? _tryMatchSkipTake(
    SAstNode iterNode,
    _CompileCtx ctx,
  ) {
    if (iterNode is! SMethodInvocation) return null;
    if (iterNode.methodName?.name != 'take') return null;
    if (iterNode.operator == '?.') return null;
    final takeArgs = iterNode.argumentList?.arguments;
    if (takeArgs == null ||
        takeArgs.length != 1 ||
        takeArgs[0] is SNamedArgument) {
      return null;
    }
    final skipNode = iterNode.target;
    if (skipNode is! SMethodInvocation) return null;
    if (skipNode.methodName?.name != 'skip') return null;
    if (skipNode.operator == '?.') return null;
    final skipArgs = skipNode.argumentList?.arguments;
    if (skipArgs == null ||
        skipArgs.length != 1 ||
        skipArgs[0] is SNamedArgument) {
      return null;
    }
    final baseNode = skipNode.target;
    if (baseNode == null) return null;

    final baseExpr = _compileExpr(baseNode, ctx, unwrapNative: false);
    final skipExpr = _compileExpr(skipArgs[0], ctx, unwrapNative: false);
    final takeExpr = _compileExpr(takeArgs[0], ctx, unwrapNative: false);
    if (baseExpr == null || skipExpr == null || takeExpr == null) return null;
    return (baseExpr, skipExpr, takeExpr);
  }

  static _ElemFn? _compileElem(
    SAstNode node,
    _CompileCtx ctx, {
    required bool unwrapNative,
  }) {
    if (node is SForElement) {
      return _compileForElementInner(node, ctx, unwrapNative: unwrapNative);
    }
    if (node is SIfElement) {
      if (node.condition == null || node.thenElement == null) {
        return null;
      }
      final cond = _compileExpr(node.condition!, ctx, unwrapNative: false);
      final thenFn = _compileElem(
        node.thenElement!,
        ctx,
        unwrapNative: unwrapNative,
      );
      final elseFn = node.elseElement != null
          ? _compileElem(node.elseElement!, ctx, unwrapNative: unwrapNative)
          : null;
      if (cond == null || thenFn == null) return null;
      if (node.elseElement != null && elseFn == null) return null;
      return (v, frame, thisVal, out) {
        final c = cond(v, frame, thisVal);
        if (c is! bool) throw const _BailoutException();
        if (c) {
          thenFn(v, frame, thisVal, out);
        } else if (elseFn != null) {
          elseFn(v, frame, thisVal, out);
        }
      };
    }
    final expr = _compileExpr(node, ctx, unwrapNative: unwrapNative);
    if (expr == null) return null;
    return (v, frame, thisVal, out) {
      out.add(expr(v, frame, thisVal));
    };
  }

  // ---------------------------------------------------------------------------
  // Statement compilation
  // ---------------------------------------------------------------------------

  static _StmtFn? _compileStmt(SAstNode node, _CompileCtx ctx) {
    if (node is SBlock) {
      ctx.pushScope();
      final compiled = <_StmtFn>[];
      for (final s in node.statements) {
        final sf = _compileStmt(s, ctx);
        if (sf == null) {
          ctx.popScope();
          return null;
        }
        compiled.add(sf);
      }
      ctx.popScope();
      if (compiled.isEmpty) return (_, _, _) {};
      if (compiled.length == 1) return compiled[0];
      return (v, frame, thisVal) {
        for (var i = 0; i < compiled.length; i++) {
          compiled[i](v, frame, thisVal);
        }
      };
    }

    if (node is SVariableDeclarationStatement) {
      final list = node.variables;
      if (list == null || list.isLate || list.isConst) return null;
      final isDouble = ResolvedBinding.declaresDouble(list.type);
      final stmts = <_StmtFn>[];
      for (final decl in list.variables) {
        final name = decl.name?.name;
        if (name == null) return null;
        final initNode = decl.initializer;
        final initExpr = initNode != null
            ? _compileExpr(initNode, ctx, unwrapNative: false)
            : null;
        if (initNode != null && initExpr == null) return null;
        final slot = ctx.declareLocal(name, isDouble: isDouble);
        if (initExpr == null) {
          stmts.add((v, frame, thisVal) => frame[slot] = null);
        } else if (isDouble) {
          stmts.add((v, frame, thisVal) {
            final val = initExpr(v, frame, thisVal);
            frame[slot] = val is int ? val.toDouble() : val;
          });
        } else {
          stmts.add((v, frame, thisVal) {
            frame[slot] = initExpr(v, frame, thisVal);
          });
        }
      }
      if (stmts.length == 1) return stmts[0];
      return (v, frame, thisVal) {
        for (var i = 0; i < stmts.length; i++) {
          stmts[i](v, frame, thisVal);
        }
      };
    }

    if (node is SExpressionStatement) {
      final exprNode = node.expression;
      if (exprNode == null) return (_, _, _) {};
      final expr = _compileExpr(exprNode, ctx, unwrapNative: false);
      if (expr == null) return null;
      return (v, frame, thisVal) {
        expr(v, frame, thisVal);
      };
    }

    if (node is SIfStatement) {
      if (node.caseClause != null ||
          node.condition == null ||
          node.thenStatement == null) {
        return null;
      }
      final cond = _compileExpr(node.condition!, ctx, unwrapNative: false);
      final thenFn = _compileStmt(node.thenStatement!, ctx);
      final elseFn = node.elseStatement != null
          ? _compileStmt(node.elseStatement!, ctx)
          : null;
      if (cond == null || thenFn == null) return null;
      if (node.elseStatement != null && elseFn == null) return null;
      if (elseFn == null) {
        return (v, frame, thisVal) {
          if (cond(v, frame, thisVal) == true) {
            thenFn(v, frame, thisVal);
          }
        };
      }
      return (v, frame, thisVal) {
        if (cond(v, frame, thisVal) == true) {
          thenFn(v, frame, thisVal);
        } else {
          elseFn(v, frame, thisVal);
        }
      };
    }

    return null;
  }

  // ---------------------------------------------------------------------------
  // Expression compilation
  // ---------------------------------------------------------------------------

  static _ExprFn? _compileExpr(
    SAstNode node,
    _CompileCtx ctx, {
    required bool unwrapNative,
  }) {
    if (node is SDoubleLiteral) {
      final val = node.value;
      return (_, _, _) => val;
    }
    if (node is SIntegerLiteral) {
      final val = node.value;
      return (_, _, _) => val;
    }
    if (node is SBooleanLiteral) {
      final val = node.value;
      return (_, _, _) => val;
    }
    if (node is SNullLiteral) {
      return (_, _, _) => null;
    }
    if (node is SSimpleStringLiteral) {
      final val = node.value;
      return (_, _, _) => val;
    }
    if (node is SParenthesizedExpression) {
      if (node.expression == null) return null;
      return _compileExpr(node.expression!, ctx, unwrapNative: unwrapNative);
    }

    if (node is SSimpleIdentifier) {
      final name = node.name;
      final local = ctx.lookupLocal(name);
      if (local != null) {
        final slot = local.slot;
        return (_, frame, _) => frame[slot];
      }
      // Special fast read for `widget` inside an inline-compiled State getter!
      if (name == 'widget' && ctx.insideInlinedThisGetter) {
        return (v, _, thisVal) {
          if (thisVal is InterpretedInstance) {
            final w = thisVal.interpretedStatefulWidget;
            if (w != null) return w;
            return thisVal.get('widget', visitor: v);
          }
          return v.environment.get('widget');
        };
      }
      // If `name` is not assigned inside the loop, capture or resolve on `this`.
      return _compileOuterOrThisIdentifier(name, ctx);
    }

    if (node is SPrefixedIdentifier) {
      final prefix = node.prefix;
      final propName = node.identifier?.name;
      if (prefix == null || propName == null) return null;
      final targetExpr = _compileExpr(prefix, ctx, unwrapNative: false);
      if (targetExpr == null) return null;
      return _compilePropertyRead(
        targetExpr,
        propName,
        unwrapNative: unwrapNative,
      );
    }

    if (node is SPropertyAccess) {
      if (node.operator == '?.') return null;
      final target = node.target;
      final propName = node.propertyName?.name;
      if (target == null || propName == null) return null;
      final targetExpr = _compileExpr(target, ctx, unwrapNative: false);
      if (targetExpr == null) return null;
      return _compilePropertyRead(
        targetExpr,
        propName,
        unwrapNative: unwrapNative,
      );
    }

    if (node is SBinaryExpression) {
      if (node.leftOperand == null || node.rightOperand == null) return null;
      final left = _compileExpr(node.leftOperand!, ctx, unwrapNative: false);
      final right = _compileExpr(node.rightOperand!, ctx, unwrapNative: false);
      if (left == null || right == null) return null;
      return _compileBinary(node.operator, left, right);
    }

    if (node is SPrefixExpression) {
      final op = node.operator;
      final operandNode = node.operand;
      if (operandNode == null) return null;
      if (op == '-') {
        final operand = _compileExpr(operandNode, ctx, unwrapNative: false);
        if (operand == null) return null;
        return (v, frame, thisVal) {
          final val = operand(v, frame, thisVal);
          if (val is num) return -val;
          return v.visitPrefixExpression(node);
        };
      }
      if (op == '!') {
        final operand = _compileExpr(operandNode, ctx, unwrapNative: false);
        if (operand == null) return null;
        return (v, frame, thisVal) {
          final val = operand(v, frame, thisVal);
          if (val is bool) return !val;
          return v.visitPrefixExpression(node);
        };
      }
      return null;
    }

    if (node is SConditionalExpression) {
      if (node.condition == null ||
          node.thenExpression == null ||
          node.elseExpression == null) {
        return null;
      }
      final cond = _compileExpr(node.condition!, ctx, unwrapNative: false);
      final thenE = _compileExpr(
        node.thenExpression!,
        ctx,
        unwrapNative: unwrapNative,
      );
      final elseE = _compileExpr(
        node.elseExpression!,
        ctx,
        unwrapNative: unwrapNative,
      );
      if (cond == null || thenE == null || elseE == null) return null;
      return (v, frame, thisVal) {
        return cond(v, frame, thisVal) == true
            ? thenE(v, frame, thisVal)
            : elseE(v, frame, thisVal);
      };
    }

    if (node is SAssignmentExpression) {
      return _compileAssignment(node, ctx);
    }

    if (node is SListLiteral) {
      if (node.isConst) return null;
      final elems = <_ElemFn>[];
      for (final e in node.elements) {
        final ef = _compileElem(e, ctx, unwrapNative: unwrapNative);
        if (ef == null) return null;
        elems.add(ef);
      }
      return (v, frame, thisVal) {
        final list = <Object?>[];
        for (var i = 0; i < elems.length; i++) {
          elems[i](v, frame, thisVal, list);
        }
        return list;
      };
    }

    if (node is SMethodInvocation) {
      return _compileMethodInvocation(node, ctx, unwrapNative: unwrapNative);
    }

    if (node is SInstanceCreationExpression) {
      if (node.isConst) {
        if (node.constructorName?.type?.typeArguments == null) {
          InterpreterVisitor? icVisitor;
          Object? icVal;
          return (v, _, _) {
            if (identical(v, icVisitor)) return icVal;
            final raw = v.visitInstanceCreationExpression(node);
            final res = (unwrapNative && raw is BridgedInstance)
                ? raw.nativeObject
                : raw;
            icVisitor = v;
            icVal = res;
            return res;
          };
        }
        return (v, _, _) {
          final res = v.visitInstanceCreationExpression(node);
          if (unwrapNative && res is BridgedInstance) return res.nativeObject;
          return res;
        };
      }
      return null;
    }

    return null;
  }

  static _ExprFn? _compileOuterOrThisIdentifier(String name, _CompileCtx ctx) {
    // Capture non-local identifier into a frame slot at loop entry.
    // On the first call for an implicit-`this` member, inline-cache either:
    //  1) a fast-slotted field on `this`, or
    //  2) an inline-compiled 0-arg expression-body getter (e.g. `double get _w => widget.width;`).
    if (ctx.assignedInLoop.contains(name)) return null;

    final captureSlot = ctx.captureOuter(name);
    InterpretedClass? icKlass;
    int icFieldSlot = -1;
    _ExprFn? icInlinedGetter;
    InterpretedFunction? icGetterFn;

    return (v, frame, thisVal) {
      final captured = frame[captureSlot];
      if (!identical(captured, _kImplicitThisSentinel)) {
        return captured;
      }
      if (thisVal is InterpretedInstance) {
        final k = thisVal.klass;
        if (identical(k, icKlass)) {
          if (icFieldSlot >= 0) return thisVal.fastGetSlot(k, icFieldSlot);
          if (icInlinedGetter != null) {
            return icInlinedGetter!(v, frame, thisVal);
          }
          if (icGetterFn != null) {
            return thisVal
                .bindMethodCached(icGetterFn!)
                .call(v, const [], const {});
          }
        }
        // Populate monomorphic IC for this class generation.
        final fslot = k.fastFieldSlotOf(name);
        if (fslot != null) {
          icKlass = k;
          icFieldSlot = fslot;
          icInlinedGetter = null;
          icGetterFn = null;
          return thisVal.fastGetSlot(k, fslot);
        }
        final getter = k.findInstanceGetter(name);
        if (getter != null) {
          icKlass = k;
          icFieldSlot = -1;
          icGetterFn = getter;
          icInlinedGetter = _tryInlineZeroArgGetter(getter);
          if (icInlinedGetter != null) {
            return icInlinedGetter!(v, frame, thisVal);
          }
          return thisVal.bindMethodCached(getter).call(v, const [], const {});
        }
        return thisVal.get(name, visitor: v);
      }
      throw const _BailoutException();
    };
  }

  static _ExprFn? _tryInlineZeroArgGetter(InterpretedFunction getter) {
    if (getter.isAsync || getter.isGenerator || getter.isAsyncGenerator) {
      return null;
    }
    if (!getter.hasNoParameters) {
      return null;
    }
    final body = getter.body;
    if (body is! SExpressionFunctionBody || body.expression == null) {
      return null;
    }
    final expr = body.expression!;
    // Only inline pure property chains like `widget.width`, `widget.controller`.
    if (expr is SPrefixedIdentifier && expr.prefix is SSimpleIdentifier) {
      final subCtx = _CompileCtx(
        assignedInLoop: const {},
        insideInlinedThisGetter: true,
      );
      final compiled = _compileExpr(expr, subCtx, unwrapNative: false);
      if (compiled != null && subCtx.outerCaptures.isEmpty) {
        return compiled;
      }
    }
    return null;
  }

  static _ExprFn _compilePropertyRead(
    _ExprFn targetExpr,
    String propName, {
    required bool unwrapNative,
  }) {
    InterpretedClass? icKlass;
    int icSlot = -1;
    return (v, frame, thisVal) {
      final obj = targetExpr(v, frame, thisVal);
      if (obj is InterpretedInstance) {
        final k = obj.klass;
        if (identical(k, icKlass)) {
          final val = obj.fastGetSlot(k, icSlot);
          return (unwrapNative && val is BridgedInstance)
              ? val.nativeObject
              : val;
        }
        final slot = k.fastFieldSlotOf(propName);
        if (slot != null) {
          icKlass = k;
          icSlot = slot;
          final val = obj.fastGetSlot(k, slot);
          return (unwrapNative && val is BridgedInstance)
              ? val.nativeObject
              : val;
        }
        final val = obj.get(propName, visitor: v);
        return (unwrapNative && val is BridgedInstance)
            ? val.nativeObject
            : val;
      }
      if (propName == 'length') {
        if (obj is List) return obj.length;
        if (obj is String) return obj.length;
        if (obj is Iterable) return obj.length;
        if (obj is BridgedInstance) {
          final n = obj.nativeObject;
          if (n is List) return n.length;
          if (n is String) return n.length;
          if (n is Iterable) return n.length;
        }
      }
      if (obj is BridgedInstance) {
        final getter = obj.bridgedClass.findInstanceGetterAdapter(propName);
        if (getter != null) {
          final val = getter(v, obj.nativeObject);
          return (unwrapNative && val is BridgedInstance)
              ? val.nativeObject
              : val;
        }
      }
      if (obj is Environment) {
        return obj.get(propName);
      }
      if (obj is InterpretedClass) {
        return obj.getStaticField(propName);
      }
      if (obj is BridgedClass) {
        final sg = obj.findStaticGetterAdapter(propName);
        if (sg != null) return sg(v);
      }
      throw const _BailoutException();
    };
  }

  static _ExprFn? _compileBinary(String op, _ExprFn left, _ExprFn right) {
    switch (op) {
      case '+':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is num && b is num) return a + b;
          if (a is String && b is String) return a + b;
          throw const _BailoutException();
        };
      case '-':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is num && b is num) return a - b;
          throw const _BailoutException();
        };
      case '*':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is num && b is num) return a * b;
          throw const _BailoutException();
        };
      case '/':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is num && b is num) return a / b;
          throw const _BailoutException();
        };
      case '~/':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is num && b is num) return a ~/ b;
          throw const _BailoutException();
        };
      case '%':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is num && b is num) return a % b;
          throw const _BailoutException();
        };
      case '<':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is num && b is num) return a < b;
          throw const _BailoutException();
        };
      case '>':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is num && b is num) return a > b;
          throw const _BailoutException();
        };
      case '<=':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is num && b is num) return a <= b;
          throw const _BailoutException();
        };
      case '>=':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is num && b is num) return a >= b;
          throw const _BailoutException();
        };
      case '==':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if ((a is num || a is bool || a is String || a == null) &&
              (b is num || b is bool || b is String || b == null)) {
            return a == b;
          }
          throw const _BailoutException();
        };
      case '!=':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if ((a is num || a is bool || a is String || a == null) &&
              (b is num || b is bool || b is String || b == null)) {
            return a != b;
          }
          throw const _BailoutException();
        };
      case '||':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          if (a is! bool) throw const _BailoutException();
          if (a) return true;
          final b = right(v, frame, thisVal);
          if (b is! bool) throw const _BailoutException();
          return b;
        };
      case '&&':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          if (a is! bool) throw const _BailoutException();
          if (!a) return false;
          final b = right(v, frame, thisVal);
          if (b is! bool) throw const _BailoutException();
          return b;
        };
      default:
        return null;
    }
  }

  static _ExprFn? _compileAssignment(
    SAssignmentExpression node,
    _CompileCtx ctx,
  ) {
    final lhs = node.leftHandSide;
    final rhsNode = node.rightHandSide;
    if (lhs == null || rhsNode == null) return null;
    final op = node.operator;
    final rhs = _compileExpr(rhsNode, ctx, unwrapNative: false);
    if (rhs == null) return null;

    if (lhs is SSimpleIdentifier) {
      final local = ctx.lookupLocal(lhs.name);
      if (local == null) return null;
      final slot = local.slot;
      final isDouble = local.isDouble;
      if (op == '=') {
        return isDouble
            ? (v, frame, thisVal) {
                var val = rhs(v, frame, thisVal);
                if (val is int) val = val.toDouble();
                frame[slot] = val;
                return val;
              }
            : (v, frame, thisVal) {
                final val = rhs(v, frame, thisVal);
                frame[slot] = val;
                return val;
              };
      }
      if (op == '+=') {
        return (v, frame, thisVal) {
          final cur = frame[slot];
          final add = rhs(v, frame, thisVal);
          if (cur is num && add is num) {
            final res = cur + add;
            frame[slot] = (isDouble && res is int) ? res.toDouble() : res;
            return frame[slot];
          }
          throw const _BailoutException();
        };
      }
      if (op == '-=') {
        return (v, frame, thisVal) {
          final cur = frame[slot];
          final sub = rhs(v, frame, thisVal);
          if (cur is num && sub is num) {
            final res = cur - sub;
            frame[slot] = (isDouble && res is int) ? res.toDouble() : res;
            return frame[slot];
          }
          throw const _BailoutException();
        };
      }
      return null;
    }

    if (lhs is SPrefixedIdentifier && op == '=') {
      final targetNode = lhs.prefix;
      final propName = lhs.identifier?.name;
      if (targetNode == null || propName == null) return null;
      final targetExpr = _compileExpr(targetNode, ctx, unwrapNative: false);
      if (targetExpr == null) return null;

      InterpretedClass? icKlass;
      int icSlot = -1;
      return (v, frame, thisVal) {
        final obj = targetExpr(v, frame, thisVal);
        final val = rhs(v, frame, thisVal);
        if (obj is InterpretedInstance) {
          final k = obj.klass;
          if (identical(k, icKlass)) {
            obj.fastSetSlot(k, icSlot, val);
            return val;
          }
          final slot = k.fastFieldSlotOf(propName);
          if (slot != null) {
            icKlass = k;
            icSlot = slot;
            obj.fastSetSlot(k, slot, val);
            return val;
          }
          obj.set(propName, val, v);
          return val;
        }
        throw const _BailoutException();
      };
    }

    return null;
  }

  static _ExprFn? _compileMethodInvocation(
    SMethodInvocation node,
    _CompileCtx ctx, {
    required bool unwrapNative,
  }) {
    if (node.operator == '?.' || node.typeArguments != null) return null;
    final methodName = node.methodName?.name;
    if (methodName == null) return null;
    final argNodes = node.argumentList?.arguments ?? const <SAstNode>[];

    // 1. Targetless call: bridged class default constructor (`Offset(...)`,
    //    `Positioned(...)`, `Stack(...)`) OR callable field/method/function
    //    (e.g. `colorFor(v)` in a StatelessWidget build loop).
    if (node.target == null) {
      if (ctx.lookupLocal(methodName) != null ||
          ctx.assignedInLoop.contains(methodName)) {
        return null;
      }
      final calleeSlot = ctx.captureOuter(methodName);
      return _compileBridgedCtorCall(
        calleeName: methodName,
        calleeSlot: calleeSlot,
        ctorName: '',
        argNodes: argNodes,
        ctx: ctx,
        unwrapNative: unwrapNative,
        allowCallable: true,
      );
    }

    final targetNode = node.target!;
    final targetExpr = _compileExpr(targetNode, ctx, unwrapNative: false);
    if (targetExpr == null) return null;

    // 2. Core `num` methods (`x.clamp(lo, hi)`, `x.abs()`, etc.)
    if (methodName == 'clamp' &&
        argNodes.length == 2 &&
        argNodes[0] is! SNamedArgument &&
        argNodes[1] is! SNamedArgument) {
      final a0 = _compileExpr(argNodes[0], ctx, unwrapNative: false);
      final a1 = _compileExpr(argNodes[1], ctx, unwrapNative: false);
      if (a0 == null || a1 == null) return null;
      return (v, frame, thisVal) {
        final t = targetExpr(v, frame, thisVal);
        final lo = a0(v, frame, thisVal);
        final hi = a1(v, frame, thisVal);
        if (t is num && lo is num && hi is num) {
          return t.clamp(lo, hi);
        }
        throw const _BailoutException();
      };
    }

    // 3. `math.max(a, b)` / `math.min(a, b)` on prefixed Environment
    if ((methodName == 'max' || methodName == 'min') &&
        argNodes.length == 2 &&
        argNodes[0] is! SNamedArgument &&
        argNodes[1] is! SNamedArgument &&
        targetNode is SSimpleIdentifier) {
      final a0 = _compileExpr(argNodes[0], ctx, unwrapNative: false);
      final a1 = _compileExpr(argNodes[1], ctx, unwrapNative: false);
      if (a0 == null || a1 == null) return null;
      final isMax = methodName == 'max';
      Environment? verifiedEnv;
      return (v, frame, thisVal) {
        final t = targetExpr(v, frame, thisVal);
        final x = a0(v, frame, thisVal);
        final y = a1(v, frame, thisVal);
        if (t is Environment) {
          if (!identical(t, verifiedEnv)) {
            final fn = t.lookup(methodName);
            if (fn is! NativeFunction) throw const _BailoutException();
            verifiedEnv = t;
          }
          if (x is num && y is num) {
            if (x.isNaN || y.isNaN) return double.nan;
            return isMax ? (x >= y ? x : y) : (x <= y ? x : y);
          }
        }
        throw const _BailoutException();
      };
    }

    // 4. Named bridged constructor `Transform.translate(...)`, `Positioned.fill(...)`, `EdgeInsets.only(...)`
    if (targetNode is SSimpleIdentifier &&
        ctx.lookupLocal(targetNode.name) == null &&
        !ctx.assignedInLoop.contains(targetNode.name)) {
      final calleeSlot = ctx.captureOuter(targetNode.name);
      return _compileBridgedCtorCall(
        calleeName: targetNode.name,
        calleeSlot: calleeSlot,
        ctorName: methodName,
        argNodes: argNodes,
        ctx: ctx,
        unwrapNative: unwrapNative,
        allowCallable: false,
      );
    }

    return null;
  }

  static bool _looksLikeTypeName(String name) {
    for (var i = 0; i < name.length; i++) {
      final cu = name.codeUnitAt(i);
      if (cu == 95) continue; // '_'
      return cu >= 65 && cu <= 90; // 'A'..'Z'
    }
    return false;
  }

  static _ExprFn? _compileBridgedCtorCall({
    required String calleeName,
    required int calleeSlot,
    required String ctorName,
    required List<SAstNode> argNodes,
    required _CompileCtx ctx,
    required bool unwrapNative,
    required bool allowCallable,
  }) {
    final argUnwrap = ctorName.isNotEmpty || _looksLikeTypeName(calleeName);
    final posFns = <_ExprFn>[];
    final namedNames = <String>[];
    final namedFns = <_ExprFn>[];

    for (final arg in argNodes) {
      if (arg is SNamedArgument) {
        final n = arg.name.name;
        final e = _compileExpr(
          arg.argumentExpression,
          ctx,
          unwrapNative: argUnwrap,
        );
        if (e == null) return null;
        namedNames.add(n);
        namedFns.add(e);
      } else {
        final e = _compileExpr(arg, ctx, unwrapNative: argUnwrap);
        if (e == null) return null;
        posFns.add(e);
      }
    }

    final posCount = posFns.length;
    final namedCount = namedNames.length;
    final posBuf = posCount == 0
        ? const <Object?>[]
        : List<Object?>.filled(posCount, null);
    final namedBuf = namedCount == 0
        ? const <String, Object?>{}
        : <String, Object?>{};
    var bufInUse = false;

    BridgedClass? icBridge;
    FastExprFn? icFastDirect;
    BridgedConstructorCallable? icCtor;

    InterpretedClass? icThisKlass;
    int icThisFieldSlot = -1;
    InterpretedFunction? icThisMethod;

    return (v, frame, thisVal) {
      final callee = frame[calleeSlot];
      if (callee is BridgedClass) {
        BridgedConstructorCallable? ctor;
        if (identical(callee, icBridge)) {
          final fast = icFastDirect;
          if (fast != null) {
            final result = fast(v, frame, thisVal);
            if (unwrapNative || result == null) return result;
            if (result is BridgedInstance) return result;
            return BridgedInstance(callee, result);
          }
          ctor = icCtor;
        } else {
          final builder = _lookupFastCtor(callee.nativeType, ctorName);
          final fast = builder?.call(posFns, namedNames, namedFns);
          if (fast != null) {
            icBridge = callee;
            icFastDirect = fast;
            icCtor = null;
            final result = fast(v, frame, thisVal);
            if (unwrapNative || result == null) return result;
            if (result is BridgedInstance) return result;
            return BridgedInstance(callee, result);
          }
          ctor = callee.findConstructorAdapter(ctorName);
          if (ctor == null) throw const _BailoutException();
          icBridge = callee;
          icFastDirect = null;
          icCtor = ctor;
        }

        final List<Object?> pos = posCount == 0
            ? posBuf
            : (bufInUse ? List<Object?>.filled(posCount, null) : posBuf);
        final Map<String, Object?> named = namedCount == 0
            ? namedBuf
            : (bufInUse ? <String, Object?>{} : namedBuf);
        final prevInUse = bufInUse;
        bufInUse = true;
        try {
          for (var i = 0; i < posCount; i++) {
            final raw = posFns[i](v, frame, thisVal);
            pos[i] = raw is BridgedInstance
                ? raw.nativeObject
                : (raw is BridgedEnumValue ? raw.nativeValue : raw);
          }
          for (var i = 0; i < namedCount; i++) {
            final raw = namedFns[i](v, frame, thisVal);
            named[namedNames[i]] = raw is BridgedInstance
                ? raw.nativeObject
                : (raw is BridgedEnumValue ? raw.nativeValue : raw);
          }
          final result = ctor!(v, pos, named);
          if (unwrapNative || result == null) return result;
          if (result is BridgedInstance) return result;
          return BridgedInstance(callee, result);
        } finally {
          bufInUse = prevInUse;
        }
      }

      if (!allowCallable) throw const _BailoutException();

      Object? fnObj;
      if (identical(callee, _kImplicitThisSentinel)) {
        if (thisVal is! InterpretedInstance) throw const _BailoutException();
        final k = thisVal.klass;
        if (identical(k, icThisKlass)) {
          if (icThisFieldSlot >= 0) {
            fnObj = thisVal.fastGetSlot(k, icThisFieldSlot);
          } else if (icThisMethod != null) {
            fnObj = thisVal.bindMethodCached(icThisMethod!);
          } else {
            fnObj = thisVal.get(calleeName, visitor: v);
          }
        } else {
          final slot = k.fastFieldSlotOf(calleeName);
          if (slot != null) {
            icThisKlass = k;
            icThisFieldSlot = slot;
            icThisMethod = null;
            fnObj = thisVal.fastGetSlot(k, slot);
          } else {
            final method = k.findInstanceMethod(calleeName);
            if (method != null) {
              icThisKlass = k;
              icThisFieldSlot = -1;
              icThisMethod = method;
              fnObj = thisVal.bindMethodCached(method);
            } else {
              fnObj = thisVal.get(calleeName, visitor: v);
            }
          }
        }
      } else {
        fnObj = callee;
      }

      if (fnObj is! Callable) throw const _BailoutException();

      final List<Object?> pos = posCount == 0
          ? posBuf
          : (bufInUse ? List<Object?>.filled(posCount, null) : posBuf);
      final Map<String, Object?> named = namedCount == 0
          ? namedBuf
          : (bufInUse ? <String, Object?>{} : namedBuf);
      final prevInUse = bufInUse;
      bufInUse = true;
      try {
        for (var i = 0; i < posCount; i++) {
          pos[i] = posFns[i](v, frame, thisVal);
        }
        for (var i = 0; i < namedCount; i++) {
          named[namedNames[i]] = namedFns[i](v, frame, thisVal);
        }
        final result = fnObj.call(v, pos, named);
        if (result is AsyncSuspensionRequest) throw const _BailoutException();
        if (unwrapNative) {
          if (result is BridgedInstance) return result.nativeObject;
          if (result is BridgedEnumValue) return result.nativeValue;
        }
        return result;
      } finally {
        bufInUse = prevInUse;
      }
    };
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  static final Object _kImplicitThisSentinel = Object();

  static bool _loadOuterCaptures(
    InterpreterVisitor v,
    List<Object?> frame,
    List<MapEntry<String, int>> outerEntries,
  ) {
    final env = v.environment;
    for (var i = 0; i < outerEntries.length; i++) {
      final e = outerEntries[i];
      final looked = env.lookupForIdentifier(e.key);
      if (identical(looked, Environment.kImplicitThisHit)) {
        frame[e.value] = _kImplicitThisSentinel;
      } else if (identical(looked, Environment.kNotFound)) {
        if (Environment.lastSeenThis != null) {
          frame[e.value] = _kImplicitThisSentinel;
        } else {
          return false;
        }
      } else if (looked is LateVariable ||
          looked is LibraryProperty ||
          (looked is InterpretedFunction && looked.isGetter)) {
        return false;
      } else {
        frame[e.value] = looked;
      }
    }
    return true;
  }

  static Iterable<Object?>? _asIterable(Object? val) {
    if (val is Iterable) return val;
    if (val is BridgedInstance && val.nativeObject is Iterable) {
      return val.nativeObject as Iterable;
    }
    return null;
  }

  /// Conservative safety scan: rejects subtrees with closures, await, control
  /// flow (`break`, `continue`, `return`, `throw`, `try`, `switch`, `yield`),
  /// or local declarations, and records all assigned simple-identifier names.
  static bool _scanSafety(SAstNode node, Set<String> assigned) {
    if (node is SFunctionExpression ||
        node is SFunctionDeclarationStatement ||
        node is SAwaitExpression ||
        node is SBreakStatement ||
        node is SContinueStatement ||
        node is SReturnStatement ||
        node is STryStatement ||
        node is SSwitchStatement ||
        node is SSwitchExpression ||
        node is SYieldStatement ||
        node is SThrowExpression ||
        node is SCascadeExpression) {
      return false;
    }
    if (node is SAssignmentExpression &&
        node.leftHandSide is SSimpleIdentifier) {
      assigned.add((node.leftHandSide as SSimpleIdentifier).name);
    }
    if (node is SPrefixExpression &&
        (node.operator == '++' || node.operator == '--') &&
        node.operand is SSimpleIdentifier) {
      assigned.add((node.operand as SSimpleIdentifier).name);
    }
    if (node is SPostfixExpression && node.operand is SSimpleIdentifier) {
      assigned.add((node.operand as SSimpleIdentifier).name);
    }

    // Recurse into children of the node types we support.
    if (node is SBlock) {
      for (final s in node.statements) {
        if (!_scanSafety(s, assigned)) return false;
      }
    } else if (node is SVariableDeclarationStatement) {
      for (final v
          in node.variables?.variables ?? const <SVariableDeclaration>[]) {
        if (v.initializer != null && !_scanSafety(v.initializer!, assigned)) {
          return false;
        }
      }
    } else if (node is SExpressionStatement) {
      if (node.expression != null && !_scanSafety(node.expression!, assigned)) {
        return false;
      }
    } else if (node is SIfStatement) {
      if (node.condition != null && !_scanSafety(node.condition!, assigned)) {
        return false;
      }
      if (node.thenStatement != null &&
          !_scanSafety(node.thenStatement!, assigned)) {
        return false;
      }
      if (node.elseStatement != null &&
          !_scanSafety(node.elseStatement!, assigned)) {
        return false;
      }
    } else if (node is SForElement) {
      final p = node.forLoopParts;
      if (p is SForEachPartsWithDeclaration && p.iterable != null) {
        if (!_scanSafety(p.iterable!, assigned)) return false;
      } else if (p is SForPartsWithDeclarations) {
        for (final v
            in p.variables?.variables ?? const <SVariableDeclaration>[]) {
          if (v.initializer != null && !_scanSafety(v.initializer!, assigned)) {
            return false;
          }
        }
        if (p.condition != null && !_scanSafety(p.condition!, assigned)) {
          return false;
        }
        for (final u in p.updaters) {
          if (!_scanSafety(u, assigned)) return false;
        }
      }
      if (node.body != null && !_scanSafety(node.body!, assigned)) return false;
    } else if (node is SIfElement) {
      if (node.condition != null && !_scanSafety(node.condition!, assigned)) {
        return false;
      }
      if (node.thenElement != null &&
          !_scanSafety(node.thenElement!, assigned)) {
        return false;
      }
      if (node.elseElement != null &&
          !_scanSafety(node.elseElement!, assigned)) {
        return false;
      }
    } else if (node is SBinaryExpression) {
      if (node.leftOperand != null &&
          !_scanSafety(node.leftOperand!, assigned)) {
        return false;
      }
      if (node.rightOperand != null &&
          !_scanSafety(node.rightOperand!, assigned)) {
        return false;
      }
    } else if (node is SPrefixExpression) {
      if (node.operand != null && !_scanSafety(node.operand!, assigned)) {
        return false;
      }
    } else if (node is SConditionalExpression) {
      if (node.condition != null && !_scanSafety(node.condition!, assigned)) {
        return false;
      }
      if (node.thenExpression != null &&
          !_scanSafety(node.thenExpression!, assigned)) {
        return false;
      }
      if (node.elseExpression != null &&
          !_scanSafety(node.elseExpression!, assigned)) {
        return false;
      }
    } else if (node is SAssignmentExpression) {
      if (node.leftHandSide != null &&
          !_scanSafety(node.leftHandSide!, assigned)) {
        return false;
      }
      if (node.rightHandSide != null &&
          !_scanSafety(node.rightHandSide!, assigned)) {
        return false;
      }
    } else if (node is SParenthesizedExpression) {
      if (node.expression != null && !_scanSafety(node.expression!, assigned)) {
        return false;
      }
    } else if (node is SListLiteral) {
      for (final e in node.elements) {
        if (!_scanSafety(e, assigned)) return false;
      }
    } else if (node is SMethodInvocation) {
      if (node.target != null && !_scanSafety(node.target!, assigned)) {
        return false;
      }
      for (final a in node.argumentList?.arguments ?? const <SAstNode>[]) {
        final inner = a is SNamedArgument ? a.argumentExpression : a;
        if (!_scanSafety(inner, assigned)) return false;
      }
    } else if (node is SInstanceCreationExpression) {
      for (final a in node.argumentList?.arguments ?? const <SAstNode>[]) {
        final inner = a is SNamedArgument ? a.argumentExpression : a;
        if (!_scanSafety(inner, assigned)) return false;
      }
    } else if (node is SPropertyAccess) {
      if (node.target != null && !_scanSafety(node.target!, assigned)) {
        return false;
      }
    }
    return true;
  }
}

class _CacheBox<T> {
  final T? value;
  const _CacheBox(this.value);
}

class _LocalInfo {
  final int slot;
  final bool isDouble;
  const _LocalInfo(this.slot, this.isDouble);
}

class _CompileCtx {
  final Set<String> assignedInLoop;
  final bool insideInlinedThisGetter;
  final List<Map<String, _LocalInfo>> _scopes = [{}];
  final Map<String, int> outerCaptures = {};
  int slotCount = 0;

  _CompileCtx({
    required this.assignedInLoop,
    this.insideInlinedThisGetter = false,
  });

  void pushScope() => _scopes.add({});
  void popScope() => _scopes.removeLast();

  int declareLocal(String name, {required bool isDouble}) {
    final slot = slotCount++;
    _scopes.last[name] = _LocalInfo(slot, isDouble);
    return slot;
  }

  _LocalInfo? lookupLocal(String name) {
    for (var i = _scopes.length - 1; i >= 0; i--) {
      final hit = _scopes[i][name];
      if (hit != null) return hit;
    }
    return null;
  }

  int captureOuter(String name) =>
      outerCaptures.putIfAbsent(name, () => slotCount++);
}

class _BailoutException implements Exception {
  const _BailoutException();
}
