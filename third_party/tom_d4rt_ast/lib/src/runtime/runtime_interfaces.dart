import 'dart:async';

import 'bridge/bridged_types.dart';

/// Common interface for types defined at runtime (interpreted or bridged).
abstract class RuntimeType implements Type {
  /// The name of the type.
  String get name;

  /// Checks if this type is a subtype of [other].
  bool isSubtypeOf(RuntimeType other, {Object? value});
}

/// Implemented by nominal classes that can substitute applied type arguments
/// through their supertype graph (`C<int> <: SomeInterface<int>`).
abstract class AppliedSubtypeSupport {
  bool isSubtypeOfApplied(
    AppliedRuntimeType other,
    List<RuntimeType> selfArgs,
  );

  /// The type arguments a raw use of this class stands for
  /// (instantiate-to-bounds for an interpreted generic class).
  List<RuntimeType> get defaultAppliedTypeArguments;
}

/// True for the names that denote a TOP TYPE — one every value inhabits.
///
/// `dynamic`, `Object`, `Object?` and `void`. Treating them as "matches
/// anything" keeps a comparison permissive exactly where Dart's own
/// assignability is permissive, which matters most on annotations the
/// interpreter can only resolve coarsely.
///
/// **One predicate, because three used to disagree.** SCD90 measured the
/// question `X <: <top>` across the implementations of [RuntimeType] and found
/// [NamedRuntimeType] and `TypeParameter` answering `true` for all of
/// `Object` / `dynamic` / `void`, while `BridgedClass` answered `true` only for
/// a `BridgedClass` named `Object` — false for `dynamic`, for `void`, and for
/// every [NamedRuntimeType] target including `Object`, which is the sentinel
/// this very file documents as how `dynamic` is spelled when a richer type
/// object is unavailable. Five of six cells wrong in one implementation, right
/// in the others. So the fix is one shared answer rather than a fourth private
/// copy of it.
///
/// `Object?` is included although nothing was measured spelling it: a type
/// whose name is literally `Object?` can only be the nullable top type, so
/// admitting it cannot be wrong, and omitting it would be the next asymmetry.
bool isTopTypeName(String n) =>
    n == 'dynamic' || n == 'Object' || n == 'Object?' || n == 'void';

/// Deprecated spelling kept for the structural helpers below, which read better
/// with the old name at their call sites.
bool _isWildcardTypeName(String n) => isTopTypeName(n);

/// Structural field/parameter compatibility used by [FunctionRuntimeType] and
/// [RecordRuntimeType]. Independent of the concrete [RuntimeType] class so it
/// works uniformly across bridged classes, named sentinels, and nested
/// function/record types (where the concrete `isSubtypeOf` implementations do
/// not know about each other).
bool _runtimeTypeCompatible(RuntimeType sub, RuntimeType sup) {
  if (sub.name == 'Never') return true;
  if (_isWildcardTypeName(sup.name)) return true;
  if (_isWildcardTypeName(sub.name)) return false;
  // ghissues23: a field written `T?` admits `Null` and what `T` admits; a
  // nullable type is a subtype of a non-nullable one only through a top type.
  if (sup is NullableRuntimeType) {
    if (sub.name == 'Null') return true;
    return _runtimeTypeCompatible(
      sub is NullableRuntimeType ? sub.inner : sub,
      sup.inner,
    );
  }
  if (sub is NullableRuntimeType) return sub.isSubtypeOf(sup);
  if (sub.name == sup.name) return true;
  return sub.isSubtypeOf(sup);
}

/// Contravariant parameter compatibility for [FunctionRuntimeType.isSubtypeOf].
/// Unlike [_runtimeTypeCompatible], a top type (`Object`, `dynamic`, `void`,
/// `Object?`) on the left side (`sub`) is NOT a wildcard: `int Function(bool)`
/// is not a subtype of `int Function(Object)` or `int Function(dynamic)`.
bool _functionParamCompatible(RuntimeType sub, RuntimeType sup) {
  if (sub.name == 'Never') return true;
  if (_isWildcardTypeName(sup.name)) return true;
  if (_isWildcardTypeName(sub.name)) return false;
  if (sup is NullableRuntimeType) {
    if (sub.name == 'Null') return true;
    return _functionParamCompatible(
      sub is NullableRuntimeType ? sub.inner : sub,
      sup.inner,
    );
  }
  if (sub is NullableRuntimeType) return sub.isSubtypeOf(sup);
  if (sub.name == sup.name) return true;
  return sub.isSubtypeOf(sup);
}

/// A type written with `?` where the type is part of a structural type — a
/// record field such as the `int?` of `(String, int?)`.
///
/// ghissues23: the resolvers return the class a name stands for, without the
/// annotation's `?` (callers that check a binding read `question` themselves),
/// so a record's nullable field became non-nullable and refused `null`. A
/// record field has no caller of its own to read it, so the record type
/// carries it.
class NullableRuntimeType implements RuntimeType {
  /// The type without the `?`.
  final RuntimeType inner;

  const NullableRuntimeType(this.inner);

  @override
  String get name => '${inner.name}?';

  @override
  bool isSubtypeOf(RuntimeType other, {Object? value}) {
    if (other is NullableRuntimeType) {
      return _runtimeTypeCompatible(inner, other.inner);
    }
    return _isWildcardTypeName(other.name);
  }

  /// ghissues80: structural, as Dart's `Type ==` - `List<String?>` built in
  /// two places is one type.
  @override
  bool operator ==(Object other) =>
      other is NullableRuntimeType && other.inner == inner;

  @override
  int get hashCode => Object.hash(NullableRuntimeType, inner);

  @override
  String toString() => name;
}

/// A minimal, self-contained [RuntimeType] identified purely by name. Used as a
/// sentinel for `dynamic` return/parameter types when a richer type object is
/// unavailable, and as a fallback for parameter types the resolver cannot map
/// to a concrete class.
class NamedRuntimeType implements RuntimeType {
  @override
  final String name;

  const NamedRuntimeType(this.name);

  @override
  bool isSubtypeOf(RuntimeType other, {Object? value}) {
    // A concrete (non-null) type is a subtype of `S?` exactly when it is a
    // subtype of `S`; without this unwrap, every direct comparison against
    // a stored nullable type argument answered false.
    if (other is NullableRuntimeType) {
      return isSubtypeOf(other.inner, value: value);
    }
    if (_isWildcardTypeName(name) || _isWildcardTypeName(other.name)) {
      return true;
    }
    if ((name == 'int' || name == 'double') && other.name == 'num') {
      return true;
    }
    return name == other.name;
  }

  @override
  bool operator ==(Object other) =>
      other is NamedRuntimeType && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => name;
}

/// Canonical runtime-type sentinels used by type normalization. Constructed
/// as [BridgedClass]es whose `nativeType` and `name` match the standard
/// library bridges, so `==` (nativeType + name) agrees with them.
final RuntimeType canonicalNeverType = BridgedClass(
  nativeType: Never,
  name: 'Never',
);
final RuntimeType canonicalNullType = BridgedClass(
  nativeType: Null,
  name: 'Null',
);
final RuntimeType canonicalVoidType = BridgedClass(
  nativeType: Null,
  name: 'void',
);
final RuntimeType canonicalObjectType = BridgedClass(
  nativeType: Object,
  name: 'Object',
);
final RuntimeType canonicalFutureType = BridgedClass(
  nativeType: Future,
  name: 'Future',
);

/// True when [t] (already normalized) includes `null` in its value set.
bool _typeIncludesNull(RuntimeType t) {
  if (t is NullableRuntimeType) return true;
  if (t is FutureOrRuntimeType) return _typeIncludesNull(t.inner);
  final n = t.name;
  return n == 'dynamic' ||
      n == 'void' ||
      n == 'Null' ||
      n == 'Object?' ||
      n.endsWith('?');
}

/// Substitutes [TypeParameter] references named in [subst] throughout a
/// structural runtime type. Respects shadowing by nested generic function
/// type parameters.
RuntimeType _substituteRuntimeTypeParameters(
  RuntimeType type,
  Map<String, RuntimeType> subst,
) {
  if (subst.isEmpty) return type;
  if (type is TypeParameter) return subst[type.name] ?? type;
  if (type is NullableRuntimeType) {
    final inner = _substituteRuntimeTypeParameters(type.inner, subst);
    return identical(inner, type.inner) ? type : NullableRuntimeType(inner);
  }
  if (type is FutureOrRuntimeType) {
    final inner = _substituteRuntimeTypeParameters(type.inner, subst);
    return identical(inner, type.inner) ? type : FutureOrRuntimeType(inner);
  }
  if (type is AppliedRuntimeType) {
    return AppliedRuntimeType(
      _substituteRuntimeTypeParameters(type.baseType, subst),
      [
        for (final a in type.typeArguments)
          _substituteRuntimeTypeParameters(a, subst),
      ],
    );
  }
  if (type is RecordRuntimeType) {
    return RecordRuntimeType(
      positionalFieldTypes: [
        for (final f in type.positionalFieldTypes)
          _substituteRuntimeTypeParameters(f, subst),
      ],
      namedFieldTypes: {
        for (final e in type.namedFieldTypes.entries)
          e.key: _substituteRuntimeTypeParameters(e.value, subst),
      },
    );
  }
  if (type is FunctionRuntimeType) {
    final innerSubst = Map<String, RuntimeType>.of(subst);
    for (final name in type.typeParameterNames) {
      innerSubst.remove(name);
    }
    return FunctionRuntimeType(
      returnType: _substituteRuntimeTypeParameters(type.returnType, innerSubst),
      positionalParameterTypes: [
        for (final p in type.positionalParameterTypes)
          _substituteRuntimeTypeParameters(p, innerSubst),
      ],
      optionalPositionalParameterTypes: [
        for (final p in type.optionalPositionalParameterTypes)
          _substituteRuntimeTypeParameters(p, innerSubst),
      ],
      namedParameterTypes: {
        for (final e in type.namedParameterTypes.entries)
          e.key: _substituteRuntimeTypeParameters(e.value, innerSubst),
      },
      requiredNamedParameters: type.requiredNamedParameters,
      typeParameterNames: type.typeParameterNames,
      typeParameterBounds: [
        for (final b in type.typeParameterBounds)
          b == null ? null : _substituteRuntimeTypeParameters(b, innerSubst),
      ],
      typeParameterCount: type._legacyTypeParameterCount,
      isUntyped: type._isUntyped,
    );
  }
  return type;
}

/// Dart's runtime type normalization (NORM) applied to the runtime model.
///
/// Keeps `Type` objects / runtime types in canonical form so structural
/// equality (`==`) reflects Dart's type equality: `T?? == T?`,
/// `Never? == Null`, `Top? == Top`, `FutureOr<Top> == Top`,
/// `FutureOr<Object> == Object`, `FutureOr<Never> == Future<Never>`,
/// `FutureOr<Null> == Future<Null>?`, and generic function type bounds are
/// normalized (including occurrences of Never-bounded type parameters).
RuntimeType normalizeRuntimeType(RuntimeType type) {
  if (type is NamedRuntimeType) {
    switch (type.name) {
      case 'dynamic':
        return type;
      case 'void':
        return canonicalVoidType;
      case 'Null':
        return canonicalNullType;
      case 'Never':
        return canonicalNeverType;
      case 'Object':
        return canonicalObjectType;
      case 'Object?':
        return NullableRuntimeType(canonicalObjectType);
    }
    return type;
  }
  if (type is BridgedClass) {
    switch (type.name) {
      case 'dynamic':
        return const NamedRuntimeType('dynamic');
      case 'void':
        return canonicalVoidType;
      case 'Null':
        return canonicalNullType;
      case 'Never':
        return canonicalNeverType;
      case 'Object':
        return canonicalObjectType;
    }
    return type;
  }
  if (type is NullableRuntimeType) {
    final inner = normalizeRuntimeType(type.inner);
    if (inner is NullableRuntimeType) return inner;
    if (inner is FutureOrRuntimeType) {
      // FutureOr<T>? collapses when T's normalized type already includes null.
      if (_typeIncludesNull(inner.inner)) return inner;
      return NullableRuntimeType(inner);
    }
    final n = inner.name;
    if (n == 'Never') return canonicalNullType;
    if (n == 'Null') return inner;
    if (n == 'dynamic' || n == 'void' || n == 'Object?') return inner;
    return NullableRuntimeType(inner);
  }
  if (type is FutureOrRuntimeType) {
    RuntimeType inner = normalizeRuntimeType(type.inner);
    // Flatten nested FutureOr.
    while (inner is FutureOrRuntimeType) {
      inner = normalizeRuntimeType(inner.inner);
    }
    final n = inner.name;
    if (n == 'dynamic' || n == 'void' || n == 'Object?' || n == 'Object') {
      return inner;
    }
    if (n == 'Never') {
      return AppliedRuntimeType(canonicalFutureType, [inner]);
    }
    if (n == 'Null') {
      return NullableRuntimeType(
        AppliedRuntimeType(canonicalFutureType, [inner]),
      );
    }
    return FutureOrRuntimeType(inner);
  }
  if (type is AppliedRuntimeType) {
    final base = normalizeRuntimeType(type.baseType);
    final args = [for (final a in type.typeArguments) normalizeRuntimeType(a)];
    // For interpreted classes, `C<dynamic>` denotes the raw class type just
    // like `C` does (and `C().runtimeType` reports the bare class).
    if (base is! BridgedClass &&
        args.isNotEmpty &&
        args.every((a) => a.name == 'dynamic')) {
      return base;
    }
    return AppliedRuntimeType(base, args);
  }
  if (type is RecordRuntimeType) {
    return RecordRuntimeType(
      positionalFieldTypes: [
        for (final f in type.positionalFieldTypes) normalizeRuntimeType(f),
      ],
      namedFieldTypes: {
        for (final e in type.namedFieldTypes.entries)
          e.key: normalizeRuntimeType(e.value),
      },
    );
  }
  if (type is FunctionRuntimeType) {
    if (type._isUntyped) return type;
    final count = type.typeParameterCount;
    final names = <String>[
      for (var i = 0; i < count; i++) type._typeParameterNameAt(i),
    ];
    final rawBounds = <RuntimeType?>[
      for (var i = 0; i < count; i++) type._typeParameterBoundAt(i),
    ];
    final neverNames = <String>{};
    final normBounds = List<RuntimeType?>.filled(count, null);
    var changed = true;
    while (changed) {
      changed = false;
      final subst = <String, RuntimeType>{
        for (final n in neverNames) n: canonicalNeverType,
      };
      for (var i = 0; i < count; i++) {
        final raw = rawBounds[i];
        if (raw == null) {
          normBounds[i] = null;
          continue;
        }
        final substituted = _substituteRuntimeTypeParameters(raw, subst);
        final nb = normalizeRuntimeType(substituted);
        if (nb.name == 'Never' ||
            (nb is TypeParameter && neverNames.contains(nb.name))) {
          if (neverNames.add(names[i])) changed = true;
          normBounds[i] = canonicalNeverType;
        } else {
          normBounds[i] = nb;
        }
      }
    }
    final occurrenceSubst = <String, RuntimeType>{
      for (final n in neverNames) n: canonicalNeverType,
    };
    RuntimeType normOcc(RuntimeType t) => normalizeRuntimeType(
      _substituteRuntimeTypeParameters(t, occurrenceSubst),
    );
    return FunctionRuntimeType(
      returnType: normOcc(type.returnType),
      positionalParameterTypes: [
        for (final p in type.positionalParameterTypes) normOcc(p),
      ],
      optionalPositionalParameterTypes: [
        for (final p in type.optionalPositionalParameterTypes) normOcc(p),
      ],
      namedParameterTypes: {
        for (final e in type.namedParameterTypes.entries)
          e.key: normOcc(e.value),
      },
      requiredNamedParameters: type.requiredNamedParameters,
      typeParameterNames: type.typeParameterNames,
      typeParameterBounds: [
        for (final b in normBounds) b == null ? null : normOcc(b),
      ],
      typeParameterCount: type._legacyTypeParameterCount,
      isUntyped: false,
      returnTypeIsUnknown: type.returnTypeIsUnknown,
    );
  }
  return type;
}

/// Replaces unresolved [TypeParameter] placeholders with their declared bound,
/// or `dynamic` when unbounded. Used when reifying the runtime type of an
/// instance created from a generic body whose parameter was not explicitly
/// instantiated.
RuntimeType resolveTypeParameterPlaceholders(RuntimeType type) {
  if (type is TypeParameter) {
    final bound = type.bound;
    return bound == null
        ? const NamedRuntimeType('dynamic')
        : resolveTypeParameterPlaceholders(bound);
  }
  if (type is NullableRuntimeType) {
    final inner = resolveTypeParameterPlaceholders(type.inner);
    return identical(inner, type.inner) ? type : NullableRuntimeType(inner);
  }
  if (type is FutureOrRuntimeType) {
    final inner = resolveTypeParameterPlaceholders(type.inner);
    return identical(inner, type.inner) ? type : FutureOrRuntimeType(inner);
  }
  if (type is AppliedRuntimeType) {
    final base = resolveTypeParameterPlaceholders(type.baseType);
    final args = [
      for (final a in type.typeArguments) resolveTypeParameterPlaceholders(a),
    ];
    return AppliedRuntimeType(base, args);
  }
  if (type is RecordRuntimeType) {
    return RecordRuntimeType(
      positionalFieldTypes: [
        for (final f in type.positionalFieldTypes)
          resolveTypeParameterPlaceholders(f),
      ],
      namedFieldTypes: {
        for (final e in type.namedFieldTypes.entries)
          e.key: resolveTypeParameterPlaceholders(e.value),
      },
    );
  }
  return type;
}

/// Structural equality of runtime types, treating [TypeParameter]s as
/// alpha-renamable by the index maps [leftVars] and [rightVars]. [nextId]
/// supplies fresh canonical ids for type parameters introduced by nested
/// generic function types.
bool _runtimeTypeStructurallyEqual(
  RuntimeType a,
  RuntimeType b,
  Map<String, int> leftVars,
  Map<String, int> rightVars,
  List<int> nextId,
) {
  if (identical(a, b)) return true;
  if (a is TypeParameter || b is TypeParameter) {
    if (a is! TypeParameter || b is! TypeParameter) return false;
    final ai = leftVars[a.name];
    final bi = rightVars[b.name];
    if (ai != null || bi != null) return ai != null && ai == bi;
    return a.name == b.name;
  }
  // Compare structural types in normalized form: type equality in Dart is
  // defined on NORM types (`Never?` is `Null`, `FutureOr<Object>` is `Object`,
  // generic bounds are normalized, ...).
  a = normalizeRuntimeType(a);
  b = normalizeRuntimeType(b);
  if (identical(a, b)) return true;
  if (a is TypeParameter || b is TypeParameter) {
    if (a is! TypeParameter || b is! TypeParameter) return false;
    final ai = leftVars[a.name];
    final bi = rightVars[b.name];
    if (ai != null || bi != null) return ai != null && ai == bi;
    return a.name == b.name;
  }
  if (a is NullableRuntimeType || b is NullableRuntimeType) {
    if (a is! NullableRuntimeType || b is! NullableRuntimeType) return false;
    return _runtimeTypeStructurallyEqual(
      a.inner,
      b.inner,
      leftVars,
      rightVars,
      nextId,
    );
  }
  if (a is AppliedRuntimeType || b is AppliedRuntimeType) {
    if (a is! AppliedRuntimeType || b is! AppliedRuntimeType) return false;
    if (a.typeArguments.length != b.typeArguments.length) return false;
    if (!_runtimeTypeStructurallyEqual(
      a.baseType,
      b.baseType,
      leftVars,
      rightVars,
      nextId,
    )) {
      return false;
    }
    for (var i = 0; i < a.typeArguments.length; i++) {
      if (!_runtimeTypeStructurallyEqual(
        a.typeArguments[i],
        b.typeArguments[i],
        leftVars,
        rightVars,
        nextId,
      )) {
        return false;
      }
    }
    return true;
  }
  if (a is FunctionRuntimeType || b is FunctionRuntimeType) {
    if (a is! FunctionRuntimeType || b is! FunctionRuntimeType) return false;
    return a._equalsWith(b, leftVars, rightVars, nextId);
  }
  if (a is RecordRuntimeType || b is RecordRuntimeType) {
    if (a is! RecordRuntimeType || b is! RecordRuntimeType) return false;
    if (a.positionalFieldTypes.length != b.positionalFieldTypes.length ||
        a.namedFieldTypes.length != b.namedFieldTypes.length) {
      return false;
    }
    for (var i = 0; i < a.positionalFieldTypes.length; i++) {
      if (!_runtimeTypeStructurallyEqual(
        a.positionalFieldTypes[i],
        b.positionalFieldTypes[i],
        leftVars,
        rightVars,
        nextId,
      )) {
        return false;
      }
    }
    for (final entry in a.namedFieldTypes.entries) {
      final other = b.namedFieldTypes[entry.key];
      if (other == null ||
          !_runtimeTypeStructurallyEqual(
            entry.value,
            other,
            leftVars,
            rightVars,
            nextId,
          )) {
        return false;
      }
    }
    return true;
  }
  if (a is FutureOrRuntimeType || b is FutureOrRuntimeType) {
    if (a is! FutureOrRuntimeType || b is! FutureOrRuntimeType) return false;
    return _runtimeTypeStructurallyEqual(
      a.inner,
      b.inner,
      leftVars,
      rightVars,
      nextId,
    );
  }
  if (a is NamedRuntimeType || b is NamedRuntimeType) {
    if (a is NamedRuntimeType && b is NamedRuntimeType) {
      return a.name == b.name;
    }
    final named = a is NamedRuntimeType ? a : b as NamedRuntimeType;
    final other = a is NamedRuntimeType ? b : a;
    if (other is BridgedClass) return named.name == other.name;
    return false;
  }
  return a == b;
}

/// Renames [TypeParameter] references named in [map] to [NamedRuntimeType]s
/// with the mapped names, recursively through structural runtime types.
RuntimeType _renameRuntimeTypeParameters(
  RuntimeType type,
  Map<String, String> map,
) {
  if (map.isEmpty) return type;
  if (type is TypeParameter) {
    final mapped = map[type.name];
    return mapped == null ? type : NamedRuntimeType(mapped);
  }
  if (type is NullableRuntimeType) {
    final inner = _renameRuntimeTypeParameters(type.inner, map);
    return identical(inner, type.inner) ? type : NullableRuntimeType(inner);
  }
  if (type is AppliedRuntimeType) {
    return AppliedRuntimeType(
      _renameRuntimeTypeParameters(type.baseType, map),
      [
        for (final arg in type.typeArguments)
          _renameRuntimeTypeParameters(arg, map),
      ],
    );
  }
  if (type is FutureOrRuntimeType) {
    return FutureOrRuntimeType(_renameRuntimeTypeParameters(type.inner, map));
  }
  if (type is RecordRuntimeType) {
    return RecordRuntimeType(
      positionalFieldTypes: [
        for (final field in type.positionalFieldTypes)
          _renameRuntimeTypeParameters(field, map),
      ],
      namedFieldTypes: {
        for (final entry in type.namedFieldTypes.entries)
          entry.key: _renameRuntimeTypeParameters(entry.value, map),
      },
    );
  }
  if (type is FunctionRuntimeType) {
    final innerMap = Map<String, String>.of(map);
    for (final name in type.typeParameterNames) {
      innerMap.remove(name);
    }
    return FunctionRuntimeType(
      returnType: _renameRuntimeTypeParameters(type.returnType, innerMap),
      positionalParameterTypes: [
        for (final p in type.positionalParameterTypes)
          _renameRuntimeTypeParameters(p, innerMap),
      ],
      optionalPositionalParameterTypes: [
        for (final p in type.optionalPositionalParameterTypes)
          _renameRuntimeTypeParameters(p, innerMap),
      ],
      namedParameterTypes: {
        for (final entry in type.namedParameterTypes.entries)
          entry.key: _renameRuntimeTypeParameters(entry.value, innerMap),
      },
      requiredNamedParameters: type.requiredNamedParameters,
      typeParameterNames: type.typeParameterNames,
      typeParameterBounds: [
        for (final bound in type.typeParameterBounds)
          bound == null ? null : _renameRuntimeTypeParameters(bound, innerMap),
      ],
      typeParameterCount: type._legacyTypeParameterCount,
      isUntyped: type._isUntyped,
    );
  }
  return type;
}

/// Runtime model of a function type such as `int Function(String, [double])` or
/// `void Function({int count})`. Subtyping is structural: return type
/// covariant, parameters contravariant, arities and named-parameter shape must
/// line up.
class FunctionRuntimeType implements RuntimeType {
  final RuntimeType returnType;
  final List<RuntimeType> positionalParameterTypes;
  final List<RuntimeType> optionalPositionalParameterTypes;
  final Map<String, RuntimeType> namedParameterTypes;

  /// The names of named parameters declared `required`.
  final Set<String> requiredNamedParameters;

  /// The names of this function type's own generic type parameters, in order.
  final List<String> typeParameterNames;

  /// The declared bounds of [typeParameterNames], parallel to it; null entries
  /// stand for unbounded parameters.
  final List<RuntimeType?> typeParameterBounds;

  /// Legacy arity field used by callers that only know the count (and by
  /// [FunctionRuntimeType.untyped] with synthetic `T0..` names).
  final int _legacyTypeParameterCount;
  final bool _isUntyped;

  /// True when the return type comes from an unannotated closure/function
  /// whose return type the interpreter cannot infer statically. Such a return
  /// is treated permissively for subtype checks (unlike a declared `dynamic`).
  final bool returnTypeIsUnknown;

  const FunctionRuntimeType({
    required this.returnType,
    this.positionalParameterTypes = const [],
    this.optionalPositionalParameterTypes = const [],
    this.namedParameterTypes = const {},
    this.requiredNamedParameters = const {},
    this.typeParameterNames = const [],
    this.typeParameterBounds = const [],
    int typeParameterCount = 0,
    bool isUntyped = false,
    this.returnTypeIsUnknown = false,
  }) : _legacyTypeParameterCount = typeParameterCount,
       _isUntyped = isUntyped;

  /// The number of generic type parameters this function type declares.
  int get typeParameterCount => typeParameterNames.isNotEmpty
      ? typeParameterNames.length
      : _legacyTypeParameterCount;

  String _typeParameterNameAt(int index) =>
      index < typeParameterNames.length ? typeParameterNames[index] : 'T$index';

  RuntimeType? _typeParameterBoundAt(int index) =>
      index < typeParameterBounds.length ? typeParameterBounds[index] : null;

  /// A function type with no declared shape — used as the default for callables
  /// whose parameter/return annotations could not be resolved. It matches any
  /// other function type.
  factory FunctionRuntimeType.untyped() => const FunctionRuntimeType(
    returnType: NamedRuntimeType('dynamic'),
    isUntyped: true,
  );

  @override
  String get name {
    final params = <String>[
      ...positionalParameterTypes.map((t) => t.name),
      if (optionalPositionalParameterTypes.isNotEmpty)
        '[${optionalPositionalParameterTypes.map((t) => t.name).join(', ')}]',
      if (namedParameterTypes.isNotEmpty)
        '{${namedParameterTypes.entries.map((e) => '${requiredNamedParameters.contains(e.key) ? 'required ' : ''}${e.value.name} ${e.key}').join(', ')}}',
    ];
    final tps = typeParameterCount > 0
        ? '<${List.generate(typeParameterCount, (i) {
            final bound = _typeParameterBoundAt(i);
            final base = _typeParameterNameAt(i);
            return bound == null ? base : '$base extends ${bound.name}';
          }).join(', ')}>'
        : '';
    return '${returnType.name} Function$tps(${params.join(', ')})';
  }

  bool _equalsWith(
    FunctionRuntimeType other,
    Map<String, int> leftVars,
    Map<String, int> rightVars,
    List<int> nextId,
  ) {
    if (_isUntyped || other._isUntyped) {
      return _isUntyped && other._isUntyped;
    }
    if (typeParameterCount != other.typeParameterCount) return false;
    final leftScope = Map<String, int>.of(leftVars);
    final rightScope = Map<String, int>.of(rightVars);
    for (var i = 0; i < typeParameterCount; i++) {
      final id = nextId[0]++;
      final leftName = typeParameterNames.isNotEmpty
          ? typeParameterNames[i]
          : 'T$i';
      final rightName = other.typeParameterNames.isNotEmpty
          ? other.typeParameterNames[i]
          : 'T$i';
      leftScope[leftName] = id;
      rightScope[rightName] = id;
    }
    for (var i = 0; i < typeParameterCount; i++) {
      final leftBound = _typeParameterBoundAt(i);
      final rightBound = other._typeParameterBoundAt(i);
      if (leftBound == null || rightBound == null) {
        if (leftBound != null || rightBound != null) return false;
      } else if (!_runtimeTypeStructurallyEqual(
        leftBound,
        rightBound,
        leftScope,
        rightScope,
        nextId,
      )) {
        return false;
      }
    }
    if (!_runtimeTypeStructurallyEqual(
          returnType,
          other.returnType,
          leftScope,
          rightScope,
          nextId,
        ) ||
        positionalParameterTypes.length !=
            other.positionalParameterTypes.length ||
        optionalPositionalParameterTypes.length !=
            other.optionalPositionalParameterTypes.length ||
        namedParameterTypes.length != other.namedParameterTypes.length ||
        requiredNamedParameters.length !=
            other.requiredNamedParameters.length) {
      return false;
    }
    for (var i = 0; i < positionalParameterTypes.length; i++) {
      if (!_runtimeTypeStructurallyEqual(
        positionalParameterTypes[i],
        other.positionalParameterTypes[i],
        leftScope,
        rightScope,
        nextId,
      )) {
        return false;
      }
    }
    for (var i = 0; i < optionalPositionalParameterTypes.length; i++) {
      if (!_runtimeTypeStructurallyEqual(
        optionalPositionalParameterTypes[i],
        other.optionalPositionalParameterTypes[i],
        leftScope,
        rightScope,
        nextId,
      )) {
        return false;
      }
    }
    for (final entry in namedParameterTypes.entries) {
      final theirs = other.namedParameterTypes[entry.key];
      if (theirs == null ||
          !_runtimeTypeStructurallyEqual(
            entry.value,
            theirs,
            leftScope,
            rightScope,
            nextId,
          )) {
        return false;
      }
      if (requiredNamedParameters.contains(entry.key) !=
          other.requiredNamedParameters.contains(entry.key)) {
        return false;
      }
    }
    return true;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FunctionRuntimeType &&
          _equalsWith(other, const <String, int>{}, const <String, int>{}, [
            0,
          ]));

  @override
  int get hashCode {
    final namedKeys = namedParameterTypes.keys.toList()..sort();
    return Object.hash(
      _isUntyped,
      typeParameterCount,
      positionalParameterTypes.length,
      optionalPositionalParameterTypes.length,
      Object.hashAll(namedKeys),
      Object.hashAll(requiredNamedParameters.toList()..sort()),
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
    if (other is FunctionRuntimeType) {
      // An untyped function type matches any function and vice-versa.
      if (_isUntyped || other._isUntyped) return true;
      // Generic vs non-generic (and differing type-parameter arities) are
      // never subtypes of each other in Dart.
      if (typeParameterCount != other.typeParameterCount) return false;
      // Generic function type parameters must have equivalent bounds (after
      // alpha-renaming the parameters).
      final leftScope = <String, int>{};
      final rightScope = <String, int>{};
      final nextId = [0];
      final renameLeft = <String, String>{};
      for (var i = 0; i < typeParameterCount; i++) {
        final id = nextId[0]++;
        final leftName = typeParameterNames.isNotEmpty
            ? typeParameterNames[i]
            : 'T$i';
        final rightName = other.typeParameterNames.isNotEmpty
            ? other.typeParameterNames[i]
            : 'T$i';
        leftScope[leftName] = id;
        rightScope[rightName] = id;
        renameLeft[leftName] = rightName;
      }
      for (var i = 0; i < typeParameterCount; i++) {
        final leftBound = _typeParameterBoundAt(i);
        final rightBound = other._typeParameterBoundAt(i);
        if (leftBound == null || rightBound == null) {
          if (leftBound != null || rightBound != null) return false;
        } else if (!_runtimeTypeStructurallyEqual(
          leftBound,
          rightBound,
          leftScope,
          rightScope,
          nextId,
        )) {
          return false;
        }
      }
      // Return type is covariant. Unlike record-field compatibility,
      // `dynamic`/`void` on the left are top types, not wildcards: a
      // `dynamic Function(dynamic)` does not satisfy `int Function(int)`.
      // An unannotated closure's return type is unknown, not declared
      // `dynamic`, and stays permissive.
      if (!returnTypeIsUnknown &&
          !_functionParamCompatible(
            _renameRuntimeTypeParameters(returnType, renameLeft),
            other.returnType,
          )) {
        return false;
      }
      // Positional parameters (contravariant):
      // sub can require at most as many positional args as sup requires, and
      // must accept at least as many total positional args as sup allows.
      final subReq = positionalParameterTypes.length;
      final subTotal = subReq + optionalPositionalParameterTypes.length;
      final supReq = other.positionalParameterTypes.length;
      final supTotal = supReq + other.optionalPositionalParameterTypes.length;
      if (subReq > supReq || subTotal < supTotal) {
        return false;
      }
      RuntimeType subPosAt(int i) => i < subReq
          ? positionalParameterTypes[i]
          : optionalPositionalParameterTypes[i - subReq];
      RuntimeType supPosAt(int i) => i < supReq
          ? other.positionalParameterTypes[i]
          : other.optionalPositionalParameterTypes[i - supReq];
      for (var i = 0; i < supTotal; i++) {
        if (!_functionParamCompatible(
          supPosAt(i),
          _renameRuntimeTypeParameters(subPosAt(i), renameLeft),
        )) {
          return false;
        }
      }
      // Named parameters: every named parameter the supertype declares must be
      // present here with a contravariant-compatible type.
      for (final entry in other.namedParameterTypes.entries) {
        final mine = namedParameterTypes[entry.key];
        if (mine == null) return false;
        if (!_functionParamCompatible(
          entry.value,
          _renameRuntimeTypeParameters(mine, renameLeft),
        )) {
          return false;
        }
      }
      // A named parameter required by this subtype must also be required by
      // the supertype: a caller through the supertype may omit an optional
      // named parameter, which the subtype could not accept.
      for (final requiredName in requiredNamedParameters) {
        if (!other.requiredNamedParameters.contains(requiredName)) {
          return false;
        }
      }
      return true;
    }
    // GEN-125 / SCD136 — a function TYPEDEF is bridged as
    // `BridgedClass(nativeType: Function, name: typedef.name)`, so its name is
    // `VoidCallback`, never `Function`. The name is the one property of that
    // bridge deliberately not `Function`, so the nominal test below could
    // never match one and every Flutter callback was refused:
    //
    //     type 'dynamic Function()' is not a subtype of type 'VoidCallback?'
    //
    // Ask what the bridge IS rather than what it is called. This subsumes the
    // nominal test — `dart:core`'s own `Function` bridge carries
    // `nativeType: Function` too — and because the argument check, the return
    // check and `is`/`as` all route through here, one rule repairs all three.
    //
    // WHY THIS FILE MAY KNOW ABOUT `BridgedClass`, given that it is the
    // interface file everything else depends on: it already did. The line
    // below is a STRING GUESS about how bridges are named, which is the same
    // coupling in its worst form. Replacing a guess about an implementor with
    // a typed question to it removes knowledge from this file rather than
    // adding it.
    //
    // Deliberately arity-blind, exactly as the nominal test it subsumes was: a
    // bridged typedef carries `nativeType: Function` and nothing else, so
    // there is no signature here to check a closure against. Making the bridge
    // carry one is a generator change, tracked as scd137. Until then the
    // posture is the documented one — be permissive rather than reject working
    // callbacks.
    if (other is BridgedClass && other.nativeType == Function) {
      // SCD137 — when the bridge carries the typedef's positional arity, a
      // callable that PROVABLY cannot be invoked is refused here instead of
      // throwing later at the call, with a message that names neither the
      // parameter nor the typedef.
      //
      // The rule is deliberately the conservative one. Only the typedef's
      // REQUIRED count is checked: that is the one invocation shape it
      // guarantees, and rejecting on a possibility is how a working callback
      // gets refused. Optional positionals on the callable side count toward
      // what it can accept, so `(a, [b]) {}` serves a one-argument typedef.
      //
      // No arity means no opinion — scd136's acceptance, unchanged. Every
      // `.b.dart` generated before the generator carried signatures through is
      // in that state, so this is inert until both have shipped.
      final required = other.typedefRequiredPositional;
      if (required == null) return true;
      final minAccepted = positionalParameterTypes.length;
      final maxAccepted = minAccepted + optionalPositionalParameterTypes.length;
      return minAccepted <= required && required <= maxAccepted;
    }
    // Every function is a `Function` and an `Object`.
    return _isWildcardTypeName(other.name) || other.name == 'Function';
  }

  @override
  String toString() {
    final tps = typeParameterCount > 0
        ? '<${List.generate(typeParameterCount, (i) {
            final bound = _typeParameterBoundAt(i);
            final base = _typeParameterNameAt(i);
            return bound == null
                ? base
                : '$base extends ${vmRuntimeTypeName(bound)}';
          }).join(', ')}>'
        : '';
    final parts = <String>[
      ...positionalParameterTypes.map(vmRuntimeTypeName),
      if (optionalPositionalParameterTypes.isNotEmpty)
        '[${optionalPositionalParameterTypes.map(vmRuntimeTypeName).join(', ')}]',
      if (namedParameterTypes.isNotEmpty)
        '{${namedParameterTypes.entries.map((e) => '${requiredNamedParameters.contains(e.key) ? 'required ' : ''}${vmRuntimeTypeName(e.value)} ${e.key}').join(', ')}}',
    ];
    return '$tps(${parts.join(', ')}) => ${vmRuntimeTypeName(returnType)}';
  }
}

/// Runtime model of a record type such as `(int, String)` or
/// `(int, {String label})`. Subtyping requires an identical shape (same
/// positional arity, same named keys) with each field compatible.
class RecordRuntimeType implements RuntimeType {
  final List<RuntimeType> positionalFieldTypes;
  final Map<String, RuntimeType> namedFieldTypes;

  const RecordRuntimeType({
    this.positionalFieldTypes = const [],
    this.namedFieldTypes = const {},
  });

  @override
  String get name {
    final parts = <String>[
      ...positionalFieldTypes.map((t) => t.name),
      if (namedFieldTypes.isNotEmpty)
        '{${namedFieldTypes.entries.map((e) => '${e.value.name} ${e.key}').join(', ')}}',
    ];
    return '(${parts.join(', ')})';
  }

  @override
  bool isSubtypeOf(RuntimeType other, {Object? value}) {
    // A concrete (non-null) type is a subtype of `S?` exactly when it is a
    // subtype of `S`; without this unwrap, every direct comparison against
    // a stored nullable type argument answered false.
    if (other is NullableRuntimeType) {
      return isSubtypeOf(other.inner, value: value);
    }
    if (other is RecordRuntimeType) {
      if (positionalFieldTypes.length != other.positionalFieldTypes.length) {
        return false;
      }
      if (namedFieldTypes.length != other.namedFieldTypes.length) return false;
      for (var i = 0; i < positionalFieldTypes.length; i++) {
        if (!_runtimeTypeCompatible(
          positionalFieldTypes[i],
          other.positionalFieldTypes[i],
        )) {
          return false;
        }
      }
      for (final entry in other.namedFieldTypes.entries) {
        final mine = namedFieldTypes[entry.key];
        if (mine == null) return false;
        if (!_runtimeTypeCompatible(mine, entry.value)) return false;
      }
      return true;
    }
    // Every record is a `Record` and an `Object`.
    return _isWildcardTypeName(other.name) || other.name == 'Record';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! RecordRuntimeType) return false;
    if (positionalFieldTypes.length != other.positionalFieldTypes.length ||
        namedFieldTypes.length != other.namedFieldTypes.length) {
      return false;
    }
    for (var i = 0; i < positionalFieldTypes.length; i++) {
      if (positionalFieldTypes[i] != other.positionalFieldTypes[i]) {
        return false;
      }
    }
    for (final e in namedFieldTypes.entries) {
      if (other.namedFieldTypes[e.key] != e.value) return false;
    }
    return true;
  }

  @override
  int get hashCode {
    final keys = namedFieldTypes.keys.toList()..sort();
    return Object.hash(
      Object.hashAll(positionalFieldTypes),
      Object.hashAll(keys.map((k) => Object.hash(k, namedFieldTypes[k]))),
    );
  }

  @override
  String toString() => name;
}

/// Runtime model of a generic type applied to concrete type arguments, such as
/// `Box<int>` or `List<String>`. Preserves the applied type arguments at
/// runtime so `is Box<int>` and generic/collection return-type checks can
/// compare the arguments element-wise instead of collapsing to the raw base
/// type. Ports the applied-runtime-types half of upstream 1042fff.
///
/// Subtyping is base-then-arguments: the [baseType]s must be compatible
/// (wildcard / name-equality / base `isSubtypeOf`), then each declared type
/// argument on [other] is matched against the corresponding argument here. An
/// `other` argument named `dynamic`/`Object`/`void` acts as a wildcard. When
/// [other] is not itself an [AppliedRuntimeType] (a raw base type or a
/// structural function/record type), the comparison falls back to the base type
/// only — a `Box<int>` is still a `Box`, an `Object`, etc. Differing arities
/// also stay permissive, so coarsely-resolved (partially-applied) annotations
/// don't regress.
/// Sound null-safe subtype test (`sub <: sup`) used where the Dart language
/// semantics are load-bearing: applied type arguments, `is`/`as` against a
/// resolved [RuntimeType], and interface argument checks.
///
/// This differs from [_runtimeTypeCompatible] in the places that matter for
/// soundness: a top type on the LEFT of a subtype test is only a subtype of a
/// top type (so `<dynamic>[]` is not a `List<int>`), `Object` is not a supertype
/// of nullable types, and applied types compare their arguments covariantly and
/// recursively (so `A<Object>` is not an `A<int>` and `List<int>` is not a
/// `List<String>`).
bool isDartSubtype(RuntimeType sub, RuntimeType sup) {
  if (identical(sub, sup)) return true;
  final subName = sub.name;
  final supName = sup.name;
  if (subName == 'Never') return true;
  // Top types on the right accept anything (including nullable types like
  // `Object? <: void`). `Object` is deliberately NOT here: it is the
  // non-nullable top, so `null`/`T?` are not subtypes of it.
  if (supName == 'dynamic' || supName == 'Object?' || supName == 'void') {
    return true;
  }
  // Nullable supertype: unwrap the right-hand side and keep nullability.
  if (sup is NullableRuntimeType) {
    if (sub is NullableRuntimeType) {
      return isDartSubtype(sub.inner, sup.inner);
    }
    if (subName == 'Null') return true;
    return isDartSubtype(sub, sup.inner);
  }
  // A nullable type is only a subtype of a top type (or another nullable
  // handled above). It is a subtype of `FutureOr<T>` only when that union
  // itself includes null.
  if (sub is NullableRuntimeType) {
    if (sup is FutureOrRuntimeType) {
      return _typeIncludesNull(sup) &&
          isDartSubtype(sub.inner, sup);
    }
    return false;
  }
  // Top types on the left are only subtypes of top types (already handled).
  if (subName == 'dynamic' || subName == 'void' || subName == 'Object?') {
    return false;
  }
  if (subName == 'Null') {
    return supName == 'Null';
  }
  if (sup is FutureOrRuntimeType) {
    if (sub is FutureOrRuntimeType) {
      return isDartSubtype(sub.inner, sup.inner);
    }
    if (isDartSubtype(sub, sup.inner)) return true;
    if (sub is AppliedRuntimeType &&
        (sub.baseType.name == 'Future' ||
            sub.baseType.name == 'FutureOr') &&
        sub.typeArguments.isNotEmpty) {
      return isDartSubtype(sub.typeArguments.first, sup.inner);
    }
    if (subName == 'Future') return true; // raw Future<dynamic>
    return false;
  }
  if (sub is FutureOrRuntimeType) {
    if (sup is FutureOrRuntimeType) {
      return isDartSubtype(sub.inner, sup.inner);
    }
    // `FutureOr<T>` is the union `T | Future<T>`; every member must satisfy
    // the target. It is NOT a subtype merely because `T` is.
    return isDartSubtype(sub.inner, sup) &&
        isDartSubtype(
          AppliedRuntimeType(canonicalFutureType, [sub.inner]),
          sup,
        );
  }
  if (sub is TypeParameter) {
    final bound = sub.bound;
    if (bound != null) return isDartSubtype(bound, sup);
    return isDartSubtype(const NamedRuntimeType('Object?'), sup);
  }
  if (sup is TypeParameter) {
    return sub is TypeParameter && sub.name == sup.name;
  }
  if (sub is AppliedRuntimeType && sup is AppliedRuntimeType) {
    // An interpreted generic class relates to a supertype by SUBSTITUTING its
    // type arguments through the extends/implements/mixin clauses, not by
    // comparing its own argument list with the supertype's. For example
    // `class B<T> implements I<bool>` means `B<String> <: I<bool>`, and
    // `class C<U,V> extends A with B<V,U>` means `C<bool,int> <: B<int,bool>`.
    final subBase = sub.baseType;
    if (subBase is AppliedSubtypeSupport) {
      return (subBase as AppliedSubtypeSupport).isSubtypeOfApplied(
        sup,
        sub.typeArguments,
      );
    }
    if (!isDartSubtype(sub.baseType, sup.baseType)) return false;
    if (sub.typeArguments.length != sup.typeArguments.length) return false;
    for (var i = 0; i < sub.typeArguments.length; i++) {
      if (!isDartSubtype(sub.typeArguments[i], sup.typeArguments[i])) {
        return false;
      }
    }
    return true;
  }
  if (sub is AppliedRuntimeType) {
    return isDartSubtype(sub.baseType, sup);
  }
  if (sup is AppliedRuntimeType) {
    // A raw interpreted class is a subtype of an applied nominal target only
    // when the arguments it passes to that supertype satisfy the target's
    // arguments (`class B extends A<K>` is not an `A<String>`).
    if (sub is AppliedSubtypeSupport) {
      final support = sub as AppliedSubtypeSupport;
      return support.isSubtypeOfApplied(
        sup,
        support.defaultAppliedTypeArguments,
      );
    }
    // Raw nominal source versus applied target. Core primitives implement a
    // handful of well-known generic interfaces with known arguments; answer
    // those precisely, otherwise fall back to the base hierarchy.
    final baseName = sup.baseType.name;
    if (baseName == 'Comparable' && sup.typeArguments.length == 1) {
      final arg = sup.typeArguments[0].name;
      if (subName == 'String' && arg == 'String') return true;
      if ((subName == 'int' || subName == 'double') && arg == 'num') {
        return true;
      }
      if (subName == 'num' && arg == 'num') return true;
      if ((subName == 'DateTime' || subName == 'Duration') &&
          arg == subName) {
        return true;
      }
      return false;
    }
    if (baseName == 'Pattern' && subName == 'String') {
      return sup.typeArguments.isEmpty ||
          sup.typeArguments.every((a) => a.name == 'dynamic' || a.name == 'Object?');
    }
    return isDartSubtype(sub, sup.baseType);
  }
  // Structural types.
  if (sub is FunctionRuntimeType || sup is FunctionRuntimeType) {
    return sub.isSubtypeOf(sup);
  }
  if (sub is RecordRuntimeType || sup is RecordRuntimeType) {
    return sub.isSubtypeOf(sup);
  }
  // Nominal types: let the concrete RuntimeType implementation walk its
  // hierarchy (neither side is top here, so the looser wildcard handling in
  // NamedRuntimeType/BridgedClass cannot mask a mismatch).
  return sub.isSubtypeOf(sup);
}

/// Substitutes [TypeParameter]s named in [subst] through [type]'s structure.
/// Used for supertype arguments, applied bounds of raw types and generic
/// function signature instantiation.
RuntimeType substituteRuntimeType(
  RuntimeType type,
  Map<String, RuntimeType> subst,
) {
  if (subst.isEmpty) return type;
  if (type is TypeParameter) {
    return subst[type.name] ?? type;
  }
  if (type is NullableRuntimeType) {
    final inner = substituteRuntimeType(type.inner, subst);
    return identical(inner, type.inner) ? type : NullableRuntimeType(inner);
  }
  if (type is FutureOrRuntimeType) {
    final inner = substituteRuntimeType(type.inner, subst);
    return identical(inner, type.inner) ? type : FutureOrRuntimeType(inner);
  }
  if (type is AppliedRuntimeType) {
    final base = substituteRuntimeType(type.baseType, subst);
    final args = [
      for (final a in type.typeArguments) substituteRuntimeType(a, subst),
    ];
    return AppliedRuntimeType(base, args);
  }
  if (type is FunctionRuntimeType) {
    final innerSubst = Map<String, RuntimeType>.of(subst);
    for (final name in type.typeParameterNames) {
      innerSubst.remove(name);
    }
    return FunctionRuntimeType(
      returnType: substituteRuntimeType(type.returnType, innerSubst),
      positionalParameterTypes: [
        for (final p in type.positionalParameterTypes)
          substituteRuntimeType(p, innerSubst),
      ],
      optionalPositionalParameterTypes: [
        for (final p in type.optionalPositionalParameterTypes)
          substituteRuntimeType(p, innerSubst),
      ],
      namedParameterTypes: {
        for (final e in type.namedParameterTypes.entries)
          e.key: substituteRuntimeType(e.value, innerSubst),
      },
      requiredNamedParameters: type.requiredNamedParameters,
      typeParameterNames: type.typeParameterNames,
      typeParameterBounds: [
        for (final bound in type.typeParameterBounds)
          bound == null ? null : substituteRuntimeType(bound, innerSubst),
      ],
      typeParameterCount: type.typeParameterCount,
      isUntyped: type._isUntyped,
    );
  }
  if (type is RecordRuntimeType) {
    return RecordRuntimeType(
      positionalFieldTypes: [
        for (final f in type.positionalFieldTypes)
          substituteRuntimeType(f, subst),
      ],
      namedFieldTypes: {
        for (final e in type.namedFieldTypes.entries)
          e.key: substituteRuntimeType(e.value, subst),
      },
    );
  }
  return type;
}

/// Replaces uninferred [TypeParameter] placeholders with their declared bound
/// (or `dynamic` when unbounded), leaving a generic [FunctionRuntimeType]'s
/// own bound type parameters untouched.
RuntimeType eraseTypeParametersToBounds(
  RuntimeType type, [
  Set<String> boundNames = const <String>{},
]) {
  if (type is TypeParameter) {
    if (boundNames.contains(type.name)) return type;
    final b = type.bound;
    return b == null
        ? const NamedRuntimeType('dynamic')
        : eraseTypeParametersToBounds(b, boundNames);
  }
  if (type is NullableRuntimeType) {
    final inner = eraseTypeParametersToBounds(type.inner, boundNames);
    return identical(inner, type.inner)
        ? type
        : normalizeRuntimeType(NullableRuntimeType(inner));
  }
  if (type is FutureOrRuntimeType) {
    final inner = eraseTypeParametersToBounds(type.inner, boundNames);
    return identical(inner, type.inner)
        ? type
        : normalizeRuntimeType(FutureOrRuntimeType(inner));
  }
  if (type is AppliedRuntimeType) {
    final args = [
      for (final a in type.typeArguments)
        eraseTypeParametersToBounds(a, boundNames),
    ];
    return AppliedRuntimeType(type.baseType, args);
  }
  if (type is FunctionRuntimeType) {
    final innerBound = type.typeParameterNames.isEmpty
        ? boundNames
        : {...boundNames, ...type.typeParameterNames};
    return FunctionRuntimeType(
      returnType: eraseTypeParametersToBounds(type.returnType, innerBound),
      positionalParameterTypes: [
        for (final p in type.positionalParameterTypes)
          eraseTypeParametersToBounds(p, innerBound),
      ],
      optionalPositionalParameterTypes: [
        for (final p in type.optionalPositionalParameterTypes)
          eraseTypeParametersToBounds(p, innerBound),
      ],
      namedParameterTypes: {
        for (final e in type.namedParameterTypes.entries)
          e.key: eraseTypeParametersToBounds(e.value, innerBound),
      },
      requiredNamedParameters: type.requiredNamedParameters,
      typeParameterNames: type.typeParameterNames,
      typeParameterBounds: [
        for (final b in type.typeParameterBounds)
          b == null ? null : eraseTypeParametersToBounds(b, innerBound),
      ],
      typeParameterCount: type.typeParameterCount,
      isUntyped: type._isUntyped,
      returnTypeIsUnknown: type.returnTypeIsUnknown,
    );
  }
  if (type is RecordRuntimeType) {
    return RecordRuntimeType(
      positionalFieldTypes: [
        for (final f in type.positionalFieldTypes)
          eraseTypeParametersToBounds(f, boundNames),
      ],
      namedFieldTypes: {
        for (final e in type.namedFieldTypes.entries)
          e.key: eraseTypeParametersToBounds(e.value, boundNames),
      },
    );
  }
  return type;
}

class AppliedRuntimeType implements RuntimeType {
  final RuntimeType baseType;
  final List<RuntimeType> typeArguments;

  AppliedRuntimeType(this.baseType, List<RuntimeType> typeArguments)
    : typeArguments = List.unmodifiable(typeArguments);

  @override
  String get name =>
      '${baseType.name}<${typeArguments.map((t) => t.name).join(', ')}>';

  @override
  bool isSubtypeOf(RuntimeType other, {Object? value}) {
    // A concrete (non-null) type is a subtype of `S?` exactly when it is a
    // subtype of `S`; without this unwrap, every direct comparison against
    // a stored nullable type argument answered false.
    if (other is NullableRuntimeType) {
      return isSubtypeOf(other.inner, value: value);
    }
    if (other is AppliedRuntimeType || other is FutureOrRuntimeType) {
      return isDartSubtype(this, other);
    }
    // Comparing an applied type against a raw base / structural type: match on
    // the base type only.
    return isDartSubtype(baseType, other);
  }

  /// ghissues80 (GitHub #24): structural, as Dart's `Type ==`. Serverpod's
  /// generated `deserialize<T>` asks `T == List<String>`; the `T` a call bound
  /// and the literal are built separately, so identity answered false. The
  /// same base and equal arguments, in order, are the same type - equality,
  /// never subtyping (`List<int>`, `List<String>?` and `List<List<String>>`
  /// are not `List<String>`). Equal to the `runtimeType` of a collection a
  /// script wrote the same type arguments for ([WrittenCollectionType]).
  @override
  bool operator ==(Object other) {
    if (other is WrittenCollectionType) return other.toString() == name;
    if (other is! AppliedRuntimeType || other.baseType != baseType) {
      return false;
    }
    if (other.typeArguments.length != typeArguments.length) return false;
    for (var i = 0; i < typeArguments.length; i++) {
      final a = other.typeArguments[i];
      final b = typeArguments[i];
      if (a != b && !(a.name == 'dynamic' && b.name == 'dynamic')) {
        return false;
      }
    }
    return true;
  }

  @override
  // The spelling: equal applied types spell the same, and an equal
  // [WrittenCollectionType] hashes the same spelling.
  int get hashCode => name.hashCode;

  @override
  String toString() => name;
}

/// Common interface for values defined at runtime (interpreted or bridged instances).
abstract class RuntimeValue {
  /// The runtime type of this value.
  RuntimeType get valueType;

  /// Accesses a property or method of this value.
  Object? get(String name);

  /// Sets a property of this value.
  void set(String name, Object? value);
}

/// Marker for native objects produced by an interface-proxy factory that
/// wrap an [InterpretedInstance].
///
/// **Why this exists:** When a script subclasses a bridged type whose
/// downstream native API (e.g., `RenderObject.parentData = _MyParentData()`)
/// requires a native instance, a runtime registration produces a
/// `_InterpretedX` proxy that satisfies the native `is`-check. The original
/// [InterpretedInstance] is cached on the proxy.
///
/// On the way back, the script may cast that proxy to its scripted subtype
/// (e.g., `child.parentData! as _MyParentData`) and access user-defined
/// fields/methods on it. Without unwrap support the cast returns the bridged
/// proxy, and field access fails because the bridge knows nothing about the
/// scripted members.
///
/// Proxies that hold a back-reference to an interpreted instance should
/// implement this marker. `visitAsExpression` checks for it and unwraps
/// to [d4rtInstance] when the cast target name matches a class/mixin/
/// interface in the instance's class chain.
abstract class D4InterpretedProxy {
  /// The interpreted instance wrapped by this native proxy.
  Object get d4rtInstance;
}

/// ghissues29: a receiver proxy whose overridable members forward to the
/// script instance it stands for. A script's `super.m()` that reaches it must
/// run the native member, not forward to the script's override again, so the
/// interpreter runs such a call inside [d4rtSuperCall].
abstract class D4ReceiverProxy {
  /// Runs [call] - the native [member] (`name`, or `get name` for a getter) -
  /// with [member] not forwarded to the script.
  R d4rtSuperCall<R>(String member, R Function() call);
}

// ---------------------------------------------------------------------------
// ghissues67: the written type arguments of a collection a script creates.
//
// A script's `<String, int>{}` or `List<String>.empty()` is a native
// `Map<Object?, Object?>` / `List<Object?>`: the interpreter cannot
// instantiate a native collection with a script class as its type argument,
// and bridged code is written against the objects it receives today. So the
// collection stays as it is, and the type arguments it was written with are
// recorded beside it, for `is` / `as`, `runtimeType` and extension
// type-parameter binding to read. A collection without written type
// arguments has no record and is answered as before.
// ---------------------------------------------------------------------------

final Expando<List<RuntimeType>> _writtenCollectionTypeArguments = Expando(
  'd4rt.writtenCollectionTypeArguments',
);

/// Written type arguments of a native `Future<T>` / `Stream<T>` created by
/// the interpreter. Native futures and streams are returned unwrapped (so
/// `await` and stream iteration work directly) and carry erased host type
/// arguments, so the script's written argument is recorded beside them for
/// `FutureOr<T>` / generic async checks.
final Expando<List<RuntimeType>> _writtenAsyncTypeArguments = Expando(
  'd4rt.writtenAsyncTypeArguments',
);

void recordWrittenAsyncTypeArguments(
  Object? value,
  List<RuntimeType> typeArguments,
) {
  if (typeArguments.isEmpty) return;
  final recorded = List<RuntimeType>.unmodifiable(typeArguments);
  if (value is Future) {
    _writtenAsyncTypeArguments[value] = recorded;
  } else if (value is Stream) {
    _writtenAsyncTypeArguments[value] = recorded;
  }
}

List<RuntimeType>? writtenAsyncTypeArgumentsOf(Object? value) {
  if (value is Future) return _writtenAsyncTypeArguments[value];
  if (value is Stream) return _writtenAsyncTypeArguments[value];
  return null;
}

/// Records [typeArguments] as the written type arguments of [collection]
/// (a native `List`, `Set` or `Map`); one argument for a list or set, two for
/// a map. Any other value, or an argument count that does not fit, records
/// nothing.
void recordWrittenCollectionTypeArguments(
  Object? collection,
  List<RuntimeType> typeArguments,
) {
  final arity = collection is Map
      ? 2
      : (collection is List || collection is Set)
      ? 1
      : 0;
  if (arity == 0 || typeArguments.length != arity) return;
  _writtenCollectionTypeArguments[collection!] = List.unmodifiable(
    typeArguments,
  );
}

/// The written type arguments recorded for [collection], or null.
List<RuntimeType>? writtenCollectionTypeArgumentsOf(Object? collection) =>
    (collection is List || collection is Set || collection is Map)
    ? _writtenCollectionTypeArguments[collection!]
    : null;

/// Whether a collection written with the type argument [sub] is one with
/// the type argument [sup] (`List<sub>` is a `List<sup>`): Dart's subtype
/// rule, stricter than [_runtimeTypeCompatible], which takes a top type on
/// EITHER side as a match. A recorded argument is what the script wrote, so
/// `<dynamic>[] is List<int>` and `<int?>[] is List<Object>` are false as in
/// Dart.
bool writtenTypeArgumentIsSubtype(RuntimeType sub, RuntimeType sup) {
  return isDartSubtype(sub, sup);
}

/// [type] spelled the way the Dart VM spells it in error messages:
/// function types as `(A) => bool` (not `bool Function(A)`), applied types
/// as `List<B>`, nullable types with a trailing `?`.
String vmRuntimeTypeName(RuntimeType type) {
  if (type is FunctionRuntimeType) {
    final parts = <String>[
      ...type.positionalParameterTypes.map(vmRuntimeTypeName),
      if (type.optionalPositionalParameterTypes.isNotEmpty)
        '[${type.optionalPositionalParameterTypes.map(vmRuntimeTypeName).join(', ')}]',
      if (type.namedParameterTypes.isNotEmpty)
        '{${type.namedParameterTypes.entries.map((e) => '${vmRuntimeTypeName(e.value)} ${e.key}').join(', ')}}',
    ];
    return '(${parts.join(', ')}) => ${vmRuntimeTypeName(type.returnType)}';
  }
  if (type is AppliedRuntimeType) {
    return '${vmRuntimeTypeName(type.baseType)}<'
        '${type.typeArguments.map(vmRuntimeTypeName).join(', ')}>';
  }
  if (type is NullableRuntimeType) return '${vmRuntimeTypeName(type.inner)}?';
  if (type is FutureOrRuntimeType) {
    return 'FutureOr<${vmRuntimeTypeName(type.inner)}>';
  }
  return type.name;
}

/// The `runtimeType` of a collection a script wrote type arguments for:
/// the native class (`List`, `_Map`, `_Set`, ...) with the written
/// arguments, `List<String>` / `_Map<String, int>` as Dart prints them. A
/// script class can be an argument (`List<Point>`), which no native `Type`
/// the interpreter could construct can hold, so this is a [Type] of its own,
/// equal to another of the same spelling.
class WrittenCollectionType implements Type {
  /// The native class name, `List`, `_Map`, `_Set`, ...
  final String className;

  /// The written type arguments.
  final List<RuntimeType> typeArguments;

  WrittenCollectionType(this.className, this.typeArguments);

  /// [collection]'s written type, or null when it has none recorded.
  static WrittenCollectionType? of(Object? collection) {
    final arguments = writtenCollectionTypeArgumentsOf(collection);
    if (arguments == null) return null;
    final native = collection.runtimeType.toString();
    final open = native.indexOf('<');
    return WrittenCollectionType(
      open < 0 ? native : native.substring(0, open),
      arguments,
    );
  }

  @override
  String toString() =>
      '$className<${typeArguments.map((t) => t.name).join(', ')}>';

  /// Equal to another of the same spelling, and (ghissues80) to the
  /// [AppliedRuntimeType] a type literal or a type parameter holds -
  /// `<String>[].runtimeType == List<String>`, as in Dart.
  @override
  bool operator ==(Object other) => switch (other) {
    WrittenCollectionType() => other.toString() == toString(),
    AppliedRuntimeType() => other.name == toString(),
    _ => false,
  };

  @override
  int get hashCode => toString().hashCode;
}

/// Runtime model of `FutureOr<T>` (`dart:async`).
///
/// A value satisfies `FutureOr<T>` when it is `T` or a `Future` (whose own
/// type argument is unchecked — native futures carry no reified argument the
/// interpreter can read, so any future is accepted, matching how the engine
/// treats other coarsely-resolved wrappers). An unknown value type stays
/// permissive, consistent with the engine's handling of unresolvable types
/// elsewhere.
///
/// DARTNATIVE PATCH: upstream leaves `FutureOr` to the structural function
/// types and rejects a `T` value bound to a `FutureOr<T>` position; the union
/// is modelled here and consulted by the argument, return and `is` checks.
class FutureOrRuntimeType implements RuntimeType {
  final RuntimeType inner;

  FutureOrRuntimeType(this.inner);

  @override
  String get name => 'FutureOr<${inner.name}>';

  @override
  bool isSubtypeOf(RuntimeType other, {Object? value}) {
    // A concrete (non-null) type is a subtype of `S?` exactly when it is a
    // subtype of `S`; without this unwrap, every direct comparison against
    // a stored nullable type argument answered false.
    if (other is NullableRuntimeType) {
      return isSubtypeOf(other.inner, value: value);
    }
    if (other is FutureOrRuntimeType) {
      return inner.isSubtypeOf(other.inner, value: value);
    }
    return inner.isSubtypeOf(other, value: value);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    final a = normalizeRuntimeType(this);
    final b = other is RuntimeType ? normalizeRuntimeType(other) : other;
    if (a is FutureOrRuntimeType) {
      if (b is FutureOrRuntimeType) return a.inner == b.inner;
      return a.inner == b;
    }
    if (b is FutureOrRuntimeType) return a == b.inner;
    return a == b;
  }

  @override
  int get hashCode => normalizeRuntimeType(this).hashCode;

  @override
  String toString() => name;
}

/// Whether [value] is assignable to `FutureOr<inner>`.
///
/// Used by the operational check sites (argument, return and `is` checks)
/// that compare a value against an already-resolved [FutureOrRuntimeType]:
/// the lattice implementations do not model the union, so consulting them
/// directly would reject every `T` value passed to a `FutureOr<T>` position.
bool futureOrAcceptsValue(
  Object? value,
  RuntimeType? valueType,
  RuntimeType inner,
) {
  if (value == null) {
    return inner is NullableRuntimeType ||
        isTopTypeName(inner.name) ||
        inner.name == 'Null' ||
        (inner is FutureOrRuntimeType &&
            futureOrAcceptsValue(null, valueType, inner.inner));
  }
  final futureBase = valueType is AppliedRuntimeType
      ? valueType.baseType
      : valueType;
  final isFutureValue =
      value is Future ||
      (value is BridgedInstance && value.nativeObject is Future) ||
      (futureBase != null && futureBase.name == 'Future');
  if (isFutureValue) {
    if (isTopTypeName(inner.name)) return true;
    List<RuntimeType>? args;
    final writtenAsync = writtenAsyncTypeArgumentsOf(value);
    if (writtenAsync != null && writtenAsync.isNotEmpty) {
      args = writtenAsync;
    } else if (valueType is AppliedRuntimeType &&
        valueType.typeArguments.isNotEmpty) {
      args = valueType.typeArguments;
    } else if (value is BridgedInstance && value.typeArguments.isNotEmpty) {
      args = value.typeArguments;
    }
    if (args == null || args.isEmpty) return true;
    // A `FutureOr<T>` admits either a `T` or a `Future<T>`. When `T` is itself
    // a future type (e.g. `FutureOr<Future<void>>`), the value may satisfy the
    // union directly as a `T` even though its awaited type argument differs.
    final futureType = AppliedRuntimeType(canonicalFutureType, args);
    if (isDartSubtype(futureType, inner) ||
        futureType.isSubtypeOf(inner, value: value)) {
      return true;
    }
    return isDartSubtype(args.first, inner) ||
        args.first.isSubtypeOf(inner, value: value);
  }
  if (valueType == null) return true;
  if (inner is FutureOrRuntimeType) {
    return futureOrAcceptsValue(value, valueType, inner.inner);
  }
  return isDartSubtype(valueType, inner) ||
      valueType.isSubtypeOf(inner, value: value);
}
