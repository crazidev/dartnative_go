import 'dart:collection';

import 'package:tom_d4rt_ast/runtime.dart';

import 'bridge/bridged_types.dart' as bridge;
import 'declaration_registry.dart';
import 'frozen_name_map.dart';
import 'stdlib/sdk_mixin_helpers.dart';

/// Compacts [table] into its read-only form when it is a [FrozenNameMap].
/// Member/declaration tables are populated once during declaration wiring and
/// never mutated afterwards (perf T6, plan_2 §6), so freezing them at the end
/// of the wiring loop swaps the `LinkedHashMap` for a sorted parallel layout.
void _freezeTable(Map<String, Object?> table) {
  if (table is FrozenNameMap) table.freeze();
}

/// Represents a class definition at runtime.
class InterpretedClass implements Callable, RuntimeType, AppliedSubtypeSupport {
  @override
  final String name;
  InterpretedClass? superclass;
  final Environment classDefinitionEnvironment;
  final List<SFieldDeclaration> fieldDeclarations;

  // Separate maps for different member types
  final Map<String, InterpretedFunction> methods;
  final Map<String, InterpretedFunction> getters;
  final Map<String, InterpretedFunction> setters;
  final Map<String, InterpretedFunction> staticMethods;
  final Map<String, InterpretedFunction> staticGetters;
  final Map<String, InterpretedFunction> staticSetters;

  /// Raw static storage: bridge-registered statics, legacy entries and
  /// non-cell fallbacks. Script-declared statics live in [staticCells] instead,
  /// so this map never holds a stale mirror of them.
  final Map<String, Object?> staticFields;

  /// Cell-backed static storage (Phase 3). The cells come from the declaration
  /// registry and therefore outlive this class object across hot reloads, while
  /// this map is rebuilt per generation.
  final Map<String, VariableCell> staticCells = {};

  /// Module URI this class was declared in. Part of its cross-generation
  /// identity (`(moduleUri, name)`), so two same-named classes from different
  /// libraries never compare as the same type.
  String? moduleUri;

  /// Stable cell for this declaration (Phase 4). Set by the declaration pass;
  /// instances created from this class read their class through it, so they
  /// follow the reloaded version.
  ClassCell? classCell;

  /// Stable identity of this declaration across hot-reload generations.
  String get declarationIdentity =>
      moduleUri == null ? name : '${moduleUri!}#$name';

  /// True when [other] is this same declaration, possibly from another
  /// generation (identity, or equal module + name).
  bool isSameClassAs(InterpretedClass other) =>
      identical(this, other) ||
      declarationIdentity == other.declarationIdentity;

  /// Cross-generation value equality for a class used as a `Type` value.
  ///
  /// The Dart VM keeps a class's `Type` object identical across a hot reload,
  /// so `Type`-keyed containers in guest code (`get_it`/DI registries, caches
  /// indexed by `Type`, `Expando`s, …) keep working. DartNative instead builds
  /// a fresh [InterpretedClass] every generation (see [ClassCell]); without
  /// this override a registration made before a reload (keyed by the old class
  /// object) is unreachable afterwards (looked up with the new object), even
  /// though the singleton holding the map survived.
  ///
  /// Uses the same [declarationIdentity] rule as [isSameClassAs], so two
  /// same-named classes from different libraries stay distinct.
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is InterpretedClass &&
          declarationIdentity == other.declarationIdentity);

  /// Only the immutable [name] feeds the hash so a class can be placed in a
  /// hash map at any point of its lifecycle — in particular before the
  /// declaration pass assigns [moduleUri] (which [declarationIdentity] reads).
  /// Equal classes (same declaration) therefore always share a hash bucket.
  @override
  int get hashCode => name.hashCode;
  final Map<String, InterpretedFunction> constructors;
  // Map for operator methods (e.g., '+', '==', '[]', etc.)
  final Map<String, InterpretedFunction> operators;
  final bool isAbstract;
  List<InterpretedClass> interfaces;
  final bool isMixin;
  List<RuntimeType> onClauseTypes;
  List<InterpretedClass> mixins;

  /// Direct generic type argument AST nodes for each interpreted superclass,
  /// mixin, or interface declared in `extends` / `with` / `implements`.
  Map<InterpretedClass, List<STypeAnnotation>>? directSuperTypeArgNodes;

  /// Resolves the type arguments supplied to [target] when viewing an instance
  /// of `this` instantiated with [selfTypeArgs].
  List<RuntimeType>? resolveSuperTypeArgs(
    InterpretedClass target,
    List<RuntimeType>? selfTypeArgs, {
    Set<InterpretedClass>? visited,
  }) {
    final seen = visited ?? HashSet<InterpretedClass>.identity();
    if (!seen.add(this)) return null;

    final direct = directSuperTypeArgNodes;
    Environment? typeEnv;
    Environment getTypeEnv() {
      if (typeEnv != null) return typeEnv!;
      final env = Environment(enclosing: classDefinitionEnvironment);
      final args = selfTypeArgs ?? const <RuntimeType>[];
      for (int i = 0; i < typeParameterNames.length; i++) {
        final paramName = typeParameterNames[i];
        if (paramName == '_') continue;
        final arg = i < args.length
            ? args[i]
            : const NamedRuntimeType('dynamic');
        env.define(paramName, arg);
      }
      return typeEnv = env;
    }

    final candidates = <InterpretedClass>[
      ?superclass,
      ...mixins,
      ...interfaces,
    ];
    for (final superKlass in candidates) {
      final argNodes = direct?[superKlass];
      List<RuntimeType>? resolved;
      if (argNodes != null && argNodes.isNotEmpty) {
        final env = getTypeEnv();
        resolved = <RuntimeType>[
          for (final node in argNodes)
            InterpretedFunction.resolveTypeAnnotationDynamic(
              node,
              env,
              preserveTypeArguments: true,
            ),
        ];
      } else if (superKlass.typeParameterNames.isNotEmpty &&
          superKlass.onClauseTypes.isEmpty) {
        // Raw generic supertype/mixin without `on`-clause inference
        // constraints (e.g. `class C<T> = S with M;` where `M<U>` has no `on`
        // clause): instantiate to bounds (default `dynamic`).
        resolved = <RuntimeType>[
          for (final p in superKlass.typeParameterNames)
            superKlass.typeParameterBounds[p] ??
                const NamedRuntimeType('dynamic'),
        ];
      }
      if (superKlass.isSameClassAs(target)) {
        return resolved;
      }
      final transitive = superKlass.resolveSuperTypeArgs(
        target,
        resolved,
        visited: seen,
      );
      if (transitive != null) {
        return transitive;
      }
    }
    return null;
  }

  /// ghissues32: the instance fields declared `double` / `double?` in this
  /// class, its superclasses and its mixins - the fields an `int` widens in.
  /// Computed on first use (instances are created after every class of the
  /// library is declared, so the hierarchy is complete by then) and kept.
  Set<String> get doubleFieldNames => _doubleFieldNames ??= {
    ...?superclass?.doubleFieldNames,
    for (final mixin in mixins) ...mixin.doubleFieldNames,
    for (final declaration in fieldDeclarations)
      if (!declaration.isStatic &&
          ResolvedBinding.declaresDouble(declaration.fields?.type))
        for (final variable in declaration.fields?.variables ?? const [])
          variable.name?.name ?? '',
  };
  Set<String>? _doubleFieldNames;

  Map<String, STypeAnnotation>? _fieldDeclaredTypes;

  /// Returns the declared type annotation for instance field [name] on this
  /// class (searching superclasses and mixins), cached lazily.
  STypeAnnotation? fieldDeclaredTypeOf(String name) {
    var cache = _fieldDeclaredTypes;
    if (cache == null) {
      cache = <String, STypeAnnotation>{};
      _collectFieldDeclaredTypes(cache);
      _fieldDeclaredTypes = cache;
    }
    return cache[name];
  }

  void _collectFieldDeclaredTypes(Map<String, STypeAnnotation> out) {
    superclass?._collectFieldDeclaredTypes(out);
    for (final mixin in mixins) {
      mixin._collectFieldDeclaredTypes(out);
    }
    for (final declaration in fieldDeclarations) {
      if (declaration.isStatic) continue;
      final type = declaration.fields?.type;
      if (type == null) continue;
      for (final variable in declaration.fields?.variables ?? const []) {
        final fieldName = variable.name?.name;
        if (fieldName != null) {
          out[fieldName] = type;
        }
      }
    }
  }

  // Dense hidden-class field-slot layout for O(1) array-backed field access.
  // Eligible fields are non-static, non-late instance fields on classes with
  // no generic type parameters, no bridged superclass, and no getter/setter
  // shadowing the field. Computed lazily once per class generation.
  Map<String, int>? _fastFieldSlots;
  List<String>? _fastFieldNames;
  List<bool>? _fastFieldIsDouble;

  void _initFastFieldLayout() {
    if (_fastFieldSlots != null) return;
    if (typeParameterNames.isNotEmpty) {
      _fastFieldSlots = const {};
      _fastFieldNames = const [];
      _fastFieldIsDouble = const [];
      return;
    }
    // Collect any bridged superclasses so we skip fields shadowed by a native setter.
    final bridgedSupers = <BridgedClass>[];
    InterpretedClass? walk = this;
    while (walk != null) {
      if (walk.bridgedMixins.isNotEmpty) {
        _fastFieldSlots = const {};
        _fastFieldNames = const [];
        _fastFieldIsDouble = const [];
        return;
      }
      if (walk.bridgedSuperclass != null) {
        bridgedSupers.add(walk.bridgedSuperclass!);
      }
      walk = walk.superclass;
    }

    final slots = <String, int>{};
    final names = <String>[];
    final isDouble = <bool>[];
    final isFinal = <bool>[];
    final doubles = doubleFieldNames;

    void collect(InterpretedClass c) {
      if (c.superclass != null) collect(c.superclass!);
      for (final m in c.mixins) {
        collect(m);
      }
      for (final decl in c.fieldDeclarations) {
        if (decl.isStatic) continue;
        if (decl.fields?.isLate == true) continue;
        final declFinal = decl.fields?.isFinal == true;
        for (final v in decl.fields?.variables ?? const []) {
          final fname = v.name?.name;
          if (fname == null || fname.isEmpty || slots.containsKey(fname)) {
            continue;
          }
          // Skip if any setter in the hierarchy or own getter overrides it.
          if (findInstanceSetter(fname) != null) continue;
          if (getters.containsKey(fname) && !declaresInstanceField(fname)) {
            continue;
          }
          var hasBridgedSetter = false;
          for (final bs in bridgedSupers) {
            if (bs.findInstanceSetterAdapter(fname) != null) {
              hasBridgedSetter = true;
              break;
            }
          }
          if (hasBridgedSetter) continue;
          slots[fname] = names.length;
          names.add(fname);
          isDouble.add(doubles.contains(fname));
          isFinal.add(declFinal);
        }
      }
    }

    collect(this);
    _fastFieldSlots = slots;
    _fastFieldNames = names;
    _fastFieldIsDouble = isDouble;
    _fastFieldIsFinal = isFinal;
  }

  List<bool>? _fastFieldIsFinal;

  /// True when fast-slotted field at [slot] is declared `final`.
  @pragma('vm:prefer-inline')
  bool isFastFieldFinal(int slot) {
    final flags = _fastFieldIsFinal;
    if (flags == null || slot < 0 || slot >= flags.length) return false;
    return flags[slot];
  }

  /// Dense field slot index for [name], or null if not fast-slotted.
  @pragma('vm:prefer-inline')
  int? fastFieldSlotOf(String name) {
    final map = _fastFieldSlots;
    if (map == null) {
      _initFastFieldLayout();
      return _fastFieldSlots![name];
    }
    return map[name];
  }

  List<String> get fastFieldNames {
    if (_fastFieldNames == null) _initFastFieldLayout();
    return _fastFieldNames!;
  }

  List<bool> get fastFieldIsDouble {
    if (_fastFieldIsDouble == null) _initFastFieldLayout();
    return _fastFieldIsDouble!;
  }

  Set<String>? _staticConstFieldNames;

  /// Records that [name] is a `static const` field on this class (immutable
  /// for the lifetime of this class generation).
  void markStaticConstField(String name) {
    (_staticConstFieldNames ??= <String>{}).add(name);
  }

  /// True when [name] is declared `static const` on this class.
  @pragma('vm:prefer-inline')
  bool isStaticConstField(String name) =>
      _staticConstFieldNames?.contains(name) ?? false;

  // Fast-init metadata for simple classes with no superclass, no mixins, no
  // type parameters, and no field initializers or late fields (e.g. data/model
  // classes constructed inside hot loops). Avoids hierarchy list + temporary
  // Environment + Map allocation on every `createAndInitializeInstance`.
  bool? _isSimpleNoInitClass;
  List<String>? _simpleFieldNames;

  bool get isSimpleNoInitClass => _checkSimpleNoInitClass();

  bool _checkSimpleNoInitClass() {
    final cached = _isSimpleNoInitClass;
    if (cached != null) return cached;
    if (superclass != null ||
        mixins.isNotEmpty ||
        typeParameterNames.isNotEmpty) {
      _isSimpleNoInitClass = false;
      return false;
    }
    final names = <String>[];
    for (final decl in fieldDeclarations) {
      if (decl.isStatic) continue;
      if (decl.fields?.isLate == true) {
        _isSimpleNoInitClass = false;
        return false;
      }
      for (final variable in decl.fields?.variables ?? const []) {
        if (variable.initializer != null) {
          _isSimpleNoInitClass = false;
          return false;
        }
        final fname = variable.name?.name;
        if (fname != null && fname.isNotEmpty) {
          names.add(fname);
        }
      }
    }
    _simpleFieldNames = names;
    _isSimpleNoInitClass = true;
    return true;
  }

  // Support for bridged mixins
  List<BridgedClass> bridgedMixins;

  // Support for bridged interfaces (e.g., implements Comparable, Exception)
  List<BridgedClass> bridgedInterfaces;

  // Add fields for type parameter information (like InterpretedFunction)
  final List<String> typeParameterNames; // e.g., ['T', 'U', 'V']
  final Map<String, RuntimeType?>
  typeParameterBounds; // e.g., {'T': num, 'U': Object}

  // Fields for class modifiers
  final bool isFinal;
  final bool isInterface;
  final bool isBase;
  final bool isSealed;

  // Add field for bridged superclass
  BridgedClass? bridgedSuperclass;

  /// Names of the type arguments supplied to [bridgedSuperclass] in the
  /// script's `extends` clause (e.g. `['RRect']` for
  /// `class W extends CustomClipper<RRect>`).
  ///
  /// Stored because reified bridged-super generics matter at proxy-binding
  /// time — a `CustomClipper<Path>` proxy returned from a script that
  /// declared `extends CustomClipper<RRect>` will satisfy the static check
  /// at the bridge boundary but fail Flutter's downstream cast (e.g.
  /// `_RenderCustomClip<RRect>._clip = clipper.getClip(size)`). The proxy
  /// factory uses these names to pick the right typed proxy variant.
  ///
  /// `null` when no extends clause exists or the bridged super has no type
  /// arguments. Empty list when the type arguments couldn't be resolved.
  List<String>? bridgedSuperTypeArgNames;

  // T2 (perf, plan_2 §6): memoized POSITIVE results of the instance-member
  // hierarchy walk (`findInstanceMethod`/`Getter`/`Setter`/`findOperator`).
  // Only successful resolutions are cached: a hit can only happen once the
  // member exists in the class hierarchy, and members are never removed after
  // declaration completes, so cached hits never go stale and need no
  // invalidation. Misses are deliberately NOT cached, so a lookup during the
  // class-wiring window (before superclass/mixins are linked) cannot poison
  // the cache with a stale null. Collapses the repeated mixin+superclass walk
  // that dominated `visitMethodInvocation` self-time.
  final Map<String, InterpretedFunction> _methodResolutionCache = {};
  final Map<String, InterpretedFunction> _getterResolutionCache = {};
  final Map<String, InterpretedFunction> _setterResolutionCache = {};
  final Map<String, InterpretedFunction> _operatorResolutionCache = {};

  // Helper methods to extract type parameter information from AST (similar to InterpretedFunction)
  static List<String> extractTypeParameterNames(
    STypeParameterList? typeParameters,
  ) {
    if (typeParameters == null) return [];
    return typeParameters.typeParameters
        .map((param) => param.name?.name ?? '')
        .toList();
  }

  /// SCE130: [lenient] records an unresolvable bound as `null` rather than
  /// rethrowing. Pass 1 passes it, and [resolveDeferredTypeParameterBounds]
  /// repairs the miss in pass 2 once imports and type aliases exist.
  static Map<String, RuntimeType?> extractTypeParameterBounds(
    STypeParameterList? typeParameters,
    Environment? resolveEnvironment, {
    bool lenient = false,
  }) {
    final bounds = <String, RuntimeType?>{};
    if (typeParameters == null) return bounds;

    for (final typeParam in typeParameters.typeParameters) {
      final paramName = typeParam.name?.name ?? '';
      RuntimeType? bound;

      if (typeParam.bound != null && resolveEnvironment != null) {
        try {
          if (Logger.isDebug) {
            Logger.debug(
              "[InterpretedClass._extractTypeParameterBounds] Resolving bound for type parameter '$paramName'",
            );
          }

          bound = resolveTypeAnnotationDynamic(
            typeParam.bound!,
            resolveEnvironment,
          );

          if (Logger.isDebug) {
            Logger.debug(
              "[InterpretedClass._extractTypeParameterBounds] Successfully resolved bound for '$paramName' to: ${bound.name}",
            );
          }
        } catch (e) {
          if (Logger.isDebug) {
            Logger.debug(
              "[InterpretedClass._extractTypeParameterBounds] Failed to resolve bound for '$paramName': $e",
            );
          }
          // SCE130: see the doc above — pass 1 defers, pass 2 repairs.
          if (!lenient) rethrow;
          bound = null;
        }
      }

      bounds[paramName] = bound;
    }

    return bounds;
  }

  /// SCE130: resolve any bound pass 1 had to leave unresolved.
  ///
  /// A class's type-parameter bounds are resolved once, when pass 1 creates
  /// the placeholder, and nothing ever re-extracts them — so
  /// `typedef N = num; class Box<T extends N>` had to resolve `N` before any
  /// alias existed, and threw. A function does not need this because pass 2
  /// REBUILDS it from its declaration; a class is populated in place, so the
  /// repair has to be explicit and this is it.
  ///
  /// Called from pass 2's `visitClassDeclaration`, after imports and the type
  /// alias fixpoint. A bound that still does not resolve throws HERE, which is
  /// what keeps a genuinely undefined bound reportable.
  /// Per-index resolved type parameter bounds (distinguishes multiple
  /// wildcard `_` type parameters such as `class B<_, _ extends AA>`).
  List<RuntimeType?>? typeParameterBoundsByIndex;

  void resolveDeferredTypeParameterBounds(
    STypeParameterList? typeParameters,
    Environment enclosing,
  ) {
    if (typeParameters == null) return;
    Environment? scope;
    final byIndex = List<RuntimeType?>.filled(
      typeParameters.typeParameters.length,
      null,
    );
    for (var i = 0; i < typeParameters.typeParameters.length; i++) {
      final typeParam = typeParameters.typeParameters[i];
      final boundNode = typeParam.bound;
      if (boundNode == null) continue;
      final paramName = typeParam.name?.name ?? '';
      if (paramName != '_' && typeParameterBounds[paramName] != null) {
        byIndex[i] = typeParameterBounds[paramName];
        continue;
      }
      // The class's own parameters must be visible to a bound that names one
      // (`class P<A, B extends A>`), exactly as in pass 1. Wildcard `_` is
      // non-binding in Dart 3.7 and must not shadow an enclosing `typedef _`.
      if (scope == null) {
        scope = Environment(enclosing: enclosing);
        for (final p in typeParameters.typeParameters) {
          final n = p.name?.name ?? '';
          if (n.isEmpty || n == '_') continue;
          scope.define(n, TypeParameter(n));
        }
      }
      if (boundNode is! SNamedType) continue;
      final resolved = resolveTypeAnnotationDynamic(boundNode, scope);
      byIndex[i] = resolved;
      typeParameterBounds[paramName] = resolved;
    }
    typeParameterBoundsByIndex = byIndex;
  }

  // Helper method for dynamic type resolution
  static RuntimeType resolveTypeAnnotationDynamic(
    SAstNode typeNode,
    Environment env,
  ) {
    if (typeNode is SNamedType) {
      final typeName = typeNode.name?.name ?? '';

      if (Logger.isDebug) {
        Logger.debug(
          "[InterpretedClass._resolveTypeAnnotationDynamic] Resolving SNamedType: $typeName",
        );
      }
      if (typeName == 'void') return canonicalVoidType;
      if (typeName == 'dynamic') return const NamedRuntimeType('dynamic');
      if (typeName == 'FutureOr') {
        final typeArgs = typeNode.typeArguments?.arguments;
        final inner = (typeArgs != null && typeArgs.isNotEmpty)
            ? resolveTypeAnnotationDynamic(typeArgs.first, env)
            : const NamedRuntimeType('dynamic');
        return _wrapResolvedNullable(
          typeNode,
          normalizeRuntimeType(FutureOrRuntimeType(inner)),
        );
      }
      final prefix = typeNode.importPrefix?.name;
      final resolved = env.get(prefix == null ? typeName : '$prefix.$typeName');
      if (resolved is RuntimeType) {
        RuntimeType result = resolved;
        final argNodes = typeNode.typeArguments?.arguments;
        if (resolved is FunctionTypedefType) {
          final resolvedArgs = <RuntimeType>[
            if (argNodes != null)
              for (final argNode in argNodes)
                resolveTypeAnnotationDynamic(argNode, env),
          ];
          result = resolved.resolveWithArgs(
            resolvedArgs,
            resolver: (node, e) => node == null
                ? const NamedRuntimeType('dynamic')
                : resolveTypeAnnotationDynamic(node, e),
          );
        } else if (argNodes != null && argNodes.isNotEmpty) {
          if (resolved is BridgedClass || resolved is InterpretedClass) {
            final resolvedArgs = <RuntimeType>[];
            for (final argNode in argNodes) {
              try {
                resolvedArgs.add(resolveTypeAnnotationDynamic(argNode, env));
              } catch (_) {
                resolvedArgs.add(const NamedRuntimeType('dynamic'));
              }
            }
            result = AppliedRuntimeType(resolved, resolvedArgs);
          }
        } else if (resolved is InterpretedClass &&
            resolved.typeParameterNames.isNotEmpty) {
          result = AppliedRuntimeType(
            resolved,
            resolved.instantiateToBoundsTypeArguments(),
          );
        } else if (resolved is BridgedClass &&
            resolved.typeParameterCount > 0) {
          result = AppliedRuntimeType(
            resolved,
            List<RuntimeType>.filled(
              resolved.typeParameterCount,
              const NamedRuntimeType('dynamic'),
            ),
          );
        }
        if (Logger.isDebug) {
          Logger.debug(
            "[InterpretedClass._resolveTypeAnnotationDynamic] Resolved from environment to RuntimeType: ${result.name}",
          );
        }
        return _wrapResolvedNullable(typeNode, normalizeRuntimeType(result));
      } else {
        throw RuntimeD4rtException(
          "Symbol '$typeName' resolved to non-type value: $resolved",
        );
      }
    } else {
      throw RuntimeD4rtException(
        "Unsupported type annotation for constraint: ${typeNode.runtimeType}",
      );
    }
  }

  static RuntimeType _wrapResolvedNullable(
    STypeAnnotation typeNode,
    RuntimeType resolved,
  ) {
    if (!typeNode.isNullable) return resolved;
    if (resolved is NullableRuntimeType) return resolved;
    final n = resolved.name;
    if (n == 'dynamic' || n == 'void' || n == 'Null' || n.endsWith('?')) {
      return resolved;
    }
    return normalizeRuntimeType(NullableRuntimeType(resolved));
  }

  /// The visitor that declared this class, kept so a script's own `toString()`
  /// override can still be dispatched after the interpreter has unwound.
  ///
  /// SCD72. `InterpretedInstance.toString()` is a plain `Object` override with
  /// nowhere to receive a visitor, and dispatching to interpreted code needs
  /// one — which is why the diagnostic form was all a host ever saw. Measured:
  /// inside a `D4rt.onUncaughtError` hook, `D4.activeVisitor` is NULL, because
  /// the interpreter has already unwound by the time the embedder is called. So
  /// the ambient visitor cannot carry this and something has to be stored.
  ///
  /// ONE REFERENCE PER CLASS, NOT PER INSTANCE, which is the whole reason this
  /// field is here rather than on `InterpretedInstance`: classes are few and
  /// instances are many, the class is what owns the method being dispatched,
  /// and a per-instance reference would add an allocation to every script
  /// object for a string almost none of them are ever asked for.
  ///
  /// Assigned once, from `InterpreterVisitor.visitClassDeclaration` /
  /// `visitMixinDeclaration`. Measured usable after `execute` returns: a
  /// visitor captured during execution still dispatches an instance method
  /// afterwards, because it holds the global environment the D4rt instance
  /// keeps alive.
  InterpreterVisitor? declaringVisitor;

  // Corrected constructor signature and initialization
  InterpretedClass(
    this.name,
    this.superclass,
    this.classDefinitionEnvironment,
    this.fieldDeclarations,
    // Ensure all maps are passed and assigned
    this.methods,
    this.getters,
    this.setters,
    this.staticMethods,
    this.staticGetters,
    this.staticSetters,
    this.staticFields,
    this.constructors,
    this.operators, {
    this.isAbstract = false,
    List<InterpretedClass>? interfaces,
    this.isMixin = false,
    List<RuntimeType>? onClauseTypes,
    List<InterpretedClass>? mixins,
    List<BridgedClass>? bridgedMixins,
    List<BridgedClass>? bridgedInterfaces,
    // Initialize class modifiers (default to false)
    this.isFinal = false,
    this.isInterface = false,
    this.isBase = false,
    this.isSealed = false,
    // Initialize bridged superclass
    this.bridgedSuperclass, // Can be null
    // Add type parameter information
    this.typeParameterNames = const [],
    this.typeParameterBounds = const {},
  }) : interfaces = interfaces ?? [],
       onClauseTypes = onClauseTypes ?? [],
       mixins = mixins ?? [],
       bridgedMixins = bridgedMixins ?? [],
       bridgedInterfaces = bridgedInterfaces ?? [];

  @override
  String toString() {
    return name;
  }

  /// Freezes the per-class function tables once declaration wiring is done
  /// (perf T6). Call this at the end of the Pass-2 member loop, after every
  /// method/getter/setter/operator/static/constructor has been registered.
  /// `staticFields` is intentionally excluded — static-field initialization is
  /// deferred (Bug-43 forward references) and mutates that map after this call.
  void freezeMemberTables() {
    _freezeTable(methods);
    _freezeTable(getters);
    _freezeTable(setters);
    _freezeTable(operators);
    _freezeTable(staticMethods);
    _freezeTable(staticGetters);
    _freezeTable(staticSetters);
    _freezeTable(constructors);
  }

  /// ghissues46: whether this class has a `noSuchMethod` other than
  /// Object's - declared here, by a mixin or a superclass, or by a bridged
  /// superclass or bridged mixin. Dart then gives the class a forwarder for
  /// every member its interfaces and abstract superclasses leave
  /// unimplemented, so it is a complete implementation of them.
  bool get hasNonTrivialNoSuchMethod =>
      findInstanceMethod('noSuchMethod') != null ||
      bridgedNoSuchMethodSource() != null;

  /// ghissues46: the bridged class (a superclass or a mixin on the chain)
  /// whose `noSuchMethod` an instance of this class answers a missing member
  /// with when no interpreted class on the chain declares one.
  BridgedClass? bridgedNoSuchMethodSource() {
    for (InterpretedClass? c = this; c != null; c = c.superclass) {
      for (final mixin in c.bridgedMixins.reversed) {
        if (mixin.methods.containsKey('noSuchMethod')) return mixin;
      }
      final bridgedSuper = c.bridgedSuperclass;
      if (bridgedSuper != null &&
          bridgedSuper.methods.containsKey('noSuchMethod')) {
        return bridgedSuper;
      }
    }
    return null;
  }

  // Finders for different member types
  InterpretedFunction? findInstanceMethod(String name) {
    final cached = _methodResolutionCache[name];
    if (cached != null) return cached;

    InterpretedFunction? abstractFallback;

    // Single-probe local hit (map value type is non-nullable, so a null read
    // means absent).
    final local = methods[name];
    if (local != null) {
      if (!local.isAbstract) return _methodResolutionCache[name] = local;
      abstractFallback ??= local;
    }

    // Check applied mixins in reverse order
    for (int i = mixins.length - 1; i >= 0; i--) {
      // Recursive call on mixin. Mixins don't change the 'this' binding
      // context; the method returned here will be bound later if needed.
      final mixinMethod = mixins[i].findInstanceMethod(name);
      if (mixinMethod != null) {
        if (!mixinMethod.isAbstract) {
          return _methodResolutionCache[name] = mixinMethod;
        }
        abstractFallback ??= mixinMethod;
      }
    }

    if (superclass != null) {
      final superMethod = superclass!.findInstanceMethod(name);
      if (superMethod != null) {
        if (!superMethod.isAbstract) {
          return _methodResolutionCache[name] = superMethod;
        }
        abstractFallback ??= superMethod;
      }
    }

    if (abstractFallback != null) {
      return _methodResolutionCache[name] = abstractFallback;
    }

    if (superclass != null) {
      return null;
    }

    // If not found in Dart hierarchy, check bridged superclass
    if (bridgedSuperclass != null) {
      final methodAdapter = bridgedSuperclass!.findInstanceMethodAdapter(name);
      if (methodAdapter != null) {
        // We need to return something callable. Create a synthetic InterpretedFunction
        // that wraps the call to the bridge adapter.
        // This is complex because the adapter expects the native target directly.
        // For now, return null, SPropertyAccess visitor will handle it.
        return null; // Placeholder - Requires more complex handling
      }
    }

    return null;
  }

  /// Whether this very class declares an instance field named [name] (as
  /// opposed to inheriting it from a mixin or superclass). Used to decide
  /// member precedence: `_fields` is flattened storage, so without knowing
  /// which declaration owns a slot we cannot tell whether the subclass's own
  /// getter overrides an inherited field.
  bool declaresInstanceField(String name) {
    for (final fieldDecl in fieldDeclarations) {
      if (fieldDecl.isStatic) continue;
      for (final variable in fieldDecl.fields?.variables ?? []) {
        if ((variable.name?.name ?? '') == name) return true;
      }
    }
    return false;
  }

  /// Whether this class itself (not a superclass or mixin) declares an instance
  /// member (field, getter, or method) named [name]. Per Dart lexical scoping,
  /// only a class's own declared members shadow library/imported declarations;
  /// inherited superclass members do not.
  bool declaresOwnInstanceMember(String name) {
    if (getters.containsKey(name) || methods.containsKey(name)) return true;
    for (final fieldDecl in fieldDeclarations) {
      if (fieldDecl.isStatic) continue;
      for (final variable in fieldDecl.fields!.variables) {
        if (variable.name?.name == name) return true;
      }
    }
    return false;
  }

  InterpretedFunction? findInstanceGetter(String name) {
    final cached = _getterResolutionCache[name];
    if (cached != null) return cached;

    final local = getters[name];
    if (local != null) return _getterResolutionCache[name] = local;

    // Check applied mixins in reverse order
    for (int i = mixins.length - 1; i >= 0; i--) {
      final mixinGetter = mixins[i].findInstanceGetter(name);
      if (mixinGetter != null) {
        return _getterResolutionCache[name] = mixinGetter;
      }
    }

    if (superclass != null) {
      final superGetter = superclass!.findInstanceGetter(name);
      if (superGetter != null) {
        return _getterResolutionCache[name] = superGetter;
      }
      return null;
    }

    // If not found in Dart hierarchy, check bridged superclass
    if (bridgedSuperclass != null) {
      final getterAdapter = bridgedSuperclass!.findInstanceGetterAdapter(name);
      if (getterAdapter != null) {
        return null;
      }
    }

    return null;
  }

  InterpretedFunction? findInstanceSetter(String name) {
    final cached = _setterResolutionCache[name];
    if (cached != null) return cached;

    final local = setters[name];
    if (local != null && !local.isAbstract) {
      return _setterResolutionCache[name] = local;
    }

    // Check applied mixins in reverse order
    for (int i = mixins.length - 1; i >= 0; i--) {
      final mixinSetter = mixins[i].findInstanceSetter(name);
      if (mixinSetter != null && !mixinSetter.isAbstract) {
        return _setterResolutionCache[name] = mixinSetter;
      }
    }

    if (superclass != null) {
      final superSetter = superclass!.findInstanceSetter(name);
      if (superSetter != null && !superSetter.isAbstract) {
        return _setterResolutionCache[name] = superSetter;
      }
      return null;
    }

    // If not found in Dart hierarchy, check bridged superclass
    if (bridgedSuperclass != null) {
      final setterAdapter = bridgedSuperclass!.findInstanceSetterAdapter(name);
      if (setterAdapter != null) {
        return null;
      }
    }

    return null;
  }

  /// Bare static references inside a method resolve against the *declaring*
  /// class's scope, which in Dart includes statics inherited from mixins and
  /// superclasses. `DioForNative with DioMixin` inherits `DioMixin.fetch`,
  /// whose body calls `assureDioException` bare; that static is declared on
  /// `DioMixin`, so the lookup has to follow the same chain. Returns the
  /// nearest declaration, mixins first (reverse application order), then the
  /// superclass.
  InterpretedFunction? findStaticMethod(String name) {
    final local = staticMethods[name];
    if (local != null) return local;
    for (int i = mixins.length - 1; i >= 0; i--) {
      final mixinStatic = mixins[i].findStaticMethod(name);
      if (mixinStatic != null) return mixinStatic;
    }
    return superclass?.findStaticMethod(name);
  }

  InterpretedFunction? findStaticGetter(String name) {
    final local = staticGetters[name];
    if (local != null) return local;
    for (int i = mixins.length - 1; i >= 0; i--) {
      final mixinGetter = mixins[i].findStaticGetter(name);
      if (mixinGetter != null) return mixinGetter;
    }
    return superclass?.findStaticGetter(name);
  }

  InterpretedFunction? findStaticSetter(String name) => staticSetters[name];

  // Find operator methods (supports inheritance)
  InterpretedFunction? findOperator(String operatorSymbol) {
    final cached = _operatorResolutionCache[operatorSymbol];
    if (cached != null) return cached;

    final local = operators[operatorSymbol];
    if (local != null) return _operatorResolutionCache[operatorSymbol] = local;

    // Check applied mixins in reverse order
    for (int i = mixins.length - 1; i >= 0; i--) {
      final mixinOperator = mixins[i].findOperator(operatorSymbol);
      if (mixinOperator != null) {
        return _operatorResolutionCache[operatorSymbol] = mixinOperator;
      }
    }

    if (superclass != null) {
      final superOperator = superclass!.findOperator(operatorSymbol);
      if (superOperator != null) {
        return _operatorResolutionCache[operatorSymbol] = superOperator;
      }
      return null;
    }

    return null;
  }

  InterpretedFunction? findConstructor(String name) {
    // Constructors are defined directly on the class, not inherited
    // from standard superclasses. Check bridged superclass ONLY if no constructor
    // is found locally.
    if (constructors.containsKey(name)) {
      return constructors[name];
    }

    return null;
  }

  // Get/Set static field values
  //
  // Phase 3: a cell-backed static (a script-declared `static` field wired by
  // InterpreterVisitor with a DeclarationRegistry) owns its storage, so the
  // value survives a hot reload whenever its initializer is unchanged. The raw
  // `staticFields` map keeps bridge/legacy entries and stays the fallback.
  Object? getStaticField(String name) {
    final cell = staticCells[name];
    if (cell != null) return cell.read();
    if (staticFields.containsKey(name)) {
      final fieldValue = staticFields[name];
      if (fieldValue is LateVariable) {
        // Return the value of the late variable (will initialize if needed)
        return fieldValue.value;
      }
      return fieldValue;
    }
    throw RuntimeD4rtException.resolutionFailure(
      "Undefined static field '$name' on class '${this.name}'.",
    );
  }

  void setStaticField(String name, Object? value) {
    final cell = staticCells[name];
    if (cell != null) {
      cell.write(value);
      return;
    }
    if (staticFields.containsKey(name)) {
      final fieldValue = staticFields[name];
      if (fieldValue is LateVariable) {
        // Assign to the late variable
        fieldValue.assign(value);
        return;
      }
    }
    // Check if field exists? Dart allows adding fields implicitly usually,
    // but for static maybe we should be stricter? For now, allow setting.
    staticFields[name] = value;
  }

  /// Check if a type argument satisfies a bound constraint
  bool _checkTypeSatisfiesBound(RuntimeType typeArg, RuntimeType bound) {
    // If the type argument is the same as the bound, it satisfies the constraint
    if (typeArg == bound || typeArg.name == bound.name) {
      return true;
    }

    if (typeArg.name == 'Never') {
      return true;
    }

    if (typeArg is NullableRuntimeType) {
      if (bound is NullableRuntimeType) {
        return _checkTypeSatisfiesBound(typeArg.inner, bound.inner);
      }
      return bound.name == 'dynamic' || bound.name == 'void';
    }
    if (bound is NullableRuntimeType) {
      if (typeArg.name == 'Null') return true;
      return _checkTypeSatisfiesBound(typeArg, bound.inner);
    }

    final boundBaseName =
        bound is AppliedRuntimeType ? bound.baseType.name : bound.name;
    // Special handling for common native types
    if (boundBaseName == 'num') {
      // Check if typeArg is a numeric type
      if (typeArg is BridgedClass) {
        return typeArg.nativeType == int ||
            typeArg.nativeType == double ||
            typeArg.nativeType == num;
      }
      // For other types, check the name
      return typeArg.name == 'int' ||
          typeArg.name == 'double' ||
          typeArg.name == 'num';
    }

    if (boundBaseName == 'Object') {
      // Everything extends Object (except possibly void/dynamic)
      return typeArg.name != 'void';
    }

    if (boundBaseName == 'String') {
      // Check if the type is String
      if (typeArg is BridgedClass) {
        return typeArg.nativeType == String;
      }
      return typeArg.name == 'String';
    }

    if (boundBaseName == 'Comparable') {
      if (typeArg.name == 'Comparable' ||
          (typeArg is AppliedRuntimeType &&
              typeArg.baseType.name == 'Comparable')) {
        return true;
      }
      // Check if the type implements Comparable
      // Bug-97 FIX: num also implements Comparable<num>
      if (typeArg is BridgedClass) {
        try {
          // Basic check for common comparable types
          return typeArg.nativeType == String ||
              typeArg.nativeType == int ||
              typeArg.nativeType == double ||
              typeArg.nativeType == num ||
              typeArg.nativeType == DateTime;
        } catch (e) {
          return false;
        }
      }
      // G-DOV-9 FIX: Also check InterpretedClass interfaces for Comparable
      if (typeArg is InterpretedClass) {
        // Check directly implemented interfaces (InterpretedClass)
        for (final iface in typeArg.interfaces) {
          if (iface.name == 'Comparable') return true;
        }
        // Check bridged interfaces (e.g., Comparable from Dart core)
        for (final iface in typeArg.bridgedInterfaces) {
          if (iface.name == 'Comparable') return true;
        }
        // Also check the superclass chain for Comparable interface
        InterpretedClass? current = typeArg.superclass;
        while (current != null) {
          for (final iface in current.interfaces) {
            if (iface.name == 'Comparable') return true;
          }
          for (final iface in current.bridgedInterfaces) {
            if (iface.name == 'Comparable') return true;
          }
          current = current.superclass;
        }
      }
      return typeArg.name == 'String' ||
          typeArg.name == 'int' ||
          typeArg.name == 'double' ||
          typeArg.name == 'num';
    }

    // Check if the type argument is a subtype of the bound
    try {
      return isDartSubtype(typeArg, bound);
    } catch (e) {
      if (Logger.isDebug) {
        Logger.debug(
          "[InterpretedClass._checkTypeSatisfiesBound] Error checking subtype relationship: $e",
        );
      }
      // If we can't determine the relationship, default to false for strict validation
      return false;
    }
  }

  /// Dart's instantiate-to-bounds for a raw use of this generic class: an
  /// omitted type argument takes its declared bound (`dynamic` when
  /// unbounded), resolving sibling parameter references through their own
  /// bounds. A cycle (an F-bound such as `T extends B<T>`) bottoms out at
  /// `dynamic`, so raw `Foo` for `class Foo<T extends B<T>>` is
  /// `Foo<B<dynamic>>`, matching the VM.
  List<RuntimeType> instantiateToBoundsTypeArguments() {
    if (typeParameterNames.isEmpty) return const <RuntimeType>[];
    final cache = <String, RuntimeType>{};
    final visiting = <String>{};

    late final RuntimeType Function(String) resolveParam;
    late final RuntimeType Function(RuntimeType) resolveType;
    resolveParam = (String name) {
      final cached = cache[name];
      if (cached != null) return cached;
      if (!visiting.add(name)) return const NamedRuntimeType('dynamic');
      final bound = typeParameterBounds[name];
      final RuntimeType result = bound == null
          ? const NamedRuntimeType('dynamic')
          : resolveType(bound);
      visiting.remove(name);
      cache[name] = result;
      return result;
    };
    resolveType = (RuntimeType t) {
      if (t is TypeParameter) {
        if (typeParameterNames.contains(t.name)) {
          return resolveParam(t.name);
        }
        final bound = t.bound;
        return bound == null
            ? const NamedRuntimeType('dynamic')
            : resolveType(bound);
      }
      if (t is NullableRuntimeType) {
        return NullableRuntimeType(resolveType(t.inner));
      }
      if (t is FutureOrRuntimeType) {
        return FutureOrRuntimeType(resolveType(t.inner));
      }
      if (t is AppliedRuntimeType) {
        return AppliedRuntimeType(t.baseType, [
          for (final a in t.typeArguments) resolveType(a),
        ]);
      }
      if (t is FunctionRuntimeType) {
        final subst = <String, RuntimeType>{
          for (final n in typeParameterNames) n: resolveParam(n),
        };
        return substituteRuntimeType(t, subst);
      }
      if (t is RecordRuntimeType) {
        return RecordRuntimeType(
          positionalFieldTypes: [
            for (final f in t.positionalFieldTypes) resolveType(f),
          ],
          namedFieldTypes: {
            for (final e in t.namedFieldTypes.entries)
              e.key: resolveType(e.value),
          },
        );
      }
      return t;
    };
    return <RuntimeType>[
      for (var i = 0; i < typeParameterNames.length; i++)
        if (typeParameterNames[i] == '_' &&
            typeParameterBoundsByIndex != null &&
            i < typeParameterBoundsByIndex!.length)
          normalizeRuntimeType(
            typeParameterBoundsByIndex![i] == null
                ? const NamedRuntimeType('dynamic')
                : resolveType(typeParameterBoundsByIndex![i]!),
          )
        else
          normalizeRuntimeType(resolveParam(typeParameterNames[i])),
    ];
  }

  List<RuntimeType> _getValidatedTypeArguments(
    List<RuntimeType>? providedTypeArguments,
  ) {
    List<RuntimeType> effective;
    if (providedTypeArguments == null || providedTypeArguments.isEmpty) {
      // Dart instantiate-to-bound: raw `C()` for `class C<T extends A>` is
      // `C<A>` (and `C<dynamic>` when unbounded), matching the VM for type
      // tests and runtimeType.
      return instantiateToBoundsTypeArguments();
    } else if (providedTypeArguments.length != typeParameterNames.length) {
      throw RuntimeD4rtException(
        "Class '$name' requires ${typeParameterNames.length} type argument(s), but ${providedTypeArguments.length} were provided.",
      );
    } else {
      effective = providedTypeArguments;
    }

    // Validate bounds. A bound may refer to the class's own type parameters
    // (`class B<T1, T2 extends A<T1>>`), so substitute the effective type
    // arguments before comparing.
    final effectiveSubst = <String, RuntimeType>{
      for (var i = 0; i < typeParameterNames.length; i++)
        typeParameterNames[i]: effective[i],
    };
    for (int i = 0; i < effective.length; i++) {
      final typeArg = effective[i];
      final paramName = typeParameterNames[i];
      final rawBound = typeParameterBounds[paramName];
      var bound = rawBound == null
          ? null
          : substituteRuntimeType(rawBound, effectiveSubst);
      if (bound is TypeParameter) {
        final siblingIdx = typeParameterNames.indexOf(bound.name);
        if (siblingIdx >= 0 && siblingIdx < effective.length) {
          bound = effective[siblingIdx];
        } else {
          continue;
        }
      }
      if (bound != null) {
        bool satisfiesBound = _checkTypeSatisfiesBound(typeArg, bound);
        if (!satisfiesBound) {
          throw RuntimeD4rtException(
            "Type argument '${typeArg.name}' for type parameter '$paramName' does not satisfy bound '${bound.name}' in class '$name'",
          );
        }
      }
    }
    return effective;
  }

  // Helper to create instance and run field initializers
  InterpretedInstance createAndInitializeInstance(
    InterpreterVisitor visitor,
    List<RuntimeType>? typeArguments,
  ) {
    // Hot reload: an older generation's class placeholder can be the
    // object a suspended frame resolves `B()` through, while its
    // ClassCell already publishes the new generation's class. Field
    // initializers (including mixins applied by the new `with` clause)
    // must come from the published class, not the stale placeholder —
    // matching the VM, where a post-reload allocation is an instance of
    // the reloaded class. Pre-reload instances keep their stored values.
    final cell = classCell;
    if (cell != null && cell.hasCurrent && !identical(cell.current, this)) {
      return cell.current.createAndInitializeInstance(visitor, typeArguments);
    }
    // Prevent direct instantiation of abstract classes
    if (isAbstract) {
      throw RuntimeD4rtException("Cannot instantiate abstract class '$name'.");
    }

    // Fast path for simple classes without superclass, mixins, type params,
    // or field initializers (skips hierarchy list + temp Environment alloc).
    if ((typeArguments == null || typeArguments.isEmpty) &&
        _checkSimpleNoInitClass()) {
      final instance = InterpretedInstance(this);
      final names = _simpleFieldNames!;
      for (var i = 0; i < names.length; i++) {
        instance._fields[names[i]] = null;
      }
      return instance;
    }

    // Get validated effective type arguments
    final effectiveTypeArgs = _getValidatedTypeArguments(typeArguments);

    // 1. Create the instance with a link to the class
    final instance = InterpretedInstance(
      this,
      typeArguments: effectiveTypeArgs,
    ); // Pass only the class

    // Use the environment where the class was defined as the outer scope
    // for evaluating initializers. We need to traverse the hierarchy.
    final originalVisitorEnv = visitor.environment;

    // Traverse the class hierarchy from top (Object/superclass) down to this class
    List<InterpretedClass> hierarchy = [];
    InterpretedClass? current = this;
    while (current != null) {
      hierarchy.insert(0, current); // Insert at beginning to get top-down order
      current = current.superclass;
    }

    // Initialize fields for each class in the hierarchy
    for (final klassInHierarchy in hierarchy) {
      // Create a temporary environment for this specific class's initializers,
      // enclosing the environment where *that* class was defined.
      final fieldInitEnv = Environment(
        enclosing: klassInHierarchy.classDefinitionEnvironment,
      );
      fieldInitEnv.define('this', instance); // Define 'this' for initializers
      // Bind this class's type parameters (as the actual arguments supplied at
      // construction, or as placeholders carrying the declared bound) so an
      // initializer like `Completer<T>()` resolves `T` instead of raising
      // "Type 'T' not found". Names are matched against the instantiated
      // class's parameters; a superclass parameter the subclass doesn't re-use
      // falls back to a bound placeholder.
      final classTypeArgs = klassInHierarchy == this
          ? effectiveTypeArgs
          : resolveSuperTypeArgs(klassInHierarchy, effectiveTypeArgs);
      for (var i = 0; i < klassInHierarchy.typeParameterNames.length; i++) {
        final paramName = klassInHierarchy.typeParameterNames[i];
        final RuntimeType resolved;
        if (classTypeArgs != null && i < classTypeArgs.length) {
          resolved = classTypeArgs[i];
        } else {
          final selfIndex = typeParameterNames.indexOf(paramName);
          resolved = (selfIndex >= 0 && selfIndex < effectiveTypeArgs.length)
              ? effectiveTypeArgs[selfIndex]
              : TypeParameter(
                  paramName,
                  bound: klassInHierarchy.typeParameterBounds[paramName],
                );
        }
        fieldInitEnv.define(paramName, resolved);
      }

      try {
        visitor.environment =
            fieldInitEnv; // Set visitor env for this class's initializers

        // Initialize fields declared IN THIS CLASS
        for (final fieldDecl in klassInHierarchy.fieldDeclarations) {
          if (!fieldDecl.isStatic) {
            for (final variable in fieldDecl.fields?.variables ?? []) {
              final fieldName = variable.name?.name ?? '';
              final isLate = fieldDecl.fields?.isLate ?? false;
              final isFinal = fieldDecl.fields?.isFinal ?? false;

              // ghissues32: an `int` bound to a `double` field widens.
              final declaredDouble = ResolvedBinding.declaresDouble(
                fieldDecl.fields?.type,
              );

              if (isLate) {
                // Handle late instance field
                if (variable.initializer != null) {
                  // Late instance field with lazy initializer
                  final lateVar = LateVariable(
                    fieldName,
                    () {
                      // Create a closure that will evaluate the initializer when accessed
                      final savedEnv = visitor.environment;
                      try {
                        visitor.environment = fieldInitEnv;
                        return variable.initializer!.accept<Object?>(visitor);
                      } finally {
                        visitor.environment = savedEnv;
                      }
                    },
                    isFinal: isFinal,
                    declaredDouble: declaredDouble,
                    isField: true,
                  );
                  instance._fields[fieldName] = lateVar;
                  if (Logger.isDebug) {
                    Logger.debug(
                      "[Instance Init] Defined late instance field '$fieldName' with lazy initializer.",
                    );
                  }
                } else {
                  // Late instance field without initializer
                  final lateVar = LateVariable(
                    fieldName,
                    null,
                    isFinal: isFinal,
                    declaredDouble: declaredDouble,
                    isField: true,
                  );
                  instance._fields[fieldName] = lateVar;
                  if (Logger.isDebug) {
                    Logger.debug(
                      "[Instance Init] Defined late instance field '$fieldName' without initializer.",
                    );
                  }
                }
              } else {
                // Regular field handling
                if (variable.initializer != null) {
                  final value = variable.initializer!.accept<Object?>(visitor);
                  // Directly set the field on the instance map
                  instance._fields[fieldName] = ResolvedBinding.fieldValue(
                    fieldDecl.fields?.type,
                    value,
                  );
                } else {
                  // Ensure field exists even without initializer (Dart default is null)
                  instance._fields.putIfAbsent(fieldName, () => null);
                }
              }
            }
          }
        }

        // Initialize fields from MIXINS applied to this class
        // Iterate in application order (0 to n-1) so later mixins overwrite earlier ones
        for (final mixin in klassInHierarchy.mixins) {
          // Each mixin's field initializers run in the mixin's definition environment
          // with 'this' bound to the instance being created.
          final mixinFieldInitEnv = Environment(
            enclosing: mixin.classDefinitionEnvironment,
          );
          mixinFieldInitEnv.define('this', instance);
          // Mixins on a generic class can also spell the class's type
          // parameters in their field initializers; bind them the same way.
          final mixinTypeArgs = resolveSuperTypeArgs(mixin, effectiveTypeArgs);
          for (var i = 0; i < mixin.typeParameterNames.length; i++) {
            final paramName = mixin.typeParameterNames[i];
            final RuntimeType resolved;
            if (mixinTypeArgs != null && i < mixinTypeArgs.length) {
              resolved = mixinTypeArgs[i];
            } else {
              final selfIndex = typeParameterNames.indexOf(paramName);
              resolved =
                  (selfIndex >= 0 && selfIndex < effectiveTypeArgs.length)
                  ? effectiveTypeArgs[selfIndex]
                  : TypeParameter(
                      paramName,
                      bound: mixin.typeParameterBounds[paramName],
                    );
            }
            mixinFieldInitEnv.define(paramName, resolved);
          }

          // Temporarily set visitor environment for this mixin's initializers
          final originalEnvBeforeMixin = visitor.environment;
          try {
            visitor.environment = mixinFieldInitEnv;
            for (final fieldDecl in mixin.fieldDeclarations) {
              if (!fieldDecl.isStatic) {
                for (final variable in fieldDecl.fields?.variables ?? []) {
                  final fieldName = variable.name?.name ?? '';
                  if (variable.initializer != null) {
                    final value = variable.initializer!.accept<Object?>(
                      visitor,
                    );
                    // Set (or overwrite) the field on the instance;
                    // ghissues32: an `int` bound to a `double` field widens.
                    instance._fields[fieldName] = ResolvedBinding.fieldValue(
                      fieldDecl.fields?.type,
                      value,
                    );
                    if (Logger.isDebug) {
                      Logger.debug(
                        "[Instance Init] Initialized mixin field '${klassInHierarchy.name}.$fieldName' from mixin '${mixin.name}' with value: $value",
                      );
                    }
                  } else {
                    // Ensure field exists even if not initialized (Dart default is null)
                    // Only set null if field wasn't already set by class or previous mixin
                    instance._fields.putIfAbsent(fieldName, () {
                      if (Logger.isDebug) {
                        Logger.debug(
                          "[Instance Init] Initialized mixin field '${klassInHierarchy.name}.$fieldName' from mixin '${mixin.name}' to null (default)",
                        );
                      }
                      return null;
                    });
                  }
                }
              }
            }
          } finally {
            // Restore visitor environment after this mixin's initializers
            visitor.environment = originalEnvBeforeMixin;
          }
        }
      } finally {
        // Restore visitor environment after this class's initializers
        visitor.environment = originalVisitorEnv;
      }
    }

    // Instance fields from class hierarchy AND mixins should now be initialized.
    if (Logger.isDebug) {
      Logger.debug(
        "[Instance Init] Finished instance initialization for '$name'. Fields: ${instance._fields}",
      );
    }

    return instance;
  }

  /// Infers omitted class type arguments from constructor arguments (e.g.,
  /// `Pair(-2, -3)` -> `Pair<int, int>`, `StaticMember(1)` -> `StaticMember<int>`).
  /// Returns null when no type parameter could be inferred from arguments.
  List<RuntimeType>? inferConstructorTypeArguments(
    InterpreterVisitor visitor,
    InterpretedFunction? constructor,
    List<Object?> positionalArgs,
    Map<String, Object?> namedArgs,
  ) {
    if (typeParameterNames.isEmpty || constructor == null) return null;
    final params = constructor.currentCode.parameters?.parameters;
    if (params == null || params.isEmpty) return null;
    final tpSet = typeParameterNames.toSet();
    final inferred = <String, RuntimeType>{};
    STypeAnnotation? fieldTypeAnnotation(String fieldName) {
      for (final f in fieldDeclarations) {
        final fields = f.fields;
        if (fields == null) continue;
        for (final v in fields.variables) {
          if (v.name?.name == fieldName) return fields.type;
        }
      }
      return null;
    }

    STypeAnnotation? superParamTypeAnnotation(
      String paramName,
      int positionalIndex,
      bool isNamed,
    ) {
      final sup = superclass;
      if (sup == null) return null;
      final supCtor = sup.findConstructor('');
      final supParams = supCtor?.currentCode.parameters?.parameters;
      if (supParams == null) return null;
      STypeAnnotation? rawType;
      var sPos = 0;
      for (final sp in supParams) {
        final spName = sp.name?.name ?? '';
        final match = isNamed ? (sp.isNamed && spName == paramName) : (!sp.isNamed && sPos == positionalIndex);
        if (!sp.isNamed) sPos++;
        if (match) {
          rawType = sp.type;
          if (rawType == null && sp is SFieldFormalParameter) {
            for (final f in sup.fieldDeclarations) {
              final fields = f.fields;
              if (fields == null) continue;
              for (final v in fields.variables) {
                if (v.name?.name == spName) rawType = fields.type;
              }
            }
          }
          break;
        }
      }
      if (rawType is SNamedType && rawType.importPrefix == null) {
        final supParamIdx = sup.typeParameterNames.indexOf(
          rawType.name?.name ?? '',
        );
        final superArgNodes = directSuperTypeArgNodes?[sup];
        if (supParamIdx >= 0 &&
            superArgNodes != null &&
            supParamIdx < superArgNodes.length) {
          return superArgNodes[supParamIdx];
        }
      }
      return rawType;
    }

    void unifyTypeNode(STypeAnnotation? typeNode, RuntimeType argType) {
      if (typeNode is! SNamedType || typeNode.importPrefix != null) return;
      final tName = typeNode.name?.name;
      if (tName == null) return;
      if (tpSet.contains(tName) && tName != '_') {
        inferred.putIfAbsent(tName, () => argType);
        return;
      }
      final nodeArgs = typeNode.typeArguments?.arguments;
      if (nodeArgs == null || nodeArgs.isEmpty) return;
      final unwrapped = argType is NullableRuntimeType ? argType.inner : argType;
      if (unwrapped is AppliedRuntimeType &&
          unwrapped.typeArguments.length == nodeArgs.length) {
        for (var i = 0; i < nodeArgs.length; i++) {
          unifyTypeNode(nodeArgs[i], unwrapped.typeArguments[i]);
        }
      }
    }

    var posIdx = 0;
    for (final param in params) {
      final paramName = param.name?.name ?? '';
      final bool hasArg;
      final Object? argValue;
      final int currentPosIdx = posIdx;
      if (param.isNamed) {
        hasArg = namedArgs.containsKey(paramName);
        argValue = namedArgs[paramName];
      } else {
        hasArg = posIdx < positionalArgs.length;
        argValue = hasArg ? positionalArgs[posIdx] : null;
        posIdx++;
      }
      if (!hasArg || argValue == null) continue;
      final typeNode = param.type ??
          (param is SFieldFormalParameter
              ? fieldTypeAnnotation(paramName)
              : (param is SSuperFormalParameter
                    ? superParamTypeAnnotation(
                        paramName,
                        currentPosIdx,
                        param.isNamed,
                      )
                    : null));
      if (typeNode != null) {
        final argType =
            visitor.environment.appliedRuntimeTypeOf(argValue) ??
            visitor.environment.getRuntimeType(argValue);
        if (argType != null) {
          unifyTypeNode(typeNode, argType);
        }
      }
    }
    if (inferred.isEmpty) return null;
    final fallback = instantiateToBoundsTypeArguments();
    final tentative = <RuntimeType>[
      for (var i = 0; i < typeParameterNames.length; i++)
        inferred[typeParameterNames[i]] ?? fallback[i],
    ];
    final subst = <String, RuntimeType>{
      for (var i = 0; i < typeParameterNames.length; i++)
        typeParameterNames[i]: tentative[i],
    };
    for (var i = 0; i < typeParameterNames.length; i++) {
      final rawBound = typeParameterBounds[typeParameterNames[i]];
      if (rawBound == null) continue;
      final bound = substituteRuntimeType(rawBound, subst);
      if (!isDartSubtype(tentative[i], bound)) {
        tentative[i] = fallback[i];
      }
    }
    return tentative;
  }

  @override
  Object? call(
    InterpreterVisitor visitor,
    List<Object?> positionalArguments, [
    Map<String, Object?> namedArguments = const {},
    List<RuntimeType>? typeArguments,
  ]) {
    // OPEN B.1 — if the unnamed constructor is a factory, dispatch to it
    // directly. A factory must not pre-create an instance of (possibly
    // abstract) this class; it creates and returns its own instance, which is
    // how redirecting factories (`factory X() = Y`) reach the subclass.
    final unnamedConstructor = findConstructor('');
    // 1. Create and initialize instance using the new helper
    final effectiveTypeArguments =
        (typeArguments != null && typeArguments.isNotEmpty)
        ? typeArguments
        : (visitor.consumeContextTypeArgs(typeParameterNames.length) ??
              inferConstructorTypeArguments(
                visitor,
                unnamedConstructor,
                positionalArguments,
                namedArguments,
              ));
    if (unnamedConstructor != null && unnamedConstructor.isFactory) {
      return unnamedConstructor.call(
        visitor,
        positionalArguments,
        namedArguments,
        effectiveTypeArguments,
      );
    }

    final instance = createAndInitializeInstance(
      visitor,
      effectiveTypeArguments,
    );

    // 2. Find the UNNAMED constructor
    var constructor = unnamedConstructor; // Look for the default constructor

    // RC-4: If no unnamed constructor found but the class has exactly one
    // constructor (named), use it as fallback. This handles cases like
    // private classes with only a named const constructor (e.g.,
    // _ThemePreset({required this.id, ...})) that are called dynamically.
    if (constructor == null && constructors.length == 1) {
      constructor = constructors.values.first;
      if (Logger.isDebug) {
        Logger.debug(
          "[Instance Init] No unnamed constructor for '$name', falling back to sole constructor '${constructors.keys.first}'",
        );
      }
    }

    // 3. Call constructor if found, binding 'this' (which is the instance)
    if (constructor != null) {
      try {
        // The constructor function already has the class closure.
        // Binding it adds 'this' to a new environment enclosing the class closure.
        // Parameter evaluation and body execution will happen in environments
        // enclosing this bound environment.
        final boundConstructor = constructor.bind(instance);
        // Pass initializers to call?
        boundConstructor.call(
          visitor,
          positionalArguments,
          namedArguments,
          effectiveTypeArguments,
        );
      } on RuntimeD4rtException catch (e) {
        // SCD34: carry the preserved trace across the re-wrap. This clause is
        // what the bridged-super-constructor path actually returns to the
        // script, so dropping the trace here undoes the forwarding done at
        // the site that raised it. The *value* is deliberately not carried:
        // that would change which type a script's `on` clause matches.
        throw RuntimeD4rtException(
          "Error during constructor execution for class '$name': ${e.message}",
          originalStackTrace: e.originalStackTrace,
          originalException: e.originalException,
        );
      }
    } else {
      // No explicit constructor found. Check arity for default constructor.
      if (positionalArguments.isNotEmpty || (namedArguments.isNotEmpty)) {
        throw RuntimeD4rtException(
          "Class '$name' does not have an unnamed constructor that accepts arguments.",
        );
      }
      // If no constructor and no args passed, it's okay (implicit default constructor).
      // However, we STILL need to call the superclass's default constructor if one exists.
      if (superclass != null) {
        final defaultSuperConstructor = superclass!.findConstructor('');
        if (defaultSuperConstructor != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[Instance Init] Calling implicit super() for class '$name' with no explicit constructor",
            );
          }
          // Call the default super constructor, bound to the instance
          defaultSuperConstructor.bind(instance).call(visitor, [], {});
        }
        // If superclass has no explicit constructor either, that's fine -
        // the superclass's createAndInitializeInstance will handle field initialization.
        // No error needed here.
      }

      // RC-5 Path B: Also check for bridged superclass when no explicit constructor.
      // When an interpreted class extends a bridged class (e.g., CounterNotifier
      // extends ChangeNotifier) and has no explicit constructor, the bridged
      // superclass's default constructor must still be called to initialize
      // the native super object (bridgedSuperObject).
      if (bridgedSuperclass != null && instance.bridgedSuperObject == null) {
        final defaultBridgedCtor = bridgedSuperclass!.findConstructorAdapter(
          '',
        );
        if (defaultBridgedCtor != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[Instance Init] Calling implicit bridged super() for class '$name' (bridged super: ${bridgedSuperclass!.name})",
            );
          }
          try {
            final nativeSuperObject = defaultBridgedCtor(visitor, [], {});
            instance.bridgedSuperObject = nativeSuperObject;
          } catch (e) {
            Logger.error(
              "[Instance Init] Error during implicit bridged super() for '$name': $e",
            );
          }
        }
      }
    }

    // Field initializers from constructor list (e.g., : this.x = y) need separate handling.
    // This should happen *after* field initializers above but *before* constructor body.
    // This logic needs to be added to InterpretedFunction.call for constructors.

    // 4. Return the initialized instance (canonicalized in const context).
    if (visitor.inConstContext) {
      return visitor.canonicalizeConstInstance(instance);
    }
    return instance;
  }

  @override
  int get arity {
    // Arity of the default (unnamed) constructor
    final constructor = findConstructor('');
    return constructor?.arity ??
        0; // Default constructor has arity 0 if not defined
  }

  /// Returns a map of all abstract members (methods, getters, setters)
  /// inherited from superclasses.
  /// The key is the member name, the value is the abstract InterpretedFunction.
  Map<String, InterpretedFunction> getAbstractInheritedMembers({
    String? subclassModuleUri,
  }) {
    final abstractMembers = <String, InterpretedFunction>{};
    InterpretedClass? current = superclass;
    while (current != null) {
      // Private members are library-scoped: a subclass in another library
      // cannot see them, so they are not part of its contract (e.g. an SDK
      // superclass's private abstract helper). Same-library privates stay
      // required.
      final sameLibrary =
          subclassModuleUri == null || current.moduleUri == subclassModuleUri;
      // Add abstract members from the current superclass, potentially overwriting
      // less specific ones from further up the chain (though Dart disallows this scenario statically).
      current.methods.forEach((name, func) {
        if (func.isAbstract && (sameLibrary || !name.startsWith('_'))) {
          abstractMembers.putIfAbsent(name, () => func);
        }
      });
      current.getters.forEach((name, func) {
        if (func.isAbstract && (sameLibrary || !name.startsWith('_'))) {
          abstractMembers.putIfAbsent(name, () => func);
        }
      });
      current.setters.forEach((name, func) {
        if (func.isAbstract && (sameLibrary || !name.startsWith('_'))) {
          abstractMembers.putIfAbsent(name, () => func);
        }
      });
      current = current.superclass;
    }
    return abstractMembers;
  }

  /// Returns a map of all concrete instance members (methods, getters, setters)
  /// defined directly in this class AND in applied mixins.
  /// The key is the member name, the value is the concrete InterpretedFunction.
  /// Also includes instance fields (which implicitly provide getters).
  Map<String, InterpretedFunction> getConcreteMembers() {
    final concreteMembers = <String, InterpretedFunction>{};

    // Include concrete members from applied mixins (in order of application)
    for (final mixin in mixins) {
      mixin.methods.forEach((name, func) {
        if (!func.isAbstract) {
          concreteMembers[name] = func;
        }
      });
      mixin.getters.forEach((name, func) {
        if (!func.isAbstract) {
          concreteMembers[name] = func;
        }
      });
      mixin.setters.forEach((name, func) {
        if (!func.isAbstract) {
          concreteMembers[name] = func;
        }
      });
    }

    // Include concrete members from this class (override mixin members if same name)
    methods.forEach((name, func) {
      if (!func.isAbstract) {
        concreteMembers[name] = func;
      }
    });
    getters.forEach((name, func) {
      if (!func.isAbstract) {
        concreteMembers[name] = func;
      }
    });
    setters.forEach((name, func) {
      if (!func.isAbstract) {
        concreteMembers[name] = func;
      }
    });
    return concreteMembers;
  }

  /// Returns a set of all instance field names in this class and its superclass chain.
  /// Fields implicitly provide getters (and setters for non-final fields).
  /// G-DOV2-6 FIX: Walk the superclass chain to find fields from parent classes.
  Set<String> getInstanceFieldNames() {
    final fieldNames = <String>{};
    InterpretedClass? current = this;
    while (current != null) {
      // Include fields from the current class
      for (final fieldDecl in current.fieldDeclarations) {
        if (!fieldDecl.isStatic) {
          for (final variable in fieldDecl.fields?.variables ?? []) {
            fieldNames.add(variable.name?.name ?? '');
          }
        }
      }
      // Also include fields from mixins at this level
      for (final mixin in current.mixins) {
        for (final fieldDecl in mixin.fieldDeclarations) {
          if (!fieldDecl.isStatic) {
            for (final variable in fieldDecl.fields?.variables ?? []) {
              fieldNames.add(variable.name?.name ?? '');
            }
          }
        }
      }
      // Move up the superclass chain
      current = current.superclass;
    }
    return fieldNames;
  }

  /// Returns the subset of [getInstanceFieldNames] declared without `final`.
  ///
  /// Only a mutable field satisfies an abstract setter; a final field
  /// satisfies its getter but not the setter. Used by the interface-contract
  /// check so field-backed implementations (e.g. `final start;` satisfying
  /// `SourceLocation get start;`) are accepted exactly as the VM accepts
  /// them — without letting a final field silence a missing setter.
  Set<String> getInstanceMutableFieldNames() {
    final fieldNames = <String>{};
    InterpretedClass? current = this;
    while (current != null) {
      for (final fieldDecl in current.fieldDeclarations) {
        if (!fieldDecl.isStatic && fieldDecl.fields?.isFinal != true) {
          for (final variable in fieldDecl.fields?.variables ?? []) {
            fieldNames.add(variable.name?.name ?? '');
          }
        }
      }
      for (final mixin in current.mixins) {
        for (final fieldDecl in mixin.fieldDeclarations) {
          if (!fieldDecl.isStatic && fieldDecl.fields?.isFinal != true) {
            for (final variable in fieldDecl.fields?.variables ?? []) {
              fieldNames.add(variable.name?.name ?? '');
            }
          }
        }
      }
      current = current.superclass;
    }
    return fieldNames;
  }

  /// Returns a map representing all members required by the interfaces implemented
  /// by this class and its superclasses, including those from super-interfaces.
  /// Key: member name, Value: String indicating type ('method', 'getter', 'setter')
  /// ghissues71: whether the interface member [name] binds this class. A
  /// library's `_` members are private to it, so they are part of the
  /// interface only for a class of the same library: string_scanner's
  /// `SpanScanner implements LineScanner` need not implement LineScanner's
  /// `_adjustLineAndColumn`. A public name always binds. The library is the
  /// environment a class was declared in, which its library's parts share.
  bool bindsInterfaceMember(String name) {
    if (!name.startsWith('_')) return true;
    final visited = <InterpretedClass>{};
    final queue = <InterpretedClass>[...interfaces];
    for (
      var current = superclass;
      current != null;
      current = current.superclass
    ) {
      queue.add(current);
    }
    while (queue.isNotEmpty) {
      final current = queue.removeAt(0);
      if (!visited.add(current)) continue;
      if (identical(
            current.classDefinitionEnvironment,
            classDefinitionEnvironment,
          ) &&
          (current.methods.containsKey(name) ||
              current.getters.containsKey(name) ||
              current.setters.containsKey(name))) {
        return true;
      }
      queue.addAll(current.interfaces);
    }
    return false;
  }

  Map<String, String> getAllInterfaceMembers() {
    final requiredMembers = <String, String>{};
    final Set<InterpretedClass> visited = {}; // To avoid cycles/redundancy
    final List<InterpretedClass> queue = [];

    // Start with directly implemented interfaces
    queue.addAll(interfaces);
    // Also consider interfaces/abstract members from superclasses
    var currentSuper = superclass;
    while (currentSuper != null) {
      queue.add(
        currentSuper,
      ); // Add superclass to check its interfaces/abstract members
      currentSuper = currentSuper.superclass;
    }

    while (queue.isNotEmpty) {
      final currentClass = queue.removeAt(0);

      if (!visited.add(currentClass)) {
        continue; // Already processed this class/interface
      }

      // Add members defined directly in this interface/class
      // We only care about the *signature* required, not the implementation.
      // Note: Static members are NOT part of the interface contract.
      currentClass.methods.forEach((name, func) {
        // Abstract methods from superclasses also count as required signatures
        requiredMembers.putIfAbsent(name, () => 'method');
      });
      currentClass.getters.forEach((name, func) {
        requiredMembers.putIfAbsent(name, () => 'getter');
      });
      currentClass.setters.forEach((name, func) {
        requiredMembers.putIfAbsent(name, () => 'setter');
      });

      // Add interfaces implemented by this class to the queue
      queue.addAll(currentClass.interfaces);
      // Also add its superclass to the queue (if not already visited)
      if (currentClass.superclass != null &&
          !visited.contains(currentClass.superclass)) {
        // No, superclass was added initially. We traverse the interface graph here.
        // We need to get members from the superclass chain separately potentially.
        // Let's reconsider. The check needs *all* members required by interfaces
        // AND *all* abstract members from superclasses.
      }
    }

    // Re-think: The above mixes inherited abstract members and interface members.
    // Let's separate concerns.
    // 1. Get all members required ONLY by interfaces.
    // 2. Get all abstract members inherited via `extends` (already done).
    // 3. The class needs to satisfy BOTH.

    final requiredInterfaceMembers = <String, String>{};
    final Set<InterpretedClass> visitedInterfaces = {};
    final List<InterpretedClass> interfaceQueue = [];
    interfaceQueue.addAll(interfaces);

    // Add interfaces from superclasses as well
    currentSuper = superclass;
    while (currentSuper != null) {
      interfaceQueue.addAll(currentSuper.interfaces);
      currentSuper = currentSuper.superclass;
    }

    while (interfaceQueue.isNotEmpty) {
      final currentInterface = interfaceQueue.removeAt(0);
      if (!visitedInterfaces.add(currentInterface)) {
        continue;
      }

      // Add members from the current interface
      currentInterface.methods.forEach((name, func) {
        requiredInterfaceMembers.putIfAbsent(name, () => 'method');
      });
      currentInterface.getters.forEach((name, func) {
        requiredInterfaceMembers.putIfAbsent(name, () => 'getter');
      });
      currentInterface.setters.forEach((name, func) {
        requiredInterfaceMembers.putIfAbsent(name, () => 'setter');
      });

      // Add its super-interfaces to the queue
      interfaceQueue.addAll(currentInterface.interfaces);
      // IMPORTANT: Also add the interface's OWN superclass to the queue,
      // as the implementing class must satisfy members from the entire hierarchy.
      if (currentInterface.superclass != null) {
        interfaceQueue.add(currentInterface.superclass!); // Non-null asserted
      }
    }

    return requiredInterfaceMembers;
  }

  /// The members every class has from `Object`.
  static const Set<String> objectMemberNames = {
    'toString',
    'hashCode',
    '==',
    'noSuchMethod',
    'runtimeType',
  };

  /// ghissues77: whether this class has [name] without declaring it - from
  /// `Object` (an interface that declares `toString` concretely, package
  /// collection's `DelegatingSet`, asks nothing of an implementing class),
  /// or from a bridged superclass or mixin ([bridgedProvides]).
  bool providesMember(String name, InterpreterVisitor? visitor) =>
      objectMemberNames.contains(name) || bridgedProvides(name, visitor);

  /// ghissues77: whether a bridged superclass or bridged mixin on this
  /// class's chain provides the member [name] (with the bridge's registered
  /// supertypes): package collection's
  /// `EmptyUnmodifiableSet extends IterableBase<E> ... implements UnmodifiableSetView<E>`
  /// gets `map` and the rest of the interface from `IterableBase`.
  bool bridgedProvides(String name, InterpreterVisitor? visitor) {
    for (InterpretedClass? c = this; c != null; c = c.superclass) {
      for (final bridged in [?c.bridgedSuperclass, ...c.bridgedMixins]) {
        if (bridged.findReachableMethodAdapter(name, visitor) != null ||
            bridged.findReachableGetterAdapter(name, visitor) != null ||
            bridged.findReachableSetterAdapter(name, visitor) != null) {
          return true;
        }
      }
    }
    return false;
  }

  /// Every bridged mixin applied to this class or inherited through its
  /// superclass chain, plus bridged superclasses themselves.
  ///
  /// Used by the interface-contract check: an applied SDK mixin (e.g.
  /// `ListMixin`) natively provides its interface's concrete helpers, so a
  /// required member covered by one of these bridges' contracts counts as
  /// implemented exactly as the VM accepts it.
  List<BridgedClass> get inheritedBridgedMixins {
    final result = <BridgedClass>[];
    InterpretedClass? current = this;
    while (current != null) {
      result.addAll(current.bridgedMixins);
      final bridgedSuper = current.bridgedSuperclass;
      if (bridgedSuper != null) result.add(bridgedSuper);
      current = current.superclass;
    }
    return result;
  }

  /// Returns a map of all concrete instance members (methods, getters, setters)
  /// available on this class, including those inherited via the `extends` chain.
  /// Key: member name, Value: the concrete InterpretedFunction.
  Map<String, InterpretedFunction> getAllConcreteMembers() {
    final concreteMembers = <String, InterpretedFunction>{};
    InterpretedClass? current = this;
    while (current != null) {
      // G-DOV-6/7 FIX: Also include concrete members from mixins at each level
      for (final mixin in current.mixins) {
        mixin.methods.forEach((name, func) {
          if (!func.isAbstract) {
            concreteMembers.putIfAbsent(name, () => func);
          }
        });
        mixin.getters.forEach((name, func) {
          if (!func.isAbstract) {
            concreteMembers.putIfAbsent(name, () => func);
          }
        });
        mixin.setters.forEach((name, func) {
          if (!func.isAbstract) {
            concreteMembers.putIfAbsent(name, () => func);
          }
        });
      }
      // Add concrete members from the current class, avoiding overwrites from subclasses
      current.methods.forEach((name, func) {
        if (!func.isAbstract) {
          concreteMembers.putIfAbsent(name, () => func);
        }
      });
      current.getters.forEach((name, func) {
        if (!func.isAbstract) {
          concreteMembers.putIfAbsent(name, () => func);
        }
      });
      current.setters.forEach((name, func) {
        if (!func.isAbstract) {
          concreteMembers.putIfAbsent(name, () => func);
        }
      });
      current = current.superclass;
    }
    return concreteMembers;
  }

  /// [AppliedRuntimeType] subtype test for this class with known [selfArgs].
  /// Resolves the type arguments this class passes to [other.baseType] through
  /// extends / mixins / implements and compares them soundly.
  @override
  List<RuntimeType> get defaultAppliedTypeArguments =>
      instantiateToBoundsTypeArguments();

  @override
  bool isSubtypeOfApplied(
    AppliedRuntimeType other,
    List<RuntimeType> selfArgs,
  ) {
    final self = classCell?.current ?? this;
    final base = other.baseType;
    if (base is InterpretedClass) {
      final target = base.classCell?.current ?? base;
      final effectiveSelfArgs =
          (selfArgs.isEmpty && self.typeParameterNames.isNotEmpty)
          ? <RuntimeType>[
              for (final p in self.typeParameterNames)
                self.typeParameterBounds[p] ??
                    const NamedRuntimeType('dynamic'),
            ]
          : selfArgs;
      final resolved = self.isSameClassAs(target)
          ? effectiveSelfArgs
          : self.resolveSuperTypeArgs(target, effectiveSelfArgs);
      if (resolved != null && resolved.length == other.typeArguments.length) {
        for (var i = 0; i < resolved.length; i++) {
          if (!isDartSubtype(resolved[i], other.typeArguments[i])) {
            return false;
          }
        }
        return true;
      }
      if (self.isSameClassAs(target)) return true;
      return self.isSubtypeOf(base);
    }
    return self.isSubtypeOf(base);
  }

  /// Whether this class is a subtype of [other]: [other] itself, or a type
  /// reached through `extends`, `with` or `implements`, at any depth.
  ///
  /// GitHub #7: one walk over the whole interpreted supertype graph —
  /// [superclass], [mixins] and [interfaces] — each class visited once, so a
  /// cyclic graph (Dart rejects one; this interpreter does not) ends. Against a
  /// bridged [other], every bridged supertype a visited class names
  /// ([bridgedSuperclass], [bridgedMixins], [bridgedInterfaces]) is asked
  /// [BridgedClass.isSubtypeOf], which knows native identity and the
  /// registered hierarchy. The walk used to stop at the superclass chain and
  /// its mixins, so `class C implements I` with `abstract class I implements
  /// Shape` was not a `Shape`; and it accepted a bridged supertype whose NAME
  /// matched, so a class implementing one library's `Token` passed for an
  /// unrelated `Token` bridged over another native type. Names are never
  /// compared.
  @override
  bool isSubtypeOf(RuntimeType other, {Object? value}) {
    // A concrete (non-null) type is a subtype of `S?` exactly when it is a
    // subtype of `S`; without this unwrap, every direct comparison against
    // a stored nullable type argument answered false.
    if (other is NullableRuntimeType) {
      return isSubtypeOf(other.inner, value: value);
    }
    // Hot reload may have replaced this declaration (and/or `other`'s) with a
    // new class object under the same ClassCell. Subtype relations must walk
    // the CURRENT inheritance graph, not the stale one captured at creation:
    // `class B extends A` edited to `class B {}` makes a pre-reload B no
    // longer a subtype of A.
    final self = classCell?.current ?? this;
    if (other is InterpretedClass) {
      other = other.classCell?.current ?? other;
    }
    // A concrete class satisfies a type parameter exactly when it satisfies the
    // parameter's bound; an unbounded `T` (implicitly `T extends Object?`)
    // accepts anything. Without this, a generic function whose type argument is
    // never inferred at the call site — e.g. http_parser's
    // `wrapFormatException<T>` — rejected its own return value against the
    // placeholder `T` ("A value of type 'MediaType' can't be returned ...").
    if (other is TypeParameter) {
      final bound = other.bound;
      return bound == null || self.isSubtypeOf(bound, value: value);
    }
    // Every interpreted class instance is a non-nullable concrete type, so it
    // is a subtype of every top type (including `Object`, which is not stored
    // as a NullableRuntimeType here).
    if (isTopTypeName(other.name)) return true;
    if (other is AppliedRuntimeType) {
      final base = other.baseType;
      if (base is InterpretedClass) {
        final currentBase = base.classCell?.current ?? base;
        final selfArgs =
            value is InterpretedInstance && value.klass.isSameClassAs(self)
            ? value.typeArguments
            : null;
        final resolvedArgs = self.isSameClassAs(currentBase)
            ? selfArgs
            : self.resolveSuperTypeArgs(currentBase, selfArgs);
        if (resolvedArgs != null &&
            resolvedArgs.length == other.typeArguments.length) {
          for (int i = 0; i < resolvedArgs.length; i++) {
            if (!isDartSubtype(resolvedArgs[i], other.typeArguments[i])) {
              return false;
            }
          }
          return true;
        }
        if (self.isSameClassAs(currentBase)) {
          return true;
        }
      }
      return self.isSubtypeOf(base, value: value);
    }
    if (other is! InterpretedClass && other is! BridgedClass) return false;
    final visited = HashSet<InterpretedClass>.identity();
    final pending = <InterpretedClass>[self];
    while (pending.isNotEmpty) {
      final klass = pending.removeLast();
      if (!visited.add(klass)) continue;
      // Resolve through the ClassCell before expanding successors: a
      // superclass reached from a stale placeholder (e.g. `class B extends
      // A` where B was deleted but A was reshaped to `A extends X extends
      // C`) must contribute its CURRENT superclass chain, not the frozen
      // edges of the generation that built the placeholder. This matches
      // the VM's reshaped class hierarchy for live instances.
      final current = klass.classCell?.current ?? klass;
      if (!identical(current, klass)) visited.add(current);
      // Declaration identity, not instance identity: after a hot reload the
      // same declaration is (moduleUri, name), and a live instance's `klass`
      // resolves to the current version through its ClassCell (Phase 4).
      if (other is InterpretedClass
          ? current.isSameClassAs(other)
          : identical(current, other)) {
        return true;
      }
      if (other is BridgedClass) {
        if (other.nativeType == Object) return true;
        for (final bridged in [
          ?current.bridgedSuperclass,
          ...current.bridgedMixins,
          ...current.bridgedInterfaces,
        ]) {
          if (identical(bridged, other) || bridged.isSubtypeOf(other)) {
            return true;
          }
        }
      }
      pending
        ..addAll(current.interfaces)
        ..addAll(current.mixins);
      if (current.superclass case final superclass?) pending.add(superclass);
    }
    return false;
  }
}

/// Re-entry guard shared by every `toString()` that dispatches to interpreted
/// code.
///
/// A script's `toString` can reach the same value again — most simply by
/// interpolating a native container that holds it. Identity-keyed rather than
/// `==`-keyed because a script may override `==` too, and asking a possibly
/// broken `==` while rendering a possibly broken `toString` is how one defect
/// becomes two.
///
/// ONE SET FOR ALL THREE TYPES, not one per class. A cycle can run through
/// them — an enum value whose `toString` interpolates an instance whose
/// `toString` interpolates the enum value — and three separate guards would
/// each see a first visit and none would break it.
final Set<Object> _renderingToString = Set<Object>.identity();

/// Calls an interpreted `toString` and returns what it produced, unwrapping
/// the `ReturnException` a block-bodied one throws.
///
/// The STRICT half: nothing is caught, so a throwing `toString` propagates and
/// `toString() => '$this'` overflows the stack. That is Dart's behaviour and it
/// is what [InterpreterVisitor.stringify] needs, because stringify renders
/// interpolation INSIDE a script. [renderInterpretedToString] wraps this for
/// the host-facing path, which needs the opposite.
Object? callInterpretedToString(
  InterpretedFunction method,
  RuntimeValue target,
  InterpreterVisitor visitor,
) {
  try {
    return method
        .bind(target)
        .call(visitor, const <Object?>[], const <String, Object?>{});
  } on ReturnException catch (e) {
    return e.value;
  }
}

/// Dispatches to a script's `toString()` when there is one, and falls back to
/// [fallback] otherwise.
///
/// SCD72 wrote this for `InterpretedInstance` and SCE116 shared it with
/// `InterpretedEnumValue` and `InterpretedExtensionTypeInstance`, which had the
/// same defect in the same file. Every line is here for a measured reason and
/// the reasons apply unchanged to all three; a third and fourth copy would have
/// been three and four places for the next correction to land in.
///
/// THIS FUNCTION DOES NOT THROW FOR ANYTHING RECOVERABLE, and that is a
/// deliberate divergence from [callInterpretedToString], which is what
/// `stringify` uses and must keep Dart's semantics. This is the one HOST code
/// reaches, including an `onUncaughtError` hook whose first act is to log the
/// error. A second exception raised while reporting the first is worse than an
/// imperfect string, which is the same reasoning behind the SDK's own
/// `Error.safeToString`.
///
/// `StackOverflowError` AND `OutOfMemoryError` ARE RETHROWN, and the reason is
/// measured rather than principled. SCD72's first draft caught everything, and
/// a pair of mutually-interpolating objects (`A.toString() => 'A:$b'`,
/// `B.toString() => 'B:$a'`) stopped raising `StackOverflowError` and started
/// HANGING: the overflow unwound into this catch, the fallback was returned,
/// the caller resumed on a stack that was still full, and it overflowed again —
/// forever. Swallowing an unrecoverable VM error turns a fast crash into a
/// livelock, which is the one outcome worse than the exception. Those two
/// propagate; everything a script can actually do is caught.
///
/// [fallback] is a callback rather than a string because computing it can
/// itself be work — an extension type's is its representation's own
/// `toString()` — and the override path must not pay for it.
String renderInterpretedToString({
  required RuntimeValue target,
  required InterpretedFunction? method,
  required InterpreterVisitor? visitor,
  required String Function() fallback,
}) {
  if (method == null) return fallback();
  // No visitor means no way to run interpreted code. It is stored on the
  // declaring TYPE rather than taken from the ambient `D4.activeVisitor`,
  // which SCD72 measured to be null inside an `onUncaughtError` hook.
  if (visitor == null) return fallback();
  if (!_renderingToString.add(target)) return fallback();
  try {
    final result = callInterpretedToString(method, target, visitor);
    if (result is String) return result;
    if (result == null) return fallback();
    return result.toString();
  } on StackOverflowError {
    rethrow;
  } on OutOfMemoryError {
    rethrow;
  } catch (_) {
    // Everything else: a script `toString` that throws, a bridge failure deep
    // inside it, a cycle this guard did not see. All of it degrades to the
    // fallback rather than escaping into whatever the host was doing.
    return fallback();
  } finally {
    _renderingToString.remove(target);
  }
}

/// Represents an instance of an InterpretedClass at runtime.
class InterpretedInstance implements RuntimeValue {
  /// Class this instance was created from. Read through [klass] in normal
  /// operation — kept only as the fallback for registry-less embedders.
  final InterpretedClass _classObject;

  /// Stable cell for [_classObject]'s declaration, when the registry is active.
  /// Through it the instance dispatches to the LATEST generation of the class
  /// (Phase 4): a body edit is picked up, a newly added method becomes visible,
  /// and `is`/`as` against the reloaded type succeed.
  final ClassCell? _classCell;

  /// The class version this instance dispatches through.
  InterpretedClass get klass => _classCell?.current ?? _classObject;

  // Fields map allocated lazily so fast-slotted instances avoid HashMap allocs.
  Map<String, Object?>? _fieldsRaw;
  Map<String, Object?> get _fields => _fieldsRaw ??= <String, Object?>{};

  // Dense slot array synced lazily from `_fields` for O(1) indexed field access.
  // Valid whenever `identical(_slotKlass, klass)` (auto-invalidates on hot reload).
  List<Object?>? _slotValues;
  InterpretedClass? _slotKlass;

  @pragma('vm:prefer-inline')
  List<Object?> ensureFastSlots(InterpretedClass k) {
    if (identical(_slotKlass, k)) return _slotValues!;
    // Hot-reload safety: if this instance was previously fast-slotted under an
    // older class generation, flush its slot values into `_fields` first.
    final prevKlass = _slotKlass;
    final prevSlots = _slotValues;
    if (prevKlass != null && prevSlots != null) {
      final prevNames = prevKlass.fastFieldNames;
      final fields = _fields;
      for (var i = 0; i < prevNames.length && i < prevSlots.length; i++) {
        fields[prevNames[i]] = prevSlots[i];
      }
    }
    final names = k.fastFieldNames;
    final arr = List<Object?>.filled(names.length, null);
    final fieldsRaw = _fieldsRaw;
    if (fieldsRaw != null) {
      for (var i = 0; i < names.length; i++) {
        arr[i] = fieldsRaw[names[i]];
      }
    }
    _slotValues = arr;
    _slotKlass = k;
    return arr;
  }

  @pragma('vm:prefer-inline')
  Object? fastGetSlot(InterpretedClass k, int slot) {
    final arr = identical(_slotKlass, k) ? _slotValues! : ensureFastSlots(k);
    return arr[slot];
  }

  @pragma('vm:prefer-inline')
  void fastSetSlot(InterpretedClass k, int slot, Object? value) {
    final arr = identical(_slotKlass, k) ? _slotValues! : ensureFastSlots(k);
    if (value is int && k.fastFieldIsDouble[slot]) {
      arr[slot] = value.toDouble();
    } else {
      arr[slot] = value;
    }
  }

  /// Structural identity check for `const` instance canonicalization.
  /// Flushes any fast slots into `_fields` before comparing.
  /// Snapshot of the field names currently stored on this instance, after
  /// flushing fast slots. Used to remember a canonical const instance's
  /// creation-time shape across hot reloads.
  Set<String> get fieldNamesSnapshot {
    _flushSlotsIfNeeded();
    return {...?_fieldsRaw?.keys};
  }

  /// Order-independent structural hash of this instance's stored fields for
  /// O(1) const canonicalization bucketing.
  int get constCanonicalHash {
    _flushSlotsIfNeeded();
    final map = _fieldsRaw;
    if (map == null || map.isEmpty) return 0;
    var h = map.length;
    for (final e in map.entries) {
      final v = e.value;
      final vh = (v == null || v is num || v is bool || v is String)
          ? v.hashCode
          : identityHashCode(v);
      h ^= Object.hash(e.key, vh);
    }
    return h;
  }

  bool isConstIdenticalTo(
    InterpretedInstance other, {
    Set<String>? onlyFields,
  }) {
    // Across a hot reload the same declaration is rebuilt as a fresh class
    // object, so identity must be by declaration (module + name), not by
    // object. This only ever pairs instances canonicalized by code of the
    // same generation (see the per-generation const buckets), so the
    // relaxed check cannot fuse instances of differently-shaped classes.
    if (!identical(klass, other.klass) && !klass.isSameClassAs(other.klass)) {
      return false;
    }
    final myArgs = typeArguments;
    final otherArgs = other.typeArguments;
    if ((myArgs?.length ?? 0) != (otherArgs?.length ?? 0)) return false;
    if (myArgs != null && otherArgs != null) {
      for (var i = 0; i < myArgs.length; i++) {
        if (myArgs[i] != otherArgs[i] && myArgs[i].name != otherArgs[i].name) {
          return false;
        }
      }
    }
    _flushSlotsIfNeeded();
    other._flushSlotsIfNeeded();
    final myFields = _fieldsRaw;
    final otherFields = other._fieldsRaw;
    // Fields present only in [other] are ignored: after a hot reload adds a
    // field to a const class, a `const` literal in pre-reload code creates
    // an instance carrying the new field's initializer value, but must
    // still canonicalize to the pre-reload instance (which lacks the slot).
    // Every field this instance has must match exactly.
    if (myFields != null && otherFields != null) {
      for (final entry in myFields.entries) {
        if (onlyFields != null && !onlyFields.contains(entry.key)) continue;
        if (!otherFields.containsKey(entry.key)) return false;
        if (!identical(entry.value, otherFields[entry.key])) return false;
      }
    }
    return true;
  }

  void _flushSlotsIfNeeded() {
    final prevKlass = _slotKlass;
    final prevSlots = _slotValues;
    if (prevKlass != null && prevSlots != null) {
      final prevNames = prevKlass.fastFieldNames;
      final fields = _fields;
      for (var i = 0; i < prevNames.length && i < prevSlots.length; i++) {
        fields[prevNames[i]] = prevSlots[i];
      }
    }
  }

  /// Returns the backing [LateVariable] if [name] is a `late` field stored
  /// directly on this instance.
  @pragma('vm:prefer-inline')
  LateVariable? rawLateField(String name) {
    final raw = _fieldsRaw?[name];
    return raw is LateVariable ? raw : null;
  }

  /// The native object created by a bridged superclass constructor.
  ///
  /// SCF31: setting it records the pair, so a native object handed back by
  /// framework code can be recognised as this instance — see
  /// [D4.ownerOfSuperObject]. Recorded here rather than where the object
  /// crosses out, because it can come back through a path that never sent it.
  Object? get bridgedSuperObject => _bridgedSuperObject;
  set bridgedSuperObject(Object? value) {
    _bridgedSuperObject = value;
    if (value != null) D4.registerInterpretedForNative(value, this);
  }

  Object? _bridgedSuperObject;

  /// The stack trace recorded when this instance was first thrown, for an
  /// instance whose bridged super-object is an [Error] (SCF39).
  ///
  /// Dart sets `Error.stackTrace` on the first throw. The native super-object
  /// is never thrown — the interpreter throws this instance — and its
  /// `stackTrace` cannot be assigned, so the record lives here and the
  /// `stackTrace` read answers it when the native one is null.
  StackTrace? thrownStackTrace;

  /// Records [thrownStackTrace] if this is the first throw of an instance
  /// extending [Error]; a later throw keeps the first, as Dart does.
  void recordThrowIfError(StackTrace stackTrace) {
    if (_bridgedSuperObject is Error) thrownStackTrace ??= stackTrace;
  }

  /// Whether [native]'s `toString` is `Object`'s own, unoverridden answer.
  ///
  /// A bridged super-object that does not override `toString` — a plain
  /// `Error` — renders as `Instance of 'Error'`, describing the NATIVE class.
  /// Dart's default names the runtime class, which is the interpreted one, so
  /// that answer must not reach the script (SCF39).
  static bool _isObjectDefaultToString(Object native) =>
      native.toString() == "Instance of '${native.runtimeType}'";

  /// This instance's own default rendering when [native] — its bridged
  /// super-object or proxy — answers `Object`'s default `toString`, and null
  /// when [native] overrides it (`ArgumentError`'s message is a real answer).
  ///
  /// The one place the rule lives: a member read, `super.toString()` and
  /// interpolation all ask it (SCF39).
  String? defaultToStringOver(Object native) =>
      _isObjectDefaultToString(native) ? _diagnosticString : null;

  /// What an instance with no script `toString` renders as. An `Error`
  /// subclass answers its native super-object's `toString` when that is a
  /// real override (`ArgumentError`, `StateError`), as the inherited member
  /// does in Dart; otherwise the interpreter's default. ghissues71: so does a
  /// subclass of a bridged map or iterable (path's `PathMap extends MapView`
  /// prints its entries).
  String get _defaultString {
    final native = collectionShape(null);
    if (native != null &&
        (native is Error || native is Map || native is Iterable)) {
      return defaultToStringOver(native) ?? native.toString();
    }
    return _diagnosticString;
  }

  /// The VM's default `Object.toString()` spelling for this instance:
  /// `Instance of 'B'` (generic arguments inside the quotes). This is what
  /// a script's explicit `obj.toString()` / `super.toString()` answers when
  /// no class in the hierarchy overrides it; the host-facing [_diagnosticString]
  /// form above stays for internal diagnostics.
  String get _vmDefaultString {
    if (typeArguments != null && typeArguments!.isNotEmpty) {
      final args = typeArguments!.map((t) => t.name).join(', ');
      return "Instance of '${klass.name}<$args>'";
    }
    return "Instance of '${klass.name}'";
  }

  /// [_defaultString] with the VM spelling: a native Error/Map/Iterable
  /// super-object that overrides `toString` still answers its own string;
  /// one that merely inherits `Object`'s default answers this instance's
  /// VM default, as `super.toString()` does in Dart.
  String get _guestDefaultString {
    final native = collectionShape(null);
    if (native != null &&
        (native is Error || native is Map || native is Iterable)) {
      return _isObjectDefaultToString(native)
          ? _vmDefaultString
          : native.toString();
    }
    return _vmDefaultString;
  }

  // Store a native proxy that wraps this instance (e.g., _InterpretedTickerProviderState).
  // Used by extractBridgedArg to return the proxy when the target type matches,
  // instead of creating a new delegation wrapper.
  Object? nativeProxy;

  /// The native object a member inherited from the bridged class
  /// [bridgedTypeName] runs on: the native super-object, else the native
  /// proxy, else a receiver proxy for that class ([D4.markProxyIsReceiver],
  /// ghissues25). Null when there is none.
  Object? nativeReceiverFor(
    String bridgedTypeName,
    InterpreterVisitor? visitor,
  ) =>
      bridgedSuperObject ??
      nativeProxy ??
      _receiverProxyFor(bridgedTypeName, visitor);

  /// ghissues77: the native object that gives this instance its shape - the
  /// native super-object, else the receiver proxy of a `dart:collection`
  /// base or `Iterable` on its class chain (an `IterableBase` subclass is
  /// read, printed and `is`-checked as the iterable its proxy is). Null when
  /// it has neither.
  Object? collectionShape(InterpreterVisitor? visitor) {
    final native = _bridgedSuperObject;
    if (native != null) return native;
    final seen = <InterpretedClass>{};
    Object? walk(InterpretedClass? c) {
      if (c == null || !seen.add(c)) return null;
      for (final bridged in [?c.bridgedSuperclass, ...c.bridgedMixins]) {
        final receiver = _receiverProxyFor(bridged.name, visitor);
        if (receiver is Iterable || receiver is Map) return receiver;
      }
      for (final mixin in c.mixins) {
        final found = walk(mixin);
        if (found != null) return found;
      }
      return walk(c.superclass);
    }

    return walk(klass);
  }

  /// ghissues77: the receiver proxy, created with [visitor], else the
  /// visitor that declared the class, else the active one - a member lookup
  /// made without a visitor (`l..add(1)`) still reaches it.
  Object? _receiverProxyFor(
    String bridgedTypeName,
    InterpreterVisitor? visitor,
  ) {
    final effective = visitor ?? klass.declaringVisitor ?? D4.activeVisitor;
    return effective == null
        ? null
        : D4.receiverProxyFor(bridgedTypeName, this, effective);
  }

  /// ghissues46: answers [invocation] - a member this instance's class does
  /// not have - with its `noSuchMethod`: an interpreted one, else the one a
  /// bridged superclass or mixin declares, run on the native object. Returns
  /// [noNoSuchMethod] when the class has neither (Object's noSuchMethod: the
  /// caller reports the miss).
  Object? invokeNoSuchMethod(
    InterpreterVisitor visitor,
    Invocation invocation,
  ) {
    final interpreted = klass.findInstanceMethod('noSuchMethod');
    if (interpreted != null) {
      try {
        return interpreted.bind(this).call(visitor, [invocation], {});
      } on ReturnException catch (returnExc) {
        return returnExc.value;
      }
    }
    final bridged = klass.bridgedNoSuchMethodSource();
    if (bridged == null) return noNoSuchMethod;
    final target = nativeReceiverFor(bridged.name, visitor);
    if (target == null) throw noReceiverError(bridged.name, 'noSuchMethod');
    return bridged.methods['noSuchMethod']!(
      visitor,
      target,
      [invocation],
      const {},
      null,
    );
  }

  /// ghissues46: whether [member], found for this instance, is an abstract
  /// declaration Dart replaces with a noSuchMethod forwarder - the class has
  /// a non-trivial noSuchMethod - so a lookup must not run it.
  bool _forwardsToNoSuchMethod(InterpretedFunction member) =>
      member.isAbstract && klass.hasNonTrivialNoSuchMethod;

  /// What [invokeNoSuchMethod] returns when the class has no noSuchMethod of
  /// its own.
  static const Object noNoSuchMethod = _NoNoSuchMethod();

  /// ghissues31: the error for a member this instance's class inherits from
  /// the bridged class [bridgedName] when there is no native object to run
  /// it on - neither a native super-object nor a native or receiver proxy.
  /// It used to answer null silently (RC-9).
  RuntimeD4rtException noReceiverError(String bridgedName, String member) =>
      RuntimeD4rtException(
        "'${klass.name}' inherits '$bridgedName.$member' from the bridged "
        "class '$bridgedName' but has no native object to run it on: "
        "'$bridgedName' has no constructor the interpreter can call, so a "
        'script subclass gets no native super-object, and no receiver proxy '
        "is marked for it (register an interface proxy for '$bridgedName' "
        'and mark it with D4.markProxyIsReceiver).',
      );

  // Bug-45 (narrowed): for State<T> subclass instances, the parent
  // StatefulWidget InterpretedInstance, set by _InterpretedStatefulWidget.
  // createState. Resolved by `widget` lookup below WITHOUT going through
  // bridged State adapters (which would route setState etc. through Flutter
  // and trigger cascading rebuild loops).
  InterpretedInstance? interpretedStatefulWidget;

  // C14: getter-only fallback target for bridged-superclass instance getters
  // when neither `bridgedSuperObject` nor `nativeProxy` is set. Currently
  // populated by `_InterpretedStatefulWidget.createState` for plain State
  // subclasses (the ones that don't get a `nativeProxy` to avoid Bug-45's
  // setState cascading loops). Lets `this.context`, `this.mounted`, etc. on
  // the script's State subclass return the proxy's real `_element`-backed
  // values, while methods like `setState` continue to dispatch through the
  // RC-9 no-op fallback (so no Flutter rebuild is scheduled from script).
  Object? nativeStateProxy;

  // C7: When the user-defined constructor calls `super(...)` and the bridged
  // superclass has no constructor adapter (because it's abstract / has only
  // generative constructors stripped by GEN-051) but an interface proxy is
  // registered, the no-op super-call branch in callable.dart now evaluates
  // the argument list and stashes it here. The proxy factory in
  // `d4rt_runtime_registrations.dart` reads these to forward to the native
  // super-constructor when materialising the proxy. Null means "no super-arg
  // capture happened" (the common case; legacy proxies don't depend on this).
  List<Object?>? superCallPositionalArgs;
  Map<String, Object?>? superCallNamedArgs;

  // Store generic type arguments for this instance (e.g., for List<String>, this would be [StringType])
  final List<RuntimeType>? typeArguments;

  /// Creates an instance of [klass].
  ///
  /// When the class is registry-backed (Phase 4) the instance captures the
  /// class's *cell*, so it dispatches through the latest published class
  /// version rather than freezing on the class object that existed at
  /// construction time.
  InterpretedInstance(InterpretedClass klass, {this.typeArguments})
    : _classObject = klass,
      _classCell = klass.classCell {
    D4rtDiag.instanceAllocs++;
  }

  /// Fast-path constructor for simple classes whose fields are initialized
  /// directly into the dense [_slotValues] array (zero HashMap allocation).
  InterpretedInstance.fastSlotted(
    InterpretedClass klass,
    List<Object?> slotValues,
  ) : _classObject = klass,
      _classCell = klass.classCell,
      typeArguments = null,
      _slotValues = slotValues,
      _slotKlass = klass {
    D4rtDiag.instanceAllocs++;
  }

  // Perf S2 (particle-field freeze §"Remaining work" step 2): cache method
  // tear-offs. A bare `obj.method` (a tear-off, not an immediate call) re-mints
  // a fresh bound `InterpretedFunction` on every property access — on a hot
  // per-frame rebuild path that allocates hundreds of redundant closures that
  // get promoted to old-gen and trigger major GC. The bound method is invariant
  // for a given (instance, unbound method) pair: `this` is final and the
  // closure environment is the class-definition environment, both stable. So we
  // memoise it, keyed by the unbound method (which `findInstanceMethod` returns
  // as a stable, per-name-cached object). This also gives correct Dart tear-off
  // identity — `obj.method == obj.method` is now true, matching the language.
  // Only METHOD tear-offs go through here; invoked getters/setters/operators
  // (`getter.bind(this).call(...)`) bypass the cache, since they are executed
  // immediately and their result, not the binding, is what flows on.
  // Mirror of tom_d4rt/lib/src/runtime_types.dart.
  Map<InterpretedFunction, Callable>? _boundMethodCache;

  /// Returns the bound tear-off of [method] for this instance, allocating it
  /// once and reusing it on subsequent accesses. See [_boundMethodCache].
  Callable bindMethodCached(InterpretedFunction method) {
    final cache = _boundMethodCache ??=
        Map<InterpretedFunction, Callable>.identity();
    return cache.putIfAbsent(method, () => method.bind(this));
  }

  /// Get the generic type arguments for this instance
  List<RuntimeType>? getTypeArguments() => typeArguments;

  /// Check if a value is compatible with the expected generic type at the given index
  bool isValueCompatibleWithTypeArgument(Object? value, int typeArgumentIndex) {
    if (typeArguments == null || typeArgumentIndex >= typeArguments!.length) {
      // No type constraints, allow any value
      return true;
    }

    final expectedType = typeArguments![typeArgumentIndex];
    return _isValueCompatibleWithType(value, expectedType);
  }

  /// Check if a value is compatible with a specific type
  bool _isValueCompatibleWithType(Object? value, RuntimeType expectedType) {
    if (value == null) {
      // null is compatible with any nullable type
      // For now, we'll allow null values (later we can add nullable/non-nullable distinction)
      return true;
    }

    // Check for exact type matches first
    if (expectedType is BridgedClass) {
      final candidate = value is BridgedInstance ? value.nativeObject : value;
      // For BridgedClass, check exact type match, top types, or native
      // isAssignable (e.g., `_Map<dynamic, dynamic>` for `Map`).
      if (candidate.runtimeType == expectedType.nativeType ||
          expectedType.nativeType == Object ||
          expectedType.nativeType == dynamic ||
          expectedType.isAssignable?.call(candidate) == true) {
        return true;
      }
      if (expectedType.nativeType == Iterable) return candidate is Iterable;
      if (expectedType.nativeType == num) return candidate is num;
      return false;
    }

    if (expectedType is InterpretedClass) {
      if (value is InterpretedInstance) {
        return _isClassSubtypeOf(value.klass, expectedType);
      }
      return false;
    }

    if (expectedType is bridge.TypeParameter) {
      // Type parameters accept any value for now
      // Later we can implement bounds checking
      return true;
    }

    // Default: allow the value (permissive for now)
    return true;
  }

  /// Check if a class is a subtype of another class (including inheritance)
  bool _isClassSubtypeOf(
    InterpretedClass subClass,
    InterpretedClass superClass,
  ) {
    if (subClass == superClass) {
      return true;
    }

    // Check superclass chain
    InterpretedClass? current = subClass.superclass;
    while (current != null) {
      if (current == superClass) {
        return true;
      }
      current = current.superclass;
    }

    // Check interfaces
    for (final interface in subClass.interfaces) {
      if (_isClassSubtypeOf(interface, superClass)) {
        return true;
      }
    }

    // Check mixins
    for (final mixin in subClass.mixins) {
      if (_isClassSubtypeOf(mixin, superClass)) {
        return true;
      }
    }

    return false;
  }

  /// Validate that a value can be assigned to a field with a specific generic type constraint
  void validateFieldAssignment(
    String fieldName,
    Object? value,
    RuntimeType? expectedType,
  ) {
    if (expectedType == null) {
      return; // No type constraint
    }

    if (!_isValueCompatibleWithType(value, expectedType)) {
      throw RuntimeD4rtException(
        "Type error: Cannot assign value of type '${_getValueTypeName(value)}' to field '$fieldName' expecting type '${expectedType.name}' in class '${klass.name}'",
      );
    }
  }

  /// Get a human-readable type name for a value
  String _getValueTypeName(Object? value) {
    if (value == null) return 'null';
    if (value is InterpretedInstance) return value.klass.name;
    if (value is String) return 'String';
    if (value is int) return 'int';
    if (value is double) return 'double';
    if (value is bool) return 'bool';
    if (value is List) return 'List';
    if (value is Map) return 'Map';
    return value.runtimeType.toString();
  }

  /// Validate field assignment for generic classes (e.g., List&lt;T&gt;, Map&lt;K,V&gt;)
  void _validateFieldAssignmentGeneric(String fieldName, Object? value) {
    if (typeArguments == null || typeArguments!.isEmpty) {
      return; // No generic constraints to validate
    }

    // For common generic collection types, perform validation
    if (klass.name == 'List' && typeArguments!.isNotEmpty) {
      _validateListElementType(fieldName, value, typeArguments![0]);
    } else if (klass.name == 'Map' && typeArguments!.length >= 2) {
      _validateMapTypes(fieldName, value, typeArguments![0], typeArguments![1]);
    } else if (klass.name == 'Set' && typeArguments!.isNotEmpty) {
      _validateSetElementType(fieldName, value, typeArguments![0]);
    }
    // For custom generic classes, we could add more specific validation here
  }

  /// Validate that a value being added to a List&lt;T&gt; matches type T
  void _validateListElementType(
    String fieldName,
    Object? value,
    RuntimeType elementType,
  ) {
    if (fieldName == 'add' || fieldName == 'insert' || fieldName == 'addAll') {
      // These operations should validate the element type
      if (fieldName == 'addAll' && value is List) {
        // Validate all elements in the list
        for (int i = 0; i < value.length; i++) {
          if (!_isValueCompatibleWithType(value[i], elementType)) {
            throw D4rtTypeError(
              "Type error: Cannot add element of type '${_getValueTypeName(value[i])}' at index $i to List<${elementType.name}>",
            );
          }
        }
      } else if (fieldName == 'add' || fieldName == 'insert') {
        // Validate single element
        if (!_isValueCompatibleWithType(value, elementType)) {
          throw D4rtTypeError(
            "Type error: Cannot add element of type '${_getValueTypeName(value)}' to List<${elementType.name}>",
          );
        }
      }
    }
  }

  /// Validate Map&lt;K,V&gt; key and value types
  void _validateMapTypes(
    String fieldName,
    Object? value,
    RuntimeType keyType,
    RuntimeType valueType,
  ) {
    if (fieldName == 'putIfAbsent' || fieldName == 'addAll') {
      if (value is Map) {
        for (final entry in value.entries) {
          if (!_isValueCompatibleWithType(entry.key, keyType)) {
            throw D4rtTypeError(
              "Type error: Cannot add key of type '${_getValueTypeName(entry.key)}' to Map<${keyType.name}, ${valueType.name}>",
            );
          }
          if (!_isValueCompatibleWithType(entry.value, valueType)) {
            throw D4rtTypeError(
              "Type error: Cannot add value of type '${_getValueTypeName(entry.value)}' to Map<${keyType.name}, ${valueType.name}>",
            );
          }
        }
      }
    }
  }

  /// Validate Set&lt;T&gt; element type
  void _validateSetElementType(
    String fieldName,
    Object? value,
    RuntimeType elementType,
  ) {
    if (fieldName == 'add' || fieldName == 'addAll') {
      if (fieldName == 'addAll' && value is Iterable) {
        for (final element in value) {
          if (!_isValueCompatibleWithType(element, elementType)) {
            throw D4rtTypeError(
              "Type error: Cannot add element of type '${_getValueTypeName(element)}' to Set<${elementType.name}>",
            );
          }
        }
      } else if (fieldName == 'add') {
        if (!_isValueCompatibleWithType(value, elementType)) {
          throw D4rtTypeError(
            "Type error: Cannot add element of type '${_getValueTypeName(value)}' to Set<${elementType.name}>",
          );
        }
      }
    }
  }

  /// The interpreter's own description of this instance, used when the script
  /// declares no `toString` and whenever dispatching to one is not safe.
  String get _diagnosticString {
    if (typeArguments != null && typeArguments!.isNotEmpty) {
      final typeArgsStr = typeArguments!.map((t) => t.name).join(', ');
      return '<instance of ${klass.name}<$typeArgsStr>>';
    }
    return '<instance of ${klass.name}>';
  }

  /// What `Object` itself answers for [name] on this instance, or null when
  /// [name] is not one of `Object`'s members that can be asked of an instance
  /// by name.
  ///
  /// The answers every class inherits and a script class need not declare:
  /// `toString` renders as `'$this'` does for a class with no override
  /// ([_diagnosticString], never re-dispatching to a script `toString`, so
  /// `super.toString()` inside an override cannot recurse into it);
  /// `noSuchMethod` raises a catchable `NoSuchMethodError`, which is what
  /// `super.noSuchMethod(invocation)` inside an override means; `hashCode` and
  /// `runtimeType` are the values [get] answers.
  Object? objectMember(String name) {
    switch (name) {
      case 'toString':
        return NativeFunction(
          // ghissues77: with a native shape (a collection base's receiver
          // proxy, a bridged map or iterable super-object) the shape's own
          // string, as interpolation answers. A script call to `toString()`
          // itself answers the VM default spelling (`Instance of 'B'`).
          (v, positionalArgs, namedArgs, typeArgs) => _guestDefaultString,
          arity: 0,
          name: 'toString',
        );
      case 'noSuchMethod':
        return NativeFunction(
          (v, positionalArgs, namedArgs, typeArgs) {
            final invocation = positionalArgs.isEmpty
                ? null
                : positionalArgs.first;
            final member = invocation is Invocation
                ? _symbolText(invocation.memberName)
                : '?';
            throw D4rtNoSuchMethodError(
              "Instance of '${klass.name}' has no member named '$member'.",
            );
          },
          arity: 1,
          name: 'noSuchMethod',
        );
      case 'hashCode':
        return hashCode;
      case 'runtimeType':
        return runtimeTypeValue;
    }
    return null;
  }

  /// The text of [symbol] — `#foo` gives `foo` — without `dart:mirrors`.
  static String _symbolText(Symbol symbol) {
    final text = symbol.toString();
    final match = RegExp(r'^Symbol\("(.*)"\)$').firstMatch(text);
    return match?.group(1) ?? text;
  }

  /// Dispatches to the script's `toString()` when there is one, and falls back
  /// to [_diagnosticString] otherwise.
  ///
  /// SCD72 wrote the mechanism here; SCE116 moved it to
  /// [renderInterpretedToString] so the enum and extension-type siblings in
  /// this file could use it rather than carry a third and fourth copy. The
  /// reasoning — why it never throws for anything a script can do, and why two
  /// VM errors are the exception — lives on that function.
  @override
  String toString() => renderInterpretedToString(
    target: this,
    method: klass.findInstanceMethod('toString'),
    visitor: klass.declaringVisitor ?? D4.activeVisitor,
    fallback: () => _defaultString,
  );

  /// Non-throwing check: does this instance declare an instance member
  /// (field, getter, or method) named [name]?
  ///
  /// Used by [InterpreterVisitor.visitSimpleIdentifier] so an instance member
  /// can shadow a bridged top-level / library declaration of the same name —
  /// Active field names currently being lazily initialized on this instance
  /// (after hot reload added new instance fields), used to detect cyclic
  /// initializers and throw [StackOverflowError].
  Set<String>? _initializingFields;

  /// Flushes fast-slot values into `_fields` when the instance's class has
  /// been reloaded to a new generation (`_slotKlass != klass`), so pre-reload
  /// field values remain visible after reload.
  void _flushStaleFastSlots(InterpretedClass k) {
    final prevKlass = _slotKlass;
    final prevSlots = _slotValues;
    if (prevKlass != null && prevSlots != null && !identical(prevKlass, k)) {
      final prevNames = prevKlass.fastFieldNames;
      final fieldsMap = _fields;
      for (var i = 0; i < prevNames.length; i++) {
        fieldsMap[prevNames[i]] = prevSlots[i];
      }
      _slotKlass = null;
      _slotValues = null;
    }
  }

  /// Searches [startClass], its mixins, and its superclass chain for an
  /// instance field declaration named [fieldName].
  static ({
    InterpretedClass declClass,
    SFieldDeclaration fieldDecl,
    SVariableDeclaration variable,
  })?
  _findInstanceFieldDeclaration(InterpretedClass startClass, String fieldName) {
    InterpretedClass? current = startClass;
    while (current != null) {
      for (final fieldDecl in current.fieldDeclarations) {
        if (fieldDecl.isStatic) continue;
        for (final variable
            in fieldDecl.fields?.variables ?? const <SVariableDeclaration>[]) {
          if (variable.name?.name == fieldName) {
            return (
              declClass: current,
              fieldDecl: fieldDecl,
              variable: variable,
            );
          }
        }
      }
      for (final mixin in current.mixins.reversed) {
        for (final fieldDecl in mixin.fieldDeclarations) {
          if (fieldDecl.isStatic) continue;
          for (final variable
              in fieldDecl.fields?.variables ??
                  const <SVariableDeclaration>[]) {
            if (variable.name?.name == fieldName) {
              return (
                declClass: mixin,
                fieldDecl: fieldDecl,
                variable: variable,
              );
            }
          }
        }
      }
      current = current.superclass;
    }
    return null;
  }

  /// Validates that an existing field value still satisfies the field's
  /// declared type after a hot reload changed the field's type (e.g.
  /// `existing_field_changes_type_no_initializer`).
  ///
  /// When this instance was created under an older class object than the
  /// one it now dispatches through (its class was republished by a reload
  /// since creation), the full structural check runs — generic applied
  /// types (`List<A>`), function typedefs, and subtype relations the
  /// hierarchy change may have broken (`B` no longer extends `A`). An
  /// instance still dispatching through its creation class version keeps
  /// the narrower primitive check below, exactly as before.
  void _checkReloadedFieldType(
    InterpretedClass k,
    String name,
    Object? value, [
    InterpreterVisitor? visitor,
  ]) {
    final found = _findInstanceFieldDeclaration(k, name);
    if (found == null) return;
    final typeAnnotation = found.fieldDecl.fields?.type;
    if (typeAnnotation != null &&
        visitor != null &&
        !identical(_classObject, k)) {
      // Bind the current class's type parameters to this instance's written
      // type arguments so a generic field's annotation (`List<T>`, a typedef
      // over `T`, ...) is checked against the instantiated type rather than
      // the raw declaration environment where `T` resolves to `dynamic`.
      Environment fieldEnv = found.declClass.classDefinitionEnvironment;
      final typeArgs = typeArguments;
      final typeParams = k.typeParameterNames;
      if (typeArgs != null && typeArgs.isNotEmpty) {
        final bound = Environment(enclosing: fieldEnv);
        for (var i = 0; i < typeParams.length && i < typeArgs.length; i++) {
          bound.define(typeParams[i], typeArgs[i]);
        }
        fieldEnv = bound;
      }
      final message = visitor.typeMismatchForReloadedRead(
        typeAnnotation,
        value,
        fieldEnv,
      );
      if (message != null) throw D4rtTypeError("$message of '$name'");
      return;
    }
    if (typeAnnotation is! SNamedType) return;
    final typeName = typeAnnotation.name?.name;
    if (typeName == null ||
        typeName == 'dynamic' ||
        typeName == 'Object' ||
        typeName == 'void') {
      return;
    }
    if (value == null) {
      if (!typeAnnotation.isNullable) {
        throw D4rtTypeError(
          "type 'Null' is not a subtype of type '$typeName' of '$name'",
        );
      }
      return;
    }
    // Check primitive / common Dart types directly, then environment lookup.
    final resolved = found.declClass.classDefinitionEnvironment.lookup(
      typeName,
    );
    if (resolved is RuntimeType) {
      if (!_isValueCompatibleWithType(value, resolved)) {
        throw D4rtTypeError(
          "type '${_getValueTypeName(value)}' is not a subtype of type '$typeName' of '$name'",
        );
      }
    }
  }

  /// Lazily evaluates the initializer of an instance field added by hot reload
  /// on an existing pre-reload instance, matching Dart VM P2.4 semantics.
  (bool, Object?) _tryLazyInitReloadedField(
    InterpretedClass k,
    String name,
    InterpreterVisitor visitor,
  ) {
    final found = _findInstanceFieldDeclaration(k, name);
    if (found == null) return (false, null);

    final declClass = found.declClass;
    final fieldDecl = found.fieldDecl;
    final variable = found.variable;
    final isLate = fieldDecl.fields?.isLate ?? false;
    final isFinal = fieldDecl.fields?.isFinal ?? false;
    final declaredDouble = ResolvedBinding.declaresDouble(
      fieldDecl.fields?.type,
    );

    // Build evaluation environment rooted in the declaring class's own scope
    // (including its static members and this instance's type arguments).
    final fieldInitEnv = Environment(
      enclosing: declClass.classDefinitionEnvironment,
    );
    declClass.staticCells.forEach((sName, cell) {
      fieldInitEnv.defineCell(sName, cell);
    });
    declClass.staticFields.forEach((sName, sVal) {
      if (!fieldInitEnv.isDefinedLocally(sName)) {
        fieldInitEnv.define(sName, sVal);
      }
    });
    declClass.staticGetters.forEach((sName, sGetter) {
      if (!fieldInitEnv.isDefinedLocally(sName)) {
        fieldInitEnv.define(sName, sGetter);
      }
    });
    declClass.staticMethods.forEach((sName, sMethod) {
      if (!fieldInitEnv.isDefinedLocally(sName)) {
        fieldInitEnv.define(sName, sMethod);
      }
    });

    final effectiveTypeArgs = typeArguments ?? const <RuntimeType>[];
    for (var i = 0; i < declClass.typeParameterNames.length; i++) {
      final paramName = declClass.typeParameterNames[i];
      final selfIndex = k.typeParameterNames.indexOf(paramName);
      final RuntimeType resolved =
          (selfIndex >= 0 && selfIndex < effectiveTypeArgs.length)
          ? effectiveTypeArgs[selfIndex]
          : TypeParameter(
              paramName,
              bound: declClass.typeParameterBounds[paramName],
            );
      fieldInitEnv.define(paramName, resolved);
    }

    if (isLate) {
      fieldInitEnv.define('this', this);
      final initExpr = variable.initializer;
      final lateVar = LateVariable(
        name,
        initExpr == null
            ? null
            : () {
                final savedEnv = visitor.environment;
                try {
                  visitor.environment = fieldInitEnv;
                  return initExpr.accept<Object?>(visitor);
                } finally {
                  visitor.environment = savedEnv;
                }
              },
        isFinal: isFinal,
        declaredDouble: declaredDouble,
      );
      _fields[name] = lateVar;
      return (true, lateVar.value);
    }

    final initExpr = variable.initializer;
    if (initExpr == null) {
      _fields[name] = null;
      return (true, null);
    }

    final active = _initializingFields ??= <String>{};
    if (!active.add(name)) {
      throw StackOverflowError();
    }
    final savedEnv = visitor.environment;
    try {
      visitor.environment = fieldInitEnv;
      final rawValue = initExpr.accept<Object?>(visitor);
      final coerced = ResolvedBinding.fieldValue(
        fieldDecl.fields?.type,
        rawValue,
      );
      _fields[name] = coerced;
      return (true, coerced);
    } finally {
      visitor.environment = savedEnv;
      active.remove(name);
    }
  }

  /// Dart's resolution order is locals → instance members → library. Walks the
  /// mixin/superclass chains (via [InterpretedClass.findInstanceGetter] /
  /// [InterpretedClass.findInstanceMethod]); deliberately ignores statics and
  /// the universal `Object` members so it only reports genuine instance state.
  bool hasInstanceMember(String name) {
    final k = klass;
    if (identical(_slotKlass, k) && k.fastFieldSlotOf(name) != null) {
      return true;
    }
    if (_fieldsRaw != null && _fieldsRaw!.containsKey(name)) return true;
    if (k.classCell != null &&
        k.classCell!.version > 0 &&
        k.getInstanceFieldNames().contains(name)) {
      return true;
    }
    if (klass.findInstanceGetter(name) != null) return true;
    if (klass.findInstanceMethod(name) != null) return true;
    return false;
  }

  // Get: Field -> Getter -> Method (now includes inheritance)
  @override
  Object? get(String name, {InterpreterVisitor? visitor}) =>
      _get(name, visitor, answerMissWithNoSuchMethod: true);

  /// [get] for an explicit property read `x.name`: a static member is not
  /// reachable through an instance in Dart (ghissues77; Slang's
  /// `static get currentLocale => instance.currentLocale`, whose instance
  /// `currentLocale` is inherited, read the static itself).
  Object? getForAccess(String name, {required InterpreterVisitor visitor}) =>
      _get(
        name,
        visitor,
        answerMissWithNoSuchMethod: true,
        includeStatics: false,
      );

  /// [get] for the callee of a method invocation `x.name(...)`.
  ///
  /// Resolves exactly what [get] resolves, with [visitor] supplied so the
  /// bridged-superclass lookup can walk the bridge's registered supertypes
  /// (SCF19). The one difference is a miss: [get] answers a missing name by
  /// calling `noSuchMethod` with a GETTER `Invocation`, which is right for a
  /// property read and wrong here — a call `x.name(a)` must reach
  /// `noSuchMethod` as `Invocation.method` with its arguments, and the
  /// invocation site builds that itself. So a miss throws, as [get] does
  /// without a visitor.
  Object? getForInvocation(
    String name, {
    required InterpreterVisitor visitor,
  }) => _get(
    name,
    visitor,
    answerMissWithNoSuchMethod: false,
    includeStatics: false,
  );

  /// ghissues77: [includeStatics] false for an explicit `x.name(...)` - a
  /// static member is not reachable through an instance in Dart, so the call
  /// goes to an instance member or an extension (Slang's
  /// `static setLocale(...) => instance.setLocale(...)`, whose instance
  /// `setLocale` is an extension method, called the static itself).
  static bool _hasBridgedSuperInChain(InterpretedClass? k) {
    InterpretedClass? walk = k;
    while (walk != null) {
      if (walk.bridgedSuperclass != null) return true;
      walk = walk.superclass;
    }
    return false;
  }

  Object? _get(
    String name,
    InterpreterVisitor? visitor, {
    required bool answerMissWithNoSuchMethod,
    bool includeStatics = true,
  }) {
    if (Logger.isDebug) {
      Logger.debug(
        "[Instance.get] Looking for '$name' on instance $hashCode of '${klass.name}'. Fields: ${_fields.keys}",
      );
    }

    // Handle Object properties that all objects have (honoring user overrides)
    if (name == 'runtimeType') {
      final overrideGetter = klass.findInstanceGetter('runtimeType');
      if (overrideGetter != null && !overrideGetter.isAbstract && visitor != null) {
        try {
          return overrideGetter.bind(this).call(visitor, const [], const {});
        } on ReturnException catch (e) {
          return e.value;
        }
      }
      return runtimeTypeValue;
    }
    if (name == 'hashCode') return hashCode;

    // Fast slot hit when this instance already uses array-backed slots.
    final k = klass;
    if (identical(_slotKlass, k)) {
      final slot = k.fastFieldSlotOf(name);
      if (slot != null) {
        final slotValue = _slotValues![slot];
        // Slots were established under the current class version, but this
        // instance may predate a reload that changed the field's declared
        // type — the map path below re-validates, so the slot path must too.
        if (!identical(_classObject, k)) {
          _checkReloadedFieldType(k, name, slotValue, visitor);
        }
        return slotValue;
      }
    } else if (_slotKlass != null) {
      _flushStaleFastSlots(k);
    }

    // Single-probe field lookup (avoids 3× redundant `_fields.containsKey` probes
    // and only checks getter-override when the class actually declares getters).
    final fieldValue = _fields[name];
    if (fieldValue != null || _fields.containsKey(name)) {
      final overridden =
          k.getters.isNotEmpty &&
          k.getters.containsKey(name) &&
          !k.declaresInstanceField(name);
      if (!overridden) {
        // A field REMOVED by a hot reload (this instance predates the
        // reload, and the current class hierarchy no longer declares the
        // field) is gone: fall through to the miss path so the read throws
        // NoSuchMethodError instead of resurrecting the stale slot
        // (`change_instance_format2`). Instances still dispatching through
        // their creation class keep their fields, as before.
        final removedByReload =
            !identical(_classObject, k) &&
            _findInstanceFieldDeclaration(k, name) == null;
        if (!removedByReload) {
          if (fieldValue is LateVariable) {
            if (Logger.isDebug) {
              Logger.debug(
                "[Instance.get] Found late field '$name', accessing value...",
              );
            }
            final val = fieldValue.value;
            if (k.classCell != null && k.classCell!.version > 0) {
              _checkReloadedFieldType(k, name, val, visitor);
            }
            return val;
          }
          if (k.classCell != null && k.classCell!.version > 0) {
            _checkReloadedFieldType(k, name, fieldValue, visitor);
          }
          if (Logger.isDebug) {
            Logger.debug(
              "[Instance.get] Found field '$name' with value: $fieldValue",
            );
          }
          return fieldValue;
        }
      }
    } else if (visitor != null &&
        !(k.getters.isNotEmpty &&
            k.getters.containsKey(name) &&
            !k.declaresInstanceField(name))) {
      // P2.4: lazily initialize an instance field added by hot reload on a
      // pre-reload instance on first read (with cycle detection).
      final (initialized, value) = _tryLazyInitReloadedField(k, name, visitor);
      if (initialized) {
        return value;
      }
    }

    if (Logger.isDebug) {
      Logger.debug(
        "[Instance.get] Field '$name' not found in instance fields. Checking getters/methods...",
      );
    }

    // Check instance members (getter/method) in the current class and superclasses
    InterpretedClass? currentClass = klass;
    while (currentClass != null) {
      final getter = currentClass.findInstanceGetter(name);
      // ghissues46: an abstract member of a class with a non-trivial
      // noSuchMethod is a forwarder to it, so it is answered as a miss.
      if (getter != null && !_forwardsToNoSuchMethod(getter)) {
        if (visitor != null) {
          return getter.bind(this).call(visitor, [], {});
        } else {
          return getter.bind(this); // Bind to the *original* instance ('this')
        }
      }

      if (includeStatics &&
          (currentClass.staticCells.containsKey(name) ||
              currentClass.staticFields.containsKey(name))) {
        final staticField = currentClass.getStaticField(name);
        if (staticField != null) {
          return staticField;
        }
      }

      final staticGetter = includeStatics
          ? currentClass.findStaticGetter(name)
          : null;
      if (staticGetter != null) {
        if (visitor != null) {
          return staticGetter.bind(this).call(visitor, [], {});
        } else {
          return staticGetter.bind(
            this,
          ); // Bind to the *original* instance ('this')
        }
      }

      final staticMethod = includeStatics
          ? currentClass.findStaticMethod(name)
          : null;
      if (staticMethod != null) {
        return staticMethod.bind(this);
      }

      final method = currentClass.findInstanceMethod(name);
      if (method != null && !_forwardsToNoSuchMethod(method)) {
        // Fresh tear-off per access, as the VM does: two evaluations of
        // `obj.method` are `==` (same receiver + same declaration, see
        // InterpretedFunction.==) but NOT identical. The cached binding
        // (bindMethodCached) is kept only for immediate-call fast paths
        // where the returned object's identity is unobservable.
        return method.bind(this); // Bound to the *original* 'this'
      }

      // Bug-45 (narrowed): widget access on State<T> subclass instances
      // returns the parent StatefulWidget InterpretedInstance directly,
      // bypassing bridged-State adapter dispatch. Only fires on the
      // outermost iteration (when currentClass == klass) so an explicit
      // `super.widget` walk doesn't pick this up unintentionally.
      if (name == 'widget' &&
          currentClass == klass &&
          interpretedStatefulWidget != null) {
        return interpretedStatefulWidget;
      }

      // Check bridged superclass at this level before moving up.
      // RC-6: Use nativeProxy as fallback when bridgedSuperObject is null.
      // This supports abstract class adapters (like _InterpretedState for State).
      if (currentClass.bridgedSuperclass != null) {
        // C14: getters may additionally fall back to `nativeStateProxy` so
        // read-only State members (`context`, `mounted`) on plain interpreted
        // State subclasses (no nativeProxy by Bug-45 design) still resolve
        // through the proxy's real `_element`. Methods deliberately exclude
        // it to preserve Bug-45 — `setState` etc. on plain States must keep
        // routing to the RC-9 no-op fallback below, not back through Flutter.
        final nativeTarget = bridgedSuperObject ?? nativeProxy;
        final getterTarget = nativeTarget ?? nativeStateProxy;
        if (getterTarget != null || nativeTarget != null) {
          final bridgedSuper = currentClass.bridgedSuperclass!;

          // RC-6b: For 'widget' access on State subclasses with nativeProxy,
          // check if the proxy has an 'interpretedWidget' getter that returns
          // the original InterpretedInstance of the widget class.
          if (name == 'widget' &&
              bridgedSuperObject == null &&
              nativeProxy != null) {
            try {
              final dynamic proxy = nativeProxy;
              // Duck-type check for InterpretedStateProxy.interpretedWidget
              final interpretedWidget = proxy.interpretedWidget;
              if (interpretedWidget is InterpretedInstance) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[Instance.get] Using interpretedWidget from nativeProxy for '$name' access.",
                  );
                }
                return interpretedWidget;
              }
            } catch (_) {
              // nativeProxy doesn't have interpretedWidget, fall through to normal handling
            }
          }

          // SCF39: Dart sets `Error.stackTrace` on the first throw; the
          // native super-object was never thrown, so answer the record.
          if (name == 'stackTrace' && getterTarget is Error) {
            return getterTarget.stackTrace ?? thrownStackTrace;
          }

          // Try getter first — getters may use `nativeStateProxy` as
          // fallback target (C14), methods may not.
          final getterAdapter = bridgedSuper.findReachableGetterAdapter(
            name,
            visitor,
          );
          if (getterAdapter != null && getterTarget != null) {
            if (Logger.isDebug) {
              Logger.debug(
                "[Instance.get] Found getter '$name' in bridged superclass '${bridgedSuper.name}' at level '${currentClass.name}'. Calling adapter.",
              );
            }
            try {
              final result = getterAdapter(visitor, getterTarget);

              // Check if result is a native enum that has been bridged
              if (result != null && visitor != null) {
                final bridgedEnumValue = visitor.environment
                    .getBridgedEnumValue(result);
                if (bridgedEnumValue != null) {
                  return bridgedEnumValue;
                }
              }

              return result;
            } catch (e, s) {
              Logger.error(
                "Native exception during bridged superclass getter '$name': $e\n$s",
              );
              throw RuntimeD4rtException(
                "Native error in bridged superclass getter '$name': $e",
                originalException: e,
                originalStackTrace: s,
              );
            }
          }

          // Methods require the strict `nativeTarget` (no nativeStateProxy
          // fallback) — see Bug-45.
          if (nativeTarget != null) {
            // Try target-level method interceptor (e.g. Listenable listener
            // identity tracking) before the bridged superclass method table.
            final methodAdapter =
                D4.findTargetMethodInterceptor(name, nativeTarget) ??
                bridgedSuper.findReachableMethodAdapter(name, visitor);
            // SCF39: a native `toString` that is `Object`'s default names the
            // native class; the interpreted class answers its own default.
            if (name == 'toString' &&
                methodAdapter != null &&
                defaultToStringOver(nativeTarget) != null) {
              return objectMember('toString');
            }
            if (methodAdapter != null) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[Instance.get] Found method '$name' in bridged superclass '${bridgedSuper.name}' at level '${currentClass.name}'. Returning bound callable.",
                );
              }
              return BridgedSuperMethodCallable(
                nativeTarget,
                methodAdapter,
                name,
                bridgedSuper.name,
              );
            }

            // RC-5: Check supplementary method adapters for unbridged methods.
            // Methods like ChangeNotifier.notifyListeners() are @protected and
            // not included in the generated bridge. Supplementary adapters
            // registered via D4.registerSupplementaryMethod() fill this gap.
            final supplementaryAdapter = D4.findSupplementaryMethod(
              bridgedSuper.name,
              name,
            );
            if (supplementaryAdapter != null) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[Instance.get] Found supplementary method '$name' for bridged superclass '${bridgedSuper.name}'.",
                );
              }
              return BridgedSuperMethodCallable(
                nativeTarget,
                supplementaryAdapter,
                name,
                bridgedSuper.name,
              );
            }
          }
        } // end if (getterTarget != null || nativeTarget != null)
      } // end if (bridgedSuperclass != null)

      // Move up to the superclass
      currentClass = currentClass.superclass;
    }

    // Check mixins (both interpreted and bridged) - reverse order for correct precedence
    // (Last applied mixin wins in case of conflicts)

    // Check interpreted mixins (in reverse order)
    for (int i = klass.mixins.length - 1; i >= 0; i--) {
      final mixin = klass.mixins[i];

      final getter = mixin.findInstanceGetter(name);
      if (getter != null) {
        if (visitor != null) {
          return getter.bind(this).call(visitor, [], {});
        } else {
          return getter.bind(this);
        }
      }

      final method = mixin.findInstanceMethod(name);
      if (method != null) {
        // Fresh tear-off per access — see the findInstanceMethod site above.
        return method.bind(this);
      }
    }

    // Check bridged mixins (in reverse order)
    for (int i = klass.bridgedMixins.length - 1; i >= 0; i--) {
      final bridgedMixin = klass.bridgedMixins[i];

      // C10: For bridged mixins backed by native Flutter mixins (e.g.
      // RestorationMixin), the adapter expects a real instance of the
      // mixin type. When a native State proxy mixes the bridged mixin in
      // (see d4rt_runtime_registrations.dart), the proxy is registered on
      // `nativeProxy` and is the correct target. Fall back to
      // `bridgedSuperObject`, then to `this` for purely-interpreted use.
      // ghissues77: a bridged mixin marked with a receiver proxy
      // (`IterableMixin`, `ListMixin`, ...) runs on that proxy, created once
      // and kept as the instance's native object.
      final mixinTarget =
          nativeProxy ??
          bridgedSuperObject ??
          (visitor == null
              ? null
              : D4.receiverProxyFor(bridgedMixin.name, this, visitor)) ??
          this;

      // Try getter first
      final getterAdapter = bridgedMixin.findInstanceGetterAdapter(name);
      if (getterAdapter != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[Instance.get] Found getter '$name' in bridged mixin '${bridgedMixin.name}'. Calling adapter directly.",
          );
        }
        try {
          // For bridged mixins, call the getter directly and return the value
          return getterAdapter(visitor, mixinTarget);
        } on ArgumentD4rtException catch (e) {
          // Cluster B: When a script class is `extends BridgedClass with
          // BridgedMixin`, the native proxy registered on `nativeProxy`
          // (e.g. _InterpretedRenderBox) is built ahead of time by the
          // proxy factory in d4rt_runtime_registrations.dart and only
          // mixes-in a fixed whitelist (ContainerRenderObjectMixin,
          // SlottedContainerRenderObjectMixin, …). Bridged mixins outside
          // that whitelist (e.g. RelayoutWhenSystemFontsChangeMixin,
          // RenderBoxContainerDefaultsMixin via mixin chains) are NOT
          // applied to the proxy. The bridge generator emits inherited
          // member adapters (constraints, parentData, …) on every mixin's
          // bridge with a strict `validateTarget<MixinType>` cast, which
          // fails for our proxy.
          //
          // The mixin's `constraints` adapter is just an inherited delegate
          // for `RenderObject.constraints`; an adapter on the bridged
          // SUPERCLASS (e.g. RenderBox) reads the same field and accepts
          // the proxy. Fall through to the bridged-super chain below to
          // resolve via the superclass's adapter. If no super adapter
          // matches either, we drop to the noSuchMethod / RC-9 fallbacks.
          if (Logger.isDebug) {
            Logger.debug(
              "[Instance.get] Bridged mixin '${bridgedMixin.name}' getter '$name' rejected target "
              "${mixinTarget.runtimeType} (${e.message}). Falling through to bridged-super walk.",
            );
          }
          // Continue to next mixin; if all mixins reject, the post-loop
          // bridged-super fallback below handles the lookup.
          continue;
        } catch (e, s) {
          Logger.error(
            "Native exception during bridged mixin getter '$name': $e\n$s",
          );
          throw RuntimeD4rtException(
            "Native error in bridged mixin getter '$name': $e",
            originalException: e,
            originalStackTrace: s,
          );
        }
      }

      // Try method next
      final methodAdapter = bridgedMixin.findInstanceMethodAdapter(name);
      if (methodAdapter != null) {
        // GEN-128 (generic mixin-inherited-method fix): when the bridged
        // mixin's adapter would receive the InterpretedInstance itself
        // (because no native proxy / bridged-super object is available)
        // AND no interface proxy can be materialised for this bridged
        // mixin, the adapter cannot validate the target — it would
        // throw `ArgumentD4rtException` at call time. Skip the bridged
        // mixin so the post-loop bridged-super walk + RC-9 fallback
        // handles the lookup instead. Typical case: an interpreted
        // `State<T>` subclass mixing in `AutomaticKeepAliveClientMixin`
        // calls `setState(...)` — `setState` is inherited from `State`,
        // not defined by the mixin, so the call must route through the
        // State's `nativeStateProxy` (RC-9 → BridgedSuperMethodCallable)
        // rather than the mixin adapter. Mirrors tom_d4rt.
        //
        // Cluster J #29: the skip used to fire unconditionally when no
        // proxy was available. For purely script-side bridged mixins
        // (e.g. `class Calculator with TestMixin` where TestMixin is
        // registered as a `BridgedClass` with `canBeUsedAsMixin: true`)
        // there IS no bridged-super walk to fall through to — the mixin
        // adapter is the only resolution. Only skip when there's
        // actually a downstream bridged-super path; otherwise call the
        // adapter and let it succeed (TestMixin-style adapters that
        // don't validate the target) or surface a `Native error`.
        if (identical(mixinTarget, this) &&
            (visitor == null ||
                D4.tryCreateInterfaceProxyByName(
                      bridgedMixin.name,
                      this,
                      visitor,
                    ) ==
                    null) &&
            _hasBridgedSuperInChain(klass)) {
          if (Logger.isDebug) {
            Logger.debug(
              "[Instance.get] Skipping bridged mixin '${bridgedMixin.name}' "
              "method '$name' — no native target and no interface proxy "
              "available; falling through to bridged-super walk.",
            );
          }
          continue;
        }
        if (Logger.isDebug) {
          Logger.debug(
            "[Instance.get] Found method '$name' in bridged mixin '${bridgedMixin.name}'. Creating bound callable.",
          );
        }
        // Return a callable that binds the method to the appropriate target
        return BridgedMixinMethodCallable(
          this,
          methodAdapter,
          name,
          bridgedMixin.name,
          target: mixinTarget,
        );
      }
    }

    // SDK mixin helpers: an applied SDK mixin (ListMixin & co.) natively
    // provides its contract's concrete helpers, which the stub bridges
    // deliberately do not declare. Synthesize them from the instance's own
    // members (see SdkMixinHelpers) so `extends`/`with` classes are callable,
    // not just loadable. Real lookups (interpreted members, bridged adapters)
    // ran above and keep precedence; an extension with the same name loses to
    // the mixin member here, matching Dart member-vs-extension precedence.
    // noSuchMethod below still fires only for genuinely missing members.
    if (visitor != null) {
      final helper = SdkMixinHelpers.resolve(this, klass, name, visitor);
      if (helper != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[Instance.get] Resolved '$name' via SDK mixin helper for '${klass.name}'.",
          );
        }
        return helper;
      }
    }

    // SCF24: `Object`'s own `toString` and `noSuchMethod`, which every object
    // inherits. Reached only when nothing above answered — no script member of
    // that name in the class, its mixins or its interpreted supers, and no
    // bridged super that declares one; each of those is looked up first and
    // wins. It precedes the `noSuchMethod` consultation below because in Dart
    // an inherited member is found before `noSuchMethod` is asked.
    if (name == 'toString' || name == 'noSuchMethod') {
      return objectMember(name);
    }

    // Check for noSuchMethod before throwing an error. ghissues46: a
    // bridged superclass's or mixin's noSuchMethod answers too.
    if (answerMissWithNoSuchMethod && visitor != null) {
      final answer = invokeNoSuchMethod(
        visitor,
        Invocation.getter(Symbol(name)),
      );
      if (!identical(answer, noNoSuchMethod)) return answer;
    }

    // RC-9: last-chance fallback for bridged-super members when there is
    // no native target (typical for plain widgets / plain `_InterpretedState`).
    // If a bridged superclass in the chain exposes a method/getter adapter
    // for this name, return a no-target stand-in instead of throwing:
    //   - method  → a NativeFunction that invokes any Callable argument (so
    //               `setState(() { _x = 1; })` still runs the script's
    //               callback and updates script state, even though the
    //               Flutter rebuild won't actually be scheduled) and then
    //               returns null.
    //   - getter  → null (the script may guard on null anyway; this matches
    //               the "no native value available" semantics).
    // This mirrors the cluster-3 `super.<method>()` no-op treatment landed
    // in [5c0c5939] but for direct (unprefixed) access.
    {
      InterpretedClass? walkClass = klass;
      while (walkClass != null) {
        final bridgedSuper = walkClass.bridgedSuperclass;
        if (bridgedSuper != null) {
          final methodAdapter = bridgedSuper.findReachableMethodAdapter(
            name,
            visitor,
          );
          if (methodAdapter != null) {
            // GEN-112 — when an interpreted `State<T>` subclass owns a
            // native `_InterpretedState` proxy (stored on
            // `nativeStateProxy`), dispatch the bridged-super method
            // through that proxy so `setState`, `initState`, etc. fire
            // on the real Flutter element. The original Bug-45
            // narrowing left this slot a no-op to dodge cascading
            // rebuild loops; the scheduler-phase guard in
            // `StateUserBridge.overrideMethodSetState` (defers mid-
            // frame setStates via `addPostFrameCallback`) plus the
            // proxy's own `_lifecycleInProgress` re-entrancy guard
            // already handle that hazard. Mirror of `tom_d4rt`.
            if (nativeStateProxy != null) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[Instance.get] GEN-112: routing '${bridgedSuper.name}.$name' through nativeStateProxy ${nativeStateProxy.runtimeType}.",
                );
              }
              return BridgedSuperMethodCallable(
                nativeStateProxy!,
                methodAdapter,
                name,
                bridgedSuper.name,
              );
            }
            // ghissues25: a receiver proxy stands in as the native object.
            final receiver = nativeReceiverFor(bridgedSuper.name, visitor);
            if (receiver != null) {
              return BridgedSuperMethodCallable(
                receiver,
                methodAdapter,
                name,
                bridgedSuper.name,
              );
            }
            // ghissues31: no native object to run the inherited method on.
            throw noReceiverError(bridgedSuper.name, name);
          }
          final getterAdapter = bridgedSuper.findReachableGetterAdapter(
            name,
            visitor,
          );
          if (getterAdapter != null) {
            // Cluster B: When a bridged-mixin's getter adapter rejected the
            // native proxy via `validateTarget` (because the proxy doesn't
            // mix-in that mixin), the mixin loop above falls through to
            // here with `nativeProxy` still set. The same-named getter on
            // the bridged superclass typically accepts the proxy (its
            // `validateTarget<BridgedSuper>` succeeds because the proxy
            // extends the bridged super by construction), so call it
            // directly. Only return null when there really is no native
            // target available (the original RC-9 semantics for plain
            // interpreted widgets / States).
            final nativeTarget = nativeReceiverFor(bridgedSuper.name, visitor);
            if (nativeTarget != null) {
              try {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[Instance.get] RC-9b: calling bridged-super '${bridgedSuper.name}.$name' getter with nativeTarget ${nativeTarget.runtimeType}.",
                  );
                }
                return getterAdapter(visitor, nativeTarget);
              } on ArgumentD4rtException catch (e) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[Instance.get] RC-9b: bridged-super '${bridgedSuper.name}.$name' adapter rejected nativeTarget: ${e.message}. Walking up.",
                  );
                }
                // Continue walking up the bridged-super chain.
              } catch (e, s) {
                Logger.error(
                  "Native exception during bridged super getter '$name' (RC-9b): $e\n$s",
                );
                throw RuntimeD4rtException(
                  "Native error in bridged super getter '$name': $e",
                  originalException: e,
                  originalStackTrace: s,
                );
              }
            } else {
              // ghissues31: no native object to run the inherited getter on.
              throw noReceiverError(bridgedSuper.name, name);
            }
          }
        }
        walkClass = walkClass.superclass;
      }
    }

    // If not found anywhere in the hierarchy or bridge
    if (klass.classCell != null && klass.classCell!.version > 0) {
      final bucket =
          klass.classCell!.deletedMemberBuckets[name] ??
          (answerMissWithNoSuchMethod ? '@getters' : '@methods');
      throw UndefinedMemberD4rtException(
        "Undefined property '$name' on ${klass.name}. "
        "(Lookup failed: $name in $bucket in ${klass.name})",
        memberName: name,
        receiver: this,
      );
    }
    throw UndefinedMemberD4rtException(
      "Undefined property '$name' on ${klass.name}.",
      memberName: name,
      receiver: this,
    );
  }

  // Find operator method on this instance (supports inheritance and mixins)
  InterpretedFunction? findOperator(String operatorSymbol) {
    // Check instance operators in the current class and superclasses
    InterpretedClass? currentClass = klass;
    while (currentClass != null) {
      final operator = currentClass.findOperator(operatorSymbol);
      if (operator != null) {
        return operator;
      }
      // Move up to the superclass
      currentClass = currentClass.superclass;
    }

    // Check interpreted mixins (in reverse order for correct precedence)
    for (int i = klass.mixins.length - 1; i >= 0; i--) {
      final mixin = klass.mixins[i];
      final operator = mixin.findOperator(operatorSymbol);
      if (operator != null) {
        return operator;
      }
    }

    // No operator found
    return null;
  }

  // Set: Setter -> Field (now includes inheritance for finding setters)
  @override
  void set(String name, Object? value, [InterpreterVisitor? visitor]) {
    if (Logger.isDebug) {
      Logger.debug(
        "[Instance.set] called for '${klass.name}.$name' with value: $value on instance $hashCode",
      );
    }
    // Fast slot hit when this instance already uses array-backed slots.
    final k = klass;
    if (identical(_slotKlass, k)) {
      final slot = k.fastFieldSlotOf(name);
      if (slot != null) {
        if (visitor != null && visitor.checkedImplicitDowncasts) {
          value = visitor.checkAssignmentType(
            k.fieldDeclaredTypeOf(name),
            value,
            name: name,
          );
        }
        if (value is int && k.fastFieldIsDouble[slot]) {
          _slotValues![slot] = value.toDouble();
        } else {
          _slotValues![slot] = value;
        }
        return;
      }
    } else if (_slotKlass != null) {
      _flushStaleFastSlots(k);
    }
    // Look for a setter in the current class and superclasses
    InterpretedClass? currentClass = klass;
    while (currentClass != null) {
      final setter = currentClass.findInstanceSetter(name);
      if (setter != null && !setter.isAbstract) {
        // Found a concrete setter, call it on the original instance ('this')
        setter.bind(this).call(visitor!, [value], {});
        return; // Setter called, assignment done
      }

      // Check bridged superclass at this level before moving up.
      // C19: Mirror the read-path pattern (line ~1319) and fall back to
      // `nativeProxy` when `bridgedSuperObject` is null. Interface-proxy
      // factories (e.g. _InterpretedRenderAligningShiftedBox) install
      // themselves on `nativeProxy` because the abstract bridged super
      // has no constructor adapter to populate `bridgedSuperObject`.
      // Without this fallback, `script.size = …` lands in `_fields`
      // instead of routing to the bridged setter, leaving the proxy's
      // real `_size` unset and tripping `hasSize`/`alignChild` asserts.
      if (currentClass.bridgedSuperclass != null) {
        final nativeTarget = bridgedSuperObject ?? nativeProxy;
        if (nativeTarget != null) {
          final bridgedSuper = currentClass.bridgedSuperclass!;
          final setterAdapter = bridgedSuper.findReachableSetterAdapter(
            name,
            visitor,
          );

          if (setterAdapter != null) {
            if (Logger.isDebug) {
              Logger.debug(
                "[Instance.set] Found setter '$name' in bridged superclass '${bridgedSuper.name}' at level '${currentClass.name}'. Calling adapter.",
              );
            }
            try {
              setterAdapter(visitor, nativeTarget, value);
              return; // Setter called, assignment done
            } catch (e, s) {
              Logger.error(
                "Native exception during bridged superclass setter '$name': $e\n$s",
              );
              throw RuntimeD4rtException(
                "Native error in bridged superclass setter '$name': $e",
                originalException: e,
                originalStackTrace: s,
              );
            }
          }
        }
      }

      // Move up to the superclass
      currentClass = currentClass.superclass;
    }

    // No concrete setter found in the hierarchy or bridge. If this instance
    // does not declare a field of this name, forward to custom noSuchMethod or
    // throw NoSuchMethodError rather than silently inserting a synthetic field.
    if (visitor != null &&
        !_fields.containsKey(name) &&
        !klass.getInstanceFieldNames().contains(name)) {
      if (klass.hasNonTrivialNoSuchMethod) {
        invokeNoSuchMethod(visitor, Invocation.setter(Symbol('$name='), value));
        return;
      }
      if (klass.classCell != null &&
          klass.classCell!.version > 0 &&
          klass.bridgedSuperclass == null &&
          klass.bridgedMixins.isEmpty) {
        throw D4rtNoSuchMethodError(
          "NoSuchMethodError: Class '${klass.name}' has no instance setter '$name=' "
          "(Lookup failed: $name in @setters in ${klass.name}).",
        );
      }
    }

    // No setter found in the hierarchy or bridge, assign directly to the field
    if (Logger.isDebug) {
      Logger.debug(
        "[Instance.set] No setter found for '$name'. Setting field directly. Instance $hashCode",
      );
    }

    // ghissues32: an `int` assigned to a `double` field widens - field
    // formals and initializer-list entries land here too.
    if (value is int && klass.doubleFieldNames.contains(name)) {
      value = ResolvedBinding.widen('double', value);
    }

    if (visitor != null && visitor.checkedImplicitDowncasts) {
      value = visitor.checkAssignmentType(
        klass.fieldDeclaredTypeOf(name),
        value,
        name: name,
      );
    }

    // Check if it's a late variable
    if (_fields.containsKey(name)) {
      final fieldValue = _fields[name];
      if (fieldValue is LateVariable) {
        // Assign to the late variable
        fieldValue.assign(value);
        if (Logger.isDebug) {
          Logger.debug(
            "[Instance.set] Assigned to late field '$name'. Fields now: ${_fields.keys}",
          );
        }
        return;
      }
    }

    // Perform generic type validation if this instance has type arguments
    _validateFieldAssignmentGeneric(name, value);

    _fields[name] = value;
    if (Logger.isDebug) {
      Logger.debug(
        "[Instance.set] Field '$name' set. Fields now: ${_fields.keys}",
      );
    }
  }

  /// Writes the backing field directly, bypassing any setter (used by
  /// constructor initializing formals `this.x`).
  void setField(String name, Object? value) {
    final k = klass;
    if (identical(_slotKlass, k)) {
      final slot = k.fastFieldSlotOf(name);
      if (slot != null) {
        if (value is int && k.fastFieldIsDouble[slot]) {
          _slotValues![slot] = value.toDouble();
        } else {
          _slotValues![slot] = value;
        }
        return;
      }
    }
    final existing = _fields[name];
    if (existing is LateVariable) {
      existing.assign(value);
      return;
    }
    _fields[name] = value;
  }

  // Added to allow explicit field access, bypassing getters/methods for super
  Object? getField(String name) {
    final k = klass;
    if (identical(_slotKlass, k)) {
      final slot = k.fastFieldSlotOf(name);
      if (slot != null) return _slotValues![slot];
    }
    // Check if the field exists directly on this instance
    if (_fields.containsKey(name)) {
      return _fields[name];
    }
    // We throw an error if the field doesn't exist directly.
    // Accessing super.fieldName where fieldName is only defined in the superclass
    // isn't standard Dart behavior (you'd typically use super.getterName).
    // This method is primarily for the `super.` property access visitor to get the value.
    throw RuntimeD4rtException(
      "Internal Error: Field '$name' not found for super access on instance of ${klass.name}. This might indicate an issue with super property access implementation.",
    );
  }

  /// What the script's `runtimeType` answers. ghissues72: an instance
  /// created with type arguments answers with them, `Box<int>` as Dart prints
  /// it, equal to another instance's of the same class and arguments only
  /// ([InterpretedGenericType]). A non-generic instance, and one whose
  /// arguments are the class's defaults (`Box()`, which the interpreter
  /// fills with `dynamic`, or a parameter's bound), answers with its class,
  /// as before: in Dart the literal `Box` denotes exactly that type, so
  /// `Box().runtimeType == Box` holds. It prints `Box` where Dart prints
  /// `Box<dynamic>`.
  Object get runtimeTypeValue {
    final arguments = typeArguments;
    if (arguments == null || arguments.isEmpty) {
      return normalizeRuntimeType(klass);
    }
    final normalizedArgs = [
      for (final a in arguments)
        normalizeRuntimeType(resolveTypeParameterPlaceholders(a)),
    ];
    final names = klass.typeParameterNames;
    var defaults = normalizedArgs.length == names.length;
    for (var i = 0; defaults && i < names.length; i++) {
      // Omitted arguments arrive as `dynamic`, bounded or not.
      final name = normalizedArgs[i].name;
      defaults =
          name == 'dynamic' ||
          name == klass.typeParameterBounds[names[i]]?.name;
    }
    if (defaults) return normalizeRuntimeType(klass);
    return normalizeRuntimeType(AppliedRuntimeType(klass, normalizedArgs));
  }

  // Implémentation de RuntimeValue.valueType (précédemment runtimeType)
  //
  // DFUB6: when the instance carries applied generic type arguments (e.g.
  // `Box<int>`), expose them as an [AppliedRuntimeType] so `is Box<int>` and
  // generic return-type checks compare the arguments element-wise. Raw / non-
  // generic instances (no type arguments) keep returning the bare class.
  @override
  RuntimeType get valueType {
    final args = typeArguments;
    if (args != null && args.isNotEmpty) {
      return normalizeRuntimeType(AppliedRuntimeType(klass, args));
    }
    return klass;
  }

  /// Recursion guard for the `==` and `hashCode` overrides below. Keyed by
  /// `identityHashCode` so the guard's own Set does not re-enter our override.
  ///
  /// Why we need this: the interpreter's internal logging
  /// (`Logger.debug("...instance $hashCode...")` in `Instance.get/set` and
  /// the bound-method preparation in `callable.dart`) eagerly evaluates
  /// string interpolations, which used to be safe because
  /// `InterpretedInstance.hashCode` was Object identity. Now that we
  /// dispatch to user-defined `hashCode`, reading any field of `this` from
  /// inside the user's `hashCode` body triggers `Instance.get` → log string
  /// interpolation → our `hashCode` again → infinite recursion. Same logic
  /// applies if a user `==` body happens to need `hashCode` mid-flight.
  /// When we detect a re-entry we fall back to identity hashing / native
  /// equality for the inner call so the outer user computation can complete.
  static final Set<int> _hashCodeInProgress = <int>{};
  static final Set<int> _equalsInProgress = <int>{};

  /// Honour user-defined `==` so that interpreted instances compare correctly
  /// inside native Dart collections (e.g. `Set<Cell>`, `Map<Cell, …>`).
  ///
  /// Dispatches through the active interpreter visitor when the script has
  /// declared an `==` operator on this class or any of its interpreted
  /// ancestors. When no override exists, or no visitor is active (e.g. the
  /// instance escaped d4rt's execution context), we fall back to native
  /// identity equality. Mirror of tom_d4rt `InterpretedInstance.==`.
  @override
  bool operator ==(Object other) {
    final eq = klass.findOperator('==');
    if (eq == null) return identical(this, other);
    final visitor = D4.activeVisitor;
    if (visitor == null) return identical(this, other);
    final id = identityHashCode(this);
    if (!_equalsInProgress.add(id)) {
      return false;
    }
    Object? result;
    try {
      result = eq.bind(this).call(visitor, <Object?>[other], const {});
    } on ReturnException catch (e) {
      result = e.value;
    } catch (_) {
      return false;
    } finally {
      _equalsInProgress.remove(id);
    }
    return result == true;
  }

  /// Honour user-defined `hashCode` so that interpreted instances slot into
  /// native Dart hash structures consistently with their `==`. Mirror of
  /// tom_d4rt `InterpretedInstance.hashCode`.
  @override
  int get hashCode {
    final hc = klass.findInstanceGetter('hashCode');
    if (hc == null) return super.hashCode;
    final visitor = D4.activeVisitor;
    if (visitor == null) return super.hashCode;
    final id = identityHashCode(this);
    if (!_hashCodeInProgress.add(id)) {
      return id;
    }
    Object? result;
    try {
      result = hc.bind(this).call(visitor, const <Object?>[], const {});
    } on ReturnException catch (e) {
      result = e.value;
    } catch (_) {
      return super.hashCode;
    } finally {
      _hashCodeInProgress.remove(id);
    }
    return result is int ? result : super.hashCode;
  }
}

// which pairs an InterpretedFunction with an InterpretedInstance ('this').

// Represents 'super' bound to an instance and a starting class for lookup
class BoundSuper {
  final InterpretedInstance instance; // The actual 'this' instance

  /// Class the `super` walk starts from, resolved through the instance's class
  /// cell so a `super` call made after a reload follows the current
  /// generation's hierarchy (Phase 4).
  InterpretedClass get startLookupClass => instance.klass;

  BoundSuper(this.instance, [InterpretedClass? startLookupClass]);
}

/// Represents 'super' bound to an instance when the direct superclass is bridged.
class BoundBridgedSuper {
  final InterpretedInstance instance; // The actual 'this' instance
  final BridgedClass
  startLookupClass; // The bridged superclass where lookup begins

  BoundBridgedSuper(this.instance, this.startLookupClass);
}

/// Represents 'super' bound to an instance whose class's superclass is
/// `Object`: no interpreted superclass, no bridged superclass and no bridged
/// mixin. Its members are `Object`'s ([InterpretedInstance.objectMember]).
class BoundObjectSuper {
  final InterpretedInstance instance; // The actual 'this' instance

  BoundObjectSuper(this.instance);
}

/// Represents an interpreted record value.
class InterpretedRecord {
  /// Positional field values in order.
  final List<Object?> positionalFields;

  /// Named field values.
  final Map<String, Object?> namedFields;

  InterpretedRecord(this.positionalFields, this.namedFields);

  @override
  bool operator ==(Object other) {
    if (other is! InterpretedRecord) return false;

    // Basic equality check (deep equality might be needed depending on use case)
    if (positionalFields.length != other.positionalFields.length ||
        namedFields.length != other.namedFields.length) {
      return false;
    }

    // Check positional fields
    for (int i = 0; i < positionalFields.length; i++) {
      if (positionalFields[i] != other.positionalFields[i]) return false;
    }

    // Check named fields (order doesn't matter, check keys and values)
    for (final key in namedFields.keys) {
      if (!other.namedFields.containsKey(key) ||
          namedFields[key] != other.namedFields[key]) {
        return false;
      }
    }

    return true;
  }

  @override
  int get hashCode {
    // Simple hash code calculation
    int result = 17;
    result = 31 * result + Object.hashAll(positionalFields);
    // Combine hash codes of named fields (order independent)
    int namedHash = 0;
    for (var entry in namedFields.entries) {
      namedHash ^= Object.hash(entry.key, entry.value);
    }
    result = 31 * result + namedHash;
    return result;
  }

  @override
  String toString() {
    final posStr = positionalFields.join(', ');
    final sortedNamedKeys = namedFields.keys.toList()..sort();
    final namedStr = sortedNamedKeys
        .map((k) => '$k: ${namedFields[k]}')
        .join(', ');
    final parts = [
      if (posStr.isNotEmpty) posStr,
      if (namedStr.isNotEmpty) namedStr,
    ];
    return '(${parts.join(', ')})';
  }
}

/// Represents an enum definition at runtime.
class InterpretedEnum implements RuntimeType {
  @override
  final String name;

  /// Declaring library URI, used to recognize this same enum declaration
  /// across hot-reload generations without conflating same-named enums from
  /// different libraries.
  final String? moduleUri;

  /// Stable cell tracking all generations of this enum across hot reloads.
  EnumCell? enumCell;

  bool isSameEnumAs(InterpretedEnum other) =>
      identical(this, other) ||
      (moduleUri != null && moduleUri == other.moduleUri && name == other.name);

  /// The environment where the enum was declared.
  final Environment declarationEnvironment;

  /// List of enum value names (in declaration order).
  List<String> valueNames;

  /// Map of enum value names to their runtime instances (populated in
  /// interpretation pass; supports lazy forward-reference placeholders for
  /// mutually recursive enums like `enum A { A1(B.B1) }; enum B { B1(A.A1) };`).
  late Map<String, InterpretedEnumValue> values = _ForwardingEnumValueMap(this);

  /// The list of fully resolved enum value instances for the `values` getter.
  List<InterpretedEnumValue>? _valuesListCache;

  void invalidateValuesListCache() {
    _valuesListCache = null;
  }

  /// Directly replaces an enum value entry without triggering placeholder
  /// merging (used by [DeclarationRegistry] to preserve value identity across
  /// hot reloads).
  void replaceEnumValue(String valueName, InterpretedEnumValue preserved) {
    final map = values;
    if (map is _ForwardingEnumValueMap) {
      map.replaceDirect(valueName, preserved);
    } else {
      map[valueName] = preserved;
    }
    _valuesListCache = null;
  }

  /// Synchronizes this older generation's enum shell with [next] so code
  /// still running in an earlier generation (e.g. a suspended `main()`)
  /// observes reloaded enum values, indices, and members.
  void syncFromReload(InterpretedEnum next) {
    valueNames = next.valueNames;
    values = next.values;
    _valuesListCache = null;
    methods = next.methods;
    getters = next.getters;
    setters = next.setters;
    staticMethods = next.staticMethods;
    staticGetters = next.staticGetters;
    staticSetters = next.staticSetters;
    staticFields = next.staticFields;
    staticCells = next.staticCells;
    constructors = next.constructors;
    fieldDeclarations = next.fieldDeclarations;
    mixins = next.mixins;
    bridgedMixins = next.bridgedMixins;
    interfaces = next.interfaces;
    bridgedInterfaces = next.bridgedInterfaces;
    enumInterfaces = next.enumInterfaces;
    declaringVisitor = next.declaringVisitor;
  }

  Map<String, InterpretedFunction> methods =
      FrozenNameMap<InterpretedFunction>();
  Map<String, InterpretedFunction> getters =
      FrozenNameMap<InterpretedFunction>();
  Map<String, InterpretedFunction> setters =
      FrozenNameMap<InterpretedFunction>(); // Though unlikely for enums?
  Map<String, InterpretedFunction> staticMethods =
      FrozenNameMap<InterpretedFunction>();
  Map<String, InterpretedFunction> staticGetters =
      FrozenNameMap<InterpretedFunction>();
  Map<String, InterpretedFunction> staticSetters =
      FrozenNameMap<InterpretedFunction>();
  Map<String, Object?> staticFields = {};

  /// Cell-backed enum statics (Phase 3c); read through [getStaticFieldValue] /
  /// written through [setStaticFieldValue] so a reload keeps their state.
  Map<String, VariableCell> staticCells = {};

  /// Reads an enum static, preferring cell-backed storage.
  Object? getStaticFieldValue(String name) {
    final cell = staticCells[name];
    if (cell != null) return cell.read();
    return staticFields[name];
  }

  bool hasStaticField(String name) =>
      staticCells.containsKey(name) || staticFields.containsKey(name);

  void setStaticFieldValue(String name, Object? value) {
    final cell = staticCells[name];
    if (cell != null) {
      cell.write(value);
      return;
    }
    staticFields[name] = value;
  }

  Map<String, InterpretedFunction> constructors =
      FrozenNameMap<InterpretedFunction>();

  List<SFieldDeclaration> fieldDeclarations = [];

  // Mixin support - similar to InterpretedClass
  List<InterpretedClass> mixins;
  List<BridgedClass> bridgedMixins;

  /// The visitor that declared this enum, so [InterpretedEnumValue.toString]
  /// can reach a script's `toString` override after the interpreter has
  /// unwound. See [InterpretedClass.declaringVisitor] — same wiring, same
  /// reason, assigned once per enum in `visitEnumDeclaration`.
  InterpreterVisitor? declaringVisitor;

  /// The instance method [name], searching this enum then its mixins.
  ///
  /// Same order as [InterpretedEnumValue.get] resolves one — own members first,
  /// then mixins in reverse declaration order so the last applied wins.
  InterpretedFunction? findInstanceMethod(String name) {
    final own = methods[name];
    if (own != null) return own;
    for (final mixin in mixins.reversed) {
      final fromMixin = mixin.methods[name];
      if (fromMixin != null) return fromMixin;
    }
    return null;
  }

  // Constructor used during Interpretation Pass (Populates members)
  InterpretedEnum(
    this.name,
    this.declarationEnvironment,
    this.valueNames, {
    this.moduleUri,
    List<InterpretedClass>? mixins,
    List<BridgedClass>? bridgedMixins,
  }) : mixins = mixins ?? [],
       bridgedMixins = bridgedMixins ?? [];

  // Constructor for Declaration Pass (Placeholder)
  InterpretedEnum.placeholder(
    this.name,
    this.declarationEnvironment,
    this.valueNames, {
    this.moduleUri,
    List<InterpretedClass>? mixins,
    List<BridgedClass>? bridgedMixins,
  }) : mixins = mixins ?? [],
       bridgedMixins = bridgedMixins ?? [];

  @override
  String toString() => '<enum $name>';

  /// Freezes the enum's function tables once declaration wiring is done
  /// (perf T6). Call at the end of the Pass-2 enum member loop. `staticFields`
  /// is excluded for the same deferred-initialization reason as classes.
  void freezeMemberTables() {
    _freezeTable(methods);
    _freezeTable(getters);
    _freezeTable(setters);
    _freezeTable(staticMethods);
    _freezeTable(staticGetters);
    _freezeTable(staticSetters);
    _freezeTable(constructors);
  }

  /// Returns the list of enum values for the static `values` getter.
  /// Populates the cache on first access during interpretation pass.
  List<InterpretedEnumValue> get valuesList {
    if (_valuesListCache == null) {
      if (values.length != valueNames.length) {
        // This shouldn't happen if interpretation pass is correct, but safeguard.
        throw StateD4rtException(
          "Enum '$name' values mismatch between declaration and interpretation.",
        );
      }
      // Ensure the order matches the declaration order
      _valuesListCache = valueNames.map((name) => values[name]!).toList();
    }
    return _valuesListCache!;
  }

  /// The interpreted and bridged types of the enum's `implements` clause.
  List<InterpretedClass> interfaces = [];
  List<BridgedClass> bridgedInterfaces = [];
  List<InterpretedEnum> enumInterfaces = [];

  /// An enum is a subtype of itself, of `Enum` and `Object`, and of every
  /// mixin it applies and interface it implements, with their supertypes
  /// (ghissues19: it answered only for itself and Object, so `E.a is C` was
  /// false and a `C` parameter refused `E.a`).
  @override
  bool isSubtypeOf(RuntimeType other, {Object? value}) {
    // A concrete (non-null) type is a subtype of `S?` exactly when it is a
    // subtype of `S`; without this unwrap, every direct comparison against
    // a stored nullable type argument answered false.
    if (other is NullableRuntimeType) {
      return isSubtypeOf(other.inner, value: value);
    }
    // Declaration identity, rather than instance identity alone, keeps
    // preserved enum values type-compatible with a re-declared enum after hot
    // reload. URI qualification prevents unrelated same-named enums matching.
    if (other is TypeParameter) {
      final bound = other.bound;
      return bound == null || isSubtypeOf(bound, value: value);
    }
    if ((other is InterpretedEnum && isSameEnumAs(other)) ||
        other.name == 'Object' ||
        other.name == 'Enum') {
      return true;
    }
    for (final RuntimeType supertype in [
      ...mixins,
      ...bridgedMixins,
      ...interfaces,
      ...bridgedInterfaces,
      ...enumInterfaces,
    ]) {
      if (identical(supertype, other) || supertype.isSubtypeOf(other)) {
        return true;
      }
    }
    return false;
  }
}

/// Backing map for [InterpretedEnum.values] that lazily hands out forward
/// placeholder [InterpretedEnumValue]s when one enum constant references
/// another enum declared later in the same library (e.g. `enum_retained_hash`,
/// `enum_with_set`), then merges the fully-constructed fields into the
/// placeholder when the referenced enum is instantiated.
class _ForwardingEnumValueMap extends MapBase<String, InterpretedEnumValue> {
  final InterpretedEnum _owner;
  final Map<String, InterpretedEnumValue> _instantiated = {};
  final Map<String, InterpretedEnumValue> _forwardPlaceholders = {};

  _ForwardingEnumValueMap(this._owner);

  void replaceDirect(String key, InterpretedEnumValue value) {
    _forwardPlaceholders.remove(key);
    _instantiated[key] = value;
  }

  @override
  bool containsKey(Object? key) => _instantiated.containsKey(key);

  @override
  InterpretedEnumValue? operator [](Object? key) {
    final existing = _instantiated[key];
    if (existing != null) return existing;
    if (key is String) {
      final idx = _owner.valueNames.indexOf(key);
      if (idx >= 0) {
        return _forwardPlaceholders.putIfAbsent(
          key,
          () => InterpretedEnumValue(_owner, key, idx),
        );
      }
    }
    return null;
  }

  @override
  void operator []=(String key, InterpretedEnumValue value) {
    final placeholder = _forwardPlaceholders.remove(key);
    if (placeholder != null && !identical(placeholder, value)) {
      placeholder.adoptReloadedState(_owner, value.index, value.rawFields);
      _instantiated[key] = placeholder;
      return;
    }
    _instantiated[key] = value;
  }

  @override
  void clear() {
    _instantiated.clear();
    _forwardPlaceholders.clear();
  }

  @override
  Iterable<String> get keys => _instantiated.keys;

  @override
  InterpretedEnumValue? remove(Object? key) {
    _forwardPlaceholders.remove(key);
    return _instantiated.remove(key);
  }
}

/// Represents a specific value within an enum at runtime.
class InterpretedEnumValue implements RuntimeValue /* Add RuntimeValue */ {
  InterpretedEnum parentEnum;
  String _name;
  int _index;
  final Map<String, Object?> _fields = {};

  /// Stable hash code computed from `(moduleUri, enumName, initialValueName)`
  /// so it never changes when [parentEnum] is rebound, [index] shifts, or the
  /// constant is deleted on hot reload (required by `enum_identity_reload`,
  /// `enum_retained_hash`, `enum_delete`).
  late final int _stableHashCode = Object.hash(
    parentEnum.moduleUri ?? '',
    parentEnum.name,
    _name,
  );

  String get name => _name;
  int get index => _index;
  Map<String, Object?> get rawFields => _fields;

  // Constructor now needs the parent Enum definition
  InterpretedEnumValue(this.parentEnum, String name, int index)
    : _name = name,
      _index = index;

  /// The enum's own `toString` override when the script declares one, and
  /// `EnumName.valueName` otherwise.
  ///
  /// SCE116. The DEFAULT was already right — which is why this was easy to
  /// miss: `P.a` is what a host wants and what Dart prints, so nothing looked
  /// broken until a script overrode `toString` and the override was ignored.
  @override
  String toString() => renderInterpretedToString(
    target: this,
    method: parentEnum.findInstanceMethod('toString'),
    visitor: parentEnum.declaringVisitor ?? D4.activeVisitor,
    fallback: () => '${parentEnum.name}.$_name',
  );

  /// Re-points this preserved value at [next]'s enum generation, keeping its
  /// field state. Called by the declaration pass when the enum's constant list
  /// is unchanged across a reload.
  void rebindParent(InterpretedEnum next) {
    parentEnum = next;
  }

  /// Updates this preserved enum value in place with the reloaded generation's
  /// [nextParent], [nextIndex], and [nextFields] while preserving object
  /// identity and [_stableHashCode].
  void adoptReloadedState(
    InterpretedEnum nextParent,
    int nextIndex,
    Map<String, Object?> nextFields,
  ) {
    parentEnum = nextParent;
    _index = nextIndex;
    _fields
      ..clear()
      ..addAll(nextFields);
  }

  /// Marks this enum value as deleted after its constant was removed on hot
  /// reload (Dart VM semantics: `index == -1`,
  /// `toString() == '<Enum>.Deleted enum value from <Enum>'`).
  void markDeleted(String enumName, InterpretedEnum nextParent) {
    parentEnum = nextParent;
    _index = -1;
    _name = 'Deleted enum value from $enumName';
    _fields.clear();
  }

  /// Restores previously captured state on generation rollback.
  void restoreState(
    InterpretedEnum prevParent,
    String prevName,
    int prevIndex,
    Map<String, Object?> prevFields,
  ) {
    parentEnum = prevParent;
    _name = prevName;
    _index = prevIndex;
    _fields
      ..clear()
      ..addAll(prevFields);
  }

  @override
  int get hashCode => _stableHashCode;

  @override
  bool operator ==(Object other) {
    // Enums compare by identity (same enum type, same index, same name)
    return identical(this, other) ||
        (other is InterpretedEnumValue &&
            parentEnum.isSameEnumAs(other.parentEnum) &&
            _index == other._index &&
            _name == other._name);
  }

  // RuntimeValue Implementation (get/set/valueType)
  @override
  RuntimeType get valueType => parentEnum; // The type of an enum value is the enum itself

  // Get: Field -> Instance Getter (executed) -> Instance Method (bound)
  @override
  Object? get(String memberName, [InterpreterVisitor? visitor]) {
    // Handle universal Object properties
    if (memberName == 'hashCode') return hashCode;
    if (memberName == 'runtimeType') return parentEnum;

    // Handle implicit 'name' property
    if (memberName == 'name') {
      if (Logger.isDebug) {
        Logger.debug(
          " [EnumValue.get] Accessing implicit property 'name'. Returning: $_name",
        );
      }
      return _name; // Return the stored name of the enum value
    }

    // Handle implicit 'index' property
    if (memberName == 'index') {
      if (Logger.isDebug) {
        Logger.debug(
          " [EnumValue.get] Accessing implicit property 'index'. Returning: $_index",
        );
      }
      return _index;
    }

    // 1. Check instance fields specific to this enum value
    if (_fields.containsKey(memberName)) {
      final fieldValue = _fields[memberName];
      if (Logger.isDebug) {
        Logger.debug(
          " [EnumValue.get] Found field '$memberName' with value: $fieldValue",
        );
      }
      return fieldValue;
    }

    // 2. Check instance getters defined on the enum
    final getter = parentEnum.getters[memberName];
    if (getter != null) {
      // We need to call the getter, binding `this` to `this` enum value instance
      // This requires the getter function to be callable with the instance
      if (visitor == null) {
        throw RuntimeD4rtException(
          "Internal error: Visitor required to execute enum getter '$memberName'.",
        );
      }
      final boundGetter = getter.bind(this);
      // Call the getter immediately with no arguments
      final getterResult = boundGetter.call(visitor, [], {});
      if (Logger.isDebug) {
        Logger.debug(
          " [EnumValue.get] Executed getter '$memberName'. Result: $getterResult",
        );
      }
      return getterResult;
    }

    // 3. Check instance methods defined on the enum
    final method = parentEnum.methods[memberName];
    if (method != null) {
      // Return the bound method
      final boundMethod = method.bind(this);
      if (Logger.isDebug) {
        Logger.debug(
          " [EnumValue.get] Found method '$memberName'. Returning bound method: $boundMethod",
        );
      }
      return boundMethod;
    }

    // 4. Check mixins (similar to InterpretedInstance)
    // Search in reverse order (last mixin wins)
    for (final mixin in parentEnum.mixins.reversed) {
      // Check mixin getters
      final mixinGetter = mixin.getters[memberName];
      if (mixinGetter != null) {
        if (visitor == null) {
          throw RuntimeD4rtException(
            "Internal error: Visitor required to execute mixin getter '$memberName'.",
          );
        }
        final boundGetter = mixinGetter.bind(this);
        final getterResult = boundGetter.call(visitor, [], {});
        if (Logger.isDebug) {
          Logger.debug(
            " [EnumValue.get] Executed mixin getter '$memberName' from '${mixin.name}'. Result: $getterResult",
          );
        }
        return getterResult;
      }

      // Check mixin methods
      final mixinMethod = mixin.methods[memberName];
      if (mixinMethod != null) {
        final boundMethod = mixinMethod.bind(this);
        if (Logger.isDebug) {
          Logger.debug(
            " [EnumValue.get] Found mixin method '$memberName' from '${mixin.name}'. Returning bound method.",
          );
        }
        return boundMethod;
      }
    }

    // 5. Check bridged mixins
    for (final bridgedMixin in parentEnum.bridgedMixins.reversed) {
      // Try getter first
      final getterAdapter = bridgedMixin.findInstanceGetterAdapter(memberName);
      if (getterAdapter != null) {
        if (visitor == null) {
          throw RuntimeD4rtException(
            "Internal error: Visitor required to execute bridged mixin getter '$memberName'.",
          );
        }
        if (Logger.isDebug) {
          Logger.debug(
            " [EnumValue.get] Executing bridged mixin getter '$memberName' from '${bridgedMixin.name}'.",
          );
        }
        try {
          return getterAdapter(visitor, this);
        } catch (e, s) {
          Logger.error(
            "Native exception during bridged mixin getter '$memberName': $e\n$s",
          );
          throw RuntimeD4rtException(
            "Native error in bridged mixin getter '$memberName': $e",
            originalException: e,
            originalStackTrace: s,
          );
        }
      }

      // Try method next
      final methodAdapter = bridgedMixin.findInstanceMethodAdapter(memberName);
      if (methodAdapter != null) {
        if (Logger.isDebug) {
          Logger.debug(
            " [EnumValue.get] Found bridged mixin method '$memberName' from '${bridgedMixin.name}'.",
          );
        }
        // Return a callable that wraps the bridged method
        return BridgedEnumMixinMethodCallable(
          this,
          methodAdapter,
          memberName,
          bridgedMixin.name,
        );
      }
    }

    // Property not found
    throw UndefinedMemberD4rtException(
      "Undefined property '$memberName' on enum value '$this'.",
      memberName: memberName,
      receiver: this,
    );
  }

  // Set: Instance Setter -> Field
  @override
  void set(String memberName, Object? value, [InterpreterVisitor? visitor]) {
    if (Logger.isDebug) {
      Logger.debug(
        "[EnumValue.set] called for '$this.$memberName' with value: $value",
      );
    }
    // 1. Check instance setters defined on the enum
    final setter = parentEnum.setters[memberName];
    if (setter != null) {
      // Call the setter, binding `this`
      setter.bind(this).call(visitor!, [value], {});
      return;
    }

    // 2. Set instance field specific to this enum value
    // Should only allow setting fields declared in the enum? Dart enums usually have final fields.
    // For now, allow setting for flexibility, like InterpretedInstance.
    _fields[memberName] = value;
  }

  // Public method to set fields during initialization
  void setField(String name, Object? value) {
    _fields[name] = value;
  }
}

// Represents a declared extension during interpretation.
class InterpretedExtension {
  final String? name; // Optional name of the extension

  /// The URI of the library declaring this extension, when known. A static
  /// fact (`SExtensionCallFact`) names its extension by (library, name);
  /// unnamed extensions share a null name, so the library (and, among
  /// same-library candidates, the `on` type) is what tells them apart.
  String? libraryUri;

  /// The type the extension applies to; see [hasOnType].
  RuntimeType get onType => _onType!;
  RuntimeType? _onType;

  /// Whether [onType] is resolved. An extension declared in a library that is
  /// still loading, on a type not declared yet (an import cycle, or a barrel
  /// that has not reached the export), is registered at once - importers copy
  /// it with the module's exports - and gets its type from [resolveOnType] once
  /// the outermost load returns (GitHub #9). Until then no lookup applies it.
  bool get hasOnType => _onType != null;

  /// Sets [onType], on the extension and on its instance members.
  void resolveOnType(RuntimeType type) {
    _onType = type;
    for (final member in [...members.values, ...setters.values]) {
      if (member is InterpretedExtensionMethod) member.onType = type;
      if (member is ExtensionOperatorOverloadCallable) {
        if (member.unary is InterpretedExtensionMethod) {
          (member.unary as InterpretedExtensionMethod).onType = type;
        }
        if (member.binary is InterpretedExtensionMethod) {
          (member.binary as InterpretedExtensionMethod).onType = type;
        }
      }
    }
  }

  final bool
  isOnNullableType; // G-DOV-10/11: Whether the extension is on T? (nullable)
  final Map<String, Callable> members; // Instance methods, getters, operators

  /// ghissues56: the instance setters, apart from [members], so a getter and
  /// a setter of one name (`int get w` / `set w(int v)`) are both kept - in
  /// one map the second replaced the first.
  final Map<String, Callable> setters;

  // Static members
  final Map<String, Callable> staticMethods;
  final Map<String, Callable> staticGetters;
  final Map<String, Callable> staticSetters;
  final Map<String, Object?> staticFields;

  InterpretedExtension({
    this.name,
    required RuntimeType? onType,
    this.isOnNullableType = false,
    required this.members,
    Map<String, Callable>? setters,
    Map<String, Callable>? staticMethods,
    Map<String, Callable>? staticGetters,
    Map<String, Callable>? staticSetters,
    Map<String, Object?>? staticFields,
  }) : _onType = onType,
       setters = setters ?? {},
       staticMethods = staticMethods ?? {},
       staticGetters = staticGetters ?? {},
       staticSetters = staticSetters ?? {},
       staticFields = staticFields ?? {};

  // Helper to find an instance member
  Callable? findMember(String name) {
    return members[name];
  }

  /// ghissues56: the instance setter [name] - from [setters], or a setter a
  /// caller put into [members] (the single map of earlier versions).
  Callable? findSetter(String name) {
    final setter = setters[name];
    if (setter != null) return setter;
    final member = members[name];
    return member is ExtensionMemberCallable && member.isSetter ? member : null;
  }

  // Helper to find a static method
  Callable? findStaticMethod(String name) {
    return staticMethods[name];
  }

  // Helper to find a static getter
  Callable? findStaticGetter(String name) {
    return staticGetters[name];
  }

  // Helper to find a static setter
  Callable? findStaticSetter(String name) {
    return staticSetters[name];
  }

  // Helper to get a static field
  Object? getStaticField(String name) {
    if (!staticFields.containsKey(name)) {
      throw RuntimeD4rtException.resolutionFailure(
        "Extension '${this.name ?? '<unnamed>'}' has no static field '$name'.",
      );
    }
    return staticFields[name];
  }

  // Helper to set a static field
  void setStaticField(String name, Object? value) {
    if (!staticFields.containsKey(name)) {
      throw RuntimeD4rtException.resolutionFailure(
        "Extension '${this.name ?? '<unnamed>'}' has no static field '$name'.",
      );
    }
    staticFields[name] = value;
  }
}

/// Represents a method call on a bridged superclass object.
/// Stores the specific native super object and the method adapter.
class BridgedSuperMethodCallable implements Callable {
  final Object
  superObject; // The actual native object from the bridged super constructor
  final BridgedMethodAdapter adapter; // The function adapter for the method
  final String methodName;
  final String bridgedClassName;

  BridgedSuperMethodCallable(
    this.superObject,
    this.adapter,
    this.methodName,
    this.bridgedClassName,
  );

  @override
  int get arity => 0; // Arity validation is done by the adapter

  @override
  Object? call(
    InterpreterVisitor visitor,
    List<Object?> positionalArguments, [
    Map<String, Object?> namedArguments = const {},
    List<RuntimeType>? typeArguments,
  ]) {
    try {
      // Call the adapter, passing the stored native super object as the target
      return adapter(
        visitor,
        superObject,
        positionalArguments,
        namedArguments,
        typeArguments,
      );
    } on RangeError {
      // SCE74, third call path. Same defect as the two arms in `callable.dart`:
      // `RangeError extends ArgumentError`, so without this the clause below
      // swallows an SDK range failure raised by a bridged SUPERCLASS method
      // and reissues it as an uncatchable interpreter error. Narrowed, not
      // deleted, for the same reason — a plain `ArgumentError` here is still
      // an adapter's argument-shape complaint with no SDK counterpart.
      //
      // NO TEST REACHES THIS ARM, and that is a fact about a different gap
      // rather than about this fix. Measured 2026-09-21: a `super.` call
      // resolves only members the bridged superclass DECLARES, not ones it
      // inherits from its own bridged supertypes — `super.removeFirst()` on a
      // `ListQueue` subclass works and answers the SDK's `StateError`, while
      // `super.elementAt(0)` answers "Method 'elementAt' not found in bridged
      // superclass 'ListQueue'". Every member that raises a RangeError is an
      // inherited one, so no script can currently drive this path to one.
      //
      // The arm stays anyway: it is the same defect in the third of three
      // call paths, fixing two of three is the incompleteness this repo's
      // mirror rule exists to prevent, and rethrowing instead of rewrapping
      // cannot itself break anything. The resolution gap is filed separately.
      rethrow;
    } on ArgumentError catch (e) {
      throw RuntimeD4rtException(
        "Invalid arguments for bridged superclass method '$bridgedClassName.$methodName': ${e.message}",
      );
    } catch (e, s) {
      Logger.error(
        "Native exception during call to bridged superclass method '$bridgedClassName.$methodName': $e\n$s",
      );
      throw RuntimeD4rtException(
        "Native error in bridged superclass method '$bridgedClassName.$methodName': $e",
        originalException: e,
        originalStackTrace: s,
      );
    }
  }

  @override
  String toString() =>
      '<bridged super method $bridgedClassName.$methodName bound to $superObject>';
}

/// Represents a method call on a bridged mixin applied to an interpreted instance.
class BridgedMixinMethodCallable implements Callable {
  final InterpretedInstance instance;
  final BridgedMethodAdapter adapter;
  final String methodName;
  final String bridgedMixinName;
  // C10: Optional override target. When the bridged mixin is backed by a
  // native State proxy (e.g. RestorationMixin), the proxy is the correct
  // target for the adapter, not the InterpretedInstance.
  final Object? target;

  BridgedMixinMethodCallable(
    this.instance,
    this.adapter,
    this.methodName,
    this.bridgedMixinName, {
    this.target,
  });

  @override
  int get arity => 0; // Arity validation is done by the adapter

  @override
  Object? call(
    InterpreterVisitor visitor,
    List<Object?> positionalArguments, [
    Map<String, Object?> namedArguments = const {},
    List<RuntimeType>? typeArguments,
  ]) {
    try {
      // C10: Prefer explicit target (set by dispatch site to nativeProxy
      // / bridgedSuperObject when a native mixin instance is required);
      // fall back to the InterpretedInstance for purely interpreted
      // bridged-mixin shapes.
      //
      // Step 3 (1449 plan): the dispatch site at the bridged-mixin lookup
      // in `Instance.get` sets `target` to `nativeProxy ?? bridgedSuperObject
      // ?? this`, so when the script class is a pure interpreted class with
      // no native shadow (e.g. `class _Node with DiagnosticableTreeMixin`),
      // `target` ends up as the InterpretedInstance itself and the adapter's
      // `D4.validateTarget<T>` cast then fails. Consult the interface-proxy
      // registry keyed by the bridged-mixin name to materialise a native
      // shadow that forwards back into the interpreter (e.g.
      // `_InterpretedDiagnosticableTreeMixin` overriding `toStringShort`,
      // `debugFillProperties`, `debugDescribeChildren`). The lookup runs
      // only when the explicit target is null *or* identical to the
      // InterpretedInstance — preserving the existing nativeProxy /
      // bridgedSuperObject precedence.
      Object effectiveTarget;
      if (target == null || identical(target, instance)) {
        final proxy = D4.tryCreateInterfaceProxyByName(
          bridgedMixinName,
          instance,
          visitor,
        );
        effectiveTarget = proxy ?? target ?? instance;
      } else {
        effectiveTarget = target!;
      }
      // D4 (Cluster D4 fix): wrap adapter dispatch in
      // `D4.withActiveVisitor` so that visitor-less D4 helpers invoked by
      // the adapter (e.g. `D4.getRequiredArg<RestorableProperty<Object?>>`
      // inside `RestorationMixin.registerForRestoration`) can resolve
      // interface proxies via `tryCreateInterfaceProxyWithVisitor<T>`.
      // Without this wrap, `_activeVisitor` is null and an
      // `InterpretedInstance` argument that needs a registered interface
      // proxy fails the `is T` cast.
      return D4.withActiveVisitor(
        visitor,
        () => adapter(
          visitor,
          effectiveTarget,
          positionalArguments,
          namedArguments,
          typeArguments,
        ),
      );
    } catch (e, s) {
      Logger.error(
        "[BridgedMixinMethodCallable] Native exception during call to '$bridgedMixinName.$methodName': $e\n$s",
      );
      throw RuntimeD4rtException(
        "Native error in bridged mixin method '$bridgedMixinName.$methodName': $e",
        originalException: e,
        originalStackTrace: s,
      );
    }
  }

  @override
  String toString() {
    return '<bridged mixin method $bridgedMixinName.$methodName>';
  }
}

/// Callable for bridged mixin methods on enum values
class BridgedEnumMixinMethodCallable implements Callable {
  final InterpretedEnumValue enumValue;
  final BridgedMethodAdapter adapter;
  final String methodName;
  final String bridgedMixinName;

  BridgedEnumMixinMethodCallable(
    this.enumValue,
    this.adapter,
    this.methodName,
    this.bridgedMixinName,
  );

  @override
  int get arity => 0; // Arity validation is done by the adapter

  @override
  Object? call(
    InterpreterVisitor visitor,
    List<Object?> positionalArguments, [
    Map<String, Object?> namedArguments = const {},
    List<RuntimeType>? typeArguments,
  ]) {
    try {
      // Pass the enum value as the target for the adapter
      return adapter(
        visitor,
        enumValue,
        positionalArguments,
        namedArguments,
        typeArguments,
      );
    } catch (e, s) {
      Logger.error(
        "[BridgedEnumMixinMethodCallable] Native exception during call to '$bridgedMixinName.$methodName': $e\n$s",
      );
      throw RuntimeD4rtException(
        "Native error in bridged mixin method '$bridgedMixinName.$methodName': $e",
        originalException: e,
        originalStackTrace: s,
      );
    }
  }

  @override
  String toString() {
    return '<bridged enum mixin method $bridgedMixinName.$methodName>';
  }
}

/// Lim-1 FIX: Represents an extension type definition at runtime.
/// Extension types are inline classes that provide a zero-cost abstraction.
class InterpretedExtensionType implements Callable, RuntimeType {
  @override
  final String name;
  final String representationFieldName;
  final RuntimeType? representationType;
  final Environment definitionEnvironment;
  final Map<String, InterpretedFunction> getters;
  final Map<String, InterpretedFunction> methods;
  final Map<String, InterpretedFunction> setters;
  final Map<String, InterpretedFunction> staticGetters = {};
  final Map<String, InterpretedFunction> staticMethods = {};
  final Map<String, InterpretedFunction> staticSetters = {};
  final Map<String, Object?> staticFields = {};
  final Map<String, InterpretedFunction> constructors = {};

  /// The name of the primary constructor (empty string `''` if unnamed).
  String primaryConstructorName = '';

  /// The primary constructor's representation formal parameter, if any.
  SFormalParameter? primaryParameter;

  InterpretedExtensionType(
    this.name,
    this.representationFieldName,
    this.representationType,
    this.definitionEnvironment,
    this.getters,
    this.methods,
    this.setters,
  );

  /// The visitor that declared this extension type, so
  /// [InterpretedExtensionTypeInstance.toString] can reach a script's
  /// `toString` override after the interpreter has unwound. Assigned once in
  /// `visitExtensionTypeDeclaration`.
  InterpreterVisitor? declaringVisitor;

  Object? getStaticField(String name) {
    if (!staticFields.containsKey(name)) {
      throw RuntimeD4rtException.resolutionFailure(
        "Extension type '${this.name}' has no static field '$name'.",
      );
    }
    final v = staticFields[name];
    return v is LateVariable ? v.value : v;
  }

  /// Instantiates this extension type using [ctorName] (empty string for unnamed).
  InterpretedExtensionTypeInstance instantiateWith(
    InterpreterVisitor visitor,
    String ctorName,
    List<Object?> positionalArgs, [
    Map<String, Object?> namedArgs = const {},
    List<RuntimeType>? typeArgs,
  ]) {
    if (ctorName == primaryConstructorName && constructors[ctorName] == null) {
      return call(visitor, positionalArgs, namedArgs, typeArgs)
          as InterpretedExtensionTypeInstance;
    }
    final ctor = constructors[ctorName];
    if (ctor == null) {
      if (ctorName.isEmpty) {
        return call(visitor, positionalArgs, namedArgs, typeArgs)
            as InterpretedExtensionTypeInstance;
      }
      throw RuntimeD4rtException(
        "Extension type '$name' has no constructor named '$ctorName'.",
      );
    }
    // If this constructor redirects (`: this._(expr)`) or initializes the
    // representation field (`: _ = expr`), evaluate that initializer clause
    // instead of guessing `repValue` from the caller's arguments.
    final inits = ctor.currentCode.constructorInitializers;
    if (inits != null && inits.isNotEmpty) {
      for (final init in inits) {
        if (init is SRedirectingConstructorInvocation &&
            init.argumentList != null) {
          final targetName = init.constructorName?.name ?? '';
          final targetPos = <Object?>[];
          final targetNamed = <String, Object?>{};
          final savedEnv = visitor.environment;
          final initEnv = Environment(enclosing: ctor.closure);
          final params = ctor.currentCode.parameters?.parameters ?? const [];
          var pIdx = 0;
          for (final p in params) {
            final pName = p.name?.name ?? '';
            if (pName.isEmpty) continue;
            final val = p.isNamed
                ? namedArgs[pName]
                : (pIdx < positionalArgs.length ? positionalArgs[pIdx] : null);
            if (!p.isNamed) pIdx++;
            initEnv.define(pName, val);
          }
          visitor.environment = initEnv;
          try {
            for (final arg in init.argumentList!.arguments) {
              final argVal = arg.accept<Object?>(visitor);
              if (arg is SNamedArgument) {
                targetNamed[arg.name.name] = argVal;
              } else {
                targetPos.add(argVal);
              }
            }
          } finally {
            visitor.environment = savedEnv;
          }
          return instantiateWith(
            visitor,
            targetName,
            targetPos,
            targetNamed,
            typeArgs,
          );
        }
      }
    }
    // Extract the representation value from positional/named args matching the
    // constructor's formal parameters (field formal `this.x` or first arg).
    Object? repValue;
    final params = ctor.currentCode.parameters?.parameters ?? const [];
    var posIdx = 0;
    for (final p in params) {
      final pName = p.name?.name ?? '';
      final isFieldFormal = p is SFieldFormalParameter;
      Object? argVal;
      if (p.isNamed) {
        argVal = namedArgs[pName];
      } else {
        argVal = posIdx < positionalArgs.length ? positionalArgs[posIdx] : null;
        posIdx++;
      }
      if (isFieldFormal || pName == representationFieldName) {
        repValue = argVal;
        break;
      }
    }
    if (repValue == null &&
        positionalArgs.isNotEmpty &&
        params.every((p) => p is! SFieldFormalParameter)) {
      repValue = positionalArgs.first;
    }
    return InterpretedExtensionTypeInstance(this, repValue);
  }

  @override
  int get arity => 1; // Extension types take one positional argument (the wrapped value)

  /// Call creates an instance wrapping the representation value
  @override
  Object? call(
    InterpreterVisitor visitor,
    List<Object?> positionalArgs, [
    Map<String, Object?>? namedArgs,
    List<RuntimeType>? typeArguments,
  ]) {
    if (positionalArgs.isNotEmpty) {
      return InterpretedExtensionTypeInstance(this, positionalArgs[0]);
    }
    if (namedArgs != null && namedArgs.containsKey(representationFieldName)) {
      return InterpretedExtensionTypeInstance(
        this,
        namedArgs[representationFieldName],
      );
    }
    final p = primaryParameter;
    if (p != null && (p.isOptionalPositional || (p.isNamed && !p.isRequiredNamed))) {
      final defaultExpr = p.defaultClause?.value;
      final repValue = defaultExpr != null
          ? defaultExpr.accept<Object?>(visitor)
          : null;
      return InterpretedExtensionTypeInstance(this, repValue);
    }
    final ctor = constructors[primaryConstructorName] ?? constructors[''];
    if (ctor != null) {
      final params = ctor.currentCode.parameters?.parameters ?? const [];
      for (final p in params) {
        if (p.name?.name == representationFieldName) {
          final defaultExpr = p.defaultClause?.value;
          final repValue = defaultExpr != null
              ? defaultExpr.accept<Object?>(visitor)
              : null;
          return InterpretedExtensionTypeInstance(this, repValue);
        }
      }
    }
    throw RuntimeD4rtException(
      "Extension type '$name' requires exactly one positional argument",
    );
  }

  @override
  bool isSubtypeOf(RuntimeType other, {Object? value}) {
    // A concrete (non-null) type is a subtype of `S?` exactly when it is a
    // subtype of `S`; without this unwrap, every direct comparison against
    // a stored nullable type argument answered false.
    if (other is NullableRuntimeType) {
      return isSubtypeOf(other.inner, value: value);
    }
    // Extension types are subtypes of their representation type
    if (other is TypeParameter) {
      final bound = other.bound;
      if (bound == null) return true;
      return representationType?.isSubtypeOf(bound, value: value) ?? false;
    }
    if (other == this) return true;
    if (representationType != null) {
      return representationType!.isSubtypeOf(other, value: value);
    }
    return false;
  }

  @override
  String toString() => '<extension type $name>';
}

/// An instance of an extension type
class InterpretedExtensionTypeInstance implements RuntimeValue {
  final InterpretedExtensionType extensionType;
  final Object? representationValue;

  InterpretedExtensionTypeInstance(
    this.extensionType,
    this.representationValue,
  );

  @override
  RuntimeType get valueType => extensionType;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    final rhs = other is InterpretedExtensionTypeInstance
        ? other.representationValue
        : other;
    return representationValue == rhs;
  }

  @override
  int get hashCode => representationValue.hashCode;

  /// Get a property (field or getter) on this extension type instance
  @override
  Object? get(String propertyName, [InterpreterVisitor? visitor]) {
    // Check if accessing the representation field
    if (propertyName == extensionType.representationFieldName) {
      return representationValue;
    }

    // Check for getters defined on the extension type
    final getter = extensionType.getters[propertyName];
    if (getter != null && visitor != null) {
      // G-DOV3-1 FIX: Bind 'this' to the extension type instance, then call with empty args
      // Getters take no arguments - they access 'this' via the bound environment
      return getter.bind(this).call(visitor, [], {});
    }

    // Check for methods defined on the extension type
    final method = extensionType.methods[propertyName];
    if (method != null) {
      // Return the bound method for later invocation
      return method.bind(this);
    }

    final rep = representationValue;
    if (rep is InterpretedExtensionTypeInstance) {
      return rep.get(propertyName, visitor);
    }
    if (rep is InterpretedInstance &&
        (rep.klass.declaresInstanceField(propertyName) ||
            rep.klass.findInstanceGetter(propertyName) != null ||
            rep.klass.findInstanceMethod(propertyName) != null)) {
      return rep.get(propertyName, visitor: visitor);
    }
    if (rep != null && visitor != null) {
      final bridgedPair = visitor.toBridgedInstance(rep);
      if (bridgedPair.$2) {
        final bridged = bridgedPair.$1!;
        final getter = bridged.bridgedClass.findReachableGetterAdapter(
          propertyName,
          visitor,
        );
        if (getter != null) {
          return visitor.wrapNativeReturnValue(
            getter(visitor, bridged.nativeObject),
          );
        }
        final method = bridged.bridgedClass.findReachableMethodAdapter(
          propertyName,
          visitor,
        );
        if (method != null) {
          return BridgedMethodCallable(bridged, method, propertyName);
        }
      }
    }

    throw RuntimeD4rtException.resolutionFailure(
      "Extension type '${extensionType.name}' has no property '$propertyName'",
    );
  }

  /// SCE116: an extension type IS its representation at run time, so this is
  /// the representation's own `toString`.
  ///
  /// It used to be `<instance of Y>`, a diagnostic string. That is wrong for a
  /// reason unrelated to overrides: `extension type Y(int v) {}` declares no
  /// `toString`, so the call erases to `Object.toString()` on the value Y wraps
  /// — real Dart prints `7`, not a description of the wrapper. The wrapper has
  /// no runtime existence to describe.
  ///
  /// An override, when the script declares one, is dispatched to before this
  /// point; see [toString].
  String get _representationString =>
      representationValue == null ? 'null' : representationValue.toString();

  /// The extension type's own `toString` override when the script declares
  /// one, and [_representationString] otherwise.
  @override
  String toString() => renderInterpretedToString(
    target: this,
    method: extensionType.methods['toString'],
    visitor: extensionType.declaringVisitor ?? D4.activeVisitor,
    fallback: () => _representationString,
  );

  @override
  void set(String name, Object? value, [InterpreterVisitor? visitor]) {
    // DFUB4: dispatch to a declared setter. The setter body runs with `this`
    // bound to this instance and typically mutates the (mutable) representation
    // object — the representation reference itself is final.
    final setter = extensionType.setters[name];
    if (setter != null && visitor != null) {
      setter.bind(this).call(visitor, [value], {});
      return;
    }
    final rep = representationValue;
    if (rep is InterpretedExtensionTypeInstance) {
      rep.set(name, value, visitor);
      return;
    }
    if (rep is InterpretedInstance &&
        (rep.klass.findInstanceSetter(name) != null ||
            rep.klass.declaresInstanceField(name))) {
      if (visitor != null) {
        final instanceSetter = rep.klass.findInstanceSetter(name);
        if (instanceSetter != null) {
          instanceSetter.bind(rep).call(visitor, [value], {});
          return;
        }
      }
      rep.set(name, value, visitor);
      return;
    }
    throw RuntimeD4rtException.resolutionFailure(
      "Extension type '${extensionType.name}' has no setter '$name'",
    );
  }
}

/// The type of [InterpretedInstance.noNoSuchMethod].
class _NoNoSuchMethod {
  const _NoNoSuchMethod();
}

/// ghissues72: the `runtimeType` of an interpreted instance created with type
/// arguments - `Box<int>().runtimeType` - which Dart prints as `Box<int>`.
///
/// The class and its arguments: equal to another of the same class with the
/// same arguments, unequal to one with other arguments and to the class
/// itself (`Box<int>().runtimeType == Box` is false in Dart, `Box` meaning
/// `Box<dynamic>`). A native [Type], as `WrittenCollectionType` is for a
/// script's collection, so `is Type`, interpolation, `toString()` and use as
/// a map key behave as for any type.
class InterpretedGenericType implements Type {
  /// The class.
  final InterpretedClass klass;

  /// The type arguments the instance was created with.
  final List<RuntimeType> typeArguments;

  InterpretedGenericType(this.klass, this.typeArguments);

  @override
  String toString() =>
      '${klass.name}<${typeArguments.map((t) => t.name).join(', ')}>';

  @override
  bool operator ==(Object other) =>
      other is InterpretedGenericType &&
      identical(other.klass, klass) &&
      other.toString() == toString();

  @override
  int get hashCode => Object.hash(klass, toString());
}

/// The carrier [value] answers identity questions with, in guest terms:
/// the object a script's `identical()` / `identityHashCode()` compares.
///
/// A native proxy and the interpreted instance behind it are one object to
/// a script. A bare bridged CLASS NAME and the native `Type` it denotes are
/// one object too (`String` evaluates to its BridgedClass, `'x'.runtimeType`
/// is the native `Type`, and Dart answers that pair identical true).
///
/// An interpreted TYPE is likewise one object in Dart — the VM canonicalises
/// Type values, so `identical(T, T)` holds and a type captured before a hot
/// reload stays identical to the same type after it. The interpreter instead
/// rebuilds the InterpretedClass (and every AppliedRuntimeType over it) per
/// generation, so the objects themselves differ. Answer with a canonical
/// token keyed by the declaration the type denotes, which is exactly the
/// identity a script can observe: two carriers of the same type share a
/// token, different types never do.
Object? d4rtIdentityCarrier(Object? value) {
  final behind = D4.interpretedBehind(value);
  if (behind != null) return behind;
  if (value is BridgedClass) return value.nativeType;
  if (value is InterpretedClass ||
      value is AppliedRuntimeType ||
      value is InterpretedGenericType ||
      value is WrittenCollectionType) {
    return _typeIdentityToken(_typeIdentityKeyOfValue(value as Object));
  }
  return value;
}

/// Guest `identical(a, b)`, for embedders that compare script values from
/// host code (a `package:expect` shim reimplementing `Expect.identical`
/// must ask this, not host `identical`, or cross-generation Type values
/// and proxy carriers compare unequal where Dart says identical).
bool d4rtGuestIdentical(Object? a, Object? b) =>
    identical(d4rtIdentityCarrier(a), d4rtIdentityCarrier(b));

/// Guest `identityHashCode(value)`; see [d4rtGuestIdentical].
int d4rtGuestIdentityHashCode(Object? value) =>
    identityHashCode(d4rtIdentityCarrier(value));

/// Canonical identity tokens for interpreted types, keyed by the structural
/// key [_typeIdentityKeyOfValue] derives. Process-wide because identity is
/// only ever compared between values of one script run; a token minted for
/// one run answering for another run's identical spelling is harmless.
final Map<String, Object> _typeIdentityTokens = {};

Object _typeIdentityToken(String key) =>
    _typeIdentityTokens.putIfAbsent(key, Object.new);

String _typeIdentityKeyOfValue(Object value) {
  if (value is InterpretedGenericType) {
    return 'applied:${_typeIdentityKey(value.klass)}<'
        '${value.typeArguments.map(_typeIdentityKey).join(',')}>';
  }
  if (value is WrittenCollectionType) {
    return 'applied:bridged:${value.className}<'
        '${value.typeArguments.map(_typeIdentityKey).join(',')}>';
  }
  return _typeIdentityKey(value as RuntimeType);
}

String _typeIdentityKey(RuntimeType type) {
  if (type is InterpretedClass) {
    return 'class:${type.declarationIdentity}';
  }
  if (type is AppliedRuntimeType) {
    return 'applied:${_typeIdentityKey(type.baseType)}<'
        '${type.typeArguments.map(_typeIdentityKey).join(',')}>';
  }
  if (type is BridgedClass) return 'bridged:${type.name}';
  if (type is NullableRuntimeType) {
    return 'nullable:${_typeIdentityKey(type.inner)}?';
  }
  if (type is FutureOrRuntimeType) {
    return 'futureor:${_typeIdentityKey(type.inner)}';
  }
  // Function/record/named structural types: the name is their full
  // structural spelling, so equal spellings are the same type.
  return '${type.runtimeType}:${type.name}';
}

/// Native [Iterator] driving an interpreted `iterator` object through its
/// `moveNext`/`current` members.
///
/// Used by [forInIterableOf] when the loop value is an interpreted iterable
/// whose `iterator` member is itself interpreted (rather than a native
/// iterator, e.g. the snapshot iterators synthesized by [SdkMixinHelpers]).
class InterpretedIteratorFacade implements Iterator<Object?> {
  final InterpreterVisitor _visitor;
  final InterpretedInstance _iterator;
  Object? _current;

  InterpretedIteratorFacade(this._visitor, this._iterator);

  @override
  Object? get current => _current;

  @override
  bool moveNext() {
    final moveNext = _iterator.get('moveNext', visitor: _visitor);
    if (moveNext is! Callable) {
      throw RuntimeD4rtException(
        'The iterator of a for-in loop must define moveNext.',
      );
    }
    final advanced = moveNext.call(_visitor, [], {});
    if (advanced is! bool) {
      throw RuntimeD4rtException(
        'The moveNext of a for-in iterator must return a bool.',
      );
    }
    if (advanced) _current = _iterator.get('current', visitor: _visitor);
    return advanced;
  }
}

/// Single-pass [Iterable] view over one [Iterator].
///
/// `for-in` consumes its iterable exactly once, so an adapter that hands out
/// its iterator a single time is sufficient — and it keeps lazy/interpreted
/// iterators lazy instead of materializing them.
class _SinglePassIterable extends Iterable<Object?> {
  final Iterator<Object?> _iterator;
  bool _taken = false;

  _SinglePassIterable(this._iterator);

  @override
  Iterator<Object?> get iterator {
    if (_taken) throw StateError('Already iterated.');
    _taken = true;
    return _iterator;
  }
}

/// Resolves [value] to something a for-in loop can consume.
///
/// Native iterables (including ones wrapped in a [BridgedInstance]) pass
/// through; an interpreted value resolves through its `iterator` member —
/// a native iterator is used directly, an interpreted one is driven through
/// [InterpretedIteratorFacade]. Returns null when the value is not iterable,
/// letting each call site raise its own established error.
Iterable<Object?>? forInIterableOf(Object? value, InterpreterVisitor visitor) {
  while (value is InterpretedExtensionTypeInstance) {
    value = value.representationValue;
  }
  final native = value is BridgedInstance ? value.nativeObject : value;
  if (native is Iterable) return native.cast<Object?>();
  if (value is InterpretedInstance) {
    Object? iterator;
    try {
      iterator = value.get('iterator', visitor: visitor);
    } on RuntimeD4rtException {
      return null;
    }
    // A dynamic-element iterator conforms to Iterator<Object?> by
    // covariance; the cast is shallow (no element walk).
    if (iterator is Iterator) {
      return _SinglePassIterable(iterator as Iterator<Object?>);
    }
    if (iterator is InterpretedInstance) {
      return _SinglePassIterable(InterpretedIteratorFacade(visitor, iterator));
    }
    return null;
  }
  return null;
}

/// Resolves the structural function type of a legacy function-typed formal
/// parameter such as `void f(int)` or generic `T f<T>(T)`, whose node carries
/// its `(...)` suffix separately from the return type in `param.type`.
///
/// Returns null when [param] is not function-typed. Nested function-typed
/// parameters resolve recursively. Unresolvable annotations fall back to
/// `dynamic`, matching the other dynamic resolvers.
RuntimeType? functionTypedFormalParameterRuntimeType(
  SFormalParameter param,
  Environment env,
  RuntimeType Function(SAstNode node, Environment env) resolve,
) {
  final suffix = param.functionTypedSuffix;
  if (suffix == null) return null;

  RuntimeType safeResolve(SAstNode? node, Environment e) {
    if (node == null) return const NamedRuntimeType('dynamic');
    try {
      return resolve(node, e);
    } catch (_) {
      return const NamedRuntimeType('dynamic');
    }
  }

  final tps = suffix.typeParameters?.typeParameters ?? const <STypeParameter>[];
  final fnEnv = tps.isEmpty ? env : Environment(enclosing: env);
  final tpNames = <String>[];
  final tpBounds = <RuntimeType?>[];
  if (tps.isNotEmpty) {
    // Placeholders first so mutually recursive / F-bounded bounds resolve.
    for (final tp in tps) {
      final n = tp.name?.name ?? '';
      tpNames.add(n);
      if (n.isNotEmpty) fnEnv.define(n, TypeParameter(n));
    }
    for (final tp in tps) {
      final n = tp.name?.name ?? '';
      if (n.isEmpty) continue;
      RuntimeType? bound;
      if (tp.bound != null) {
        try {
          bound = resolve(tp.bound!, fnEnv);
        } catch (_) {
          bound = null;
        }
      }
      fnEnv.define(n, TypeParameter(n, bound: bound));
    }
    for (final tp in tps) {
      final n = tp.name?.name ?? '';
      final binding = n.isEmpty ? null : fnEnv.readBinding(n);
      tpBounds.add(binding is TypeParameter ? binding.bound : null);
    }
  }

  final returnType = safeResolve(param.type, fnEnv);
  final positional = <RuntimeType>[];
  final optionalPositional = <RuntimeType>[];
  final named = <String, RuntimeType>{};
  final requiredNamed = <String>{};
  for (final p in suffix.formalParameters.parameters) {
    final nested = functionTypedFormalParameterRuntimeType(p, fnEnv, resolve);
    final paramType = nested ?? safeResolve(p.type, fnEnv);
    if (p.isNamed) {
      final name = p.name?.name ?? '';
      named[name] = paramType;
      if (p.isRequired) requiredNamed.add(name);
    } else if (p.isOptional) {
      optionalPositional.add(paramType);
    } else {
      positional.add(paramType);
    }
  }

  final fn = normalizeRuntimeType(
    FunctionRuntimeType(
      returnType: returnType,
      positionalParameterTypes: positional,
      optionalPositionalParameterTypes: optionalPositional,
      namedParameterTypes: named,
      requiredNamedParameters: requiredNamed,
      typeParameterNames: tpNames,
      typeParameterBounds: tpBounds,
      typeParameterCount: tpNames.length,
    ),
  );
  if (!suffix.isNullable) return fn;
  if (fn is NullableRuntimeType) return fn;
  final n = fn.name;
  if (n == 'dynamic' || n == 'void' || n == 'Null' || n.endsWith('?')) {
    return fn;
  }
  return normalizeRuntimeType(NullableRuntimeType(fn));
}

/// Runtime representation of a function typedef declaration
/// (`typedef F<T> = R Function(...);` or desugared legacy `typedef R F<T>(...);`).
///
/// Preserves the typedef's type parameter names, [SGenericFunctionType] AST, and
/// declaring [Environment] so usages like `f is F1<int>` vs `f is F1<bool>` can
/// instantiate the typedef with concrete type arguments and perform structural
/// [FunctionRuntimeType] subtype checks.
class FunctionTypedefType implements RuntimeType {
  @override
  final String name;
  final List<String> typeParameterNames;
  final List<STypeParameter> typeParameterDeclarations;
  final SGenericFunctionType functionType;
  final Environment declaringEnvironment;
  final int requiredPositional;
  final int maxPositional;

  FunctionTypedefType({
    required this.name,
    required this.typeParameterNames,
    this.typeParameterDeclarations = const [],
    required this.functionType,
    required this.declaringEnvironment,
    required this.requiredPositional,
    required this.maxPositional,
  });

  /// Instantiates this typedef's function signature with [typeArgs], binding
  /// any missing type arguments to `dynamic`.
  FunctionRuntimeType resolveWithArgs(
    List<RuntimeType> typeArgs, {
    required RuntimeType Function(SAstNode?, Environment) resolver,
  }) {
    final innerTps = functionType.typeParameters?.typeParameters;
    final env =
        (typeParameterNames.isEmpty && (innerTps == null || innerTps.isEmpty))
        ? declaringEnvironment
        : Environment(enclosing: declaringEnvironment);
    RuntimeType safeResolve(SAstNode? node) {
      if (node == null) return const NamedRuntimeType('dynamic');
      try {
        return resolver(node, env);
      } catch (_) {
        return const NamedRuntimeType('dynamic');
      }
    }

    // Instantiate missing typedef type arguments to their declared bounds
    // (Dart's instantiate-to-bounds), with sibling placeholders in scope.
    final outerBounds = <RuntimeType?>[];
    for (var i = 0; i < typeParameterNames.length; i++) {
      env.define(typeParameterNames[i], TypeParameter(typeParameterNames[i]));
    }
    for (var i = 0; i < typeParameterNames.length; i++) {
      final tp = i < typeParameterDeclarations.length
          ? typeParameterDeclarations[i]
          : null;
      final bound = tp?.bound == null ? null : safeResolve(tp!.bound);
      outerBounds.add(bound);
      env.define(
        typeParameterNames[i],
        TypeParameter(typeParameterNames[i], bound: bound),
      );
    }
    for (var i = 0; i < typeParameterNames.length; i++) {
      final arg = i < typeArgs.length
          ? typeArgs[i]
          : outerBounds[i] ?? const NamedRuntimeType('dynamic');
      env.define(typeParameterNames[i], arg);
    }

    final innerNames = <String>[];
    final innerBounds = <RuntimeType?>[];
    if (innerTps != null) {
      // First define all placeholders so bounds can refer to siblings (and to
      // themselves, for F-bounded parameters).
      for (final tp in innerTps) {
        final tpName = tp.name?.name ?? '';
        innerNames.add(tpName);
        if (tpName.isNotEmpty) {
          env.define(tpName, TypeParameter(tpName));
        }
      }
      for (final tp in innerTps) {
        final tpName = tp.name?.name ?? '';
        if (tpName.isEmpty) continue;
        final bound = tp.bound != null ? safeResolve(tp.bound) : null;
        env.define(tpName, TypeParameter(tpName, bound: bound));
      }
      for (final tp in innerTps) {
        final tpName = tp.name?.name ?? '';
        final binding = tpName.isEmpty ? null : env.readBinding(tpName);
        innerBounds.add(binding is TypeParameter ? binding.bound : null);
      }
    }

    final returnType = safeResolve(functionType.returnType);
    final positional = <RuntimeType>[];
    final optionalPositional = <RuntimeType>[];
    final named = <String, RuntimeType>{};
    final requiredNamed = <String>{};
    for (final param
        in functionType.parameters?.parameters ?? const <SFormalParameter>[]) {
      final paramType =
          (param is SRegularFormalParameter
              ? functionTypedFormalParameterRuntimeType(
                  param,
                  env,
                  (node, e) => resolver(node, e),
                )
              : null) ??
          safeResolve(param.type);
      if (param.isNamed) {
        final name = param.name?.name ?? '';
        named[name] = paramType;
        if (param.isRequired) requiredNamed.add(name);
      } else if (param.isOptionalPositional) {
        optionalPositional.add(paramType);
      } else {
        positional.add(paramType);
      }
    }
    return normalizeRuntimeType(
      FunctionRuntimeType(
        returnType: returnType,
        positionalParameterTypes: positional,
        optionalPositionalParameterTypes: optionalPositional,
        namedParameterTypes: named,
        requiredNamedParameters: requiredNamed,
        typeParameterNames: innerNames,
        typeParameterBounds: innerBounds,
        typeParameterCount: innerNames.length,
      ),
    ) as FunctionRuntimeType;
  }

  /// Resolves this typedef to the structural function type it stands for,
  /// instantiating any generic parameters with `dynamic`.
  FunctionRuntimeType _resolvedFunctionType() => resolveWithArgs(
    const [],
    resolver: (node, env) => node == null
        ? const NamedRuntimeType('dynamic')
        : InterpretedFunction.resolveTypeAnnotationDynamic(
            node,
            env,
            preserveTypeArguments: true,
          ),
  );

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is FunctionTypedefType) {
      if (name == other.name) return true;
      return _resolvedFunctionType() == other._resolvedFunctionType();
    }
    if (other is FunctionRuntimeType) {
      return _resolvedFunctionType() == other;
    }
    if (other is NullableRuntimeType) {
      return other == this;
    }
    return false;
  }

  @override
  int get hashCode => _resolvedFunctionType().hashCode;

  @override
  bool isSubtypeOf(RuntimeType other, {Object? value}) {
    // A concrete (non-null) type is a subtype of `S?` exactly when it is a
    // subtype of `S`; without this unwrap, every direct comparison against
    // a stored nullable type argument answered false.
    if (other is NullableRuntimeType) {
      return isSubtypeOf(other.inner, value: value);
    }
    if (isTopTypeName(other.name) || other.name == 'Function') return true;
    if (other is FunctionRuntimeType) {
      return _resolvedFunctionType().isSubtypeOf(other, value: value);
    }
    if (other is BridgedClass && other.nativeType == Function) {
      final req = other.typedefRequiredPositional;
      if (req == null) return true;
      return requiredPositional <= req && req <= maxPositional;
    }
    return name == other.name;
  }

  @override
  String toString() => name;
}
