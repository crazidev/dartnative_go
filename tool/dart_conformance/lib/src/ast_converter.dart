/// Analyzer → serializable-AST conversion and in-memory multi-file AST bundler
/// for Dart SDK conformance tests.
///
/// Mirrors `dartnative_go`'s `SafeAstConverter` without stdout spam, and
/// pre-parses small pure-Dart test helper libraries (`static_type_helper.dart`,
/// `minitest.dart`, `async_minitest.dart`) once per isolate so compiling
/// thousands of tests stays fast.
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/features.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart' as analyzer;
import 'package:path/path.dart' as p;
import 'package:tom_ast_generator/tom_ast_generator.dart';
import 'package:tom_d4rt_ast/runtime.dart' show AstBundle, SStaticFacts;

/// Extended [AstConverter] matching `dartnative_go/lib/src/cli/packaging/safe_ast_converter.dart`.
class ConformanceAstConverter extends AstConverter {
  /// When converting a `PrimaryConstructorBody`'s body, names of declaring
  /// primary parameters whose unqualified reads/writes must resolve to `this.x`
  /// rather than the constructor parameter `x`.
  Set<String>? _declaringThisRedirect;

  @override
  SAstNode? convert(analyzer.AstNode? node) {
    if (node == null) return null;
    if (_declaringThisRedirect != null &&
        node is analyzer.SimpleIdentifier &&
        _declaringThisRedirect!.contains(node.name) &&
        !node.inDeclarationContext()) {
      final parent = node.parent;
      final isMemberOrLabel =
          (parent is analyzer.PropertyAccess &&
              identical(parent.propertyName, node)) ||
          (parent is analyzer.PrefixedIdentifier &&
              identical(parent.identifier, node)) ||
          (parent is analyzer.MethodInvocation &&
              identical(parent.methodName, node)) ||
          (parent is analyzer.Label) ||
          (parent is analyzer.NamedType);
      if (!isMemberOrLabel) {
        return SPropertyAccess(
          offset: node.offset,
          length: node.length,
          target: SThisExpression(offset: node.offset, length: 0),
          propertyName: SSimpleIdentifier(
            offset: node.offset,
            length: node.length,
            name: node.name,
            inDeclarationContext: false,
          ),
        );
      }
    }
    if (node is analyzer.DottedName) {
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
    if (node is analyzer.CastPattern) {
      // Upstream casts the cast-pattern type to SNamedType, which rejects
      // record types (`_ as (int,)`) and function types (`_ as int Function()`).
      return SCastPattern(
        offset: node.offset,
        length: node.length,
        pattern: convert(node.pattern) as SDartPattern,
        type: convert(node.type) as STypeAnnotation,
      );
    }
    if (node is analyzer.ForElement && node.awaitKeyword != null) {
      // Upstream drops the `await` keyword on collection-literal for elements
      // (it only propagates it for ForStatement), so `[await for (x in s) x]`
      // was treated as a synchronous for-in over a Stream.
      final converted = super.convert(node);
      if (converted is SForElement) {
        final parts = converted.forLoopParts;
        SForLoopParts? awaitParts = parts;
        if (parts is SForEachPartsWithDeclaration) {
          awaitParts = SForEachPartsWithDeclaration(
            offset: parts.offset,
            length: parts.length,
            loopVariable: parts.loopVariable,
            iterable: parts.iterable,
            isAwait: true,
          );
        } else if (parts is SForEachPartsWithIdentifier) {
          awaitParts = SForEachPartsWithIdentifier(
            offset: parts.offset,
            length: parts.length,
            identifier: parts.identifier,
            iterable: parts.iterable,
            isAwait: true,
          );
        } else if (parts is SForEachPartsWithPattern) {
          awaitParts = SForEachPartsWithPattern(
            offset: parts.offset,
            length: parts.length,
            pattern: parts.pattern,
            iterable: parts.iterable,
            isAwait: true,
            isFinal: parts.isFinal,
          );
        }
        return SForElement(
          offset: converted.offset,
          length: converted.length,
          forLoopParts: awaitParts,
          body: converted.body,
        );
      }
    }
    if (node is analyzer.PrimaryConstructorBody) {
      return null;
    }
    if (node is analyzer.FormalParameterDefaultClause) {
      return SFormalParameterDefaultClause(
        offset: node.offset,
        length: node.length,
        value: convert(node.value) as SExpression,
      );
    }
    if (node is analyzer.ClassDeclaration &&
        node.namePart is analyzer.PrimaryConstructorDeclaration) {
      return _convertClassWithPrimaryConstructor(node);
    }
    if (node is analyzer.EnumDeclaration &&
        node.namePart is analyzer.PrimaryConstructorDeclaration) {
      return _convertEnumWithPrimaryConstructor(node);
    }
    if (node is analyzer.EnumConstantDeclaration &&
        node.arguments?.constructorSelector != null) {
      final base = super.convert(node);
      if (base is SEnumConstantDeclaration) {
        final selector = node.arguments!.constructorSelector!;
        final ctorName = selector.name.name;
        return SEnumConstantDeclaration(
          offset: base.offset,
          length: base.length,
          name: base.name,
          metadata: [
            ...base.metadata,
            SAnnotation(
              offset: selector.offset,
              length: selector.length,
              name: SSimpleIdentifier(
                offset: selector.offset,
                length: selector.length,
                name: '__dn_enum_ctor__',
                inDeclarationContext: false,
              ),
              constructorName: SSimpleIdentifier(
                offset: selector.name.offset,
                length: selector.name.length,
                name: ctorName,
                inDeclarationContext: false,
              ),
            ),
          ],
          typeArguments: base.typeArguments,
          arguments: base.arguments,
        );
      }
      return base;
    }
    return super.convert(node);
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

  /// Desugars `class C(final int x, var int y) { ... this : ... { ... } }` into
  /// a regular [SClassDeclaration] with synthesized fields and constructor.
  SClassDeclaration _convertClassWithPrimaryConstructor(
    analyzer.ClassDeclaration node,
  ) {
    final primary = node.namePart as analyzer.PrimaryConstructorDeclaration;
    final namePart = SNameWithTypeParameters(
      offset: primary.typeName.offset,
      length:
          (primary.typeParameters?.end ?? primary.typeName.end) -
          primary.typeName.offset,
      typeName: SSimpleIdentifier(
        offset: primary.typeName.offset,
        length: primary.typeName.length,
        name: primary.typeName.lexeme,
        inDeclarationContext: true,
      ),
      typeParameters: convert(primary.typeParameters) as STypeParameterList?,
    );
    final metadata = <SAnnotation>[
      for (final annotation in node.metadata)
        if (convert(annotation) case final SAnnotation converted) converted,
    ];
    final bodyNode = node.body;
    final existingMembers = <SClassMember>[
      if (bodyNode is analyzer.BlockClassBody)
        for (final m in bodyNode.members)
          if (m is! analyzer.PrimaryConstructorBody)
            if (convert(m) case final SClassMember cm) cm,
    ];
    final primaryBody = primary.body ??
        (bodyNode is analyzer.BlockClassBody
            ? bodyNode.members
                  .whereType<analyzer.PrimaryConstructorBody>()
                  .firstOrNull
            : null);
    final extracted = _extractPrimaryFieldInitializers(existingMembers);
    final synthesized = _desugarPrimaryConstructorMembers(
      primary,
      primaryBody,
      forceConst: false,
      leadingInitializers: extracted.initializers,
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
      extendsClause: convert(node.extendsClause) as SExtendsClause?,
      withClause: convert(node.withClause) as SWithClause?,
      implementsClause: convert(node.implementsClause) as SImplementsClause?,
      body: SBlockClassBody(
        offset: bodyNode.offset,
        length: bodyNode.length,
        members: [...synthesized, ...extracted.members],
      ),
    );
  }

  /// Desugars `enum E(final int x) { e1(1); ... this : ... }` into a regular
  /// [SEnumDeclaration] with synthesized fields and a const constructor.
  SEnumDeclaration _convertEnumWithPrimaryConstructor(
    analyzer.EnumDeclaration node,
  ) {
    final primary = node.namePart as analyzer.PrimaryConstructorDeclaration;
    final namePart = SNameWithTypeParameters(
      offset: primary.typeName.offset,
      length:
          (primary.typeParameters?.end ?? primary.typeName.end) -
          primary.typeName.offset,
      typeName: SSimpleIdentifier(
        offset: primary.typeName.offset,
        length: primary.typeName.length,
        name: primary.typeName.lexeme,
        inDeclarationContext: true,
      ),
      typeParameters: convert(primary.typeParameters) as STypeParameterList?,
    );
    final metadata = <SAnnotation>[
      for (final annotation in node.metadata)
        if (convert(annotation) case final SAnnotation converted) converted,
    ];
    final bodyNode = node.body;
    final constants = <SEnumConstantDeclaration>[
      if (bodyNode is analyzer.BlockEnumBody)
        for (final c in bodyNode.constants)
          if (convert(c) case final SEnumConstantDeclaration ec) ec,
    ];
    final existingMembers = <SClassMember>[
      if (bodyNode is analyzer.BlockEnumBody)
        for (final m in bodyNode.members)
          if (m is! analyzer.PrimaryConstructorBody)
            if (convert(m) case final SClassMember cm) cm,
    ];
    final primaryBody = primary.body ??
        (bodyNode is analyzer.BlockEnumBody
            ? bodyNode.members
                  .whereType<analyzer.PrimaryConstructorBody>()
                  .firstOrNull
            : null);
    final extracted = _extractPrimaryFieldInitializers(existingMembers);
    final synthesized = _desugarPrimaryConstructorMembers(
      primary,
      primaryBody,
      forceConst: true,
      leadingInitializers: extracted.initializers,
    );
    return SEnumDeclaration(
      offset: node.offset,
      length: node.length,
      metadata: metadata,
      namePart: namePart,
      withClause: convert(node.withClause) as SWithClause?,
      implementsClause: convert(node.implementsClause) as SImplementsClause?,
      body: SBlockEnumBody(
        offset: bodyNode.offset,
        length: bodyNode.length,
        constants: constants,
        members: [...synthesized, ...extracted.members],
      ),
    );
  }

  ({List<SClassMember> members, List<SConstructorInitializer> initializers})
  _extractPrimaryFieldInitializers(List<SClassMember> existingMembers) {
    final members = <SClassMember>[];
    final initializers = <SConstructorInitializer>[];
    for (final m in existingMembers) {
      if (m is SFieldDeclaration && !m.isStatic) {
        final list = m.fields;
        if (list != null && !list.isLate && !list.isConst) {
          var changed = false;
          final updatedVars = <SVariableDeclaration>[];
          for (final v in list.variables) {
            final init = v.initializer;
            final name = v.name;
            if (init != null && name != null) {
              changed = true;
              initializers.add(
                SConstructorFieldInitializer(
                  offset: v.offset,
                  length: v.length,
                  fieldName: SSimpleIdentifier(
                    offset: name.offset,
                    length: name.length,
                    name: name.name,
                  ),
                  expression: init,
                ),
              );
              updatedVars.add(
                SVariableDeclaration(
                  offset: v.offset,
                  length: v.length,
                  name: name,
                ),
              );
            } else {
              updatedVars.add(v);
            }
          }
          if (changed) {
            members.add(
              SFieldDeclaration(
                offset: m.offset,
                length: m.length,
                metadata: m.metadata,
                isStatic: m.isStatic,
                fields: SVariableDeclarationList(
                  offset: list.offset,
                  length: list.length,
                  isFinal: list.isFinal,
                  isConst: list.isConst,
                  isLate: list.isLate,
                  type: list.type,
                  variables: updatedVars,
                ),
              ),
            );
            continue;
          }
        }
      }
      members.add(m);
    }
    return (members: members, initializers: initializers);
  }

  List<SClassMember> _desugarPrimaryConstructorMembers(
    analyzer.PrimaryConstructorDeclaration primary,
    analyzer.PrimaryConstructorBody? primaryBody, {
    required bool forceConst,
    List<SConstructorInitializer> leadingInitializers = const [],
  }) {
    final fields = <SFieldDeclaration>[];
    final ctorParams = <SFormalParameter>[];
    final paramList = primary.formalParameters;
    final bodyInits = <SConstructorInitializer>[
      ...leadingInitializers,
      if (primaryBody != null)
        for (final init in primaryBody.initializers)
          if (convert(init) case final SConstructorInitializer ci) ci,
    ];

    final declaringNames = <String>{};
    final declaringInits = <SConstructorInitializer>[];
    for (final p in paramList.parameters) {
      final defaultClause = p.defaultClause != null
          ? convert(p.defaultClause!) as SFormalParameterDefaultClause?
          : null;
      final isDeclaring =
          p is analyzer.RegularFormalParameter &&
          p.constFinalOrVarKeyword != null;
      final pName = p.name;
      if (isDeclaring && pName != null) {
        final isFinal = p.constFinalOrVarKeyword!.lexeme == 'final';
        final fieldType = convert(p.type) as STypeAnnotation?;
        fields.add(
          SFieldDeclaration(
            offset: p.offset,
            length: p.length,
            isStatic: false,
            fields: SVariableDeclarationList(
              offset: p.offset,
              length: p.length,
              isFinal: isFinal,
              isConst: false,
              isLate: false,
              type: fieldType,
              variables: [
                SVariableDeclaration(
                  offset: pName.offset,
                  length: pName.length,
                  name: SSimpleIdentifier(
                    offset: pName.offset,
                    length: pName.length,
                    name: pName.lexeme,
                    inDeclarationContext: true,
                  ),
                ),
              ],
            ),
          ),
        );
        if (primaryBody != null || leadingInitializers.isNotEmpty) {
          declaringNames.add(pName.lexeme);
          // Wildcard `_` is non-binding as a regular parameter in Dart 3.7,
          // so bind the synthesized declaring parameter under a unique internal
          // name when initializing `this._`.
          final syntheticParamName = pName.lexeme == '_'
              ? '__dn_declaring_wildcard_${ctorParams.length}'
              : pName.lexeme;
          declaringInits.add(
            SConstructorFieldInitializer(
              offset: p.offset,
              length: p.length,
              fieldName: SSimpleIdentifier(
                offset: pName.offset,
                length: pName.length,
                name: pName.lexeme,
              ),
              expression: SSimpleIdentifier(
                offset: pName.offset,
                length: pName.length,
                name: syntheticParamName,
              ),
            ),
          );
          ctorParams.add(
            SRegularFormalParameter(
              offset: p.offset,
              length: p.length,
              name: SSimpleIdentifier(
                offset: pName.offset,
                length: pName.length,
                name: syntheticParamName,
                inDeclarationContext: false,
              ),
              type: fieldType,
              isNamed: p.isNamed,
              isRequired: p.isRequiredNamed,
              defaultClause: defaultClause,
            ),
          );
        } else {
          ctorParams.add(
            SFieldFormalParameter(
              offset: p.offset,
              length: p.length,
              name: SSimpleIdentifier(
                offset: pName.offset,
                length: pName.length,
                name: pName.lexeme,
                inDeclarationContext: false,
              ),
              type: fieldType,
              isNamed: p.isNamed,
              isRequired: p.isRequiredNamed,
              defaultClause: defaultClause,
            ),
          );
        }
      } else if (convert(p) case final SFormalParameter converted) {
        ctorParams.add(converted);
      }
    }

    if (declaringInits.isNotEmpty) {
      bodyInits.insertAll(0, declaringInits);
    }

    final ctorName = primary.constructorName?.name;
    SFunctionBody? convertedBody;
    if (primaryBody != null) {
      final prevRedirect = _declaringThisRedirect;
      _declaringThisRedirect = declaringNames.isEmpty ? null : declaringNames;
      try {
        convertedBody = convert(primaryBody.body) as SFunctionBody?;
      } finally {
        _declaringThisRedirect = prevRedirect;
      }
    }
    final ctorBody = primaryBody != null
        ? (convertedBody ??
              SEmptyFunctionBody(
                offset: primaryBody.offset,
                length: primaryBody.length,
              ))
        : SEmptyFunctionBody(
            offset: primary.offset,
            length: primary.length,
          );
    final ctor = SConstructorDeclaration(
      offset: primary.offset,
      length: primary.length,
      typeName: SSimpleIdentifier(
        offset: primary.typeName.offset,
        length: primary.typeName.length,
        name: primary.typeName.lexeme,
        inDeclarationContext: false,
      ),
      name: ctorName == null || ctorName.lexeme == 'new'
          ? null
          : SSimpleIdentifier(
              offset: ctorName.offset,
              length: ctorName.length,
              name: ctorName.lexeme,
              inDeclarationContext: true,
            ),
      parameters: SFormalParameterList(
        offset: paramList.offset,
        length: paramList.length,
        parameters: ctorParams,
      ),
      initializers: bodyInits,
      body: ctorBody,
      isConst: forceConst || primary.constKeyword != null,
      isFactory: false,
    );
    return [...fields, ctor];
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
      target: _buildShorthandTargetExpr(node.period.offset, node.period.length, ctx),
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
    // Walk up through selector chains, `!`, `??`, ternary branches, cascades,
    // and parentheses to find the outermost expression receiving the context
    // type (per the Dart dot shorthands specification).
    analyzer.AstNode current = node;
    ({String? prefix, String name, analyzer.TypeArgumentList? typeArguments})?
    fallbackContext;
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
      } else if (parent is analyzer.FunctionReference &&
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
        if (identical(parent.rightOperand, current) &&
            fallbackContext == null) {
          fallbackContext = _inferExpressionType(parent.leftOperand);
        }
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
    return _inferContextAtPosition(current) ?? fallbackContext;
  }

  ({String? prefix, String name, analyzer.TypeArgumentList? typeArguments})?
  _inferContextAtPosition(analyzer.AstNode outer) {
    final parent = outer.parent;
    if (parent == null) return null;

    // 1. Variable declaration: `T x = .foo;`
    if (parent is analyzer.VariableDeclaration &&
        identical(parent.initializer, outer)) {
      final list = parent.parent;
      if (list is analyzer.VariableDeclarationList) {
        return _extractNamedTypeContext(list.type);
      }
      return null;
    }

    // 2. Language-defined `bool` contexts.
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

    // 3. Language-defined `Iterable` / `Stream` contexts (`for (x in .foo)`).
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

    // 4. Collection literals (including null-aware / if / for elements).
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
    if (parent is analyzer.RecordLiteral) {
      final recType = _inferTypeAnnotationAtPosition(parent);
      if (recType is analyzer.RecordTypeAnnotation) {
        if (outer is analyzer.NamedArgument) {
          final argName = outer.name.lexeme;
          for (final nf
              in recType.namedFields?.fields ??
                  const <analyzer.RecordTypeAnnotationNamedField>[]) {
            if (nf.name.lexeme == argName) {
              return _extractNamedTypeContext(nf.type);
            }
          }
        } else {
          var posIdx = 0;
          for (final f in parent.fields) {
            if (f is analyzer.NamedArgument) continue;
            if (identical(f, outer)) {
              if (posIdx < recType.positionalFields.length) {
                return _extractNamedTypeContext(
                  recType.positionalFields[posIdx].type,
                );
              }
              break;
            }
            posIdx++;
          }
        }
      }
      return null;
    }
    if (parent is analyzer.ListLiteral) {
      final args =
          parent.typeArguments?.arguments ??
          _extractNamedTypeArgs(_inferTypeAnnotationAtPosition(parent));
      if (args != null && args.isNotEmpty) {
        return _extractNamedTypeContext(args.first);
      }
      return null;
    }
    if (parent is analyzer.SetOrMapLiteral) {
      final args =
          parent.typeArguments?.arguments ??
          _extractNamedTypeArgs(_inferTypeAnnotationAtPosition(parent));
      if (args != null && args.length == 1) {
        return _extractNamedTypeContext(args.first);
      }
      return null;
    }
    if (parent is analyzer.MapLiteralEntry) {
      final lit = parent.parent;
      if (lit is analyzer.SetOrMapLiteral) {
        final args =
            lit.typeArguments?.arguments ??
            _extractNamedTypeArgs(_inferTypeAnnotationAtPosition(lit));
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

    // 5. Return statements and expression-bodied functions/methods.
    if ((parent is analyzer.ReturnStatement &&
            identical(parent.expression, outer)) ||
        (parent is analyzer.ExpressionFunctionBody &&
            identical(parent.expression, outer))) {
      return _inferEnclosingReturnType(parent);
    }

    // 6. Parameter default value: `foo(T x = const .bar())` / `C({this.f = const .bar()})`.
    if (parent is analyzer.FormalParameterDefaultClause &&
        identical(parent.value, outer)) {
      final param = parent.parent;
      if (param is analyzer.FormalParameter) {
        return _inferFormalParameterType(param);
      }
      return null;
    }

    // 7. Equality (`lhs == .foo`, `lhs != .foo`).
    // The LHS provides the shorthand namespace only; RHS type arguments are
    // inferred against `Object` (not copied from the LHS's type arguments).
    if (parent is analyzer.BinaryExpression &&
        (parent.operator.lexeme == '==' || parent.operator.lexeme == '!=') &&
        identical(parent.rightOperand, outer)) {
      final lhsCtx = _inferExpressionType(parent.leftOperand);
      if (lhsCtx == null) return null;
      return (prefix: lhsCtx.prefix, name: lhsCtx.name, typeArguments: null);
    }

    // 8. Patterns (`case == const .foo` / `case .foo`).
    if ((parent is analyzer.RelationalPattern &&
            (parent.operator.lexeme == '==' ||
                parent.operator.lexeme == '!=') &&
            identical(parent.operand, outer)) ||
        (parent is analyzer.ConstantPattern &&
            identical(parent.expression, outer))) {
      return _inferPatternScrutineeType(parent);
    }

    // 9. Assignment (`x = .foo`) and constructor field initializer (`: c = .foo`).
    if (parent is analyzer.AssignmentExpression &&
        identical(parent.rightHandSide, outer)) {
      return _inferExpressionType(parent.leftHandSide);
    }
    if (parent is analyzer.ConstructorFieldInitializer &&
        identical(parent.expression, outer)) {
      return _lookupEnclosingFieldType(parent, parent.fieldName.name);
    }

    // 10. Call arguments to same-unit functions/constructors/methods.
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
        final p = cur.parent;
        if (p is analyzer.VariableDeclaration &&
            identical(p.initializer, cur)) {
          final list = p.parent;
          if (list is analyzer.VariableDeclarationList &&
              list.type is analyzer.GenericFunctionType) {
            final gft = list.type as analyzer.GenericFunctionType;
            return _extractNamedTypeContext(
              gft.returnType,
              unwrapFuture: isAsync,
            );
          }
        }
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

  analyzer.NodeList<analyzer.TypeAnnotation>? _extractNamedTypeArgs(
    analyzer.TypeAnnotation? type,
  ) {
    if (type is analyzer.NamedType) {
      return type.typeArguments?.arguments;
    }
    return null;
  }

  analyzer.TypeAnnotation? _inferTypeAnnotationAtPosition(
    analyzer.AstNode outer,
  ) {
    final parent = outer.parent;
    if (parent == null) return null;
    if (parent is analyzer.VariableDeclaration &&
        identical(parent.initializer, outer)) {
      final list = parent.parent;
      if (list is analyzer.VariableDeclarationList) return list.type;
      return null;
    }
    if (parent is analyzer.AssignmentExpression &&
        identical(parent.rightHandSide, outer)) {
      return _inferExpressionTypeAnnotation(parent.leftHandSide);
    }
    if (parent is analyzer.ListLiteral) {
      final args =
          parent.typeArguments?.arguments ??
          _extractNamedTypeArgs(_inferTypeAnnotationAtPosition(parent));
      if (args != null && args.isNotEmpty) return args.first;
      return null;
    }
    if (parent is analyzer.SetOrMapLiteral) {
      final args =
          parent.typeArguments?.arguments ??
          _extractNamedTypeArgs(_inferTypeAnnotationAtPosition(parent));
      if (args != null && args.length == 1) return args.first;
      return null;
    }
    if (parent is analyzer.MapLiteralEntry) {
      final lit = parent.parent;
      if (lit is analyzer.SetOrMapLiteral) {
        final args =
            lit.typeArguments?.arguments ??
            _extractNamedTypeArgs(_inferTypeAnnotationAtPosition(lit));
        if (args != null && args.length == 2) {
          if (identical(parent.key, outer)) return args[0];
          if (identical(parent.value, outer)) return args[1];
        }
      }
      return null;
    }
    return null;
  }

  analyzer.TypeAnnotation? _inferExpressionTypeAnnotation(
    analyzer.Expression expr,
  ) {
    if (expr is analyzer.ParenthesizedExpression) {
      return _inferExpressionTypeAnnotation(expr.expression);
    }
    if (expr is analyzer.PropertyAccess) {
      final targetType = _inferExpressionType(expr.realTarget);
      if (targetType != null) {
        final unit = _enclosingUnit(expr);
        if (unit != null) {
          final propName = expr.propertyName.name;
          for (final decl in unit.declarations) {
            if (decl is analyzer.ClassDeclaration &&
                decl.namePart.typeName.lexeme == targetType.name) {
              final body = decl.body;
              if (body is analyzer.BlockClassBody) {
                for (final member in body.members) {
                  if (member is analyzer.FieldDeclaration) {
                    for (final v in member.fields.variables) {
                      if (v.name.lexeme == propName) {
                        return member.fields.type;
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
      return null;
    }
    if (expr is analyzer.SimpleIdentifier) {
      final name = expr.name;
      analyzer.AstNode? cur = expr.parent;
      while (cur != null) {
        if (cur is analyzer.VariableDeclarationStatement) {
          for (final v in cur.variables.variables) {
            if (v.name.lexeme == name) return cur.variables.type;
          }
        } else if (cur is analyzer.Block) {
          for (final stmt in cur.statements) {
            if (stmt is analyzer.VariableDeclarationStatement) {
              for (final v in stmt.variables.variables) {
                if (v.name.lexeme == name) return stmt.variables.type;
              }
            }
          }
        } else if (cur is analyzer.ClassDeclaration) {
          final body = cur.body;
          if (body is analyzer.BlockClassBody) {
            for (final member in body.members) {
              if (member is analyzer.FieldDeclaration) {
                for (final v in member.fields.variables) {
                  if (v.name.lexeme == name) return member.fields.type;
                }
              }
            }
          }
        }
        cur = cur.parent;
      }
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
    if (expr is analyzer.ListLiteral) {
      return (prefix: null, name: 'List', typeArguments: expr.typeArguments);
    }
    if (expr is analyzer.InstanceCreationExpression) {
      return _extractNamedTypeContext(expr.constructorName.type);
    }
    if (expr is analyzer.MethodInvocation && expr.target == null) {
      final callee = expr.methodName.name;
      // Check if callee is a class/extension type in the same unit (constructor
      // call without `new`) or a typed top-level function.
      final unit = _enclosingUnit(expr);
      if (unit != null) {
        for (final decl in unit.declarations) {
          if (decl is analyzer.ClassDeclaration &&
              decl.namePart.typeName.lexeme == callee) {
            return (prefix: null, name: callee, typeArguments: expr.typeArguments);
          }
          if (decl is analyzer.ExtensionTypeDeclaration &&
              decl.namePart.typeName.lexeme == callee) {
            return (prefix: null, name: callee, typeArguments: expr.typeArguments);
          }
          if (decl is analyzer.FunctionDeclaration &&
              decl.name.lexeme == callee) {
            return _extractNamedTypeContext(decl.returnType);
          }
        }
      }
      return null;
    }
    if (expr is analyzer.PropertyAccess) {
      final targetType = _inferExpressionType(expr.realTarget);
      if (targetType != null) {
        final unit = _enclosingUnit(expr);
        if (unit != null) {
          final propName = expr.propertyName.name;
          for (final decl in unit.declarations) {
            if (decl is analyzer.ClassDeclaration &&
                decl.namePart.typeName.lexeme == targetType.name) {
              final body = decl.body;
              if (body is analyzer.BlockClassBody) {
                for (final member in body.members) {
                  if (member is analyzer.FieldDeclaration) {
                    for (final v in member.fields.variables) {
                      if (v.name.lexeme == propName) {
                        return _extractNamedTypeContext(member.fields.type);
                      }
                    }
                  } else if (member is analyzer.MethodDeclaration &&
                      member.isGetter &&
                      member.name.lexeme == propName) {
                    return _extractNamedTypeContext(member.returnType);
                  } else if (member is analyzer.MethodDeclaration &&
                      member.isSetter &&
                      member.name.lexeme == propName) {
                    final firstParam =
                        member.parameters?.parameters.firstOrNull;
                    if (firstParam != null) {
                      return _inferFormalParameterType(firstParam);
                    }
                  }
                }
              }
            }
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
      final target = call.isCascaded ? call.realTarget : call.target;
      final methodName = call.methodName.name;
      if (target == null) {
        // Could be a top-level function or an unnamed constructor call `C(...)`.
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
      } else {
        final targetTypeName = target is analyzer.SimpleIdentifier
            ? target.name
            : _inferExpressionType(target)?.name;
        if (targetTypeName != null) {
          for (final decl in unit.declarations) {
            if (decl is analyzer.ClassDeclaration &&
                decl.namePart.typeName.lexeme == targetTypeName) {
              ownerClass = decl;
              paramList =
                  _findClassConstructorParams(decl, methodName) ??
                  _findClassStaticMethodParams(decl, methodName) ??
                  _findClassInstanceMethodParams(decl, methodName);
              break;
            }
          }
        }
        if (paramList == null && target is analyzer.SimpleIdentifier) {
          final targetType = _inferExpressionType(target);
          if (targetType != null) {
            for (final decl in unit.declarations) {
              if (decl is analyzer.ClassDeclaration &&
                  decl.namePart.typeName.lexeme == targetType.name) {
                ownerClass = decl;
                paramList = _findClassInstanceMethodParams(decl, methodName);
                break;
              }
            }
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
    } else if (call is analyzer.EnumConstantArguments) {
      final enumConst = call.parent;
      final enumDecl = enumConst?.parent?.parent;
      if (enumDecl is analyzer.EnumDeclaration) {
        final ctorName = call.constructorSelector?.name.name;
        final body = enumDecl.body;
        if (body is analyzer.BlockEnumBody) {
          for (final m in body.members) {
            if (m is analyzer.ConstructorDeclaration &&
                m.factoryKeyword == null &&
                (m.name?.lexeme ?? '') == (ctorName ?? '')) {
              paramList = m.parameters;
              break;
            }
          }
          if (paramList != null) {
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
            if (matched != null) {
              if (matched.type != null) {
                return _extractNamedTypeContext(matched.type);
              }
              if (matched is analyzer.FieldFormalParameter) {
                for (final m in body.members) {
                  if (m is analyzer.FieldDeclaration) {
                    for (final v in m.fields.variables) {
                      if (v.name.lexeme == matched.name.lexeme) {
                        return _extractNamedTypeContext(m.fields.type);
                      }
                    }
                  }
                }
              }
            }
          }
        }
        return null;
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

  analyzer.FormalParameterList? _findClassInstanceMethodParams(
    analyzer.ClassDeclaration cls,
    String methodName,
  ) {
    final body = cls.body;
    if (body is analyzer.BlockClassBody) {
      for (final member in body.members) {
        if (member is analyzer.MethodDeclaration &&
            !member.isStatic &&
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

/// Package URIs bridged natively by the conformance runner (never AST-bundled).
const kConformanceBridgedUris = <String>{
  'package:expect/expect.dart',
  'package:expect/async_helper.dart',
  'package:async_helper/async_helper.dart',
  'package:expect/variations.dart',
  'package:expect/config.dart',
  'package:meta/meta.dart',
  'package:reload_test/reload_test_utils.dart',
};

/// Result of compiling a virtual or on-disk test project into an [AstBundle].
class CompiledBundle {
  final AstBundle bundle;
  final Map<String, String> fingerprints;

  const CompiledBundle({
    required this.bundle,
    required this.fingerprints,
  });
}

/// Exception thrown when Dart source fails to parse or convert into an AST.
class AstCompileException implements Exception {
  final String message;
  const AstCompileException(this.message);

  @override
  String toString() => 'AstCompileException: $message';
}

/// Caches parsed helper units (`static_type_helper.dart`, `minitest.dart`, etc.)
/// across tests in the same isolate.
class ConformanceBundler {
  final String sdkCacheDir;
  final Map<String, ({SCompilationUnit unit, String source, String fp})>
      _cachedPackageModules = {};

  ConformanceBundler({required this.sdkCacheDir});

  /// Parses a single Dart source string into an [SCompilationUnit].
  static SCompilationUnit parseSource(
    String source, {
    required String pathHint,
  }) {
    final result = parseString(
      content: source,
      path: pathHint,
      featureSet: FeatureSet.latestLanguageVersion(),
      throwIfDiagnostics: false,
    );
    if (result.errors.isNotEmpty) {
      final first = result.errors.first;
      final loc = result.lineInfo.getLocation(first.offset);
      throw AstCompileException(
        'Parse error at $pathHint:${loc.lineNumber}:${loc.columnNumber}: '
        '${first.message}',
      );
    }
    final converter = ConformanceAstConverter();
    return converter.convertCompilationUnit(result.unit);
  }

  /// Compiles an on-disk language test (possibly with modified multi-test
  /// source for the entry file) plus all transitively imported/exported/part
  /// relative files and helper packages into an [AstBundle].
  Future<CompiledBundle> compileLanguageTest({
    required String entryFilePath,
    required String entrySource,
  }) async {
    final entryAbs = p.normalize(p.absolute(entryFilePath));
    final entryUri = Uri.file(entryAbs).toString();
    final modules = <String, SCompilationUnit>{};
    final sources = <String, String>{};
    final fingerprints = <String, String>{};
    final visited = <String>{};

    void visitFile(String absPath, {String? overrideSource}) {
      final norm = p.normalize(absPath);
      final uri = Uri.file(norm).toString();
      if (!visited.add(uri)) return;

      final String src;
      if (overrideSource != null) {
        src = overrideSource;
      } else {
        final file = File(norm);
        if (!file.existsSync()) {
          throw AstCompileException('Missing imported file: $norm');
        }
        src = file.readAsStringSync();
      }

      final unit = parseSource(src, pathHint: norm);
      modules[uri] = unit;
      sources[uri] = src;
      fingerprints[uri] = fnv1aHex(src);

      final dir = p.dirname(norm);
      for (final refUri in _extractDirectiveUris(unit)) {
        if (refUri.startsWith('dart:')) continue;
        if (kConformanceBridgedUris.contains(refUri)) continue;
        if (refUri.startsWith('package:')) {
          _attachSdkPackageModule(refUri, modules, sources, fingerprints);
          continue;
        }
        final resolved = p.normalize(p.join(dir, refUri));
        visitFile(resolved);
      }
    }

    visitFile(entryAbs, overrideSource: entrySource);

    final facts = _hasExtensionDeclaration(modules)
        ? await _collectFacts(
            modules: sources,
            projectRoot: _commonFileProjectRoot(modules),
          )
        : null;

    return CompiledBundle(
      bundle: AstBundle(
        entryPointUri: entryUri,
        modules: modules,
        sources: sources,
        facts: facts,
      ),
      fingerprints: fingerprints,
    );
  }

  /// Compiles a virtual multi-file project (used for `tests/hot_reload`
  /// generations where `files` maps relative path e.g. `main.dart`, `lib.dart`
  /// to source text) under `package:<packageName>/...`.
  Future<CompiledBundle> compileVirtualProject({
    required Map<String, String> files,
    String entryFile = 'main.dart',
    String packageName = 'hot_reload_test',
  }) async {
    if (!files.containsKey(entryFile)) {
      throw AstCompileException(
        'Virtual project missing entry "$entryFile". '
        'Available: ${files.keys.join(', ')}',
      );
    }

    final entryUri = 'package:$packageName/$entryFile';
    final modules = <String, SCompilationUnit>{};
    final sources = <String, String>{};
    final fingerprints = <String, String>{};
    final visited = <String>{};

    void visitVirtual(String relPath) {
      final normRel = p.posix.normalize(relPath.replaceAll('\\', '/'));
      final uri = 'package:$packageName/$normRel';
      if (!visited.add(uri)) return;

      final src = files[normRel];
      if (src == null) {
        throw AstCompileException(
          'Missing virtual file "$normRel" (available: ${files.keys.join(', ')})',
        );
      }
      final unit = parseSource(src, pathHint: normRel);
      modules[uri] = unit;
      sources[uri] = src;
      fingerprints[uri] = fnv1aHex(src);

      final dir = p.posix.dirname(normRel);
      for (final refUri in _extractDirectiveUris(unit)) {
        if (refUri.startsWith('dart:')) continue;
        if (kConformanceBridgedUris.contains(refUri)) continue;
        if (refUri.startsWith('package:$packageName/')) {
          visitVirtual(refUri.substring('package:$packageName/'.length));
          continue;
        }
        if (refUri.startsWith('package:')) {
          _attachSdkPackageModule(refUri, modules, sources, fingerprints);
          continue;
        }
        final target = dir == '.' ? refUri : p.posix.join(dir, refUri);
        visitVirtual(target);
      }
    }

    visitVirtual(entryFile);

    final facts = _hasExtensionDeclaration(modules)
        ? await _collectFacts(modules: sources, projectRoot: null)
        : null;

    return CompiledBundle(
      bundle: AstBundle(
        entryPointUri: entryUri,
        modules: modules,
        sources: sources,
        facts: facts,
      ),
      fingerprints: fingerprints,
    );
  }

  static final AstResolver _resolver = AstResolver();

  static bool _hasExtensionDeclaration(Map<String, SCompilationUnit> modules) {
    for (final unit in modules.values) {
      for (final decl in unit.declarations) {
        if (decl is SExtensionDeclaration) return true;
      }
    }
    return false;
  }

  /// Resolves the bundled sources and records the analyzer's static facts
  /// (extension selections and inferred type arguments). Facts are an
  /// optional optimization: resolver errors or failures simply yield null,
  /// and the runtime falls back to its non-fact behaviour.
  Future<SStaticFacts?> _collectFacts({
    required Map<String, String> modules,
    required String? projectRoot,
  }) async {
    try {
      final report = await _resolver.checkModules(
        modules: modules,
        runtimeOnlyLibraries: kConformanceBridgedUris,
        projectRoot: projectRoot,
        collectFacts: true,
      );
      if (report.errors.isNotEmpty) return null;
      return report.facts;
    } catch (_) {
      return null;
    }
  }

  /// The deepest directory containing every `file:` module, so the analyzer
  /// workspace includes all of them while keeping package helpers virtual.
  static String? _commonFileProjectRoot(
    Map<String, SCompilationUnit> modules,
  ) {
    List<String>? common;
    for (final uri in modules.keys) {
      final parsed = Uri.parse(uri);
      if (!parsed.isScheme('file')) continue;
      final segments = p
          .dirname(p.normalize(p.absolute(parsed.toFilePath())))
          .split(p.separator);
      if (common == null) {
        common = segments;
        continue;
      }
      var i = 0;
      while (i < common.length && i < segments.length && common[i] == segments[i]) {
        i++;
      }
      common = common.sublist(0, i);
    }
    if (common == null || common.isEmpty) return null;
    final root = common.join(p.separator);
    return root.isEmpty ? p.separator : root;
  }

  /// Resolves pure-Dart SDK helper package URIs that are NOT natively bridged
  /// (e.g. `package:expect/static_type_helper.dart`,
  /// `package:expect/legacy/async_minitest.dart`, `package:expect/minitest.dart`)
  /// using a per-isolate AST cache.
  void _attachSdkPackageModule(
    String packageUri,
    Map<String, SCompilationUnit> modules,
    Map<String, String> sources,
    Map<String, String> fingerprints,
  ) {
    if (modules.containsKey(packageUri) ||
        kConformanceBridgedUris.contains(packageUri)) {
      return;
    }

    final cached = _cachedPackageModules[packageUri];
    if (cached != null) {
      modules[packageUri] = cached.unit;
      sources[packageUri] = cached.source;
      fingerprints[packageUri] = cached.fp;
      _attachTransitivePackageDeps(
        packageUri,
        cached.unit,
        modules,
        sources,
        fingerprints,
      );
      return;
    }

    final String src;
    final String pathHint;
    if (packageUri == 'package:expect/static_type_helper.dart') {
      src = _kStaticTypeHelperShimSource;
      pathHint = packageUri;
    } else {
      final resolvedFile = _resolveSdkPackageFile(packageUri);
      if (resolvedFile == null || !resolvedFile.existsSync()) {
        // Leave unresolved so runtime reports exact missing module error.
        return;
      }
      src = resolvedFile.readAsStringSync();
      pathHint = resolvedFile.path;
    }

    final unit = parseSource(src, pathHint: pathHint);
    final fp = fnv1aHex(src);
    _cachedPackageModules[packageUri] = (unit: unit, source: src, fp: fp);

    modules[packageUri] = unit;
    sources[packageUri] = src;
    fingerprints[packageUri] = fp;
    _attachTransitivePackageDeps(
      packageUri,
      unit,
      modules,
      sources,
      fingerprints,
    );
  }

  void _attachTransitivePackageDeps(
    String ownerPackageUri,
    SCompilationUnit unit,
    Map<String, SCompilationUnit> modules,
    Map<String, String> sources,
    Map<String, String> fingerprints,
  ) {
    final ownerParsed = Uri.parse(ownerPackageUri);
    for (final refUri in _extractDirectiveUris(unit)) {
      if (refUri.startsWith('dart:')) continue;
      if (kConformanceBridgedUris.contains(refUri)) continue;
      final targetUri = refUri.startsWith('package:')
          ? refUri
          : ownerParsed.resolve(refUri).toString();
      if (kConformanceBridgedUris.contains(targetUri)) continue;
      _attachSdkPackageModule(targetUri, modules, sources, fingerprints);
    }
  }

  File? _resolveSdkPackageFile(String packageUri) {
    if (!packageUri.startsWith('package:')) return null;
    final rest = packageUri.substring('package:'.length);
    final slash = rest.indexOf('/');
    if (slash <= 0) return null;
    final pkg = rest.substring(0, slash);
    final rel = rest.substring(slash + 1);
    final candidate = File(p.join(sdkCacheDir, 'pkg', pkg, 'lib', rel));
    if (candidate.existsSync()) return candidate;
    return null;
  }

  static List<String> _extractDirectiveUris(SCompilationUnit unit) {
    final uris = <String>[];
    for (final directive in unit.directives) {
      SStringLiteral? lit;
      if (directive is SImportDirective) {
        lit = directive.uri;
      } else if (directive is SExportDirective) {
        lit = directive.uri;
      } else if (directive is SPartDirective) {
        lit = directive.uri;
      }
      if (lit is SSimpleStringLiteral && lit.value.isNotEmpty) {
        uris.add(lit.value);
      }
    }
    return uris;
  }
}

/// Fast 64-bit FNV-1a hex fingerprint for module change detection.
String fnv1aHex(String input) {
  var hash = 0xcbf29ce484222325;
  const prime = 0x100000001b3;
  for (var i = 0; i < input.length; i++) {
    hash ^= input.codeUnitAt(i);
    hash = (hash * prime) & 0x7fffffffffffffff;
  }
  return hash.toRadixString(16).padLeft(16, '0');
}

/// Lightweight `package:expect/static_type_helper.dart` shim compatible with
/// `tom_d4rt_ast` (avoids generic `extension StaticType<T> on T` which
/// `tom_d4rt_ast` cannot resolve as an `on` type, while preserving runtime
/// behavior of `expectStaticType`, `context`, `contextType`, `typeOf`, etc.).
const _kStaticTypeHelperShimSource = r'''
Type typeOf<T>() => T;

Object? context<T>(T x) => x;

T contextType<T>(Object? result) => result as T;

extension StaticType on Object? {
  dynamic expectStaticType<R>() => this;

  dynamic captureStaticType(dynamic callback) {
    callback();
    return this;
  }

  Type get staticType => runtimeType;
}

void captureStaticType<T>(T value, dynamic callback) {
  callback(value);
}

typedef Exactly<T> = T Function(T);
typedef SubtypeOf<T> = Never Function(T);
typedef SupertypeOf<T> = T Function(Object?);

void checkIntersectionType<T1, T2>(T1 v1, T2 v2, Object v3) {}
''';

