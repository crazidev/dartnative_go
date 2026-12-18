part of 'fast_compiler.dart';

/// Runtime artifact for a compiled multi-function / OOP native bytecode module
/// (with optional vtable for virtual method dispatch).
class NativeModuleFunction {
  final Object codePtr;
  final Object constsPtr;
  final Object? vtablePtr;
  final int vtableStride;
  final int vtableLen;
  final String? thisIntFieldName;
  final bool returnsVoid;

  // Monomorphic IC for optional `this` int field (e.g. `BinaryTreesBench.maxDepth`).
  InterpretedClass? _icKlass;
  int _icSlot = -1;

  NativeModuleFunction({
    required this.codePtr,
    required this.constsPtr,
    this.vtablePtr,
    this.vtableStride = 0,
    this.vtableLen = 0,
    this.thisIntFieldName,
    this.returnsVoid = false,
  });

  Object? invoke0(Object? thisVal) {
    int a0 = 0;
    final fn = thisIntFieldName;
    if (fn != null) {
      if (thisVal is! InterpretedInstance) throw const _BailoutException();
      final k = thisVal.klass;
      int slot;
      if (identical(k, _icKlass) && _icSlot >= 0) {
        slot = _icSlot;
      } else {
        final s = k.fastFieldSlotOf(fn);
        if (s == null) throw const _BailoutException();
        _icKlass = k;
        _icSlot = s;
        slot = s;
      }
      final v = thisVal.fastGetSlot(k, slot);
      if (v is! int) throw const _BailoutException();
      a0 = v;
    }
    final res = NativeVmFfi.execVtable(
      codePtr,
      constsPtr,
      vtablePtr,
      vtableStride,
      vtableLen,
      a0,
    );
    if (NativeVmFfi.lastError != 0) throw const _BailoutException();
    return returnsVoid ? null : res;
  }

  Object? tryInvoke0External(Object? thisVal) {
    try {
      return invoke0(thisVal);
    } on _BailoutException {
      return AstFastCompiler.kNotHandled;
    }
  }
}

enum _MTypeKind { int_, bool_, null_, listInt, listObj, obj }

class _MType {
  final _MTypeKind kind;
  final InterpretedClass? klass;

  const _MType._(this.kind, [this.klass]);
  static const int_ = _MType._(_MTypeKind.int_);
  static const bool_ = _MType._(_MTypeKind.bool_);
  static const null_ = _MType._(_MTypeKind.null_);
  static const listInt = _MType._(_MTypeKind.listInt);
  static _MType obj(InterpretedClass k) => _MType._(_MTypeKind.obj, k);
  static _MType listObj(InterpretedClass k) => _MType._(_MTypeKind.listObj, k);

  bool get isInt => kind == _MTypeKind.int_;
  bool get isBool => kind == _MTypeKind.bool_;
  bool get isObj => kind == _MTypeKind.obj;
  bool get isNull => kind == _MTypeKind.null_;
}

class _MLocal {
  final String name;
  final int reg;
  final _MType type;
  const _MLocal(this.name, this.reg, this.type);
}

class _MExpr {
  final int reg;
  final _MType type;
  final bool isTemp;
  const _MExpr(this.reg, this.type, this.isTemp);
}

class _MFieldDesc {
  final String name;
  final _MType type;
  final SExpression? init;
  const _MFieldDesc(this.name, this.type, this.init);
}

class _MClassInfo {
  final InterpretedClass klass;
  final int classId;
  final List<_MFieldDesc> fields;
  final Map<String, int> fieldIndex;
  int ctorFnIdx = -1;

  _MClassInfo(this.klass, this.classId, this.fields, this.fieldIndex);
}

class _MFnTask {
  final int fnIdx;
  final String debugName;
  final FunctionCode? code;
  final InterpretedClass? ownerClass;
  final Environment env;
  final bool isCtor;
  final _MClassInfo? ctorClass;
  final List<_MType> paramTypes;
  final List<String> paramNames;
  final _MType returnType;
  int entryPc = -1;
  bool compiled = false;

  _MFnTask({
    required this.fnIdx,
    required this.debugName,
    required this.code,
    required this.ownerClass,
    required this.env,
    required this.isCtor,
    this.ctorClass,
    required this.paramTypes,
    required this.paramNames,
    required this.returnType,
  });
}

class _MCallPatch {
  final int insWordPos;
  final int targetFnIdx;
  final int patchKind; // 0: full word = targetPc; 1: low16 = targetPc
  const _MCallPatch(this.insWordPos, this.targetFnIdx, this.patchKind);
}

class _MVirtSlot {
  final InterpretedClass baseClass;
  final String methodName;
  final int slot;
  final int argc; // excluding `this`
  final _MType returnType;
  final List<_MType> paramTypes;
  const _MVirtSlot(
    this.baseClass,
    this.methodName,
    this.slot,
    this.argc,
    this.returnType,
    this.paramTypes,
  );
}

/// Closed-world multi-function & OOP native module compiler.
///
/// Compiles a 0-arg entry method/function (or a 1-arg function specialized to a
/// specific closure / receiver class) together with all reachable top-level
/// functions, classes, constructors, static methods, and polymorphic virtual
/// methods into a single C++ VM bytecode + vtable module.
class _NativeModuleCompiler {
  final FunctionCode entryCode;
  final Environment entryEnv;
  final InterpretedClass? entryOwnerClass;

  // Optional 1-arg specialization (for closure or polymorphic receiver params).
  final String? boundParamName;
  final InterpretedFunction? boundClosureTarget;
  final InterpretedClass? boundReceiverClass;

  final List<int> _ins = <int>[];
  final List<int> _consts = <int>[];
  final Map<int, int> _constMap = <int, int>{};

  final List<_MClassInfo> _classes = <_MClassInfo>[];
  final Map<InterpretedClass, _MClassInfo> _classMap =
      <InterpretedClass, _MClassInfo>{};

  final List<_MFnTask> _fnTasks = <_MFnTask>[];
  final Map<Object, int> _fnIndexByKey = <Object, int>{};
  final List<_MCallPatch> _callPatches = <_MCallPatch>[];

  final List<_MVirtSlot> _virtSlots = <_MVirtSlot>[];
  final Map<String, _MVirtSlot> _virtSlotMap = <String, _MVirtSlot>{};
  // Map of (classId, vtableSlot) -> targetFnIdx
  final Map<int, int> _vtableEntries = <int, int>{};

  // Optional `this` int field on entry method (passed as reg 0).
  String? _entryThisIntField;

  // Per-function compilation state
  late _MFnTask _curFn;
  int _nextReg = 0;
  int _maxReg = 0;
  final List<Map<String, _MLocal>> _scopes = <Map<String, _MLocal>>[];
  final List<_NvLoop> _loops = <_NvLoop>[];
  final List<(int, int)> _stridePatches = <(int, int)>[]; // (wordPos, shift)

  _NativeModuleCompiler({
    required this.entryCode,
    required this.entryEnv,
    this.entryOwnerClass,
    this.boundParamName,
    this.boundClosureTarget,
    this.boundReceiverClass,
  });

  int _allocReg() {
    final r = _nextReg++;
    if (_nextReg > _maxReg) _maxReg = _nextReg;
    return r;
  }

  void _freeTemp(_MExpr e) {
    if (e.isTemp && e.reg == _nextReg - 1) _nextReg--;
  }

  int _addConst(int v) {
    final existing = _constMap[v];
    if (existing != null) return existing;
    final idx = _consts.length;
    _consts.add(v);
    _constMap[v] = idx;
    return idx;
  }

  void _pushScope() => _scopes.add(<String, _MLocal>{});
  void _popScope() => _scopes.removeLast();

  _MLocal? _lookup(String name) {
    for (var i = _scopes.length - 1; i >= 0; i--) {
      final hit = _scopes[i][name];
      if (hit != null) return hit;
    }
    return null;
  }

  _MLocal _declare(String name, _MType type) {
    final r = _allocReg();
    final loc = _MLocal(name, r, type);
    _scopes.last[name] = loc;
    return loc;
  }

  void _emit(int w) => _ins.add(w);

  int _emitJmpPlaceholder(int op, [int a = 0]) {
    final pos = _ins.length;
    _ins.add(_nEncABx(op, a, 0));
    return pos;
  }

  void _patchJmpABx(int pos, int target) {
    _ins[pos] = (_ins[pos] & 0xFFFF) | ((target & 0xFFFF) << 16);
  }

  int _emitCond2Placeholder(int op, int a, int b, [int c = 0]) {
    _ins.add(_nEncABC(op, a, b, c));
    final pos = _ins.length;
    _ins.add(0);
    return pos;
  }

  void _patchWord(int pos, int target) => _ins[pos] = target;

  Object? _safeEnvLookup(Environment env, String name) {
    try {
      return env.get(name);
    } catch (_) {
      return null;
    }
  }

  int? _tryResolveStaticConstInt(InterpretedClass? cls, String name) {
    InterpretedClass? cur = cls;
    while (cur != null) {
      if (cur.isStaticConstField(name)) {
        final cell = cur.staticCells[name];
        if (cell != null && cell.isConst) {
          final v = cell.read();
          if (v is int) return v;
        }
        if (cur.staticFields.containsKey(name)) {
          final v = cur.staticFields[name];
          if (v is int) return v;
        }
      }
      cur = cur.superclass;
    }
    return null;
  }

  _MType? _resolveTypeAnn(STypeAnnotation? t, Environment env) {
    if (t is! SNamedType || t.importPrefix != null) return null;
    final name = t.name?.name;
    if (name == null) return null;
    if (name == 'int') return _MType.int_;
    if (name == 'bool') return _MType.bool_;
    if (name == 'void') return _MType.int_;
    if (name == 'List') {
      final args = t.typeArguments?.arguments;
      if (args != null && args.length == 1 && args[0] is SNamedType) {
        final a = args[0] as SNamedType;
        final an = a.name?.name;
        if (an == 'int') return _MType.listInt;
        if (an != null) {
          final looked = _safeEnvLookup(env, an);
          if (looked is InterpretedClass) return _MType.listObj(looked);
        }
      }
      return null;
    }
    final looked = _safeEnvLookup(env, name);
    if (looked is InterpretedClass) return _MType.obj(looked);
    return null;
  }

  _MClassInfo? _ensureClass(InterpretedClass cls, Environment env) {
    final existing = _classMap[cls];
    if (existing != null) return existing;

    final chain = <InterpretedClass>[];
    InterpretedClass? cur = cls;
    while (cur != null) {
      chain.add(cur);
      cur = cur.superclass;
    }
    final fields = <_MFieldDesc>[];
    final fieldIndex = <String, int>{};
    for (var i = chain.length - 1; i >= 0; i--) {
      final c = chain[i];
      for (final decl in c.fieldDeclarations) {
        if (decl.isStatic) continue;
        final annType = _resolveTypeAnn(decl.fields?.type, env);
        for (final v in decl.fields?.variables ?? const <SVariableDeclaration>[]) {
          final fName = v.name?.name;
          if (fName == null) return null;
          _MType? ft = annType;
          if (ft == null && v.initializer is SIntegerLiteral) {
            ft = _MType.int_;
          }
          if (ft == null) return null;
          fieldIndex[fName] = fields.length;
          fields.add(_MFieldDesc(fName, ft, v.initializer));
        }
      }
    }
    final info = _MClassInfo(cls, _classes.length, fields, fieldIndex);
    _classes.add(info);
    _classMap[cls] = info;
    return info;
  }

  int? _enqueueCtor(_MClassInfo ci, Environment env) {
    if (ci.ctorFnIdx >= 0) return ci.ctorFnIdx;
    final ctor = ci.klass.findConstructor('');
    final pTypes = <_MType>[_MType.obj(ci.klass)];
    final pNames = <String>['this'];
    FunctionCode? ctorCode;
    if (ctor != null) {
      ctorCode = ctor.currentCode;
      final params = ctorCode.parameters?.parameters ?? const <SFormalParameter>[];
      for (final p in params) {
        if (!p.isRequiredPositional) return null;
        final pn = p.name?.name;
        if (pn == null) return null;
        _MType? pt;
        if (p is SFieldFormalParameter) {
          final fIdx = ci.fieldIndex[pn];
          if (fIdx == null) return null;
          pt = ci.fields[fIdx].type;
        } else if (p is SSuperFormalParameter) {
          final fIdx = ci.fieldIndex[pn];
          if (fIdx == null) return null;
          pt = ci.fields[fIdx].type;
        } else {
          pt = _resolveTypeAnn(p.type, env);
        }
        if (pt == null) return null;
        pTypes.add(pt);
        pNames.add(pn);
      }
    }
    final idx = _fnTasks.length;
    ci.ctorFnIdx = idx;
    _fnTasks.add(
      _MFnTask(
        fnIdx: idx,
        debugName: '${ci.klass.name}.new',
        code: ctorCode,
        ownerClass: ci.klass,
        env: env,
        isCtor: true,
        ctorClass: ci,
        paramTypes: pTypes,
        paramNames: pNames,
        returnType: _MType.obj(ci.klass),
      ),
    );
    return idx;
  }

  int? _enqueueMethod(
    InterpretedClass owner,
    String methodName,
    InterpretedFunction fn,
    Environment env, {
    required bool isStatic,
  }) {
    final key = (owner, methodName, isStatic);
    final existing = _fnIndexByKey[key];
    if (existing != null) return existing;

    final mc = fn.currentCode;
    if (mc.isAsync || mc.isGenerator || mc.isAbstract || mc.isGetter || mc.isSetter) {
      return null;
    }
    final pTypes = <_MType>[];
    final pNames = <String>[];
    if (!isStatic) {
      pTypes.add(_MType.obj(owner));
      pNames.add('this');
    }
    final params = mc.parameters?.parameters ?? const <SFormalParameter>[];
    for (final p in params) {
      if (!p.isRequiredPositional) return null;
      final pn = p.name?.name;
      final pt = _resolveTypeAnn(p.type, env);
      if (pn == null || pt == null) return null;
      pTypes.add(pt);
      pNames.add(pn);
    }
    final retType = _resolveReturnType(mc, env);
    if (retType == null) return null;

    final idx = _fnTasks.length;
    _fnIndexByKey[key] = idx;
    _fnTasks.add(
      _MFnTask(
        fnIdx: idx,
        debugName: '${owner.name}.$methodName',
        code: mc,
        ownerClass: owner,
        env: env,
        isCtor: false,
        paramTypes: pTypes,
        paramNames: pNames,
        returnType: retType,
      ),
    );
    return idx;
  }

  int? _enqueueTopLevelFn(InterpretedFunction fn) {
    final mc = fn.currentCode;
    final existing = _fnIndexByKey[mc];
    if (existing != null) return existing;
    if (mc.isAsync || mc.isGenerator || mc.isAbstract || mc.isGetter || mc.isSetter) {
      return null;
    }
    final pTypes = <_MType>[];
    final pNames = <String>[];
    final params = mc.parameters?.parameters ?? const <SFormalParameter>[];
    for (final p in params) {
      if (!p.isRequiredPositional) return null;
      final pn = p.name?.name;
      final pt = _resolveTypeAnn(p.type, fn.closure);
      if (pn == null || pt == null) return null;
      pTypes.add(pt);
      pNames.add(pn);
    }
    final retType = _resolveReturnType(mc, fn.closure);
    if (retType == null) return null;
    final idx = _fnTasks.length;
    _fnIndexByKey[mc] = idx;
    _fnTasks.add(
      _MFnTask(
        fnIdx: idx,
        debugName: mc.name ?? '<fn>',
        code: mc,
        ownerClass: null,
        env: fn.closure,
        isCtor: false,
        paramTypes: pTypes,
        paramNames: pNames,
        returnType: retType,
      ),
    );
    return idx;
  }

  _MType? _inferExprReturnType(SAstNode expr, Environment env) {
    if (expr is SParenthesizedExpression && expr.expression != null) {
      return _inferExprReturnType(expr.expression!, env);
    }
    if (expr is SConditionalExpression) {
      return (expr.thenExpression != null
              ? _inferExprReturnType(expr.thenExpression!, env)
              : null) ??
          (expr.elseExpression != null
              ? _inferExprReturnType(expr.elseExpression!, env)
              : null);
    }
    if (expr is SInstanceCreationExpression) {
      final tn = expr.constructorName?.type?.name?.name;
      if (tn != null) {
        final looked = _safeEnvLookup(env, tn);
        if (looked is InterpretedClass) return _MType.obj(looked);
      }
    }
    if (expr is SMethodInvocation && expr.target == null && expr.methodName != null) {
      final looked = _safeEnvLookup(env, expr.methodName!.name);
      if (looked is InterpretedClass) return _MType.obj(looked);
    }
    return null;
  }

  _MType? _resolveReturnType(FunctionCode mc, Environment env) {
    final rt = mc.declaredReturnType;
    if (rt == null) {
      final app = mc.declaredReturnTypeApplied;
      if (app == null) {
        final body = mc.body;
        if (body is SExpressionFunctionBody && body.expression != null) {
          final inferred = _inferExprReturnType(body.expression!, env);
          if (inferred != null) return inferred;
        }
        return _MType.int_;
      }
      final an = app.name.endsWith('?')
          ? app.name.substring(0, app.name.length - 1)
          : app.name;
      if (an == 'int' || an == 'void') return _MType.int_;
      if (an == 'bool') return _MType.bool_;
      final looked = _safeEnvLookup(env, an);
      if (looked is InterpretedClass) return _MType.obj(looked);
      return null;
    }
    if (rt is InterpretedClass) return _MType.obj(rt);
    final rawName = rt.name;
    final rn = rawName.endsWith('?')
        ? rawName.substring(0, rawName.length - 1)
        : rawName;
    if (rn == 'int' || rn == 'void') return _MType.int_;
    if (rn == 'bool') return _MType.bool_;
    final looked = _safeEnvLookup(env, rn);
    if (looked is InterpretedClass) return _MType.obj(looked);
    return null;
  }

  _MVirtSlot? _ensureVirtSlot(
    InterpretedClass baseClass,
    String methodName,
    int argc,
    Environment env,
  ) {
    final key = '${baseClass.name}::$methodName::$argc';
    final existing = _virtSlotMap[key];
    if (existing != null) return existing;

    final decl = baseClass.findInstanceMethod(methodName);
    if (decl == null) return null;
    final mc = decl.currentCode;
    final params = mc.parameters?.parameters ?? const <SFormalParameter>[];
    if (params.length != argc) return null;
    final pTypes = <_MType>[];
    for (final p in params) {
      final pt = _resolveTypeAnn(p.type, env);
      if (pt == null) return null;
      pTypes.add(pt);
    }
    final retType = _resolveReturnType(mc, env);
    if (retType == null) return null;

    final slot = _MVirtSlot(
      baseClass,
      methodName,
      _virtSlots.length,
      argc,
      retType,
      pTypes,
    );
    _virtSlots.add(slot);
    _virtSlotMap[key] = slot;
    return slot;
  }

  NativeModuleFunction? compile() {
    if (!NativeVmFfi.isAvailable) return null;
    if (entryCode.isAsync ||
        entryCode.isGenerator ||
        entryCode.isAsyncGenerator ||
        entryCode.isAbstract ||
        entryCode.isInitializer ||
        entryCode.isGetter ||
        entryCode.isSetter) {
      return null;
    }
    if (entryCode.typeParameterNames.isNotEmpty) return null;
    final retTag = _computeReturnTypeTag(entryCode.declaredReturnType);
    final returnsVoid = entryCode.declaredReturnType?.name == 'void';
    if (retTag != _kTypeInt && retTag != _kTypeAny && !returnsVoid) return null;

    // Entry function is always task 0 at pc = 0!
    _fnTasks.add(
      _MFnTask(
        fnIdx: 0,
        debugName: entryCode.name ?? '<entry>',
        code: entryCode,
        ownerClass: entryOwnerClass,
        env: entryEnv,
        isCtor: false,
        paramTypes: const <_MType>[],
        paramNames: const <String>[],
        returnType: _MType.int_,
      ),
    );

    // Fixpoint worklist: compile functions + discover concrete subclasses for vtable.
    var progress = true;
    while (progress) {
      progress = false;
      for (var i = 0; i < _fnTasks.length; i++) {
        final task = _fnTasks[i];
        if (!task.compiled) {
          task.compiled = true;
          progress = true;
          if (!_compileTask(task)) return null;
        }
      }
      // Populate vtable entries for every concrete class matching a virtual slot.
      for (final vs in _virtSlots) {
        for (final ci in _classes) {
          if (ci.klass.isAbstract) continue;
          if (!ci.klass.isSubtypeOf(vs.baseClass)) continue;
          final vKey = ci.classId * 1024 + vs.slot;
          if (_vtableEntries.containsKey(vKey)) continue;
          final impl = ci.klass.findInstanceMethod(vs.methodName);
          if (impl == null) return null;
          final fnIdx = _enqueueMethod(
            ci.klass,
            vs.methodName,
            impl,
            entryEnv,
            isStatic: false,
          );
          if (fnIdx == null) return null;
          _vtableEntries[vKey] = fnIdx;
          progress = true;
        }
      }
    }

    if (_ins.length > 65000) return null;

    // Patch all call targets!
    for (final p in _callPatches) {
      final targetPc = _fnTasks[p.targetFnIdx].entryPc;
      if (targetPc < 0) return null;
      if (p.patchKind == 0) {
        _ins[p.insWordPos] = targetPc;
      } else {
        _ins[p.insWordPos] = (_ins[p.insWordPos] & 0xFFFF0000) | (targetPc & 0xFFFF);
      }
    }

    // Build flat vtable if any virtual slots were used.
    Object? vtablePtr;
    int vtableStride = 0;
    int vtableLen = 0;
    if (_virtSlots.isNotEmpty) {
      vtableStride = _virtSlots.length;
      vtableLen = _classes.length * vtableStride;
      final vt = Uint32List(vtableLen);
      for (final e in _vtableEntries.entries) {
        final classId = e.key ~/ 1024;
        final slot = e.key % 1024;
        vt[classId * vtableStride + slot] = _fnTasks[e.value].entryPc;
      }
      vtablePtr = NativeVmFfi.allocU32(vt);
      if (vtablePtr == null) return null;
    }

    final codePtr = NativeVmFfi.allocCode(Uint32List.fromList(_ins));
    final constsPtr = NativeVmFfi.allocI64(Int64List.fromList(_consts));
    if (codePtr == null || constsPtr == null) return null;

    return NativeModuleFunction(
      codePtr: codePtr,
      constsPtr: constsPtr,
      vtablePtr: vtablePtr,
      vtableStride: vtableStride,
      vtableLen: vtableLen,
      thisIntFieldName: _entryThisIntField,
      returnsVoid: returnsVoid,
    );
  }

  bool _compileTask(_MFnTask task) {
    _curFn = task;
    task.entryPc = _ins.length;
    _nextReg = 0;
    _maxReg = 0;
    _scopes.clear();
    _loops.clear();
    _stridePatches.clear();

    _pushScope();
    if (task.fnIdx == 0) {
      // Reserve reg 0 for optional entry `this` int field.
      _allocReg();
    } else {
      for (var i = 0; i < task.paramNames.length; i++) {
        _declare(task.paramNames[i], task.paramTypes[i]);
      }
    }

    if (task.isCtor) {
      if (!_compileCtorBody(task)) return false;
    } else {
      final mc = task.code!;
      final body = mc.body;
      if (body is SExpressionFunctionBody && body.expression != null) {
        final r = _compileExpr(body.expression!);
        if (r == null) return false;
        _emit(_nEncABC(_nopRet, r.reg, 0, 0));
        _freeTemp(r);
      } else if (body is SBlockFunctionBody && body.block != null) {
        if (!_compileStmt(body.block!)) return false;
        if (_ins.isEmpty ||
            ((_ins.last & 0xFF) != _nopRet &&
                (_ins.last & 0xFF) != _nopRetVoid)) {
          _emit(_nEncABC(_nopRetVoid, 0, 0, 0));
        }
      } else {
        return false;
      }
    }

    _popScope();
    if (_maxReg > 240) return null == true; // false

    // Patch all call strides inside this function with `_maxReg`!
    final stride = _maxReg;
    for (final (wordPos, shift) in _stridePatches) {
      if (shift == -1) {
        _ins[wordPos] = stride;
      } else {
        final mask = ~(0xFF << shift);
        _ins[wordPos] = (_ins[wordPos] & mask) | ((stride & 0xFF) << shift);
      }
    }
    return true;
  }

  bool _compileCtorBody(_MFnTask task) {
    final ci = task.ctorClass!;
    const thisReg = 0;
    // 1. Run default field initializers (objects start zero-filled, so skip literal 0 / null).
    for (var i = 0; i < ci.fields.length; i++) {
      final init = ci.fields[i].init;
      if (init == null || init is SNullLiteral) continue;
      if (init is SIntegerLiteral && init.value == 0) continue;
      final r = _compileExpr(init);
      if (r == null) return false;
      _emit(_nEncABC(_nopObjSet, thisReg, i, r.reg));
      _freeTemp(r);
    }
    // 2. Bind `this.field` and `super.field` parameters.
    final mc = task.code;
    if (mc != null) {
      final params = mc.parameters?.parameters ?? const <SFormalParameter>[];
      for (var i = 0; i < params.length; i++) {
        final p = params[i];
        if (p is SFieldFormalParameter || p is SSuperFormalParameter) {
          final pn = p.name?.name;
          final fIdx = pn != null ? ci.fieldIndex[pn] : null;
          if (fIdx == null) return false;
          _emit(_nEncABC(_nopObjSet, thisReg, fIdx, i + 1));
        }
      }
      // 3. Constructor initializer list (`: state = ...`).
      for (final init in mc.constructorInitializers ?? const <SAstNode>[]) {
        if (init is SConstructorFieldInitializer) {
          final fn = init.fieldName?.name;
          final fIdx = fn != null ? ci.fieldIndex[fn] : null;
          if (fIdx == null || init.expression == null) return false;
          final r = _compileExpr(init.expression!);
          if (r == null) return false;
          _emit(_nEncABC(_nopObjSet, thisReg, fIdx, r.reg));
          _freeTemp(r);
        } else {
          return false;
        }
      }
      // 4. Constructor block body if present.
      final body = mc.body;
      if (body is SBlockFunctionBody && body.block != null) {
        if (!_compileStmt(body.block!)) return false;
      } else if (body != null && body is! SEmptyFunctionBody) {
        return false;
      }
    }
    _emit(_nEncABC(_nopRet, thisReg, 0, 0));
    return true;
  }

  // -------------------------------------------------------------------------
  // Statements
  // -------------------------------------------------------------------------

  bool _compileStmt(SAstNode node) {
    if (node is SBlock) {
      _pushScope();
      for (final s in node.statements) {
        if (!_compileStmt(s)) {
          _popScope();
          return false;
        }
      }
      _popScope();
      return true;
    }
    if (node is SEmptyStatement) return true;
    if (node is SExpressionStatement && node.expression != null) {
      return _compileExprAsStmt(node.expression!);
    }
    if (node is SVariableDeclarationStatement) {
      final dl = node.variables;
      if (dl == null || dl.isLate || dl.isConst) return false;
      final annType = _resolveTypeAnn(dl.type, _curFn.env);
      for (final v in dl.variables) {
        final name = v.name?.name;
        if (name == null) return false;
        final init = v.initializer;
        if (init == null) {
          if (annType == null) return false;
          final loc = _declare(name, annType);
          _emit(_nEncAsBx(_nopLoadImm, loc.reg, 0));
          continue;
        }
        final res = _compileExpr(init);
        if (res == null) return false;
        final eff = annType ?? (res.type.isNull ? null : res.type);
        if (eff == null) return false;
        final loc = _declare(name, eff);
        if (res.reg != loc.reg) _emit(_nEncABC(_nopMov, loc.reg, res.reg, 0));
        _freeTemp(res);
      }
      return true;
    }
    if (node is SReturnStatement) {
      final expr = node.expression;
      if (expr == null) {
        _emit(_nEncABC(_nopRetVoid, 0, 0, 0));
        return true;
      }
      final r = _compileExpr(expr);
      if (r == null) return false;
      _emit(_nEncABC(_nopRet, r.reg, 0, 0));
      _freeTemp(r);
      return true;
    }
    if (node is SIfStatement &&
        node.condition != null &&
        node.thenStatement != null) {
      final jFalse = _compileBranchIfFalse(node.condition!);
      if (jFalse == null) return false;
      if (!_compileStmt(node.thenStatement!)) return false;
      if (node.elseStatement != null) {
        final jEnd = _emitJmpPlaceholder(_nopJmp);
        jFalse(_ins.length);
        if (!_compileStmt(node.elseStatement!)) return false;
        _patchJmpABx(jEnd, _ins.length);
      } else {
        jFalse(_ins.length);
      }
      return true;
    }
    if (node is SWhileStatement && node.condition != null && node.body != null) {
      final loopStart = _ins.length;
      final loop = _NvLoop();
      _loops.add(loop);
      final jExit = _compileBranchIfFalse(node.condition!);
      if (jExit == null) {
        _loops.removeLast();
        return false;
      }
      if (!_compileStmt(node.body!)) {
        _loops.removeLast();
        return false;
      }
      for (final p in loop.continuePatches) {
        _patchJmpABx(p, loopStart);
      }
      _emit(_nEncABx(_nopJmp, 0, loopStart));
      final exitPc = _ins.length;
      jExit(exitPc);
      for (final p in loop.breakPatches) {
        _patchJmpABx(p, exitPc);
      }
      _loops.removeLast();
      return true;
    }
    if (node is SForStatement) return _compileForStmt(node);
    if (node is SBreakStatement && node.label == null && _loops.isNotEmpty) {
      _loops.last.breakPatches.add(_emitJmpPlaceholder(_nopJmp));
      return true;
    }
    if (node is SContinueStatement && node.label == null && _loops.isNotEmpty) {
      _loops.last.continuePatches.add(_emitJmpPlaceholder(_nopJmp));
      return true;
    }
    return false;
  }

  bool _compileForStmt(SForStatement node) {
    final parts = node.forLoopParts;
    final body = node.body;
    if (parts is! SForPartsWithDeclarations || body == null) return false;
    final dl = parts.variables;
    if (dl == null || dl.isLate || dl.isConst || dl.variables.length != 1) {
      return false;
    }
    _pushScope();
    final d = dl.variables[0];
    final name = d.name?.name;
    if (name == null || d.initializer == null) {
      _popScope();
      return false;
    }
    final initRes = _compileExpr(d.initializer!);
    if (initRes == null || !initRes.type.isInt) {
      _popScope();
      return false;
    }
    final loc = _declare(name, _MType.int_);
    if (initRes.reg != loc.reg) _emit(_nEncABC(_nopMov, loc.reg, initRes.reg, 0));
    _freeTemp(initRes);

    final loopStart = _ins.length;
    final loop = _NvLoop();
    _loops.add(loop);

    void Function(int)? jExit;
    if (parts.condition != null) {
      jExit = _compileBranchIfFalse(parts.condition!);
      if (jExit == null) {
        _loops.removeLast();
        _popScope();
        return false;
      }
    }
    if (!_compileStmt(body)) {
      _loops.removeLast();
      _popScope();
      return false;
    }
    final updPc = _ins.length;
    for (final p in loop.continuePatches) {
      _patchJmpABx(p, updPc);
    }
    for (final u in parts.updaters) {
      if (!_compileExprAsStmt(u)) {
        _loops.removeLast();
        _popScope();
        return false;
      }
    }
    _emit(_nEncABx(_nopJmp, 0, loopStart));
    final exitPc = _ins.length;
    jExit?.call(exitPc);
    for (final p in loop.breakPatches) {
      _patchJmpABx(p, exitPc);
    }
    _loops.removeLast();
    _popScope();
    return true;
  }

  // -------------------------------------------------------------------------
  // Conditional branches (supports &&, ||, null checks, bool expressions)
  // -------------------------------------------------------------------------

  void Function(int target)? _compileBranchIfFalse(SAstNode cond) {
    if (cond is SParenthesizedExpression && cond.expression != null) {
      return _compileBranchIfFalse(cond.expression!);
    }
    if (cond is SBinaryExpression &&
        cond.leftOperand != null &&
        cond.rightOperand != null) {
      final op = cond.operator;
      if (op == '&&') {
        final p1 = _compileBranchIfFalse(cond.leftOperand!);
        if (p1 == null) return null;
        final p2 = _compileBranchIfFalse(cond.rightOperand!);
        if (p2 == null) return null;
        return (t) {
          p1(t);
          p2(t);
        };
      }
      if (op == '||') {
        final p1True = _compileBranchIfTrue(cond.leftOperand!);
        if (p1True == null) return null;
        final p2False = _compileBranchIfFalse(cond.rightOperand!);
        if (p2False == null) return null;
        p1True(_ins.length);
        return p2False;
      }
      if (op == '<' || op == '<=' || op == '>' || op == '>=' || op == '==' || op == '!=') {
        if ((op == '==' || op == '!=') && cond.rightOperand is SNullLiteral) {
          final l = _compileExpr(cond.leftOperand!);
          if (l == null) return null;
          final p = _emitCond2Placeholder(
            op == '==' ? _nopJneImm : _nopJeqImm,
            l.reg,
            128, // 0 + 128
          );
          _freeTemp(l);
          return (t) => _patchWord(p, t);
        }
        final l = _compileExpr(cond.leftOperand!);
        if (l == null) return null;
        if (cond.rightOperand is SIntegerLiteral &&
            (cond.rightOperand as SIntegerLiteral).value != null) {
          final imm = (cond.rightOperand as SIntegerLiteral).value!;
          if (imm >= -128 && imm <= 127) {
            final inv = switch (op) {
              '<' => _nopJgeImm,
              '<=' => _nopJgtImm,
              '>' => _nopJleImm,
              '>=' => _nopJltImm,
              '==' => _nopJneImm,
              _ => _nopJeqImm,
            };
            final p = _emitCond2Placeholder(inv, l.reg, imm + 128);
            _freeTemp(l);
            return (t) => _patchWord(p, t);
          }
        }
        final r = _compileExpr(cond.rightOperand!);
        if (r == null) return null;
        final inv = switch (op) {
          '<' => _nopJge,
          '<=' => _nopJgt,
          '>' => _nopJle,
          '>=' => _nopJlt,
          '==' => _nopJne,
          _ => _nopJeq,
        };
        final p = _emitCond2Placeholder(inv, l.reg, r.reg);
        _freeTemp(r);
        _freeTemp(l);
        return (t) => _patchWord(p, t);
      }
    }
    // General bool expression (e.g. `currentTcb!.isHeldOrSuspended()`)
    final r = _compileExpr(cond);
    if (r == null) return null;
    final p = _emitCond2Placeholder(_nopJeqImm, r.reg, 128);
    _freeTemp(r);
    return (t) => _patchWord(p, t);
  }

  void Function(int target)? _compileBranchIfTrue(SAstNode cond) {
    if (cond is SParenthesizedExpression && cond.expression != null) {
      return _compileBranchIfTrue(cond.expression!);
    }
    if (cond is SBinaryExpression &&
        cond.leftOperand != null &&
        cond.rightOperand != null) {
      final op = cond.operator;
      if (op == '<' || op == '<=' || op == '>' || op == '>=' || op == '==' || op == '!=') {
        if ((op == '==' || op == '!=') && cond.rightOperand is SNullLiteral) {
          final l = _compileExpr(cond.leftOperand!);
          if (l == null) return null;
          final p = _emitCond2Placeholder(
            op == '==' ? _nopJeqImm : _nopJneImm,
            l.reg,
            128,
          );
          _freeTemp(l);
          return (t) => _patchWord(p, t);
        }
        final l = _compileExpr(cond.leftOperand!);
        if (l == null) return null;
        if (cond.rightOperand is SIntegerLiteral &&
            (cond.rightOperand as SIntegerLiteral).value != null) {
          final imm = (cond.rightOperand as SIntegerLiteral).value!;
          if (imm >= -128 && imm <= 127) {
            final j = switch (op) {
              '<' => _nopJltImm,
              '<=' => _nopJleImm,
              '>' => _nopJgtImm,
              '>=' => _nopJgeImm,
              '==' => _nopJeqImm,
              _ => _nopJneImm,
            };
            final p = _emitCond2Placeholder(j, l.reg, imm + 128);
            _freeTemp(l);
            return (t) => _patchWord(p, t);
          }
        }
        final r = _compileExpr(cond.rightOperand!);
        if (r == null) return null;
        final j = switch (op) {
          '<' => _nopJlt,
          '<=' => _nopJle,
          '>' => _nopJgt,
          '>=' => _nopJge,
          '==' => _nopJeq,
          _ => _nopJne,
        };
        final p = _emitCond2Placeholder(j, l.reg, r.reg);
        _freeTemp(r);
        _freeTemp(l);
        return (t) => _patchWord(p, t);
      }
    }
    final r = _compileExpr(cond);
    if (r == null) return null;
    final p = _emitCond2Placeholder(_nopJneImm, r.reg, 128);
    _freeTemp(r);
    return (t) => _patchWord(p, t);
  }

  // -------------------------------------------------------------------------
  // Expressions
  // -------------------------------------------------------------------------

  bool _compileExprAsStmt(SAstNode expr) {
    if (expr is SThrowExpression) {
      _emit(_nEncABC(_nopBailout, 0, 0, 0));
      return true;
    }
    if ((expr is SPostfixExpression || expr is SPrefixExpression) &&
        ((expr is SPostfixExpression && (expr.operator == '++' || expr.operator == '--')) ||
            (expr is SPrefixExpression && (expr.operator == '++' || expr.operator == '--')))) {
      final op = expr is SPostfixExpression
          ? expr.operator
          : (expr as SPrefixExpression).operator;
      final opnd = expr is SPostfixExpression
          ? expr.operand
          : (expr as SPrefixExpression).operand;
      final delta = op == '++' ? 1 : -1;
      if (opnd is SSimpleIdentifier) {
        final loc = _lookup(opnd.name);
        if (loc != null && loc.type.isInt) {
          _emit(_nEncAsBx(_nopInc, loc.reg, delta));
          return true;
        }
        // `this` int field increment/decrement!
        final thisLoc = _lookup('this');
        if (thisLoc != null && thisLoc.type.isObj) {
          final ci = _ensureClass(thisLoc.type.klass!, _curFn.env);
          final fIdx = ci?.fieldIndex[opnd.name];
          if (fIdx != null && ci!.fields[fIdx].type.isInt) {
            final tmp = _allocReg();
            _emit(_nEncABC(_nopObjGet, tmp, thisLoc.reg, fIdx));
            _emit(_nEncAsBx(_nopInc, tmp, delta));
            _emit(_nEncABC(_nopObjSet, thisLoc.reg, fIdx, tmp));
            _nextReg--;
            return true;
          }
        }
      }
      return false;
    }
    if (expr is SAssignmentExpression) return _compileAssignment(expr) != null;
    if (expr is SMethodInvocation) {
      return _compileMethodInvocation(expr, needResult: false) != null;
    }
    final r = _compileExpr(expr);
    if (r == null) return false;
    _freeTemp(r);
    return true;
  }

  _MExpr? _compileExpr(SAstNode node) {
    if (node is SParenthesizedExpression && node.expression != null) {
      return _compileExpr(node.expression!);
    }
    if (node is SPostfixExpression && node.operator == '!' && node.operand != null) {
      return _compileExpr(node.operand!);
    }
    if (node is SThrowExpression) {
      _emit(_nEncABC(_nopBailout, 0, 0, 0));
      return const _MExpr(0, _MType.int_, false);
    }
    if (node is SNullLiteral) {
      final r = _allocReg();
      _emit(_nEncAsBx(_nopLoadImm, r, 0));
      return _MExpr(r, _MType.null_, true);
    }
    if (node is SThisExpression) {
      final loc = _lookup('this');
      if (loc == null) return null;
      return _MExpr(loc.reg, loc.type, false);
    }
    if (node is SIntegerLiteral && node.value != null) {
      return _emitLoadInt(node.value!);
    }
    if (node is SBooleanLiteral) {
      final r = _allocReg();
      _emit(_nEncAsBx(_nopLoadImm, r, node.value ? 1 : 0));
      return _MExpr(r, _MType.bool_, true);
    }
    if (node is SSimpleIdentifier) {
      final name = node.name;
      final loc = _lookup(name);
      if (loc != null) return _MExpr(loc.reg, loc.type, false);
      // `this` field inside compiled class method/ctor
      final thisLoc = _lookup('this');
      if (thisLoc != null && thisLoc.type.isObj) {
        final ci = _ensureClass(thisLoc.type.klass!, _curFn.env);
        final fIdx = ci?.fieldIndex[name];
        if (fIdx != null) {
          final dst = _allocReg();
          _emit(_nEncABC(_nopObjGet, dst, thisLoc.reg, fIdx));
          return _MExpr(dst, ci!.fields[fIdx].type, true);
        }
      }
      // Static const int on owner class
      final sc = _tryResolveStaticConstInt(_curFn.ownerClass, name);
      if (sc != null) return _emitLoadInt(sc);
      // Entry `this` int field (e.g. `BinaryTreesBench.maxDepth`)
      if (_curFn.fnIdx == 0 && entryOwnerClass != null) {
        if (_entryThisIntField == name) {
          return const _MExpr(0, _MType.int_, false);
        }
        if (_entryThisIntField == null &&
            entryOwnerClass!.fastFieldSlotOf(name) != null &&
            !entryOwnerClass!.doubleFieldNames.contains(name)) {
          _entryThisIntField = name;
          return const _MExpr(0, _MType.int_, false);
        }
      }
      // Top-level const int in environment (e.g. `_callsSyncLimit`)
      final envVal = _safeEnvLookup(_curFn.env, name);
      if (envVal is int) return _emitLoadInt(envVal);
      return null;
    }
    if (node is SPrefixedIdentifier && node.prefix != null && node.identifier != null) {
      return _compilePropertyRead(node.prefix!, node.identifier!.name);
    }
    if (node is SPropertyAccess &&
        node.operator != '?.' &&
        node.target != null &&
        node.propertyName != null) {
      return _compilePropertyRead(node.target!, node.propertyName!.name);
    }
    if (node is SConditionalExpression &&
        node.condition != null &&
        node.thenExpression != null &&
        node.elseExpression != null) {
      final jFalse = _compileBranchIfFalse(node.condition!);
      if (jFalse == null) return null;
      final dst = _allocReg();
      final tRes = _compileExpr(node.thenExpression!);
      if (tRes == null) return null;
      _emit(_nEncABC(_nopMov, dst, tRes.reg, 0));
      _freeTemp(tRes);
      final jEnd = _emitJmpPlaceholder(_nopJmp);
      jFalse(_ins.length);
      final eRes = _compileExpr(node.elseExpression!);
      if (eRes == null) return null;
      _emit(_nEncABC(_nopMov, dst, eRes.reg, 0));
      _freeTemp(eRes);
      _patchJmpABx(jEnd, _ins.length);
      final resType = tRes.type.isNull ? eRes.type : tRes.type;
      return _MExpr(dst, resType, true);
    }
    if (node is SPrefixExpression && node.operand != null) {
      final inner = _compileExpr(node.operand!);
      if (inner == null || !inner.type.isInt) return null;
      if (node.operator == '-') {
        final dst = _allocReg();
        _emit(_nEncABC(_nopNeg, dst, inner.reg, 0));
        _freeTemp(inner);
        return _MExpr(dst, _MType.int_, true);
      }
      if (node.operator == '~') {
        final dst = _allocReg();
        _emit(_nEncABC(_nopBitNot, dst, inner.reg, 0));
        _freeTemp(inner);
        return _MExpr(dst, _MType.int_, true);
      }
      return null;
    }
    if (node is SIndexExpression &&
        !node.isNullAware &&
        node.target != null &&
        node.index != null) {
      final t = _compileExpr(node.target!);
      if (t == null) return null;
      final ix = _compileExpr(node.index!);
      if (ix == null || !ix.type.isInt) return null;
      if (t.type.kind == _MTypeKind.listInt) {
        final dst = _allocReg();
        _emit(_nEncABC(_nopI64Get, dst, t.reg, ix.reg));
        _freeTemp(ix);
        _freeTemp(t);
        return _MExpr(dst, _MType.int_, true);
      }
      if (t.type.kind == _MTypeKind.listObj) {
        final dst = _allocReg();
        _emit(_nEncABC(_nopI64Get, dst, t.reg, ix.reg));
        _freeTemp(ix);
        _freeTemp(t);
        return _MExpr(dst, _MType.obj(t.type.klass!), true);
      }
      return null;
    }
    if (node is SBinaryExpression &&
        node.leftOperand != null &&
        node.rightOperand != null) {
      final op = node.operator;
      // Boolean expression yielding 0/1 in a register (e.g. `return (a & 4) != 0 || a == 2;`)
      if (op == '<' ||
          op == '<=' ||
          op == '>' ||
          op == '>=' ||
          op == '==' ||
          op == '!=' ||
          op == '&&' ||
          op == '||') {
        final dst = _allocReg();
        final jFalse = _compileBranchIfFalse(node);
        if (jFalse == null) return null;
        _emit(_nEncAsBx(_nopLoadImm, dst, 1));
        final jEnd = _emitJmpPlaceholder(_nopJmp);
        jFalse(_ins.length);
        _emit(_nEncAsBx(_nopLoadImm, dst, 0));
        _patchJmpABx(jEnd, _ins.length);
        return _MExpr(dst, _MType.bool_, true);
      }
      final l = _compileExpr(node.leftOperand!);
      if (l == null || !l.type.isInt) return null;
      if (node.rightOperand is SIntegerLiteral &&
          (node.rightOperand as SIntegerLiteral).value != null) {
        final imm = (node.rightOperand as SIntegerLiteral).value!;
        if ((op == '+' || op == '-' || op == '*') && imm >= -128 && imm <= 127) {
          final dst = _allocReg();
          final nOp = op == '+'
              ? _nopAddImm
              : (op == '-' ? _nopSubImm : _nopMulImm);
          _emit(_nEncABC(nOp, dst, l.reg, imm + 128));
          _freeTemp(l);
          return _MExpr(dst, _MType.int_, true);
        }
        if ((op == '>>' || op == '<<') && imm >= 0 && imm <= 63) {
          final dst = _allocReg();
          _emit(_nEncABC(op == '>>' ? _nopShrImm : _nopShlImm, dst, l.reg, imm));
          _freeTemp(l);
          return _MExpr(dst, _MType.int_, true);
        }
        if (op == '&') {
          final ci = _addConst(imm);
          if (ci < 256) {
            final dst = _allocReg();
            _emit(_nEncABC(_nopAndConst, dst, l.reg, ci));
            _freeTemp(l);
            return _MExpr(dst, _MType.int_, true);
          }
        }
      }
      final r = _compileExpr(node.rightOperand!);
      if (r == null || !r.type.isInt) return null;
      final nOp = switch (op) {
        '+' => _nopAdd,
        '-' => _nopSub,
        '*' => _nopMul,
        '~/' => _nopTdiv,
        '%' => _nopMod,
        '&' => _nopAnd,
        '|' => _nopOr,
        '^' => _nopXor,
        '<<' => _nopShl,
        '>>' => _nopShr,
        '>>>' => _nopUshr,
        _ => -1,
      };
      if (nOp < 0) return null;
      final dst = _allocReg();
      _emit(_nEncABC(nOp, dst, l.reg, r.reg));
      _freeTemp(r);
      _freeTemp(l);
      return _MExpr(dst, _MType.int_, true);
    }
    if (node is SAssignmentExpression) return _compileAssignment(node);
    if (node is SMethodInvocation) {
      return _compileMethodInvocation(node, needResult: true);
    }
    if (node is SInstanceCreationExpression) {
      return _compileInstanceCreation(node);
    }
    return null;
  }

  _MExpr _emitLoadInt(int v) {
    final r = _allocReg();
    if (v >= -32768 && v <= 32767) {
      _emit(_nEncAsBx(_nopLoadImm, r, v));
    } else {
      _emit(_nEncABx(_nopLoadConst, r, _addConst(v)));
    }
    return _MExpr(r, _MType.int_, true);
  }

  _MExpr? _compilePropertyRead(SAstNode targetNode, String propName) {
    // `ClassName.staticConstInt`
    if (targetNode is SSimpleIdentifier && _lookup(targetNode.name) == null) {
      final looked = _safeEnvLookup(_curFn.env, targetNode.name);
      if (looked is InterpretedClass) {
        final sc = _tryResolveStaticConstInt(looked, propName);
        if (sc != null) return _emitLoadInt(sc);
      }
    }
    final t = _compileExpr(targetNode);
    if (t == null || !t.type.isObj) return null;
    final ci = _ensureClass(t.type.klass!, _curFn.env);
    final fIdx = ci?.fieldIndex[propName];
    if (fIdx == null) return null;
    final dst = _allocReg();
    _emit(_nEncABC(_nopObjGet, dst, t.reg, fIdx));
    _freeTemp(t);
    return _MExpr(dst, ci!.fields[fIdx].type, true);
  }

  _MExpr? _compileAssignment(SAssignmentExpression node) {
    final lhs = node.leftHandSide;
    final rhs = node.rightHandSide;
    final op = node.operator;
    if (lhs == null || rhs == null) return null;

    if (lhs is SSimpleIdentifier) {
      final loc = _lookup(lhs.name);
      if (loc != null) {
        final rv = _compileExpr(rhs);
        if (rv == null) return null;
        if (op == '=') {
          if (rv.reg != loc.reg) _emit(_nEncABC(_nopMov, loc.reg, rv.reg, 0));
        } else {
          final aOp = _compoundOp(op);
          if (aOp < 0) return null;
          _emit(_nEncABC(aOp, loc.reg, loc.reg, rv.reg));
        }
        _freeTemp(rv);
        return _MExpr(loc.reg, loc.type, false);
      }
      // `this` field assignment
      final thisLoc = _lookup('this');
      if (thisLoc != null && thisLoc.type.isObj) {
        final ci = _ensureClass(thisLoc.type.klass!, _curFn.env);
        final fIdx = ci?.fieldIndex[lhs.name];
        if (fIdx != null) {
          final rv = _compileExpr(rhs);
          if (rv == null) return null;
          if (op == '=') {
            _emit(_nEncABC(_nopObjSet, thisLoc.reg, fIdx, rv.reg));
            return rv;
          } else {
            final aOp = _compoundOp(op);
            if (aOp < 0) return null;
            final tmp = _allocReg();
            _emit(_nEncABC(_nopObjGet, tmp, thisLoc.reg, fIdx));
            _emit(_nEncABC(aOp, tmp, tmp, rv.reg));
            _emit(_nEncABC(_nopObjSet, thisLoc.reg, fIdx, tmp));
            _freeTemp(rv);
            return _MExpr(tmp, ci!.fields[fIdx].type, true);
          }
        }
      }
      return null;
    }

    // `obj.field = val` (SPrefixedIdentifier or SPropertyAccess)
    SAstNode? objNode;
    String? fName;
    if (lhs is SPrefixedIdentifier && lhs.prefix != null && lhs.identifier != null) {
      objNode = lhs.prefix;
      fName = lhs.identifier!.name;
    } else if (lhs is SPropertyAccess &&
        lhs.operator != '?.' &&
        lhs.target != null &&
        lhs.propertyName != null) {
      objNode = lhs.target;
      fName = lhs.propertyName!.name;
    }
    if (objNode != null && fName != null && op == '=') {
      final obj = _compileExpr(objNode);
      if (obj == null || !obj.type.isObj) return null;
      final ci = _ensureClass(obj.type.klass!, _curFn.env);
      final fIdx = ci?.fieldIndex[fName];
      if (fIdx == null) return null;
      final rv = _compileExpr(rhs);
      if (rv == null) return null;
      _emit(_nEncABC(_nopObjSet, obj.reg, fIdx, rv.reg));
      _freeTemp(rv);
      _freeTemp(obj);
      return _MExpr(0, ci!.fields[fIdx].type, false);
    }

    // `arr[i] = val`
    if (lhs is SIndexExpression &&
        !lhs.isNullAware &&
        lhs.target != null &&
        lhs.index != null &&
        op == '=') {
      final t = _compileExpr(lhs.target!);
      if (t == null ||
          (t.type.kind != _MTypeKind.listInt && t.type.kind != _MTypeKind.listObj)) {
        return null;
      }
      final ix = _compileExpr(lhs.index!);
      if (ix == null || !ix.type.isInt) return null;
      final rv = _compileExpr(rhs);
      if (rv == null) return null;
      _emit(_nEncABC(_nopI64Set, t.reg, ix.reg, rv.reg));
      _freeTemp(rv);
      _freeTemp(ix);
      _freeTemp(t);
      return const _MExpr(0, _MType.int_, false);
    }

    return null;
  }

  int _compoundOp(String op) => switch (op) {
        '+=' => _nopAdd,
        '-=' => _nopSub,
        '*=' => _nopMul,
        '~/=' => _nopTdiv,
        '%=' => _nopMod,
        '&=' => _nopAnd,
        '|=' => _nopOr,
        '^=' => _nopXor,
        '<<=' => _nopShl,
        '>>=' => _nopShr,
        _ => -1,
      };

  _MExpr? _compileInstanceCreation(SInstanceCreationExpression node) {
    final ctor = node.constructorName;
    final typeNode = ctor?.type;
    final typeName = typeNode?.name?.name;
    final ctorName = ctor?.name?.name;
    final args = node.argumentList?.arguments ?? const <SAstNode>[];
    for (final a in args) {
      if (a is SNamedArgument) return null;
    }

    // `List<T>.filled(n, fill)`
    if (typeName == 'List' && ctorName == 'filled' && args.length == 2) {
      final ta = typeNode?.typeArguments?.arguments;
      if (ta != null && ta.length == 1 && ta[0] is SNamedType) {
        final elemType = _resolveTypeAnn(ta[0], _curFn.env);
        final nRes = _compileExpr(args[0]);
        if (nRes == null || !nRes.type.isInt) return null;
        if (elemType != null && elemType.isInt) {
          final vRes = _compileExpr(args[1]);
          if (vRes == null || !vRes.type.isInt) return null;
          final dst = _allocReg();
          _emit(_nEncABC(_nopNewI64List, dst, nRes.reg, vRes.reg));
          _freeTemp(vRes);
          _freeTemp(nRes);
          return _MExpr(dst, _MType.listInt, true);
        }
        if (elemType != null && elemType.isObj && args[1] is SNullLiteral) {
          final dst = _allocReg();
          _emit(_nEncABC(_nopNewPtrList, dst, nRes.reg, 0));
          _freeTemp(nRes);
          return _MExpr(dst, _MType.listObj(elemType.klass!), true);
        }
      }
      return null;
    }

    // User class constructor: `ClassName(args...)`
    if (typeName != null && (ctorName == null || ctorName.isEmpty)) {
      final looked = _safeEnvLookup(_curFn.env, typeName);
      if (looked is InterpretedClass && !looked.isAbstract) {
        return _emitNewClass(looked, args);
      }
    }
    return null;
  }

  _MExpr? _emitNewClass(InterpretedClass cls, List<SAstNode> args) {
    final ci = _ensureClass(cls, _curFn.env);
    if (ci == null) return null;
    final ctorIdx = _enqueueCtor(ci, _curFn.env);
    if (ctorIdx == null) return null;
    if (_fnTasks[ctorIdx].paramTypes.length != args.length + 1) return null;

    final objReg = _allocReg();
    _emit(_nEncABC(_nopNewObj, objReg, ci.classId, ci.fields.length));
    final argRegs = <int>[objReg];
    final temps = <_MExpr>[];
    for (final a in args) {
      final e = _compileExpr(a);
      if (e == null) return null;
      argRegs.add(e.reg);
      temps.add(e);
    }
    _emitSubCall(255, ctorIdx, argRegs);
    for (var i = temps.length - 1; i >= 0; i--) {
      _freeTemp(temps[i]);
    }
    return _MExpr(objReg, _MType.obj(cls), true);
  }

  void _emitSubCall(int dstReg, int targetFnIdx, List<int> argRegs) {
    final n = argRegs.length;
    if (n == 0) {
      _stridePatches.add((_ins.length, 16));
      _emit(_nEncABC(_nopCallSub0, dstReg, 0, 0));
      _callPatches.add(_MCallPatch(_ins.length, targetFnIdx, 0));
      _emit(0);
    } else if (n == 1) {
      _stridePatches.add((_ins.length, 24));
      _emit(_nEncABC(_nopCallSub1, dstReg, argRegs[0], 0));
      _callPatches.add(_MCallPatch(_ins.length, targetFnIdx, 0));
      _emit(0);
    } else if (n == 2) {
      _emit(_nEncABC(_nopCallSub2, dstReg, argRegs[0], argRegs[1]));
      _callPatches.add(_MCallPatch(_ins.length, targetFnIdx, 1));
      _stridePatches.add((_ins.length, 16));
      _emit(0);
    } else if (n == 3) {
      _emit(_nEncABC(_nopCallSub3, dstReg, argRegs[0], argRegs[1]));
      _callPatches.add(_MCallPatch(_ins.length, targetFnIdx, 1));
      _stridePatches.add((_ins.length, 24));
      _emit((argRegs[2] & 0xFF) << 16);
    } else {
      _stridePatches.add((_ins.length, 24));
      _emit(_nEncABC(_nopCallSubN, dstReg, n, 0));
      _callPatches.add(_MCallPatch(_ins.length, targetFnIdx, 0));
      _emit(0);
      var w2 = 0;
      var w3 = 0;
      for (var i = 0; i < n && i < 4; i++) {
        w2 |= (argRegs[i] & 0xFF) << (i * 8);
      }
      for (var i = 4; i < n && i < 8; i++) {
        w3 |= (argRegs[i] & 0xFF) << ((i - 4) * 8);
      }
      _emit(w2);
      _emit(w3);
    }
  }

  void _emitVirtCall(int dstReg, int objReg, int vslot, List<int> extraArgs) {
    if (extraArgs.isEmpty) {
      _emit(_nEncABC(_nopCallVirt0, dstReg, objReg, vslot));
      _stridePatches.add((_ins.length, -1));
      _emit(0);
    } else if (extraArgs.length == 1) {
      _emit(_nEncABC(_nopCallVirt1, dstReg, objReg, extraArgs[0]));
      _stridePatches.add((_ins.length, 16));
      _emit(vslot & 0xFFFF);
    } else if (extraArgs.length == 2) {
      _emit(_nEncABC(_nopCallVirt2, dstReg, objReg, extraArgs[0]));
      _stridePatches.add((_ins.length, 16));
      _emit((extraArgs[1] & 0xFF) | ((vslot & 0xFF) << 8));
    }
  }

  _MExpr? _compileMethodInvocation(
    SMethodInvocation node, {
    required bool needResult,
  }) {
    if (node.operator == '?.') return null;
    final mName = node.methodName?.name;
    if (mName == null) return null;
    final args = node.argumentList?.arguments ?? const <SAstNode>[];
    for (final a in args) {
      if (a is SNamedArgument) return null;
    }

    // 1. Unqualified call (`target == null`):
    if (node.target == null) {
      // Bound closure param specialization (e.g. `fun(i)` in `calls_sync_closure`)!
      if (_curFn.fnIdx == 0 &&
          boundParamName != null &&
          boundClosureTarget != null &&
          mName == boundParamName) {
        final fnIdx = _enqueueTopLevelFn(boundClosureTarget!);
        if (fnIdx == null) return null;
        return _emitCompiledCall(fnIdx, null, args, needResult);
      }
      // Implicit `this` method call inside a class method/ctor
      final thisLoc = _lookup('this');
      if (thisLoc != null && thisLoc.type.isObj) {
        final cls = thisLoc.type.klass!;
        final m = cls.findInstanceMethod(mName);
        if (m != null) {
          final fnIdx = _enqueueMethod(cls, mName, m, _curFn.env, isStatic: false);
          if (fnIdx == null) return null;
          return _emitCompiledCall(fnIdx, thisLoc.reg, args, needResult);
        }
        final sm = cls.findStaticMethod(mName);
        if (sm != null) {
          final fnIdx = _enqueueMethod(cls, mName, sm, _curFn.env, isStatic: true);
          if (fnIdx == null) return null;
          return _emitCompiledCall(fnIdx, null, args, needResult);
        }
      }
      // Static method on owner class (e.g. `create(depth - 1)` inside `_TreeNode.create`)
      if (_curFn.ownerClass != null) {
        final sm = _curFn.ownerClass!.findStaticMethod(mName);
        if (sm != null) {
          final fnIdx = _enqueueMethod(
            _curFn.ownerClass!,
            mName,
            sm,
            _curFn.env,
            isStatic: true,
          );
          if (fnIdx == null) return null;
          return _emitCompiledCall(fnIdx, null, args, needResult);
        }
      }
      // Constructor call parsed as SMethodInvocation (`_Packet(...)`, `_TreeNode(...)`)
      final looked = _safeEnvLookup(_curFn.env, mName);
      if (looked is InterpretedClass && !looked.isAbstract) {
        return _emitNewClass(looked, args);
      }
      // Top-level function call (e.g. `_returnSync(i)`)
      if (looked is InterpretedFunction) {
        final fnIdx = _enqueueTopLevelFn(looked);
        if (fnIdx == null) return null;
        return _emitCompiledCall(fnIdx, null, args, needResult);
      }
      return null;
    }

    // 2. Bound receiver param specialization (`target.returnSync(i)` in `calls_sync_polymorphic`)!
    // Compiled with `isStatic: true` (no `this` in scope) so any method accessing
    // instance state on `target` cleanly returns null and falls back to Dart.
    if (_curFn.fnIdx == 0 &&
        boundParamName != null &&
        boundReceiverClass != null &&
        node.target is SSimpleIdentifier &&
        (node.target as SSimpleIdentifier).name == boundParamName) {
      final m = boundReceiverClass!.findInstanceMethod(mName);
      if (m == null) return null;
      final fnIdx = _enqueueMethod(
        boundReceiverClass!,
        mName,
        m,
        _curFn.env,
        isStatic: true,
      );
      if (fnIdx == null) return null;
      return _emitCompiledCall(fnIdx, null, args, needResult);
    }

    // 3. Static method call (`_TreeNode.create(depth)`)
    if (node.target is SSimpleIdentifier && _lookup((node.target as SSimpleIdentifier).name) == null) {
      final tName = (node.target as SSimpleIdentifier).name;
      if (tName == 'List' && mName == 'filled' && args.length == 2) {
        final ta = node.typeArguments?.arguments;
        if (ta != null && ta.length == 1 && ta[0] is SNamedType) {
          final elemType = _resolveTypeAnn(ta[0], _curFn.env);
          final nRes = _compileExpr(args[0]);
          if (nRes == null || !nRes.type.isInt) return null;
          if (elemType != null && elemType.isInt) {
            final vRes = _compileExpr(args[1]);
            if (vRes == null || !vRes.type.isInt) return null;
            final dst = _allocReg();
            _emit(_nEncABC(_nopNewI64List, dst, nRes.reg, vRes.reg));
            _freeTemp(vRes);
            _freeTemp(nRes);
            return _MExpr(dst, _MType.listInt, true);
          }
          if (elemType != null && elemType.isObj && args[1] is SNullLiteral) {
            final dst = _allocReg();
            _emit(_nEncABC(_nopNewPtrList, dst, nRes.reg, 0));
            _freeTemp(nRes);
            return _MExpr(dst, _MType.listObj(elemType.klass!), true);
          }
        }
        return null;
      }
      final looked = _safeEnvLookup(_curFn.env, tName);
      if (looked is InterpretedClass) {
        final sm = looked.findStaticMethod(mName);
        if (sm != null) {
          final fnIdx = _enqueueMethod(looked, mName, sm, _curFn.env, isStatic: true);
          if (fnIdx == null) return null;
          return _emitCompiledCall(fnIdx, null, args, needResult);
        }
      }
    }

    // 4. Instance method call (`obj.method(args...)`)
    final recv = _compileExpr(node.target!);
    if (recv == null || !recv.type.isObj) return null;
    final cls = recv.type.klass!;
    // Polymorphic dispatch if abstract class (e.g. `_Task.run(packet)`).
    if (cls.isAbstract) {
      if (args.length > 2) return null;
      final vs = _ensureVirtSlot(cls, mName, args.length, _curFn.env);
      if (vs == null) return null;
      final extraRegs = <int>[];
      final temps = <_MExpr>[];
      for (final a in args) {
        final e = _compileExpr(a);
        if (e == null) return null;
        extraRegs.add(e.reg);
        temps.add(e);
      }
      final dst = needResult ? _allocReg() : 255;
      _emitVirtCall(dst, recv.reg, vs.slot, extraRegs);
      for (var i = temps.length - 1; i >= 0; i--) {
        _freeTemp(temps[i]);
      }
      _freeTemp(recv);
      return _MExpr(dst == 255 ? 0 : dst, vs.returnType, needResult);
    }

    // Monomorphic direct call!
    final m = cls.findInstanceMethod(mName);
    if (m == null) return null;
    final fnIdx = _enqueueMethod(cls, mName, m, _curFn.env, isStatic: false);
    if (fnIdx == null) return null;
    final res = _emitCompiledCall(fnIdx, recv.reg, args, needResult);
    _freeTemp(recv);
    return res;
  }

  _MExpr? _emitCompiledCall(
    int fnIdx,
    int? thisReg,
    List<SAstNode> args,
    bool needResult,
  ) {
    final task = _fnTasks[fnIdx];
    final expectedArgs = task.paramTypes.length - (thisReg != null ? 1 : 0);
    if (args.length != expectedArgs) return null;
    final argRegs = <int>[if (thisReg != null) thisReg];
    final temps = <_MExpr>[];
    for (final a in args) {
      final e = _compileExpr(a);
      if (e == null) return null;
      argRegs.add(e.reg);
      temps.add(e);
    }
    final dst = needResult ? _allocReg() : 255;
    _emitSubCall(dst, fnIdx, argRegs);
    for (var i = temps.length - 1; i >= 0; i--) {
      _freeTemp(temps[i]);
    }
    return _MExpr(dst == 255 ? 0 : dst, task.returnType, needResult);
  }
}
