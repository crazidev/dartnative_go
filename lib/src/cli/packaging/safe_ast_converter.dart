/// Shared analyzer → serializable-AST converter with shims for
/// newer/unmapped analyzer node types.
///
/// Extracted from `ast_builder.dart` so both the client bundler and the
/// server-component delta bundler use the identical conversion behavior
/// without a duplicate class definition (which causes ambiguous imports).
library;

import 'package:analyzer/dart/ast/ast.dart' as analyzer;
import 'package:tom_ast_generator/tom_ast_generator.dart';

/// Extended [AstConverter] that handles newer/unmapped analyzer nodes
/// such as [analyzer.DottedName], [analyzer.ClassTypeAlias], and
/// `DotShorthand*` expressions.
class SafeAstConverter extends AstConverter {
  @override
  SAstNode? convert(analyzer.AstNode? node) {
    if (node == null) return null;
    // The analyzer still models a `library foo.bar;` name as a
    // LibraryIdentifier; the serializable model spells it SDottedName.
    if (node is analyzer.DottedName) {
      // A dotted name's tokens alternate identifier, '.', identifier, …
      final name = node.tokens
          .where((t) => t.lexeme != '.')
          .map((t) => t.lexeme)
          .join('.');
      return SSimpleIdentifier(
        offset: node.offset,
        length: node.length,
        name: name,
        inDeclarationContext: false,
      );
    }
    if (node is analyzer.ClassTypeAlias) {
      return _convertClassTypeAlias(node);
    }
    if (node is analyzer.DotShorthandPropertyAccess) {
      return _convertDotShorthandPropertyAccess(node);
    }
    if (node is analyzer.DotShorthandInvocation) {
      return _convertDotShorthandInvocation(node);
    }
    if (node is analyzer.DotShorthandConstructorInvocation) {
      return _convertDotShorthandConstructorInvocation(node);
    }
    if (node is analyzer.FunctionTypeAlias) {
      return _convertFunctionTypeAlias(node);
    }
    final res = super.convert(node);
    if (res != null && res.runtimeType.toString().contains('Unknown')) {
      print('[AST] Unhandled node: ${node.runtimeType} -> "$node"');
    }
    return res;
  }

  /// Desugars a legacy function type alias (`typedef R F<T>(params);`) into an
  /// [STypedefDeclaration] whose `type` is an [SGenericFunctionType], because
  /// upstream `tom_ast_generator` drops `returnType` and `parameters` (`type: null`).
  STypedefDeclaration _convertFunctionTypeAlias(
    analyzer.FunctionTypeAlias node,
  ) {
    final metadata = <SAnnotation>[
      for (final annotation in node.metadata)
        if (convert(annotation) case final SAnnotation converted) converted,
    ];
    final returnType = convert(node.returnType) as STypeAnnotation?;
    final parameters = convert(node.parameters) as SFormalParameterList?;
    final fnStart = node.returnType?.offset ?? node.parameters.offset;
    final fnEnd = node.parameters.end;
    return STypedefDeclaration(
      offset: node.offset,
      length: node.length,
      name: SSimpleIdentifier(
        offset: node.name.offset,
        length: node.name.length,
        name: node.name.lexeme,
        inDeclarationContext: true,
      ),
      metadata: metadata,
      typeParameters: convert(node.typeParameters) as STypeParameterList?,
      type: SGenericFunctionType(
        offset: fnStart,
        length: fnEnd - fnStart,
        returnType: returnType,
        parameters: parameters,
        isNullable: false,
      ),
    );
  }

  /// Desugars a mixin application class (`class C = S with M1, M2 implements I;`)
  /// into an [SClassDeclaration], synthesizing forwarding constructors when the
  /// superclass is declared in the same compilation unit.
  SClassDeclaration _convertClassTypeAlias(analyzer.ClassTypeAlias node) {
    final nameEnd = node.typeParameters?.end ?? node.name.end;
    final namePart = SNameWithTypeParameters(
      offset: node.name.offset,
      length: nameEnd - node.name.offset,
      typeName: SSimpleIdentifier(
        offset: node.name.offset,
        length: node.name.length,
        name: node.name.lexeme,
        inDeclarationContext: true,
      ),
      typeParameters: convert(node.typeParameters) as STypeParameterList?,
    );
    final metadata = <SAnnotation>[
      for (final annotation in node.metadata)
        if (convert(annotation) case final SAnnotation converted) converted,
    ];
    final superclass = convert(node.superclass) as SNamedType?;
    final extendsClause = superclass == null
        ? null
        : SExtendsClause(
            offset: node.superclass.offset,
            length: node.superclass.length,
            superclass: superclass,
          );
    final forwardingConstructors = _synthesizeForwardingConstructors(node);
    final SClassBody body = forwardingConstructors.isEmpty
        ? SEmptyClassBody(
            offset: node.semicolon.offset,
            length: node.semicolon.length,
          )
        : SBlockClassBody(
            offset: node.semicolon.offset,
            length: node.semicolon.length,
            members: forwardingConstructors,
          );
    return SClassDeclaration(
      offset: node.offset,
      length: node.length,
      metadata: metadata,
      isAbstract: node.abstractKeyword != null,
      isSealed: node.sealedKeyword != null,
      isBase: node.baseKeyword != null,
      isInterface: node.interfaceKeyword != null,
      isFinal: node.finalKeyword != null,
      isMixin: node.mixinKeyword != null,
      namePart: namePart,
      extendsClause: extendsClause,
      withClause: convert(node.withClause) as SWithClause?,
      implementsClause: convert(node.implementsClause) as SImplementsClause?,
      body: body,
    );
  }

  List<SClassMember> _synthesizeForwardingConstructors(
    analyzer.ClassTypeAlias node,
  ) {
    final parent = node.parent;
    if (parent is! analyzer.CompilationUnit) return const [];

    // Follow any chain of ClassTypeAlias declarations within the same unit to
    // find the underlying ClassDeclaration whose generative constructors are
    // forwarded.
    analyzer.ClassDeclaration? baseClass;
    analyzer.ClassTypeAlias current = node;
    final visited = <String>{node.name.lexeme};
    while (true) {
      if (current.superclass.importPrefix != null) return const [];
      final superName = current.superclass.name.lexeme;
      analyzer.ClassTypeAlias? nextAlias;
      for (final decl in parent.declarations) {
        if (decl is analyzer.ClassDeclaration &&
            decl.namePart.typeName.lexeme == superName) {
          baseClass = decl;
          break;
        }
        if (decl is analyzer.ClassTypeAlias && decl.name.lexeme == superName) {
          nextAlias = decl;
          break;
        }
      }
      if (baseClass != null) break;
      if (nextAlias == null || !visited.add(superName)) return const [];
      current = nextAlias;
    }

    final generativeCtors = <analyzer.ConstructorDeclaration>[];
    final baseBody = baseClass.body;
    if (baseBody is analyzer.BlockClassBody) {
      for (final member in baseBody.members) {
        if (member is analyzer.ConstructorDeclaration &&
            member.factoryKeyword == null) {
          generativeCtors.add(member);
        }
      }
    }
    if (generativeCtors.isEmpty) return const [];

    final synthesized = <SClassMember>[];
    for (final ctor in generativeCtors) {
      final params = <SFormalParameter>[];
      final superArgs = <SArgument>[];
      var syntheticIndex = 0;
      for (final param in ctor.parameters.parameters) {
        final rawName = param.name?.lexeme;
        final isNamed = param.isNamed;
        final paramName = (!isNamed && (rawName == null || rawName == '_'))
            ? '__dn_fwd_${syntheticIndex++}'
            : (rawName ?? '__dn_fwd_${syntheticIndex++}');
        SFormalParameterDefaultClause? defaultClause;
        final rawDefault = param.defaultClause;
        if (rawDefault != null) {
          final convertedDefault = convert(rawDefault.value);
          if (convertedDefault is SExpression) {
            defaultClause = SFormalParameterDefaultClause(
              offset: rawDefault.offset,
              length: rawDefault.length,
              value: convertedDefault,
            );
          }
        }
        params.add(
          SRegularFormalParameter(
            offset: param.offset,
            length: param.length,
            name: SSimpleIdentifier(
              offset: param.name?.offset ?? param.offset,
              length: param.name?.length ?? 0,
              name: paramName,
              inDeclarationContext: true,
            ),
            isRequired: param.isRequired,
            isNamed: isNamed,
            defaultClause: defaultClause,
          ),
        );
        final argExpr = SSimpleIdentifier(
          offset: param.offset,
          length: param.length,
          name: paramName,
          inDeclarationContext: false,
        );
        if (isNamed) {
          superArgs.add(
            SNamedArgument(
              offset: param.offset,
              length: param.length,
              name: SSimpleIdentifier(
                offset: param.name?.offset ?? param.offset,
                length: param.name?.length ?? 0,
                name: paramName,
                inDeclarationContext: true,
              ),
              argumentExpression: argExpr,
            ),
          );
        } else {
          superArgs.add(argExpr);
        }
      }

      synthesized.add(
        SConstructorDeclaration(
          offset: node.offset,
          length: node.length,
          name: ctor.name == null
              ? null
              : SSimpleIdentifier(
                  offset: ctor.name!.offset,
                  length: ctor.name!.length,
                  name: ctor.name!.lexeme,
                  inDeclarationContext: true,
                ),
          typeName: SSimpleIdentifier(
            offset: node.name.offset,
            length: node.name.length,
            name: node.name.lexeme,
            inDeclarationContext: true,
          ),
          isConst: ctor.constKeyword != null,
          parameters: SFormalParameterList(
            offset: ctor.parameters.offset,
            length: ctor.parameters.length,
            parameters: params,
          ),
          initializers: [
            SSuperConstructorInvocation(
              offset: node.offset,
              length: node.length,
              constructorName: ctor.name == null
                  ? null
                  : SSimpleIdentifier(
                      offset: ctor.name!.offset,
                      length: ctor.name!.length,
                      name: ctor.name!.lexeme,
                      inDeclarationContext: false,
                    ),
              argumentList: SArgumentList(
                offset: node.offset,
                length: node.length,
                arguments: superArgs,
              ),
            ),
          ],
          body: SEmptyFunctionBody(
            offset: node.semicolon.offset,
            length: node.semicolon.length,
          ),
        ),
      );
    }
    return synthesized;
  }

  SAstNode _convertDotShorthandPropertyAccess(
    analyzer.DotShorthandPropertyAccess node,
  ) {
    final propId = SSimpleIdentifier(
      offset: node.propertyName.offset,
      length: node.propertyName.length,
      name: node.propertyName.name,
      inDeclarationContext: false,
    );
    final ctx = _inferDotShorthandContext(node);
    if (ctx == null) {
      return SSimpleIdentifier(
        offset: node.offset,
        length: node.length,
        name: node.propertyName.name,
        inDeclarationContext: false,
      );
    }
    if (ctx.prefix == null) {
      return SPrefixedIdentifier(
        offset: node.offset,
        length: node.length,
        prefix: SSimpleIdentifier(
          offset: node.period.offset,
          length: node.period.length,
          name: ctx.name,
          inDeclarationContext: false,
        ),
        identifier: propId,
      );
    }
    return SPropertyAccess(
      offset: node.offset,
      length: node.length,
      target: _buildShorthandTargetExpr(
        node.period.offset,
        node.period.length,
        ctx,
      ),
      operator: '.',
      propertyName: propId,
    );
  }

  SAstNode _convertDotShorthandInvocation(
    analyzer.DotShorthandInvocation node,
  ) {
    final memberName = node.memberName;
    final methodId = SSimpleIdentifier(
      offset: memberName.offset,
      length: memberName.length,
      name: memberName.name,
      inDeclarationContext: false,
    );
    final typeArgs = convert(node.typeArguments) as STypeArgumentList?;
    final argList = convert(node.argumentList) as SArgumentList?;
    final ctx = _inferDotShorthandContext(node);
    if (ctx == null) {
      return SMethodInvocation(
        offset: node.offset,
        length: node.length,
        methodName: methodId,
        typeArguments: typeArgs,
        argumentList: argList,
      );
    }
    if (memberName.name == 'new') {
      return SInstanceCreationExpression(
        offset: node.offset,
        length: node.length,
        isConst: false,
        constructorName: SConstructorName(
          offset: node.period.offset,
          length: memberName.end - node.period.offset,
          type: _buildShorthandNamedType(
            node.period.offset,
            node.period.length,
            ctx,
          ),
          name: null,
        ),
        argumentList: argList,
      );
    }
    return SMethodInvocation(
      offset: node.offset,
      length: node.length,
      target: _buildShorthandTargetExpr(
        node.period.offset,
        node.period.length,
        ctx,
      ),
      operator: '.',
      methodName: methodId,
      typeArguments: typeArgs,
      argumentList: argList,
    );
  }

  SAstNode _convertDotShorthandConstructorInvocation(
    analyzer.DotShorthandConstructorInvocation node,
  ) {
    final ctorName = node.constructorName;
    final typeArgs = convert(node.typeArguments) as STypeArgumentList?;
    final argList = convert(node.argumentList) as SArgumentList?;
    final ctx = _inferDotShorthandContext(node);
    if (ctx == null) {
      return SMethodInvocation(
        offset: node.offset,
        length: node.length,
        methodName: SSimpleIdentifier(
          offset: ctorName.offset,
          length: ctorName.length,
          name: ctorName.name,
          inDeclarationContext: false,
        ),
        typeArguments: typeArgs,
        argumentList: argList,
      );
    }
    return SInstanceCreationExpression(
      offset: node.offset,
      length: node.length,
      isConst: node.isConst || node.constKeyword != null,
      constructorName: SConstructorName(
        offset: node.period.offset,
        length: ctorName.end - node.period.offset,
        type: _buildShorthandNamedType(
          node.period.offset,
          node.period.length,
          ctx,
        ),
        name: ctorName.name == 'new'
            ? null
            : SSimpleIdentifier(
                offset: ctorName.offset,
                length: ctorName.length,
                name: ctorName.name,
                inDeclarationContext: false,
              ),
      ),
      argumentList: argList,
    );
  }

  SExpression _buildShorthandTargetExpr(
    int offset,
    int length,
    ({String? prefix, String name, analyzer.TypeArgumentList? typeArguments})
    ctx,
  ) {
    final nameId = SSimpleIdentifier(
      offset: offset,
      length: length,
      name: ctx.name,
      inDeclarationContext: false,
    );
    if (ctx.prefix == null) return nameId;
    return SPrefixedIdentifier(
      offset: offset,
      length: length,
      prefix: SSimpleIdentifier(
        offset: offset,
        length: length,
        name: ctx.prefix!,
        inDeclarationContext: false,
      ),
      identifier: nameId,
    );
  }

  SNamedType _buildShorthandNamedType(
    int offset,
    int length,
    ({String? prefix, String name, analyzer.TypeArgumentList? typeArguments})
    ctx,
  ) {
    return SNamedType(
      offset: offset,
      length: length,
      importPrefix: ctx.prefix == null
          ? null
          : SSimpleIdentifier(
              offset: offset,
              length: length,
              name: ctx.prefix!,
              inDeclarationContext: false,
            ),
      name: SSimpleIdentifier(
        offset: offset,
        length: length,
        name: ctx.name,
        inDeclarationContext: false,
      ),
      typeArguments: ctx.typeArguments == null
          ? null
          : convert(ctx.typeArguments) as STypeArgumentList?,
      isNullable: false,
    );
  }

  ({String? prefix, String name, analyzer.TypeArgumentList? typeArguments})?
  _inferDotShorthandContext(analyzer.AstNode node) {
    analyzer.AstNode current = node;
    while (true) {
      final parent = current.parent;
      if (parent == null) break;
      if (parent is analyzer.PropertyAccess &&
          identical(parent.target, current)) {
        current = parent;
      } else if (parent is analyzer.MethodInvocation &&
          identical(parent.target, current)) {
        current = parent;
      } else if (parent is analyzer.IndexExpression &&
          identical(parent.target, current)) {
        current = parent;
      } else if (parent is analyzer.FunctionExpressionInvocation &&
          identical(parent.function, current)) {
        current = parent;
      } else if (parent is analyzer.PostfixExpression &&
          identical(parent.operand, current) &&
          parent.operator.lexeme == '!') {
        current = parent;
      } else if (parent is analyzer.CascadeExpression &&
          identical(parent.target, current)) {
        current = parent;
      } else if (parent is analyzer.ParenthesizedExpression &&
          identical(parent.expression, current)) {
        current = parent;
      } else if (parent is analyzer.BinaryExpression &&
          parent.operator.lexeme == '??' &&
          (identical(parent.leftOperand, current) ||
              identical(parent.rightOperand, current))) {
        current = parent;
      } else if (parent is analyzer.ConditionalExpression &&
          (identical(parent.thenExpression, current) ||
              identical(parent.elseExpression, current))) {
        current = parent;
      } else if (parent is analyzer.AwaitExpression &&
          identical(parent.expression, current)) {
        current = parent;
      } else {
        break;
      }
    }
    return _inferContextAtPosition(current);
  }

  ({String? prefix, String name, analyzer.TypeArgumentList? typeArguments})?
  _inferContextAtPosition(analyzer.AstNode outer) {
    final parent = outer.parent;
    if (parent == null) return null;

    if (parent is analyzer.VariableDeclaration &&
        identical(parent.initializer, outer)) {
      final list = parent.parent;
      if (list is analyzer.VariableDeclarationList) {
        return _extractNamedTypeContext(list.type);
      }
      return null;
    }

    if ((parent is analyzer.IfStatement &&
            parent.caseClause == null &&
            identical(parent.expression, outer)) ||
        (parent is analyzer.IfElement &&
            parent.caseClause == null &&
            identical(parent.expression, outer)) ||
        (parent is analyzer.WhileStatement &&
            identical(parent.condition, outer)) ||
        (parent is analyzer.DoStatement &&
            identical(parent.condition, outer)) ||
        (parent is analyzer.ForParts && identical(parent.condition, outer)) ||
        (parent is analyzer.WhenClause &&
            identical(parent.expression, outer)) ||
        (parent is analyzer.ConditionalExpression &&
            identical(parent.condition, outer)) ||
        (parent is analyzer.AssertStatement &&
            identical(parent.condition, outer)) ||
        (parent is analyzer.AssertInitializer &&
            identical(parent.condition, outer)) ||
        (parent is analyzer.PrefixExpression &&
            parent.operator.lexeme == '!' &&
            identical(parent.operand, outer)) ||
        (parent is analyzer.BinaryExpression &&
            (parent.operator.lexeme == '&&' ||
                parent.operator.lexeme == '||'))) {
      return (prefix: null, name: 'bool', typeArguments: null);
    }

    if (parent is analyzer.ForEachParts && identical(parent.iterable, outer)) {
      final loop = parent.parent;
      final isAwait =
          (loop is analyzer.ForStatement && loop.awaitKeyword != null) ||
          (loop is analyzer.ForElement && loop.awaitKeyword != null);
      return (
        prefix: null,
        name: isAwait ? 'Stream' : 'Iterable',
        typeArguments: null,
      );
    }

    if (parent is analyzer.NullAwareElement && identical(parent.value, outer)) {
      return _inferContextAtPosition(parent);
    }
    if (parent is analyzer.IfElement &&
        (identical(parent.thenElement, outer) ||
            identical(parent.elseElement, outer))) {
      return _inferContextAtPosition(parent);
    }
    if (parent is analyzer.ForElement && identical(parent.body, outer)) {
      return _inferContextAtPosition(parent);
    }
    if (parent is analyzer.ListLiteral) {
      final args = parent.typeArguments?.arguments;
      if (args != null && args.isNotEmpty) {
        return _extractNamedTypeContext(args.first);
      }
      return null;
    }
    if (parent is analyzer.SetOrMapLiteral) {
      final args = parent.typeArguments?.arguments;
      if (args != null && args.length == 1) {
        return _extractNamedTypeContext(args.first);
      }
      return null;
    }
    if (parent is analyzer.MapLiteralEntry) {
      final lit = parent.parent;
      if (lit is analyzer.SetOrMapLiteral) {
        final args = lit.typeArguments?.arguments;
        if (args != null && args.length == 2) {
          if (identical(parent.key, outer)) {
            return _extractNamedTypeContext(args[0]);
          }
          if (identical(parent.value, outer)) {
            return _extractNamedTypeContext(args[1]);
          }
        }
      }
      return null;
    }

    if ((parent is analyzer.ReturnStatement &&
            identical(parent.expression, outer)) ||
        (parent is analyzer.ExpressionFunctionBody &&
            identical(parent.expression, outer))) {
      return _inferEnclosingReturnType(parent);
    }

    if (parent is analyzer.FormalParameterDefaultClause &&
        identical(parent.value, outer)) {
      final param = parent.parent;
      if (param is analyzer.FormalParameter) {
        return _inferFormalParameterType(param);
      }
      return null;
    }

    if (parent is analyzer.BinaryExpression &&
        (parent.operator.lexeme == '==' || parent.operator.lexeme == '!=') &&
        identical(parent.rightOperand, outer)) {
      return _inferExpressionType(parent.leftOperand);
    }

    if ((parent is analyzer.RelationalPattern &&
            (parent.operator.lexeme == '==' ||
                parent.operator.lexeme == '!=') &&
            identical(parent.operand, outer)) ||
        (parent is analyzer.ConstantPattern &&
            identical(parent.expression, outer))) {
      return _inferPatternScrutineeType(parent);
    }

    if (parent is analyzer.AssignmentExpression &&
        identical(parent.rightHandSide, outer)) {
      return _inferExpressionType(parent.leftHandSide);
    }

    if (parent is analyzer.NamedArgument &&
        identical(parent.argumentExpression, outer)) {
      final argList = parent.parent;
      if (argList is analyzer.ArgumentList) {
        return _inferCallArgumentType(
          argList,
          namedParam: parent.name.lexeme,
        );
      }
      return null;
    }
    if (parent is analyzer.ArgumentList) {
      var posIndex = 0;
      for (final arg in parent.arguments) {
        if (identical(arg, outer)) {
          return _inferCallArgumentType(parent, positionalIndex: posIndex);
        }
        if (arg is! analyzer.NamedArgument) posIndex++;
      }
      return null;
    }

    return null;
  }

  ({String? prefix, String name, analyzer.TypeArgumentList? typeArguments})?
  _extractNamedTypeContext(
    analyzer.TypeAnnotation? type, {
    bool unwrapFuture = false,
  }) {
    if (type is! analyzer.NamedType) return null;
    final name = type.name.lexeme;
    if (name == 'FutureOr' && type.typeArguments?.arguments.length == 1) {
      return _extractNamedTypeContext(
        type.typeArguments!.arguments.first,
        unwrapFuture: unwrapFuture,
      );
    }
    if (unwrapFuture &&
        name == 'Future' &&
        type.typeArguments?.arguments.length == 1) {
      return _extractNamedTypeContext(type.typeArguments!.arguments.first);
    }
    if (name == 'dynamic' || name == 'void' || name == 'Never') return null;
    return (
      prefix: type.importPrefix?.name.lexeme,
      name: name,
      typeArguments: type.typeArguments,
    );
  }

  ({String? prefix, String name, analyzer.TypeArgumentList? typeArguments})?
  _inferEnclosingReturnType(analyzer.AstNode start) {
    analyzer.AstNode? cur = start;
    var isAsync = false;
    while (cur != null) {
      if (cur is analyzer.FunctionBody) {
        isAsync = cur.isAsynchronous;
      } else if (cur is analyzer.MethodDeclaration) {
        return _extractNamedTypeContext(cur.returnType, unwrapFuture: isAsync);
      } else if (cur is analyzer.FunctionDeclaration) {
        return _extractNamedTypeContext(cur.returnType, unwrapFuture: isAsync);
      } else if (cur is analyzer.FunctionExpression &&
          cur.parent is! analyzer.FunctionDeclaration) {
        return null;
      }
      cur = cur.parent;
    }
    return null;
  }

  ({String? prefix, String name, analyzer.TypeArgumentList? typeArguments})?
  _inferFormalParameterType(analyzer.FormalParameter param) {
    if (param.type != null) return _extractNamedTypeContext(param.type);
    if (param is analyzer.FieldFormalParameter) {
      return _lookupEnclosingFieldType(param, param.name.lexeme);
    }
    return null;
  }

  ({String? prefix, String name, analyzer.TypeArgumentList? typeArguments})?
  _lookupEnclosingFieldType(analyzer.AstNode start, String fieldName) {
    analyzer.AstNode? cur = start.parent;
    while (cur != null) {
      if (cur is analyzer.ClassDeclaration) {
        final body = cur.body;
        if (body is analyzer.BlockClassBody) {
          for (final member in body.members) {
            if (member is analyzer.FieldDeclaration) {
              for (final v in member.fields.variables) {
                if (v.name.lexeme == fieldName) {
                  return _extractNamedTypeContext(member.fields.type);
                }
              }
            }
          }
        }
        return null;
      }
      if (cur is analyzer.ExtensionTypeDeclaration) {
        final namePart = cur.namePart;
        if (namePart is analyzer.PrimaryConstructorDeclaration) {
          for (final p in namePart.formalParameters.parameters) {
            if (p.name?.lexeme == fieldName) {
              return _extractNamedTypeContext(p.type);
            }
          }
        }
        return null;
      }
      cur = cur.parent;
    }
    return null;
  }

  ({String? prefix, String name, analyzer.TypeArgumentList? typeArguments})?
  _inferPatternScrutineeType(analyzer.AstNode pattern) {
    analyzer.AstNode? cur = pattern.parent;
    while (cur != null) {
      if (cur is analyzer.IfStatement && cur.caseClause != null) {
        return _inferExpressionType(cur.expression);
      }
      if (cur is analyzer.IfElement && cur.caseClause != null) {
        return _inferExpressionType(cur.expression);
      }
      if (cur is analyzer.SwitchStatement) {
        return _inferExpressionType(cur.expression);
      }
      if (cur is analyzer.SwitchExpression) {
        return _inferExpressionType(cur.expression);
      }
      cur = cur.parent;
    }
    return null;
  }

  ({String? prefix, String name, analyzer.TypeArgumentList? typeArguments})?
  _inferExpressionType(analyzer.Expression expr) {
    if (expr is analyzer.ParenthesizedExpression) {
      return _inferExpressionType(expr.expression);
    }
    if (expr is analyzer.AsExpression) {
      return _extractNamedTypeContext(expr.type);
    }
    if (expr is analyzer.InstanceCreationExpression) {
      return _extractNamedTypeContext(expr.constructorName.type);
    }
    if (expr is analyzer.MethodInvocation && expr.target == null) {
      final callee = expr.methodName.name;
      final unit = _enclosingUnit(expr);
      if (unit != null) {
        for (final decl in unit.declarations) {
          if (decl is analyzer.ClassDeclaration &&
              decl.namePart.typeName.lexeme == callee) {
            return (
              prefix: null,
              name: callee,
              typeArguments: expr.typeArguments,
            );
          }
          if (decl is analyzer.ExtensionTypeDeclaration &&
              decl.namePart.typeName.lexeme == callee) {
            return (
              prefix: null,
              name: callee,
              typeArguments: expr.typeArguments,
            );
          }
          if (decl is analyzer.FunctionDeclaration &&
              decl.name.lexeme == callee) {
            return _extractNamedTypeContext(decl.returnType);
          }
        }
      }
      return null;
    }
    if (expr is analyzer.SimpleIdentifier) {
      return _lookupIdentifierDeclaredType(expr, expr.name);
    }
    return null;
  }

  ({String? prefix, String name, analyzer.TypeArgumentList? typeArguments})?
  _lookupIdentifierDeclaredType(analyzer.AstNode from, String name) {
    analyzer.AstNode? cur = from;
    while (cur != null) {
      if (cur is analyzer.Block) {
        for (final stmt in cur.statements) {
          if (stmt.offset >= from.offset) break;
          if (stmt is analyzer.VariableDeclarationStatement) {
            for (final v in stmt.variables.variables) {
              if (v.name.lexeme == name) {
                return _extractNamedTypeContext(stmt.variables.type) ??
                    (v.initializer != null
                        ? _inferExpressionType(v.initializer!)
                        : null);
              }
            }
          }
        }
      } else if (cur is analyzer.FunctionExpression) {
        final params = cur.parameters?.parameters;
        if (params != null) {
          for (final p in params) {
            if (p.name?.lexeme == name) return _inferFormalParameterType(p);
          }
        }
      } else if (cur is analyzer.MethodDeclaration) {
        final params = cur.parameters?.parameters;
        if (params != null) {
          for (final p in params) {
            if (p.name?.lexeme == name) return _inferFormalParameterType(p);
          }
        }
      } else if (cur is analyzer.ConstructorDeclaration) {
        for (final p in cur.parameters.parameters) {
          if (p.name?.lexeme == name) return _inferFormalParameterType(p);
        }
      } else if (cur is analyzer.ClassDeclaration) {
        final fieldType = _lookupEnclosingFieldType(from, name);
        if (fieldType != null) return fieldType;
      } else if (cur is analyzer.CompilationUnit) {
        for (final decl in cur.declarations) {
          if (decl is analyzer.TopLevelVariableDeclaration) {
            for (final v in decl.variables.variables) {
              if (v.name.lexeme == name) {
                return _extractNamedTypeContext(decl.variables.type) ??
                    (v.initializer != null
                        ? _inferExpressionType(v.initializer!)
                        : null);
              }
            }
          }
        }
      }
      cur = cur.parent;
    }
    return null;
  }

  ({String? prefix, String name, analyzer.TypeArgumentList? typeArguments})?
  _inferCallArgumentType(
    analyzer.ArgumentList argList, {
    int? positionalIndex,
    String? namedParam,
  }) {
    final unit = _enclosingUnit(argList);
    if (unit == null) return null;
    final call = argList.parent;

    analyzer.FormalParameterList? paramList;
    analyzer.ClassDeclaration? ownerClass;

    if (call is analyzer.MethodInvocation) {
      final target = call.target;
      final methodName = call.methodName.name;
      if (target == null) {
        for (final decl in unit.declarations) {
          if (decl is analyzer.FunctionDeclaration &&
              decl.name.lexeme == methodName) {
            paramList = decl.functionExpression.parameters;
            break;
          }
          if (decl is analyzer.ClassDeclaration &&
              decl.namePart.typeName.lexeme == methodName) {
            ownerClass = decl;
            paramList = _findClassConstructorParams(decl, null);
            break;
          }
        }
      } else if (target is analyzer.SimpleIdentifier) {
        final targetName = target.name;
        for (final decl in unit.declarations) {
          if (decl is analyzer.ClassDeclaration &&
              decl.namePart.typeName.lexeme == targetName) {
            ownerClass = decl;
            paramList =
                _findClassConstructorParams(decl, methodName) ??
                _findClassStaticMethodParams(decl, methodName);
            break;
          }
        }
      }
    } else if (call is analyzer.InstanceCreationExpression) {
      final className = call.constructorName.type.name.lexeme;
      final ctorName = call.constructorName.name?.name;
      for (final decl in unit.declarations) {
        if (decl is analyzer.ClassDeclaration &&
            decl.namePart.typeName.lexeme == className) {
          ownerClass = decl;
          paramList = _findClassConstructorParams(decl, ctorName);
          break;
        }
      }
    }

    if (paramList == null) return null;
    analyzer.FormalParameter? matched;
    if (namedParam != null) {
      for (final p in paramList.parameters) {
        if (p.isNamed && p.name?.lexeme == namedParam) {
          matched = p;
          break;
        }
      }
    } else if (positionalIndex != null) {
      var idx = 0;
      for (final p in paramList.parameters) {
        if (p.isNamed) continue;
        if (idx == positionalIndex) {
          matched = p;
          break;
        }
        idx++;
      }
    }
    if (matched == null) return null;
    if (matched.type != null) return _extractNamedTypeContext(matched.type);
    if (matched is analyzer.FieldFormalParameter && ownerClass != null) {
      final body = ownerClass.body;
      if (body is analyzer.BlockClassBody) {
        for (final member in body.members) {
          if (member is analyzer.FieldDeclaration) {
            for (final v in member.fields.variables) {
              if (v.name.lexeme == matched.name.lexeme) {
                return _extractNamedTypeContext(member.fields.type);
              }
            }
          }
        }
      }
    }
    return null;
  }

  analyzer.FormalParameterList? _findClassConstructorParams(
    analyzer.ClassDeclaration cls,
    String? ctorName,
  ) {
    final body = cls.body;
    if (body is analyzer.BlockClassBody) {
      for (final member in body.members) {
        if (member is analyzer.ConstructorDeclaration &&
            member.name?.lexeme == ctorName) {
          return member.parameters;
        }
      }
    }
    return null;
  }

  analyzer.FormalParameterList? _findClassStaticMethodParams(
    analyzer.ClassDeclaration cls,
    String methodName,
  ) {
    final body = cls.body;
    if (body is analyzer.BlockClassBody) {
      for (final member in body.members) {
        if (member is analyzer.MethodDeclaration &&
            member.isStatic &&
            member.name.lexeme == methodName) {
          return member.parameters;
        }
      }
    }
    return null;
  }

  analyzer.CompilationUnit? _enclosingUnit(analyzer.AstNode node) {
    analyzer.AstNode? cur = node.parent;
    while (cur != null) {
      if (cur is analyzer.CompilationUnit) return cur;
      cur = cur.parent;
    }
    return null;
  }
}
