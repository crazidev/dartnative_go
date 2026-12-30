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
  final String? thisListFieldName;
  final bool thisListMutated;
  final bool returnsVoid;

  // Monomorphic IC for optional `this` int field (e.g. `BinaryTreesBench.maxDepth`).
  InterpretedClass? _icKlass;
  int _icSlot = -1;

  // Monomorphic IC + reusable header-carrying scratch buffer for an optional
  // `this` List<int> field (data ptr in reg 0, length in reg 1, header word
  // at data[-1] read by OP_LIST_LEN).
  InterpretedClass? _icListKlass;
  int _icListSlot = -1;
  Object? _listBaseBuf;
  int _listBufCap = 0;
  Int64List? _listBaseView;
  Int64List? _listDataView;
  int _listDataAddr = 0;

  NativeModuleFunction({
    required this.codePtr,
    required this.constsPtr,
    this.vtablePtr,
    this.vtableStride = 0,
    this.vtableLen = 0,
    this.thisIntFieldName,
    this.thisListFieldName,
    this.thisListMutated = true,
    this.returnsVoid = false,
  });

  Object? invoke0(Object? thisVal) {
    final listFn = thisListFieldName;
    if (listFn != null) {
      if (!NativeVmFfi.hasExecVtable2) throw const _BailoutException();
      if (thisVal is! InterpretedInstance) throw const _BailoutException();
      final k = thisVal.klass;
      Object? fv;
      int? slot;
      if (identical(k, _icListKlass) && _icListSlot >= 0) {
        slot = _icListSlot;
      } else {
        slot = k.fastFieldSlotOf(listFn);
        if (slot != null) {
          _icListKlass = k;
          _icListSlot = slot;
        }
      }
      if (slot != null) {
        fv = thisVal.fastGetSlot(k, slot);
      } else {
        // `late` fields live outside the fast-slot layout.
        final lv = thisVal.rawLateField(listFn);
        if (lv == null) throw const _BailoutException();
        fv = lv.value;
      }
      final raw = fv is BridgedInstance ? fv.nativeObject : fv;
      if (raw is! List) throw const _BailoutException();
      final len = raw.length;
      if (_listBaseBuf == null || _listBufCap < len + 1) {
        var cap = _listBufCap == 0 ? 256 : _listBufCap;
        while (cap < len + 1) {
          cap <<= 1;
        }
        final base = NativeVmFfi.allocScratchI64(cap)!;
        _listBaseBuf = base;
        _listBufCap = cap;
        _listBaseView = NativeVmFfi.asI64View(base, cap);
        final dataAddr = NativeVmFfi.pointerAddress(base) + 8;
        _listDataAddr = dataAddr;
        _listDataView = NativeVmFfi.asI64View(
          NativeVmFfi.dataPtrFromAddress(dataAddr),
          cap - 1,
        );
      }
      // Header word at data[-1] = length (read by OP_LIST_LEN).
      _listBaseView![0] = len;
      NativeVmFfi.copyListToI64View(raw, _listDataView!, len);
      final res = NativeVmFfi.execVtable2(
        codePtr,
        constsPtr,
        vtablePtr,
        vtableStride,
        vtableLen,
        _listDataAddr,
        len,
      );
      if (NativeVmFfi.lastError != 0) throw const _BailoutException();
      if (thisListMutated) {
        NativeVmFfi.copyI64ViewToList(_listDataView!, raw, len);
      }
      return returnsVoid ? null : res;
    }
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
  final SFunctionBody? customBody;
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
    this.customBody,
  });
}

class _MCallPatch {
  final int insWordPos;
  final int targetFnIdx;
  final int patchKind; // 0: full word = targetPc; 1: low16 = targetPc
  const _MCallPatch(this.insWordPos, this.targetFnIdx, this.patchKind);
}

/// Snapshot of module-compiler state taken before a speculative tiny-function
/// inline; restored wholesale when the inline attempt bails, so a failed
/// attempt emits nothing and registers nothing.
class _InlineSnap {
  final int insLen;
  final int nextReg;
  final int maxReg;
  final int loopsLen;
  final int callPatchesLen;
  final int stridePatchesLen;
  final int classesLen;
  final int fnTasksLen;
  final int constsLen;
  final int virtSlotsLen;
  final Map<InterpretedClass, _MClassInfo> classMap;
  final Map<Object, int> fnIndexByKey;
  final Map<String, _MVirtSlot> virtSlotMap;
  final Map<int, int> vtableEntries;
  final Map<int, int> constMap;
  // ctorFnIdx per class present at snapshot time (index-aligned with
  // _classes): truncating _fnTasks on restore would otherwise leave a
  // stale task index cached on pre-existing class infos.
  final List<int> ctorFnIdxByClass;

  const _InlineSnap({
    required this.insLen,
    required this.nextReg,
    required this.maxReg,
    required this.loopsLen,
    required this.callPatchesLen,
    required this.stridePatchesLen,
    required this.classesLen,
    required this.fnTasksLen,
    required this.constsLen,
    required this.virtSlotsLen,
    required this.classMap,
    required this.fnIndexByKey,
    required this.virtSlotMap,
    required this.vtableEntries,
    required this.constMap,
    required this.ctorFnIdxByClass,
  });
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

  // Optional `this` int field on entry method (passed as reg 0), or optional
  // `this` List<int> field (data ptr in reg 0, length in reg 1). At most one
  // of the two may be marshaled per entry module.
  String? _entryThisIntField;
  String? _entryThisListField;
  bool _entryThisListMutated = false;

  // Per-function compilation state
  late _MFnTask _curFn;
  int _nextReg = 0;
  int _maxReg = 0;
  final List<Map<String, _MLocal>> _scopes = <Map<String, _MLocal>>[];
  final List<_NvLoop> _loops = <_NvLoop>[];
  final List<(int, int)> _stridePatches = <(int, int)>[]; // (wordPos, shift)

  // Tiny-function inlining state (see _tryInlineCompiledCall). Param regs
  // bound directly to caller arg slots must never be written by the inlined
  // body (Dart params are copies), tracked via _inlineParamRegs.
  final List<int> _inlineStack = <int>[];
  Set<int> _inlineParamRegs = <int>{};
  int _inlineDepth = 0;

  // Return-capture state for inlined bodies whose `return` statements must
  // become jumps to a shared end label (virtual impls, ctor bodies):
  // returns compile to `MOV _inlineRetReg, expr; JMP -> _inlineRetPatches`.
  bool _inlineRetActive = false;
  int _inlineRetReg = 0;
  List<int> _inlineRetPatches = <int>[];

  // Phase-2 flag: virtual-call inlining only runs in the second compile
  // pass, when the closed world (classes + vtable entries) is known.
  bool _virtInlineEnabled = false;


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

  /// Whether [name] is declared as an instance field on the entry owner
  /// class (or a superclass), including `late` fields (excluded from the
  /// fast-slot layout).
  bool _entryFieldDeclared(String name) {
    InterpretedClass? cur = entryOwnerClass;
    while (cur != null) {
      for (final decl in cur.fieldDeclarations) {
        if (decl.isStatic) continue;
        for (final v in decl.fields?.variables ?? const <SVariableDeclaration>[]) {
          if (v.name?.name == name) return true;
        }
      }
      cur = cur.superclass;
    }
    return false;
  }

  /// The declared type of [name] as an instance field on the entry owner
  /// class (or a superclass), by annotation or literal initializer; null
  /// when undeclared or the type cannot be resolved.
  _MType? _entryFieldType(String name) {
    InterpretedClass? cur = entryOwnerClass;
    while (cur != null) {
      for (final decl in cur.fieldDeclarations) {
        if (decl.isStatic) continue;
        for (final v in decl.fields?.variables ?? const <SVariableDeclaration>[]) {
          if (v.name?.name != name) continue;
          final t = _resolveTypeAnn(decl.fields?.type, _curFn.env);
          if (t != null) return t;
          if (v.initializer is SIntegerLiteral) return _MType.int_;
          return null;
        }
      }
      cur = cur.superclass;
    }
    return null;
  }

  /// Binary-op kind byte for `OP_OBJ_BINOP_*` (mirrors `BinOpKind` in
  /// `d4rt_vm.cpp`); -1 for unsupported operators.
  int _binopKindForOp(String op) => switch (op) {
    '+' => 0,
    '-' => 1,
    '*' => 2,
    '&' => 3,
    '|' => 4,
    '^' => 5,
    '<<' => 6,
    '>>' => 7,
    '>>>' => 8,
    '~/' => 9,
    '%' => 10,
    _ => -1,
  };

  int _compoundBinopKind(String op) => switch (op) {
    '+=' => 0,
    '-=' => 1,
    '*=' => 2,
    '&=' => 3,
    '|=' => 4,
    '^=' => 5,
    '<<=' => 6,
    '>>=' => 7,
    '>>>=' => 8,
    '~/=' => 9,
    '%=' => 10,
    _ => -1,
  };

  /// Compiles the object part of a field reference (`this` for a bare field
  /// name, or the target expression for `obj.field`) WITHOUT emitting the
  /// field load, for use by fused field ops. Emits bytecode for the object
  /// expression; callers that may fall through on failure must snapshot via
  /// [_snapInline]/[_restoreInline] first. `objTemp` is non-null when the
  /// object expression produced a temp the caller must free after emitting
  /// the fused op.
  ({int objReg, int fieldIdx, _MType fieldType, _MExpr? objTemp})?
  _tryCompileFieldRef(SAstNode node) {
    var n = node;
    if (n is SPostfixExpression && n.operator == '!' && n.operand != null) {
      n = n.operand!;
    }
    if (n is SSimpleIdentifier) {
      final thisLoc = _lookup('this');
      if (thisLoc == null || !thisLoc.type.isObj) return null;
      final ci = _ensureClass(thisLoc.type.klass!, _curFn.env);
      final fIdx = ci?.fieldIndex[n.name];
      if (ci == null || fIdx == null) return null;
      return (
        objReg: thisLoc.reg,
        fieldIdx: fIdx,
        fieldType: ci.fields[fIdx].type,
        objTemp: null,
      );
    }
    SAstNode? target;
    String? prop;
    if (n is SPrefixedIdentifier && n.prefix != null && n.identifier != null) {
      target = n.prefix;
      prop = n.identifier!.name;
    } else if (n is SPropertyAccess &&
        n.operator != '?.' &&
        n.target != null &&
        n.propertyName != null) {
      target = n.target;
      prop = n.propertyName!.name;
    } else {
      return null;
    }
    final obj = _compileExpr(target!);
    if (obj == null || !obj.type.isObj) return null;
    final ci = _ensureClass(obj.type.klass!, _curFn.env);
    final fIdx = ci?.fieldIndex[prop!];
    if (ci == null || fIdx == null) return null;
    return (
      objReg: obj.reg,
      fieldIdx: fIdx,
      fieldType: ci.fields[fIdx].type,
      objTemp: obj,
    );
  }

  /// Fused `field == imm` / `field != imm` branch (one dispatch instead of
  /// load + compare). Returns null (snapshot restored) when [cond] is not a
  /// field-vs-small-int equality, letting callers fall through to the
  /// generic comparison compile.
  void Function(int)? _tryFieldImmBranch(
    SBinaryExpression cond, {
    required bool branchIfTrue,
  }) {
    final op = cond.operator;
    if (op != '==' && op != '!=') return null;
    final l = cond.leftOperand;
    final r = cond.rightOperand;
    if (l == null || r == null) return null;
    int? imm;
    SAstNode? fieldNode;
    if (r is SIntegerLiteral && r.value != null && r.value! >= -128 && r.value! <= 127) {
      imm = r.value;
      fieldNode = l;
    } else if (l is SIntegerLiteral && l.value != null && l.value! >= -128 && l.value! <= 127) {
      imm = l.value;
      fieldNode = r;
    } else if (r is SNullLiteral) {
      imm = 0;
      fieldNode = l;
    } else if (l is SNullLiteral) {
      imm = 0;
      fieldNode = r;
    } else {
      return null;
    }
    final snap = _snapInline();
    final fr = _tryCompileFieldRef(fieldNode!);
    if (fr == null) {
      _restoreInline(snap);
      return null;
    }
    final isEq = op == '==';
    final jumpIfEq = branchIfTrue ? isEq : !isEq;
    _emit(
      _nEncABC(
        jumpIfEq ? _nopObjgetJeqImm : _nopObjgetJneImm,
        fr.objReg,
        fr.fieldIdx,
        imm! + 128,
      ),
    );
    final pos = _ins.length;
    _emit(0);
    if (fr.objTemp != null) _freeTemp(fr.objTemp!);
    return (t) => _patchWord(pos, t);
  }

  /// Whether [node] contains a `return` anywhere inside it.
  bool _stmtHasReturn(SAstNode node) {
    if (node is SReturnStatement) return true;
    if (node is SBlock) return node.statements.any(_stmtHasReturn);
    if (node is SIfStatement) {
      return (node.thenStatement != null &&
              _stmtHasReturn(node.thenStatement!)) ||
          (node.elseStatement != null &&
              _stmtHasReturn(node.elseStatement!));
    }
    if (node is SWhileStatement) {
      return node.body != null && _stmtHasReturn(node.body!);
    }
    if (node is SDoStatement) {
      return node.body != null && _stmtHasReturn(node.body!);
    }
    if (node is SForStatement) {
      return node.body != null && _stmtHasReturn(node.body!);
    }
    return false;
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

  /// Fixpoint worklist: compile enqueued tasks and populate vtable entries
  /// for every concrete class matching a virtual slot, until stable.
  bool _runFixpoint() {
    var progress = true;
    while (progress) {
      progress = false;
      for (var i = 0; i < _fnTasks.length; i++) {
        final task = _fnTasks[i];
        if (!task.compiled) {
          task.compiled = true;
          progress = true;
          if (!_compileTask(task)) return false;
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
          if (impl == null) return false;
          final fnIdx = _enqueueMethod(
            ci.klass,
            vs.methodName,
            impl,
            entryEnv,
            isStatic: false,
          );
          if (fnIdx == null) return false;
          _vtableEntries[vKey] = fnIdx;
          progress = true;
        }
      }
    }
    return true;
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
    // Effective return name: applied (generic) wins, then declared. Entry
    // results cross the FFI boundary as a raw int64, so only `int`/`void`
    // entries are safe (bool/object returns would surface as Dart ints).
    final retNameRaw = entryCode.declaredReturnTypeApplied?.name ??
        entryCode.declaredReturnType?.name;
    final retName = (retNameRaw != null && retNameRaw.endsWith('?'))
        ? retNameRaw.substring(0, retNameRaw.length - 1)
        : retNameRaw;
    final returnsVoid = retName == 'void';
    if (!returnsVoid && retName != 'int') {
      return null;
    }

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

    if (!_runFixpoint()) return null;

    // Phase 2: virtual-call inlining. Phase 1 discovered the closed world
    // (classes, vtable entries); recompiling with _virtInlineEnabled lets
    // virtual callsites inline every concrete impl behind a classId guard.
    // Phase-1 state is snapshotted so any phase-2 failure restores the
    // plain virtual-call bytecode untouched.
    if (_virtSlots.isNotEmpty) {
      final savedIns = List<int>.of(_ins);
      final savedConsts = List<int>.of(_consts);
      final savedCallPatches = List<_MCallPatch>.of(_callPatches);
      final savedStridePatches = List<(int, int)>.of(_stridePatches);
      final savedEntryPcs = <int>[for (final t in _fnTasks) t.entryPc];
      final savedTasksLen = _fnTasks.length;
      final savedClassesLen = _classes.length;
      final savedClassMap = Map<InterpretedClass, _MClassInfo>.of(_classMap);
      final savedFnIndex = Map<Object, int>.of(_fnIndexByKey);
      final savedVirtSlotsLen = _virtSlots.length;
      final savedVirtSlotMap = Map<String, _MVirtSlot>.of(_virtSlotMap);
      final savedVtableEntries = Map<int, int>.of(_vtableEntries);
      final savedCtorIdx = <int>[for (final c in _classes) c.ctorFnIdx];
      final savedIntField = _entryThisIntField;
      final savedListField = _entryThisListField;
      final savedListMutated = _entryThisListMutated;

      _ins.clear();
      _consts.clear();
      _constMap.clear();
      _callPatches.clear();
      _stridePatches.clear();
      _entryThisIntField = null;
      _entryThisListField = null;
      _entryThisListMutated = false;
      for (final t in _fnTasks) {
        t.compiled = false;
        t.entryPc = -1;
      }
      _virtInlineEnabled = true;
      if (!_runFixpoint()) {
        _ins
          ..clear()
          ..addAll(savedIns);
        _consts
          ..clear()
          ..addAll(savedConsts);
        _constMap.clear();
        for (var i = 0; i < savedConsts.length; i++) {
          _constMap[savedConsts[i]] = i;
        }
        _callPatches
          ..clear()
          ..addAll(savedCallPatches);
        _stridePatches
          ..clear()
          ..addAll(savedStridePatches);
        _fnTasks.removeRange(savedTasksLen, _fnTasks.length);
        _classes.removeRange(savedClassesLen, _classes.length);
        _virtSlots.removeRange(savedVirtSlotsLen, _virtSlots.length);
        _classMap
          ..clear()
          ..addAll(savedClassMap);
        _fnIndexByKey
          ..clear()
          ..addAll(savedFnIndex);
        _virtSlotMap
          ..clear()
          ..addAll(savedVirtSlotMap);
        _vtableEntries
          ..clear()
          ..addAll(savedVtableEntries);
        for (var i = 0; i < savedCtorIdx.length; i++) {
          _classes[i].ctorFnIdx = savedCtorIdx[i];
        }
        for (var i = 0; i < savedEntryPcs.length; i++) {
          _fnTasks[i].compiled = true;
          _fnTasks[i].entryPc = savedEntryPcs[i];
        }
        _entryThisIntField = savedIntField;
        _entryThisListField = savedListField;
        _entryThisListMutated = savedListMutated;
        _virtInlineEnabled = false;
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
      thisListFieldName: _entryThisListField,
      thisListMutated: _entryThisListMutated,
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
      // Reserve reg 0 (entry `this` field value / list data ptr) and reg 1
      // (list length for the List<int> field form).
      _allocReg();
      _allocReg();
    } else {
      for (var i = 0; i < task.paramNames.length; i++) {
        _declare(task.paramNames[i], task.paramTypes[i]);
      }
    }

    if (task.isCtor) {
      if (!_compileCtorBody(task)) return false;
    } else {
      final body = task.customBody ?? task.code?.body;
      if (body is SExpressionFunctionBody && body.expression != null) {
        final r = _compileExpr(body.expression!);
        if (r == null) return false;
        _emit(_nEncABC(_nopRet, r.reg, 0, 0));
        _freeTemp(r);
      } else if (body is SBlockFunctionBody && body.block != null) {
        if (!_compileStmt(body.block!)) return false;
        // Always append RET_VOID: checking the last *word* for a RET opcode
        // is unsound when the final instruction is a 2-word op whose operand
        // word's low byte aliases RET/RET_VOID (e.g. OP_OBJ_BINOP_REG with
        // srcReg 1), which would let execution fall through into the next
        // task. The appended word is dead when the body already returns.
        _emit(_nEncABC(_nopRetVoid, 0, 0, 0));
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

  bool _compileCtorBody(
    _MFnTask task, {
    bool emitRet = true,
    int Function(int paramIndex)? paramRegOf,
  }) {
    final ci = task.ctorClass!;
    // Standalone ctor tasks bind `this` at reg 0; inlined ctors bind it to
    // the caller's freshly allocated object reg via the inline scope.
    final thisReg = _lookup('this')?.reg ?? 0;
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
          _emit(_nEncABC(_nopObjSet, thisReg, fIdx, paramRegOf?.call(i) ?? i + 1));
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
    if (emitRet) _emit(_nEncABC(_nopRet, thisReg, 0, 0));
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
      if (_inlineRetActive) {
        final expr = node.expression;
        if (expr != null) {
          final r = _compileExpr(expr);
          if (r == null) return false;
          if (r.reg != _inlineRetReg) {
            _emit(_nEncABC(_nopMov, _inlineRetReg, r.reg, 0));
          }
          _freeTemp(r);
        }
        _inlineRetPatches.add(_emitJmpPlaceholder(_nopJmp));
        return true;
      }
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
      final fusedField = _tryFieldImmBranch(cond, branchIfTrue: false);
      if (fusedField != null) return fusedField;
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
      final fusedField = _tryFieldImmBranch(cond, branchIfTrue: true);
      if (fusedField != null) return fusedField;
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
        if (loc != null &&
            loc.type.isInt &&
            !_inlineParamRegs.contains(loc.reg)) {
          _emit(_nEncAsBx(_nopInc, loc.reg, delta));
          return true;
        }
        // `this` int field increment/decrement (fused single op)!
        final thisLoc = _lookup('this');
        if (thisLoc != null && thisLoc.type.isObj) {
          final ci = _ensureClass(thisLoc.type.klass!, _curFn.env);
          final fIdx = ci?.fieldIndex[opnd.name];
          if (fIdx != null && ci!.fields[fIdx].type.isInt) {
            _emit(_nEncABC(_nopObjInc, thisLoc.reg, fIdx, delta + 128));
            return true;
          }
        }
      }
      // `obj.field` increment/decrement (fused single op)!
      if (opnd is SPrefixedIdentifier || opnd is SPropertyAccess) {
        final fr = _tryCompileFieldRef(opnd as SAstNode);
        if (fr != null && fr.fieldType.isInt) {
          _emit(_nEncABC(_nopObjInc, fr.objReg, fr.fieldIdx, delta + 128));
          if (fr.objTemp != null) _freeTemp(fr.objTemp!);
          return true;
        }
      }
      return false;
    }
    if (expr is SAssignmentExpression) {
      return _compileAssignment(expr, needValue: false) != null;
    }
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
      // Entry `this` field (e.g. `BinaryTreesBench.maxDepth` int, or
      // `QuickSortInPlaceBench._template` List<int>). Only an `int` or
      // `List<int>` field may be marshaled (regs 0 / 0+1); any other field
      // here must bail the whole module compile instead of being misread at
      // runtime (per-call bailout + deopt). At most one field is marshaled.
      if (_curFn.fnIdx == 0 && entryOwnerClass != null) {
        if (_entryThisIntField == name) {
          return const _MExpr(0, _MType.int_, false);
        }
        if (_entryThisListField == name) {
          return const _MExpr(0, _MType.listInt, false);
        }
        if (_entryThisIntField == null &&
            _entryThisListField == null &&
            _entryFieldDeclared(name) &&
            !entryOwnerClass!.doubleFieldNames.contains(name)) {
          final ft = _entryFieldType(name);
          if (ft == null) return null;
          if (ft.isInt) {
            _entryThisIntField = name;
            return const _MExpr(0, _MType.int_, false);
          }
          if (ft.kind == _MTypeKind.listInt) {
            _entryThisListField = name;
            return const _MExpr(0, _MType.listInt, false);
          }
          return null;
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
    if (node is SListLiteral) {
      return _compileListLiteral(node);
    }
    return null;
  }

  /// Lowers `<int>[for (final x in list) expr]` (and optional `if (cond) expr`)
  /// into a tight C++ VM loop allocating a header-carrying i64 list.
  _MExpr? _compileListLiteral(SListLiteral node) {
    if (node.elements.length != 1) return null;
    final elem = node.elements[0];
    if (elem is! SForElement) return null;
    final parts = elem.forLoopParts;
    final body = elem.body;
    if (parts is! SForEachPartsWithDeclaration || parts.isAwait) return null;
    final varName = parts.loopVariable?.identifier?.name;
    final iterNode = parts.iterable;
    if (varName == null || iterNode == null || body == null) return null;

    SAstNode? condNode;
    SAstNode elemNode;
    if (body is SIfElement) {
      if (body.elseElement != null ||
          body.condition == null ||
          body.thenElement == null) {
        return null;
      }
      condNode = body.condition;
      elemNode = body.thenElement!;
    } else if (body is SForElement) {
      return null;
    } else {
      elemNode = body;
    }

    final src = _compileExpr(iterNode);
    if (src == null || src.type.kind != _MTypeKind.listInt) return null;

    final lenReg = _allocReg();
    _emit(_nEncABC(_nopListLen, lenReg, src.reg, 0));
    final zeroReg = _allocReg();
    _emit(_nEncAsBx(_nopLoadImm, zeroReg, 0));
    final dstReg = _allocReg();
    _emit(_nEncABC(_nopNewI64List, dstReg, lenReg, zeroReg));
    final idxReg = _allocReg();
    _emit(_nEncAsBx(_nopLoadImm, idxReg, 0));
    final outIdxReg = condNode != null ? _allocReg() : -1;
    if (outIdxReg >= 0) {
      _emit(_nEncAsBx(_nopLoadImm, outIdxReg, 0));
    }

    final jEmpty = _emitCond2Placeholder(_nopJge, idxReg, lenReg);
    final loopStart = _ins.length;

    _pushScope();
    final xLoc = _declare(varName, _MType.int_);
    _emit(_nEncABC(_nopI64Get, xLoc.reg, src.reg, idxReg));

    void Function(int)? jSkip;
    if (condNode != null) {
      jSkip = _compileBranchIfFalse(condNode);
      if (jSkip == null) {
        _popScope();
        return null;
      }
    }

    final val = _compileExpr(elemNode);
    if (val == null || !val.type.isInt) {
      _popScope();
      return null;
    }
    if (outIdxReg >= 0) {
      _emit(_nEncABC(_nopI64Set, dstReg, outIdxReg, val.reg));
      _emit(_nEncAsBx(_nopInc, outIdxReg, 1));
    } else {
      _emit(_nEncABC(_nopI64Set, dstReg, idxReg, val.reg));
    }
    _freeTemp(val);
    _popScope();

    if (jSkip != null) {
      jSkip(_ins.length);
    }
    _emit(_nEncABC(_nopIncJlt, idxReg, lenReg, 1 + 128));
    _emit(loopStart);

    _patchWord(jEmpty, _ins.length);
    if (outIdxReg >= 0) {
      _emit(_nEncABC(_nopListSetLen, dstReg, outIdxReg, 0));
    }

    if (outIdxReg >= 0 && _nextReg == outIdxReg + 1) _nextReg--;
    if (_nextReg == idxReg + 1) _nextReg--;
    // Move dstReg down if zeroReg/lenReg were allocated before it? No, keep dstReg live.
    _freeTemp(src);
    return _MExpr(dstReg, _MType.listInt, true);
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
    // `list.length` for header-carrying arena lists (OP_LIST_LEN).
    if (t != null &&
        propName == 'length' &&
        (t.type.kind == _MTypeKind.listInt ||
            t.type.kind == _MTypeKind.listObj)) {
      final dst = _allocReg();
      _emit(_nEncABC(_nopListLen, dst, t.reg, 0));
      _freeTemp(t);
      return _MExpr(dst, _MType.int_, true);
    }
    if (t == null || !t.type.isObj) return null;
    final ci = _ensureClass(t.type.klass!, _curFn.env);
    final fIdx = ci?.fieldIndex[propName];
    if (fIdx == null) return null;
    final dst = _allocReg();
    _emit(_nEncABC(_nopObjGet, dst, t.reg, fIdx));
    _freeTemp(t);
    return _MExpr(dst, ci!.fields[fIdx].type, true);
  }

  /// Emits a fused `obj[field] op= rhs` (single dispatch). Returns
  /// `(false, null)` when [rhsNode] fails to compile; on success the second
  /// element is the operand temp to free (null for immediate operands).
  (bool, _MExpr?) _emitFusedFieldBinop(
    int objReg,
    int fieldIdx,
    int kind,
    SAstNode rhsNode,
  ) {
    if (rhsNode is SIntegerLiteral && rhsNode.value != null) {
      final v = rhsNode.value!;
      if (v >= -2147483648 && v <= 2147483647) {
        _emit(_nEncABC(_nopObjBinopImm, objReg, fieldIdx, kind));
        _emit(v & 0xFFFFFFFF);
        return (true, null);
      }
    }
    final rv = _compileExpr(rhsNode);
    if (rv == null || !rv.type.isInt) return (false, null);
    _emit(_nEncABC(_nopObjBinopReg, objReg, fieldIdx, kind));
    _emit(rv.reg);
    return (true, rv);
  }

  _MExpr? _compileAssignment(
    SAssignmentExpression node, {
    bool needValue = true,
  }) {
    final lhs = node.leftHandSide;
    final rhs = node.rightHandSide;
    final op = node.operator;
    if (lhs == null || rhs == null) return null;

    if (lhs is SSimpleIdentifier) {
      final loc = _lookup(lhs.name);
      if (loc != null && _inlineParamRegs.contains(loc.reg)) return null;
      if (loc != null) {
        // Fused local compound with small immediate: `x += 1` in one op.
        if (op != '=' &&
            rhs is SIntegerLiteral &&
            rhs.value != null &&
            rhs.value! >= -128 &&
            rhs.value! <= 127 &&
            (op == '+=' || op == '-=' || op == '*=')) {
          final immOp = op == '+=' ? _nopAddImm : (op == '-=' ? _nopSubImm : _nopMulImm);
          _emit(_nEncABC(immOp, loc.reg, loc.reg, rhs.value! + 128));
          return _MExpr(loc.reg, loc.type, false);
        }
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
          final fieldType = ci!.fields[fIdx].type;
          // Fused compound assignment: `field op= rhs`.
          final compoundKind = _compoundBinopKind(op);
          if (compoundKind >= 0 && fieldType.isInt) {
            final (ok, operandTemp) = _emitFusedFieldBinop(
              thisLoc.reg,
              fIdx,
              compoundKind,
              rhs,
            );
            if (!ok) return null;
            if (operandTemp != null) _freeTemp(operandTemp);
            if (!needValue) return _MExpr(0, fieldType, false);
            final tmp = _allocReg();
            _emit(_nEncABC(_nopObjGet, tmp, thisLoc.reg, fIdx));
            return _MExpr(tmp, fieldType, true);
          }
          // Fused self-assignment: `field = field <op> rhs`.
          if (op == '=' &&
              fieldType.isInt &&
              rhs is SBinaryExpression &&
              rhs.leftOperand != null &&
              rhs.rightOperand != null &&
              rhs.leftOperand is SSimpleIdentifier &&
              (rhs.leftOperand as SSimpleIdentifier).name == lhs.name) {
            final kind = _binopKindForOp(rhs.operator);
            if (kind >= 0) {
              final (ok, operandTemp) = _emitFusedFieldBinop(
                thisLoc.reg,
                fIdx,
                kind,
                rhs.rightOperand!,
              );
              if (!ok) return null;
              if (operandTemp != null) _freeTemp(operandTemp);
              if (!needValue) return _MExpr(0, fieldType, false);
              final tmp = _allocReg();
              _emit(_nEncABC(_nopObjGet, tmp, thisLoc.reg, fIdx));
              return _MExpr(tmp, fieldType, true);
            }
          }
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
            return _MExpr(tmp, fieldType, true);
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
    if (objNode != null && fName != null) {
      final obj = _compileExpr(objNode);
      if (obj == null || !obj.type.isObj) return null;
      final ci = _ensureClass(obj.type.klass!, _curFn.env);
      final fIdx = ci?.fieldIndex[fName];
      if (ci == null || fIdx == null) return null;
      final fieldType = ci.fields[fIdx].type;
      if (op == '=') {
        final rv = _compileExpr(rhs);
        if (rv == null) return null;
        _emit(_nEncABC(_nopObjSet, obj.reg, fIdx, rv.reg));
        _freeTemp(rv);
        _freeTemp(obj);
        return _MExpr(0, fieldType, false);
      }
      // Fused compound assignment on an object field: `obj.field op= rhs`.
      final compoundKind = _compoundBinopKind(op);
      if (compoundKind >= 0 && fieldType.isInt) {
        final (ok, operandTemp) = _emitFusedFieldBinop(
          obj.reg,
          fIdx,
          compoundKind,
          rhs,
        );
        if (!ok) return null;
        if (operandTemp != null) _freeTemp(operandTemp);
        if (!needValue) {
          _freeTemp(obj);
          return _MExpr(0, fieldType, false);
        }
        final tmp = _allocReg();
        _emit(_nEncABC(_nopObjGet, tmp, obj.reg, fIdx));
        _freeTemp(obj);
        return _MExpr(tmp, fieldType, true);
      }
      return null;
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
      if (_curFn.fnIdx == 0 && _entryThisListField != null && t.reg == 0) {
        _entryThisListMutated = true;
      }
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

    // `List<T>.of(other)` — header-carrying copy (OP_LIST_COPY).
    if (typeName == 'List' && ctorName == 'of' && args.length == 1) {
      final src = _compileExpr(args[0]);
      if (src == null ||
          (src.type.kind != _MTypeKind.listInt &&
              src.type.kind != _MTypeKind.listObj)) {
        return null;
      }
      final dst = _allocReg();
      _emit(_nEncABC(_nopListCopy, dst, src.reg, 0));
      final srcType = src.type;
      _freeTemp(src);
      return _MExpr(dst, srcType, true);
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
    if (ctorIdx >= _fnTasks.length ||
        _fnTasks[ctorIdx].paramTypes.length != args.length + 1) {
      return null;
    }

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
    final inlinedCtor = _tryInlineCtor(
      _fnTasks[ctorIdx],
      ci,
      objReg,
      argRegs,
    );
    if (!inlinedCtor) _emitSubCall(255, ctorIdx, argRegs);
    for (var i = temps.length - 1; i >= 0; i--) {
      _freeTemp(temps[i]);
    }
    return _MExpr(objReg, _MType.obj(cls), true);
  }

  void _emitSubCall(int dstReg, int targetFnIdx, List<int> argRegs) {
    if (_curFn.fnIdx == 0 && _entryThisListField != null && argRegs.contains(0)) {
      _entryThisListMutated = true;
    }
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
      // Implicit `this` instance method in a task with no `this` in scope
      // (the entry task, and statically-enqueued callees such as `_qsort`
      // recursing into itself): there is no arena-layout `this` available,
      // so enqueue the callee statically. Bodies that reference `this` or
      // bare fields then fail compilation and the whole module safely
      // falls back to Tier1.
      if (thisLoc == null && _curFn.ownerClass != null) {
        final m = _curFn.ownerClass!.findInstanceMethod(mName);
        if (m != null) {
          final fnIdx = _enqueueMethod(
            _curFn.ownerClass!,
            mName,
            m,
            _curFn.env,
            isStatic: true,
          );
          if (fnIdx != null) {
            return _emitCompiledCall(fnIdx, null, args, needResult);
          }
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

    // 4. List<int> functional pipelines (`src.where(...).map(...).toList()` / `.fold(...)`)
    if ((mName == 'toList' && args.isEmpty) ||
        (mName == 'fold' && args.length == 2)) {
      final pipeRes = _tryCompileListPipeline(node, mName, args);
      if (pipeRes != null) return pipeRes;
    }

    // 5. Instance method call (`obj.method(args...)` / `list.sort(...)`)
    final recv = _compileExpr(node.target!);
    if (recv == null) return null;

    if (recv.type.kind == _MTypeKind.listInt && mName == 'sort') {
      if (_curFn.fnIdx == 0 && _entryThisListField != null && recv.reg == 0) {
        _entryThisListMutated = true;
      }
      if (args.isEmpty) {
        _emit(_nEncABC(_nopI64Sort, recv.reg, 0, 0));
        _freeTemp(recv);
        return const _MExpr(0, _MType.int_, false);
      }
      if (args.length == 1 && args[0] is SFunctionExpression) {
        final fnExpr = args[0] as SFunctionExpression;
        final params = fnExpr.parameters?.parameters ?? const <SFormalParameter>[];
        final body = fnExpr.body;
        if (params.length == 2 &&
            params[0].isRequiredPositional &&
            params[1].isRequiredPositional &&
            body != null) {
          final p0 = params[0].name?.name;
          final p1 = params[1].name?.name;
          if (p0 != null && p1 != null) {
            // Fast path: `(a, b) => a.compareTo(b)` or `(a, b) => b.compareTo(a)`
            if (body is SExpressionFunctionBody &&
                body.expression is SMethodInvocation) {
              final mi = body.expression as SMethodInvocation;
              final mArgs = mi.argumentList?.arguments ?? const <SAstNode>[];
              if (mi.methodName?.name == 'compareTo' &&
                  mArgs.length == 1 &&
                  mi.target is SSimpleIdentifier &&
                  mArgs[0] is SSimpleIdentifier) {
                final tName = (mi.target as SSimpleIdentifier).name;
                final aName = (mArgs[0] as SSimpleIdentifier).name;
                if (tName == p0 && aName == p1) {
                  _emit(_nEncABC(_nopI64Sort, recv.reg, 0, 0));
                  _freeTemp(recv);
                  return const _MExpr(0, _MType.int_, false);
                }
                if (tName == p1 && aName == p0) {
                  _emit(_nEncABC(_nopI64Sort, recv.reg, 1, 0));
                  _freeTemp(recv);
                  return const _MExpr(0, _MType.int_, false);
                }
              }
            }
            // General comparator closure: enqueue as 2-param int -> int task
            // and invoke via OP_I64_SORT_CMP!
            final cmpIdx = _fnTasks.length;
            _fnTasks.add(
              _MFnTask(
                fnIdx: cmpIdx,
                debugName: 'sort_cmp_$cmpIdx',
                code: null,
                ownerClass: _curFn.ownerClass,
                env: _curFn.env,
                isCtor: false,
                paramTypes: const <_MType>[_MType.int_, _MType.int_],
                paramNames: <String>[p0, p1],
                returnType: _MType.int_,
                customBody: body,
              ),
            );
            _stridePatches.add((_ins.length, 16));
            _emit(_nEncABC(_nopI64SortCmp, recv.reg, 0, 0));
            _callPatches.add(_MCallPatch(_ins.length, cmpIdx, 0));
            _emit(0);
            _freeTemp(recv);
            return const _MExpr(0, _MType.int_, false);
          }
        }
      }
      return null;
    }

    if (!recv.type.isObj) return null;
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
      final inlined = _tryEmitVirtualInline(
        vs,
        recv.reg,
        extraRegs,
        needResult,
      );
      if (inlined != null) {
        for (var i = temps.length - 1; i >= 0; i--) {
          _freeTemp(temps[i]);
        }
        _freeTemp(recv);
        return inlined;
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
    // An identity inline may return the receiver temp itself; leave it
    // allocated for the caller of this result to free.
    if (res == null || !(res.isTemp && res.reg == recv.reg)) {
      _freeTemp(recv);
    }
    return res;
  }

  /// Lowers `List<int>` functional pipelines ending in `.toList()` or
  /// `.fold(init, (acc, x) => ...)` with any number of chained `.where(...)`
  /// and `.map(...)` stages into a single fused native VM loop.
  _MExpr? _tryCompileListPipeline(
    SMethodInvocation node,
    String termName,
    List<SAstNode> termArgs,
  ) {
    final stages = <(bool, String, SAstNode)>[];
    SAstNode? cur = node.target;
    while (cur is SMethodInvocation && cur.operator != '?.' && cur.target != null) {
      final mn = cur.methodName?.name;
      if (mn != 'where' && mn != 'map') break;
      final sArgs = cur.argumentList?.arguments ?? const <SAstNode>[];
      if (sArgs.length != 1 || sArgs[0] is! SFunctionExpression) return null;
      final fn = sArgs[0] as SFunctionExpression;
      final params = fn.parameters?.parameters ?? const <SFormalParameter>[];
      final body = fn.body;
      if (params.length != 1 ||
          !params[0].isRequiredPositional ||
          body is! SExpressionFunctionBody ||
          body.expression == null) {
        return null;
      }
      final pName = params[0].name?.name;
      if (pName == null) return null;
      stages.add((mn == 'where', pName, body.expression!));
      cur = cur.target;
    }
    if (cur == null) return null;

    // Validate `.fold(init, (acc, x) => expr)` closure up front.
    String? foldAccName;
    String? foldElemName;
    SAstNode? foldBodyExpr;
    if (termName == 'fold') {
      if (termArgs[1] is! SFunctionExpression) return null;
      final fn = termArgs[1] as SFunctionExpression;
      final params = fn.parameters?.parameters ?? const <SFormalParameter>[];
      final body = fn.body;
      if (params.length != 2 ||
          !params[0].isRequiredPositional ||
          !params[1].isRequiredPositional ||
          body is! SExpressionFunctionBody ||
          body.expression == null) {
        return null;
      }
      foldAccName = params[0].name?.name;
      foldElemName = params[1].name?.name;
      if (foldAccName == null || foldElemName == null) return null;
      foldBodyExpr = body.expression!;
    }

    final snap = _snapInline();
    final src = _compileExpr(cur);
    if (src == null || src.type.kind != _MTypeKind.listInt) {
      _restoreInline(snap);
      return null;
    }

    final ordered = stages.reversed.toList();
    final hasWhere = ordered.any((s) => s.$1);

    if (termName == 'toList') {
      final lenReg = _allocReg();
      _emit(_nEncABC(_nopListLen, lenReg, src.reg, 0));
      final zeroReg = _allocReg();
      _emit(_nEncAsBx(_nopLoadImm, zeroReg, 0));
      final dstReg = _allocReg();
      _emit(_nEncABC(_nopNewI64List, dstReg, lenReg, zeroReg));
      final idxReg = _allocReg();
      _emit(_nEncAsBx(_nopLoadImm, idxReg, 0));
      final outIdxReg = hasWhere ? _allocReg() : -1;
      if (outIdxReg >= 0) {
        _emit(_nEncAsBx(_nopLoadImm, outIdxReg, 0));
      }
      final curReg = _allocReg();

      final jEmpty = _emitCond2Placeholder(_nopJge, idxReg, lenReg);
      final loopStart = _ins.length;
      _emit(_nEncABC(_nopI64Get, curReg, src.reg, idxReg));

      final skipPatches = <void Function(int)>[];
      for (final (isWhere, pName, expr) in ordered) {
        _pushScope();
        _scopes.last[pName] = _MLocal(pName, curReg, _MType.int_);
        if (isWhere) {
          final jFalse = _compileBranchIfFalse(expr);
          _popScope();
          if (jFalse == null) {
            _restoreInline(snap);
            return null;
          }
          skipPatches.add(jFalse);
        } else {
          final v = _compileExpr(expr);
          _popScope();
          if (v == null || !v.type.isInt) {
            _restoreInline(snap);
            return null;
          }
          if (v.reg != curReg) {
            _emit(_nEncABC(_nopMov, curReg, v.reg, 0));
          }
          _freeTemp(v);
        }
      }

      if (hasWhere) {
        _emit(_nEncABC(_nopI64Set, dstReg, outIdxReg, curReg));
        _emit(_nEncAsBx(_nopInc, outIdxReg, 1));
      } else {
        _emit(_nEncABC(_nopI64Set, dstReg, idxReg, curReg));
      }

      for (final p in skipPatches) {
        p(_ins.length);
      }
      _emit(_nEncABC(_nopIncJlt, idxReg, lenReg, 1 + 128));
      _emit(loopStart);

      _patchWord(jEmpty, _ins.length);
      if (hasWhere) {
        _emit(_nEncABC(_nopListSetLen, dstReg, outIdxReg, 0));
      }
      _freeTemp(src);
      return _MExpr(dstReg, _MType.listInt, true);
    }

    // `.fold(init, (acc, x) => expr)`
    final initRes = _compileExpr(termArgs[0]);
    if (initRes == null || !initRes.type.isInt) {
      _restoreInline(snap);
      return null;
    }
    final accReg = _allocReg();
    _emit(_nEncABC(_nopMov, accReg, initRes.reg, 0));
    _freeTemp(initRes);

    final lenReg = _allocReg();
    _emit(_nEncABC(_nopListLen, lenReg, src.reg, 0));
    final idxReg = _allocReg();
    _emit(_nEncAsBx(_nopLoadImm, idxReg, 0));
    final curReg = _allocReg();

    final jEmpty = _emitCond2Placeholder(_nopJge, idxReg, lenReg);
    final loopStart = _ins.length;
    _emit(_nEncABC(_nopI64Get, curReg, src.reg, idxReg));

    final skipPatches = <void Function(int)>[];
    for (final (isWhere, pName, expr) in ordered) {
      _pushScope();
      _scopes.last[pName] = _MLocal(pName, curReg, _MType.int_);
      if (isWhere) {
        final jFalse = _compileBranchIfFalse(expr);
        _popScope();
        if (jFalse == null) {
          _restoreInline(snap);
          return null;
        }
        skipPatches.add(jFalse);
      } else {
        final v = _compileExpr(expr);
        _popScope();
        if (v == null || !v.type.isInt) {
          _restoreInline(snap);
          return null;
        }
        if (v.reg != curReg) {
          _emit(_nEncABC(_nopMov, curReg, v.reg, 0));
        }
        _freeTemp(v);
      }
    }

    _pushScope();
    _scopes.last[foldAccName!] = _MLocal(foldAccName, accReg, _MType.int_);
    _scopes.last[foldElemName!] = _MLocal(foldElemName, curReg, _MType.int_);
    final foldVal = _compileExpr(foldBodyExpr!);
    _popScope();
    if (foldVal == null || !foldVal.type.isInt) {
      _restoreInline(snap);
      return null;
    }
    if (foldVal.reg != accReg) {
      _emit(_nEncABC(_nopMov, accReg, foldVal.reg, 0));
    }
    _freeTemp(foldVal);

    for (final p in skipPatches) {
      p(_ins.length);
    }
    _emit(_nEncABC(_nopIncJlt, idxReg, lenReg, 1 + 128));
    _emit(loopStart);

    _patchWord(jEmpty, _ins.length);
    _freeTemp(src);
    return _MExpr(accReg, _MType.int_, true);
  }

  _InlineSnap _snapInline() => _InlineSnap(
    insLen: _ins.length,
    nextReg: _nextReg,
    maxReg: _maxReg,
    loopsLen: _loops.length,
    callPatchesLen: _callPatches.length,
    stridePatchesLen: _stridePatches.length,
    classesLen: _classes.length,
    fnTasksLen: _fnTasks.length,
    constsLen: _consts.length,
    virtSlotsLen: _virtSlots.length,
    classMap: Map<InterpretedClass, _MClassInfo>.of(_classMap),
    fnIndexByKey: Map<Object, int>.of(_fnIndexByKey),
    virtSlotMap: Map<String, _MVirtSlot>.of(_virtSlotMap),
    vtableEntries: Map<int, int>.of(_vtableEntries),
    constMap: Map<int, int>.of(_constMap),
    ctorFnIdxByClass: <int>[for (final c in _classes) c.ctorFnIdx],
  );

  void _restoreInline(_InlineSnap s) {
    _ins.removeRange(s.insLen, _ins.length);
    _nextReg = s.nextReg;
    _maxReg = s.maxReg;
    _loops.removeRange(s.loopsLen, _loops.length);
    _callPatches.removeRange(s.callPatchesLen, _callPatches.length);
    _stridePatches.removeRange(s.stridePatchesLen, _stridePatches.length);
    _classes.removeRange(s.classesLen, _classes.length);
    _fnTasks.removeRange(s.fnTasksLen, _fnTasks.length);
    _consts.removeRange(s.constsLen, _consts.length);
    _virtSlots.removeRange(s.virtSlotsLen, _virtSlots.length);
    _classMap
      ..clear()
      ..addAll(s.classMap);
    _fnIndexByKey
      ..clear()
      ..addAll(s.fnIndexByKey);
    _virtSlotMap
      ..clear()
      ..addAll(s.virtSlotMap);
    _vtableEntries
      ..clear()
      ..addAll(s.vtableEntries);
    _constMap
      ..clear()
      ..addAll(s.constMap);
    for (var i = 0; i < s.ctorFnIdxByClass.length; i++) {
      _classes[i].ctorFnIdx = s.ctorFnIdxByClass[i];
    }
  }

  /// Speculatively inlines a tiny callee at a direct-call site: expression
  /// bodies, single-`return` blocks, and single-expression-statement void
  /// bodies whose bytecode stays tiny. Params bind directly to the caller's
  /// arg regs (writes to param regs bail via `_inlineParamRegs`), `this`
  /// binds to the receiver reg. Any failure restores the snapshot taken
  /// before the attempt and falls back to a regular sub-call. Eliminates
  /// the call/ret dispatch pair (the dominant cost for small calls on the
  /// threaded interpreter) and, on the JIT, the frame hop entirely.
  _MExpr? _tryInlineCompiledCall(
    _MFnTask task,
    int? thisReg,
    List<int> argRegs,
    bool needResult,
  ) {
    final code = task.code;
    if (code == null || task.isCtor) return null;
    if (_inlineStack.contains(task.fnIdx) || _inlineDepth >= 2) return null;
    if (task.paramNames.length != argRegs.length) return null;
    if (thisReg != null && task.ownerClass == null) return null;

    // Eligible body shapes only.
    SAstNode? exprNode;
    SAstNode? stmtNode;
    SBlock? blockNode;
    final body = code.body;
    if (body is SExpressionFunctionBody && body.expression != null) {
      exprNode = body.expression;
    } else if (body is SBlockFunctionBody && body.block != null) {
      final stmts = body.block!.statements;
      if (stmts.length == 1 && stmts[0] is SReturnStatement) {
        exprNode = (stmts[0] as SReturnStatement).expression;
        if (exprNode == null) return null;
      } else if (!needResult &&
          stmts.length == 1 &&
          stmts[0] is SExpressionStatement &&
          (stmts[0] as SExpressionStatement).expression != null) {
        stmtNode = (stmts[0] as SExpressionStatement).expression;
      } else if (stmts.isNotEmpty &&
          !stmts.take(stmts.length - 1).any(_stmtHasReturn)) {
        // Multi-statement block: no nested returns before the final
        // statement, which may itself be a plain `return` handled inline.
        blockNode = body.block;
      } else {
        return null;
      }
    } else {
      return null;
    }

    final snap = _snapInline();
    final prevParamRegs = _inlineParamRegs;
    _inlineParamRegs = <int>{...prevParamRegs, ...argRegs};
    _inlineStack.add(task.fnIdx);
    _inlineDepth++;
    // Direct-inline shapes handle returns structurally; keep any outer
    // return-capture (virtual/ctor inline) out of this body's compile.
    final prevRetActive = _inlineRetActive;
    _inlineRetActive = false;
    _MExpr? res;
    var ok = true;
    _pushScope();
    try {
      for (var i = 0; i < argRegs.length; i++) {
        _scopes.last[task.paramNames[i]] = _MLocal(
          task.paramNames[i],
          argRegs[i],
          task.paramTypes[i],
        );
      }
      if (exprNode != null) {
        res = _compileExpr(exprNode);
        ok = res != null;
      } else if (blockNode != null) {
        res = const _MExpr(0, _MType.int_, false);
        final stmts = blockNode.statements;
        for (var i = 0; i < stmts.length && ok; i++) {
          final isLast = i == stmts.length - 1;
          if (isLast && stmts[i] is SReturnStatement) {
            final retExpr = (stmts[i] as SReturnStatement).expression;
            if (retExpr != null) {
              final r = _compileExpr(retExpr);
              if (r == null) {
                ok = false;
              } else {
                res = r;
              }
            }
          } else if (!_compileStmt(stmts[i])) {
            ok = false;
          }
        }
      } else {
        ok = _compileExprAsStmt(stmtNode!);
        res = const _MExpr(0, _MType.int_, false);
      }
      if (ok && _ins.length - snap.insLen > (blockNode != null ? 40 : 16)) {
        ok = false;
      }
    } catch (_) {
      ok = false;
    } finally {
      _inlineRetActive = prevRetActive;
      _popScope();
      _inlineParamRegs = prevParamRegs;
      _inlineStack.removeLast();
      _inlineDepth--;
    }
    if (!ok) {
      _restoreInline(snap);
      return null;
    }
    if (!needResult) {
      if (res!.isTemp) _freeTemp(res);
      return _MExpr(0, task.returnType, false);
    }
    return _MExpr(res!.reg, task.returnType, res.isTemp);
  }

  /// Speculatively inlines a constructor call after the object allocation:
  /// field initializers + field-param bindings + initializer list + body,
  /// with the final `RET` suppressed. Bails (snapshot restore) if the body
  /// emits any return or the expansion grows past the tiny threshold.
  bool _tryInlineCtor(
    _MFnTask task,
    _MClassInfo ci,
    int objReg,
    List<int> argRegs,
  ) {
    if (_inlineStack.contains(task.fnIdx) || _inlineDepth >= 2) return false;
    if (task.paramNames.length != argRegs.length) return false;

    final snap = _snapInline();
    final prevParamRegs = _inlineParamRegs;
    _inlineParamRegs = <int>{...prevParamRegs, ...argRegs};
    _inlineStack.add(task.fnIdx);
    _inlineDepth++;
    var ok = true;
    _pushScope();
    try {
      for (var i = 0; i < argRegs.length; i++) {
        _scopes.last[task.paramNames[i]] = _MLocal(
          task.paramNames[i],
          argRegs[i],
          task.paramTypes[i],
        );
      }
      // Capture ctor-body returns to jumps over the rest of the inline
      // expansion (return values are discarded; a scratch reg absorbs any
      // stray value write).
      final prevActive = _inlineRetActive;
      final prevReg = _inlineRetReg;
      final prevPatches = _inlineRetPatches;
      final patches = <int>[];
      final scratchReg = _allocReg();
      _inlineRetActive = true;
      _inlineRetReg = scratchReg;
      _inlineRetPatches = patches;
      try {
        ok = _compileCtorBody(
          task,
          emitRet: false,
          paramRegOf: (i) => argRegs[i + 1],
        );
      } finally {
        _inlineRetActive = prevActive;
        _inlineRetReg = prevReg;
        _inlineRetPatches = prevPatches;
      }
      if (ok) {
        for (final p in patches) {
          _patchJmpABx(p, _ins.length);
        }
        for (var w = snap.insLen; w < _ins.length; w++) {
          final op = _ins[w] & 0xFF;
          if (op == _nopRet || op == _nopRetVoid) {
            ok = false;
            break;
          }
        }
      }
      if (ok && _ins.length - snap.insLen > 32) ok = false;
    } catch (_) {
      ok = false;
    } finally {
      _popScope();
      _inlineParamRegs = prevParamRegs;
      _inlineStack.removeLast();
      _inlineDepth--;
    }
    if (!ok) _restoreInline(snap);
    return ok;
  }

  /// Compiles [task]'s body with `return` statements captured to jumps into
  /// [patches] (caller patches them to the shared end label). Scope and
  /// param bindings are the caller's responsibility. Capture state is
  /// saved/restored so nested inlines compose.
  (bool, List<int>) _compileInlineBodyCaptured(
    _MFnTask task,
    int retReg,
  ) {
    final code = task.code!;
    final prevActive = _inlineRetActive;
    final prevReg = _inlineRetReg;
    final prevPatches = _inlineRetPatches;
    final patches = <int>[];
    _inlineRetActive = true;
    _inlineRetReg = retReg;
    _inlineRetPatches = patches;
    var ok = true;
    try {
      final body = code.body;
      if (body is SExpressionFunctionBody && body.expression != null) {
        final r = _compileExpr(body.expression!);
        if (r == null) {
          ok = false;
        } else {
          if (r.reg != retReg) _emit(_nEncABC(_nopMov, retReg, r.reg, 0));
          _freeTemp(r);
        }
      } else if (body is SBlockFunctionBody && body.block != null) {
        ok = _compileStmt(body.block!);
      } else {
        ok = false;
      }
    } catch (_) {
      ok = false;
    } finally {
      _inlineRetActive = prevActive;
      _inlineRetReg = prevReg;
      _inlineRetPatches = prevPatches;
    }
    return (ok, patches);
  }

  /// Speculatively inlines a virtual call: a chain of classId guards
  /// (`OP_CLASSID_JEQ`) dispatching to each concrete impl's body inlined at
  /// this site with returns captured to the shared result reg, falling back
  /// to `OP_BAILOUT` for a class outside the closed world. Only runs in
  /// phase 2 (see [_virtInlineEnabled]); any impl that fails to inline
  /// restores the snapshot and the caller emits a plain virtual call.
  _MExpr? _tryEmitVirtualInline(
    _MVirtSlot vs,
    int recvReg,
    List<int> extraArgs,
    bool needResult,
  ) {
    // Depth 1 occurs when the enclosing method was itself inlined (e.g.
    // `_TaskControlBlock.run` inlined into `schedule`): still allow, impl
    // bodies then compile at depth 2 (nested direct inlines denied).
    if (!_virtInlineEnabled || _inlineDepth > 1) return null;

    final impls = <(int, _MFnTask)>[];
    for (final ci in _classes) {
      if (ci.klass.isAbstract) continue;
      if (!ci.klass.isSubtypeOf(vs.baseClass)) continue;
      final fnIdx = _vtableEntries[ci.classId * 1024 + vs.slot];
      if (fnIdx == null) return null;
      impls.add((ci.classId, _fnTasks[fnIdx]));
    }
    for (final (_, t) in impls) {
      if (t.code == null || t.isCtor) return null;
      if (t.paramTypes.length != extraArgs.length + 1) return null;
      if (_inlineStack.contains(t.fnIdx)) return null;
    }

    final snap = _snapInline();
    final prevParamRegs = _inlineParamRegs;
    final dst = needResult ? _allocReg() : 255;
    final retReg = needResult ? dst : _allocReg();
    if (needResult) _emit(_nEncAsBx(_nopLoadImm, dst, 0));
    final allRegs = <int>[recvReg, ...extraArgs];
    _inlineParamRegs = <int>{...prevParamRegs, ...allRegs};
    final endPatches = <int>[];
    var ok = true;
    for (final (classId, task) in impls) {
      if (!ok) break;
      _emit(_nEncABC(_nopClassidJeq, recvReg, 0, 0));
      _emit(classId);
      final guardTargetPos = _ins.length;
      _emit(0);
      final nextCheckPos = _emitJmpPlaceholder(_nopJmp);
      _patchWord(guardTargetPos, _ins.length);
      _pushScope();
      _inlineStack.add(task.fnIdx);
      _inlineDepth++;
      try {
        for (var i = 0; i < allRegs.length; i++) {
          _scopes.last[task.paramNames[i]] = _MLocal(
            task.paramNames[i],
            allRegs[i],
            task.paramTypes[i],
          );
        }
        final wordsBefore = _ins.length;
        final (bok, patches) = _compileInlineBodyCaptured(task, retReg);
        ok = bok && (_ins.length - wordsBefore <= 96);
        endPatches.addAll(patches);
      } catch (_) {
        ok = false;
      } finally {
        _popScope();
        _inlineStack.removeLast();
        _inlineDepth--;
      }
      if (ok) {
        endPatches.add(_emitJmpPlaceholder(_nopJmp));
        _patchJmpABx(nextCheckPos, _ins.length);
      }
    }
    _inlineParamRegs = prevParamRegs;
    if (!needResult) _freeTemp(_MExpr(retReg, _MType.int_, true));
    if (!ok) {
      _restoreInline(snap);
      return null;
    }
    _emit(_nEncABC(_nopBailout, 0, 0, 0));
    for (final p in endPatches) {
      _patchJmpABx(p, _ins.length);
    }
    return _MExpr(dst == 255 ? 0 : dst, vs.returnType, needResult);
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
    final inlined = _tryInlineCompiledCall(task, thisReg, argRegs, needResult);
    if (inlined != null) {
      for (var i = temps.length - 1; i >= 0; i--) {
        // Keep the result temp alive when it aliases an arg temp (identity
        // inline): the caller frees it via the returned _MExpr.
        if (inlined.isTemp && temps[i].reg == inlined.reg) continue;
        _freeTemp(temps[i]);
      }
      return inlined;
    }
    final dst = needResult ? _allocReg() : 255;
    _emitSubCall(dst, fnIdx, argRegs);
    for (var i = temps.length - 1; i >= 0; i--) {
      _freeTemp(temps[i]);
    }
    return _MExpr(dst == 255 ? 0 : dst, task.returnType, needResult);
  }
}
