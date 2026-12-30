part of 'fast_compiler.dart';

// Compile-time integer type tags for O(1) parameter and return checks
// (eliminates per-call String switches and repeated BridgedClass lookups).
const int _kTypeAny = 0; // dynamic, void, untyped
const int _kTypeInt = 1;
const int _kTypeDouble = 2;
const int _kTypeNum = 3;
const int _kTypeBool = 4;
const int _kTypeString = 5;
const int _kTypeList = 6;
const int _kTypeMap = 7;
const int _kTypeObject = 8;
const int _kTypeUserClass = 9;
const int _kTypeBridged = 10;

int _computeParamTypeTag(String? typeName) {
  if (typeName == null) return _kTypeAny;
  switch (typeName) {
    case 'int':
      return _kTypeInt;
    case 'double':
      return _kTypeDouble;
    case 'num':
      return _kTypeNum;
    case 'bool':
      return _kTypeBool;
    case 'String':
      return _kTypeString;
    case 'List':
      return _kTypeList;
    case 'Map':
      return _kTypeMap;
    case 'Object':
      return _kTypeObject;
    default:
      return _kTypeUserClass;
  }
}

int _computeReturnTypeTag(RuntimeType? dt) {
  if (dt == null) return _kTypeAny;
  final name = dt.name;
  if (name == 'dynamic' || name == 'void') return _kTypeAny;
  if (name == 'Object') return _kTypeObject;
  if (dt is InterpretedClass) return _kTypeUserClass;
  switch (name) {
    case 'int':
      return _kTypeInt;
    case 'double':
      return _kTypeDouble;
    case 'num':
      return _kTypeNum;
    case 'bool':
      return _kTypeBool;
    case 'String':
      return _kTypeString;
    default:
      return _kTypeBridged;
  }
}

/// Compiled synchronous `InterpretedFunction` operating on a pooled flat slot
/// array frame with zero `Environment`, `Map`, or `InterpretedCallFrame`
/// allocations on the hot path.
///
/// Cached per [FunctionCode] via [Expando], so hot-reload body swaps
/// automatically invalidate and recompile on first call.
class CompiledFunction {
  final int paramCount;
  final List<int> _paramSlots;
  final List<String?> _paramTypeNames;
  final List<int> _paramTypeTags;
  final List<bool> _paramNullable;
  final List<bool> _paramIsDouble;
  final bool _hasParamChecks;
  final List<InterpretedClass?> _paramClassCache;
  final List<Environment?> _paramClassCacheEnv;
  final int _frameSize;
  final List<MapEntry<String, int>> _outerEntries;
  final Set<String> _mutableOuterNames;
  final bool isExpressionBody;
  final bool _hasFlowControl;
  final _ExprFn? _exprBody;
  final _StmtFn? _stmtBody;
  final String? _name;
  final RuntimeType? _declaredReturnType;
  final int _returnTypeTag;
  final bool _returnIsNullable;
  final InterpretedClass? _ownerClass;
  final bool _hasDoubleParam;
  final _DirectInt1Fn? directInt1;
  final _DirectInt2Fn? directInt2;
  final _DirectBoolInt1Fn? directBoolInt1;
  final _DirectThis0Fn? directThis0;
  final _DirectThisInt1Fn? directThisInt1;
  final NativeBytecodeFunction? nativeBc;
  final FunctionCode _sourceCode;
  final List<String> _paramNames;

  // Lazy closed-world multi-function / OOP native module caches.
  bool _nativeMod0Attempted = false;
  NativeModuleFunction? _nativeMod0;
  Map<Object, NativeModuleFunction?>? _nativeMod1Cache;

  // Reusable frame pool indexed by active recursion depth (zero List allocs
  // even for deep recursion like `fib(20)` or `quicksort`!).
  final List<List<Object?>> _framePool = <List<Object?>>[];
  int _depth = 0;

  // Per-closure-env cache of immutable outer bindings (top-level functions,
  // classes, bridged classes, native functions, prefixed envs, `static const`
  // owner fields, and implicit `this` sentinels) plus direct VariableCell
  // shortcuts for non-const static fields.
  //
  // When `_allOutersImmutable` is true, pooled frames are pre-populated with
  // the immutable outer values once on allocation (and cleared if
  // `_cachedClosureEnv` ever changes), reducing `_loadOuters` to two pointer
  // checks with zero loop iterations per call!
  Environment? _cachedClosureEnv;
  bool _cachedHadThis = false;
  bool _allOutersImmutable = false;
  List<Object?>? _cachedImmutableOuters;
  List<bool>? _cachedIsImmutable;
  List<VariableCell?>? _cachedStaticCells;
  bool _deoptimized = false;
  int _bodyBailouts = 0;

  /// Whether this compiled function has been deoptimized due to repeated bailouts.
  bool get isDeoptimized => _deoptimized;

  CompiledFunction._({
    required this.paramCount,
    required List<int> paramSlots,
    required List<String?> paramTypeNames,
    required List<bool> paramNullable,
    required List<bool> paramIsDouble,
    required int frameSize,
    required List<MapEntry<String, int>> outerEntries,
    required Set<String> mutableOuterNames,
    required this.isExpressionBody,
    required bool hasFlowControl,
    required _ExprFn? exprBody,
    required _StmtFn? stmtBody,
    required String? name,
    required RuntimeType? declaredReturnType,
    required bool returnIsNullable,
    required InterpretedClass? ownerClass,
    this.directInt1,
    this.directInt2,
    this.directBoolInt1,
    this.directThis0,
    this.directThisInt1,
    this.nativeBc,
    required FunctionCode sourceCode,
    required List<String> paramNames,
  }) : _sourceCode = sourceCode,
       _paramNames = paramNames,
       _paramSlots = paramSlots,
       _paramTypeNames = paramTypeNames,
       _paramTypeTags = List<int>.generate(
         paramCount,
         (i) => _computeParamTypeTag(paramTypeNames[i]),
         growable: false,
       ),
       _paramNullable = paramNullable,
       _paramIsDouble = paramIsDouble,
       _hasDoubleParam = paramIsDouble.any((d) => d),
       _hasParamChecks = paramTypeNames.any((t) => t != null),
       _paramClassCache = List<InterpretedClass?>.filled(paramCount, null),
       _paramClassCacheEnv = List<Environment?>.filled(paramCount, null),
       _frameSize = frameSize,
       _outerEntries = outerEntries,
       _mutableOuterNames = mutableOuterNames,
       _hasFlowControl = hasFlowControl,
       _exprBody = exprBody,
       _stmtBody = stmtBody,
       _name = name,
       _declaredReturnType = declaredReturnType,
       _returnTypeTag = _computeReturnTypeTag(declaredReturnType),
       _returnIsNullable = returnIsNullable,
       _ownerClass = ownerClass;

  @pragma('vm:prefer-inline')
  List<Object?> _acquireFrame() {
    final d = _depth;
    _depth = d + 1;
    if (d < _framePool.length) {
      return _framePool[d];
    }
    final f = List<Object?>.filled(_frameSize, null);
    if (_allOutersImmutable && _cachedImmutableOuters != null) {
      final cachedVals = _cachedImmutableOuters!;
      for (var i = 0; i < _outerEntries.length; i++) {
        f[_outerEntries[i].value] = cachedVals[i];
      }
    }
    if (d < 64) {
      _framePool.add(f);
    }
    return f;
  }

  @pragma('vm:prefer-inline')
  void _releaseFrame() {
    _depth--;
  }

  @pragma('vm:prefer-inline')
  Object? _checkParam(int idx, Object? val, Environment closureEnv) {
    final tag = _paramTypeTags[idx];
    if (tag == _kTypeAny) return val;
    if (val == null) {
      if (_paramNullable[idx]) return null;
      throw const _BailoutException();
    }
    switch (tag) {
      case _kTypeInt:
        if (val is int) return val;
        throw const _BailoutException();
      case _kTypeDouble:
        if (val is double) return val;
        if (val is int) return val.toDouble();
        throw const _BailoutException();
      case _kTypeNum:
        if (val is num) return val;
        throw const _BailoutException();
      case _kTypeBool:
        if (val is bool) return val;
        throw const _BailoutException();
      case _kTypeString:
        if (val is String) return val;
        throw const _BailoutException();
      case _kTypeList:
        if (val is List ||
            (val is BridgedInstance && val.nativeObject is List)) {
          return val;
        }
        throw const _BailoutException();
      case _kTypeMap:
        if (val is Map || (val is BridgedInstance && val.nativeObject is Map)) {
          return val;
        }
        throw const _BailoutException();
      case _kTypeObject:
        return val;
      default:
        // Named user class (e.g. `_Packet`, `_TaskControlBlock`, `_CallTarget`).
        if (val is InterpretedInstance) {
          InterpretedClass? expected;
          if (identical(_paramClassCacheEnv[idx], closureEnv)) {
            expected = _paramClassCache[idx];
          } else {
            final looked = closureEnv.lookup(_paramTypeNames[idx]!);
            if (looked is InterpretedClass) {
              expected = looked;
              _paramClassCache[idx] = looked;
              _paramClassCacheEnv[idx] = closureEnv;
            }
          }
          if (expected != null &&
              (identical(val.klass, expected) ||
                  val.klass.isSubtypeOf(expected))) {
            return val;
          }
        }
        throw const _BailoutException();
    }
  }

  @pragma('vm:prefer-inline')
  bool _loadOuters(
    List<Object?> frame,
    Environment closureEnv,
    Object? thisVal,
  ) {
    final count = _outerEntries.length;
    if (count == 0) return true;

    final hasThis = thisVal != null;
    if (identical(_cachedClosureEnv, closureEnv) && _cachedHadThis == hasThis) {
      // Fast path: all outers are immutable and already pre-filled in pooled
      // frames (depth < 64). Only fill on the rare overflow frame (depth > 64).
      if (_allOutersImmutable) {
        if (_depth <= _framePool.length) return true;
        final cachedVals = _cachedImmutableOuters!;
        for (var i = 0; i < count; i++) {
          frame[_outerEntries[i].value] = cachedVals[i];
        }
        return true;
      }
      final cachedVals = _cachedImmutableOuters!;
      final isImm = _cachedIsImmutable!;
      final cells = _cachedStaticCells!;
      for (var i = 0; i < count; i++) {
        final e = _outerEntries[i];
        if (isImm[i]) {
          frame[e.value] = cachedVals[i];
        } else {
          final cell = cells[i];
          if (cell != null) {
            frame[e.value] = cell.read();
          } else {
            final looked = _resolveOuterOnce(closureEnv, thisVal, e.key);
            if (identical(looked, _kUnresolvedOuter)) return false;
            frame[e.value] = looked;
          }
        }
      }
      return true;
    }

    return _populateOuterCache(frame, closureEnv, thisVal, hasThis);
  }

  bool _populateOuterCache(
    List<Object?> frame,
    Environment closureEnv,
    Object? thisVal,
    bool hasThis,
  ) {
    final count = _outerEntries.length;
    final cachedVals = List<Object?>.filled(count, null);
    final isImm = List<bool>.filled(count, false);
    final cells = List<VariableCell?>.filled(count, null);
    var allImm = true;
    final owner = _ownerClass;

    for (var i = 0; i < count; i++) {
      final e = _outerEntries[i];
      final name = e.key;
      final isMutable = _mutableOuterNames.contains(name);
      // Do not eagerly read a `late` or uninitialized VariableCell at function
      // entry: a function that assigns a `late` top-level variable before
      // reading it would otherwise trip LateInitializationError before its
      // body even runs.
      final definingCell = closureEnv
          .findDefiningEnvironment(name)
          ?.cellFor(name);
      if (definingCell != null &&
          (definingCell.isLate || !definingCell.isInitialized)) {
        return false;
      }

      // Fast resolution with source classification for caching.
      final looked = closureEnv.lookupForIdentifier(name);
      Object? resolved;
      var canCache = false;
      VariableCell? staticCell;

      if (identical(looked, Environment.kImplicitThisHit)) {
        resolved = AstFastCompiler._kImplicitThisSentinel;
        canCache = true;
      } else if (!identical(looked, Environment.kNotFound)) {
        if (looked is LateVariable ||
            looked is LibraryProperty ||
            (looked is InterpretedFunction && looked.isGetter)) {
          return false;
        }
        if (isMutable) return false;
        resolved = looked;
        canCache =
            (looked is InterpretedFunction && !looked.isGetter) ||
            looked is InterpretedClass ||
            looked is BridgedClass ||
            looked is NativeFunction ||
            looked is Environment;
      } else {
        // Not in lexical scope: check implicit `this` member first (including `late` fields).
        if (thisVal is InterpretedInstance && thisVal.hasInstanceMember(name)) {
          resolved = AstFastCompiler._kImplicitThisSentinel;
          canCache = true;
        } else if (owner != null) {
          final cell = owner.staticCells[name];
          if (cell != null) {
            if (isMutable) return false;
            resolved = cell.read();
            if (cell.isConst || owner.isStaticConstField(name)) {
              canCache = true;
            } else {
              staticCell = cell;
            }
          } else if (owner.staticFields.containsKey(name)) {
            if (isMutable) return false;
            final raw = owner.staticFields[name];
            if (raw is LateVariable) return false;
            resolved = raw;
            if (owner.isStaticConstField(name)) {
              canCache = true;
            }
          } else {
            final sm = owner.findStaticMethod(name);
            if (sm != null) {
              if (isMutable) return false;
              resolved = sm;
              canCache = true;
            } else {
              return false;
            }
          }
        } else {
          return false;
        }
      }

      frame[e.value] = resolved;
      if (canCache) {
        cachedVals[i] = resolved;
        isImm[i] = true;
      } else {
        allImm = false;
        cells[i] = staticCell;
      }
    }

    // Populate any already-pooled frames (e.g. if env changed) so the
    // `_allOutersImmutable` fast path can trust every pooled frame.
    if (allImm && _framePool.isNotEmpty) {
      for (var fi = 0; fi < _framePool.length; fi++) {
        final pf = _framePool[fi];
        for (var i = 0; i < count; i++) {
          pf[_outerEntries[i].value] = cachedVals[i];
        }
      }
    }

    _cachedClosureEnv = closureEnv;
    _cachedHadThis = hasThis;
    _allOutersImmutable = allImm;
    _cachedImmutableOuters = cachedVals;
    _cachedIsImmutable = isImm;
    _cachedStaticCells = cells;
    return true;
  }

  static final Object _kUnresolvedOuter = Object();

  Object? _resolveOuterOnce(
    Environment closureEnv,
    Object? thisVal,
    String name,
  ) {
    final looked = closureEnv.lookupForIdentifier(name);
    if (identical(looked, Environment.kImplicitThisHit)) {
      return AstFastCompiler._kImplicitThisSentinel;
    }
    if (!identical(looked, Environment.kNotFound)) {
      if (looked is LateVariable ||
          looked is LibraryProperty ||
          (looked is InterpretedFunction && looked.isGetter)) {
        return _kUnresolvedOuter;
      }
      return looked;
    }
    // Not in lexical scope: check implicit `this` member first.
    if (thisVal is InterpretedInstance && thisVal.hasInstanceMember(name)) {
      return AstFastCompiler._kImplicitThisSentinel;
    }
    // Then check enclosing class static members (e.g. `stateHeld`, `create`).
    final owner = _ownerClass;
    if (owner != null) {
      if (owner.staticCells.containsKey(name)) {
        return owner.getStaticField(name);
      }
      if (owner.staticFields.containsKey(name)) {
        return owner.staticFields[name];
      }
      final sm = owner.findStaticMethod(name);
      if (sm != null) return sm;
    }
    return _kUnresolvedOuter;
  }

  @pragma('vm:prefer-inline')
  Object? _checkReturn(Object? val) {
    final tag = _returnTypeTag;
    if (tag == _kTypeAny) return val;
    if (val == null) {
      if (_returnIsNullable) return null;
      throw const _BailoutException();
    }
    switch (tag) {
      case _kTypeInt:
        if (val is int) return val;
        throw const _BailoutException();
      case _kTypeDouble:
        if (val is double) return val;
        throw const _BailoutException();
      case _kTypeNum:
        if (val is num) return val;
        throw const _BailoutException();
      case _kTypeBool:
        if (val is bool) return val;
        throw const _BailoutException();
      case _kTypeString:
        if (val is String) return val;
        throw const _BailoutException();
      case _kTypeObject:
        return val;
      case _kTypeUserClass:
        if (val is InterpretedInstance) {
          final dt = _declaredReturnType as InterpretedClass;
          if (identical(val.klass, dt) || val.klass.isSubtypeOf(dt)) return val;
        }
        throw const _BailoutException();
      default:
        final dt = _declaredReturnType;
        if (dt is BridgedClass) {
          final check = dt.isAssignable;
          if (check != null) {
            final native = val is BridgedInstance ? val.nativeObject : val;
            if (check(native)) return val;
          }
        }
        throw const _BailoutException();
    }
  }

  @pragma('vm:prefer-inline')
  Object? _runBody(
    InterpreterVisitor v,
    List<Object?> frame,
    Object? thisVal,
  ) {
    if (isExpressionBody) {
      final res = _exprBody!(v, frame, thisVal);
      return _returnTypeTag == _kTypeAny ? res : _checkReturn(res);
    }
    if (!_hasFlowControl) {
      _stmtBody!(v, frame, thisVal);
      return _returnTypeTag == _kTypeAny ? null : _checkReturn(null);
    }
    final prevFlow = v.fastFlow;
    final prevRet = v.fastReturnValue;
    v.fastFlow = AstFastCompiler._kFlowNormal;
    v.fastReturnValue = null;
    try {
      _stmtBody!(v, frame, thisVal);
      final res = v.fastFlow == AstFastCompiler._kFlowReturn
          ? v.fastReturnValue
          : null;
      return _returnTypeTag == _kTypeAny ? res : _checkReturn(res);
    } finally {
      v.fastFlow = prevFlow;
      v.fastReturnValue = prevRet;
    }
  }

  /// Direct 0-arg compiled-to-compiled invocation (zero allocations).
  Object? invoke0(
    InterpreterVisitor v,
    Object? thisVal,
    Environment closureEnv,
  ) {
    final dThis0 = directThis0;
    if (dThis0 != null && thisVal is InterpretedInstance) {
      return dThis0(thisVal);
    }
    final nbc = nativeBc;
    if (nbc != null) return nbc.invoke0(thisVal);
    if (!_nativeMod0Attempted) {
      _nativeMod0Attempted = true;
      _nativeMod0 = _NativeModuleCompiler(
        entryCode: _sourceCode,
        entryEnv: closureEnv,
        entryOwnerClass: _ownerClass,
      ).compile();
    }
    final nmod = _nativeMod0;
    if (nmod != null) {
      try {
        return nmod.invoke0(thisVal);
      } on _BailoutException {
        // Possibly a stale closed world (subclass added by hot reload):
        // drop the cached module once so the next call recompiles it.
        if (AstFastCompiler.shouldEvictNativeModule(_sourceCode)) {
          _nativeMod0Attempted = false;
          _nativeMod0 = null;
        }
        rethrow;
      }
    }
    final d = _depth;
    final frame = _acquireFrame();
    try {
      if (_outerEntries.isNotEmpty && !_loadOuters(frame, closureEnv, thisVal)) {
        _depth = d;
        throw const _BailoutException();
      }
      final res = _runBody(v, frame, thisVal);
      _depth = d;
      return res;
    } catch (_) {
      _depth = d;
      rethrow;
    }
  }

  /// Direct 1-arg compiled-to-compiled invocation (zero allocations).
  Object? invoke1(
    InterpreterVisitor v,
    Object? thisVal,
    Environment closureEnv,
    Object? a0,
  ) {
    final nbc = nativeBc;
    if (nbc != null) return nbc.invoke1(a0);
    final dInt1 = directInt1;
    if (dInt1 != null && a0 is int) return dInt1(a0);
    final dBool1 = directBoolInt1;
    if (dBool1 != null && a0 is int) return dBool1(a0);
    final dThis1 = directThisInt1;
    if (dThis1 != null && thisVal is InterpretedInstance && a0 is int) {
      return dThis1(thisVal, a0);
    }
    if (thisVal == null &&
        (a0 is InterpretedFunction || a0 is InterpretedInstance) &&
        NativeVmFfi.isAvailable) {
      final key = a0 is InterpretedFunction ? a0.currentCode : (a0 as InterpretedInstance).klass;
      final cache = _nativeMod1Cache ??= <Object, NativeModuleFunction?>{};
      NativeModuleFunction? mod;
      if (cache.containsKey(key)) {
        mod = cache[key];
      } else if (cache.length < 8) {
        mod = _NativeModuleCompiler(
          entryCode: _sourceCode,
          entryEnv: closureEnv,
          entryOwnerClass: _ownerClass,
          boundParamName: _paramNames[0],
          boundClosureTarget: a0 is InterpretedFunction ? a0 : null,
          boundReceiverClass: a0 is InterpretedInstance ? a0.klass : null,
        ).compile();
        cache[key] = mod;
      }
      if (mod != null) {
        try {
          return mod.invoke0(null);
        } on _BailoutException {
          if (AstFastCompiler.shouldEvictNativeModule(_sourceCode)) {
            cache.remove(key);
          }
          rethrow;
        }
      }
    }
    final v0 = _hasParamChecks ? _checkParam(0, a0, closureEnv) : a0;
    final d = _depth;
    final frame = _acquireFrame();
    try {
      if (_outerEntries.isNotEmpty && !_loadOuters(frame, closureEnv, thisVal)) {
        _depth = d;
        throw const _BailoutException();
      }
      frame[_paramSlots[0]] = (_hasDoubleParam && _paramIsDouble[0] && v0 is int)
          ? v0.toDouble()
          : v0;
      final res = _runBody(v, frame, thisVal);
      _depth = d;
      return res;
    } catch (_) {
      _depth = d;
      rethrow;
    }
  }

  /// Direct 2-arg compiled-to-compiled invocation (zero allocations).
  Object? invoke2(
    InterpreterVisitor v,
    Object? thisVal,
    Environment closureEnv,
    Object? a0,
    Object? a1,
  ) {
    final dInt2 = directInt2;
    if (dInt2 != null && a0 is int && a1 is int) return dInt2(a0, a1);
    final v0 = _hasParamChecks ? _checkParam(0, a0, closureEnv) : a0;
    final v1 = _hasParamChecks ? _checkParam(1, a1, closureEnv) : a1;
    final d = _depth;
    final frame = _acquireFrame();
    try {
      if (_outerEntries.isNotEmpty && !_loadOuters(frame, closureEnv, thisVal)) {
        _depth = d;
        throw const _BailoutException();
      }
      if (_hasDoubleParam) {
        frame[_paramSlots[0]] = (_paramIsDouble[0] && v0 is int)
            ? v0.toDouble()
            : v0;
        frame[_paramSlots[1]] = (_paramIsDouble[1] && v1 is int)
            ? v1.toDouble()
            : v1;
      } else {
        frame[_paramSlots[0]] = v0;
        frame[_paramSlots[1]] = v1;
      }
      final res = _runBody(v, frame, thisVal);
      _depth = d;
      return res;
    } catch (_) {
      _depth = d;
      rethrow;
    }
  }

  /// Direct 3-arg compiled-to-compiled invocation (zero allocations).
  Object? invoke3(
    InterpreterVisitor v,
    Object? thisVal,
    Environment closureEnv,
    Object? a0,
    Object? a1,
    Object? a2,
  ) {
    final nbc = nativeBc;
    if (nbc != null) return nbc.invoke3(a0, a1, a2);
    final v0 = _hasParamChecks ? _checkParam(0, a0, closureEnv) : a0;
    final v1 = _hasParamChecks ? _checkParam(1, a1, closureEnv) : a1;
    final v2 = _hasParamChecks ? _checkParam(2, a2, closureEnv) : a2;
    final d = _depth;
    final frame = _acquireFrame();
    try {
      if (_outerEntries.isNotEmpty && !_loadOuters(frame, closureEnv, thisVal)) {
        _depth = d;
        throw const _BailoutException();
      }
      if (_hasDoubleParam) {
        frame[_paramSlots[0]] = (_paramIsDouble[0] && v0 is int)
            ? v0.toDouble()
            : v0;
        frame[_paramSlots[1]] = (_paramIsDouble[1] && v1 is int)
            ? v1.toDouble()
            : v1;
        frame[_paramSlots[2]] = (_paramIsDouble[2] && v2 is int)
            ? v2.toDouble()
            : v2;
      } else {
        frame[_paramSlots[0]] = v0;
        frame[_paramSlots[1]] = v1;
        frame[_paramSlots[2]] = v2;
      }
      final res = _runBody(v, frame, thisVal);
      _depth = d;
      return res;
    } catch (_) {
      _depth = d;
      rethrow;
    }
  }

  /// General N-arg invocation from a positional argument list.
  Object? invokeList(
    InterpreterVisitor v,
    Object? thisVal,
    Environment closureEnv,
    List<Object?> posArgs,
  ) {
    if (paramCount == 0) return invoke0(v, thisVal, closureEnv);
    if (paramCount == 1) return invoke1(v, thisVal, closureEnv, posArgs[0]);
    if (paramCount == 2) {
      return invoke2(v, thisVal, closureEnv, posArgs[0], posArgs[1]);
    }
    if (paramCount == 3) {
      return invoke3(
        v,
        thisVal,
        closureEnv,
        posArgs[0],
        posArgs[1],
        posArgs[2],
      );
    }
    final frame = _acquireFrame();
    try {
      if (_outerEntries.isNotEmpty && !_loadOuters(frame, closureEnv, thisVal)) {
        throw const _BailoutException();
      }
      for (var i = 0; i < paramCount; i++) {
        final checked = _hasParamChecks
            ? _checkParam(i, posArgs[i], closureEnv)
            : posArgs[i];
        frame[_paramSlots[i]] = (_paramIsDouble[i] && checked is int)
            ? checked.toDouble()
            : checked;
      }
      return _runBody(v, frame, thisVal);
    } finally {
      _releaseFrame();
    }
  }

  /// Entry point called from [InterpretedFunction.call] for external callers
  /// (uncompiled interpreter code, native `List.sort` / `List.forEach` /
  /// `Iterable.map/where/fold` callbacks, etc.).
  ///
  /// Returns [AstFastCompiler.kNotHandled] if a parameter check or dynamic edge
  /// case requires fallback to the full interpreter.
  Object? tryInvokeExternal(
    InterpreterVisitor v,
    InterpretedFunction fn,
    List<Object?> posArgs,
  ) {
    if (_deoptimized) return AstFastCompiler.kNotHandled;
    final prevVisitor = identical(D4.activeVisitor, v)
        ? v
        : D4.pushActiveVisitor(v);
    final pushedVisitor = !identical(prevVisitor, v);
    try {
      return invokeList(v, fn.boundThis, fn.closure, posArgs);
    } on _BailoutException {
      if (++_bodyBailouts >= 2) _deoptimized = true;
      return AstFastCompiler.kNotHandled;
    } catch (error) {
      final callStack = v.callStack;
      callStack.enter(_name ?? '<anonymous>');
      callStack.recordEscape(error);
      callStack.exit();
      rethrow;
    } finally {
      if (pushedVisitor) D4.popActiveVisitor(prevVisitor);
    }
  }
}

/// Compiled fast-path constructor for simple classes whose fields are all
/// initialized via `this.field` formal parameters (positional or named) with
/// an empty constructor body and no initializers (e.g. `_TreeNode(this.left,
/// this.right)`, `_OrderItem({required this.id, ...})`).
class CompiledSimpleCtor {
  final int fieldCount;
  final int posCount;
  final List<int> posFieldSlots;
  final List<bool> posIsDouble;
  final Map<String, int> namedFieldSlots;
  final Map<String, bool> namedIsDouble;
  final List<String> requiredNamedNames;

  const CompiledSimpleCtor({
    required this.fieldCount,
    required this.posCount,
    required this.posFieldSlots,
    required this.posIsDouble,
    required this.namedFieldSlots,
    required this.namedIsDouble,
    required this.requiredNamedNames,
  });

  /// Constructs a fast-slotted [InterpretedInstance] with zero `Environment`
  /// or `HashMap` allocation. Returns `null` if arguments don't match.
  InterpretedInstance? tryConstruct(
    InterpretedClass klass,
    List<Object?> posArgs,
    Map<String, Object?> namedArgs,
  ) {
    if (posArgs.length != posCount) return null;
    for (var i = 0; i < requiredNamedNames.length; i++) {
      if (!namedArgs.containsKey(requiredNamedNames[i])) return null;
    }
    final slots = List<Object?>.filled(fieldCount, null);
    for (var i = 0; i < posCount; i++) {
      final v = posArgs[i];
      slots[posFieldSlots[i]] = (posIsDouble[i] && v is int) ? v.toDouble() : v;
    }
    if (namedArgs.isNotEmpty) {
      for (final e in namedArgs.entries) {
        final slot = namedFieldSlots[e.key];
        if (slot == null) return null;
        final v = e.value;
        slots[slot] = (namedIsDouble[e.key]! && v is int) ? v.toDouble() : v;
      }
    }
    return InterpretedInstance.fastSlotted(klass, slots);
  }
}
