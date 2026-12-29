import 'dart:typed_data';

import 'package:tom_d4rt_ast/runtime.dart';

import 'native_vm_ffi_stub.dart'
    if (dart.library.ffi) 'native_vm_ffi_io.dart';

part 'fast_function_compiler.dart';
part 'fast_specializer.dart';
part 'native_vm_compiler.dart';
part 'native_vm_module_compiler.dart';

/// Compiled expression evaluator operating on a flat slot array [frame].
typedef FastExprFn = Object? Function(
  InterpreterVisitor v,
  List<Object?> frame,
  Object? thisVal,
);

/// Builder for a zero-map direct native constructor fast path.
///
/// Called once per call site when a bridged constructor is first resolved.
/// Returns a direct [FastExprFn] producing the unwrapped native object, or
/// `null` to fall back to the generic bridged constructor path.
typedef FastCtorBuilder = FastExprFn? Function(
  List<FastExprFn> posFns,
  List<String> namedNames,
  List<FastExprFn> namedFns,
);

/// Compiled statement runner operating on a flat slot array [frame].
typedef _StmtFn = void Function(
  InterpreterVisitor v,
  List<Object?> frame,
  Object? thisVal,
);

/// Compiled expression evaluator operating on a flat slot array [frame].
typedef _ExprFn = FastExprFn;

/// Compiled collection-element emitter appending into [out].
typedef _ElemFn = void Function(
  InterpreterVisitor v,
  List<Object?> frame,
  Object? thisVal,
  List<Object?> out,
);

/// Compiled loop entry point for `SForStatement` / `SWhileStatement` /
/// `SDoStatement`.
typedef CompiledForLoop = bool Function(InterpreterVisitor v);

/// Compiled collection-for entry point for `SForElement`.
typedef CompiledForElement = bool Function(
  InterpreterVisitor v,
  List<Object?> out,
);

/// Compiled single-for list literal entry point (`[for (final x in iter) expr]`).
typedef CompiledSingleForList = List<Object?>? Function(InterpreterVisitor v);

/// Lightweight closure-based JIT for hot AST loops (`SForStatement`,
/// `SWhileStatement`, `SDoStatement`, and `SForElement`) inside `tom_d4rt_ast`.
///
/// Compiles eligible loops once (cached via [Expando] on the AST node) into
/// native Dart closures operating on:
/// - flat `int`-indexed `List<Object?>` local frames (zero `Environment`/`Map`
///   allocations and zero String hashing),
/// - hidden-class `InterpretedInstance.fastGetSlot` / `fastSetSlot` with
///   monomorphic inline caches (for both reads and writes),
/// - inline-compiled 0-arg expression-body getters on `this`,
/// - native Dart arithmetic, bitwise, shift, comparison, `List`/`Map` index
///   read/write, `is`/`as`, and `clamp`/`max`/`min`/`add` fast paths,
/// - zero-throw `break` / `continue` / `return` control flow,
/// - monomorphic inline-cached bridged constructors with reusable argument
///   buffers and unboxed native pass-through (zero `BridgedInstance` churn),
/// - O(1) indexed slicing for `list.skip(start).take(count)`,
/// - mutable outer lexical variable write-back (with call-boundary sync so
///   nested closures observe exact live values).
///
/// If any unsupported AST construct or dynamic edge case is encountered,
/// compilation returns `null` (or execution returns `false` before side
/// effects) so the standard interpreter visitor handles it seamlessly.
class AstFastCompiler {
  AstFastCompiler._();

  static const int _kFlowNormal = 0;
  static const int _kFlowBreak = 1;
  static const int _kFlowContinue = 2;
  static const int _kFlowReturn = 3;

  static final Expando<_CacheBox<CompiledForLoop>> _forLoopCache = Expando();
  static final Expando<_CacheBox<CompiledForLoop>> _whileLoopCache = Expando();
  static final Expando<_CacheBox<CompiledForLoop>> _doLoopCache = Expando();
  static final Expando<_CacheBox<CompiledForElement>> _forElemCache = Expando();
  static final Expando<_CacheBox<CompiledSingleForList>> _singleForListCache =
      Expando();
  static final Expando<_CacheBox<CompiledFunction>> _fnCache = Expando();
  static final Expando<_CacheBox<NativeBytecodeFunction>> _nativeBcCache =
      Expando();
  static final Expando<_CacheBox<NativeModuleFunction>> _nativeMod0Cache =
      Expando();
  static final Expando<_CacheBox<CompiledSimpleCtor>> _simpleCtorCache =
      Expando();

  /// Returns a cached native C++ FFI [NativeBytecodeFunction] for [fn]'s
  /// current [FunctionCode], or `null` if ineligible or FFI library unavailable.
  static NativeBytecodeFunction? tryGetNativeBytecodeFunction(
    InterpretedFunction fn,
  ) {
    final code = fn.currentCode;
    var box = _nativeBcCache[code];
    if (box == null) {
      box = _CacheBox(_NativeVmCompiler(code).compile());
      _nativeBcCache[code] = box;
    }
    return box.value;
  }

  // FunctionCodes that already spent their one stale-world eviction (see
  // [shouldEvictNativeModule]). Keyed by code identity: a hot reload
  // publishes new FunctionCode objects, which get their own chance.
  static final Set<FunctionCode> _nmodEvictedOnce = <FunctionCode>{};

  /// Whether a cached native module for [code] should be evicted after a
  /// runtime bailout, allowing exactly one recompile per FunctionCode.
  /// A bailout can mean the closed world went stale (e.g. a subclass was
  /// added by hot reload without this entry's code changing, so its guard
  /// chain falls through to OP_BAILOUT); recompiling recaptures the world.
  /// Bounded to once per code so genuinely-bailing modules don't thrash.
  static bool shouldEvictNativeModule(FunctionCode code) =>
      _nmodEvictedOnce.add(code);

  /// Drops the cached [NativeModuleFunction] for [fn]'s current code so the
  /// next lookup recompiles it against the current class hierarchy.
  static void invalidateNativeModuleFunction0(InterpretedFunction fn) {
    _nativeMod0Cache[fn.currentCode] = null;
  }

  /// Returns a cached [NativeModuleFunction] for a 0-arg [InterpretedFunction]
  /// even when [CompiledFunction] returned `null`.
  static NativeModuleFunction? tryGetNativeModuleFunction0(
    InterpretedFunction fn,
  ) {
    final code = fn.currentCode;
    var box = _nativeMod0Cache[code];
    if (box == null) {
      box = _CacheBox(
        _NativeModuleCompiler(
          entryCode: code,
          entryEnv: fn.closure,
          entryOwnerClass: code.ownerType is InterpretedClass
              ? code.ownerType as InterpretedClass
              : null,
        ).compile(),
      );
      _nativeMod0Cache[code] = box;
    }
    return box.value;
  }

  /// Sentinel returned by [CompiledFunction.tryInvokeExternal] to fall back
  /// to the full interpreter.
  static final Object kNotHandled = Object();

  /// Builds a zero-list direct 1-arg native Dart callback wrapper for a
  /// compiled [InterpretedFunction] (used by bridged `List`/`Iterable`
  /// higher-order methods like `forEach`, `map`, `where`, `every`, `any`).
  /// Returns `null` when [cb] is not eligible or execution hooks are active.
  static Object? Function(Object?)? tryBuildCallback1(
    InterpreterVisitor v,
    Object? cb,
  ) {
    if (v.executionContext != null || Logger.isDebug) return null;
    if (cb is! InterpretedFunction) return null;
    final compiled = tryGetCompiledFunction(cb);
    if (compiled == null || compiled.paramCount != 1 || compiled._deoptimized) {
      return null;
    }
    final dInt1 = compiled.directInt1;
    if (dInt1 != null) {
      return (Object? a) {
        if (a is int) return dInt1(a);
        return D4.enterInterpreted(v, cb, <Object?>[a], const {});
      };
    }
    final dBool1 = compiled.directBoolInt1;
    if (dBool1 != null) {
      return (Object? a) {
        if (a is int) return dBool1(a);
        return D4.enterInterpreted(v, cb, <Object?>[a], const {});
      };
    }
    final thisVal = cb.boundThis;
    final dThisInt1 = compiled.directThisInt1;
    if (dThisInt1 != null && thisVal is InterpretedInstance) {
      return (Object? a) {
        if (a is int) return dThisInt1(thisVal, a);
        return D4.enterInterpreted(v, cb, <Object?>[a], const {});
      };
    }
    final env = cb.closure;
    return (Object? a) {
      final prev = identical(D4.activeVisitor, v) ? v : D4.pushActiveVisitor(v);
      final pushed = !identical(prev, v);
      try {
        return compiled.invoke1(v, thisVal, env, a);
      } on _BailoutException {
        return D4.enterInterpreted(v, cb, <Object?>[a], const {});
      } finally {
        if (pushed) D4.popActiveVisitor(prev);
      }
    };
  }

  /// Builds a zero-list direct 2-arg native Dart callback wrapper for a
  /// compiled [InterpretedFunction] (used by bridged `List.sort(compare)`,
  /// `fold`, `reduce`).
  static Object? Function(Object?, Object?)? tryBuildCallback2(
    InterpreterVisitor v,
    Object? cb,
  ) {
    if (v.executionContext != null || Logger.isDebug) return null;
    if (cb is! InterpretedFunction) return null;
    final compiled = tryGetCompiledFunction(cb);
    if (compiled == null || compiled.paramCount != 2 || compiled._deoptimized) {
      return null;
    }
    final dInt2 = compiled.directInt2;
    if (dInt2 != null) {
      return (Object? a, Object? b) {
        if (a is int && b is int) return dInt2(a, b);
        return D4.enterInterpreted(v, cb, <Object?>[a, b], const {});
      };
    }
    final thisVal = cb.boundThis;
    final env = cb.closure;
    return (Object? a, Object? b) {
      final prev = identical(D4.activeVisitor, v) ? v : D4.pushActiveVisitor(v);
      final pushed = !identical(prev, v);
      try {
        return compiled.invoke2(v, thisVal, env, a, b);
      } on _BailoutException {
        return D4.enterInterpreted(v, cb, <Object?>[a, b], const {});
      } finally {
        if (pushed) D4.popActiveVisitor(prev);
      }
    };
  }

  /// Returns a cached [CompiledFunction] for [fn]'s current [FunctionCode],
  /// compiling it lazily on first call, or `null` if ineligible.
  static CompiledFunction? tryGetCompiledFunction(InterpretedFunction fn) {
    final code = fn.currentCode;
    var box = _fnCache[code];
    if (box == null) {
      box = _CacheBox(_compileFunction(code));
      _fnCache[code] = box;
    }
    return box.value;
  }

  /// Returns a cached [CompiledSimpleCtor] for simple `this.field`
  /// constructors on [klass] (zero Environment/HashMap allocation).
  static CompiledSimpleCtor? tryGetCompiledSimpleCtor(
    InterpretedClass klass,
    InterpretedFunction ctor,
  ) {
    if (!klass.isSimpleNoInitClass) return null;
    final code = ctor.currentCode;
    var box = _simpleCtorCache[code];
    if (box == null) {
      box = _CacheBox(_compileSimpleCtor(klass, code));
      _simpleCtorCache[code] = box;
    }
    return box.value;
  }

  static CompiledSimpleCtor? _compileSimpleCtor(
    InterpretedClass klass,
    FunctionCode code,
  ) {
    if (!code.isInitializer || code.isFactory) return null;
    if (code.body is! SEmptyFunctionBody) return null;
    final inits = code.constructorInitializers;
    if (inits != null && inits.isNotEmpty) return null;
    if (code.typeParameterNames.isNotEmpty) return null;

    final params = code.parameters?.parameters ?? const <SFormalParameter>[];
    final posSlots = <int>[];
    final posIsDouble = <bool>[];
    final namedSlots = <String, int>{};
    final namedIsDouble = <String, bool>{};
    final requiredNamed = <String>[];

    for (final p in params) {
      if (p is! SFieldFormalParameter) return null;
      if (p.defaultClause != null) return null;
      final name = p.name?.name;
      if (name == null) return null;
      final slot = klass.fastFieldSlotOf(name);
      if (slot == null) return null;
      final isDouble = klass.fastFieldIsDouble[slot];
      if (p.isRequiredPositional) {
        posSlots.add(slot);
        posIsDouble.add(isDouble);
      } else if (p.isNamed) {
        namedSlots[name] = slot;
        namedIsDouble[name] = isDouble;
        if (p.isRequiredNamed) requiredNamed.add(name);
      } else {
        return null;
      }
    }

    return CompiledSimpleCtor(
      fieldCount: klass.fastFieldNames.length,
      posCount: posSlots.length,
      posFieldSlots: posSlots,
      posIsDouble: posIsDouble,
      namedFieldSlots: namedSlots,
      namedIsDouble: namedIsDouble,
      requiredNamedNames: requiredNamed,
    );
  }

  static CompiledFunction? _compileFunction(FunctionCode code) {
    if (code.isAsync ||
        code.isGenerator ||
        code.isAsyncGenerator ||
        code.isAbstract ||
        code.isInitializer) {
      return null;
    }
    if (code.redirectedFactoryTarget != null) return null;
    if (code.typeParameterNames.isNotEmpty) return null;
    if (code.declaredReturnTypeApplied != null) return null;
    // Methods store only their return-type annotation; the interpreter resolves
    // it (including bound class type arguments) and enforces the return check.
    if (code.declaredReturnType == null && code.returnTypeNode != null) {
      return null;
    }

    final body = code.body;
    final bool isExprBody;
    SAstNode bodyNode;
    if (body is SExpressionFunctionBody && body.expression != null) {
      isExprBody = true;
      bodyNode = body.expression!;
    } else if (body is SBlockFunctionBody && body.block != null) {
      isExprBody = false;
      bodyNode = body.block!;
    } else {
      return null;
    }

    final params = code.parameters?.parameters ?? const <SFormalParameter>[];
    final paramNames = <String>[];
    final paramTypeNames = <String?>[];
    final paramNullable = <bool>[];
    final paramIsDouble = <bool>[];

    for (final p in params) {
      if (!p.isRequiredPositional) return null;
      if (p is SFieldFormalParameter || p is SSuperFormalParameter) return null;
      final pname = p.name?.name;
      if (pname == null) return null;
      paramNames.add(pname);

      String? typeName;
      bool nullable = true;
      bool isDouble = false;
      if (p is SRegularFormalParameter && p.functionTypedSuffix != null) {
        // Function-typed parameters need the interpreter's structural
        // argument check; the compiled fast path only checks named types.
        return null;
      } else {
        final t = p.type;
        if (t == null) {
          typeName = null;
        } else if (t is SNamedType && t.importPrefix == null) {
          final n = t.name?.name;
          if (n == null || n == 'dynamic' || n == 'void') {
            typeName = null;
          } else if (t.typeArguments != null && n != 'List' && n != 'Map') {
            return null;
          } else {
            typeName = n;
            nullable = t.isNullable;
            isDouble = n == 'double';
          }
        } else if (t is SGenericFunctionType) {
          typeName = null;
        } else {
          return null;
        }
      }
      paramTypeNames.add(typeName);
      paramNullable.add(nullable);
      paramIsDouble.add(isDouble);
    }

    final assigned = <String>{};
    if (!_scanSafety(bodyNode, assigned, allowLoopControlFlow: !isExprBody)) {
      return null;
    }

    final ctx = _CompileCtx(
      assignedInLoop: assigned,
      isFunctionCompilation: true,
    );
    final paramSlots = <int>[];
    for (var i = 0; i < paramNames.length; i++) {
      paramSlots.add(
        ctx.declareLocal(paramNames[i], isDouble: paramIsDouble[i]),
      );
    }

    _ExprFn? exprFn;
    _StmtFn? stmtFn;
    var effectiveExprBody = isExprBody;
    var hasFlow = false;
    if (isExprBody) {
      exprFn = _compileExpr(bodyNode, ctx, unwrapNative: false);
      if (exprFn == null) return null;
    } else {
      // Expression-body reduction: pure return-tree blocks (`return e;`,
      // `if (c) return e1; return e2;`, `if (c) return e1; else return e2;`)
      // compile directly as `_ExprFn`, eliminating `v.fastFlow` + `try/finally`.
      final reduced = bodyNode is SBlock
          ? _tryCompileBlockAsExpr(bodyNode, ctx)
          : null;
      if (reduced != null) {
        effectiveExprBody = true;
        exprFn = reduced;
      } else {
        stmtFn = _compileStmt(bodyNode, ctx);
        if (stmtFn == null) return null;
        hasFlow = _containsFlowControl(bodyNode);
      }
    }

    final directInt1 = _FastSpecializer.tryCompileDirectInt1(
      code,
      paramNames,
      paramTypeNames,
      paramNullable,
      isExprBody,
      bodyNode,
    );
    final directBoolInt1 = directInt1 == null
        ? _FastSpecializer.tryCompileDirectBoolInt1(
            code,
            paramNames,
            paramTypeNames,
            paramNullable,
            isExprBody,
            bodyNode,
          )
        : null;
    final directInt2 = _FastSpecializer.tryCompileDirectInt2(
      code,
      paramNames,
      paramTypeNames,
      paramNullable,
      isExprBody,
      bodyNode,
    );
    final directThis0 = _FastSpecializer.tryCompileDirectThis0(
      code,
      paramNames,
      isExprBody,
      bodyNode,
    );
    final directThisInt1 = (directInt1 == null && directBoolInt1 == null)
        ? _FastSpecializer.tryCompileDirectThisInt1(
            code,
            paramNames,
            paramTypeNames,
            paramNullable,
            isExprBody,
            bodyNode,
          )
        : null;

    final nativeBc = _NativeVmCompiler(
      code,
      onlyIfLoopOrRecursive: directInt1 != null || directBoolInt1 != null,
    ).compile();

    return CompiledFunction._(
      paramCount: paramNames.length,
      paramSlots: paramSlots,
      paramTypeNames: paramTypeNames,
      paramNullable: paramNullable,
      paramIsDouble: paramIsDouble,
      frameSize: ctx.slotCount,
      outerEntries: ctx.outerCaptures.entries.toList(growable: false),
      mutableOuterNames: Set<String>.of(ctx.mutableOuters),
      isExpressionBody: effectiveExprBody,
      hasFlowControl: hasFlow,
      exprBody: exprFn,
      stmtBody: stmtFn,
      name: code.name,
      declaredReturnType: code.declaredReturnType,
      returnIsNullable: code.isNullable,
      ownerClass: code.ownerType is InterpretedClass
          ? code.ownerType as InterpretedClass
          : null,
      directInt1: directInt1,
      directInt2: directInt2,
      directBoolInt1: directBoolInt1,
      directThis0: directThis0,
      directThisInt1: directThisInt1,
      nativeBc: nativeBc,
      sourceCode: code,
      paramNames: paramNames,
    );
  }

  /// Embedder-registered zero-map direct native constructor builders, keyed by
  /// `(nativeType, ctorName)`.
  static final Map<Type, Map<String, FastCtorBuilder>> _fastCtors = {};

  /// Registers a zero-map direct native constructor builder for [nativeType]
  /// and constructor [ctorName] (use `''` for the default unnamed constructor).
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
      box = _CacheBox(_compileTopLevelLoop(node));
      _forLoopCache[node] = box;
    }
    final fn = box.value;
    if (fn == null) return false;
    return fn(v);
  }

  /// Attempts to run a `while` statement via its compiled fast path.
  static bool tryRunWhileStatement(InterpreterVisitor v, SWhileStatement node) {
    var box = _whileLoopCache[node];
    if (box == null) {
      box = _CacheBox(_compileTopLevelLoop(node));
      _whileLoopCache[node] = box;
    }
    final fn = box.value;
    if (fn == null) return false;
    return fn(v);
  }

  /// Attempts to run a `do-while` statement via its compiled fast path.
  static bool tryRunDoStatement(InterpreterVisitor v, SDoStatement node) {
    var box = _doLoopCache[node];
    if (box == null) {
      box = _CacheBox(_compileTopLevelLoop(node));
      _doLoopCache[node] = box;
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
    if (!unwrapNative) return false;
    var box = _forElemCache[node];
    if (box == null) {
      box = _CacheBox(_compileForElement(node, unwrapNative: true));
      _forElemCache[node] = box;
    }
    final fn = box.value;
    if (fn == null) return false;
    return fn(v, out);
  }

  /// Attempts to run a single-element `[for (final x in iter) expr]` list
  /// literal directly, allocating a pre-sized list when the iterable is a
  /// `List`. Returns `null` to fall back to the generic path.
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
  // Top-level loop compilation (for, for-in, while, do-while)
  // ---------------------------------------------------------------------------

  static CompiledForLoop? _compileTopLevelLoop(SAstNode loopNode) {
    final assigned = <String>{};
    if (!_scanSafety(loopNode, assigned, allowLoopControlFlow: true)) {
      return null;
    }

    final ctx = _CompileCtx(assignedInLoop: assigned);
    final _StmtFn? compiledLoop = _compileLoopStmt(loopNode, ctx);
    if (compiledLoop == null) return null;

    final frameSize = ctx.slotCount;
    final outerEntries = ctx.outerCaptures.entries.toList(growable: false);
    final mutableOuterEntries = ctx.mutableOuters
        .map((name) => MapEntry(name, ctx.outerCaptures[name]!))
        .toList(growable: false);
    final hasMutableOuters = mutableOuterEntries.isNotEmpty;
    final reusableFrame = List<Object?>.filled(frameSize, null);
    final reusableIsLexicalMutable = hasMutableOuters
        ? List<bool>.filled(mutableOuterEntries.length, false)
        : const <bool>[];
    var inUse = false;

    return (InterpreterVisitor v) {
      final thisVal = v.environment.lookup('this');
      final effectiveThis = identical(thisVal, Environment.kNotFound)
          ? null
          : thisVal;
      final bool nested = inUse;
      final frame = nested
          ? List<Object?>.filled(frameSize, null)
          : reusableFrame;
      final isLexicalMutable = hasMutableOuters
          ? (nested
                ? List<bool>.filled(mutableOuterEntries.length, false)
                : reusableIsLexicalMutable)
          : const <bool>[];
      final prevInUse = inUse;
      inUse = true;
      final prevVisitor = D4.pushActiveVisitor(v);
      final prevFastFlow = v.fastFlow;
      final prevFastRet = v.fastReturnValue;
      v.fastFlow = _kFlowNormal;
      v.fastReturnValue = null;
      var loaded = false;
      try {
        if (!_loadOuterCaptures(
          v,
          frame,
          outerEntries,
          mutableOuterEntries,
          isLexicalMutable,
        )) {
          return false;
        }
        loaded = true;
        compiledLoop(v, frame, effectiveThis);
        if (hasMutableOuters) {
          _writeBackMutableOuters(
            v,
            frame,
            mutableOuterEntries,
            isLexicalMutable,
          );
          loaded = false;
        }
        if (v.fastFlow == _kFlowReturn) {
          final retVal = v.fastReturnValue;
          v.fastFlow = prevFastFlow;
          v.fastReturnValue = prevFastRet;
          v.performCompiledReturn(retVal);
          return true;
        }
        return true;
      } on _BailoutException {
        // No write-back here: returning false makes the caller re-run the
        // loop through the interpreter from the environment as it was
        // before this compiled attempt. Writing frame values back first
        // would pollute that re-run — `do { if (done) break; done = true; }
        // while (value)` with a non-bool `value` bailed out after setting
        // the frame's `done`, the write-back made the re-run see
        // `done == true`, break immediately, and never re-check the
        // condition that should have raised.
        return false;
      } catch (_) {
        if (loaded && hasMutableOuters) {
          _writeBackMutableOuters(
            v,
            frame,
            mutableOuterEntries,
            isLexicalMutable,
          );
        }
        rethrow;
      } finally {
        v.fastFlow = prevFastFlow;
        v.fastReturnValue = prevFastRet;
        D4.popActiveVisitor(prevVisitor);
        inUse = prevInUse;
      }
    };
  }

  static _StmtFn? _compileLoopStmt(SAstNode node, _CompileCtx ctx) {
    if (node is SForStatement) return _compileForStmtInner(node, ctx);
    if (node is SWhileStatement) return _compileWhileStmtInner(node, ctx);
    if (node is SDoStatement) return _compileDoStmtInner(node, ctx);
    return null;
  }

  static _StmtFn? _compileForStmtInner(SForStatement node, _CompileCtx ctx) {
    final body = node.body;
    final parts = node.forLoopParts;
    if (body == null || parts == null) return null;

    if (parts is SForEachPartsWithDeclaration) {
      if (parts.isAwait) return null;
      final varName = parts.loopVariable?.identifier?.name;
      final iterNode = parts.iterable;
      if (varName == null || iterNode == null) return null;

      final iterExpr = _compileExpr(iterNode, ctx, unwrapNative: false);
      if (iterExpr == null) return null;

      ctx.pushScope();
      final varSlot = ctx.declareLocal(varName, isDouble: false);
      final bodyFn = _compileStmt(body, ctx);
      ctx.popScope();
      if (bodyFn == null) return null;

      return (v, frame, thisVal) {
        final rawIter = iterExpr(v, frame, thisVal);
        final iter = _asIterable(rawIter);
        if (iter == null) throw const _BailoutException();
        if (iter is List) {
          final len = iter.length;
          for (var i = 0; i < len; i++) {
            frame[varSlot] = iter[i];
            bodyFn(v, frame, thisVal);
            final flow = v.fastFlow;
            if (flow != _kFlowNormal) {
              if (flow == _kFlowBreak) {
                v.fastFlow = _kFlowNormal;
                break;
              }
              if (flow == _kFlowContinue) {
                v.fastFlow = _kFlowNormal;
                continue;
              }
              return; // _kFlowReturn
            }
          }
        } else {
          for (final item in iter) {
            frame[varSlot] = item;
            bodyFn(v, frame, thisVal);
            final flow = v.fastFlow;
            if (flow != _kFlowNormal) {
              if (flow == _kFlowBreak) {
                v.fastFlow = _kFlowNormal;
                break;
              }
              if (flow == _kFlowContinue) {
                v.fastFlow = _kFlowNormal;
                continue;
              }
              return;
            }
          }
        }
      };
    }

    if (parts is SForPartsWithDeclarations) {
      final declList = parts.variables;
      if (declList == null || declList.isLate || declList.isConst) return null;
      final decls = declList.variables;
      if (decls.isEmpty) return null;

      // Fast fused C-style integer for-loop superinstruction:
      // `for (var i = init; i < limit; i++)` (or `<=`, `>`, `>=`, `i--`,
      // `++i`, `--i`, `i += step`, `i -= step`) with native Dart `int` counter.
      final fused = _tryCompileFusedIntFor(parts, body, ctx);
      if (fused != null) return fused;

      ctx.pushScope();
      final isDouble = ResolvedBinding.declaresDouble(declList.type);
      final initStmts = <_StmtFn>[];
      for (final decl in decls) {
        final varName = decl.name?.name;
        if (varName == null) {
          ctx.popScope();
          return null;
        }
        final initNode = decl.initializer;
        final initExpr = initNode != null
            ? _compileExpr(initNode, ctx, unwrapNative: false)
            : null;
        if (initNode != null && initExpr == null) {
          ctx.popScope();
          return null;
        }
        final slot = ctx.declareLocal(varName, isDouble: isDouble);
        if (initExpr == null) {
          initStmts.add((_, frame, _) => frame[slot] = null);
        } else if (isDouble) {
          initStmts.add((v, frame, thisVal) {
            final val = initExpr(v, frame, thisVal);
            frame[slot] = val is int ? val.toDouble() : val;
          });
        } else {
          initStmts.add((v, frame, thisVal) {
            frame[slot] = initExpr(v, frame, thisVal);
          });
        }
      }

      final condExpr = parts.condition != null
          ? _compileExpr(parts.condition!, ctx, unwrapNative: false)
          : null;
      if (parts.condition != null && condExpr == null) {
        ctx.popScope();
        return null;
      }

      final updFns = <_ExprFn>[];
      for (final u in parts.updaters) {
        final uf = _compileExpr(u, ctx, unwrapNative: false);
        if (uf == null) {
          ctx.popScope();
          return null;
        }
        updFns.add(uf);
      }

      final bodyFn = _compileStmt(body, ctx);
      ctx.popScope();
      if (bodyFn == null) return null;
      final hasFlow = _containsFlowControl(body);

      final initFn = initStmts.length == 1
          ? initStmts[0]
          : (InterpreterVisitor v, List<Object?> frame, Object? thisVal) {
              for (var i = 0; i < initStmts.length; i++) {
                initStmts[i](v, frame, thisVal);
              }
            };

      if (updFns.length == 1) {
        final upd0 = updFns[0];
        if (!hasFlow) {
          return (v, frame, thisVal) {
            initFn(v, frame, thisVal);
            while (true) {
              if (condExpr != null) {
                final c = condExpr(v, frame, thisVal);
                if (c is! bool) throw const _BailoutException();
                if (!c) break;
              }
              bodyFn(v, frame, thisVal);
              upd0(v, frame, thisVal);
            }
          };
        }
        return (v, frame, thisVal) {
          initFn(v, frame, thisVal);
          while (true) {
            if (condExpr != null) {
              final c = condExpr(v, frame, thisVal);
              if (c is! bool) throw const _BailoutException();
              if (!c) break;
            }
            bodyFn(v, frame, thisVal);
            final flow = v.fastFlow;
            if (flow != _kFlowNormal) {
              if (flow == _kFlowBreak) {
                v.fastFlow = _kFlowNormal;
                break;
              }
              if (flow == _kFlowContinue) {
                v.fastFlow = _kFlowNormal;
              } else {
                return;
              }
            }
            upd0(v, frame, thisVal);
          }
        };
      }

      return (v, frame, thisVal) {
        initFn(v, frame, thisVal);
        while (true) {
          if (condExpr != null) {
            final c = condExpr(v, frame, thisVal);
            if (c is! bool) throw const _BailoutException();
            if (!c) break;
          }
          bodyFn(v, frame, thisVal);
          if (hasFlow) {
            final flow = v.fastFlow;
            if (flow != _kFlowNormal) {
              if (flow == _kFlowBreak) {
                v.fastFlow = _kFlowNormal;
                break;
              }
              if (flow == _kFlowContinue) {
                v.fastFlow = _kFlowNormal;
              } else {
                return;
              }
            }
          }
          for (var i = 0; i < updFns.length; i++) {
            updFns[i](v, frame, thisVal);
          }
        }
      };
    }

    if (parts is SForPartsWithExpression) {
      final initExpr = parts.initialization != null
          ? _compileExpr(parts.initialization!, ctx, unwrapNative: false)
          : null;
      if (parts.initialization != null && initExpr == null) return null;

      final condExpr = parts.condition != null
          ? _compileExpr(parts.condition!, ctx, unwrapNative: false)
          : null;
      if (parts.condition != null && condExpr == null) return null;

      final updFns = <_ExprFn>[];
      for (final u in parts.updaters) {
        final uf = _compileExpr(u, ctx, unwrapNative: false);
        if (uf == null) return null;
        updFns.add(uf);
      }

      final bodyFn = _compileStmt(body, ctx);
      if (bodyFn == null) return null;

      return (v, frame, thisVal) {
        if (initExpr != null) initExpr(v, frame, thisVal);
        while (true) {
          if (condExpr != null) {
            final c = condExpr(v, frame, thisVal);
            if (c is! bool) throw const _BailoutException();
            if (!c) break;
          }
          bodyFn(v, frame, thisVal);
          final flow = v.fastFlow;
          if (flow != _kFlowNormal) {
            if (flow == _kFlowBreak) {
              v.fastFlow = _kFlowNormal;
              break;
            }
            if (flow == _kFlowContinue) {
              v.fastFlow = _kFlowNormal;
            } else {
              return;
            }
          }
          for (var i = 0; i < updFns.length; i++) {
            updFns[i](v, frame, thisVal);
          }
        }
      };
    }

    return null;
  }

  static _StmtFn? _compileWhileStmtInner(
    SWhileStatement node,
    _CompileCtx ctx,
  ) {
    if (node.condition == null || node.body == null) return null;
    final condExpr = _compileExpr(node.condition!, ctx, unwrapNative: false);
    if (condExpr == null) return null;
    final bodyFn = _compileStmt(node.body!, ctx);
    if (bodyFn == null) return null;
    if (!_containsFlowControl(node.body!)) {
      return (v, frame, thisVal) {
        while (true) {
          final c = condExpr(v, frame, thisVal);
          if (c is! bool) throw const _BailoutException();
          if (!c) break;
          bodyFn(v, frame, thisVal);
        }
      };
    }

    return (v, frame, thisVal) {
      while (true) {
        final c = condExpr(v, frame, thisVal);
        if (c is! bool) throw const _BailoutException();
        if (!c) break;
        bodyFn(v, frame, thisVal);
        final flow = v.fastFlow;
        if (flow != _kFlowNormal) {
          if (flow == _kFlowBreak) {
            v.fastFlow = _kFlowNormal;
            break;
          }
          if (flow == _kFlowContinue) {
            v.fastFlow = _kFlowNormal;
            continue;
          }
          return;
        }
      }
    };
  }

  static _StmtFn? _compileDoStmtInner(SDoStatement node, _CompileCtx ctx) {
    if (node.condition == null || node.body == null) return null;
    final bodyFn = _compileStmt(node.body!, ctx);
    if (bodyFn == null) return null;
    final condExpr = _compileExpr(node.condition!, ctx, unwrapNative: false);
    if (condExpr == null) return null;
    if (!_containsFlowControl(node.body!)) {
      return (v, frame, thisVal) {
        do {
          bodyFn(v, frame, thisVal);
          final c = condExpr(v, frame, thisVal);
          if (c is! bool) throw const _BailoutException();
          if (!c) break;
        } while (true);
      };
    }

    return (v, frame, thisVal) {
      do {
        bodyFn(v, frame, thisVal);
        final flow = v.fastFlow;
        if (flow != _kFlowNormal) {
          if (flow == _kFlowBreak) {
            v.fastFlow = _kFlowNormal;
            break;
          }
          if (flow == _kFlowContinue) {
            v.fastFlow = _kFlowNormal;
          } else {
            return;
          }
        }
        final c = condExpr(v, frame, thisVal);
        if (c is! bool) throw const _BailoutException();
        if (!c) break;
      } while (true);
    };
  }

  // ---------------------------------------------------------------------------
  // Collection-for compilation
  // ---------------------------------------------------------------------------

  static CompiledForElement? _compileForElement(
    SForElement node, {
    required bool unwrapNative,
  }) {
    final body = node.body;
    final parts = node.forLoopParts;
    if (body == null || parts == null) return null;

    final assigned = <String>{};
    if (!_scanSafety(body, assigned, allowLoopControlFlow: false)) return null;

    final ctx = _CompileCtx(assignedInLoop: assigned);
    final compiled = _compileForElementInner(
      node,
      ctx,
      unwrapNative: unwrapNative,
    );
    if (compiled == null) return null;
    if (ctx.mutableOuters.isNotEmpty) return null;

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
        if (!_loadOuterCaptures(v, frame, outerEntries, const [], const [])) {
          return false;
        }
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
    if (!_scanSafety(iterNode, assigned, allowLoopControlFlow: false) ||
        !_scanSafety(body, assigned, allowLoopControlFlow: false)) {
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
    if (ctx.mutableOuters.isNotEmpty) return null;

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
          if (!_loadOuterCaptures(v, frame, outerEntries, const [], const [])) {
            return null;
          }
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
        if (!_loadOuterCaptures(v, frame, outerEntries, const [], const [])) {
          return null;
        }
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
      final loopVarType = parts.loopVariable?.type;
      return (v, frame, thisVal, out) {
        final iter = _asIterable(iterExpr(v, frame, thisVal));
        if (iter == null) throw const _BailoutException();
        if (iter is List) {
          final len = iter.length;
          for (var i = 0; i < len; i++) {
            final item = loopVarType != null
                ? v.checkAssignmentType(loopVarType, iter[i], name: varName)
                : iter[i];
            frame[varSlot] = item;
            bodyElem(v, frame, thisVal, out);
          }
        } else {
          for (final rawItem in iter) {
            final item = loopVarType != null
                ? v.checkAssignmentType(loopVarType, rawItem, name: varName)
                : rawItem;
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
      final declType = parts.variables?.type;
      final isDouble = ResolvedBinding.declaresDouble(declType);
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
        if (declType != null) {
          initVal = v.checkAssignmentType(declType, initVal, name: varName);
        }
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
      if (!_containsFlowControl(node)) {
        if (compiled.length == 2) {
          final s0 = compiled[0];
          final s1 = compiled[1];
          return (v, frame, thisVal) {
            s0(v, frame, thisVal);
            s1(v, frame, thisVal);
          };
        }
        if (compiled.length == 3) {
          final s0 = compiled[0];
          final s1 = compiled[1];
          final s2 = compiled[2];
          return (v, frame, thisVal) {
            s0(v, frame, thisVal);
            s1(v, frame, thisVal);
            s2(v, frame, thisVal);
          };
        }
        return (v, frame, thisVal) {
          for (var i = 0; i < compiled.length; i++) {
            compiled[i](v, frame, thisVal);
          }
        };
      }
      return (v, frame, thisVal) {
        for (var i = 0; i < compiled.length; i++) {
          compiled[i](v, frame, thisVal);
          if (v.fastFlow != _kFlowNormal) return;
        }
      };
    }

    if (node is SVariableDeclarationStatement) {
      final list = node.variables;
      if (list == null || list.isLate || list.isConst) return null;
      // A declared local type is checked on initialization by the interpreter
      // (`checkAssignmentType`); the fast path stores the initializer
      // unchecked, so let the interpreter handle typed declarations.
      if (list.type != null) return null;
      if (list.type is SNamedType &&
          (list.type as SNamedType).typeArguments?.arguments.isNotEmpty ==
              true &&
          list.variables.any(
            (v) =>
                v.initializer is SInstanceCreationExpression ||
                v.initializer is SMethodInvocation,
          )) {
        return null;
      }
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
          final c = cond(v, frame, thisVal);
          if (c is! bool) throw const _BailoutException();
          if (c) thenFn(v, frame, thisVal);
        };
      }
      return (v, frame, thisVal) {
        final c = cond(v, frame, thisVal);
        if (c is! bool) throw const _BailoutException();
        if (c) {
          thenFn(v, frame, thisVal);
        } else {
          elseFn(v, frame, thisVal);
        }
      };
    }

    if (node is SForStatement) return _compileForStmtInner(node, ctx);
    if (node is SWhileStatement) return _compileWhileStmtInner(node, ctx);
    if (node is SDoStatement) return _compileDoStmtInner(node, ctx);

    if (node is SBreakStatement) {
      if (node.label != null) return null;
      return (v, _, _) {
        v.fastFlow = _kFlowBreak;
      };
    }

    if (node is SContinueStatement) {
      if (node.label != null) return null;
      return (v, _, _) {
        v.fastFlow = _kFlowContinue;
      };
    }

    if (node is SReturnStatement) {
      final exprNode = node.expression;
      if (exprNode == null) {
        return (v, _, _) {
          v.fastReturnValue = null;
          v.fastFlow = _kFlowReturn;
        };
      }
      final expr = _compileExpr(exprNode, ctx, unwrapNative: false);
      if (expr == null) return null;
      return (v, frame, thisVal) {
        v.fastReturnValue = expr(v, frame, thisVal);
        v.fastFlow = _kFlowReturn;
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
    if (node is SStringInterpolation) {
      final parts = <_ExprFn>[];
      for (final el in node.elements) {
        if (el is SInterpolationString) {
          final lit = el.value;
          parts.add((_, _, _) => lit);
        } else if (el is SInterpolationExpression && el.expression != null) {
          final e = _compileExpr(el.expression!, ctx, unwrapNative: false);
          if (e == null) return null;
          parts.add(e);
        } else {
          return null;
        }
      }
      return (v, frame, thisVal) {
        final buf = StringBuffer();
        for (var i = 0; i < parts.length; i++) {
          final val = parts[i](v, frame, thisVal);
          buf.write(val is String ? val : v.stringify(val));
        }
        return buf.toString();
      };
    }
    if (node is SThrowExpression) {
      if (node.expression == null) return null;
      final expr = _compileExpr(node.expression!, ctx, unwrapNative: false);
      if (expr == null) return null;
      return (v, frame, thisVal) {
        final err = expr(v, frame, thisVal);
        throw InternalInterpreterD4rtException(err);
      };
    }
    if (node is SThisExpression) {
      return (_, _, thisVal) {
        if (thisVal == null) throw const _BailoutException();
        return thisVal;
      };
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

    if (node is SIndexExpression) {
      if (node.isNullAware || node.target == null || node.index == null) {
        return null;
      }
      // Fused local[local] fast path (1 closure call instead of 3).
      if (node.target is SSimpleIdentifier && node.index is SSimpleIdentifier) {
        final tLocal = ctx.lookupLocal((node.target as SSimpleIdentifier).name);
        final iLocal = ctx.lookupLocal((node.index as SSimpleIdentifier).name);
        if (tLocal != null && iLocal != null) {
          final tSlot = tLocal.slot;
          final iSlot = iLocal.slot;
          return (_, frame, _) {
            var target = frame[tSlot];
            if (target is BridgedInstance) target = target.nativeObject;
            final idx = frame[iSlot];
            if (target is List && idx is int) {
              final val = target[idx];
              return (unwrapNative && val is BridgedInstance)
                  ? val.nativeObject
                  : val;
            }
            if (target is Map) {
              final key = idx is BridgedEnumValue ? idx.nativeValue : idx;
              final val = target[key];
              return (unwrapNative && val is BridgedInstance)
                  ? val.nativeObject
                  : val;
            }
            if (target is String && idx is int) return target[idx];
            throw const _BailoutException();
          };
        }
      }
      final targetExpr = _compileExpr(node.target!, ctx, unwrapNative: false);
      final indexExpr = _compileExpr(node.index!, ctx, unwrapNative: false);
      if (targetExpr == null || indexExpr == null) return null;
      return (v, frame, thisVal) {
        var target = targetExpr(v, frame, thisVal);
        if (target is BridgedInstance) target = target.nativeObject;
        final idx = indexExpr(v, frame, thisVal);
        if (target is List && idx is int) {
          final val = target[idx];
          return (unwrapNative && val is BridgedInstance)
              ? val.nativeObject
              : val;
        }
        if (target is Map) {
          final key = idx is BridgedEnumValue ? idx.nativeValue : idx;
          final val = target[key];
          return (unwrapNative && val is BridgedInstance)
              ? val.nativeObject
              : val;
        }
        if (target is String && idx is int) {
          return target[idx];
        }
        throw const _BailoutException();
      };
    }

    if (node is SBinaryExpression) {
      if (node.leftOperand == null || node.rightOperand == null) return null;
      final fusedBin = _tryCompileFusedBinary(
        node.operator,
        node.leftOperand!,
        node.rightOperand!,
        ctx,
      );
      if (fusedBin != null) return fusedBin;
      final left = _compileExpr(node.leftOperand!, ctx, unwrapNative: false);
      final right = _compileExpr(node.rightOperand!, ctx, unwrapNative: false);
      if (left == null || right == null) return null;
      return _compileBinary(node.operator, left, right);
    }

    if (node is SPrefixExpression) {
      return _compilePrefix(node, ctx);
    }

    if (node is SPostfixExpression) {
      return _compilePostfix(node, ctx, unwrapNative: unwrapNative);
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
        // A non-bool condition (null from a dynamic, a String, ...) is a
        // TypeError in Dart, not the else branch. Bail out so the
        // interpreter raises it — the same treatment `||`/`&&` get in
        // [_compileBinary].
        final c = cond(v, frame, thisVal);
        if (c is! bool) throw const _BailoutException();
        return c ? thenE(v, frame, thisVal) : elseE(v, frame, thisVal);
      };
    }

    if (node is SAsExpression) {
      return _compileAs(node, ctx, unwrapNative: unwrapNative);
    }

    if (node is SIsExpression) {
      return _compileIs(node, ctx);
    }

    if (node is SAssignmentExpression) {
      return _compileAssignment(node, ctx);
    }

    if (node is SListLiteral) {
      if (node.isConst) return null;
      return _compileListLiteral(node, ctx, unwrapNative: unwrapNative);
    }
    if (node is SSetOrMapLiteral) {
      if (node.isConst) return null;
      return _compileMapLiteral(node, ctx);
    }

    if (node is SMethodInvocation) {
      return _compileMethodInvocation(node, ctx, unwrapNative: unwrapNative);
    }

    if (node is SInstanceCreationExpression) {
      if (!node.isConst) {
        final typedList = _tryCompileTypedListCreation(node, ctx);
        if (typedList != null) return typedList;
      }
      if (ctx.isFunctionCompilation) return null;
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

  static _ExprFn? _compileMapLiteral(SSetOrMapLiteral node, _CompileCtx ctx) {
    final typeArgs = node.typeArguments?.arguments;
    final bool isMap = node.isMap || (typeArgs != null && typeArgs.length == 2);
    if (!isMap || node.isSet) return null;

    String? valTypeName;
    if (typeArgs != null && typeArgs.isNotEmpty) {
      if (typeArgs.length != 2) return null;
      final k = typeArgs[0];
      final v = typeArgs[1];
      if (k is! SNamedType || k.name?.name != 'String' || k.isNullable) {
        return null;
      }
      if (v is! SNamedType ||
          v.importPrefix != null ||
          v.typeArguments != null) {
        return null;
      }
      valTypeName = v.name?.name;
      if (valTypeName != 'double' &&
          valTypeName != 'int' &&
          valTypeName != 'num' &&
          valTypeName != 'String' &&
          valTypeName != 'bool' &&
          valTypeName != 'Object' &&
          valTypeName != 'dynamic') {
        return null;
      }
    }

    final keyFns = <_ExprFn>[];
    final valFns = <_ExprFn>[];
    for (final el in node.elements) {
      if (el is! SMapLiteralEntry || el.key == null || el.value == null) {
        return null;
      }
      final kf = _compileExpr(el.key!, ctx, unwrapNative: false);
      final vf = _compileExpr(el.value!, ctx, unwrapNative: false);
      if (kf == null || vf == null) return null;
      keyFns.add(kf);
      valFns.add(vf);
    }

    if (valTypeName == 'double') {
      return (v, frame, thisVal) {
        final m = <String, double>{};
        for (var i = 0; i < keyFns.length; i++) {
          final k = keyFns[i](v, frame, thisVal) as String;
          final val = valFns[i](v, frame, thisVal);
          m[k] = val is int ? val.toDouble() : val as double;
        }
        return m;
      };
    }
    if (valTypeName == 'int') {
      return (v, frame, thisVal) {
        final m = <String, int>{};
        for (var i = 0; i < keyFns.length; i++) {
          m[keyFns[i](v, frame, thisVal) as String] =
              valFns[i](v, frame, thisVal) as int;
        }
        return m;
      };
    }
    if (valTypeName == 'String') {
      return (v, frame, thisVal) {
        final m = <String, String>{};
        for (var i = 0; i < keyFns.length; i++) {
          m[keyFns[i](v, frame, thisVal) as String] =
              valFns[i](v, frame, thisVal) as String;
        }
        return m;
      };
    }
    return (v, frame, thisVal) {
      final m = <String, Object?>{};
      for (var i = 0; i < keyFns.length; i++) {
        m[keyFns[i](v, frame, thisVal) as String] = valFns[i](
          v,
          frame,
          thisVal,
        );
      }
      return m;
    };
  }

  static _ExprFn? _compileListLiteral(
    SListLiteral node,
    _CompileCtx ctx, {
    required bool unwrapNative,
  }) {
    final typeArgs = node.typeArguments?.arguments;
    String? elemTypeName;
    if (typeArgs != null && typeArgs.isNotEmpty) {
      if (typeArgs.length != 1) return null;
      final t = typeArgs.first;
      if (t is! SNamedType ||
          t.isNullable ||
          t.importPrefix != null ||
          t.typeArguments != null) {
        return null;
      }
      elemTypeName = t.name?.name;
      if (elemTypeName != 'int' &&
          elemTypeName != 'double' &&
          elemTypeName != 'num' &&
          elemTypeName != 'bool' &&
          elemTypeName != 'String' &&
          elemTypeName != 'dynamic' &&
          elemTypeName != 'Object') {
        return null;
      }
    }

    final elems = <_ElemFn>[];
    for (final e in node.elements) {
      final ef = _compileElem(e, ctx, unwrapNative: unwrapNative);
      if (ef == null) return null;
      elems.add(ef);
    }

    switch (elemTypeName) {
      case 'int':
        return (v, frame, thisVal) {
          final raw = <Object?>[];
          for (var i = 0; i < elems.length; i++) {
            elems[i](v, frame, thisVal, raw);
          }
          return <int>[for (final x in raw) x as int];
        };
      case 'double':
        return (v, frame, thisVal) {
          final raw = <Object?>[];
          for (var i = 0; i < elems.length; i++) {
            elems[i](v, frame, thisVal, raw);
          }
          return <double>[for (final x in raw) (x as num).toDouble()];
        };
      case 'num':
        return (v, frame, thisVal) {
          final raw = <Object?>[];
          for (var i = 0; i < elems.length; i++) {
            elems[i](v, frame, thisVal, raw);
          }
          return <num>[for (final x in raw) x as num];
        };
      case 'bool':
        return (v, frame, thisVal) {
          final raw = <Object?>[];
          for (var i = 0; i < elems.length; i++) {
            elems[i](v, frame, thisVal, raw);
          }
          return <bool>[for (final x in raw) x as bool];
        };
      case 'String':
        return (v, frame, thisVal) {
          final raw = <Object?>[];
          for (var i = 0; i < elems.length; i++) {
            elems[i](v, frame, thisVal, raw);
          }
          return <String>[for (final x in raw) x as String];
        };
      default:
        return (v, frame, thisVal) {
          final list = <Object?>[];
          for (var i = 0; i < elems.length; i++) {
            elems[i](v, frame, thisVal, list);
          }
          return list;
        };
    }
  }

  static _ExprFn? _compilePrefix(SPrefixExpression node, _CompileCtx ctx) {
    final op = node.operator;
    final operandNode = node.operand;
    if (operandNode == null) return null;

    if (op == '-') {
      final operand = _compileExpr(operandNode, ctx, unwrapNative: false);
      if (operand == null) return null;
      return (v, frame, thisVal) {
        final val = operand(v, frame, thisVal);
        if (val is num) return -val;
        throw const _BailoutException();
      };
    }
    if (op == '!') {
      final operand = _compileExpr(operandNode, ctx, unwrapNative: false);
      if (operand == null) return null;
      return (v, frame, thisVal) {
        final val = operand(v, frame, thisVal);
        if (val is bool) return !val;
        throw const _BailoutException();
      };
    }
    if (op == '~') {
      final operand = _compileExpr(operandNode, ctx, unwrapNative: false);
      if (operand == null) return null;
      return (v, frame, thisVal) {
        final val = operand(v, frame, thisVal);
        if (val is int) return ~val;
        throw const _BailoutException();
      };
    }
    if ((op == '++' || op == '--') && operandNode is SSimpleIdentifier) {
      final delta = op == '++' ? 1 : -1;
      final name = operandNode.name;
      final local = ctx.lookupLocal(name);
      if (local != null) {
        final slot = local.slot;
        final isDouble = local.isDouble;
        return (_, frame, _) {
          final cur = frame[slot];
          if (cur is num) {
            final next = cur + delta;
            final stored = (isDouble && next is int) ? next.toDouble() : next;
            frame[slot] = stored;
            return stored;
          }
          throw const _BailoutException();
        };
      }
      return _compileOuterIncDec(name, ctx, delta: delta, isPrefix: true);
    }
    return null;
  }

  static _ExprFn? _compilePostfix(
    SPostfixExpression node,
    _CompileCtx ctx, {
    required bool unwrapNative,
  }) {
    final op = node.operator;
    final operandNode = node.operand;
    if (operandNode == null) return null;

    if (op == '!') {
      final operand = _compileExpr(
        operandNode,
        ctx,
        unwrapNative: unwrapNative,
      );
      if (operand == null) return null;
      return (v, frame, thisVal) {
        final val = operand(v, frame, thisVal);
        if (val == null) {
          throw D4rtTypeError('Null check operator used on a null value');
        }
        return val;
      };
    }

    if ((op == '++' || op == '--') && operandNode is SSimpleIdentifier) {
      final delta = op == '++' ? 1 : -1;
      final name = operandNode.name;
      final local = ctx.lookupLocal(name);
      if (local != null) {
        final slot = local.slot;
        final isDouble = local.isDouble;
        return (_, frame, _) {
          final cur = frame[slot];
          if (cur is num) {
            final next = cur + delta;
            frame[slot] = (isDouble && next is int) ? next.toDouble() : next;
            return cur;
          }
          throw const _BailoutException();
        };
      }
      return _compileOuterIncDec(name, ctx, delta: delta, isPrefix: false);
    }

    return null;
  }

  static _ExprFn _compileOuterIncDec(
    String name,
    _CompileCtx ctx, {
    required int delta,
    required bool isPrefix,
  }) {
    final captureSlot = ctx.captureMutableOuter(name);
    InterpretedClass? icKlass;
    int icSlot = -1;
    return (v, frame, thisVal) {
      final captured = frame[captureSlot];
      if (!identical(captured, _kImplicitThisSentinel)) {
        if (captured is num) {
          final next = captured + delta;
          frame[captureSlot] = next;
          return isPrefix ? next : captured;
        }
        throw const _BailoutException();
      }
      if (thisVal is InterpretedInstance) {
        final k = thisVal.klass;
        int slot;
        if (identical(k, icKlass)) {
          slot = icSlot;
        } else {
          final s = k.fastFieldSlotOf(name);
          if (s == null) throw const _BailoutException();
          icKlass = k;
          icSlot = s;
          slot = s;
        }
        final cur = thisVal.fastGetSlot(k, slot);
        if (cur is num) {
          final next = cur + delta;
          thisVal.fastSetSlot(k, slot, next);
          return isPrefix ? next : cur;
        }
      }
      throw const _BailoutException();
    };
  }

  static _ExprFn? _compileAs(
    SAsExpression node,
    _CompileCtx ctx, {
    required bool unwrapNative,
  }) {
    if (node.expression == null) return null;
    final typeNode = node.type;
    if (typeNode is! SNamedType || typeNode.importPrefix != null) return null;
    final name = typeNode.name?.name;
    if (name == null) return null;
    final isNullable = typeNode.isNullable;

    // Only fast-path core types whose runtime `is` check is exact (ignoring
    // erased type args on `List<dynamic>` / `Map<String, dynamic>`).
    if (typeNode.typeArguments != null) {
      if (name != 'Map' && name != 'List') return null;
    }

    final expr = _compileExpr(
      node.expression!,
      ctx,
      unwrapNative: unwrapNative,
    );
    if (expr == null) return null;

    switch (name) {
      case 'dynamic':
        return (v, frame, thisVal) {
          final val = expr(v, frame, thisVal);
          // `f as dynamic` erases the static generic function type: a later
          // non-generic binding must reject it rather than implicitly
          // instantiating the tear-off.
          if (val is Callable) {
            InterpretedFunction.markNoImplicitInstantiation(val);
          }
          return val;
        };
      case 'Object':
        return (v, frame, thisVal) {
          final val = expr(v, frame, thisVal);
          if (val != null || isNullable) return val;
          throw const _BailoutException();
        };
      case 'int':
        return (v, frame, thisVal) {
          final val = expr(v, frame, thisVal);
          if (val is int || (isNullable && val == null)) return val;
          throw const _BailoutException();
        };
      case 'double':
        return (v, frame, thisVal) {
          final val = expr(v, frame, thisVal);
          if (val is double || (isNullable && val == null)) return val;
          if (val is int) return val.toDouble();
          throw const _BailoutException();
        };
      case 'num':
        return (v, frame, thisVal) {
          final val = expr(v, frame, thisVal);
          if (val is num || (isNullable && val == null)) return val;
          throw const _BailoutException();
        };
      case 'bool':
        return (v, frame, thisVal) {
          final val = expr(v, frame, thisVal);
          if (val is bool || (isNullable && val == null)) return val;
          throw const _BailoutException();
        };
      case 'String':
        return (v, frame, thisVal) {
          final val = expr(v, frame, thisVal);
          if (val is String || (isNullable && val == null)) return val;
          throw const _BailoutException();
        };
      case 'Map':
        return (v, frame, thisVal) {
          final val = expr(v, frame, thisVal);
          if (val is Map || (isNullable && val == null)) return val;
          if (val is BridgedInstance && val.nativeObject is Map) return val;
          throw const _BailoutException();
        };
      case 'List':
        return (v, frame, thisVal) {
          final val = expr(v, frame, thisVal);
          if (val is List || (isNullable && val == null)) return val;
          if (val is BridgedInstance && val.nativeObject is List) return val;
          throw const _BailoutException();
        };
      default:
        return null;
    }
  }

  static _ExprFn? _compileIs(SIsExpression node, _CompileCtx ctx) {
    if (node.expression == null) return null;
    final typeNode = node.type;
    if (typeNode is! SNamedType ||
        typeNode.importPrefix != null ||
        typeNode.typeArguments != null) {
      return null;
    }
    final name = typeNode.name?.name;
    if (name == null) return null;
    final isNullable = typeNode.isNullable;
    final isNot = node.isNot;
    final expr = _compileExpr(node.expression!, ctx, unwrapNative: false);
    if (expr == null) return null;

    bool Function(Object?)? pred;
    switch (name) {
      case 'int':
        pred = (x) => x is int || (isNullable && x == null);
        break;
      case 'double':
        pred = (x) => x is double || (isNullable && x == null);
        break;
      case 'num':
        pred = (x) => x is num || (isNullable && x == null);
        break;
      case 'bool':
        pred = (x) => x is bool || (isNullable && x == null);
        break;
      case 'String':
        pred = (x) => x is String || (isNullable && x == null);
        break;
      case 'List':
        pred = (x) =>
            x is List ||
            (x is BridgedInstance && x.nativeObject is List) ||
            (isNullable && x == null);
        break;
      case 'Map':
        pred = (x) =>
            x is Map ||
            (x is BridgedInstance && x.nativeObject is Map) ||
            (isNullable && x == null);
        break;
      case 'Object':
        pred = (x) => x != null || isNullable;
        break;
      default:
        return null;
    }

    return (v, frame, thisVal) {
      final r = pred!(expr(v, frame, thisVal));
      return isNot ? !r : r;
    };
  }

  static _ExprFn? _compileOuterOrThisIdentifier(String name, _CompileCtx ctx) {
    final captureSlot = ctx.assignedInLoop.contains(name)
        ? ctx.captureMutableOuter(name)
        : ctx.captureOuter(name);
    InterpretedClass? icKlass;
    int icFieldSlot = -1;
    _ExprFn? icInlinedGetter;
    InterpretedFunction? icGetterFn;
    FunctionCode? icGetterCode;
    InterpretedInstance? icLateInst;
    LateVariable? icLateVar;

    return (v, frame, thisVal) {
      final captured = frame[captureSlot];
      if (!identical(captured, _kImplicitThisSentinel)) {
        return captured;
      }
      if (thisVal is InterpretedInstance) {
        if (identical(thisVal, icLateInst)) {
          return icLateVar!.value;
        }
        final k = thisVal.klass;
        if (identical(k, icKlass) &&
            (icGetterFn == null ||
                identical(icGetterFn!.currentCode, icGetterCode))) {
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
        final fslot = k.fastFieldSlotOf(name);
        if (fslot != null) {
          icKlass = k;
          icFieldSlot = fslot;
          icInlinedGetter = null;
          icGetterFn = null;
          return thisVal.fastGetSlot(k, fslot);
        }
        final lateVar = thisVal.rawLateField(name);
        if (lateVar != null) {
          icLateInst = thisVal;
          icLateVar = lateVar;
          return lateVar.value;
        }
        final getter = k.findInstanceGetter(name);
        if (getter != null) {
          icKlass = k;
          icFieldSlot = -1;
          icGetterFn = getter;
          icGetterCode = getter.currentCode;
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
    InterpretedFunction? icGetter;
    FunctionCode? icGetterCode;
    CompiledFunction? icGetterCompiled;
    InterpretedClass? icStaticClass;
    VariableCell? icStaticCell;
    Object? icStaticConstVal;
    bool icStaticIsConst = false;
    return (v, frame, thisVal) {
      final obj = targetExpr(v, frame, thisVal);
      if (obj is InterpretedInstance) {
        final k = obj.klass;
        if (identical(k, icKlass)) {
          if (icSlot >= 0) {
            final val = obj.fastGetSlot(k, icSlot);
            return (unwrapNative && val is BridgedInstance)
                ? val.nativeObject
                : val;
          }
          if (icGetterCompiled != null &&
              identical(icGetter!.currentCode, icGetterCode)) {
            final val = icGetterCompiled!.invoke0(v, obj, icGetter!.closure);
            return (unwrapNative && val is BridgedInstance)
                ? val.nativeObject
                : val;
          }
        }
        final slot = k.fastFieldSlotOf(propName);
        if (slot != null) {
          icKlass = k;
          icSlot = slot;
          icGetter = null;
          icGetterCode = null;
          icGetterCompiled = null;
          final val = obj.fastGetSlot(k, slot);
          return (unwrapNative && val is BridgedInstance)
              ? val.nativeObject
              : val;
        }
        final getter = k.findInstanceGetter(propName);
        if (getter != null) {
          final cg = tryGetCompiledFunction(getter);
          if (cg != null && cg.paramCount == 0) {
            icKlass = k;
            icSlot = -1;
            icGetter = getter;
            icGetterCode = getter.currentCode;
            icGetterCompiled = cg;
            final val = cg.invoke0(v, obj, getter.closure);
            return (unwrapNative && val is BridgedInstance)
                ? val.nativeObject
                : val;
          }
        }
        final val = obj.get(propName, visitor: v);
        return (unwrapNative && val is BridgedInstance)
            ? val.nativeObject
            : val;
      }
      if (propName == 'length') {
        if (obj is List) return obj.length;
        if (obj is String) return obj.length;
        if (obj is Map) return obj.length;
        if (obj is Iterable) return obj.length;
        if (obj is BridgedInstance) {
          final n = obj.nativeObject;
          if (n is List) return n.length;
          if (n is String) return n.length;
          if (n is Map) return n.length;
          if (n is Iterable) return n.length;
        }
      } else if (propName == 'isEmpty') {
        if (obj is List) return obj.isEmpty;
        if (obj is String) return obj.isEmpty;
        if (obj is Map) return obj.isEmpty;
        if (obj is Iterable) return obj.isEmpty;
      } else if (propName == 'isNotEmpty') {
        if (obj is List) return obj.isNotEmpty;
        if (obj is String) return obj.isNotEmpty;
        if (obj is Map) return obj.isNotEmpty;
        if (obj is Iterable) return obj.isNotEmpty;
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
        if (identical(obj, icStaticClass)) {
          if (icStaticIsConst) return icStaticConstVal;
          if (icStaticCell != null) return icStaticCell!.read();
        }
        final cell = obj.staticCells[propName];
        if (cell != null) {
          final val = cell.read();
          icStaticClass = obj;
          if (cell.isConst || obj.isStaticConstField(propName)) {
            icStaticIsConst = true;
            icStaticConstVal = val;
            icStaticCell = null;
          } else {
            icStaticIsConst = false;
            icStaticCell = cell;
          }
          return val;
        }
        if (obj.staticFields.containsKey(propName)) {
          final val = obj.getStaticField(propName);
          if (obj.isStaticConstField(propName)) {
            icStaticClass = obj;
            icStaticIsConst = true;
            icStaticConstVal = val;
            icStaticCell = null;
          }
          return val;
        }
        final sg = obj.findStaticGetter(propName);
        if (sg != null) return sg.call(v, const [], const {});
        final sm = obj.findStaticMethod(propName);
        if (sm != null) return sm;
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
      case '&':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is int && b is int) return a & b;
          throw const _BailoutException();
        };
      case '|':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is int && b is int) return a | b;
          throw const _BailoutException();
        };
      case '^':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is int && b is int) return a ^ b;
          throw const _BailoutException();
        };
      case '<<':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is int && b is int) return a << b;
          throw const _BailoutException();
        };
      case '>>':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is int && b is int) return a >> b;
          throw const _BailoutException();
        };
      case '>>>':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          final b = right(v, frame, thisVal);
          if (a is int && b is int) return a >>> b;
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
          if (a == null || b == null) return identical(a, b);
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
          if (a == null || b == null) return !identical(a, b);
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
      case '??':
        return (v, frame, thisVal) {
          final a = left(v, frame, thisVal);
          return a ?? right(v, frame, thisVal);
        };
      default:
        return null;
    }
  }

  static Object? _applyCompound(String op, Object? cur, Object? rhs) {
    if (cur is num && rhs is num) {
      switch (op) {
        case '+=':
          return cur + rhs;
        case '-=':
          return cur - rhs;
        case '*=':
          return cur * rhs;
        case '~/=':
          return cur ~/ rhs;
        case '%=':
          return cur % rhs;
      }
    }
    if (cur is int && rhs is int) {
      switch (op) {
        case '&=':
          return cur & rhs;
        case '|=':
          return cur | rhs;
        case '^=':
          return cur ^ rhs;
      }
    }
    throw const _BailoutException();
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
      final name = lhs.name;
      final local = ctx.lookupLocal(name);
      if (local != null) {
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
          if (!isDouble && rhsNode is SSimpleIdentifier) {
            final rLocal = ctx.lookupLocal(rhsNode.name);
            if (rLocal != null) {
              final rSlot = rLocal.slot;
              return (_, frame, _) {
                final cur = frame[slot];
                final add = frame[rSlot];
                if (cur is int && add is int) {
                  final res = cur + add;
                  frame[slot] = res;
                  return res;
                }
                if (cur is num && add is num) {
                  final res = cur + add;
                  frame[slot] = res;
                  return res;
                }
                throw const _BailoutException();
              };
            }
          }
          return (v, frame, thisVal) {
            final cur = frame[slot];
            final add = rhs(v, frame, thisVal);
            if (!isDouble && cur is int && add is int) {
              final res = cur + add;
              frame[slot] = res;
              return res;
            }
            if (cur is num && add is num) {
              final res = cur + add;
              final stored = (isDouble && res is int) ? res.toDouble() : res;
              frame[slot] = stored;
              return stored;
            }
            throw const _BailoutException();
          };
        }
        if (op == '-=') {
          return (v, frame, thisVal) {
            final cur = frame[slot];
            final sub = rhs(v, frame, thisVal);
            if (!isDouble && cur is int && sub is int) {
              final res = cur - sub;
              frame[slot] = res;
              return res;
            }
            if (cur is num && sub is num) {
              final res = cur - sub;
              final stored = (isDouble && res is int) ? res.toDouble() : res;
              frame[slot] = stored;
              return stored;
            }
            throw const _BailoutException();
          };
        }
        if (op == '*=' ||
            op == '~/=' ||
            op == '%=' ||
            op == '&=' ||
            op == '|=' ||
            op == '^=') {
          return (v, frame, thisVal) {
            final res = _applyCompound(op, frame[slot], rhs(v, frame, thisVal));
            final stored = (isDouble && res is int) ? res.toDouble() : res;
            frame[slot] = stored;
            return stored;
          };
        }
        return null;
      }

      // Outer lexical variable or implicit-`this` field assignment.
      final captureSlot = ctx.captureMutableOuter(name);
      InterpretedClass? icKlass;
      int icSlot = -1;
      STypeAnnotation? icDeclType;
      if (op == '=') {
        return (v, frame, thisVal) {
          var val = rhs(v, frame, thisVal);
          final captured = frame[captureSlot];
          if (!identical(captured, _kImplicitThisSentinel)) {
            frame[captureSlot] = val;
            return val;
          }
          if (thisVal is InterpretedInstance) {
            final k = thisVal.klass;
            if (identical(k, icKlass)) {
              if (icDeclType != null && v.checkedImplicitDowncasts) {
                val = v.checkAssignmentType(icDeclType, val, name: name);
              }
              thisVal.fastSetSlot(k, icSlot, val);
              return val;
            }
            final fslot = k.fastFieldSlotOf(name);
            if (fslot != null && !k.isFastFieldFinal(fslot)) {
              final declType = k.fieldDeclaredTypeOf(name);
              if (declType != null && v.checkedImplicitDowncasts) {
                val = v.checkAssignmentType(declType, val, name: name);
              }
              icKlass = k;
              icSlot = fslot;
              icDeclType = declType;
              thisVal.fastSetSlot(k, fslot, val);
              return val;
            }
            thisVal.set(name, val, v);
            return val;
          }
          throw const _BailoutException();
        };
      }
      if (op == '+=' ||
          op == '-=' ||
          op == '*=' ||
          op == '~/=' ||
          op == '%=' ||
          op == '&=' ||
          op == '|=' ||
          op == '^=') {
        return (v, frame, thisVal) {
          final rval = rhs(v, frame, thisVal);
          final captured = frame[captureSlot];
          if (!identical(captured, _kImplicitThisSentinel)) {
            final next = _applyCompound(op, captured, rval);
            frame[captureSlot] = next;
            return next;
          }
          if (thisVal is InterpretedInstance) {
            final k = thisVal.klass;
            int slot;
            if (identical(k, icKlass)) {
              slot = icSlot;
            } else {
              final fslot = k.fastFieldSlotOf(name);
              if (fslot == null) throw const _BailoutException();
              icKlass = k;
              icSlot = fslot;
              slot = fslot;
            }
            final next = _applyCompound(op, thisVal.fastGetSlot(k, slot), rval);
            thisVal.fastSetSlot(k, slot, next);
            return next;
          }
          throw const _BailoutException();
        };
      }
      return null;
    }

    if (lhs is SIndexExpression &&
        !lhs.isNullAware &&
        lhs.target != null &&
        lhs.index != null) {
      if (op == '=' &&
          lhs.target is SSimpleIdentifier &&
          lhs.index is SSimpleIdentifier) {
        final tLocal = ctx.lookupLocal((lhs.target as SSimpleIdentifier).name);
        final iLocal = ctx.lookupLocal((lhs.index as SSimpleIdentifier).name);
        if (tLocal != null && iLocal != null) {
          final tSlot = tLocal.slot;
          final iSlot = iLocal.slot;
          if (rhsNode is SBooleanLiteral) {
            final bVal = rhsNode.value;
            return (_, frame, _) {
              var target = frame[tSlot];
              if (target is BridgedInstance) target = target.nativeObject;
              final idx = frame[iSlot];
              if (target is List && idx is int) {
                target[idx] = bVal;
                return bVal;
              }
              if (target is Map) {
                final key = idx is BridgedEnumValue ? idx.nativeValue : idx;
                target[key] = bVal;
                return bVal;
              }
              throw const _BailoutException();
            };
          }
          if (rhsNode is SSimpleIdentifier) {
            final vLocal = ctx.lookupLocal(rhsNode.name);
            if (vLocal != null) {
              final vSlot = vLocal.slot;
              return (_, frame, _) {
                var target = frame[tSlot];
                if (target is BridgedInstance) target = target.nativeObject;
                final idx = frame[iSlot];
                final val = frame[vSlot];
                if (target is List && idx is int) {
                  target[idx] = val;
                  return val;
                }
                if (target is Map) {
                  final key = idx is BridgedEnumValue ? idx.nativeValue : idx;
                  target[key] = val;
                  return val;
                }
                throw const _BailoutException();
              };
            }
          }
          return (v, frame, thisVal) {
            var target = frame[tSlot];
            if (target is BridgedInstance) target = target.nativeObject;
            final idx = frame[iSlot];
            final val = rhs(v, frame, thisVal);
            if (target is List && idx is int) {
              target[idx] = val;
              return val;
            }
            if (target is Map) {
              final key = idx is BridgedEnumValue ? idx.nativeValue : idx;
              target[key] = val;
              return val;
            }
            throw const _BailoutException();
          };
        }
      }
      final targetExpr = _compileExpr(lhs.target!, ctx, unwrapNative: false);
      final indexExpr = _compileExpr(lhs.index!, ctx, unwrapNative: false);
      if (targetExpr == null || indexExpr == null) return null;
      if (op == '=') {
        return (v, frame, thisVal) {
          var target = targetExpr(v, frame, thisVal);
          if (target is BridgedInstance) target = target.nativeObject;
          final idx = indexExpr(v, frame, thisVal);
          final val = rhs(v, frame, thisVal);
          if (target is List && idx is int) {
            target[idx] = val;
            return val;
          }
          if (target is Map) {
            final key = idx is BridgedEnumValue ? idx.nativeValue : idx;
            target[key] = val;
            return val;
          }
          throw const _BailoutException();
        };
      }
      if (op == '+=' ||
          op == '-=' ||
          op == '*=' ||
          op == '~/=' ||
          op == '%=' ||
          op == '&=' ||
          op == '|=' ||
          op == '^=') {
        return (v, frame, thisVal) {
          var target = targetExpr(v, frame, thisVal);
          if (target is BridgedInstance) target = target.nativeObject;
          final idx = indexExpr(v, frame, thisVal);
          final rval = rhs(v, frame, thisVal);
          if (target is List && idx is int) {
            final next = _applyCompound(op, target[idx], rval);
            target[idx] = next;
            return next;
          }
          if (target is Map) {
            final key = idx is BridgedEnumValue ? idx.nativeValue : idx;
            final next = _applyCompound(op, target[key], rval);
            target[key] = next;
            return next;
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
      STypeAnnotation? icDeclType;
      return (v, frame, thisVal) {
        final obj = targetExpr(v, frame, thisVal);
        var val = rhs(v, frame, thisVal);
        if (obj is InterpretedInstance) {
          final k = obj.klass;
          if (identical(k, icKlass)) {
            if (icDeclType != null && v.checkedImplicitDowncasts) {
              val = v.checkAssignmentType(icDeclType, val, name: propName);
            }
            obj.fastSetSlot(k, icSlot, val);
            return val;
          }
          final slot = k.fastFieldSlotOf(propName);
          if (slot != null && !k.isFastFieldFinal(slot)) {
            final declType = k.fieldDeclaredTypeOf(propName);
            if (declType != null && v.checkedImplicitDowncasts) {
              val = v.checkAssignmentType(declType, val, name: propName);
            }
            icKlass = k;
            icSlot = slot;
            icDeclType = declType;
            obj.fastSetSlot(k, slot, val);
            return val;
          }
          throw const _BailoutException();
        }
        throw const _BailoutException();
      };
    }

    if (lhs is SPropertyAccess && lhs.operator != '?.' && op == '=') {
      final targetNode = lhs.target;
      final propName = lhs.propertyName?.name;
      if (targetNode == null || propName == null) return null;
      final targetExpr = _compileExpr(targetNode, ctx, unwrapNative: false);
      if (targetExpr == null) return null;

      InterpretedClass? icKlass;
      int icSlot = -1;
      STypeAnnotation? icDeclType;
      return (v, frame, thisVal) {
        final obj = targetExpr(v, frame, thisVal);
        var val = rhs(v, frame, thisVal);
        if (obj is InterpretedInstance) {
          final k = obj.klass;
          if (identical(k, icKlass)) {
            if (icDeclType != null && v.checkedImplicitDowncasts) {
              val = v.checkAssignmentType(icDeclType, val, name: propName);
            }
            obj.fastSetSlot(k, icSlot, val);
            return val;
          }
          final slot = k.fastFieldSlotOf(propName);
          if (slot != null && !k.isFastFieldFinal(slot)) {
            final declType = k.fieldDeclaredTypeOf(propName);
            if (declType != null && v.checkedImplicitDowncasts) {
              val = v.checkAssignmentType(declType, val, name: propName);
            }
            icKlass = k;
            icSlot = slot;
            icDeclType = declType;
            obj.fastSetSlot(k, slot, val);
            return val;
          }
          throw const _BailoutException();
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

    // 1. Targetless call: bridged class default constructor OR callable
    //    local/outer/method (e.g. `fn(list[i])`, `_returnSync(i)`, `fun(i)`).
    if (node.target == null) {
      final local = ctx.lookupLocal(methodName);
      if (local != null) {
        return _compileCallableSlotCall(
          calleeSlot: local.slot,
          argNodes: argNodes,
          ctx: ctx,
          unwrapNative: unwrapNative,
        );
      }
      if (ctx.assignedInLoop.contains(methodName)) return null;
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

    // 2. Zero-arg core `num` methods (`toDouble`, `toInt`, `abs`, `round`, `floor`, `ceil`).
    if (argNodes.isEmpty) {
      switch (methodName) {
        case 'toDouble':
          return (v, frame, thisVal) {
            final t = targetExpr(v, frame, thisVal);
            if (t is num) return t.toDouble();
            throw const _BailoutException();
          };
        case 'toInt':
          return (v, frame, thisVal) {
            final t = targetExpr(v, frame, thisVal);
            if (t is num) return t.toInt();
            throw const _BailoutException();
          };
        case 'abs':
          return (v, frame, thisVal) {
            final t = targetExpr(v, frame, thisVal);
            if (t is num) return t.abs();
            throw const _BailoutException();
          };
        case 'round':
          return (v, frame, thisVal) {
            final t = targetExpr(v, frame, thisVal);
            if (t is num) return t.round();
            throw const _BailoutException();
          };
        case 'floor':
          return (v, frame, thisVal) {
            final t = targetExpr(v, frame, thisVal);
            if (t is num) return t.floor();
            throw const _BailoutException();
          };
        case 'ceil':
          return (v, frame, thisVal) {
            final t = targetExpr(v, frame, thisVal);
            if (t is num) return t.ceil();
            throw const _BailoutException();
          };
      }
    }

    // 3. Single-arg fast native `List.add` / `List.addAll` / `String.codeUnitAt`.
    if (argNodes.length == 1 && argNodes[0] is! SNamedArgument) {
      if (methodName == 'add') {
        final a0 = _compileExpr(argNodes[0], ctx, unwrapNative: false);
        if (a0 == null) return null;
        return (v, frame, thisVal) {
          var t = targetExpr(v, frame, thisVal);
          if (t is BridgedInstance) t = t.nativeObject;
          final val = a0(v, frame, thisVal);
          if (t is List) {
            t.add(val);
            return null;
          }
          throw const _BailoutException();
        };
      }
      if (methodName == 'addAll') {
        final a0 = _compileExpr(argNodes[0], ctx, unwrapNative: false);
        if (a0 == null) return null;
        return (v, frame, thisVal) {
          var t = targetExpr(v, frame, thisVal);
          if (t is BridgedInstance) t = t.nativeObject;
          var val = a0(v, frame, thisVal);
          if (val is BridgedInstance) val = val.nativeObject;
          if (t is List && val is Iterable) {
            t.addAll(val);
            return null;
          }
          throw const _BailoutException();
        };
      }
      if (methodName == 'forEach') {
        final a0 = _compileExpr(argNodes[0], ctx, unwrapNative: false);
        if (a0 == null) return null;
        return (v, frame, thisVal) {
          var t = targetExpr(v, frame, thisVal);
          if (t is BridgedInstance) t = t.nativeObject;
          if (t is! Iterable) throw const _BailoutException();
          final cb = a0(v, frame, thisVal);
          final fast = tryBuildCallback1(v, cb);
          if (fast != null) {
            if (t is List) {
              final len = t.length;
              for (var i = 0; i < len; i++) {
                fast(t[i]);
              }
            } else {
              for (final el in t) {
                fast(el);
              }
            }
            return null;
          }
          if (cb is Callable) {
            for (final el in t) {
              D4.enterInterpreted(v, cb, <Object?>[el], const {});
            }
            return null;
          }
          throw const _BailoutException();
        };
      }
      if (methodName == 'codeUnitAt') {
        final a0 = _compileExpr(argNodes[0], ctx, unwrapNative: false);
        if (a0 == null) return null;
        return (v, frame, thisVal) {
          final t = targetExpr(v, frame, thisVal);
          final i = a0(v, frame, thisVal);
          if (t is String && i is int) return t.codeUnitAt(i);
          throw const _BailoutException();
        };
      }
    }

    // 4. Core `num.clamp(lo, hi)`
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

    // 5. `math.max(a, b)` / `math.min(a, b)` on prefixed Environment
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

    // 6. Named constructor / static method on a class identifier OR general
    //    instance method call on an `InterpretedInstance` (`target.method(...)`).
    if (targetNode is SSimpleIdentifier &&
        _looksLikeTypeName(targetNode.name) &&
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

    // 7. General instance method call (`target.method(args)`) with 2-entry
    //    polymorphic inline cache on `InterpretedInstance`.
    return _compileInstanceMethodCall(
      targetExpr: targetExpr,
      methodName: methodName,
      argNodes: argNodes,
      ctx: ctx,
      unwrapNative: unwrapNative,
    );
  }

  static _ExprFn? _compileCallableSlotCall({
    required int calleeSlot,
    required List<SAstNode> argNodes,
    required _CompileCtx ctx,
    required bool unwrapNative,
  }) {
    final posFns = <_ExprFn>[];
    final namedNames = <String>[];
    final namedFns = <_ExprFn>[];
    for (final arg in argNodes) {
      if (arg is SNamedArgument) {
        final e = _compileExpr(
          arg.argumentExpression,
          ctx,
          unwrapNative: false,
        );
        if (e == null) return null;
        namedNames.add(arg.name.name);
        namedFns.add(e);
      } else {
        final e = _compileExpr(arg, ctx, unwrapNative: false);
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

    FunctionCode? icCode;
    CompiledFunction? icCompiled;

    return (v, frame, thisVal) {
      final fnObj = frame[calleeSlot];
      if (namedCount == 0 && fnObj is InterpretedFunction) {
        final code = fnObj.currentCode;
        CompiledFunction? compiled;
        if (identical(code, icCode)) {
          compiled = icCompiled;
        } else {
          compiled = tryGetCompiledFunction(fnObj);
          icCode = code;
          icCompiled = compiled;
        }
        if (compiled != null && compiled.paramCount == posCount) {
          Object? result;
          if (posCount == 0) {
            result = compiled.invoke0(v, fnObj.boundThis, fnObj.closure);
          } else if (posCount == 1) {
            result = compiled.invoke1(
              v,
              fnObj.boundThis,
              fnObj.closure,
              posFns[0](v, frame, thisVal),
            );
          } else if (posCount == 2) {
            result = compiled.invoke2(
              v,
              fnObj.boundThis,
              fnObj.closure,
              posFns[0](v, frame, thisVal),
              posFns[1](v, frame, thisVal),
            );
          } else if (posCount == 3) {
            result = compiled.invoke3(
              v,
              fnObj.boundThis,
              fnObj.closure,
              posFns[0](v, frame, thisVal),
              posFns[1](v, frame, thisVal),
              posFns[2](v, frame, thisVal),
            );
          } else {
            final pos = bufInUse
                ? List<Object?>.filled(posCount, null)
                : posBuf;
            final prevInUse = bufInUse;
            bufInUse = true;
            try {
              for (var i = 0; i < posCount; i++) {
                pos[i] = posFns[i](v, frame, thisVal);
              }
              result = compiled.invokeList(
                v,
                fnObj.boundThis,
                fnObj.closure,
                pos,
              );
            } finally {
              bufInUse = prevInUse;
            }
          }
          if (unwrapNative) {
            if (result is BridgedInstance) return result.nativeObject;
            if (result is BridgedEnumValue) return result.nativeValue;
          }
          return result;
        }
      }
      if (fnObj is! Callable) throw const _BailoutException();
      final pos = posCount == 0
          ? posBuf
          : (bufInUse ? List<Object?>.filled(posCount, null) : posBuf);
      final named = namedCount == 0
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

  static _ExprFn? _compileInstanceMethodCall({
    required _ExprFn targetExpr,
    required String methodName,
    required List<SAstNode> argNodes,
    required _CompileCtx ctx,
    required bool unwrapNative,
  }) {
    final posFns = <_ExprFn>[];
    final namedNames = <String>[];
    final namedFns = <_ExprFn>[];
    for (final arg in argNodes) {
      if (arg is SNamedArgument) {
        final e = _compileExpr(
          arg.argumentExpression,
          ctx,
          unwrapNative: false,
        );
        if (e == null) return null;
        namedNames.add(arg.name.name);
        namedFns.add(e);
      } else {
        final e = _compileExpr(arg, ctx, unwrapNative: false);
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

    InterpretedClass? icK0, icK1, icK2, icK3;
    InterpretedFunction? icM0, icM1, icM2, icM3;
    FunctionCode? icCode0, icCode1, icCode2, icCode3;
    CompiledFunction? icC0, icC1, icC2, icC3;
    var icNextSlot = 0;

    return (v, frame, thisVal) {
      final target = targetExpr(v, frame, thisVal);
      if (target is InterpretedInstance) {
        final k = target.klass;
        InterpretedFunction? method;
        CompiledFunction? compiled;
        if (identical(k, icK0) && identical(icM0!.currentCode, icCode0)) {
          method = icM0;
          compiled = icC0;
        } else if (identical(k, icK1) &&
            identical(icM1!.currentCode, icCode1)) {
          method = icM1;
          compiled = icC1;
        } else if (identical(k, icK2) &&
            identical(icM2!.currentCode, icCode2)) {
          method = icM2;
          compiled = icC2;
        } else if (identical(k, icK3) &&
            identical(icM3!.currentCode, icCode3)) {
          method = icM3;
          compiled = icC3;
        } else {
          method = k.findInstanceMethod(methodName);
          if (method == null) throw const _BailoutException();
          final code = method.currentCode;
          compiled = namedCount == 0 ? tryGetCompiledFunction(method) : null;
          if (compiled != null && compiled.paramCount != posCount) {
            compiled = null;
          }
          switch (icNextSlot & 3) {
            case 0:
              icK0 = k;
              icM0 = method;
              icCode0 = code;
              icC0 = compiled;
              break;
            case 1:
              icK1 = k;
              icM1 = method;
              icCode1 = code;
              icC1 = compiled;
              break;
            case 2:
              icK2 = k;
              icM2 = method;
              icCode2 = code;
              icC2 = compiled;
              break;
            default:
              icK3 = k;
              icM3 = method;
              icCode3 = code;
              icC3 = compiled;
              break;
          }
          icNextSlot++;
        }

        if (compiled != null) {
          Object? result;
          if (posCount == 0) {
            result = compiled.invoke0(v, target, method!.closure);
          } else if (posCount == 1) {
            result = compiled.invoke1(
              v,
              target,
              method!.closure,
              posFns[0](v, frame, thisVal),
            );
          } else if (posCount == 2) {
            result = compiled.invoke2(
              v,
              target,
              method!.closure,
              posFns[0](v, frame, thisVal),
              posFns[1](v, frame, thisVal),
            );
          } else if (posCount == 3) {
            result = compiled.invoke3(
              v,
              target,
              method!.closure,
              posFns[0](v, frame, thisVal),
              posFns[1](v, frame, thisVal),
              posFns[2](v, frame, thisVal),
            );
          } else {
            final pos = bufInUse
                ? List<Object?>.filled(posCount, null)
                : posBuf;
            final prevInUse = bufInUse;
            bufInUse = true;
            try {
              for (var i = 0; i < posCount; i++) {
                pos[i] = posFns[i](v, frame, thisVal);
              }
              result = compiled.invokeList(v, target, method!.closure, pos);
            } finally {
              bufInUse = prevInUse;
            }
          }
          if (unwrapNative) {
            if (result is BridgedInstance) return result.nativeObject;
            if (result is BridgedEnumValue) return result.nativeValue;
          }
          return result;
        }

        final pos = posCount == 0
            ? posBuf
            : (bufInUse ? List<Object?>.filled(posCount, null) : posBuf);
        final named = namedCount == 0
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
          final result = target.bindMethodCached(method!).call(v, pos, named);
          if (result is AsyncSuspensionRequest) throw const _BailoutException();
          if (unwrapNative) {
            if (result is BridgedInstance) return result.nativeObject;
            if (result is BridgedEnumValue) return result.nativeValue;
          }
          return result;
        } finally {
          bufInUse = prevInUse;
        }
      }
      throw const _BailoutException();
    };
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

    InterpretedClass? icInterpClass;
    InterpretedFunction? icInterpFactoryOrStatic;
    FunctionCode? icInterpCode;
    CompiledFunction? icInterpCompiled;
    CompiledSimpleCtor? icInterpSimpleCtor;
    bool icInterpIsFactory = false;

    InterpretedClass? icThisKlass;
    int icThisFieldSlot = -1;
    InterpretedFunction? icThisMethod;
    FunctionCode? icThisMethodCode;
    CompiledFunction? icThisMethodCompiled;

    FunctionCode? icDirectCode;
    CompiledFunction? icDirectCompiled;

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
          if (D4.findGenericConstructor(callee.name, ctorName) != null) {
            throw const _BailoutException();
          }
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

      // InterpretedClass constructor / factory / static method (`_OrderItem.fromJson(...)`, `_TreeNode.create(...)`).
      if (callee is InterpretedClass) {
        InterpretedFunction? fn;
        CompiledFunction? compiled;
        CompiledSimpleCtor? simpleCtor;
        bool isFactory;
        if (identical(callee, icInterpClass) &&
            identical(icInterpFactoryOrStatic!.currentCode, icInterpCode)) {
          fn = icInterpFactoryOrStatic;
          compiled = icInterpCompiled;
          simpleCtor = icInterpSimpleCtor;
          isFactory = icInterpIsFactory;
        } else {
          final ctor = callee.findConstructor(ctorName);
          if (ctor != null) {
            fn = ctor;
            isFactory = ctor.isFactory;
            if (isFactory) {
              compiled = namedCount == 0 ? tryGetCompiledFunction(ctor) : null;
              if (compiled != null && compiled.paramCount != posCount) {
                compiled = null;
              }
              simpleCtor = null;
            } else {
              compiled = null;
              simpleCtor = tryGetCompiledSimpleCtor(callee, ctor);
            }
          } else if (ctorName.isNotEmpty) {
            final st = callee.findStaticMethod(ctorName);
            if (st == null) throw const _BailoutException();
            fn = st;
            isFactory = true;
            compiled = namedCount == 0 ? tryGetCompiledFunction(st) : null;
            if (compiled != null && compiled.paramCount != posCount) {
              compiled = null;
            }
            simpleCtor = null;
          } else {
            throw const _BailoutException();
          }
          icInterpClass = callee;
          icInterpFactoryOrStatic = fn;
          icInterpCode = fn.currentCode;
          icInterpCompiled = compiled;
          icInterpSimpleCtor = simpleCtor;
          icInterpIsFactory = isFactory;
        }

        if (isFactory && compiled != null) {
          if (posCount == 0) return compiled.invoke0(v, null, fn!.closure);
          if (posCount == 1) {
            return compiled.invoke1(
              v,
              null,
              fn!.closure,
              posFns[0](v, frame, thisVal),
            );
          }
          if (posCount == 2) {
            return compiled.invoke2(
              v,
              null,
              fn!.closure,
              posFns[0](v, frame, thisVal),
              posFns[1](v, frame, thisVal),
            );
          }
          if (posCount == 3) {
            return compiled.invoke3(
              v,
              null,
              fn!.closure,
              posFns[0](v, frame, thisVal),
              posFns[1](v, frame, thisVal),
              posFns[2](v, frame, thisVal),
            );
          }
        }

        if (simpleCtor != null &&
            namedCount == 0 &&
            posCount == simpleCtor.posCount &&
            simpleCtor.requiredNamedNames.isEmpty) {
          if (posCount == 2 &&
              !simpleCtor.posIsDouble[0] &&
              !simpleCtor.posIsDouble[1]) {
            final slots = List<Object?>.filled(simpleCtor.fieldCount, null);
            final a0 = posFns[0](v, frame, thisVal);
            final a1 = posFns[1](v, frame, thisVal);
            slots[simpleCtor.posFieldSlots[0]] = a0 is BridgedInstance
                ? a0.nativeObject
                : (a0 is BridgedEnumValue ? a0.nativeValue : a0);
            slots[simpleCtor.posFieldSlots[1]] = a1 is BridgedInstance
                ? a1.nativeObject
                : (a1 is BridgedEnumValue ? a1.nativeValue : a1);
            return InterpretedInstance.fastSlotted(callee, slots);
          }
          if (posCount == 3 &&
              !simpleCtor.posIsDouble[0] &&
              !simpleCtor.posIsDouble[1] &&
              !simpleCtor.posIsDouble[2]) {
            final slots = List<Object?>.filled(simpleCtor.fieldCount, null);
            final a0 = posFns[0](v, frame, thisVal);
            final a1 = posFns[1](v, frame, thisVal);
            final a2 = posFns[2](v, frame, thisVal);
            slots[simpleCtor.posFieldSlots[0]] = a0 is BridgedInstance
                ? a0.nativeObject
                : (a0 is BridgedEnumValue ? a0.nativeValue : a0);
            slots[simpleCtor.posFieldSlots[1]] = a1 is BridgedInstance
                ? a1.nativeObject
                : (a1 is BridgedEnumValue ? a1.nativeValue : a1);
            slots[simpleCtor.posFieldSlots[2]] = a2 is BridgedInstance
                ? a2.nativeObject
                : (a2 is BridgedEnumValue ? a2.nativeValue : a2);
            return InterpretedInstance.fastSlotted(callee, slots);
          }
        }

        final pos = posCount == 0
            ? posBuf
            : (bufInUse ? List<Object?>.filled(posCount, null) : posBuf);
        final named = namedCount == 0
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
          if (simpleCtor != null) {
            final inst = simpleCtor.tryConstruct(callee, pos, named);
            if (inst != null) return inst;
          }
          if (isFactory) {
            final result = fn!.call(v, pos, named);
            if (result is AsyncSuspensionRequest) {
              throw const _BailoutException();
            }
            return result;
          } else {
            final instance = callee.createAndInitializeInstance(v, null);
            fn!.bind(instance).call(v, pos, named);
            return v.inConstContext
                ? v.canonicalizeConstInstance(instance)
                : instance;
          }
        } finally {
          bufInUse = prevInUse;
        }
      }

      if (!allowCallable) throw const _BailoutException();

      Object? fnObj;
      if (identical(callee, _kImplicitThisSentinel)) {
        if (thisVal is! InterpretedInstance) throw const _BailoutException();
        final k = thisVal.klass;
        if (identical(k, icThisKlass) &&
            (icThisMethod == null ||
                identical(icThisMethod!.currentCode, icThisMethodCode))) {
          if (icThisMethodCompiled != null) {
            Object? result;
            if (posCount == 0) {
              result = icThisMethodCompiled!.invoke0(
                v,
                thisVal,
                icThisMethod!.closure,
              );
            } else if (posCount == 1) {
              result = icThisMethodCompiled!.invoke1(
                v,
                thisVal,
                icThisMethod!.closure,
                posFns[0](v, frame, thisVal),
              );
            } else if (posCount == 2) {
              result = icThisMethodCompiled!.invoke2(
                v,
                thisVal,
                icThisMethod!.closure,
                posFns[0](v, frame, thisVal),
                posFns[1](v, frame, thisVal),
              );
            } else if (posCount == 3) {
              result = icThisMethodCompiled!.invoke3(
                v,
                thisVal,
                icThisMethod!.closure,
                posFns[0](v, frame, thisVal),
                posFns[1](v, frame, thisVal),
                posFns[2](v, frame, thisVal),
              );
            } else {
              final pos = bufInUse
                  ? List<Object?>.filled(posCount, null)
                  : posBuf;
              final prevInUse = bufInUse;
              bufInUse = true;
              try {
                for (var i = 0; i < posCount; i++) {
                  pos[i] = posFns[i](v, frame, thisVal);
                }
                result = icThisMethodCompiled!.invokeList(
                  v,
                  thisVal,
                  icThisMethod!.closure,
                  pos,
                );
              } finally {
                bufInUse = prevInUse;
              }
            }
            if (unwrapNative) {
              if (result is BridgedInstance) return result.nativeObject;
              if (result is BridgedEnumValue) return result.nativeValue;
            }
            return result;
          }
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
            icThisMethodCode = null;
            icThisMethodCompiled = null;
            fnObj = thisVal.fastGetSlot(k, slot);
          } else {
            final method = k.findInstanceMethod(calleeName);
            if (method != null) {
              icThisKlass = k;
              icThisFieldSlot = -1;
              icThisMethod = method;
              icThisMethodCode = method.currentCode;
              final cm = namedCount == 0
                  ? tryGetCompiledFunction(method)
                  : null;
              icThisMethodCompiled = (cm != null && cm.paramCount == posCount)
                  ? cm
                  : null;
              if (icThisMethodCompiled != null) {
                Object? result;
                if (posCount == 0) {
                  result = icThisMethodCompiled!.invoke0(
                    v,
                    thisVal,
                    method.closure,
                  );
                } else if (posCount == 1) {
                  result = icThisMethodCompiled!.invoke1(
                    v,
                    thisVal,
                    method.closure,
                    posFns[0](v, frame, thisVal),
                  );
                } else if (posCount == 2) {
                  result = icThisMethodCompiled!.invoke2(
                    v,
                    thisVal,
                    method.closure,
                    posFns[0](v, frame, thisVal),
                    posFns[1](v, frame, thisVal),
                  );
                } else if (posCount == 3) {
                  result = icThisMethodCompiled!.invoke3(
                    v,
                    thisVal,
                    method.closure,
                    posFns[0](v, frame, thisVal),
                    posFns[1](v, frame, thisVal),
                    posFns[2](v, frame, thisVal),
                  );
                } else {
                  final pos = bufInUse
                      ? List<Object?>.filled(posCount, null)
                      : posBuf;
                  final prevInUse = bufInUse;
                  bufInUse = true;
                  try {
                    for (var i = 0; i < posCount; i++) {
                      pos[i] = posFns[i](v, frame, thisVal);
                    }
                    result = icThisMethodCompiled!.invokeList(
                      v,
                      thisVal,
                      method.closure,
                      pos,
                    );
                  } finally {
                    bufInUse = prevInUse;
                  }
                }
                if (unwrapNative) {
                  if (result is BridgedInstance) return result.nativeObject;
                  if (result is BridgedEnumValue) return result.nativeValue;
                }
                return result;
              }
              fnObj = thisVal.bindMethodCached(method);
            } else {
              fnObj = thisVal.get(calleeName, visitor: v);
            }
          }
        }
      } else {
        fnObj = callee;
      }

      if (namedCount == 0 && fnObj is InterpretedFunction) {
        final code = fnObj.currentCode;
        CompiledFunction? compiled;
        if (identical(code, icDirectCode)) {
          compiled = icDirectCompiled;
        } else {
          compiled = tryGetCompiledFunction(fnObj);
          icDirectCode = code;
          icDirectCompiled = compiled;
        }
        if (compiled != null && compiled.paramCount == posCount) {
          Object? result;
          if (posCount == 0) {
            result = compiled.invoke0(v, fnObj.boundThis, fnObj.closure);
          } else if (posCount == 1) {
            result = compiled.invoke1(
              v,
              fnObj.boundThis,
              fnObj.closure,
              posFns[0](v, frame, thisVal),
            );
          } else if (posCount == 2) {
            result = compiled.invoke2(
              v,
              fnObj.boundThis,
              fnObj.closure,
              posFns[0](v, frame, thisVal),
              posFns[1](v, frame, thisVal),
            );
          } else if (posCount == 3) {
            result = compiled.invoke3(
              v,
              fnObj.boundThis,
              fnObj.closure,
              posFns[0](v, frame, thisVal),
              posFns[1](v, frame, thisVal),
              posFns[2](v, frame, thisVal),
            );
          } else {
            final pos = bufInUse
                ? List<Object?>.filled(posCount, null)
                : posBuf;
            final prevInUse = bufInUse;
            bufInUse = true;
            try {
              for (var i = 0; i < posCount; i++) {
                pos[i] = posFns[i](v, frame, thisVal);
              }
              result = compiled.invokeList(
                v,
                fnObj.boundThis,
                fnObj.closure,
                pos,
              );
            } finally {
              bufInUse = prevInUse;
            }
          }
          if (unwrapNative) {
            if (result is BridgedInstance) return result.nativeObject;
            if (result is BridgedEnumValue) return result.nativeValue;
          }
          return result;
        }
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
    List<MapEntry<String, int>> mutableOuterEntries,
    List<bool> isLexicalMutable,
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
    for (var i = 0; i < mutableOuterEntries.length; i++) {
      final slot = mutableOuterEntries[i].value;
      isLexicalMutable[i] = !identical(frame[slot], _kImplicitThisSentinel);
    }
    return true;
  }

  static void _writeBackMutableOuters(
    InterpreterVisitor v,
    List<Object?> frame,
    List<MapEntry<String, int>> mutableOuterEntries,
    List<bool> isLexicalMutable,
  ) {
    final env = v.environment;
    for (var i = 0; i < mutableOuterEntries.length; i++) {
      if (isLexicalMutable[i]) {
        final e = mutableOuterEntries[i];
        env.assign(e.key, frame[e.value]);
      }
    }
  }

  static Iterable<Object?>? _asIterable(Object? val) {
    if (val is Iterable) return val;
    if (val is BridgedInstance && val.nativeObject is Iterable) {
      return val.nativeObject as Iterable;
    }
    return null;
  }

  /// Conservative safety scan: rejects subtrees with closures, await, try,
  /// switch, yield, throw, cascades, or labeled break/continue, and records
  /// all assigned simple-identifier names.
  static bool _scanSafety(
    SAstNode node,
    Set<String> assigned, {
    required bool allowLoopControlFlow,
  }) {
    if (node is SFunctionExpression ||
        node is SFunctionDeclarationStatement ||
        node is SAwaitExpression ||
        node is STryStatement ||
        node is SSwitchStatement ||
        node is SSwitchExpression ||
        node is SYieldStatement ||
        node is SCascadeExpression ||
        node is SLabeledStatement) {
      return false;
    }
    if (node is SThrowExpression) {
      return node.expression != null &&
          _scanSafety(
            node.expression!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          );
    }
    if (node is SBreakStatement) {
      return allowLoopControlFlow && node.label == null;
    }
    if (node is SContinueStatement) {
      return allowLoopControlFlow && node.label == null;
    }
    if (node is SReturnStatement) {
      if (!allowLoopControlFlow) return false;
      return node.expression == null ||
          _scanSafety(
            node.expression!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          );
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
    if (node is SPostfixExpression &&
        (node.operator == '++' || node.operator == '--') &&
        node.operand is SSimpleIdentifier) {
      assigned.add((node.operand as SSimpleIdentifier).name);
    }

    if (node is SBlock) {
      for (final s in node.statements) {
        if (!_scanSafety(
          s,
          assigned,
          allowLoopControlFlow: allowLoopControlFlow,
        )) {
          return false;
        }
      }
    } else if (node is SVariableDeclarationStatement) {
      for (final v
          in node.variables?.variables ?? const <SVariableDeclaration>[]) {
        if (v.initializer != null &&
            !_scanSafety(
              v.initializer!,
              assigned,
              allowLoopControlFlow: allowLoopControlFlow,
            )) {
          return false;
        }
      }
    } else if (node is SExpressionStatement) {
      if (node.expression != null &&
          !_scanSafety(
            node.expression!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SIfStatement) {
      if (node.condition != null &&
          !_scanSafety(
            node.condition!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
      if (node.thenStatement != null &&
          !_scanSafety(
            node.thenStatement!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
      if (node.elseStatement != null &&
          !_scanSafety(
            node.elseStatement!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SForStatement) {
      final p = node.forLoopParts;
      if (p is SForEachPartsWithDeclaration && p.iterable != null) {
        if (!_scanSafety(
          p.iterable!,
          assigned,
          allowLoopControlFlow: allowLoopControlFlow,
        )) {
          return false;
        }
      } else if (p is SForPartsWithDeclarations) {
        for (final v
            in p.variables?.variables ?? const <SVariableDeclaration>[]) {
          if (v.initializer != null &&
              !_scanSafety(
                v.initializer!,
                assigned,
                allowLoopControlFlow: allowLoopControlFlow,
              )) {
            return false;
          }
        }
        if (p.condition != null &&
            !_scanSafety(
              p.condition!,
              assigned,
              allowLoopControlFlow: allowLoopControlFlow,
            )) {
          return false;
        }
        for (final u in p.updaters) {
          if (!_scanSafety(
            u,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
            return false;
          }
        }
      } else if (p is SForPartsWithExpression) {
        if (p.initialization != null &&
            !_scanSafety(
              p.initialization!,
              assigned,
              allowLoopControlFlow: allowLoopControlFlow,
            )) {
          return false;
        }
        if (p.condition != null &&
            !_scanSafety(
              p.condition!,
              assigned,
              allowLoopControlFlow: allowLoopControlFlow,
            )) {
          return false;
        }
        for (final u in p.updaters) {
          if (!_scanSafety(
            u,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
            return false;
          }
        }
      }
      if (node.body != null &&
          !_scanSafety(
            node.body!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SWhileStatement) {
      if (node.condition != null &&
          !_scanSafety(
            node.condition!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
      if (node.body != null &&
          !_scanSafety(
            node.body!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SDoStatement) {
      if (node.body != null &&
          !_scanSafety(
            node.body!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
      if (node.condition != null &&
          !_scanSafety(
            node.condition!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SForElement) {
      final p = node.forLoopParts;
      if (p is SForEachPartsWithDeclaration && p.iterable != null) {
        if (!_scanSafety(
          p.iterable!,
          assigned,
          allowLoopControlFlow: allowLoopControlFlow,
        )) {
          return false;
        }
      } else if (p is SForPartsWithDeclarations) {
        for (final v
            in p.variables?.variables ?? const <SVariableDeclaration>[]) {
          if (v.initializer != null &&
              !_scanSafety(
                v.initializer!,
                assigned,
                allowLoopControlFlow: allowLoopControlFlow,
              )) {
            return false;
          }
        }
        if (p.condition != null &&
            !_scanSafety(
              p.condition!,
              assigned,
              allowLoopControlFlow: allowLoopControlFlow,
            )) {
          return false;
        }
        for (final u in p.updaters) {
          if (!_scanSafety(
            u,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
            return false;
          }
        }
      }
      if (node.body != null &&
          !_scanSafety(
            node.body!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SIfElement) {
      if (node.condition != null &&
          !_scanSafety(
            node.condition!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
      if (node.thenElement != null &&
          !_scanSafety(
            node.thenElement!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
      if (node.elseElement != null &&
          !_scanSafety(
            node.elseElement!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SBinaryExpression) {
      if (node.leftOperand != null &&
          !_scanSafety(
            node.leftOperand!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
      if (node.rightOperand != null &&
          !_scanSafety(
            node.rightOperand!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SPrefixExpression) {
      if (node.operand != null &&
          !_scanSafety(
            node.operand!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SPostfixExpression) {
      if (node.operand != null &&
          !_scanSafety(
            node.operand!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SIndexExpression) {
      if (node.target != null &&
          !_scanSafety(
            node.target!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
      if (node.index != null &&
          !_scanSafety(
            node.index!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SAsExpression) {
      if (node.expression != null &&
          !_scanSafety(
            node.expression!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SIsExpression) {
      if (node.expression != null &&
          !_scanSafety(
            node.expression!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SConditionalExpression) {
      if (node.condition != null &&
          !_scanSafety(
            node.condition!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
      if (node.thenExpression != null &&
          !_scanSafety(
            node.thenExpression!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
      if (node.elseExpression != null &&
          !_scanSafety(
            node.elseExpression!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SAssignmentExpression) {
      if (node.leftHandSide != null &&
          !_scanSafety(
            node.leftHandSide!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
      if (node.rightHandSide != null &&
          !_scanSafety(
            node.rightHandSide!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SParenthesizedExpression) {
      if (node.expression != null &&
          !_scanSafety(
            node.expression!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    } else if (node is SStringInterpolation) {
      for (final e in node.elements) {
        if (e is SInterpolationExpression &&
            e.expression != null &&
            !_scanSafety(
              e.expression!,
              assigned,
              allowLoopControlFlow: allowLoopControlFlow,
            )) {
          return false;
        }
      }
    } else if (node is SSetOrMapLiteral) {
      for (final e in node.elements) {
        if (e is SMapLiteralEntry) {
          if (e.key != null &&
              !_scanSafety(
                e.key!,
                assigned,
                allowLoopControlFlow: allowLoopControlFlow,
              )) {
            return false;
          }
          if (e.value != null &&
              !_scanSafety(
                e.value!,
                assigned,
                allowLoopControlFlow: allowLoopControlFlow,
              )) {
            return false;
          }
        } else {
          return false;
        }
      }
    } else if (node is SListLiteral) {
      for (final e in node.elements) {
        if (!_scanSafety(
          e,
          assigned,
          allowLoopControlFlow: allowLoopControlFlow,
        )) {
          return false;
        }
      }
    } else if (node is SMethodInvocation) {
      if (node.target != null &&
          !_scanSafety(
            node.target!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
      for (final a in node.argumentList?.arguments ?? const <SAstNode>[]) {
        final inner = a is SNamedArgument ? a.argumentExpression : a;
        if (!_scanSafety(
          inner,
          assigned,
          allowLoopControlFlow: allowLoopControlFlow,
        )) {
          return false;
        }
      }
    } else if (node is SInstanceCreationExpression) {
      for (final a in node.argumentList?.arguments ?? const <SAstNode>[]) {
        final inner = a is SNamedArgument ? a.argumentExpression : a;
        if (!_scanSafety(
          inner,
          assigned,
          allowLoopControlFlow: allowLoopControlFlow,
        )) {
          return false;
        }
      }
    } else if (node is SPropertyAccess) {
      if (node.target != null &&
          !_scanSafety(
            node.target!,
            assigned,
            allowLoopControlFlow: allowLoopControlFlow,
          )) {
        return false;
      }
    }
    return true;
  }

  /// Returns `true` if [node] contains any `return`, `break`, or `continue`
  /// statement (used to omit `v.fastFlow` checks and `try/finally` wrappers
  /// on flow-free blocks and loops).
  static bool _containsFlowControl(SAstNode node) {
    if (node is SReturnStatement ||
        node is SBreakStatement ||
        node is SContinueStatement) {
      return true;
    }
    if (node is SBlock) {
      for (final s in node.statements) {
        if (_containsFlowControl(s)) return true;
      }
      return false;
    }
    if (node is SIfStatement) {
      if (node.thenStatement != null &&
          _containsFlowControl(node.thenStatement!)) {
        return true;
      }
      if (node.elseStatement != null &&
          _containsFlowControl(node.elseStatement!)) {
        return true;
      }
      return false;
    }
    if (node is SForStatement) {
      return node.body != null && _containsFlowControl(node.body!);
    }
    if (node is SWhileStatement) {
      return node.body != null && _containsFlowControl(node.body!);
    }
    if (node is SDoStatement) {
      return node.body != null && _containsFlowControl(node.body!);
    }
    return false;
  }

  static SReturnStatement? _unwrapSingleReturn(SAstNode? stmt) {
    if (stmt is SReturnStatement) return stmt;
    if (stmt is SBlock && stmt.statements.length == 1) {
      final only = stmt.statements[0];
      if (only is SReturnStatement) return only;
    }
    return null;
  }

  /// Expression-body reduction for simple pure return-tree blocks:
  /// - `{ return expr; }`
  /// - `{ if (cond) return e1; return e2; }`
  /// - `{ if (cond) return e1; else return e2; }`
  static _ExprFn? _tryCompileBlockAsExpr(SBlock block, _CompileCtx ctx) {
    final stmts = block.statements;
    if (stmts.length == 1) {
      final s0 = stmts[0];
      if (s0 is SReturnStatement) {
        if (s0.expression == null) return (_, _, _) => null;
        return _compileExpr(s0.expression!, ctx, unwrapNative: false);
      }
      if (s0 is SIfStatement &&
          s0.condition != null &&
          s0.elseStatement != null) {
        final r1 = _unwrapSingleReturn(s0.thenStatement);
        final r2 = _unwrapSingleReturn(s0.elseStatement);
        if (r1 != null && r2 != null) {
          final cond = _compileExpr(s0.condition!, ctx, unwrapNative: false);
          final e1 = r1.expression == null
              ? (_, _, _) => null
              : _compileExpr(r1.expression!, ctx, unwrapNative: false);
          final e2 = r2.expression == null
              ? (_, _, _) => null
              : _compileExpr(r2.expression!, ctx, unwrapNative: false);
          if (cond == null || e1 == null || e2 == null) return null;
          return (v, frame, thisVal) {
            final c = cond(v, frame, thisVal);
            if (c is! bool) throw const _BailoutException();
            return c ? e1(v, frame, thisVal) : e2(v, frame, thisVal);
          };
        }
      }
      return null;
    }
    if (stmts.length == 2) {
      final s0 = stmts[0];
      final s1 = stmts[1];
      if (s0 is SIfStatement &&
          s0.condition != null &&
          s0.elseStatement == null &&
          s1 is SReturnStatement) {
        final r1 = _unwrapSingleReturn(s0.thenStatement);
        if (r1 != null) {
          final cond = _compileExpr(s0.condition!, ctx, unwrapNative: false);
          final e1 = r1.expression == null
              ? (_, _, _) => null
              : _compileExpr(r1.expression!, ctx, unwrapNative: false);
          final e2 = s1.expression == null
              ? (_, _, _) => null
              : _compileExpr(s1.expression!, ctx, unwrapNative: false);
          if (cond == null || e1 == null || e2 == null) return null;
          return (v, frame, thisVal) {
            final c = cond(v, frame, thisVal);
            if (c is! bool) throw const _BailoutException();
            return c ? e1(v, frame, thisVal) : e2(v, frame, thisVal);
          };
        }
      }
    }
    return null;
  }

  /// Fused C-style integer `for`-loop superinstruction:
  /// Compiles `for (var i = init; i <op> limit; <step>) body` into a native Dart
  /// `int` counter loop with zero closure calls for condition or updater.
  static _StmtFn? _tryCompileFusedIntFor(
    SForPartsWithDeclarations parts,
    SAstNode body,
    _CompileCtx ctx,
  ) {
    final declList = parts.variables;
    if (declList == null || declList.variables.length != 1) return null;
    if (ResolvedBinding.declaresDouble(declList.type)) return null;
    final decl = declList.variables[0];
    final varName = decl.name?.name;
    final initNode = decl.initializer;
    final condNode = parts.condition;
    if (varName == null ||
        initNode == null ||
        condNode is! SBinaryExpression ||
        parts.updaters.length != 1) {
      return null;
    }

    // Condition must be `i <op> limit` where op is `<`, `<=`, `>`, or `>=`.
    final cmpOp = condNode.operator;
    if (cmpOp != '<' && cmpOp != '<=' && cmpOp != '>' && cmpOp != '>=') {
      return null;
    }
    if (condNode.leftOperand is! SSimpleIdentifier ||
        (condNode.leftOperand as SSimpleIdentifier).name != varName ||
        condNode.rightOperand == null) {
      return null;
    }

    // Check that loop variable `varName` is NOT mutated inside `body`.
    final bodyAssigned = <String>{};
    if (!_scanSafety(body, bodyAssigned, allowLoopControlFlow: true)) {
      return null;
    }
    if (bodyAssigned.contains(varName)) return null;

    // Parse single updater: `i++`, `++i`, `i--`, `--i`, `i += expr`, `i -= expr`.
    final updNode = parts.updaters[0];
    int? constStep;
    int? invariantStepLocalSlot;
    _ExprFn? dynStepExpr;
    bool stepNegated = false;
    if (updNode is SPostfixExpression &&
        (updNode.operator == '++' || updNode.operator == '--') &&
        updNode.operand is SSimpleIdentifier &&
        (updNode.operand as SSimpleIdentifier).name == varName) {
      constStep = updNode.operator == '++' ? 1 : -1;
    } else if (updNode is SPrefixExpression &&
        (updNode.operator == '++' || updNode.operator == '--') &&
        updNode.operand is SSimpleIdentifier &&
        (updNode.operand as SSimpleIdentifier).name == varName) {
      constStep = updNode.operator == '++' ? 1 : -1;
    } else if (updNode is SAssignmentExpression &&
        (updNode.operator == '+=' || updNode.operator == '-=') &&
        updNode.leftHandSide is SSimpleIdentifier &&
        (updNode.leftHandSide as SSimpleIdentifier).name == varName &&
        updNode.rightHandSide != null) {
      stepNegated = updNode.operator == '-=';
      final rhs = updNode.rightHandSide!;
      if (rhs is SIntegerLiteral) {
        constStep = stepNegated ? -rhs.value : rhs.value;
      } else if (rhs is SSimpleIdentifier && !bodyAssigned.contains(rhs.name)) {
        final sl = ctx.lookupLocal(rhs.name);
        if (sl != null && !sl.isDouble) {
          invariantStepLocalSlot = sl.slot;
        } else {
          dynStepExpr = _compileExpr(rhs, ctx, unwrapNative: false);
          if (dynStepExpr == null) return null;
        }
      } else {
        dynStepExpr = _compileExpr(rhs, ctx, unwrapNative: false);
        if (dynStepExpr == null) return null;
      }
    } else {
      return null;
    }

    // Compile initializer in outer scope.
    final int? constInit = initNode is SIntegerLiteral ? initNode.value : null;
    final _ExprFn? initExpr = constInit == null
        ? _compileExpr(initNode, ctx, unwrapNative: false)
        : null;
    if (constInit == null && initExpr == null) return null;

    // Classify limit expression: compile-time int literal, loop-invariant local,
    // or general expression re-evaluated per iteration.
    final limNode = condNode.rightOperand!;
    int? constLimit;
    int? invariantLimitLocalSlot;
    _ExprFn? dynLimitExpr;
    if (limNode is SIntegerLiteral) {
      constLimit = limNode.value;
    } else if (limNode is SSimpleIdentifier &&
        !bodyAssigned.contains(limNode.name)) {
      final ll = ctx.lookupLocal(limNode.name);
      if (ll != null && !ll.isDouble) {
        invariantLimitLocalSlot = ll.slot;
      }
    }

    ctx.pushScope();
    final varSlot = ctx.declareLocal(varName, isDouble: false);
    if (constLimit == null && invariantLimitLocalSlot == null) {
      dynLimitExpr = _compileExpr(limNode, ctx, unwrapNative: false);
      if (dynLimitExpr == null) {
        ctx.popScope();
        return null;
      }
    }
    final bodyFn = _compileStmt(body, ctx);
    ctx.popScope();
    if (bodyFn == null) return null;

    final hasFlow = _containsFlowControl(body);

    // Ultra-fast specialized path: `i < lim` or `i <= lim` with invariant limit
    // and constant step 1 (covers >80% of all Dart `for` loops).
    if ((constLimit != null || invariantLimitLocalSlot != null) &&
        constStep == 1 &&
        (cmpOp == '<' || cmpOp == '<=')) {
      final isInclusive = cmpOp == '<=';
      if (!hasFlow) {
        return (v, frame, thisVal) {
          final Object? rawInit = constInit ?? initExpr!(v, frame, thisVal);
          final Object? rawLim = constLimit ?? frame[invariantLimitLocalSlot!];
          if (rawInit is! int || rawLim is! int) {
            throw const _BailoutException();
          }
          final int end = isInclusive ? rawLim + 1 : rawLim;
          for (var iv = rawInit; iv < end; iv++) {
            frame[varSlot] = iv;
            bodyFn(v, frame, thisVal);
          }
        };
      }
      return (v, frame, thisVal) {
        final Object? rawInit = constInit ?? initExpr!(v, frame, thisVal);
        final Object? rawLim = constLimit ?? frame[invariantLimitLocalSlot!];
        if (rawInit is! int || rawLim is! int) {
          throw const _BailoutException();
        }
        final int end = isInclusive ? rawLim + 1 : rawLim;
        for (var iv = rawInit; iv < end; iv++) {
          frame[varSlot] = iv;
          bodyFn(v, frame, thisVal);
          final flow = v.fastFlow;
          if (flow != _kFlowNormal) {
            if (flow == _kFlowBreak) {
              v.fastFlow = _kFlowNormal;
              break;
            }
            if (flow == _kFlowContinue) {
              v.fastFlow = _kFlowNormal;
            } else {
              return;
            }
          }
        }
      };
    }

    // Specialized path: `i <= lim` or `i < lim` with invariant step (e.g. `m += p` in Sieve).
    if ((constLimit != null || invariantLimitLocalSlot != null) &&
        (constStep != null || invariantStepLocalSlot != null) &&
        !stepNegated &&
        (cmpOp == '<' || cmpOp == '<=')) {
      final isInclusive = cmpOp == '<=';
      if (!hasFlow) {
        return (v, frame, thisVal) {
          final Object? rawInit = constInit ?? initExpr!(v, frame, thisVal);
          final Object? rawLim = constLimit ?? frame[invariantLimitLocalSlot!];
          final Object? rawStep = constStep ?? frame[invariantStepLocalSlot!];
          if (rawInit is! int || rawLim is! int || rawStep is! int) {
            throw const _BailoutException();
          }
          final int end = isInclusive ? rawLim + 1 : rawLim;
          for (var iv = rawInit; iv < end; iv += rawStep) {
            frame[varSlot] = iv;
            bodyFn(v, frame, thisVal);
          }
        };
      }
    }

    // General fused int counter loop (handles dynamic limit like `list.length`,
    // `>=`, `>`, `i--`, `i -= step`, and flow control).
    final int opCode = cmpOp == '<'
        ? 0
        : (cmpOp == '<=' ? 1 : (cmpOp == '>' ? 2 : 3));
    return (v, frame, thisVal) {
      final Object? rawInit = constInit ?? initExpr!(v, frame, thisVal);
      if (rawInit is! int) throw const _BailoutException();
      int? fixedLim;
      if (constLimit != null) {
        fixedLim = constLimit;
      } else if (invariantLimitLocalSlot != null) {
        final rl = frame[invariantLimitLocalSlot];
        if (rl is! int) throw const _BailoutException();
        fixedLim = rl;
      }
      int? fixedStep;
      if (constStep != null) {
        fixedStep = constStep;
      } else if (invariantStepLocalSlot != null) {
        final rs = frame[invariantStepLocalSlot];
        if (rs is! int) throw const _BailoutException();
        fixedStep = stepNegated ? -rs : rs;
      }

      var iv = rawInit;
      while (true) {
        final int lim;
        if (fixedLim != null) {
          lim = fixedLim;
        } else {
          final rl = dynLimitExpr!(v, frame, thisVal);
          if (rl is! int) throw const _BailoutException();
          lim = rl;
        }
        final cond = opCode == 0
            ? iv < lim
            : (opCode == 1 ? iv <= lim : (opCode == 2 ? iv > lim : iv >= lim));
        if (!cond) break;
        frame[varSlot] = iv;
        bodyFn(v, frame, thisVal);
        if (hasFlow) {
          final flow = v.fastFlow;
          if (flow != _kFlowNormal) {
            if (flow == _kFlowBreak) {
              v.fastFlow = _kFlowNormal;
              break;
            }
            if (flow == _kFlowContinue) {
              v.fastFlow = _kFlowNormal;
            } else {
              return;
            }
          }
        }
        if (fixedStep != null) {
          iv += fixedStep;
        } else {
          final rs = dynStepExpr!(v, frame, thisVal);
          if (rs is! int) throw const _BailoutException();
          iv += stepNegated ? -rs : rs;
        }
      }
    };
  }

  /// Operand-folded binary expression superinstructions:
  /// Collapses `(local op intLit)` and `(local op local)` from 3 indirect
  /// closure calls into 1, with an unboxed `int` fast path.
  static _ExprFn? _tryCompileFusedBinary(
    String op,
    SAstNode leftNode,
    SAstNode rightNode,
    _CompileCtx ctx,
  ) {
    if (leftNode is! SSimpleIdentifier) return null;
    final leftLocal = ctx.lookupLocal(leftNode.name);
    if (leftLocal == null) return null;
    final lSlot = leftLocal.slot;

    // Case 1: `local op intLiteral` (e.g. `n <= 1`, `n - 1`, `i + 1`, `v1 & 1`).
    if (rightNode is SIntegerLiteral) {
      final k = rightNode.value;
      switch (op) {
        case '+':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a + k;
            if (a is num) return a + k;
            throw const _BailoutException();
          };
        case '-':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a - k;
            if (a is num) return a - k;
            throw const _BailoutException();
          };
        case '*':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a * k;
            if (a is num) return a * k;
            throw const _BailoutException();
          };
        case '~/':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a ~/ k;
            if (a is num) return a ~/ k;
            throw const _BailoutException();
          };
        case '%':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a % k;
            if (a is num) return a % k;
            throw const _BailoutException();
          };
        case '<':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a < k;
            if (a is num) return a < k;
            throw const _BailoutException();
          };
        case '<=':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a <= k;
            if (a is num) return a <= k;
            throw const _BailoutException();
          };
        case '>':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a > k;
            if (a is num) return a > k;
            throw const _BailoutException();
          };
        case '>=':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a >= k;
            if (a is num) return a >= k;
            throw const _BailoutException();
          };
        case '==':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a == k;
            if (a is num || a is bool || a is String || a == null) {
              return a == k;
            }
            throw const _BailoutException();
          };
        case '!=':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a != k;
            if (a is num || a is bool || a is String || a == null) {
              return a != k;
            }
            throw const _BailoutException();
          };
        case '&':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a & k;
            throw const _BailoutException();
          };
        case '|':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a | k;
            throw const _BailoutException();
          };
        case '^':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a ^ k;
            throw const _BailoutException();
          };
        case '<<':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a << k;
            throw const _BailoutException();
          };
        case '>>':
          return (_, frame, _) {
            final a = frame[lSlot];
            if (a is int) return a >> k;
            throw const _BailoutException();
          };
      }
      return null;
    }

    // Case 2: `local == null` / `local != null`.
    if (rightNode is SNullLiteral) {
      if (op == '==') return (_, frame, _) => frame[lSlot] == null;
      if (op == '!=') return (_, frame, _) => frame[lSlot] != null;
      return null;
    }

    // Case 3: `local op local` (e.g. `i < j`, `p * p`, `a + b`, `sign * flips`).
    if (rightNode is SSimpleIdentifier) {
      final rightLocal = ctx.lookupLocal(rightNode.name);
      if (rightLocal == null) return null;
      final rSlot = rightLocal.slot;
      switch (op) {
        case '+':
          return (_, frame, _) {
            final a = frame[lSlot];
            final b = frame[rSlot];
            if (a is int && b is int) return a + b;
            if (a is num && b is num) return a + b;
            if (a is String && b is String) return a + b;
            throw const _BailoutException();
          };
        case '-':
          return (_, frame, _) {
            final a = frame[lSlot];
            final b = frame[rSlot];
            if (a is int && b is int) return a - b;
            if (a is num && b is num) return a - b;
            throw const _BailoutException();
          };
        case '*':
          return (_, frame, _) {
            final a = frame[lSlot];
            final b = frame[rSlot];
            if (a is int && b is int) return a * b;
            if (a is num && b is num) return a * b;
            throw const _BailoutException();
          };
        case '<':
          return (_, frame, _) {
            final a = frame[lSlot];
            final b = frame[rSlot];
            if (a is int && b is int) return a < b;
            if (a is num && b is num) return a < b;
            throw const _BailoutException();
          };
        case '<=':
          return (_, frame, _) {
            final a = frame[lSlot];
            final b = frame[rSlot];
            if (a is int && b is int) return a <= b;
            if (a is num && b is num) return a <= b;
            throw const _BailoutException();
          };
        case '>':
          return (_, frame, _) {
            final a = frame[lSlot];
            final b = frame[rSlot];
            if (a is int && b is int) return a > b;
            if (a is num && b is num) return a > b;
            throw const _BailoutException();
          };
        case '>=':
          return (_, frame, _) {
            final a = frame[lSlot];
            final b = frame[rSlot];
            if (a is int && b is int) return a >= b;
            if (a is num && b is num) return a >= b;
            throw const _BailoutException();
          };
        case '==':
          return (_, frame, _) {
            final a = frame[lSlot];
            final b = frame[rSlot];
            if (a is int && b is int) return a == b;
            if ((a is num || a is bool || a is String || a == null) &&
                (b is num || b is bool || b is String || b == null)) {
              return a == b;
            }
            if (a == null || b == null) return identical(a, b);
            throw const _BailoutException();
          };
        case '!=':
          return (_, frame, _) {
            final a = frame[lSlot];
            final b = frame[rSlot];
            if (a is int && b is int) return a != b;
            if ((a is num || a is bool || a is String || a == null) &&
                (b is num || b is bool || b is String || b == null)) {
              return a != b;
            }
            if (a == null || b == null) return !identical(a, b);
            throw const _BailoutException();
          };
      }
    }
    return null;
  }

  /// Compiles non-const `List<T>.filled(len, fill, {growable})` and
  /// `List<T>.of(elements, {growable})` directly to native Dart typed Lists.
  static _ExprFn? _tryCompileTypedListCreation(
    SInstanceCreationExpression node,
    _CompileCtx ctx,
  ) {
    final ctor = node.constructorName;
    final typeNode = ctor?.type;
    if (ctor == null || typeNode == null || typeNode.importPrefix != null) {
      return null;
    }
    if (typeNode.name?.name != 'List') return null;
    final ctorMethod = ctor.name?.name;
    if (ctorMethod != 'filled' && ctorMethod != 'of') return null;

    String? elemType;
    final typeArgs = typeNode.typeArguments?.arguments;
    if (typeArgs != null) {
      if (typeArgs.length != 1) return null;
      final ta = typeArgs[0];
      if (ta is! SNamedType ||
          ta.importPrefix != null ||
          ta.typeArguments != null ||
          ta.isNullable) {
        return null;
      }
      elemType = ta.name?.name;
      if (elemType != 'int' &&
          elemType != 'bool' &&
          elemType != 'double' &&
          elemType != 'String' &&
          elemType != 'num' &&
          elemType != 'dynamic' &&
          elemType != 'Object') {
        return null;
      }
    }

    final args = node.argumentList?.arguments ?? const <SAstNode>[];
    final posExprs = <_ExprFn>[];
    _ExprFn? growableExpr;
    for (final a in args) {
      if (a is SNamedArgument) {
        if (a.name.name != 'growable') return null;
        growableExpr = _compileExpr(
          a.argumentExpression,
          ctx,
          unwrapNative: false,
        );
        if (growableExpr == null) return null;
      } else {
        final e = _compileExpr(a, ctx, unwrapNative: false);
        if (e == null) return null;
        posExprs.add(e);
      }
    }

    final listClassSlot = ctx.captureOuter('List');

    if (ctorMethod == 'filled') {
      if (posExprs.length != 2) return null;
      final lenExpr = posExprs[0];
      final fillExpr = posExprs[1];
      return (v, frame, thisVal) {
        final cls = frame[listClassSlot];
        if (cls is! BridgedClass || cls.nativeType != List) {
          throw const _BailoutException();
        }
        final len = lenExpr(v, frame, thisVal);
        final fill = fillExpr(v, frame, thisVal);
        final grow = growableExpr != null
            ? growableExpr(v, frame, thisVal)
            : false;
        if (len is! int || grow is! bool) throw const _BailoutException();
        switch (elemType) {
          case 'int':
            if (fill is! int) throw const _BailoutException();
            return List<int>.filled(len, fill, growable: grow);
          case 'bool':
            if (fill is! bool) throw const _BailoutException();
            return List<bool>.filled(len, fill, growable: grow);
          case 'double':
            final d = fill is int ? fill.toDouble() : fill;
            if (d is! double) throw const _BailoutException();
            return List<double>.filled(len, d, growable: grow);
          case 'String':
            if (fill is! String) throw const _BailoutException();
            return List<String>.filled(len, fill, growable: grow);
          case 'num':
            if (fill is! num) throw const _BailoutException();
            return List<num>.filled(len, fill, growable: grow);
          default:
            return List<Object?>.filled(len, fill, growable: grow);
        }
      };
    }

    // `List<T>.of(iterable, {growable: true})`
    if (posExprs.length != 1) return null;
    final srcExpr = posExprs[0];
    return (v, frame, thisVal) {
      final cls = frame[listClassSlot];
      if (cls is! BridgedClass || cls.nativeType != List) {
        throw const _BailoutException();
      }
      var src = srcExpr(v, frame, thisVal);
      if (src is BridgedInstance) src = src.nativeObject;
      final grow = growableExpr != null
          ? growableExpr(v, frame, thisVal)
          : true;
      if (src is! Iterable || grow is! bool) throw const _BailoutException();
      switch (elemType) {
        case 'int':
          if (src is Iterable<int>) return List<int>.of(src, growable: grow);
          return List<int>.of(src.cast<int>(), growable: grow);
        case 'bool':
          if (src is Iterable<bool>) return List<bool>.of(src, growable: grow);
          return List<bool>.of(src.cast<bool>(), growable: grow);
        case 'double':
          if (src is Iterable<double>) {
            return List<double>.of(src, growable: grow);
          }
          return List<double>.of(src.cast<double>(), growable: grow);
        case 'String':
          if (src is Iterable<String>) {
            return List<String>.of(src, growable: grow);
          }
          return List<String>.of(src.cast<String>(), growable: grow);
        case 'num':
          if (src is Iterable<num>) return List<num>.of(src, growable: grow);
          return List<num>.of(src.cast<num>(), growable: grow);
        default:
          return List<Object?>.of(src, growable: grow);
      }
    };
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
  final bool isFunctionCompilation;
  final List<Map<String, _LocalInfo>> _scopes = [{}];
  final Map<String, int> outerCaptures = {};
  final Set<String> mutableOuters = {};
  int slotCount = 0;

  _CompileCtx({
    required this.assignedInLoop,
    this.insideInlinedThisGetter = false,
    this.isFunctionCompilation = false,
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

  int captureMutableOuter(String name) {
    mutableOuters.add(name);
    return captureOuter(name);
  }
}

class _BailoutException implements Exception {
  const _BailoutException();
}
