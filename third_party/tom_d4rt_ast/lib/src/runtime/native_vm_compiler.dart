part of 'fast_compiler.dart';

// Opcode constants mirroring `native/d4rt_vm.cpp`.
const int _nopRet = 0;
const int _nopRetVoid = 1;
const int _nopLoadImm = 2;
const int _nopLoadConst = 3;
const int _nopMov = 4;
const int _nopAdd = 5;
const int _nopSub = 6;
const int _nopMul = 7;
const int _nopTdiv = 8;
const int _nopMod = 9;
const int _nopAnd = 10;
const int _nopOr = 11;
const int _nopXor = 12;
const int _nopShl = 13;
const int _nopShr = 14;
const int _nopUshr = 15;
const int _nopAddImm = 16;
const int _nopSubImm = 17;
const int _nopMulImm = 18;
const int _nopAndConst = 19;
const int _nopShrImm = 20;
const int _nopShlImm = 21;
const int _nopInc = 22;
const int _nopNeg = 23;
const int _nopBitNot = 24;
const int _nopJmp = 25;
const int _nopJlt = 26;
const int _nopJle = 27;
const int _nopJgt = 28;
const int _nopJge = 29;
const int _nopJeq = 30;
const int _nopJne = 31;
const int _nopJltImm = 32;
const int _nopJleImm = 33;
const int _nopJgtImm = 34;
const int _nopJgeImm = 35;
const int _nopJeqImm = 36;
const int _nopJneImm = 37;
const int _nopIncJlt = 38;
const int _nopIncJle = 39;
const int _nopAddRegJle = 40;
const int _nopNewI64List = 41;
const int _nopNewU8List = 42;
const int _nopI64Get = 43;
const int _nopI64Set = 44;
const int _nopU8Get = 45;
const int _nopU8Set = 46;
const int _nopU8SetImm = 47;
const int _nopI64GetJlt = 48;
const int _nopI64GetJgt = 49;
const int _nopU8GetJfalse = 50;
const int _nopU8GetJtrue = 51;
const int _nopCallSelf1 = 52;
const int _nopCallSelf2 = 53;
const int _nopCallSelf3 = 54;
const int _nopCallSub1 = 55;
const int _nopBailout = 56;
const int _nopCallSub0 = 57;
const int _nopCallSub2 = 58;
const int _nopCallSub3 = 59;
const int _nopCallSubN = 60;
const int _nopNewObj = 61;
const int _nopObjGet = 62;
const int _nopObjSet = 63;
const int _nopCallVirt0 = 64;
const int _nopCallVirt1 = 65;
const int _nopCallVirt2 = 66;
const int _nopVecNew = 67;
const int _nopVecPush = 68;
const int _nopVecAddAll = 69;
const int _nopVecLen = 70;
const int _nopVecGet = 71;
const int _nopVecSet = 72;
const int _nopNewPtrList = 73;
const int _nopObjInc = 74;
const int _nopObjBinopImm = 75;
const int _nopObjBinopReg = 76;
const int _nopObjgetJeqImm = 77;
const int _nopObjgetJneImm = 78;
const int _nopListLen = 79;
const int _nopListCopy = 80;
const int _nopClassidJeq = 81;
const int _nopListSetLen = 82;
const int _nopI64Sort = 83;
const int _nopI64SortCmp = 84;

@pragma('vm:prefer-inline')
int _nEncABC(int op, int a, int b, int c) =>
    (op & 0xFF) | ((a & 0xFF) << 8) | ((b & 0xFF) << 16) | ((c & 0xFF) << 24);

@pragma('vm:prefer-inline')
int _nEncABx(int op, int a, int bx) =>
    (op & 0xFF) | ((a & 0xFF) << 8) | ((bx & 0xFFFF) << 16);

@pragma('vm:prefer-inline')
int _nEncAsBx(int op, int a, int sbx) =>
    (op & 0xFF) | ((a & 0xFF) << 8) | (((sbx + 32768) & 0xFFFF) << 16);

enum _NvType { int_, bool_, listInt, listBool, vecInt }

enum _NvEntryKind {
  /// `int fn(int a0)`
  int1,

  /// `List<int> fn(int a0)` returning a 2-element `<int>[r0, r1]`
  int1RetPair,

  /// `List<int> fn(List<int> a0)` using arena growable int64 vectors
  vecInt1,

  /// `int method()` reading 1 `this` `int` field (passed as reg 0)
  thisIntField0,

  /// `int method()` reading 1 `this` `List<int>` field (ptr in reg 0, len in reg 1)
  thisListInt0,

  /// `void fn(List<int> a, int lo, int hi)` mutating `a` in place
  listIntIntInt3,
}

class _NvLocal {
  final String name;
  final int reg;
  final _NvType type;
  const _NvLocal(this.name, this.reg, this.type);
}

class _NvExpr {
  final int reg;
  final _NvType type;
  final bool isTemp;
  const _NvExpr(this.reg, this.type, this.isTemp);
}

class _NvLoop {
  final List<int> breakPatches = <int>[];
  final List<int> continuePatches = <int>[];
}

/// Native C++ `[[clang::musttail]]` bytecode artifact for a synchronous
/// [FunctionCode], executed via `dart:ffi` (`isLeaf: true`).
class NativeBytecodeFunction {
  final Object codePtr;
  final Object constsPtr;
  final _NvEntryKind entryKind;
  final String? thisFieldName;
  final int retPairSecondReg;
  final bool returnsVoid;

  // Reusable native scratch buffer for marshaling Dart `List<int>` args/fields.
  Object? _scratchBuf;
  int _scratchCap = 0;
  Int64List? _scratchView;
  int _scratchAddr = 0;

  // Monomorphic IC for `this` field lookup (normal or `late`).
  InterpretedClass? _icKlass;
  int _icSlot = -1;
  InterpretedInstance? _icLateInst;
  LateVariable? _icLateVar;

  NativeBytecodeFunction({
    required this.codePtr,
    required this.constsPtr,
    required this.entryKind,
    this.thisFieldName,
    this.retPairSecondReg = 0,
    this.returnsVoid = false,
  });

  Object _ensureScratch(int len) {
    if (_scratchBuf != null && _scratchCap >= len) return _scratchBuf!;
    var cap = _scratchCap == 0 ? 256 : _scratchCap;
    while (cap < len) {
      cap <<= 1;
    }
    final buf = NativeVmFfi.allocScratchI64(cap)!;
    _scratchBuf = buf;
    _scratchCap = cap;
    _scratchView = NativeVmFfi.asI64View(buf, cap);
    _scratchAddr = NativeVmFfi.pointerAddress(buf);
    return buf;
  }

  Object? _readThisField(InterpretedInstance inst) {
    final name = thisFieldName!;
    if (identical(inst, _icLateInst)) return _icLateVar!.value;
    final k = inst.klass;
    if (identical(k, _icKlass) && _icSlot >= 0) {
      return inst.fastGetSlot(k, _icSlot);
    }
    final slot = k.fastFieldSlotOf(name);
    if (slot != null) {
      _icKlass = k;
      _icSlot = slot;
      return inst.fastGetSlot(k, slot);
    }
    final lv = inst.rawLateField(name);
    if (lv != null) {
      _icLateInst = inst;
      _icLateVar = lv;
      return lv.value;
    }
    throw const _BailoutException();
  }

  Object? invoke0(Object? thisVal) {
    if (thisVal is! InterpretedInstance) throw const _BailoutException();
    final fv = _readThisField(thisVal);
    if (entryKind == _NvEntryKind.thisIntField0) {
      if (fv is! int) throw const _BailoutException();
      final res = NativeVmFfi.exec1(codePtr, constsPtr, fv);
      if (NativeVmFfi.lastError != 0) throw const _BailoutException();
      return returnsVoid ? null : res;
    }
    if (entryKind == _NvEntryKind.thisListInt0) {
      final raw = fv is BridgedInstance ? fv.nativeObject : fv;
      if (raw is! List) throw const _BailoutException();
      final len = raw.length;
      _ensureScratch(len);
      NativeVmFfi.copyListToI64View(raw, _scratchView!, len);
      final res = NativeVmFfi.exec2(
        codePtr,
        constsPtr,
        _scratchAddr,
        len,
      );
      if (NativeVmFfi.lastError != 0) throw const _BailoutException();
      return returnsVoid ? null : res;
    }
    throw const _BailoutException();
  }

  Object? invoke1(Object? a0) {
    if (entryKind == _NvEntryKind.vecInt1) {
      final raw = a0 is BridgedInstance ? a0.nativeObject : a0;
      if (raw is! List) throw const _BailoutException();
      final len = raw.length;
      final buf = _ensureScratch(len);
      NativeVmFfi.copyListToI64View(raw, _scratchView!, len);
      final out = NativeVmFfi.execVec1AndCopyOut(codePtr, constsPtr, buf, len);
      if (NativeVmFfi.lastError != 0) throw const _BailoutException();
      return out;
    }
    if (a0 is! int) throw const _BailoutException();
    final res = NativeVmFfi.exec1(codePtr, constsPtr, a0);
    if (NativeVmFfi.lastError != 0) throw const _BailoutException();
    if (entryKind == _NvEntryKind.int1RetPair) {
      final r1 = NativeVmFfi.readReg(retPairSecondReg);
      return <int>[res, r1];
    }
    return returnsVoid ? null : res;
  }

  Object? tryInvoke1External(Object? a0) {
    try {
      return invoke1(a0);
    } on _BailoutException {
      return AstFastCompiler.kNotHandled;
    }
  }

  Object? invoke3(Object? a0, Object? a1, Object? a2) {
    if (entryKind != _NvEntryKind.listIntIntInt3) {
      throw const _BailoutException();
    }
    final raw = a0 is BridgedInstance ? a0.nativeObject : a0;
    if (raw is! List || a1 is! int || a2 is! int) {
      throw const _BailoutException();
    }
    final len = raw.length;
    _ensureScratch(len);
    NativeVmFfi.copyListToI64View(raw, _scratchView!, len);
    final res = NativeVmFfi.exec3(
      codePtr,
      constsPtr,
      _scratchAddr,
      a1,
      a2,
    );
    if (NativeVmFfi.lastError != 0) throw const _BailoutException();
    NativeVmFfi.copyI64ViewToList(_scratchView!, raw, len);
    return returnsVoid ? null : res;
  }
}

/// Compiles eligible pure-numeric / typed-list / self-recursive [FunctionCode]
/// into [NativeBytecodeFunction] for the C++ `[[clang::musttail]]` VM.
class _NativeVmCompiler {
  final FunctionCode code;
  final InterpretedClass? ownerClass;
  final String? fnName;

  final List<int> _ins = <int>[];
  final List<int> _consts = <int>[];
  final Map<int, int> _constMap = <int, int>{};

  int _nextReg = 0;
  int _maxReg = 0;
  final List<Map<String, _NvLocal>> _scopes = <Map<String, _NvLocal>>[];
  final List<_NvLoop> _loops = <_NvLoop>[];

  // Track self-recursion call patches (filled once `_maxReg` stride is known).
  final List<int> _self1Patches = <int>[];
  final List<int> _self3StridePatches = <int>[];

  // Optional `this` field bound to entry register 0 (and length in reg 1 for List<int>).
  String? _thisFieldName;
  _NvType? _thisFieldType;
  int _thisFieldReg = -1;
  int _thisListLenReg = -1;

  bool _returnsIntPair = false;
  int _retPairSecondReg = 0;
  bool _returnsVoid = false;
  int _paramCount = 0;
  _NvEntryKind? _entryKind;

  final bool onlyIfLoopOrRecursive;
  bool _hasLoopOrCall = false;

  _NativeVmCompiler(this.code, {this.onlyIfLoopOrRecursive = false})
      : ownerClass = code.ownerType is InterpretedClass
            ? code.ownerType as InterpretedClass
            : null,
        fnName = code.name;

  int _allocReg() {
    final r = _nextReg++;
    if (_nextReg > _maxReg) _maxReg = _nextReg;
    return r;
  }

  void _freeTemp(_NvExpr e) {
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

  void _pushScope() => _scopes.add(<String, _NvLocal>{});
  void _popScope() => _scopes.removeLast();

  _NvLocal? _lookup(String name) {
    for (var i = _scopes.length - 1; i >= 0; i--) {
      final hit = _scopes[i][name];
      if (hit != null) return hit;
    }
    return null;
  }

  _NvLocal _declare(String name, _NvType type) {
    final r = _allocReg();
    final loc = _NvLocal(name, r, type);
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

  static _NvType? _typeFromAnn(STypeAnnotation? t) {
    if (t is! SNamedType || t.importPrefix != null || t.isNullable) return null;
    switch (t.name?.name) {
      case 'int':
        return _NvType.int_;
      case 'bool':
        return _NvType.bool_;
      case 'List':
        final args = t.typeArguments?.arguments;
        if (args != null && args.length == 1 && args[0] is SNamedType) {
          final a = args[0] as SNamedType;
          if (!a.isNullable && a.importPrefix == null) {
            if (a.name?.name == 'int') return _NvType.listInt;
            if (a.name?.name == 'bool') return _NvType.listBool;
          }
        }
        return null;
      default:
        return null;
    }
  }

  _NvType? _lookupOwnerFieldType(String name) {
    InterpretedClass? cur = ownerClass;
    while (cur != null) {
      for (final decl in cur.fieldDeclarations) {
        if (decl.isStatic) continue;
        final t = _typeFromAnn(decl.fields?.type);
        if (t == null) continue;
        for (final v in decl.fields?.variables ?? const <SVariableDeclaration>[]) {
          if (v.name?.name == name) return t;
        }
      }
      cur = cur.superclass;
    }
    return null;
  }

  NativeBytecodeFunction? compile() {
    if (!NativeVmFfi.isAvailable) return null;
    if (code.isAsync ||
        code.isGenerator ||
        code.isAsyncGenerator ||
        code.isAbstract ||
        code.isInitializer ||
        code.isGetter ||
        code.isSetter) {
      return null;
    }
    if (code.redirectedFactoryTarget != null) return null;
    if (code.typeParameterNames.isNotEmpty) return null;
    final retApplied = code.declaredReturnTypeApplied;
    if (retApplied != null &&
        retApplied.name != 'List' &&
        retApplied.name != 'List<int>') {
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
    final retTag = _computeReturnTypeTag(code.declaredReturnType);
    final retName = retApplied?.name ?? code.declaredReturnType?.name;
    _returnsVoid = retName == 'void';
    if (retName == 'List' || retName == 'List<int>' || retTag == _kTypeList) {
      _returnsIntPair = true;
    } else if (retTag != _kTypeInt && retTag != _kTypeAny && !_returnsVoid) {
      return null;
    }

    final assigned = <String>{};
    if (!AstFastCompiler._scanSafety(
      bodyNode,
      assigned,
      allowLoopControlFlow: !isExprBody,
    )) {
      return null;
    }

    _pushScope();
    _paramCount = params.length;

    if (params.isEmpty) {
      // 0-arg method on a class: reserve reg 0 (and reg 1 for list length) lazily
      // when a single `this` field (`int` or `List<int>`) is referenced.
      if (ownerClass == null) return null;
      _thisFieldReg = _allocReg(); // reg 0
      _thisListLenReg = _allocReg(); // reg 1
    } else if (params.length == 1) {
      final p0 = params[0];
      if (!p0.isRequiredPositional) return null;
      final t0 = _typeFromAnn(p0.type);
      final n0 = p0.name?.name;
      if (n0 == null) return null;
      if (t0 == _NvType.int_) {
        _declare(n0, _NvType.int_); // reg 0
        _entryKind = _returnsIntPair
            ? _NvEntryKind.int1RetPair
            : _NvEntryKind.int1;
      } else if (t0 == _NvType.listInt && !_returnsVoid && retTag != _kTypeInt) {
        _declare(n0, _NvType.vecInt); // reg 0 = Vec*
        _entryKind = _NvEntryKind.vecInt1;
      } else {
        return null;
      }
    } else if (params.length == 3) {
      final t0 = _typeFromAnn(params[0].type);
      final t1 = _typeFromAnn(params[1].type);
      final t2 = _typeFromAnn(params[2].type);
      final n0 = params[0].name?.name;
      final n1 = params[1].name?.name;
      final n2 = params[2].name?.name;
      if (t0 != _NvType.listInt ||
          t1 != _NvType.int_ ||
          t2 != _NvType.int_ ||
          n0 == null ||
          n1 == null ||
          n2 == null) {
        return null;
      }
      _declare(n0, _NvType.listInt); // reg 0
      _declare(n1, _NvType.int_); // reg 1
      _declare(n2, _NvType.int_); // reg 2
      _entryKind = _NvEntryKind.listIntIntInt3;
    } else {
      return null;
    }

    if (isExprBody) {
      final r = _compileExpr(bodyNode);
      if (r == null || r.type != _NvType.int_) return null;
      _emit(_nEncABC(_nopRet, r.reg, 0, 0));
      _freeTemp(r);
    } else {
      if (!_compileStmt(bodyNode)) return null;
      // Always append RET_VOID: the last *word* may be a 2-word op operand
      // aliasing RET/RET_VOID, which would drop the return entirely. The
      // appended word is dead when the body already returns.
      _emit(_nEncABC(_nopRetVoid, 0, 0, 0));
    }
    _popScope();

    if (params.isEmpty) {
      if (_thisFieldName == null) return null;
      _entryKind = _thisFieldType == _NvType.int_
          ? _NvEntryKind.thisIntField0
          : _NvEntryKind.thisListInt0;
    }

    if (onlyIfLoopOrRecursive && !_hasLoopOrCall) return null;
    if (_entryKind == null || _maxReg > 240 || _ins.length > 65000) {
      return null;
    }

    // Patch self-recursion frame strides now that `_maxReg` is finalized.
    final stride = _maxReg;
    for (final pos in _self1Patches) {
      _ins[pos] = (_ins[pos] & 0x00FFFFFF) | ((stride & 0xFF) << 24);
    }
    for (final pos in _self3StridePatches) {
      _ins[pos] = (_ins[pos] & 0xFF) | ((stride & 0xFFFFFF) << 8);
    }

    final codePtr = NativeVmFfi.allocCode(Uint32List.fromList(_ins));
    final constsPtr = NativeVmFfi.allocI64(Int64List.fromList(_consts));
    if (codePtr == null || constsPtr == null) return null;

    return NativeBytecodeFunction(
      codePtr: codePtr,
      constsPtr: constsPtr,
      entryKind: _entryKind!,
      thisFieldName: _thisFieldName,
      retPairSecondReg: _retPairSecondReg,
      returnsVoid: _returnsVoid,
    );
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
      final annType = _typeFromAnn(dl.type);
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
        final eff = annType ?? res.type;
        if (eff != res.type) return false;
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
      if (expr is SListLiteral && expr.elements.length == 2 && _paramCount == 1) {
        final e0 = _compileExpr(expr.elements[0]);
        final e1 = _compileExpr(expr.elements[1]);
        if (e0 == null ||
            e1 == null ||
            e0.type != _NvType.int_ ||
            e1.type != _NvType.int_) {
          return false;
        }
        _returnsIntPair = true;
        _entryKind = _NvEntryKind.int1RetPair;
        // Save second element in a dedicated register and return first!
        if (_retPairSecondReg == 0) _retPairSecondReg = _allocReg();
        _emit(_nEncABC(_nopMov, _retPairSecondReg, e1.reg, 0));
        _emit(_nEncABC(_nopRet, e0.reg, 0, 0));
        _freeTemp(e1);
        _freeTemp(e0);
        return true;
      }
      final r = _compileExpr(expr);
      if (r == null ||
          (r.type != _NvType.int_ &&
              !(r.type == _NvType.vecInt && _entryKind == _NvEntryKind.vecInt1))) {
        return false;
      }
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

    if (node is SDoStatement && node.condition != null && node.body != null) {
      final loopStart = _ins.length;
      final loop = _NvLoop();
      _loops.add(loop);
      if (!_compileStmt(node.body!)) {
        _loops.removeLast();
        return false;
      }
      final condPc = _ins.length;
      for (final p in loop.continuePatches) {
        _patchJmpABx(p, condPc);
      }
      if (node.condition is SBooleanLiteral &&
          (node.condition as SBooleanLiteral).value) {
        _emit(_nEncABx(_nopJmp, 0, loopStart));
      } else {
        final jTrue = _compileBranchIfTrue(node.condition!);
        if (jTrue == null) {
          _loops.removeLast();
          return false;
        }
        jTrue(loopStart);
      }
      final exitPc = _ins.length;
      for (final p in loop.breakPatches) {
        _patchJmpABx(p, exitPc);
      }
      _loops.removeLast();
      return true;
    }

    if (node is SForStatement) return _compileForStmt(node);

    if (node is SBreakStatement) {
      if (node.label != null || _loops.isEmpty) return false;
      _loops.last.breakPatches.add(_emitJmpPlaceholder(_nopJmp));
      return true;
    }

    if (node is SContinueStatement) {
      if (node.label != null || _loops.isEmpty) return false;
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

    // Try fused int for-loop: `for (var i = init; i < lim; i++)` / `i <= lim; i += step`
    final fused = _tryCompileFusedFor(parts, body);
    if (fused != null) return fused;

    _pushScope();
    final d = dl.variables[0];
    final name = d.name?.name;
    if (name == null || d.initializer == null) {
      _popScope();
      return false;
    }
    final initRes = _compileExpr(d.initializer!);
    if (initRes == null || initRes.type != _NvType.int_) {
      _popScope();
      return false;
    }
    final loc = _declare(name, _NvType.int_);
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

  bool? _tryCompileFusedFor(SForPartsWithDeclarations parts, SAstNode body) {
    if (parts.updaters.length != 1) return null;
    final cond = parts.condition;
    if (cond is! SBinaryExpression) return null;
    final op = cond.operator;
    if (op != '<' && op != '<=') return null;
    final decl = parts.variables!.variables[0];
    final varName = decl.name?.name;
    if (varName == null || decl.initializer == null) return null;
    if (cond.leftOperand is! SSimpleIdentifier ||
        (cond.leftOperand as SSimpleIdentifier).name != varName ||
        cond.rightOperand == null) {
      return null;
    }

    // Check updater: `i++`, `++i`, `i += const`, or `i += stepLocal` (e.g. `m += p` in Sieve!).
    int? constStep;
    String? regStepName;
    final upd = parts.updaters[0];
    if ((upd is SPostfixExpression || upd is SPrefixExpression) &&
        ((upd is SPostfixExpression && upd.operator == '++') ||
            (upd is SPrefixExpression && upd.operator == '++'))) {
      final opnd = upd is SPostfixExpression
          ? upd.operand
          : (upd as SPrefixExpression).operand;
      if (opnd is SSimpleIdentifier && opnd.name == varName) constStep = 1;
    } else if (upd is SAssignmentExpression &&
        upd.operator == '+=' &&
        upd.leftHandSide is SSimpleIdentifier &&
        (upd.leftHandSide as SSimpleIdentifier).name == varName) {
      if (upd.rightHandSide is SIntegerLiteral) {
        final v = (upd.rightHandSide as SIntegerLiteral).value;
        if (v != null && v >= 1 && v <= 127) constStep = v;
      } else if (upd.rightHandSide is SSimpleIdentifier && op == '<=') {
        regStepName = (upd.rightHandSide as SSimpleIdentifier).name;
      }
    }
    if (constStep == null && regStepName == null) return null;

    // Limit must be a simple local/field/literal (loop-invariant).
    final limNode = cond.rightOperand!;
    if (limNode is! SSimpleIdentifier && limNode is! SIntegerLiteral) {
      return null;
    }

    _pushScope();
    final initRes = _compileExpr(decl.initializer!);
    if (initRes == null || initRes.type != _NvType.int_) {
      _popScope();
      return null;
    }
    final idxLoc = _declare(varName, _NvType.int_);
    if (initRes.reg != idxLoc.reg) {
      _emit(_nEncABC(_nopMov, idxLoc.reg, initRes.reg, 0));
    }
    _freeTemp(initRes);

    final limRes = _compileExpr(limNode);
    if (limRes == null || limRes.type != _NvType.int_) {
      _popScope();
      return null;
    }
    final limReg = _allocReg();
    _emit(_nEncABC(_nopMov, limReg, limRes.reg, 0));
    _freeTemp(limRes);

    int stepReg = -1;
    if (regStepName != null) {
      final sl = _lookup(regStepName);
      if (sl == null || sl.type != _NvType.int_) {
        _popScope();
        return null;
      }
      stepReg = sl.reg;
    }

    final skipPatch = _emitCond2Placeholder(
      op == '<' ? _nopJge : _nopJgt,
      idxLoc.reg,
      limReg,
    );
    final loopStart = _ins.length;
    final loop = _NvLoop();
    _loops.add(loop);

    if (!_compileStmt(body)) {
      _loops.removeLast();
      _popScope();
      return false;
    }

    final contPc = _ins.length;
    for (final p in loop.continuePatches) {
      _patchJmpABx(p, contPc);
    }
    if (constStep != null) {
      _emit(
        _nEncABC(
          op == '<' ? _nopIncJlt : _nopIncJle,
          idxLoc.reg,
          limReg,
          constStep + 128,
        ),
      );
      _emit(loopStart);
    } else {
      _emit(_nEncABC(_nopAddRegJle, idxLoc.reg, limReg, stepReg));
      _emit(loopStart);
    }

    final exitPc = _ins.length;
    _patchWord(skipPatch, exitPc);
    for (final p in loop.breakPatches) {
      _patchJmpABx(p, exitPc);
    }
    _loops.removeLast();
    _popScope();
    return true;
  }

  // -------------------------------------------------------------------------
  // Fused conditional branches
  // -------------------------------------------------------------------------

  void Function(int target)? _compileBranchIfFalse(SAstNode cond) {
    if (cond is SParenthesizedExpression && cond.expression != null) {
      return _compileBranchIfFalse(cond.expression!);
    }
    if (cond is SIndexExpression && cond.target != null && cond.index != null) {
      final t = _compileExpr(cond.target!);
      if (t != null && t.type == _NvType.listBool) {
        final ix = _compileExpr(cond.index!);
        if (ix != null && ix.type == _NvType.int_) {
          final p = _emitCond2Placeholder(_nopU8GetJfalse, t.reg, ix.reg);
          _freeTemp(ix);
          _freeTemp(t);
          return (target) => _patchWord(p, target);
        }
        return null;
      }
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
      if (op == '<' ||
          op == '<=' ||
          op == '>' ||
          op == '>=' ||
          op == '==' ||
          op == '!=') {
        final l = _compileExpr(cond.leftOperand!);
        if (l == null || l.type != _NvType.int_) return null;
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
        if (r == null || r.type != _NvType.int_) return null;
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
    return null;
  }

  void Function(int target)? _compileBranchIfTrue(SAstNode cond) {
    if (cond is SParenthesizedExpression && cond.expression != null) {
      return _compileBranchIfTrue(cond.expression!);
    }
    if (cond is SBinaryExpression &&
        cond.leftOperand != null &&
        cond.rightOperand != null) {
      final op = cond.operator;
      if (op == '<' ||
          op == '<=' ||
          op == '>' ||
          op == '>=' ||
          op == '==' ||
          op == '!=') {
        final l = _compileExpr(cond.leftOperand!);
        if (l == null || l.type != _NvType.int_) return null;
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
        if (r == null || r.type != _NvType.int_) return null;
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
    return null;
  }

  // -------------------------------------------------------------------------
  // Expressions
  // -------------------------------------------------------------------------

  bool _compileExprAsStmt(SAstNode expr) {
    if (expr is SPostfixExpression &&
        (expr.operator == '++' || expr.operator == '--') &&
        expr.operand is SSimpleIdentifier) {
      final loc = _lookup((expr.operand as SSimpleIdentifier).name);
      if (loc != null && loc.type == _NvType.int_) {
        _emit(_nEncAsBx(_nopInc, loc.reg, expr.operator == '++' ? 1 : -1));
        return true;
      }
    }
    if (expr is SPrefixExpression &&
        (expr.operator == '++' || expr.operator == '--') &&
        expr.operand is SSimpleIdentifier) {
      final loc = _lookup((expr.operand as SSimpleIdentifier).name);
      if (loc != null && loc.type == _NvType.int_) {
        _emit(_nEncAsBx(_nopInc, loc.reg, expr.operator == '++' ? 1 : -1));
        return true;
      }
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

  _NvExpr? _compileExpr(SAstNode node) {
    if (node is SParenthesizedExpression && node.expression != null) {
      return _compileExpr(node.expression!);
    }

    if (node is SIntegerLiteral && node.value != null) {
      final v = node.value!;
      final r = _allocReg();
      if (v >= -32768 && v <= 32767) {
        _emit(_nEncAsBx(_nopLoadImm, r, v));
      } else {
        _emit(_nEncABx(_nopLoadConst, r, _addConst(v)));
      }
      return _NvExpr(r, _NvType.int_, true);
    }

    if (node is SBooleanLiteral) {
      final r = _allocReg();
      _emit(_nEncAsBx(_nopLoadImm, r, node.value ? 1 : 0));
      return _NvExpr(r, _NvType.bool_, true);
    }

    if (node is SSimpleIdentifier) {
      final name = node.name;
      final loc = _lookup(name);
      if (loc != null) return _NvExpr(loc.reg, loc.type, false);
      // Single read-only `this` field (`int` or `List<int>`) on 0-arg method!
      if (_paramCount == 0 && ownerClass != null) {
        if (_thisFieldName == name) {
          return _NvExpr(_thisFieldReg, _thisFieldType!, false);
        }
        if (_thisFieldName == null) {
          final ft = _lookupOwnerFieldType(name);
          if (ft == _NvType.int_ || ft == _NvType.listInt) {
            _thisFieldName = name;
            _thisFieldType = ft;
            return _NvExpr(_thisFieldReg, ft!, false);
          }
        }
      }
      return null;
    }

    if (node is SPrefixExpression && node.operand != null) {
      final inner = _compileExpr(node.operand!);
      if (inner == null || inner.type != _NvType.int_) return null;
      if (node.operator == '-') {
        final dst = _allocReg();
        _emit(_nEncABC(_nopNeg, dst, inner.reg, 0));
        _freeTemp(inner);
        return _NvExpr(dst, _NvType.int_, true);
      }
      if (node.operator == '~') {
        final dst = _allocReg();
        _emit(_nEncABC(_nopBitNot, dst, inner.reg, 0));
        _freeTemp(inner);
        return _NvExpr(dst, _NvType.int_, true);
      }
      return null;
    }

    if (node is SPrefixedIdentifier &&
        node.prefix != null &&
        node.identifier?.name == 'length') {
      final t = _compileExpr(node.prefix!);
      if (t != null &&
          t.type == _NvType.listInt &&
          t.reg == _thisFieldReg &&
          _thisListLenReg >= 0) {
        return _NvExpr(_thisListLenReg, _NvType.int_, false);
      }
      if (t != null && t.type == _NvType.vecInt) {
        final dst = _allocReg();
        _emit(_nEncABC(_nopVecLen, dst, t.reg, 0));
        _freeTemp(t);
        return _NvExpr(dst, _NvType.int_, true);
      }
      return null;
    }

    if (node is SListLiteral && node.elements.isEmpty) {
      final ta = node.typeArguments?.arguments;
      if (ta != null &&
          ta.length == 1 &&
          ta[0] is SNamedType &&
          (ta[0] as SNamedType).name?.name == 'int') {
        final dst = _allocReg();
        _emit(_nEncABC(_nopVecNew, dst, 8, 0));
        return _NvExpr(dst, _NvType.vecInt, true);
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
      if (ix == null || ix.type != _NvType.int_) return null;
      if (t.type == _NvType.listInt) {
        final dst = _allocReg();
        _emit(_nEncABC(_nopI64Get, dst, t.reg, ix.reg));
        _freeTemp(ix);
        _freeTemp(t);
        return _NvExpr(dst, _NvType.int_, true);
      }
      if (t.type == _NvType.vecInt) {
        final dst = _allocReg();
        _emit(_nEncABC(_nopVecGet, dst, t.reg, ix.reg));
        _freeTemp(ix);
        _freeTemp(t);
        return _NvExpr(dst, _NvType.int_, true);
      }
      if (t.type == _NvType.listBool) {
        final dst = _allocReg();
        _emit(_nEncABC(_nopU8Get, dst, t.reg, ix.reg));
        _freeTemp(ix);
        _freeTemp(t);
        return _NvExpr(dst, _NvType.bool_, true);
      }
      return null;
    }

    if (node is SBinaryExpression &&
        node.leftOperand != null &&
        node.rightOperand != null) {
      final op = node.operator;
      final l = _compileExpr(node.leftOperand!);
      if (l == null || l.type != _NvType.int_) return null;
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
          return _NvExpr(dst, _NvType.int_, true);
        }
        if ((op == '>>' || op == '<<') && imm >= 0 && imm <= 63) {
          final dst = _allocReg();
          _emit(_nEncABC(op == '>>' ? _nopShrImm : _nopShlImm, dst, l.reg, imm));
          _freeTemp(l);
          return _NvExpr(dst, _NvType.int_, true);
        }
        if (op == '&') {
          final ci = _addConst(imm);
          if (ci < 256) {
            final dst = _allocReg();
            _emit(_nEncABC(_nopAndConst, dst, l.reg, ci));
            _freeTemp(l);
            return _NvExpr(dst, _NvType.int_, true);
          }
        }
      }
      final r = _compileExpr(node.rightOperand!);
      if (r == null || r.type != _NvType.int_) return null;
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
      return _NvExpr(dst, _NvType.int_, true);
    }

    if (node is SAssignmentExpression) return _compileAssignment(node);
    if (node is SMethodInvocation) {
      return _compileMethodInvocation(node, needResult: true);
    }
    if (node is SInstanceCreationExpression) {
      final ctor = node.constructorName;
      final typeNode = ctor?.type;
      final typeName = typeNode?.name?.name;
      final ctorName = ctor?.name?.name;
      final args = node.argumentList?.arguments ?? const <SAstNode>[];
      if (typeName == 'List' &&
          ctorName == 'filled' &&
          args.length == 2 &&
          args[0] is! SNamedArgument &&
          args[1] is! SNamedArgument) {
        final ta = typeNode?.typeArguments?.arguments;
        final elem = (ta != null && ta.length == 1 && ta[0] is SNamedType)
            ? (ta[0] as SNamedType).name?.name
            : null;
        if (elem == 'int') {
          final nRes = _compileExpr(args[0]);
          final vRes = _compileExpr(args[1]);
          if (nRes != null &&
              vRes != null &&
              nRes.type == _NvType.int_ &&
              vRes.type == _NvType.int_) {
            final dst = _allocReg();
            _emit(_nEncABC(_nopNewI64List, dst, nRes.reg, vRes.reg));
            _freeTemp(vRes);
            _freeTemp(nRes);
            return _NvExpr(dst, _NvType.listInt, true);
          }
        } else if (elem == 'bool' && args[1] is SBooleanLiteral) {
          final nRes = _compileExpr(args[0]);
          if (nRes != null && nRes.type == _NvType.int_) {
            final dst = _allocReg();
            _emit(
              _nEncABC(
                _nopNewU8List,
                dst,
                nRes.reg,
                (args[1] as SBooleanLiteral).value ? 1 : 0,
              ),
            );
            _freeTemp(nRes);
            return _NvExpr(dst, _NvType.listBool, true);
          }
        }
      }
      return null;
    }

    return null;
  }

  _NvExpr? _compileAssignment(SAssignmentExpression node) {
    final lhs = node.leftHandSide;
    final rhs = node.rightHandSide;
    final op = node.operator;
    if (lhs == null || rhs == null) return null;

    if (lhs is SSimpleIdentifier) {
      final loc = _lookup(lhs.name);
      if (loc == null || loc.type != _NvType.int_) return null;
      final rv = _compileExpr(rhs);
      if (rv == null || rv.type != _NvType.int_) return null;
      if (op == '=') {
        if (rv.reg != loc.reg) _emit(_nEncABC(_nopMov, loc.reg, rv.reg, 0));
      } else {
        final aOp = switch (op) {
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
        if (aOp < 0) return null;
        _emit(_nEncABC(aOp, loc.reg, loc.reg, rv.reg));
      }
      _freeTemp(rv);
      return _NvExpr(loc.reg, _NvType.int_, false);
    }

    if (lhs is SIndexExpression &&
        !lhs.isNullAware &&
        lhs.target != null &&
        lhs.index != null &&
        op == '=') {
      final t = _compileExpr(lhs.target!);
      if (t == null) return null;
      final ix = _compileExpr(lhs.index!);
      if (ix == null || ix.type != _NvType.int_) return null;
      if (t.type == _NvType.listBool && rhs is SBooleanLiteral) {
        _emit(_nEncABC(_nopU8SetImm, t.reg, ix.reg, rhs.value ? 1 : 0));
        _freeTemp(ix);
        _freeTemp(t);
        return _NvExpr(0, _NvType.bool_, false);
      }
      final rv = _compileExpr(rhs);
      if (rv == null) return null;
      if (t.type == _NvType.listInt && rv.type == _NvType.int_) {
        _emit(_nEncABC(_nopI64Set, t.reg, ix.reg, rv.reg));
        _freeTemp(rv);
        _freeTemp(ix);
        _freeTemp(t);
        return _NvExpr(0, _NvType.int_, false);
      }
      if (t.type == _NvType.listBool && rv.type == _NvType.bool_) {
        _emit(_nEncABC(_nopU8Set, t.reg, ix.reg, rv.reg));
        _freeTemp(rv);
        _freeTemp(ix);
        _freeTemp(t);
        return _NvExpr(0, _NvType.bool_, false);
      }
      return null;
    }

    return null;
  }

  _NvExpr? _compileMethodInvocation(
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

    // `List<int>.filled(n, fill)` / `List<bool>.filled(n, true/false)`
    if (node.target is SSimpleIdentifier &&
        (node.target as SSimpleIdentifier).name == 'List' &&
        mName == 'filled' &&
        args.length == 2) {
      final ta = node.typeArguments?.arguments;
      final elem = (ta != null && ta.length == 1 && ta[0] is SNamedType)
          ? (ta[0] as SNamedType).name?.name
          : null;
      if (elem == 'int') {
        final nRes = _compileExpr(args[0]);
        final vRes = _compileExpr(args[1]);
        if (nRes != null &&
            vRes != null &&
            nRes.type == _NvType.int_ &&
            vRes.type == _NvType.int_) {
          final dst = _allocReg();
          _emit(_nEncABC(_nopNewI64List, dst, nRes.reg, vRes.reg));
          _freeTemp(vRes);
          _freeTemp(nRes);
          return _NvExpr(dst, _NvType.listInt, true);
        }
      } else if (elem == 'bool' && args[1] is SBooleanLiteral) {
        final nRes = _compileExpr(args[0]);
        if (nRes != null && nRes.type == _NvType.int_) {
          final dst = _allocReg();
          _emit(
            _nEncABC(
              _nopNewU8List,
              dst,
              nRes.reg,
              (args[1] as SBooleanLiteral).value ? 1 : 0,
            ),
          );
          _freeTemp(nRes);
          return _NvExpr(dst, _NvType.listBool, true);
        }
      }
      return null;
    }

    // `vec.add(v)` / `vec.addAll(other)` on arena growable int64 vector
    if (node.target != null && (mName == 'add' || mName == 'addAll') && args.length == 1) {
      final t = _compileExpr(node.target!);
      if (t != null && t.type == _NvType.vecInt) {
        final a0 = _compileExpr(args[0]);
        if (mName == 'add' && a0 != null && a0.type == _NvType.int_) {
          _emit(_nEncABC(_nopVecPush, t.reg, a0.reg, 0));
          _freeTemp(a0);
          _freeTemp(t);
          return _NvExpr(0, _NvType.int_, false);
        }
        if (mName == 'addAll' && a0 != null && a0.type == _NvType.vecInt) {
          _emit(_nEncABC(_nopVecAddAll, t.reg, a0.reg, 0));
          _freeTemp(a0);
          _freeTemp(t);
          return _NvExpr(0, _NvType.int_, false);
        }
        return null;
      }
    }

    // Self-recursion: `fn(a0)` or `fn(a0, a1, a2)`!
    if (node.target == null &&
        node.typeArguments == null &&
        fnName != null &&
        mName == fnName &&
        _lookup(mName) == null) {
      if (args.length == 1 && _entryKind == _NvEntryKind.int1) {
        final a0 = _compileExpr(args[0]);
        if (a0 == null || a0.type != _NvType.int_) return null;
        _hasLoopOrCall = true;
        final dst = needResult ? _allocReg() : 255;
        _self1Patches.add(_ins.length);
        _emit(_nEncABC(_nopCallSelf1, dst, a0.reg, 0));
        _freeTemp(a0);
        return _NvExpr(dst == 255 ? 0 : dst, _NvType.int_, needResult);
      }
      if (args.length == 1 && _entryKind == _NvEntryKind.vecInt1) {
        final a0 = _compileExpr(args[0]);
        if (a0 == null || a0.type != _NvType.vecInt) return null;
        _hasLoopOrCall = true;
        final dst = needResult ? _allocReg() : 255;
        _self1Patches.add(_ins.length);
        _emit(_nEncABC(_nopCallSelf1, dst, a0.reg, 0));
        _freeTemp(a0);
        return _NvExpr(dst == 255 ? 0 : dst, _NvType.vecInt, needResult);
      }
      if (args.length == 3 && _entryKind == _NvEntryKind.listIntIntInt3) {
        final a0 = _compileExpr(args[0]);
        final a1 = _compileExpr(args[1]);
        final a2 = _compileExpr(args[2]);
        if (a0 == null ||
            a1 == null ||
            a2 == null ||
            a0.type != _NvType.listInt ||
            a1.type != _NvType.int_ ||
            a2.type != _NvType.int_) {
          return null;
        }
        final dst = needResult ? _allocReg() : 255;
        _emit(_nEncABC(_nopCallSelf3, dst, a0.reg, a1.reg));
        _self3StridePatches.add(_ins.length);
        _emit(a2.reg & 0xFF);
        _freeTemp(a2);
        _freeTemp(a1);
        _freeTemp(a0);
        return _NvExpr(dst == 255 ? 0 : dst, _NvType.int_, needResult);
      }
    }

    return null;
  }
}
