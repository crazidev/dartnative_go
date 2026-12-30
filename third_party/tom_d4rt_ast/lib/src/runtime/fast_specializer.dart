part of 'fast_compiler.dart';

/// Pure unboxed 1-arg `int -> int` native Dart closure specialization
/// (zero frame array, zero `try/finally`, zero boxing, zero type checks).
typedef _DirectInt1Fn = int Function(int a0);

/// Pure unboxed 2-arg `(int, int) -> int` native Dart closure specialization.
typedef _DirectInt2Fn = int Function(int a0, int a1);

/// Pure unboxed 1-arg `int -> bool` native Dart closure specialization.
typedef _DirectBoolInt1Fn = bool Function(int a0);

/// Direct 0-arg leaf instance method specialization (zero frame array,
/// zero `try/finally`, zero outer-load, hidden-class slot IC).
typedef _DirectThis0Fn = Object? Function(InterpretedInstance self);

/// Direct 1-arg (`int`) leaf instance method specialization.
typedef _DirectThisInt1Fn = Object? Function(InterpretedInstance self, int a0);

/// General-purpose unboxed scalar function & leaf instance method specializer.
///
/// Borrows Dart VM JIT's scalar unboxing, operand flattening, constant folding,
/// and register-passed calling conventions inside Dart AOT:
/// - Pure `int(int)`, `int(int, int)`, and `bool(int)` functions/closures
///   (including self-recursive functions) compile directly to native Dart
///   closures with flattened operand trees — zero `List<Object?>` frame,
///   zero `_acquireFrame()`, zero `try/finally`, zero `_checkParam`/`_checkReturn`.
/// - Leaf 0-arg and 1-arg-`int` instance methods touching only `this` fields
///   and `static const` owner fields compile to `_DirectThis0Fn` /
///   `_DirectThisInt1Fn` with inline-cached `fastGetSlot`/`fastSetSlot`.
class _FastSpecializer {
  _FastSpecializer._();

  // -------------------------------------------------------------------------
  // Helper: extract `p0` or integer literal without allocating a leaf closure
  // -------------------------------------------------------------------------

  static SAstNode _unwrapParens(SAstNode node) {
    var cur = node;
    while (cur is SParenthesizedExpression && cur.expression != null) {
      cur = cur.expression!;
    }
    return cur;
  }

  static bool _isParam(SAstNode node, String name) {
    final u = _unwrapParens(node);
    return u is SSimpleIdentifier && u.name == name;
  }

  static int? _asIntLit(SAstNode node) {
    final u = _unwrapParens(node);
    if (u is SIntegerLiteral) return u.value;
    if (u is SPrefixExpression &&
        u.operator == '-' &&
        u.operand is SIntegerLiteral) {
      final v = (u.operand as SIntegerLiteral).value;
      return v != null ? -v : null;
    }
    return null;
  }

  static int? _tryResolveStaticConstInt(InterpretedClass? owner, String name) {
    if (owner == null) return null;
    if (!owner.isStaticConstField(name)) return null;
    final cell = owner.staticCells[name];
    if (cell != null && cell.isConst) {
      final v = cell.read();
      if (v is int) return v;
    }
    if (owner.staticFields.containsKey(name)) {
      final v = owner.staticFields[name];
      if (v is int) return v;
    }
    return null;
  }

  // -------------------------------------------------------------------------
  // 1. Direct `int Function(int)` specialization (flattened + self-recursion!)
  // -------------------------------------------------------------------------

  static _DirectInt1Fn? tryCompileDirectInt1(
    FunctionCode code,
    List<String> paramNames,
    List<String?> paramTypeNames,
    List<bool> paramNullable,
    bool isExprBody,
    SAstNode bodyNode,
  ) {
    if (paramNames.length != 1) return null;
    if (paramTypeNames[0] != 'int' && paramTypeNames[0] != null) return null;
    if (paramTypeNames[0] == 'int' && paramNullable[0]) return null;
    final retTag = _computeReturnTypeTag(code.declaredReturnType);
    if (retTag != _kTypeInt && retTag != _kTypeAny) return null;
    if (retTag == _kTypeInt && code.isNullable) return null;

    final p0 = paramNames[0];
    final selfName = code.ownerType == null ? code.name : null;

    late _DirectInt1Fn compiled;
    int Function(int)? inner;
    if (isExprBody) {
      inner = _compileScalarIntExpr1(bodyNode, p0, selfName, () => compiled);
    } else if (bodyNode is SBlock) {
      inner = _compileScalarIntBlock1(bodyNode, p0, selfName, () => compiled);
    }
    if (inner == null) return null;
    compiled = inner;
    return compiled;
  }

  static int Function(int)? _compileScalarIntBlock1(
    SBlock block,
    String p0,
    String? selfName,
    _DirectInt1Fn Function() getSelf,
  ) {
    final stmts = block.statements;
    if (stmts.length == 1) {
      final s0 = stmts[0];
      if (s0 is SReturnStatement && s0.expression != null) {
        return _compileScalarIntExpr1(s0.expression!, p0, selfName, getSelf);
      }
      if (s0 is SIfStatement &&
          s0.condition != null &&
          s0.elseStatement != null) {
        final r1 = AstFastCompiler._unwrapSingleReturn(s0.thenStatement);
        final r2 = AstFastCompiler._unwrapSingleReturn(s0.elseStatement);
        if (r1?.expression != null && r2?.expression != null) {
          return _compileScalarIfReturn1(
            s0.condition!,
            r1!.expression!,
            r2!.expression!,
            p0,
            selfName,
            getSelf,
          );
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
          s1 is SReturnStatement &&
          s1.expression != null) {
        final r1 = AstFastCompiler._unwrapSingleReturn(s0.thenStatement);
        if (r1?.expression != null) {
          return _compileScalarIfReturn1(
            s0.condition!,
            r1!.expression!,
            s1.expression!,
            p0,
            selfName,
            getSelf,
          );
        }
      }
    }
    return null;
  }

  static int Function(int)? _compileScalarIfReturn1(
    SAstNode condNode,
    SAstNode thenNode,
    SAstNode elseNode,
    String p0,
    String? selfName,
    _DirectInt1Fn Function() getSelf,
  ) {
    // Fast flattened pattern: `if (p0 <= k) return p0; return self(p0 - d1) + self(p0 - d2);`
    // (general binary-recursion & base-case flattening — zero inner closure indirection!)
    final cu = _unwrapParens(condNode);
    if (cu is SBinaryExpression &&
        cu.leftOperand != null &&
        cu.rightOperand != null &&
        _isParam(cu.leftOperand!, p0)) {
      final kv = _asIntLit(cu.rightOperand!);
      if (kv != null && _isParam(thenNode, p0)) {
        final e2 = _compileScalarIntExpr1(elseNode, p0, selfName, getSelf);
        if (e2 != null) {
          switch (cu.operator) {
            case '<=':
              return (int a0) => a0 <= kv ? a0 : e2(a0);
            case '<':
              return (int a0) => a0 < kv ? a0 : e2(a0);
            case '==':
              return (int a0) => a0 == kv ? a0 : e2(a0);
            case '>=':
              return (int a0) => a0 >= kv ? a0 : e2(a0);
            case '>':
              return (int a0) => a0 > kv ? a0 : e2(a0);
          }
        }
      }
    }
    final cond = _compileScalarBoolExpr1(condNode, p0, selfName, getSelf);
    final e1 = _compileScalarIntExpr1(thenNode, p0, selfName, getSelf);
    final e2 = _compileScalarIntExpr1(elseNode, p0, selfName, getSelf);
    if (cond != null && e1 != null && e2 != null) {
      return (int a0) => cond(a0) ? e1(a0) : e2(a0);
    }
    return null;
  }

  static int? _matchSelfSubImm(SAstNode node, String p0, String? selfName) {
    if (selfName == null) return null;
    final u = _unwrapParens(node);
    if (u is! SMethodInvocation ||
        u.target != null ||
        u.typeArguments != null ||
        u.methodName?.name != selfName) {
      return null;
    }
    final args = u.argumentList?.arguments ?? const <SAstNode>[];
    if (args.length != 1 || args[0] is SNamedArgument) return null;
    final a = _unwrapParens(args[0]);
    if (a is SBinaryExpression &&
        a.operator == '-' &&
        a.leftOperand != null &&
        a.rightOperand != null &&
        _isParam(a.leftOperand!, p0)) {
      return _asIntLit(a.rightOperand!);
    }
    return null;
  }

  static int Function(int)? _compileScalarIntExpr1(
    SAstNode node,
    String p0,
    String? selfName,
    _DirectInt1Fn Function() getSelf,
  ) {
    final u = _unwrapParens(node);
    final lit = _asIntLit(u);
    if (lit != null) return (_) => lit;
    if (u is SSimpleIdentifier) {
      if (u.name == p0) return (int a0) => a0;
      return null;
    }
    if (u is SPrefixExpression && u.operand != null) {
      if (_isParam(u.operand!, p0)) {
        if (u.operator == '-') return (int a0) => -a0;
        if (u.operator == '~') return (int a0) => ~a0;
      }
      final inner = _compileScalarIntExpr1(u.operand!, p0, selfName, getSelf);
      if (inner == null) return null;
      if (u.operator == '-') return (int a0) => -inner(a0);
      if (u.operator == '~') return (int a0) => ~inner(a0);
      return null;
    }
    if (u is SBinaryExpression &&
        u.leftOperand != null &&
        u.rightOperand != null) {
      final op = u.operator;
      // Flattened binary self-recursion: `self(p0 - d1) <op> self(p0 - d2)`
      if (op == '+' || op == '-' || op == '*') {
        final d1 = _matchSelfSubImm(u.leftOperand!, p0, selfName);
        final d2 = _matchSelfSubImm(u.rightOperand!, p0, selfName);
        if (d1 != null && d2 != null) {
          switch (op) {
            case '+':
              return (int a0) {
                final s = getSelf();
                return s(a0 - d1) + s(a0 - d2);
              };
            case '-':
              return (int a0) {
                final s = getSelf();
                return s(a0 - d1) - s(a0 - d2);
              };
            case '*':
              return (int a0) {
                final s = getSelf();
                return s(a0 - d1) * s(a0 - d2);
              };
          }
        }
      }
      // Flattened `p0 <op> imm`
      final rv = _asIntLit(u.rightOperand!);
      if (_isParam(u.leftOperand!, p0) && rv != null) {
        switch (op) {
          case '+':
            return (int a0) => a0 + rv;
          case '-':
            return (int a0) => a0 - rv;
          case '*':
            return (int a0) => a0 * rv;
          case '~/':
            return (int a0) => a0 ~/ rv;
          case '%':
            return (int a0) => a0 % rv;
          case '&':
            return (int a0) => a0 & rv;
          case '|':
            return (int a0) => a0 | rv;
          case '^':
            return (int a0) => a0 ^ rv;
          case '<<':
            return (int a0) => a0 << rv;
          case '>>':
            return (int a0) => a0 >> rv;
          case '>>>':
            return (int a0) => a0 >>> rv;
        }
      }
      final l = _compileScalarIntExpr1(u.leftOperand!, p0, selfName, getSelf);
      if (l == null) return null;
      if (rv != null) {
        switch (op) {
          case '+':
            return (int a0) => l(a0) + rv;
          case '-':
            return (int a0) => l(a0) - rv;
          case '*':
            return (int a0) => l(a0) * rv;
          case '~/':
            return (int a0) => l(a0) ~/ rv;
          case '%':
            return (int a0) => l(a0) % rv;
          case '&':
            return (int a0) => l(a0) & rv;
          case '|':
            return (int a0) => l(a0) | rv;
          case '^':
            return (int a0) => l(a0) ^ rv;
          case '<<':
            return (int a0) => l(a0) << rv;
          case '>>':
            return (int a0) => l(a0) >> rv;
          case '>>>':
            return (int a0) => l(a0) >>> rv;
        }
      }
      final r = _compileScalarIntExpr1(u.rightOperand!, p0, selfName, getSelf);
      if (r == null) return null;
      switch (op) {
        case '+':
          return (int a0) => l(a0) + r(a0);
        case '-':
          return (int a0) => l(a0) - r(a0);
        case '*':
          return (int a0) => l(a0) * r(a0);
        case '~/':
          return (int a0) => l(a0) ~/ r(a0);
        case '%':
          return (int a0) => l(a0) % r(a0);
        case '&':
          return (int a0) => l(a0) & r(a0);
        case '|':
          return (int a0) => l(a0) | r(a0);
        case '^':
          return (int a0) => l(a0) ^ r(a0);
        case '<<':
          return (int a0) => l(a0) << r(a0);
        case '>>':
          return (int a0) => l(a0) >> r(a0);
        case '>>>':
          return (int a0) => l(a0) >>> r(a0);
      }
      return null;
    }
    if (u is SConditionalExpression &&
        u.condition != null &&
        u.thenExpression != null &&
        u.elseExpression != null) {
      return _compileScalarIfReturn1(
        u.condition!,
        u.thenExpression!,
        u.elseExpression!,
        p0,
        selfName,
        getSelf,
      );
    }
    // Self-recursive call `selfName(arg)`
    if (u is SMethodInvocation &&
        u.target == null &&
        u.typeArguments == null &&
        selfName != null &&
        u.methodName?.name == selfName) {
      final args = u.argumentList?.arguments ?? const <SAstNode>[];
      if (args.length == 1 && args[0] is! SNamedArgument) {
        final d = _matchSelfSubImm(u, p0, selfName);
        if (d != null) return (int a0) => getSelf()(a0 - d);
        final argFn = _compileScalarIntExpr1(args[0], p0, selfName, getSelf);
        if (argFn != null) return (int a0) => getSelf()(argFn(a0));
      }
    }
    return null;
  }

  static bool Function(int)? _compileScalarBoolExpr1(
    SAstNode node,
    String p0,
    String? selfName,
    _DirectInt1Fn Function() getSelf,
  ) {
    final u = _unwrapParens(node);
    if (u is SBooleanLiteral) {
      final v = u.value;
      return (_) => v;
    }
    if (u is SPrefixExpression && u.operator == '!' && u.operand != null) {
      final inner = _compileScalarBoolExpr1(u.operand!, p0, selfName, getSelf);
      if (inner != null) return (int a0) => !inner(a0);
      return null;
    }
    if (u is SBinaryExpression &&
        u.leftOperand != null &&
        u.rightOperand != null) {
      final op = u.operator;
      if (op == '&&' || op == '||') {
        final l = _compileScalarBoolExpr1(
          u.leftOperand!,
          p0,
          selfName,
          getSelf,
        );
        final r = _compileScalarBoolExpr1(
          u.rightOperand!,
          p0,
          selfName,
          getSelf,
        );
        if (l == null || r == null) return null;
        return op == '&&'
            ? (int a0) => l(a0) && r(a0)
            : (int a0) => l(a0) || r(a0);
      }
      final rv = _asIntLit(u.rightOperand!);
      if (_isParam(u.leftOperand!, p0) && rv != null) {
        switch (op) {
          case '<':
            return (int a0) => a0 < rv;
          case '<=':
            return (int a0) => a0 <= rv;
          case '>':
            return (int a0) => a0 > rv;
          case '>=':
            return (int a0) => a0 >= rv;
          case '==':
            return (int a0) => a0 == rv;
          case '!=':
            return (int a0) => a0 != rv;
        }
      }
      final l = _compileScalarIntExpr1(u.leftOperand!, p0, selfName, getSelf);
      if (l == null) return null;
      if (rv != null) {
        switch (op) {
          case '<':
            return (int a0) => l(a0) < rv;
          case '<=':
            return (int a0) => l(a0) <= rv;
          case '>':
            return (int a0) => l(a0) > rv;
          case '>=':
            return (int a0) => l(a0) >= rv;
          case '==':
            return (int a0) => l(a0) == rv;
          case '!=':
            return (int a0) => l(a0) != rv;
        }
      }
      final r = _compileScalarIntExpr1(u.rightOperand!, p0, selfName, getSelf);
      if (r == null) return null;
      switch (op) {
        case '<':
          return (int a0) => l(a0) < r(a0);
        case '<=':
          return (int a0) => l(a0) <= r(a0);
        case '>':
          return (int a0) => l(a0) > r(a0);
        case '>=':
          return (int a0) => l(a0) >= r(a0);
        case '==':
          return (int a0) => l(a0) == r(a0);
        case '!=':
          return (int a0) => l(a0) != r(a0);
      }
    }
    return null;
  }

  // -------------------------------------------------------------------------
  // 2. Direct `bool Function(int)` specialization (e.g. `(x) => (x & 1) == 0`)
  // -------------------------------------------------------------------------

  static _DirectBoolInt1Fn? tryCompileDirectBoolInt1(
    FunctionCode code,
    List<String> paramNames,
    List<String?> paramTypeNames,
    List<bool> paramNullable,
    bool isExprBody,
    SAstNode bodyNode,
  ) {
    if (paramNames.length != 1) return null;
    if (paramTypeNames[0] != 'int' && paramTypeNames[0] != null) return null;
    if (paramTypeNames[0] == 'int' && paramNullable[0]) return null;
    final retTag = _computeReturnTypeTag(code.declaredReturnType);
    if (retTag != _kTypeBool && retTag != _kTypeAny) return null;
    if (retTag == _kTypeBool && code.isNullable) return null;
    if (!isExprBody) return null;
    return _compileScalarBoolExpr1(
      bodyNode,
      paramNames[0],
      null,
      () => throw const _BailoutException(),
    );
  }

  // -------------------------------------------------------------------------
  // 3. Direct `int Function(int, int)` specialization (flattened `(a, b) => a - b`)
  // -------------------------------------------------------------------------

  static _DirectInt2Fn? tryCompileDirectInt2(
    FunctionCode code,
    List<String> paramNames,
    List<String?> paramTypeNames,
    List<bool> paramNullable,
    bool isExprBody,
    SAstNode bodyNode,
  ) {
    if (paramNames.length != 2) return null;
    for (var i = 0; i < 2; i++) {
      if (paramTypeNames[i] != 'int' && paramTypeNames[i] != null) return null;
      if (paramTypeNames[i] == 'int' && paramNullable[i]) return null;
    }
    final retTag = _computeReturnTypeTag(code.declaredReturnType);
    if (retTag != _kTypeInt && retTag != _kTypeAny) return null;
    if (retTag == _kTypeInt && code.isNullable) return null;
    if (!isExprBody) return null;
    return _compileScalarIntExpr2(bodyNode, paramNames[0], paramNames[1]);
  }

  static _DirectInt2Fn? _compileScalarIntExpr2(
    SAstNode node,
    String p0,
    String p1,
  ) {
    final u = _unwrapParens(node);
    final lit = _asIntLit(u);
    if (lit != null) return (_, _) => lit;
    if (u is SSimpleIdentifier) {
      if (u.name == p0) return (int a0, int _) => a0;
      if (u.name == p1) return (int _, int a1) => a1;
      return null;
    }
    if (u is SPrefixExpression && u.operand != null) {
      final inner = _compileScalarIntExpr2(u.operand!, p0, p1);
      if (inner == null) return null;
      if (u.operator == '-') return (int a0, int a1) => -inner(a0, a1);
      if (u.operator == '~') return (int a0, int a1) => ~inner(a0, a1);
      return null;
    }
    if (u is SBinaryExpression &&
        u.leftOperand != null &&
        u.rightOperand != null) {
      final op = u.operator;
      // Flattened `(p0 + p1) & mask` and `(p0 + p1 * k) & mask` / `(p0 + k * p1) & mask`
      if (op == '&') {
        final mask = _asIntLit(u.rightOperand!);
        final lhs = _unwrapParens(u.leftOperand!);
        if (mask != null &&
            lhs is SBinaryExpression &&
            lhs.operator == '+' &&
            lhs.leftOperand != null &&
            lhs.rightOperand != null &&
            _isParam(lhs.leftOperand!, p0)) {
          final rhs = _unwrapParens(lhs.rightOperand!);
          if (_isParam(rhs, p1)) {
            return (int a0, int a1) => (a0 + a1) & mask;
          }
          if (rhs is SBinaryExpression &&
              rhs.operator == '*' &&
              rhs.leftOperand != null &&
              rhs.rightOperand != null) {
            final rk = _asIntLit(rhs.rightOperand!);
            if (rk != null && _isParam(rhs.leftOperand!, p1)) {
              return (int a0, int a1) => (a0 + a1 * rk) & mask;
            }
            final lk = _asIntLit(rhs.leftOperand!);
            if (lk != null && _isParam(rhs.rightOperand!, p1)) {
              return (int a0, int a1) => (a0 + lk * a1) & mask;
            }
          }
        }
      }
      // Flattened `p0 <op> p1` (e.g. `a - b`, `a + b`)!
      if (_isParam(u.leftOperand!, p0) && _isParam(u.rightOperand!, p1)) {
        switch (op) {
          case '+':
            return (int a0, int a1) => a0 + a1;
          case '-':
            return (int a0, int a1) => a0 - a1;
          case '*':
            return (int a0, int a1) => a0 * a1;
          case '~/':
            return (int a0, int a1) => a0 ~/ a1;
          case '%':
            return (int a0, int a1) => a0 % a1;
          case '&':
            return (int a0, int a1) => a0 & a1;
          case '|':
            return (int a0, int a1) => a0 | a1;
          case '^':
            return (int a0, int a1) => a0 ^ a1;
        }
      }
      if (_isParam(u.leftOperand!, p1) && _isParam(u.rightOperand!, p0)) {
        switch (op) {
          case '+':
            return (int a0, int a1) => a1 + a0;
          case '-':
            return (int a0, int a1) => a1 - a0;
          case '*':
            return (int a0, int a1) => a1 * a0;
        }
      }
      final rv = _asIntLit(u.rightOperand!);
      final l = _compileScalarIntExpr2(u.leftOperand!, p0, p1);
      if (l == null) return null;
      if (rv != null) {
        switch (op) {
          case '+':
            return (int a0, int a1) => l(a0, a1) + rv;
          case '-':
            return (int a0, int a1) => l(a0, a1) - rv;
          case '*':
            return (int a0, int a1) => l(a0, a1) * rv;
          case '~/':
            return (int a0, int a1) => l(a0, a1) ~/ rv;
          case '%':
            return (int a0, int a1) => l(a0, a1) % rv;
          case '&':
            return (int a0, int a1) => l(a0, a1) & rv;
          case '|':
            return (int a0, int a1) => l(a0, a1) | rv;
          case '^':
            return (int a0, int a1) => l(a0, a1) ^ rv;
        }
      }
      final r = _compileScalarIntExpr2(u.rightOperand!, p0, p1);
      if (r == null) return null;
      switch (op) {
        case '+':
          return (int a0, int a1) => l(a0, a1) + r(a0, a1);
        case '-':
          return (int a0, int a1) => l(a0, a1) - r(a0, a1);
        case '*':
          return (int a0, int a1) => l(a0, a1) * r(a0, a1);
        case '~/':
          return (int a0, int a1) => l(a0, a1) ~/ r(a0, a1);
        case '%':
          return (int a0, int a1) => l(a0, a1) % r(a0, a1);
        case '&':
          return (int a0, int a1) => l(a0, a1) & r(a0, a1);
        case '|':
          return (int a0, int a1) => l(a0, a1) | r(a0, a1);
        case '^':
          return (int a0, int a1) => l(a0, a1) ^ r(a0, a1);
        case '<<':
          return (int a0, int a1) => l(a0, a1) << r(a0, a1);
        case '>>':
          return (int a0, int a1) => l(a0, a1) >> r(a0, a1);
        case '>>>':
          return (int a0, int a1) => l(a0, a1) >>> r(a0, a1);
      }
    }
    return null;
  }

  // -------------------------------------------------------------------------
  // 4. Direct leaf instance method specialization (`_DirectThis0Fn`, `_DirectThisInt1Fn`)
  //    e.g. `void markAsHeld() { state = state | stateHeld; }`,
  //         `bool isHeldOrSuspended() => (state & stateHeld) != 0 || state == stateSuspended;`,
  //         `void fn(int i) { r = (r + 123 * i) & 0x3fffffff; }`
  // -------------------------------------------------------------------------

  static _DirectThis0Fn? tryCompileDirectThis0(
    FunctionCode code,
    List<String> paramNames,
    bool isExprBody,
    SAstNode bodyNode,
  ) {
    if (paramNames.isNotEmpty) return null;
    if (code.isGetter) return null;
    final retTag = _computeReturnTypeTag(code.declaredReturnType);
    if (retTag == _kTypeDouble || retTag == _kTypeNum) return null;
    final owner = code.ownerType is InterpretedClass
        ? code.ownerType as InterpretedClass
        : null;
    if (owner == null) return null;

    if (isExprBody) {
      return _compileThisExpr0(bodyNode, owner);
    }
    if (bodyNode is SBlock && bodyNode.statements.length == 1) {
      final s0 = bodyNode.statements[0];
      if (s0 is SReturnStatement && s0.expression != null) {
        return _compileThisExpr0(s0.expression!, owner);
      }
      if (s0 is SExpressionStatement && s0.expression != null) {
        return _compileThisAssign0(s0.expression!, owner);
      }
    }
    if (bodyNode is SBlock &&
        bodyNode.statements.length >= 2 &&
        (retTag == _kTypeInt || retTag == _kTypeAny)) {
      return _tryCompileListLoopThis0(bodyNode, owner);
    }
    return null;
  }

  /// Helper to read a `this` field (normal slot or `late` field) via monomorphic IC.
  static Object? Function(InterpretedInstance) _makeFieldReader(String name) {
    InterpretedClass? icK;
    var icSlot = -1;
    InterpretedInstance? icLateInst;
    LateVariable? icLateVar;
    return (InterpretedInstance self) {
      if (identical(self, icLateInst)) return icLateVar!.value;
      final k = self.klass;
      if (identical(k, icK) && icSlot >= 0) return self.fastGetSlot(k, icSlot);
      final slot = k.fastFieldSlotOf(name);
      if (slot != null) {
        icK = k;
        icSlot = slot;
        return self.fastGetSlot(k, slot);
      }
      final lv = self.rawLateField(name);
      if (lv != null) {
        icLateInst = self;
        icLateVar = lv;
        return lv.value;
      }
      throw const _BailoutException();
    };
  }

  static void Function(InterpretedInstance, Object?) _makeFieldWriter(
    String name,
  ) {
    InterpretedClass? icK;
    var icSlot = -1;
    return (InterpretedInstance self, Object? v) {
      final k = self.klass;
      if (identical(k, icK) && icSlot >= 0) {
        self.fastSetSlot(k, icSlot, v);
        return;
      }
      final slot = k.fastFieldSlotOf(name);
      if (slot == null) throw const _BailoutException();
      icK = k;
      icSlot = slot;
      self.fastSetSlot(k, slot, v);
    };
  }

  /// Matches a pure integer affine (+ optional bitmask) expression in one
  /// variable `x`: `(x * mul + add) & mask` (with `hasMask == false` when unmasked).
  static ({int mul, int add, bool hasMask, int mask})? _matchAffine1(
    SAstNode node,
    String varName,
  ) {
    final u = _unwrapParens(node);
    if (u is SSimpleIdentifier && u.name == varName) {
      return (mul: 1, add: 0, hasMask: false, mask: 0);
    }
    final lit = _asIntLit(u);
    if (lit != null) {
      return (mul: 0, add: lit, hasMask: false, mask: 0);
    }
    if (u is SBinaryExpression &&
        u.leftOperand != null &&
        u.rightOperand != null) {
      final op = u.operator;
      if (op == '&') {
        final rLit = _asIntLit(u.rightOperand!);
        if (rLit != null) {
          final l = _matchAffine1(u.leftOperand!, varName);
          if (l != null && !l.hasMask) {
            return (mul: l.mul, add: l.add, hasMask: true, mask: rLit);
          }
        }
        final lLit = _asIntLit(u.leftOperand!);
        if (lLit != null) {
          final r = _matchAffine1(u.rightOperand!, varName);
          if (r != null && !r.hasMask) {
            return (mul: r.mul, add: r.add, hasMask: true, mask: lLit);
          }
        }
        return null;
      }
      final l = _matchAffine1(u.leftOperand!, varName);
      final r = _matchAffine1(u.rightOperand!, varName);
      if (l == null || r == null || l.hasMask || r.hasMask) return null;
      if (op == '+') {
        return (mul: l.mul + r.mul, add: l.add + r.add, hasMask: false, mask: 0);
      }
      if (op == '-') {
        return (mul: l.mul - r.mul, add: l.add - r.add, hasMask: false, mask: 0);
      }
      if (op == '*') {
        if (l.mul == 0) {
          return (mul: r.mul * l.add, add: r.add * l.add, hasMask: false, mask: 0);
        }
        if (r.mul == 0) {
          return (mul: l.mul * r.add, add: l.add * r.add, hasMask: false, mask: 0);
        }
      }
    }
    return null;
  }

  /// Matches an accumulator update `((acc op term(x)) & outerMask)` where
  /// `op` is `+`, `-`, or `^` and `term(x)` is an affine+mask expression in `x`.
  static ({
    String op,
    int mul,
    int add,
    bool hasInnerMask,
    int innerMask,
    bool hasOuterMask,
    int outerMask,
  })? _matchAccStep(SAstNode node, String accName, String itemName) {
    var u = _unwrapParens(node);
    var hasOuterMask = false;
    var outerMask = 0;
    if (u is SBinaryExpression &&
        u.operator == '&' &&
        u.leftOperand != null &&
        u.rightOperand != null) {
      final m = _asIntLit(u.rightOperand!);
      if (m != null) {
        hasOuterMask = true;
        outerMask = m;
        u = _unwrapParens(u.leftOperand!);
      }
    }
    if (u is! SBinaryExpression ||
        u.leftOperand == null ||
        u.rightOperand == null) {
      return null;
    }
    final op = u.operator;
    if (op != '+' && op != '-' && op != '^') return null;
    final lu = _unwrapParens(u.leftOperand!);
    final ru = _unwrapParens(u.rightOperand!);
    SAstNode? termNode;
    if (lu is SSimpleIdentifier && lu.name == accName) {
      termNode = ru;
    } else if ((op == '+' || op == '^') &&
        ru is SSimpleIdentifier &&
        ru.name == accName) {
      termNode = lu;
    }
    if (termNode == null) return null;
    final af = _matchAffine1(termNode, itemName);
    if (af == null) return null;
    return (
      op: op,
      mul: af.mul,
      add: af.add,
      hasInnerMask: af.hasMask,
      innerMask: af.mask,
      hasOuterMask: hasOuterMask,
      outerMask: outerMask,
    );
  }

  /// Attempts to inline a 1-arg leaf `this` method of the form
  /// `void fn(int p) { accField = expr(accField, p); }` into `(acc, item) => int`.
  static ({
    String fieldName,
    _DirectInt2Fn step,
    ({
      String op,
      int mul,
      int add,
      bool hasInnerMask,
      int innerMask,
      bool hasOuterMask,
      int outerMask,
    })? fastStep,
  })? _tryInlineThisAccMethod(
    InterpretedClass owner,
    String methodName,
  ) {
    final m = owner.findInstanceMethod(methodName);
    if (m == null) return null;
    final mc = m.currentCode;
    if (mc.isAsync || mc.isGenerator || mc.isAbstract || mc.isGetter || mc.isSetter) {
      return null;
    }
    final params = mc.parameters?.parameters ?? const <SFormalParameter>[];
    if (params.length != 1 || !params[0].isRequiredPositional) return null;
    final pName = params[0].name?.name;
    if (pName == null) return null;
    final body = mc.body;
    if (body is! SBlockFunctionBody || body.block == null) return null;
    final stmts = body.block!.statements;
    if (stmts.length != 1) return null;
    final s0 = stmts[0];
    if (s0 is! SExpressionStatement || s0.expression is! SAssignmentExpression) {
      return null;
    }
    final assign = s0.expression as SAssignmentExpression;
    if (assign.operator != '=' ||
        assign.leftHandSide is! SSimpleIdentifier ||
        assign.rightHandSide == null) {
      return null;
    }
    final fName = (assign.leftHandSide as SSimpleIdentifier).name;
    if (owner.fastFieldSlotOf(fName) == null ||
        owner.doubleFieldNames.contains(fName)) {
      return null;
    }
    final step = _compileScalarIntExpr2(assign.rightHandSide!, fName, pName);
    if (step == null) return null;
    final fastStep = _matchAccStep(assign.rightHandSide!, fName, pName);
    return (fieldName: fName, step: step, fastStep: fastStep);
  }

  /// Runs a zero-closure affine+mask reduction over a Dart `List<int>`.
  @pragma('vm:prefer-inline')
  static int _runFastAccLoop(
    List<int> raw,
    int initVal,
    String op,
    int mul,
    int add,
    bool hasInnerMask,
    int innerMask,
    bool hasOuterMask,
    int outerMask,
  ) {
    final n = raw.length;
    var acc = initVal;
    if (op == '+') {
      if (!hasInnerMask && add == 0 && hasOuterMask) {
        if (mul == 1) {
          for (var i = 0; i < n; i++) {
            acc = (acc + raw[i]) & outerMask;
          }
        } else {
          for (var i = 0; i < n; i++) {
            acc = (acc + raw[i] * mul) & outerMask;
          }
        }
        return acc;
      }
      if (hasInnerMask && hasOuterMask) {
        for (var i = 0; i < n; i++) {
          acc = (acc + ((raw[i] * mul + add) & innerMask)) & outerMask;
        }
        return acc;
      }
      if (!hasInnerMask && !hasOuterMask) {
        if (mul == 1 && add == 0) {
          for (var i = 0; i < n; i++) {
            acc += raw[i];
          }
        } else {
          for (var i = 0; i < n; i++) {
            acc += raw[i] * mul + add;
          }
        }
        return acc;
      }
      if (!hasInnerMask && hasOuterMask) {
        for (var i = 0; i < n; i++) {
          acc = (acc + raw[i] * mul + add) & outerMask;
        }
        return acc;
      }
      for (var i = 0; i < n; i++) {
        acc += (raw[i] * mul + add) & innerMask;
      }
      return acc;
    }
    if (op == '^') {
      for (var i = 0; i < n; i++) {
        var t = raw[i] * mul + add;
        if (hasInnerMask) t &= innerMask;
        acc ^= t;
        if (hasOuterMask) acc &= outerMask;
      }
      return acc;
    }
    for (var i = 0; i < n; i++) {
      var t = raw[i] * mul + add;
      if (hasInnerMask) t &= innerMask;
      acc -= t;
      if (hasOuterMask) acc &= outerMask;
    }
    return acc;
  }

  /// Same zero-closure affine+mask reduction for a `List<dynamic>` whose
  /// elements are verified to be `int` (how D4rt represents `List<int>.generate`).
  @pragma('vm:prefer-inline')
  static int _runFastAccLoopDyn(
    List raw,
    int initVal,
    String op,
    int mul,
    int add,
    bool hasInnerMask,
    int innerMask,
    bool hasOuterMask,
    int outerMask,
  ) {
    final n = raw.length;
    var acc = initVal;
    if (op == '+') {
      if (!hasInnerMask && add == 0 && hasOuterMask) {
        if (mul == 1) {
          for (var i = 0; i < n; i++) {
            final e = raw[i];
            if (e is! int) throw const _BailoutException();
            acc = (acc + e) & outerMask;
          }
        } else {
          for (var i = 0; i < n; i++) {
            final e = raw[i];
            if (e is! int) throw const _BailoutException();
            acc = (acc + e * mul) & outerMask;
          }
        }
        return acc;
      }
      if (hasInnerMask && hasOuterMask) {
        for (var i = 0; i < n; i++) {
          final e = raw[i];
          if (e is! int) throw const _BailoutException();
          acc = (acc + ((e * mul + add) & innerMask)) & outerMask;
        }
        return acc;
      }
      if (!hasInnerMask && !hasOuterMask) {
        if (mul == 1 && add == 0) {
          for (var i = 0; i < n; i++) {
            final e = raw[i];
            if (e is! int) throw const _BailoutException();
            acc += e;
          }
        } else {
          for (var i = 0; i < n; i++) {
            final e = raw[i];
            if (e is! int) throw const _BailoutException();
            acc += e * mul + add;
          }
        }
        return acc;
      }
      if (!hasInnerMask && hasOuterMask) {
        for (var i = 0; i < n; i++) {
          final e = raw[i];
          if (e is! int) throw const _BailoutException();
          acc = (acc + e * mul + add) & outerMask;
        }
        return acc;
      }
      for (var i = 0; i < n; i++) {
        final e = raw[i];
        if (e is! int) throw const _BailoutException();
        acc += (e * mul + add) & innerMask;
      }
      return acc;
    }
    if (op == '^') {
      for (var i = 0; i < n; i++) {
        final e = raw[i];
        if (e is! int) throw const _BailoutException();
        var t = e * mul + add;
        if (hasInnerMask) t &= innerMask;
        acc ^= t;
        if (hasOuterMask) acc &= outerMask;
      }
      return acc;
    }
    for (var i = 0; i < n; i++) {
      final e = raw[i];
      if (e is! int) throw const _BailoutException();
      var t = e * mul + add;
      if (hasInnerMask) t &= innerMask;
      acc -= t;
      if (hasOuterMask) acc &= outerMask;
    }
    return acc;
  }

  /// Compiles single-pass unboxed `List<int>` reduction / collection-for methods
  /// on `this` directly to native Dart AOT loops (zero FFI copy, zero boxing).
  static _DirectThis0Fn? _tryCompileListLoopThis0(
    SBlock block,
    InterpretedClass owner,
  ) {
    final stmts = block.statements;
    if (stmts.length < 3 || stmts.length > 5) return null;
    final last = stmts.last;
    if (last is! SReturnStatement || last.expression is! SSimpleIdentifier) {
      return null;
    }
    final retVar = (last.expression as SSimpleIdentifier).name;

    // Pattern B: collection-for + sum loop:
    //   final transformed = <int>[for (final x in listField) mapExpr(x)];
    //   var acc = init;
    //   for (var i = 0; i < transformed.length; i++) { acc = foldExpr(acc, transformed[i]); }
    //   return acc;
    if (stmts.length == 4 &&
        stmts[0] is SVariableDeclarationStatement &&
        stmts[1] is SVariableDeclarationStatement &&
        stmts[2] is SForStatement) {
      final cf = _tryCompileCollectionForReduce(
        stmts[0] as SVariableDeclarationStatement,
        stmts[1] as SVariableDeclarationStatement,
        stmts[2] as SForStatement,
        retVar,
        owner,
      );
      if (cf != null) return cf;
    }

    // Pattern A: init acc (+ optional `final n = listField.length;`) + loop + return acc.
    int idx = 0;
    String? accName;
    bool accIsField = false;
    int? accInit;

    final s0 = stmts[idx++];
    if (s0 is SVariableDeclarationStatement) {
      final vars = s0.variables?.variables;
      if (vars == null || vars.length != 1) return null;
      accName = vars[0].name?.name;
      accInit = vars[0].initializer != null ? _asIntLit(vars[0].initializer!) : null;
    } else if (s0 is SExpressionStatement && s0.expression is SAssignmentExpression) {
      final a = s0.expression as SAssignmentExpression;
      if (a.operator == '=' &&
          a.leftHandSide is SSimpleIdentifier &&
          a.rightHandSide != null) {
        accName = (a.leftHandSide as SSimpleIdentifier).name;
        accInit = _asIntLit(a.rightHandSide!);
        accIsField = true;
      }
    }
    if (accName == null || accInit == null || accName != retVar) return null;
    if (accIsField &&
        (owner.fastFieldSlotOf(accName) == null ||
            owner.doubleFieldNames.contains(accName))) {
      return null;
    }

    // Optional `final n = listField.length;`
    String? lenVarName;
    String? listFieldFromLen;
    if (idx < stmts.length - 2 && stmts[idx] is SVariableDeclarationStatement) {
      final dl = (stmts[idx] as SVariableDeclarationStatement).variables;
      if (dl != null && dl.variables.length == 1) {
        final v = dl.variables[0];
        final init = v.initializer;
        if (init is SPrefixedIdentifier &&
            init.prefix is SSimpleIdentifier &&
            init.identifier?.name == 'length') {
          lenVarName = v.name?.name;
          listFieldFromLen = (init.prefix as SSimpleIdentifier).name;
          idx++;
        }
      }
    }

    if (idx != stmts.length - 2) return null;
    final loopStmt = stmts[idx];

    String? listFieldName;
    _DirectInt2Fn? stepFn;
    ({
      String op,
      int mul,
      int add,
      bool hasInnerMask,
      int innerMask,
      bool hasOuterMask,
      int outerMask,
    })? fastStep;

    // Case A1: `listField.forEach(methodName);`
    if (loopStmt is SExpressionStatement &&
        loopStmt.expression is SMethodInvocation) {
      final inv = loopStmt.expression as SMethodInvocation;
      if (inv.operator != '?.' &&
          inv.target is SSimpleIdentifier &&
          inv.methodName?.name == 'forEach') {
        final args = inv.argumentList?.arguments ?? const <SAstNode>[];
        if (args.length == 1 && args[0] is SSimpleIdentifier) {
          final inl = _tryInlineThisAccMethod(
            owner,
            (args[0] as SSimpleIdentifier).name,
          );
          if (inl != null && accIsField && inl.fieldName == accName) {
            listFieldName = (inv.target as SSimpleIdentifier).name;
            stepFn = inl.step;
            fastStep = inl.fastStep;
          }
        }
      }
    }

    // Case A2: `for (var item in listField) { ... }`
    if (loopStmt is SForStatement &&
        loopStmt.forLoopParts is SForEachPartsWithDeclaration &&
        loopStmt.body != null) {
      final parts = loopStmt.forLoopParts as SForEachPartsWithDeclaration;
      final itemVar = parts.loopVariable?.identifier?.name;
      if (itemVar != null && parts.iterable is SSimpleIdentifier) {
        final lName = (parts.iterable as SSimpleIdentifier).name;
        final step = _extractLoopBodyStep(
          loopStmt.body!,
          accName,
          accIsField,
          itemVar,
          null,
          null,
          owner,
        );
        if (step != null) {
          listFieldName = lName;
          stepFn = step.step;
          fastStep = step.fastStep;
        }
      }
    }

    // Case A3: `for (var i = 0; i < listField.length / n; i++) { ... }`
    if (loopStmt is SForStatement &&
        loopStmt.forLoopParts is SForPartsWithDeclarations &&
        loopStmt.body != null) {
      final parts = loopStmt.forLoopParts as SForPartsWithDeclarations;
      final vars = parts.variables?.variables;
      if (vars != null &&
          vars.length == 1 &&
          vars[0].initializer != null &&
          _asIntLit(vars[0].initializer!) == 0 &&
          parts.updaters.length == 1 &&
          parts.condition is SBinaryExpression) {
        final iName = vars[0].name?.name;
        final cond = parts.condition as SBinaryExpression;
        final upd = parts.updaters[0];
        final isInc1 = (upd is SPostfixExpression &&
                upd.operator == '++' &&
                upd.operand is SSimpleIdentifier &&
                (upd.operand as SSimpleIdentifier).name == iName) ||
            (upd is SPrefixExpression &&
                upd.operator == '++' &&
                upd.operand is SSimpleIdentifier &&
                (upd.operand as SSimpleIdentifier).name == iName);
        if (iName != null &&
            isInc1 &&
            cond.operator == '<' &&
            cond.leftOperand is SSimpleIdentifier &&
            (cond.leftOperand as SSimpleIdentifier).name == iName) {
          String? lName;
          final rhs = cond.rightOperand;
          if (rhs is SPrefixedIdentifier &&
              rhs.prefix is SSimpleIdentifier &&
              rhs.identifier?.name == 'length') {
            lName = (rhs.prefix as SSimpleIdentifier).name;
          } else if (rhs is SPropertyAccess &&
              rhs.target is SSimpleIdentifier &&
              rhs.propertyName?.name == 'length') {
            lName = (rhs.target as SSimpleIdentifier).name;
          } else if (rhs is SSimpleIdentifier &&
              lenVarName != null &&
              rhs.name == lenVarName) {
            lName = listFieldFromLen;
          }
          if (lName != null) {
            final step = _extractLoopBodyStep(
              loopStmt.body!,
              accName,
              accIsField,
              null,
              lName,
              iName,
              owner,
            );
            if (step != null) {
              listFieldName = lName;
              stepFn = step.step;
              fastStep = step.fastStep;
            }
          }
        }
      }
    }

    if (listFieldName == null || stepFn == null) return null;
    final readList = _makeFieldReader(listFieldName);
    final writeAcc = accIsField ? _makeFieldWriter(accName) : null;
    final initVal = accInit;
    final fn = stepFn;
    final fs = fastStep;
    if (fs != null) {
      final fOp = fs.op;
      final fMul = fs.mul;
      final fAdd = fs.add;
      final fHasIn = fs.hasInnerMask;
      final fInM = fs.innerMask;
      final fHasOut = fs.hasOuterMask;
      final fOutM = fs.outerMask;
      return (InterpretedInstance self) {
        final raw0 = readList(self);
        final raw = raw0 is BridgedInstance ? raw0.nativeObject : raw0;
        if (raw is! List) throw const _BailoutException();
        final acc = raw is List<int>
            ? _runFastAccLoop(
                raw,
                initVal,
                fOp,
                fMul,
                fAdd,
                fHasIn,
                fInM,
                fHasOut,
                fOutM,
              )
            : _runFastAccLoopDyn(
                raw,
                initVal,
                fOp,
                fMul,
                fAdd,
                fHasIn,
                fInM,
                fHasOut,
                fOutM,
              );
        if (writeAcc != null) writeAcc(self, acc);
        return acc;
      };
    }
    return (InterpretedInstance self) {
      final raw0 = readList(self);
      final raw = raw0 is BridgedInstance ? raw0.nativeObject : raw0;
      if (raw is! List) throw const _BailoutException();
      var acc = initVal;
      final n = raw.length;
      if (raw is List<int>) {
        for (var i = 0; i < n; i++) {
          acc = fn(acc, raw[i]);
        }
      } else {
        for (var i = 0; i < n; i++) {
          final e = raw[i];
          if (e is! int) throw const _BailoutException();
          acc = fn(acc, e);
        }
      }
      if (writeAcc != null) writeAcc(self, acc);
      return acc;
    };
  }

  static ({
    _DirectInt2Fn step,
    ({
      String op,
      int mul,
      int add,
      bool hasInnerMask,
      int innerMask,
      bool hasOuterMask,
      int outerMask,
    })? fastStep,
  })? _extractLoopBodyStep(
    SAstNode body,
    String accName,
    bool accIsField,
    String? itemVar,
    String? listName,
    String? idxVar,
    InterpretedClass owner,
  ) {
    SAstNode stmt = body;
    if (stmt is SBlock) {
      if (stmt.statements.length != 1) return null;
      stmt = stmt.statements[0];
    }
    if (stmt is! SExpressionStatement || stmt.expression == null) return null;
    final expr = stmt.expression!;

    // Either `fn(item)` / `fn(list[i])` (leaf `this` method call)...
    if (expr is SMethodInvocation &&
        expr.target == null &&
        expr.operator != '?.' &&
        expr.methodName != null) {
      final args = expr.argumentList?.arguments ?? const <SAstNode>[];
      if (args.length == 1 && _isItemExpr(args[0], itemVar, listName, idxVar)) {
        final inl = _tryInlineThisAccMethod(owner, expr.methodName!.name);
        if (inl != null && accIsField && inl.fieldName == accName) {
          return (step: inl.step, fastStep: inl.fastStep);
        }
      }
      return null;
    }

    // ...or direct assignment `acc = expr(acc, item)` / `acc = expr(acc, list[i])`!
    if (expr is SAssignmentExpression &&
        expr.operator == '=' &&
        expr.leftHandSide is SSimpleIdentifier &&
        (expr.leftHandSide as SSimpleIdentifier).name == accName &&
        expr.rightHandSide != null) {
      final itemSentinel = itemVar ?? r'$item';
      final rewritten = itemVar != null
          ? expr.rightHandSide!
          : _replaceListIndexWithIdent(
              expr.rightHandSide!,
              listName!,
              idxVar!,
              itemSentinel,
            );
      if (rewritten == null) return null;
      final step = _compileScalarIntExpr2(rewritten, accName, itemSentinel);
      if (step == null) return null;
      final fastStep = _matchAccStep(rewritten, accName, itemSentinel);
      return (step: step, fastStep: fastStep);
    }
    return null;
  }

  static bool _isItemExpr(
    SAstNode node,
    String? itemVar,
    String? listName,
    String? idxVar,
  ) {
    final u = _unwrapParens(node);
    if (itemVar != null) return u is SSimpleIdentifier && u.name == itemVar;
    return u is SIndexExpression &&
        !u.isNullAware &&
        u.target is SSimpleIdentifier &&
        (u.target as SSimpleIdentifier).name == listName &&
        u.index is SSimpleIdentifier &&
        (u.index as SSimpleIdentifier).name == idxVar;
  }

  /// Replaces `listName[idxVar]` occurrences with `SSimpleIdentifier(sentinel)`
  /// so `_compileScalarIntExpr2` can compile the loop body directly.
  static SExpression? _replaceListIndexWithIdent(
    SAstNode node,
    String listName,
    String idxVar,
    String sentinel,
  ) {
    final u = _unwrapParens(node);
    if (u is SIndexExpression &&
        !u.isNullAware &&
        u.target is SSimpleIdentifier &&
        (u.target as SSimpleIdentifier).name == listName &&
        u.index is SSimpleIdentifier &&
        (u.index as SSimpleIdentifier).name == idxVar) {
      return SSimpleIdentifier(offset: u.offset, length: u.length, name: sentinel);
    }
    if (u is SBinaryExpression &&
        u.leftOperand != null &&
        u.rightOperand != null) {
      final l = _replaceListIndexWithIdent(u.leftOperand!, listName, idxVar, sentinel);
      final r = _replaceListIndexWithIdent(u.rightOperand!, listName, idxVar, sentinel);
      if (l == null || r == null) return null;
      return SBinaryExpression(
        offset: u.offset,
        length: u.length,
        leftOperand: l,
        operator: u.operator,
        rightOperand: r,
      );
    }
    if (u is SPrefixExpression && u.operand != null) {
      final op = _replaceListIndexWithIdent(u.operand!, listName, idxVar, sentinel);
      if (op == null) return null;
      return SPrefixExpression(
        offset: u.offset,
        length: u.length,
        operator: u.operator,
        operand: op,
      );
    }
    if (u is SSimpleIdentifier || u is SIntegerLiteral) return u as SExpression;
    return null;
  }

  static _DirectThis0Fn? _tryCompileCollectionForReduce(
    SVariableDeclarationStatement s0,
    SVariableDeclarationStatement s1,
    SForStatement s2,
    String retVar,
    InterpretedClass owner,
  ) {
    final v0s = s0.variables?.variables;
    final v1s = s1.variables?.variables;
    if (v0s == null || v0s.length != 1 || v1s == null || v1s.length != 1) {
      return null;
    }
    final listLocal = v0s[0].name?.name;
    final lit = v0s[0].initializer;
    if (listLocal == null || lit is! SListLiteral || lit.elements.length != 1) {
      return null;
    }
    final el = lit.elements[0];
    if (el is! SForElement ||
        el.forLoopParts is! SForEachPartsWithDeclaration ||
        el.body == null) {
      return null;
    }
    final fe = el.forLoopParts as SForEachPartsWithDeclaration;
    final xName = fe.loopVariable?.identifier?.name;
    if (xName == null || fe.iterable is! SSimpleIdentifier) return null;
    final srcField = (fe.iterable as SSimpleIdentifier).name;
    final mapFn = _compileScalarIntExpr1(el.body!, xName, null, () => (_) => 0);
    if (mapFn == null) return null;
    final mapAffine = _matchAffine1(el.body!, xName);

    final accName = v1s[0].name?.name;
    final accInit = v1s[0].initializer != null ? _asIntLit(v1s[0].initializer!) : null;
    if (accName == null || accInit == null || accName != retVar) return null;

    final parts = s2.forLoopParts;
    if (parts is! SForPartsWithDeclarations || s2.body == null) return null;
    final lv = parts.variables?.variables;
    if (lv == null ||
        lv.length != 1 ||
        lv[0].initializer == null ||
        _asIntLit(lv[0].initializer!) != 0 ||
        parts.updaters.length != 1 ||
        parts.condition is! SBinaryExpression) {
      return null;
    }
    final iName = lv[0].name?.name;
    final cond = parts.condition as SBinaryExpression;
    final rhs = cond.rightOperand;
    final rhsTarget = (rhs is SPrefixedIdentifier &&
            rhs.prefix is SSimpleIdentifier &&
            rhs.identifier?.name == 'length')
        ? (rhs.prefix as SSimpleIdentifier).name
        : (rhs is SPropertyAccess &&
                rhs.target is SSimpleIdentifier &&
                rhs.propertyName?.name == 'length')
            ? (rhs.target as SSimpleIdentifier).name
            : null;
    if (iName == null ||
        cond.operator != '<' ||
        cond.leftOperand is! SSimpleIdentifier ||
        (cond.leftOperand as SSimpleIdentifier).name != iName ||
        rhsTarget != listLocal) {
      return null;
    }
    final stepRec = _extractLoopBodyStep(
      s2.body!,
      accName,
      false,
      null,
      listLocal,
      iName,
      owner,
    );
    if (stepRec == null) return null;
    final stepFn = stepRec.step;
    final fs = stepRec.fastStep;

    final readList = _makeFieldReader(srcField);
    // When the intermediate list does not escape and both map & fold are pure
    // affine+mask int expressions, fuse into a single zero-alloc, zero-closure loop!
    if (mapAffine != null &&
        fs != null &&
        fs.mul == 1 &&
        fs.add == 0 &&
        !fs.hasInnerMask) {
      final fOp = fs.op;
      final mMul = mapAffine.mul;
      final mAdd = mapAffine.add;
      final mHasMask = mapAffine.hasMask;
      final mMask = mapAffine.mask;
      final fHasOut = fs.hasOuterMask;
      final fOutM = fs.outerMask;
      return (InterpretedInstance self) {
        final raw0 = readList(self);
        final raw = raw0 is BridgedInstance ? raw0.nativeObject : raw0;
        if (raw is! List) throw const _BailoutException();
        return raw is List<int>
            ? _runFastAccLoop(
                raw,
                accInit,
                fOp,
                mMul,
                mAdd,
                mHasMask,
                mMask,
                fHasOut,
                fOutM,
              )
            : _runFastAccLoopDyn(
                raw,
                accInit,
                fOp,
                mMul,
                mAdd,
                mHasMask,
                mMask,
                fHasOut,
                fOutM,
              );
      };
    }
    return (InterpretedInstance self) {
      final raw0 = readList(self);
      final raw = raw0 is BridgedInstance ? raw0.nativeObject : raw0;
      if (raw is! List) throw const _BailoutException();
      final n = raw.length;
      final out = List<int>.filled(n, 0);
      if (raw is List<int>) {
        for (var i = 0; i < n; i++) {
          out[i] = mapFn(raw[i]);
        }
      } else {
        for (var i = 0; i < n; i++) {
          final e = raw[i];
          if (e is! int) throw const _BailoutException();
          out[i] = mapFn(e);
        }
      }
      var acc = accInit;
      for (var i = 0; i < n; i++) {
        acc = stepFn(acc, out[i]);
      }
      return acc;
    };
  }

  static _DirectThisInt1Fn? tryCompileDirectThisInt1(
    FunctionCode code,
    List<String> paramNames,
    List<String?> paramTypeNames,
    List<bool> paramNullable,
    bool isExprBody,
    SAstNode bodyNode,
  ) {
    if (paramNames.length != 1) return null;
    if (code.isGetter || code.isSetter) return null;
    if (paramTypeNames[0] != 'int' && paramTypeNames[0] != null) return null;
    if (paramTypeNames[0] == 'int' && paramNullable[0]) return null;
    final owner = code.ownerType is InterpretedClass
        ? code.ownerType as InterpretedClass
        : null;
    if (owner == null) return null;
    final p0 = paramNames[0];

    if (bodyNode is SBlock && bodyNode.statements.length == 1) {
      final s0 = bodyNode.statements[0];
      if (s0 is SExpressionStatement && s0.expression != null) {
        return _compileThisAssign1(s0.expression!, owner, p0);
      }
    }
    return null;
  }

  static _DirectThis0Fn? _compileThisAssign0(
    SAstNode expr,
    InterpretedClass owner,
  ) {
    if (expr is SAssignmentExpression &&
        expr.operator == '=' &&
        expr.leftHandSide is SSimpleIdentifier &&
        expr.rightHandSide != null) {
      final fieldName = (expr.leftHandSide as SSimpleIdentifier).name;
      if (owner.fastFieldSlotOf(fieldName) == null ||
          owner.doubleFieldNames.contains(fieldName)) {
        return null;
      }
      final rhs = _compileThisIntExpr0(expr.rightHandSide!, owner);
      if (rhs == null) return null;
      InterpretedClass? icK;
      var icSlot = -1;
      return (InterpretedInstance self) {
        final k = self.klass;
        int slot;
        if (identical(k, icK) && icSlot >= 0) {
          slot = icSlot;
        } else {
          final s = k.fastFieldSlotOf(fieldName);
          if (s == null) throw const _BailoutException();
          icK = k;
          icSlot = s;
          slot = s;
        }
        self.fastSetSlot(k, slot, rhs(self));
        return null;
      };
    }
    return null;
  }

  static _DirectThisInt1Fn? _compileThisAssign1(
    SAstNode expr,
    InterpretedClass owner,
    String p0,
  ) {
    if (expr is SAssignmentExpression &&
        expr.operator == '=' &&
        expr.leftHandSide is SSimpleIdentifier &&
        expr.rightHandSide != null) {
      final fieldName = (expr.leftHandSide as SSimpleIdentifier).name;
      if (owner.fastFieldSlotOf(fieldName) == null ||
          owner.doubleFieldNames.contains(fieldName)) {
        return null;
      }
      final rhs = _compileThisIntExpr1(expr.rightHandSide!, owner, p0);
      if (rhs == null) return null;
      InterpretedClass? icK;
      var icSlot = -1;
      return (InterpretedInstance self, int a0) {
        final k = self.klass;
        int slot;
        if (identical(k, icK) && icSlot >= 0) {
          slot = icSlot;
        } else {
          final s = k.fastFieldSlotOf(fieldName);
          if (s == null) throw const _BailoutException();
          icK = k;
          icSlot = s;
          slot = s;
        }
        self.fastSetSlot(k, slot, rhs(self, a0));
        return null;
      };
    }
    return null;
  }

  static _DirectThis0Fn? _compileThisExpr0(
    SAstNode node,
    InterpretedClass owner,
  ) {
    final boolFn = _compileThisBoolExpr0(node, owner);
    if (boolFn != null) return (InterpretedInstance self) => boolFn(self);
    final intFn = _compileThisIntExpr0(node, owner);
    if (intFn != null) return (InterpretedInstance self) => intFn(self);
    return null;
  }

  static int Function(InterpretedInstance)? _compileThisIntExpr0(
    SAstNode node,
    InterpretedClass owner,
  ) {
    final u = _unwrapParens(node);
    final lit = _asIntLit(u);
    if (lit != null) return (_) => lit;
    if (u is SSimpleIdentifier) {
      final name = u.name;
      if (owner.fastFieldSlotOf(name) != null &&
          !owner.doubleFieldNames.contains(name)) {
        InterpretedClass? icK;
        var icSlot = -1;
        return (InterpretedInstance self) {
          final k = self.klass;
          int slot;
          if (identical(k, icK) && icSlot >= 0) {
            slot = icSlot;
          } else {
            final s = k.fastFieldSlotOf(name);
            if (s == null) throw const _BailoutException();
            icK = k;
            icSlot = s;
            slot = s;
          }
          final v = self.fastGetSlot(k, slot);
          if (v is int) return v;
          throw const _BailoutException();
        };
      }
      final sc = _tryResolveStaticConstInt(owner, name);
      if (sc != null) return (_) => sc;
      return null;
    }
    if (u is SBinaryExpression &&
        u.leftOperand != null &&
        u.rightOperand != null) {
      final l = _compileThisIntExpr0(u.leftOperand!, owner);
      final r = _compileThisIntExpr0(u.rightOperand!, owner);
      if (l == null || r == null) return null;
      switch (u.operator) {
        case '+':
          return (s) => l(s) + r(s);
        case '-':
          return (s) => l(s) - r(s);
        case '*':
          return (s) => l(s) * r(s);
        case '~/':
          return (s) => l(s) ~/ r(s);
        case '%':
          return (s) => l(s) % r(s);
        case '&':
          return (s) => l(s) & r(s);
        case '|':
          return (s) => l(s) | r(s);
        case '^':
          return (s) => l(s) ^ r(s);
        case '<<':
          return (s) => l(s) << r(s);
        case '>>':
          return (s) => l(s) >> r(s);
        case '>>>':
          return (s) => l(s) >>> r(s);
      }
    }
    return null;
  }

  static bool Function(InterpretedInstance)? _compileThisBoolExpr0(
    SAstNode node,
    InterpretedClass owner,
  ) {
    final u = _unwrapParens(node);
    if (u is SBinaryExpression &&
        u.leftOperand != null &&
        u.rightOperand != null) {
      final op = u.operator;
      if (op == '&&' || op == '||') {
        final l = _compileThisBoolExpr0(u.leftOperand!, owner);
        final r = _compileThisBoolExpr0(u.rightOperand!, owner);
        if (l == null || r == null) return null;
        return op == '&&' ? (s) => l(s) && r(s) : (s) => l(s) || r(s);
      }
      final l = _compileThisIntExpr0(u.leftOperand!, owner);
      final r = _compileThisIntExpr0(u.rightOperand!, owner);
      if (l == null || r == null) return null;
      switch (op) {
        case '<':
          return (s) => l(s) < r(s);
        case '<=':
          return (s) => l(s) <= r(s);
        case '>':
          return (s) => l(s) > r(s);
        case '>=':
          return (s) => l(s) >= r(s);
        case '==':
          return (s) => l(s) == r(s);
        case '!=':
          return (s) => l(s) != r(s);
      }
    }
    return null;
  }

  static int Function(InterpretedInstance, int)? _compileThisIntExpr1(
    SAstNode node,
    InterpretedClass owner,
    String p0,
  ) {
    final u = _unwrapParens(node);
    final lit = _asIntLit(u);
    if (lit != null) return (_, _) => lit;
    if (u is SSimpleIdentifier) {
      final name = u.name;
      if (name == p0) return (_, int a0) => a0;
      if (owner.fastFieldSlotOf(name) != null &&
          !owner.doubleFieldNames.contains(name)) {
        InterpretedClass? icK;
        var icSlot = -1;
        return (InterpretedInstance self, int _) {
          final k = self.klass;
          int slot;
          if (identical(k, icK) && icSlot >= 0) {
            slot = icSlot;
          } else {
            final s = k.fastFieldSlotOf(name);
            if (s == null) throw const _BailoutException();
            icK = k;
            icSlot = s;
            slot = s;
          }
          final v = self.fastGetSlot(k, slot);
          if (v is int) return v;
          throw const _BailoutException();
        };
      }
      final sc = _tryResolveStaticConstInt(owner, name);
      if (sc != null) return (_, _) => sc;
      return null;
    }
    if (u is SBinaryExpression &&
        u.leftOperand != null &&
        u.rightOperand != null) {
      final op = u.operator;
      final lv = _asIntLit(u.leftOperand!);
      final rv = _asIntLit(u.rightOperand!);
      if (lv != null && _isParam(u.rightOperand!, p0)) {
        switch (op) {
          case '+':
            return (_, int a0) => lv + a0;
          case '-':
            return (_, int a0) => lv - a0;
          case '*':
            return (_, int a0) => lv * a0;
        }
      }
      final l = _compileThisIntExpr1(u.leftOperand!, owner, p0);
      if (l == null) return null;
      if (rv != null) {
        switch (op) {
          case '+':
            return (s, a0) => l(s, a0) + rv;
          case '-':
            return (s, a0) => l(s, a0) - rv;
          case '*':
            return (s, a0) => l(s, a0) * rv;
          case '&':
            return (s, a0) => l(s, a0) & rv;
          case '|':
            return (s, a0) => l(s, a0) | rv;
          case '^':
            return (s, a0) => l(s, a0) ^ rv;
        }
      }
      final r = _compileThisIntExpr1(u.rightOperand!, owner, p0);
      if (r == null) return null;
      switch (op) {
        case '+':
          return (s, a0) => l(s, a0) + r(s, a0);
        case '-':
          return (s, a0) => l(s, a0) - r(s, a0);
        case '*':
          return (s, a0) => l(s, a0) * r(s, a0);
        case '~/':
          return (s, a0) => l(s, a0) ~/ r(s, a0);
        case '%':
          return (s, a0) => l(s, a0) % r(s, a0);
        case '&':
          return (s, a0) => l(s, a0) & r(s, a0);
        case '|':
          return (s, a0) => l(s, a0) | r(s, a0);
        case '^':
          return (s, a0) => l(s, a0) ^ r(s, a0);
        case '<<':
          return (s, a0) => l(s, a0) << r(s, a0);
        case '>>':
          return (s, a0) => l(s, a0) >> r(s, a0);
        case '>>>':
          return (s, a0) => l(s, a0) >>> r(s, a0);
      }
    }
    return null;
  }
}
