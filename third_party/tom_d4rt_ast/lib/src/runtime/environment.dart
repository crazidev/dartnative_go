import 'dart:collection';

import 'package:tom_d4rt_ast/runtime.dart';
import 'package:tom_d4rt_ast/src/runtime/unbridged_reasons.dart';
import 'package:tom_d4rt_ast/src/runtime/utils/extensions/string.dart';

import 'declaration_registry.dart';

/// A wrapper for lazy-evaluated global getters with optional setter support.
///
/// When a [GlobalGetter] is stored in the environment and accessed via
/// [Environment.get], the getter function is invoked and the result is
/// returned. This enables lazy evaluation of global variables that may
/// not be initialized at registration time.
///
/// If a [setter] is provided, the [GlobalGetter] also supports assignment.
/// When assigned to via [Environment.assign], the setter function is called
/// instead of replacing the wrapper in the environment.
///
/// ## Example:
/// ```dart
/// // Read-only global getter
/// environment.define('vscode', GlobalGetter(() => VSCode.instance));
///
/// // Global getter with setter support
/// int _counter = 0;
/// environment.define('counter', GlobalGetter(
///   () => _counter,
///   setter: (value) => _counter = value as int,
/// ));
/// ```
class GlobalGetter {
  /// The getter function that returns the value when called.
  final Object? Function() getter;

  /// Optional setter function for assignment support.
  /// If null, assignment to this global is not supported.
  final void Function(Object? value)? setter;

  /// Creates a new global getter wrapper.
  ///
  /// [getter] The function that returns the current value.
  /// [setter] Optional function to handle assignment. If null, assignment
  ///   will throw an error.
  GlobalGetter(this.getter, {this.setter});

  /// Calls the getter and returns the result.
  Object? call() => getter();

  /// Whether this global getter supports assignment.
  bool get hasSetter => setter != null;
}

/// A `key → BridgedClass` map whose entries may be stored as **deferred
/// thunks** rather than pre-built classes.
///
/// Step #3 of the import-optimization plan (substrate for the generator's
/// lazy emission, plan step #17). [operator []] resolves a thunk on first
/// access and **memoizes** the built [BridgedClass], so a heavy class body
/// (its seven member maps and all adapter closures) is constructed at most
/// once. [containsKey] / [keys] / [length] only consult the thunk keys, so
/// probing for a name never forces a build.
///
/// Used both name-keyed (`K = String`, lexical lookup) and type-keyed
/// (`K = Type`, native-object resolution). Today every entry is a trivial
/// `() => alreadyBuiltClass` thunk (registration still hands over built
/// classes — behaviour unchanged); once the generator emits genuinely
/// deferred thunks, the heavy body is built only when the name/type is
/// first touched during interpretation.
///
/// Mirror of the same class in `tom_d4rt` `environment.dart`.
///
/// Public so the `D4rtRunner`-level registries (`_bridgedDefLookupByType` and
/// the pooled `_PackageBridgeBundle.bridgedDefLookupByType`) can be
/// thunk-backed too — the generator's lazy emission (import-optimization plan
/// step #17) stores a `Type → thunk` entry at registration time without
/// building the class.
class LazyBridgeRegistry<K> extends MapBase<K, BridgedClass> {
  final Map<K, BridgedClass Function()> _thunks = {};
  final Map<K, BridgedClass> _memo = {};

  /// Registers [key] as a deferred [thunk]. The [BridgedClass] is not built
  /// until [operator []] is first called for [key]; any previously memoized
  /// result is dropped so the new thunk wins.
  void putThunk(K key, BridgedClass Function() thunk) {
    _thunks[key] = thunk;
    _memo.remove(key);
  }

  /// Copies every deferred thunk (and any already-built memo) from [other]
  /// into this registry **without building** the unresolved thunks. Used to
  /// merge a pooled bundle's type lookup into a per-instance one (the lazy
  /// counterpart of `Map.addAll`, which would force a build via `forEach`).
  void addThunksFrom(LazyBridgeRegistry<K> other) {
    _thunks.addAll(other._thunks);
    _memo.addAll(other._memo);
  }

  @override
  BridgedClass? operator [](Object? key) {
    final cached = _memo[key];
    if (cached != null) return cached;
    final thunk = _thunks[key];
    if (thunk == null) return null;
    final built = thunk();
    _memo[key as K] = built;
    return built;
  }

  @override
  void operator []=(K key, BridgedClass value) {
    _thunks[key] = () => value;
    _memo[key] = value;
  }

  @override
  BridgedClass? remove(Object? key) {
    _thunks.remove(key);
    return _memo.remove(key);
  }

  @override
  bool get isEmpty => _thunks.isEmpty;

  @override
  bool get isNotEmpty => _thunks.isNotEmpty;

  @override
  int get length => _thunks.length;

  @override
  bool containsKey(Object? key) => _thunks.containsKey(key);

  @override
  Iterable<K> get keys => _thunks.keys;

  @override
  void clear() {
    _thunks.clear();
    _memo.clear();
  }
}

/// Represents the execution environment for interpreted code.
///
/// The Environment class manages variable bindings, function definitions,
/// class definitions, and bridged types for a specific scope. Environments
/// form a chain through their enclosing relationship, enabling lexical scoping.
///
/// ## Features:
/// - Variable and function storage
/// - Bridged class and enum registration
/// - Extension method management
/// - Prefixed imports support
/// - Scope chain traversal for name resolution
///
/// ## Example:
/// ```dart
/// final globalEnv = Environment();
/// final functionEnv = Environment(enclosing: globalEnv);
///
/// globalEnv.define('globalVar', 42);
/// functionEnv.define('localVar', 'hello');
///
/// // Will find 'globalVar' by traversing up the scope chain
/// final value = functionEnv.get('globalVar');
/// ```
class Environment {
  Environment? _enclosing;
  final Map<String, Object?> _values = {};

  /// Cached `'this'` binding when defined on this frame (set by [define]).
  /// Enables O(1) `'this'` detection during lexical walks without hashing `'this'`.
  Object? _thisBinding;

  /// Cell-backed bindings (Phase 3), lazily allocated so function/block/loop
  /// frames never allocate or probe a cells map. Deliberately disjoint from
  /// [_values]: a name lives in exactly one of the two maps.
  Map<String, STypeAnnotation>? _declaredTypeNodes;

  /// Records the declared type annotation for [name] in this frame (used only
  /// when `InterpreterVisitor.checkedImplicitDowncasts` is enabled).
  void setDeclaredType(String name, STypeAnnotation type) {
    (_declaredTypeNodes ??= <String, STypeAnnotation>{})[name] = type;
  }

  /// Returns the declared type annotation for [name] in this frame, if any.
  STypeAnnotation? getDeclaredType(String name) => _declaredTypeNodes?[name];

  /// Finds the declared type annotation of [name] in the nearest enclosing
  /// frame that binds it, or null when it has no written type.
  STypeAnnotation? declaredTypeNodeOf(String name) {
    for (Environment? env = this; env != null; env = env._enclosing) {
      final annotation = env._declaredTypeNodes?[name];
      if (annotation != null) return annotation;
      if (env._values.containsKey(name) ||
          (env._cellsRaw?.containsKey(name) ?? false) ||
          (env._slotIndex?.containsKey(name) ?? false)) {
        return null;
      }
    }
    return null;
  }

  /// Runtime types inferred from unannotated local initializers. Used to
  /// instantiate generic function values on later assignments, as Dart does
  /// from the variable's inferred static type.
  Map<String, RuntimeType>? _inferredTypes;

  void setInferredType(String name, RuntimeType type) {
    (_inferredTypes ??= <String, RuntimeType>{})[name] = type;
  }

  RuntimeType? getInferredType(String name) => _inferredTypes?[name];
  Map<String, VariableCell>? _cellsRaw;
  Map<String, VariableCell> get _cells =>
      _cellsRaw ?? const <String, VariableCell>{};
  Map<String, VariableCell> get _cellsOrNew =>
      _cellsRaw ??= <String, VariableCell>{};

  // ── S3b additive slot runtime (perf plan_3 §4.6 / §9.3) ───────────────────
  // Per-frame slot array for resolver-eligible block locals (a local read only
  // at depth 0, never an assignment target). Lazily allocated — the
  // overwhelming majority of frames declare no slottable local, so [_slots]
  // stays `null` at zero cost. Additive in S3b: a slotted `define` dual-writes
  // [_slots] AND [_values]; production reads still go through the name `get`;
  // a debug parity assert (`identical(getSlot, get)`) validates the slot model
  // against the live name model. S3c flips eligible reads onto [getSlot] and
  // demotes those locals out of [_values].
  List<Object?>? _slots;

  // name → slot index for the slotted locals of THIS frame. Used only on the
  // WRITE path ([defineSlot] / [assign]) to keep [_slots] in sync when a value
  // is set by a path other than the original `define` (async-init resume, late
  // initialization). The resolved READ path never consults this — it indexes
  // [_slots] by the coordinate's slot directly (note-6, §10.4). Stays `null`
  // on frames with no slotted local.
  Map<String, int>? _slotIndex;

  /// Sentinel for an allocated-but-unwritten slot — distinct from a real
  /// `null` binding, so a stale read is detectable in debug.
  static final Object _unset = Object();

  // Step d (perf plan_3 §4.5): the seven auxiliary collections below are
  // allocated *lazily*. Every Environment frame carries the hot `_values` map,
  // but the overwhelming majority of frames (function bodies, loop blocks,
  // catch clauses, …) register no bridge / enum / extension / prefixed import,
  // so these backing fields stay `null` and cost zero allocation. Each has a
  // pair of accessors:
  //   * the bare-named read view (`_bridgedClasses`, …) returns an empty
  //     `const` collection when the backing field is null — non-allocating and,
  //     being unmodifiable, a tripwire that throws if a write ever slips
  //     through it instead of the `…OrNew` getter;
  //   * the `…OrNew` write view allocates the real collection on first use.
  // Step #3 (import-optimization): the name and type bridge registries are
  // thunk-capable — each entry may be a deferred `() => BridgedClass` built and
  // memoized on first lookup. See [LazyBridgeRegistry].
  LazyBridgeRegistry<String>? _bridgedClassesRaw;
  // Same-name bridge overflow: when two distinct bridges register under the
  // same simple name (e.g. `tom_doc_scanner` and `tom_md2latex` both export a
  // `MarkdownParser`), `_bridgedClasses` keeps only the last-registered one.
  // The bridges it displaced are stashed here so callers that enumerate every
  // candidate (`findAllBridgedClassesByName`, the ambiguity report) can still
  // see them. Null until a genuine name collision occurs — the common
  // one-bridge-per-name case allocates nothing.
  Map<String, List<BridgedClass>>? _shadowedBridgesRaw;
  // Declaring source URI per registered simple name, needed to derive the
  // qualifier a script uses to disambiguate. Written only for registrations
  // that supply a source URI (the generated bridge modules all do).
  Map<String, String>? _bridgeSourceUrisRaw;
  // Declared native type per registered simple name. Written on every
  // name-binding write ([defineBridgeLazy], [defineBridgeAlias],
  // [importEnvironment], [shallowCopyFiltered]) so a re-registration of the
  // same class through a second barrel (e.g. `dartnative_ui` +
  // `dartnative_flutter_compat` both bridging `Widget`) can be recognised
  // WITHOUT building either thunk — see the fast path in [defineBridgeLazy].
  // Plain data: probing it never forces a [BridgedClass] build.
  Map<String, Type>? _bridgeNativeTypesRaw;
  // Simple names declared by two or more DIFFERENT native classes that are in
  // scope unprefixed — Dart's ambiguous-import situation. Maps the name to
  // `qualifier → source URI` for every candidate, which is both the error
  // report and the set of `qualifier.Name` aliases registered in
  // [_prefixedImports]. Null until a genuine ambiguity arises, which is the
  // overwhelmingly common case (one collision in ~1000 bridged names across
  // the whole Tom bridge corpus).
  Map<String, Map<String, String>>? _ambiguousBridgeNamesRaw;
  // Names whose bridge arrived through an `import` merge rather than ambient
  // pre-registration. Dart's rules differ for the two: an import overrides an
  // ambient definition, but two imports that disagree make the name ambiguous.
  // See the conflict branch of [importEnvironment].
  Set<String>? _importedBridgeNamesRaw;
  // The unprefixed imports of the module this environment is the scope of —
  // what an ambiguity found further up the chain is narrowed by. Null except
  // at module scopes; see [recordUnprefixedImport].
  List<_UnprefixedImport>? _unprefixedImportsRaw;
  LazyBridgeRegistry<Type>? _bridgedClassesLookupByTypeRaw;
  // GEN-115 Phase 2 — runtimeType→bridge resolution cache. Populated by
  // [toBridgedInstance] after a non-trivial step-2 / step-3 walk so that
  // repeat lookups of the same private impl type (e.g. _BodyBoxConstraints,
  // _BigIntImpl, FakeTimer) skip the O(N) iteration over every registered
  // bridge. Invalidated on every mutation of [_bridgedClassesLookupByType]
  // via [_invalidateResolutionCache].
  Map<Type, BridgedClass>? _resolvedTypeCacheRaw;
  // T4 (perf, plan_2 §6 / F3): negative resolution cache — the set of
  // runtimeTypes that have NO bridge (the full step-1/2/3 walk found nothing
  // and [toBridgedClass] threw). Without it, every wrap of a common unbridged
  // native — `InterpretedInstance` operands in `==`, scalar values with no
  // registered bridge, … — re-walks the whole env chain, iterates every
  // registered bridge's `isAssignable`, runs the name-fallback `toString`
  // scans in [toBridgedClass], then throws and is caught at the call
  // boundary, on EVERY call. Caching the miss collapses all of that to a
  // single set probe. Cleared together with [_resolvedTypeCache] on any
  // bridge-type mutation, so a later registration can still turn a cached
  // miss into a hit.
  Set<Type>? _unbridgedTypeCacheRaw;
  // GEN-135: runtimeType -> every bridged class whose `isAssignable` accepts
  // an object of that type, most specific first ([assignableBridgedClasses]).
  // Cleared with [_resolvedTypeCache].
  Map<Type, List<BridgedClass>>? _assignableBridgesCacheRaw;
  // Persistent caches for [toBridgedClass] and [getRuntimeType], hosted on the
  // nearest bridge-owning enclosing environment ([_cacheHostEnv]) so ephemeral
  // per-call function/block frames share the module's warm cache instead of
  // re-scanning all bridged classes on every widget build.
  Map<Type, BridgedClass?>? _toBridgedClassCacheRaw;
  Map<Type, BridgedClass?>? _runtimeTypeCacheRaw;
  // Monotonic version bumped whenever ANY environment mutates its bridge
  // registry; guarantees cross-scope cache coherence in O(1).
  static int _bridgeRegistryVersion = 0;
  int _cacheVersion = -1;
  Map<String, BridgedEnum>? _bridgedEnumsRaw; // Store bridged enums
  // SCD194: the enum counterpart of [_shadowedBridgesRaw]. `defineBridgedEnum`
  // used to warn and overwrite, so a displaced enum left no trace but a log
  // line that is off in a normal run — which is the condition that let SCB26
  // live for its whole lifetime. Keeping the displaced enum is what makes the
  // collision enumerable, and therefore assertable. Null until a genuine
  // collision occurs; the one-enum-per-name case allocates nothing.
  Map<String, List<BridgedEnum>>? _shadowedEnumsRaw;

  /// Enum aliases defined here, alias -> target name (ghissues21).
  Map<String, String>? _enumAliasTargetsRaw;
  List<InterpretedExtension>? _unnamedExtensionsRaw; // Store unnamed extensions
  // Named extensions mirrored from `_values` so `findExtensionMember` never
  // iterates every variable/function/class in `_values.values`.
  List<InterpretedExtension>? _namedExtensionsRaw;
  Map<String, Environment>? _prefixedImportsRaw; // For prefixed imports

  // Read views — empty const when the backing field is null (no allocation).
  Map<String, BridgedClass> get _bridgedClasses =>
      _bridgedClassesRaw ?? const <String, BridgedClass>{};
  Map<Type, BridgedClass> get _bridgedClassesLookupByType =>
      _bridgedClassesLookupByTypeRaw ?? const <Type, BridgedClass>{};
  Map<String, BridgedEnum> get _bridgedEnums =>
      _bridgedEnumsRaw ?? const <String, BridgedEnum>{};
  List<InterpretedExtension> get _unnamedExtensions =>
      _unnamedExtensionsRaw ?? const <InterpretedExtension>[];
  Map<String, Environment> get _prefixedImports =>
      _prefixedImportsRaw ?? const <String, Environment>{};

  // Write views — allocate the backing collection on first use.
  LazyBridgeRegistry<String> get _bridgedClassesOrNew =>
      _bridgedClassesRaw ??= LazyBridgeRegistry<String>();
  Map<String, List<BridgedClass>> get _shadowedBridgesOrNew =>
      _shadowedBridgesRaw ??= {};
  Map<String, String> get _bridgeSourceUrisOrNew => _bridgeSourceUrisRaw ??= {};
  Map<String, Type> get _bridgeNativeTypesOrNew => _bridgeNativeTypesRaw ??= {};
  Map<String, Map<String, String>> get _ambiguousBridgeNamesOrNew =>
      _ambiguousBridgeNamesRaw ??= {};
  Set<String> get _importedBridgeNames =>
      _importedBridgeNamesRaw ?? const <String>{};
  Set<String> get _importedBridgeNamesOrNew => _importedBridgeNamesRaw ??= {};
  LazyBridgeRegistry<Type> get _bridgedClassesLookupByTypeOrNew =>
      _bridgedClassesLookupByTypeRaw ??= LazyBridgeRegistry<Type>();
  Map<Type, BridgedClass> get _resolvedTypeCacheOrNew =>
      _resolvedTypeCacheRaw ??= {};
  Set<Type> get _unbridgedTypeCacheOrNew => _unbridgedTypeCacheRaw ??= {};
  Map<String, BridgedEnum> get _bridgedEnumsOrNew => _bridgedEnumsRaw ??= {};
  Map<String, List<BridgedEnum>> get _shadowedEnumsOrNew =>
      _shadowedEnumsRaw ??= {};
  List<InterpretedExtension> get _unnamedExtensionsOrNew =>
      _unnamedExtensionsRaw ??= [];
  Map<String, Environment> get _prefixedImportsOrNew =>
      _prefixedImportsRaw ??= {};

  /// OPEN B.9 — when this environment is the top execution scope of a static
  /// member, it holds *snapshots* of the owner class's static fields so that
  /// bare-identifier reads resolve without a class prefix. This marker records
  /// the owning class so that a bare-identifier *write* to one of those
  /// snapshotted fields can be propagated back to the class's authoritative
  /// static slot (`InterpretedClass.setStaticField`). Without it, the write
  /// would only mutate the discarded local snapshot and never survive the call.
  ///
  /// Only set on the static-member execution environment itself. That
  /// environment also receives the member's parameters and top-level locals,
  /// so the marker alone does not make a name a snapshot binding:
  /// [holdsStaticFieldSnapshot] says which names still are.
  InterpretedClass? staticFieldSnapshotOwner;

  /// The names whose binding here is still the static-field snapshot.
  ///
  /// QR1. A parameter or local of a static member that shares a static
  /// field's name is defined into the snapshot environment too, replacing the
  /// snapshot binding; the write-back propagation used to treat it as the
  /// static all the same, so `static int f(int n) { n = n + 1; ... }` wrote
  /// the class's `n`. [define] removes a name from this set.
  final Set<String> _staticSnapshotNames = {};

  /// Marks this environment as [owner]'s static-field snapshot, holding the
  /// snapshot of [names] (defined just before).
  void markStaticFieldSnapshot(InterpretedClass owner, Iterable<String> names) {
    staticFieldSnapshotOwner = owner;
    _staticSnapshotNames
      ..clear()
      ..addAll(names);
  }

  /// Whether [name]'s binding in this environment is still the static-field
  /// snapshot, not a parameter or local defined over it.
  bool holdsStaticFieldSnapshot(String name) =>
      _staticSnapshotNames.contains(name);

  /// Creates a new environment, optionally with an enclosing (parent) environment.
  ///
  /// [enclosing] The parent environment for lexical scoping. If null, this becomes a root environment.
  Environment({Environment? enclosing}) : _enclosing = enclosing {
    D4rtDiag.envAllocs++;
  }

  /// Gets the enclosing (parent) environment, if any.
  Environment? get enclosing => _enclosing;

  /// The name a SETTER is bound under: Dart's own setter name, `v=`.
  ///
  /// A getter and a setter of one name are two declarations, and binding both
  /// under the plain name made the second replace the first. The setter lives
  /// under `v=`, which no identifier can spell, so a bare read of `v` finds the
  /// getter and a bare write asks for `v=` (SCF25).
  static String setterKey(String name) => '$name=';

  /// The plain name a binding answers to for `show` / `hide`: a setter's `v=`
  /// is `v`, so `show v` imports the getter and the setter together.
  static String _combinatorName(String bindingName) =>
      bindingName.length > 1 && bindingName.endsWith('=')
      ? bindingName.substring(0, bindingName.length - 1)
      : bindingName;

  /// Re-points this frame at a new parent (Phase 5 module reuse).
  ///
  /// Used when a cached module is adopted by a later generation: the module's
  /// own frame and its export frame keep their bindings (which are registry
  /// cells) while name lookups chain into the CURRENT generation's global
  /// environment instead of the one that was live when they were built.
  void reparentTo(Environment? parent) {
    _enclosing = parent;
  }

  /// Gets the map of variable bindings in this environment.
  Map<String, Object?> get values => _values;

  /// Cell-backed bindings (Phase 3). A name in this map is NOT in [_values]:
  /// its storage lives in the [VariableCell], so raw readers of [values] can
  /// never observe a stale mirror. Use [readBinding] / [bindingNames] to see
  /// both kinds.
  Map<String, VariableCell> get cells => _cells;

  /// Reads [name] from this frame only, transparently unwrapping a
  /// [VariableCell]. Returns [kNotFound] when this frame has no such binding.
  Object? readBinding(String name) {
    if (_cells.containsKey(name)) return _cells[name]!.read();
    if (_values.containsKey(name)) return _values[name];
    return kNotFound;
  }

  /// Every binding name in this frame, raw and cell-backed.
  Iterable<String> get bindingNames => {..._values.keys, ..._cells.keys};

  /// Number of bindings in this frame, raw and cell-backed.
  int get bindingCount => _values.length + _cells.length;

  /// Installs [cell] as this frame's storage for [name].
  ///
  /// Any raw entry for the same name is dropped so the two storage kinds can
  /// never shadow each other.
  void defineCell(String name, VariableCell cell) {
    _values.remove(name);
    _cellsOrNew[name] = cell;
  }

  /// Cell for [name] in this frame, or null.
  VariableCell? cellFor(String name) => _cellsRaw?[name];

  /// Gets the names of all bridged classes registered in this environment.
  List<String> get bridgedClassNames => _bridgedClasses.keys.toList();

  /// Gets the names of all bridged enums registered in this environment.
  List<String> get bridgedEnumNames => _bridgedEnums.keys.toList();

  /// Defines a new variable or function in this environment.
  ///
  /// [name] The name of the variable or function.
  /// [value] The value to bind to the name.
  ///
  /// If a name is already defined or conflicts with a bridged type,
  /// a warning will be logged.
  /// SCE103: the resolved declared type of a typed local, by name.
  ///
  /// Declaring `int x` and later assigning to it are two moments, and only the
  /// first carries the annotation. The other three binding sites — a parameter,
  /// a typed pattern, a for-each loop variable — check at a single moment and
  /// need remember nothing; this one does, which is the whole reason it was the
  /// last of the four to be closed.
  ///
  /// Null until a typed local is declared in THIS environment, so a frame with
  /// none pays one null probe per assignment.
  Map<String, ResolvedBinding>? _declaredTypes;

  /// ghissues49: the written type annotation of a typed local or parameter,
  /// by name - the AST node itself, resolved only when an extension call on
  /// that name needs its type arguments (an extension's type parameters are
  /// inferred from the receiver's static type, and a written type is the one
  /// static type the interpreter has).
  Map<String, Object>? _declaredAnnotations;

  /// Records [annotation] as the type [name] was written with here.
  void declareAnnotation(String name, Object annotation) {
    (_declaredAnnotations ??= <String, Object>{})[name] = annotation;
  }

  /// The annotation the nearest declaration of [name] was written with, or
  /// null when that declaration has none or [name] is not declared.
  Object? declaredAnnotationOf(String name) {
    for (Environment? env = this; env != null; env = env._enclosing) {
      if (env._values.containsKey(name) ||
          (env._slotIndex?.containsKey(name) ?? false)) {
        return env._declaredAnnotations?[name];
      }
    }
    return null;
  }

  /// Records [binding] as the declared type of [name] in this environment, so
  /// [assign] can hold later writes to it.
  void declareType(String name, ResolvedBinding binding) {
    (_declaredTypes ??= <String, ResolvedBinding>{})[name] = binding;
  }

  void define(String name, Object? value, {String? sourceUri}) {
    // A parameter or local defined over a static-field snapshot binding
    // replaces it (see [holdsStaticFieldSnapshot]).
    _staticSnapshotNames.remove(name);
    if (_values.containsKey(name) ||
        (_bridgedClassesRaw != null && _bridgedClassesRaw!.containsKey(name)) ||
        (_bridgedEnumsRaw != null && _bridgedEnumsRaw!.containsKey(name))) {
      // SCE25: a top-level function or variable bridged by TWO packages under
      // one name used to take this branch, log a warning nobody reads in a
      // normal run, and silently bind the bare name to whichever registered
      // last. The class path has rejected that arbitrary pick since tcca19;
      // this is the same rule on the namespace that lacked it.
      //
      // Only a cross-package collision qualifies. A script redefining its own
      // variable, or an embedder re-registering without a source URI, keeps the
      // legacy overwrite — an error whose remedy does not exist is worse than
      // the pick it replaces, which is the rule [_markAmbiguousBridgeName]
      // already applies for classes.
      final prior = _values[name];
      if (sourceUri != null && _values.containsKey(name)) {
        if (_markAmbiguousBridgeName(name, prior, value, sourceUri)) return;
      } else if (Logger.isDebug) {
        Logger.warn(
          "Redefining variable or colliding with bridged type: $name",
        );
      }
    }
    if (sourceUri != null) _bridgeSourceUrisOrNew[name] = sourceUri;
    _inferredTypes?.remove(name);
    _values[name] = value;
    if (name == 'this') {
      _thisBinding = value;
    } else if (value is InterpretedExtension) {
      final list = _namedExtensionsRaw ??= [];
      if (!list.any((e) => identical(e, value))) list.add(value);
    }
  }

  /// Fast loop-variable update on a reused loop frame (no closure capture).
  void setLoopLocal(String name, Object? value) {
    _values[name] = value;
  }

  /// Resets a reused non-capturing block frame between loop iterations.
  void clearLocals() {
    _values.clear();
    _thisBinding = null;
    if (_slots != null) {
      _slots!.fillRange(0, _slots!.length, _unset);
    }
    _slotIndex?.clear();
    _declaredTypes?.clear();
    _declaredAnnotations?.clear();
    _inferredTypes?.clear();
  }

  /// Writes [value] into this frame's slot array at [slot] and records the
  /// [name]→[slot] mapping, growing/allocating [_slots] lazily.
  ///
  /// S3b is **additive**: the caller still calls [define] to keep the name
  /// binding in [_values]; this records the parallel slot so the debug parity
  /// assert can validate the two views. The [name] is kept so a later [assign]
  /// to the same local keeps the slot in sync (the resolver only slots
  /// read-only locals, but async-init resume and late initialization set the
  /// value through a path other than the original `define`).
  void defineSlot(int slot, String name, Object? value) {
    var slots = _slots;
    if (slots == null) {
      slots = List<Object?>.filled(slot + 1, _unset, growable: true);
      _slots = slots;
    } else if (slot >= slots.length) {
      while (slots.length <= slot) {
        slots.add(_unset);
      }
    }
    slots[slot] = value;
    (_slotIndex ??= {})[name] = slot;
  }

  /// Reads the value at [slot] in THIS frame's slot array. The caller guarantees
  /// (via the static resolver's depth-0 coordinate) that the slot was written by
  /// a preceding [defineSlot] in the same frame. No name hashing — one list
  /// index (note-6, §10.4).
  Object? getSlot(int slot) => _slots![slot];

  /// Removes [name] from this environment's local [_values] map.
  ///
  /// Used by [D4rtRunner.resetScriptDeclarations] (interpreter_unfixable.md
  /// §U28) to evict script-declared entries between `executeBundle` calls
  /// while preserving the bridge maps. Returns whether an entry was
  /// removed. Does NOT walk the enclosing scope chain.
  ///
  /// Note: this only mutates [_values]. [_bridgedClasses], [_bridgedEnums],
  /// and [_bridgedClassesLookupByType] are left intact — bridge
  /// registrations survive a reset by design.
  bool removeLocalValue(String name) {
    final hadCell = _cellsRaw?.remove(name) != null;
    if (name == 'this') _thisBinding = null;
    if (!_values.containsKey(name)) return hadCell;
    _values.remove(name);
    return true;
  }

  /// Registers a bridged class in this environment.
  ///
  /// [bridgedClass] The bridged class definition to register.
  ///
  /// This makes the native class available for use in interpreted code
  /// under the name specified by the bridged class definition.
  /// Registers a bridged class in this environment.
  ///
  /// [bridgedClass] The bridged class definition to register.
  ///
  /// This makes the native class available for use in interpreted code
  /// under the name specified by the bridged class definition.
  void defineBridge(BridgedClass bridgedClass, {String? sourceUri}) {
    // An already-built class registers as a trivial `() => obj` thunk; the
    // lazy substrate resolves it on first lookup and memoizes (behaviour
    // unchanged for eager callers). See [defineBridgeLazy].
    defineBridgeLazy(
      bridgedClass.name,
      bridgedClass.nativeType,
      () => bridgedClass,
      sourceUri: sourceUri,
    );
  }

  /// Registers a bridged class as a **deferred thunk** keyed by [name], plus a
  /// parallel `Type → thunk` entry under [nativeType] for native-object
  /// resolution. The [BridgedClass] is built (and memoized) only when [name]
  /// or [nativeType] is first resolved — the substrate the generator's lazy
  /// emission plugs into (import-optimization plan step #17).
  ///
  /// In the common no-collision case the thunk is stored without building. A
  /// genuine same-name collision (another bridge / enum / value already holds
  /// [name]) resolves the new thunk eagerly so the displaced bridge can be
  /// preserved for candidate enumeration and the shadow list shares the same
  /// instance the memo will serve. Collisions are rare, so this does not
  /// regress the common lazy path.
  ///
  /// [sourceUri] is the URI of the library that *declares* the class (not the
  /// barrel it was imported through). It is what makes two same-named bridges
  /// distinguishable: when a second, different [nativeType] registers under an
  /// already-taken [name], the name becomes ambiguous — see
  /// [_markAmbiguousBridgeName].
  void defineBridgeLazy(
    String name,
    Type nativeType,
    BridgedClass Function() thunk, {
    String? sourceUri,
  }) {
    // Fast path: the same native class re-registered under the same name —
    // the same class arriving through a second barrel (e.g. `dartnative_ui`
    // + `dartnative_flutter_compat` both bridging `Widget`). The recorded
    // native type proves this without building either thunk, so swap the
    // thunk lazily: last registration still wins the name, exactly as the
    // slow path below would decide, but with zero eager [BridgedClass]
    // builds, no shadow bookkeeping and no warn log. This is the dominant
    // cold-start cost (~hundreds of duplicate UI/compat registrations, each
    // previously forcing two full member-map builds).
    final knownType = _bridgeNativeTypesRaw?[name];
    if (knownType != null && knownType == nativeType) {
      if (sourceUri != null) _bridgeSourceUrisOrNew[name] = sourceUri;
      _bridgedClassesOrNew.putThunk(name, thunk);
      _bridgedClassesLookupByTypeOrNew.putThunk(nativeType, thunk);
      _invalidateResolutionCache();
      return;
    }
    final priorBridge = _bridgedClassesRaw?[name];
    final collides =
        _values.containsKey(name) ||
        priorBridge != null ||
        _bridgedEnums.containsKey(name);
    if (collides) {
      // CHECK: Also collides with bridged enums / values.
      Logger.warn(
        "Redefining bridged class or colliding with existing definition: $name",
      );
      // Preserve a displaced same-name bridge so every candidate stays
      // enumerable (two packages exporting an identically named class).
      final built = thunk();
      _recordShadowedBridge(name, priorBridge, built);
      thunk = () => built;
      // Two DIFFERENT native classes under one simple name is Dart's
      // ambiguous-import case: the bare name stops resolving and the script
      // must qualify. Same nativeType means the same class arriving through a
      // second barrel — a re-export, not an ambiguity.
      if (priorBridge != null && priorBridge.nativeType != nativeType) {
        if (_markAmbiguousBridgeName(name, priorBridge, built, sourceUri)) {
          // This registration is a `dart:*` declaration that the sitting
          // non-platform one shadows. It stays reachable by qualifier and by
          // native type, but must not take the bare name — nor overwrite the
          // recorded source URI, which still describes the winner.
          _bridgedClassesLookupByTypeOrNew.putThunk(nativeType, thunk);
          _invalidateResolutionCache();
          return;
        }
      }
    }
    if (sourceUri != null) _bridgeSourceUrisOrNew[name] = sourceUri;
    _bridgedClassesOrNew.putThunk(name, thunk);
    _bridgedClassesLookupByTypeOrNew.putThunk(nativeType, thunk);
    _bridgeNativeTypesOrNew[name] = nativeType;
    _invalidateResolutionCache();
    Logger.debugLazy(() => "[Environment] Defined bridge for class: $name");
  }

  /// Records that [name] now designates two different classes, and registers a
  /// `qualifier.`[name] alias for each so a script can still say which one it
  /// means.
  ///
  /// The qualifier is the declaring library's package name — the same token a
  /// prefixed `import` would conventionally use — so
  /// `tom_doc_scanner.MarkdownParser` reads like ordinary Dart even though a
  /// replay script has no import directive to hang a prefix on.
  ///
  /// **The name is only rejected when the script has a way to say what it
  /// meant.** Two candidates that yield no qualifier, or the same one — bridges
  /// registered directly by an embedder without a source URI, or two libraries
  /// of one package — leave the legacy last-wins behaviour in place and log a
  /// warning instead. An error whose remedy does not exist would be worse than
  /// the arbitrary pick it replaces; every generated bridge module supplies a
  /// source URI, which is the case this rule exists for.
  ///
  /// Returns true when [replacement] is a platform declaration that [prior]
  /// shadows, meaning the caller must leave the bare [name] bound to [prior]
  /// — see [_isPlatformSourceUri].
  bool _markAmbiguousBridgeName(
    String name,
    Object? prior,
    Object? replacement,
    String? replacementSourceUri,
  ) {
    final priorSourceUri = _bridgeSourceUrisRaw?[name];
    final qualified = <String, ({String sourceUri, Object? bridge})>{};
    _collectAmbiguityCandidate(qualified, prior, priorSourceUri);
    _collectAmbiguityCandidate(qualified, replacement, replacementSourceUri);
    if (qualified.length < 2) {
      Logger.warn(
        "Bridged name '$name' is declared more than once, but the "
        "declarations cannot be told apart by package qualifier; the last "
        "registration wins.",
      );
      return false;
    }
    // Every candidate stays addressable as `qualifier.Name` whether or not the
    // bare name ends up rejected, so bind the aliases before deciding.
    qualified.forEach((qualifier, candidate) {
      _bindQualifierAlias(
        qualifier,
        name,
        candidate.bridge,
        candidate.sourceUri,
      );
    });
    // Dart's platform-library precedence: a declaration from a `dart:*` library
    // is shadowed by one from a non-platform library, silently and without
    // ambiguity. So `dart:ui`'s TextStyle and painting's TextStyle are two
    // different classes, yet naming `TextStyle` under both imports is legal Dart
    // and means painting's. Only peers — platform vs platform, or package vs
    // package — leave the name with no winner.
    final peers = _peersAfterPlatformPrecedence(qualified);
    if (peers.length < 2) {
      Logger.debugLazy(
        () =>
            "[Environment] Bridged name '$name' is declared by a platform and a "
            "non-platform library; the non-platform declaration wins the bare "
            "name (Dart platform precedence).",
      );
      // The bare name must end up on the non-platform declaration. The caller
      // binds `replacement`, so it only needs to step aside when `replacement`
      // is the platform one.
      return _isPlatformSourceUri(replacementSourceUri) &&
          !_isPlatformSourceUri(priorSourceUri);
    }
    final candidates = _ambiguousBridgeNamesOrNew.putIfAbsent(name, () => {});
    peers.forEach((qualifier, candidate) {
      candidates[qualifier] = candidate.sourceUri;
    });
    Logger.warn(
      "Bridged name '$name' is declared by more than one library; "
      "unqualified use is now an error. Qualify it as "
      "${candidates.keys.map((q) => '$q.$name').join(' or ')}.",
    );
    return false;
  }

  /// Records that the module this environment is the scope of imports
  /// [libraryUri] without a prefix, bringing the declarations of [surface] —
  /// the imported module's export environment — into scope unqualified,
  /// filtered by the import's [show] / [hide] combinators.
  ///
  /// SCD4 (scd4_aicv): this is what an ambiguity is judged against. A
  /// registry that holds every bridge the host registered — the AST runner's
  /// name baseline is one — marks a name ambiguous as soon as two libraries
  /// declare it, whether or not the reading script imports both. Dart decides
  /// ambiguity over the READER's imports, so [lookup] narrows the candidates
  /// to the packages these imports reach before it rejects the name.
  void recordUnprefixedImport(
    String libraryUri,
    Environment surface, {
    Set<String>? show,
    Set<String>? hide,
  }) {
    final records = (_unprefixedImportsRaw ??= []);
    // A reused module re-runs its import merges every reload: replace the
    // previous record for the same import instead of accumulating a duplicate
    // per generation. The fresh surface is strictly better — the old one is a
    // previous generation's environment object.
    records.removeWhere(
      (record) =>
          record.libraryUri == libraryUri &&
          _sameCombinators(record.show, show) &&
          _sameCombinators(record.hide, hide),
    );
    records.add(_UnprefixedImport(libraryUri, surface, show, hide));
  }

  static bool _sameCombinators(Set<String>? a, Set<String>? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null) return false;
    return a.length == b.length && a.containsAll(b);
  }

  /// Resolves [name], which [owner] holds as ambiguous over [candidates]
  /// (`qualifier → source URI`), against the unprefixed imports of the module
  /// this lookup started in; throws [AmbiguousBridgedNameException] when they
  /// do not settle it.
  ///
  /// A candidate is in scope when an import that admits [name] reaches its
  /// package — the imported library's own, or that of any declaration the
  /// import made visible (a barrel re-exporting another package's class).
  /// Exactly one in scope is the class the script means. Two or more are
  /// Dart's ambiguous import, reported with just those. None, or no import
  /// record at all (a replay that imports everything, an environment used
  /// directly), leaves the registry's verdict: there is no basis to choose,
  /// and choosing anyway is the arbitrary pick the ambiguity rule exists to
  /// prevent.
  Object? _resolveAmbiguityInImportScope(
    String name,
    Environment owner,
    Map<String, String> candidates,
  ) {
    Environment? scope = this;
    while (scope != null && scope._unprefixedImportsRaw == null) {
      scope = scope._enclosing;
    }
    final imports = scope?._unprefixedImportsRaw;
    if (imports == null) throw AmbiguousBridgedNameException(name, candidates);

    final inScope = <String, String>{};
    candidates.forEach((qualifier, sourceUri) {
      if (imports.any((i) => i.admits(name) && i.reaches(qualifier))) {
        inScope[qualifier] = sourceUri;
      }
    });
    if (inScope.length == 1) {
      // SCE25: read the alias environment by KIND. This used to look only in
      // `_bridgedClasses`, so an ambiguous ENUM or VALUE narrowed correctly to
      // one candidate and then failed to retrieve it — the null fell through to
      // the throw below and the name stayed ambiguous however the script
      // imported. The narrowing was never the missing piece; the lookup was.
      final alias = owner._prefixedImports[inScope.keys.single];
      if (alias != null) {
        final bridge =
            alias._bridgedClasses[name] ??
            alias._bridgedEnums[name] ??
            (alias._values.containsKey(name) ? alias._values[name] : null);
        if (bridge != null) return bridge;
      }
    }
    throw AmbiguousBridgedNameException(
      name,
      inScope.length > 1 ? inScope : candidates,
    );
  }

  /// Drops the platform (`dart:*`) candidates when at least one non-platform
  /// candidate is present, leaving the set that genuinely competes for the bare
  /// name. A set that is all-platform or all-non-platform is returned unchanged.
  static Map<String, ({String sourceUri, Object? bridge})>
  _peersAfterPlatformPrecedence(
    Map<String, ({String sourceUri, Object? bridge})> qualified,
  ) {
    final nonPlatform = <String, ({String sourceUri, Object? bridge})>{};
    qualified.forEach((qualifier, candidate) {
      if (!_isPlatformSourceUri(candidate.sourceUri)) {
        nonPlatform[qualifier] = candidate;
      }
    });
    return nonPlatform.isEmpty ? qualified : nonPlatform;
  }

  /// Whether [sourceUri] names a platform library, i.e. a `dart:*` import.
  /// Platform declarations lose a same-name contest to non-platform ones.
  static bool _isPlatformSourceUri(String? sourceUri) =>
      sourceUri != null && sourceUri.startsWith('dart:');

  /// Marks [name] as imported and carries its declaring source URI across from
  /// the exporting environment, so a later import of a different class under
  /// the same name can be recognised as an ambiguity and reported with both
  /// qualifiers.
  void _noteImportedBridge(String name, Map<String, String>? sourceUris) {
    _importedBridgeNamesOrNew.add(name);
    final sourceUri = sourceUris?[name];
    if (sourceUri != null) _bridgeSourceUrisOrNew[name] = sourceUri;
  }

  /// Records one candidate under the qualifier derived from its source URI.
  /// Skips candidates with no derivable qualifier, and keeps the first claimant
  /// when two candidates map to the same qualifier — a qualifier that resolves
  /// to two classes disambiguates nothing.
  void _collectAmbiguityCandidate(
    Map<String, ({String sourceUri, Object? bridge})> qualified,
    Object? bridge,
    String? sourceUri,
  ) {
    if (sourceUri == null) return;
    final qualifier = _qualifierForSourceUri(sourceUri);
    if (qualifier == null) return;
    qualified.putIfAbsent(
      qualifier,
      () => (sourceUri: sourceUri, bridge: bridge),
    );
  }

  /// Makes `qualifier.`[name] resolve to [bridge], reusing the existing alias
  /// environment for [qualifier] when one is already bound (several ambiguous
  /// names can share a package).
  void _bindQualifierAlias(
    String qualifier,
    String name,
    Object? bridge,
    String sourceUri,
  ) {
    final env = _prefixedImportsOrNew[qualifier] ??= Environment();
    // SCE25: the alias environment holds whatever KIND the ambiguous name
    // designates. It used to hold classes only, which is why an ambiguous enum
    // had no `qualifier.Name` to escape with — the name was simply overwritten
    // and the displaced declaration became unreachable.
    if (bridge is BridgedClass) {
      if (env.findBridgedClassByName(name) == null) {
        env.defineBridge(bridge, sourceUri: sourceUri);
      }
      return;
    }
    if (bridge is BridgedEnum) {
      if (!env._bridgedEnums.containsKey(name)) {
        env.defineBridgedEnum(bridge, sourceUri: sourceUri);
      }
      return;
    }
    if (!env._values.containsKey(name)) {
      env.define(name, bridge, sourceUri: sourceUri);
    }
  }

  /// Derives the qualifier a script writes from a declaring library URI:
  /// `package:tom_md2latex/src/markdown_parser.dart` → `tom_md2latex`,
  /// `dart:convert` → `convert`. Returns null when the URI yields nothing that
  /// is a legal identifier (a bare file path, say), in which case the class is
  /// simply not reachable by qualification.
  static String? _qualifierForSourceUri(String sourceUri) {
    String? candidate;
    if (sourceUri.startsWith('package:')) {
      final rest = sourceUri.substring('package:'.length);
      final slash = rest.indexOf('/');
      candidate = slash < 0 ? rest : rest.substring(0, slash);
    } else if (sourceUri.startsWith('dart:')) {
      candidate = sourceUri.substring('dart:'.length);
    }
    if (candidate == null || candidate.isEmpty) return null;
    return RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]*$').hasMatch(candidate)
        ? candidate
        : null;
  }

  /// Clears the [_resolvedTypeCache]. Called from every site that mutates
  /// [_bridgedClassesLookupByType], because a newly-registered bridge can
  /// change the most-specific resolution for previously-cached runtimeTypes.
  void _invalidateResolutionCache() {
    _bridgeRegistryVersion++;
    _resolvedTypeCacheRaw?.clear();
    _unbridgedTypeCacheRaw?.clear();
    _assignableBridgesCacheRaw?.clear();
    _toBridgedClassCacheRaw?.clear();
    _runtimeTypeCacheRaw?.clear();
    _cacheVersion = _bridgeRegistryVersion;
  }

  /// Nearest environment on the scope chain that actually defines bridges
  /// (so resolution caches live on the persistent module/global scope rather
  /// than ephemeral per-call function/block frames).
  Environment _cacheHostEnv() {
    Environment? env = this;
    while (env != null) {
      if (env._bridgedClassesLookupByTypeRaw != null) {
        if (env._cacheVersion != _bridgeRegistryVersion) {
          env._resolvedTypeCacheRaw?.clear();
          env._unbridgedTypeCacheRaw?.clear();
          env._assignableBridgesCacheRaw?.clear();
          env._toBridgedClassCacheRaw?.clear();
          env._runtimeTypeCacheRaw?.clear();
          env._cacheVersion = _bridgeRegistryVersion;
        }
        return env;
      }
      env = env._enclosing;
    }
    if (_cacheVersion != _bridgeRegistryVersion) {
      _resolvedTypeCacheRaw?.clear();
      _unbridgedTypeCacheRaw?.clear();
      _assignableBridgesCacheRaw?.clear();
      _toBridgedClassCacheRaw?.clear();
      _runtimeTypeCacheRaw?.clear();
      _cacheVersion = _bridgeRegistryVersion;
    }
    return this;
  }

  /// Looks up a bridged class by name, walking the enclosing scope chain.
  /// Returns null if no bridge with [name] is registered in this environment
  /// or any of its parents. Used by the property-access supertype-walk
  /// fallback in `interpreter_visitor.dart` to resolve getters/methods that
  /// are declared on a supertype bridge when the leaf bridge has no matching
  /// adapter (e.g. `_AnimatedEvaluation` wraps as `AnimationWithParentMixin`,
  /// whose bridge lacks `value`; the walk falls back to the `Animation`
  /// bridge where `value` is declared).
  BridgedClass? findBridgedClassByName(String name) {
    Environment? current = this;
    while (current != null) {
      final found = current._bridgedClasses[name];
      if (found != null) return found;
      current = current._enclosing;
    }
    return null;
  }

  /// Stashes a same-name bridge that a new registration is about to displace,
  /// so static/constructor resolution can fall back to it (two packages
  /// exporting an identically named class). No-op when [prior] is null or is
  /// the same instance as [replacement]. Also drops [replacement] from the
  /// shadow list, since it is becoming the primary.
  void _recordShadowedBridge(
    String name,
    BridgedClass? prior,
    BridgedClass replacement,
  ) {
    if (prior == null || identical(prior, replacement)) return;
    final shadowed = _shadowedBridgesOrNew.putIfAbsent(name, () => []);
    if (!shadowed.any((b) => identical(b, prior))) shadowed.add(prior);
    shadowed.removeWhere((b) => identical(b, replacement));
  }

  /// Returns every bridged class registered under [name] across the scope
  /// chain — the primary (last-wins) bridge of each scope first, followed by
  /// any same-name bridges it displaced.
  ///
  /// Used by static/constructor resolution to disambiguate identically named
  /// bridges from different packages (e.g. two libraries each exporting a
  /// `MarkdownParser`): when the primary bridge lacks the requested member, the
  /// caller can fall back to a sibling that declares it. Returns an empty list
  /// when no bridge with [name] is registered.
  List<BridgedClass> findAllBridgedClassesByName(String name) {
    final result = <BridgedClass>[];
    Environment? current = this;
    while (current != null) {
      final primary = current._bridgedClassesRaw?[name];
      if (primary != null && !result.any((b) => identical(b, primary))) {
        result.add(primary);
      }
      final shadowed = current._shadowedBridgesRaw?[name];
      if (shadowed != null) {
        for (final b in shadowed) {
          if (!result.any((x) => identical(x, b))) result.add(b);
        }
      }
      current = current._enclosing;
    }
    return result;
  }

  /// Pre-registers a bridge's native-type mapping for runtime type resolution.
  ///
  /// Unlike [defineBridge], this does NOT add [bridgedClass.name] to the
  /// lexical scope (`_bridgedClasses`). It only populates
  /// `_bridgedClassesLookupByType` so that [toBridgedInstance] can wrap
  /// native objects returned by bridge methods regardless of whether the
  /// script's imports have been processed yet.
  ///
  /// The runner's warm parent registers bridges through this (lazy) route
  /// only (SCF9): the type lookup without the name binding, so a script's
  /// bare names come from its imports.
  /// Mirrors [tom_d4rt:Environment.registerBridgeType].
  void registerBridgeType(BridgedClass bridgedClass) {
    registerBridgeTypeLazy(bridgedClass.nativeType, () => bridgedClass);
  }

  /// Lazy variant of [registerBridgeType]: registers a deferred [thunk] under
  /// [nativeType] in the type-only lookup without building the [BridgedClass]
  /// until the type is first resolved by [toBridgedInstance].
  ///
  /// Used by the warm-parent / baseline registration so importing a bridge
  /// package registers the type baseline without forcing every one of the
  /// package's classes to build up front (import-optimization plan step #17).
  void registerBridgeTypeLazy(Type nativeType, BridgedClass Function() thunk) {
    _bridgedClassesLookupByTypeOrNew.putThunk(nativeType, thunk);
    _invalidateResolutionCache();
  }

  /// Propagates every bridge registered in this environment's type lookup
  /// to [target] for native-object resolution.
  ///
  /// Use case: stdlib modules (dart:math, dart:io, …) live in isolated
  /// per-stdlib environments to avoid lexical name collisions, but their
  /// native types (e.g. `_Random`) must still be discoverable from
  /// `globalEnvironment.toBridgedInstance` when a script passes a native
  /// instance through an interpreted function. Calling
  /// `stdlibEnv.propagateBridgeTypesTo(globalEnvironment)` after
  /// registration mirrors the type→bridge mapping without leaking the
  /// lexical name `Random` into globalEnvironment.
  ///
  /// Mirror of `tom_d4rt` `Environment.propagateBridgeTypesTo`.
  /// The bridges of the stdlib libraries the script did NOT import, asked for
  /// a native value's type when every other pass misses (SCF44).
  ///
  /// Imports govern which NAMES a script can write, not which members a value
  /// it already holds exposes: `stdout.encoding` is a `Utf8Codec` whatever the
  /// script imported. [propagateBridgeTypesTo] copies a module's type→bridge
  /// mappings here only when the module is imported, so without this a value
  /// whose bridge lives in an unimported library had no members at all. Set on
  /// the global environment by the module loader; the nearest one in the chain
  /// answers. Names are untouched — `Utf8Codec` stays unresolvable as a name.
  ///
  /// [structural] asks for SCC49's suffix rule instead of a precise match; the
  /// caller asks it only after the imported scope's own suffix rule missed.
  BridgedClass? Function(Type nativeType, {bool structural})?
  latentBridgeLookup;

  BridgedClass? _latentBridgeFor(Type nativeType, {bool structural = false}) {
    for (Environment? env = this; env != null; env = env._enclosing) {
      final lookup = env.latentBridgeLookup;
      if (lookup != null) return lookup(nativeType, structural: structural);
    }
    return null;
  }

  /// The type→bridge mappings this environment itself registered.
  Map<Type, BridgedClass> get registeredBridgeTypes =>
      Map.unmodifiable(_bridgedClassesLookupByType);

  /// SCC49's structural suffix rule over this environment's chain, for a
  /// registry that is not a script scope (SCF44's latent stdlib registry).
  BridgedClass? structuralSuffixBridge(Type nativeType) =>
      _structuralSuffixBridge(nativeType);

  void propagateBridgeTypesTo(Environment target) {
    if (identical(target, this)) return;
    var added = false;
    for (final entry in _bridgedClassesLookupByType.entries) {
      target._bridgedClassesLookupByTypeOrNew.putIfAbsent(entry.key, () {
        added = true;
        return entry.value;
      });
    }
    if (added) target._invalidateResolutionCache();
  }

  /// GEN-078: Registers a class alias that maps [aliasName] to an existing
  /// bridged class registered under [targetName].
  ///
  /// This allows deprecated type alias names (e.g., `MaterialStateProperty`)
  /// to resolve to their canonical bridged class (e.g., `WidgetStateProperty`).
  ///
  /// Returns whether the target was found. With [warnIfMissing] false a
  /// missing target is not logged: the module loader then retries the alias
  /// once the library's re-exports are merged (its target may come from a
  /// re-exported library, `material.dart`'s `MaterialStateProperty` →
  /// `widgets.dart`'s `WidgetStateProperty`).
  bool defineBridgeAlias(
    String aliasName,
    String targetName, {
    bool warnIfMissing = true,
  }) {
    // Walk the scope chain to find the target bridged class
    BridgedClass? target;
    Environment? current = this;
    while (current != null) {
      target = current._bridgedClasses[targetName];
      if (target != null) break;
      current = current._enclosing;
    }
    if (target == null) {
      // SCI1: an alias may name an ENUM — `typedef MaterialState =
      // WidgetState;` — and the generator emits it beside the class aliases.
      // Looking among classes only defined nothing, so the alias was undefined
      // in every run.
      BridgedEnum? targetEnum;
      for (Environment? env = this; env != null; env = env._enclosing) {
        targetEnum = env._bridgedEnums[targetName];
        if (targetEnum != null) break;
      }
      if (targetEnum != null) {
        _bridgedEnumsOrNew[aliasName] = targetEnum;
        (_enumAliasTargetsRaw ??= {})[aliasName] = targetName;
        if (Logger.isDebug) {
          Logger.debug(
            "[Environment] Defined bridge alias: $aliasName -> enum $targetName",
          );
        }
        return true;
      }
      if (!warnIfMissing) return false;
      Logger.warn(
        "[Environment] Cannot register alias '$aliasName' -> '$targetName': "
        "target class or enum not found",
      );
      return false;
    }
    _bridgedClassesOrNew[aliasName] = target;
    if (Logger.isDebug) {
      Logger.debug(
        "[Environment] Defined bridge alias: $aliasName -> $targetName",
      );
    }
    return true;
  }

  /// Converts a native object to a bridged instance if a bridge exists.
  ///
  /// [nativeObject] The native object to convert.
  ///
  /// Returns a [BridgedInstance] if a bridge is found for the object's type,
  /// otherwise throws a [D4rtException] (caller should handle).
  ///
  /// Resolution order:
  ///   1. Direct lookup by [Type] (most specific — bridges with explicit
  ///      [BridgedClass.nativeType]).
  ///   2. [BridgedClass.isAssignable] iteration — keeps the LAST match across
  ///      all enclosing environments. Bridges register general→specific, so
  ///      the last match is the most specific (e.g., CupertinoTextThemeData
  ///      wins over Diagnosticable). Required to disambiguate native types
  ///      whose name happens to be a prefix of another bridge's name —
  ///      e.g., `StringCharacters implements Characters`: without this step
  ///      the name-prefix fallback in [toBridgedClass] would wrap it as
  ///      `String`. Bucket #11 fix.
  ///   3. [toBridgedClass] name-based fallbacks (private impl types,
  ///      generic suffix matching, `*Impl` prefix matching). Used only when
  ///      neither direct type lookup nor isAssignable found a bridge.
  /// Returns true if [name] resolves to a local/block variable, an instance
  /// member on `this`, or a non-const [DeclarationCell] — i.e., a binding whose
  /// value may vary across calls and must not be folded into a per-AST-node
  /// `const` cache.
  bool isPotentiallyMutableOrLocalBinding(String name) {
    Environment? current = this;
    while (current != null) {
      final isModuleOrRoot =
          current._enclosing == null ||
          current._bridgedClassesRaw != null ||
          current._bridgedEnumsRaw != null ||
          current._prefixedImportsRaw != null;

      final cell = current._cells[name];
      if (cell != null) {
        return !isModuleOrRoot || !cell.isConst;
      }

      if (current._values.containsKey(name)) {
        if (!isModuleOrRoot) {
          final val = current._values[name];
          // A type/class/enum binding is constant; a local value binding is not.
          if (val is! InterpretedClass &&
              val is! BridgedClass &&
              val is! BridgedEnum &&
              val is! InterpretedEnum) {
            return true;
          }
        }
        return false;
      }

      // Check implicit `this.<name>` instance members in method/build scopes.
      final thisVal = current._values['this'];
      if (thisVal is InterpretedInstance && thisVal.hasInstanceMember(name)) {
        return true;
      }

      if (current._bridgedClasses.containsKey(name) ||
          current._bridgedEnums.containsKey(name) ||
          current._prefixedImports.containsKey(name)) {
        return false;
      }

      current = current._enclosing;
    }
    return false;
  }

  /// Non-throwing counterpart to [toBridgedInstance].
  ///
  /// Returns `null` instead of constructing/throwing a [RuntimeD4rtException]
  /// (which captures and formats the full guest stack trace) when [nativeObject]
  /// has no registered bridge.
  BridgedInstance? tryToBridgedInstance(Object? nativeObject) {
    if (nativeObject == null || nativeObject is InterpretedRecord) {
      return null;
    }
    final runtimeType = nativeObject.runtimeType;

    // 1) Direct type lookup.
    Environment? current = this;
    while (current != null) {
      final direct = current._bridgedClassesLookupByType[runtimeType];
      if (direct != null) {
        return BridgedInstance(direct, nativeObject);
      }
      current = current._enclosing;
    }

    // 1b) Resolution cache (GEN-115 Phase 2), hosted on the nearest
    //     bridge-owning environment so ephemeral per-call function frames share
    //     the module's warm cache instead of re-scanning every call.
    final cacheHost = _cacheHostEnv();
    final cached = cacheHost._resolvedTypeCacheRaw?[runtimeType];
    if (cached != null) {
      return BridgedInstance(cached, nativeObject);
    }
    if (cacheHost._unbridgedTypeCacheRaw?.contains(runtimeType) ?? false) {
      return null;
    }

    // 2) isAssignable iteration.
    final allMatches = <BridgedClass>[];
    current = this;
    while (current != null) {
      for (final entry in current._bridgedClassesLookupByType.entries) {
        final bridge = entry.value;
        if (bridge.isAssignable != null && bridge.isAssignable!(nativeObject)) {
          allMatches.add(bridge);
        }
      }
      current = current._enclosing;
    }
    if (allMatches.isNotEmpty) {
      final filtered = _filterToMostSpecific(allMatches);
      final picked = filtered.isNotEmpty ? filtered.last : allMatches.last;
      cacheHost._resolvedTypeCacheOrNew[runtimeType] = picked;
      return BridgedInstance(picked, nativeObject);
    }

    // 3) + 4) Name-shaped resolution.
    final BridgedClass bridgedClass;
    try {
      bridgedClass = _toBridgedClassForValue(nativeObject, structural: true);
    } on RuntimeD4rtException {
      cacheHost._unbridgedTypeCacheOrNew.add(runtimeType);
      return null;
    }
    cacheHost._resolvedTypeCacheOrNew[runtimeType] = bridgedClass;
    return BridgedInstance(bridgedClass, nativeObject);
  }

  BridgedInstance? toBridgedInstance(Object? nativeObject) {
    if (nativeObject == null) {
      return null;
    }
    final resolved = tryToBridgedInstance(nativeObject);
    if (resolved != null) return resolved;
    throw RuntimeD4rtException(
      'Cannot bridge native object: No registered bridged class found '
      'for native type ${nativeObject.runtimeType}.',
    );
  }

  /// GEN-135: every bridged class, in this scope chain, whose `isAssignable`
  /// accepts [nativeObject], the most specific first (by
  /// [BridgedClass.hierarchyDepth]; registration order among equals).
  ///
  /// [toBridgedInstance] wraps an object as ONE of them, its most specific
  /// class. A private native class that extends one bridged class and
  /// implements another (`_RenderInkFeatures extends RenderProxyBox
  /// implements MaterialInkController`) is wrapped as the deeper one, and the
  /// interface's members are reached only through this list. Cached per
  /// runtime type.
  List<BridgedClass> assignableBridgedClasses(Object nativeObject) {
    final runtimeType = nativeObject.runtimeType;
    final cacheHost = _cacheHostEnv();
    final cached = cacheHost._assignableBridgesCacheRaw?[runtimeType];
    if (cached != null) return cached;
    final matches = <BridgedClass>[];
    for (Environment? env = this; env != null; env = env._enclosing) {
      for (final bridge in env._bridgedClassesLookupByType.values) {
        if (bridge.isAssignable != null &&
            !matches.contains(bridge) &&
            bridge.isAssignable!(nativeObject)) {
          matches.add(bridge);
        }
      }
    }
    final indexed = matches.indexed.toList()
      ..sort((a, b) {
        final byDepth = b.$2.hierarchyDepth.compareTo(a.$2.hierarchyDepth);
        return byDepth != 0 ? byDepth : a.$1.compareTo(b.$1);
      });
    final ordered = List<BridgedClass>.unmodifiable([
      for (final (_, bridge) in indexed) bridge,
    ]);
    (cacheHost._assignableBridgesCacheRaw ??= {})[runtimeType] = ordered;
    return ordered;
  }

  /// Whether [value] is owned by the interpreter rather than being a native
  /// object awaiting a bridge.
  ///
  /// Native enum values belong to the bridged-ENUM registry, which is separate
  /// from the bridged-CLASS registry that [toBridgedInstance] resolves against;
  /// `RuntimeType` / `RuntimeValue` / `Callable` are d4rt's own runtime
  /// representations. For all of these, guessing a bridge from the shape of the
  /// type name is not merely unhelpful — it produces a wrong answer where the
  /// caller expected the miss and had a correct path to fall through to.
  static bool _isInterpreterOwned(Object nativeObject) =>
      nativeObject is Enum ||
      nativeObject is RuntimeType ||
      nativeObject is RuntimeValue ||
      nativeObject is Callable ||
      // SCD147: `InterpretedRecord` implements NONE of the four above, so the
      // predicate could not see it. Harmless only because no bridge is named
      // `Record` — a name-shaped guess needs a name to match, and Dart 3
      // records make a `Record` bridge entirely plausible. Added because the
      // predicate's contract is "is this the interpreter's own representation",
      // and a record is; leaving it out made the answer depend on the registry.
      //
      // Measured 2026-09-15: eight interpreter-owned type names match a bridge
      // name today (`BridgedEnum`/`InterpretedEnum` -> `Enum`,
      // `InterpretedFunction` -> `Function`, four `*RuntimeType` -> `Type`,
      // `TypeParameter` -> `Type` by PREFIX). All eight are `RuntimeType` or
      // `Callable`, so this predicate covers them.
      //
      // It is consulted at ONE place, [_toBridgedClassForValue], the entry to
      // every name-shaped pass for a caller that holds a value: both
      // [toBridgedInstance] and [getRuntimeType] come through it (SCE179).
      // `toBridgedClass` itself cannot ask — it is given a `Type` — so its
      // own boundary is still SCD132's corroboration requirement:
      // `tom_d4rt/test/scd147_interpreter_owned_boundary_test.dart` pins both.
      nativeObject is InterpretedRecord;

  /// Resolves [nativeType] by the longest bridge name that is a suffix of its
  /// name, walking the whole scope chain. See step 4 of [toBridgedInstance] for
  /// why this is a last resort and why it is not a pass inside
  /// [toBridgedClass].
  BridgedClass? _structuralSuffixBridge(Type nativeType) {
    final structuralName = _structuralBaseName(nativeType.toString());
    Environment? current = this;
    while (current != null) {
      final match = _longestNameSuffixMatch(current, structuralName);
      if (match != null) return match;
      current = current._enclosing;
    }
    return null;
  }

  /// From a list of `isAssignable` matches, return the "most specific"
  /// candidates — typically a single concrete type plus possibly unrelated
  /// mixins. Order is preserved so the caller can apply LAST-wins for
  /// tie-breaking among the leaves.
  ///
  /// **GEN-115 (Phase 1)** — When the generator-emitted
  /// [BridgedClass.hierarchyDepth] is populated for at least one match
  /// (`depth > 0`), specificity is decided by an O(n) `argmax(depth)`
  /// walk. This is exact-semantically equivalent to a Dart `is`-chain
  /// walk picking the most-specific declared type, and replaces the
  /// O(n²) name-based supertype-union walk that depended on the
  /// hand-maintained `_supertypeRegistry`.
  ///
  /// When every match has `depth == 0` (the legacy default for
  /// hand-written or not-yet-regenerated bridges) the resolver falls
  /// back to the older D2 algorithm: build the union of supertype names
  /// across all matches via [BridgedClass.transitiveSupertypeNames] and
  /// drop any match whose name appears in that union (it is an ancestor
  /// of another match).
  List<BridgedClass> _filterToMostSpecific(List<BridgedClass> matches) {
    if (matches.length <= 1) return matches;

    // GEN-115 fast path: depth-driven argmax. Activated when any match
    // carries a generator-emitted depth. We keep every match at the
    // maximum depth (stable order preserved) so LAST-wins among
    // unrelated-but-equally-specific leaves keeps working.
    int maxDepth = 0;
    for (final m in matches) {
      if (m.hierarchyDepth > maxDepth) maxDepth = m.hierarchyDepth;
    }
    if (maxDepth > 0) {
      return matches
          .where((m) => m.hierarchyDepth == maxDepth)
          .toList(growable: false);
    }

    // Legacy D2 path — name-based supertype elimination, kept for bridges
    // that have not yet been regenerated with a populated hierarchyDepth.
    final supertypeUnion = <String>{};
    for (final m in matches) {
      supertypeUnion.addAll(BridgedClass.transitiveSupertypeNames(m.name));
    }
    final leaves = matches
        .where((m) => !supertypeUnion.contains(m.name))
        .toList(growable: false);
    return leaves;
  }

  /// The value-level entry to [toBridgedClass], and the one place the
  /// interpreter/native boundary is stated (SCE179).
  ///
  /// Every caller that resolves a bridge FOR A VALUE comes through here:
  /// step 3 of [toBridgedInstance] and both lookups in [getRuntimeType].
  /// [toBridgedClass] itself cannot state the boundary. It is given a `Type`,
  /// and Dart has no reflectionless way to ask whether a `Type` is one of the
  /// interpreter's own representations; [_isInterpreterOwned] needs the value.
  ///
  /// An interpreter-owned value still gets a bridge REGISTERED for its exact
  /// runtime type — that is a declaration, not a guess — but never one found
  /// by name. Before this, the boundary on these paths was held by SCD132's
  /// corroboration requirement in PASS B, which was written about
  /// bridge-to-bridge false positives and does not know it is holding this
  /// one. Measured: with that corroboration ablated, `TypeParameter` resolved
  /// to the `Type` bridge through BOTH [toBridgedInstance] and
  /// [getRuntimeType], because the claim came from PASS B, before the old
  /// step-4 check could run.
  ///
  /// A miss THROWS, exactly as [toBridgedClass] does: callers use the throw as
  /// a control-flow signal to fall through to the bridged-enum registry.
  ///
  /// [structural] adds SCC49's suffix fallback when every other pass misses.
  /// Only [toBridgedInstance] asks for it; [getRuntimeType] keeps the passes
  /// [toBridgedClass] has, unchanged.
  BridgedClass _toBridgedClassForValue(
    Object value, {
    bool structural = false,
  }) {
    final runtimeType = value.runtimeType;
    if (_isInterpreterOwned(value)) {
      for (Environment? env = this; env != null; env = env._enclosing) {
        final exact = env._bridgedClassesLookupByType[runtimeType];
        if (exact != null) return exact;
      }
      throw RuntimeD4rtException(
        'Cannot bridge native object: No registered bridged class found for '
        'native type $runtimeType. It is owned by the interpreter, so no '
        'bridge is guessed for it from its name.',
      );
    }
    if (!structural) return toBridgedClass(runtimeType);
    // A FUNCTION IS NOT A CLASS NAME (SCF38). A function type prints as
    // `(params) => Ret`, and every name-shaped pass reads its RETURN type:
    // step 3's generic suffix rule gave `() => Map<String, Object>` to `Map`,
    // step 4 below gave `(int) => int` to `int`, and a host callback
    // `(BuildContext) => Widget` went to `Widget`, whose adapters then ran
    // against a closure. A function value belongs to the `Function` bridge.
    // Only an EXACT registration for its type outranks that.
    if (value is Function) {
      for (Environment? env = this; env != null; env = env._enclosing) {
        final exact = env._bridgedClassesLookupByType[runtimeType];
        if (exact != null) return exact;
      }
      final functionBridge = findBridgedClassByName('Function');
      if (functionBridge != null) return functionBridge;
    }
    try {
      return toBridgedClass(runtimeType);
    } on RuntimeD4rtException {
      // 4) Structural suffix fallback (SCC49). Dart names implementation types
      //    after the interface they implement — `_CompactIterator`,
      //    `_SplayTreeKeyIterator`, `_HashMapKeyIterator`, `RuneIterator`,
      //    `_CompactKeysIterable` — and step 3 already exploits that, but only
      //    for names that are BOTH public AND generic: the suffix rule sits in
      //    the `else if (name.contains('<'))` arm of an
      //    `if (name starts with '_') … else if …` chain, so it is unreachable
      //    for private names (they take the first arm) and for non-generic
      //    public names (they enter neither). Those two shapes are the entire
      //    reason the stdlib bridges carry hand-maintained `nativeNames`
      //    allowlists: the `Iterator` bridge alone enumerates seventeen private
      //    SDK types, and the eighteenth an SDK release introduces surfaces to
      //    the script author as "Undefined property or method 'moveNext' on
      //    _CompactIterator".
      //
      //    WHY IT LIVES HERE AND NOT IN `toBridgedClass`. It was implemented
      //    there first, as a fourth pass past the loose prefix fallback, on the
      //    reasoning that a pass firing only where an exception is already
      //    thrown cannot regress a working case. That reasoning is wrong, and
      //    the suite said so: 43 tests failed, all of them enum dispatch. The
      //    throw is not merely a failure report — callers USE it as a control
      //    flow signal, catching it and falling through to the bridged-ENUM
      //    registry, which is a different registry from bridged classes. A
      //    bridged enum named `SimpleEnum` suffix-matches the `Enum` bridge, so
      //    widening `toBridgedClass` silently claimed it and the fallthrough
      //    never ran. Resolving here instead keeps `toBridgedClass` — which
      //    `getRuntimeType` and others also call — exactly as it was, and
      //    confines the widening to the one path that actually wraps a native
      //    object.
      //
      //    INTERPRETER-OWNED VALUES ARE EXCLUDED for the same reason, and the
      //    exclusion is wider than it first looks. The obvious guard —
      //    "skip native Dart enum values" — was not enough: the object that
      //    actually reached here in the enum tests was d4rt's own
      //    `BridgedEnum`, whose NAME ends with `Enum`, so it was claimed by the
      //    `Enum` bridge. Interpreter runtime objects (`RuntimeType`,
      //    `RuntimeValue`, `Callable`) are not native objects awaiting a
      //    bridge; they are the interpreter's own representation, and a
      //    name-shaped guess about them is never meaningful. Nothing about a
      //    suffix can distinguish them, so the guess must not be attempted.
      //
      //    `nativeNames` stays the fast path and the explicit-ownership
      //    override: an entry there matches in step 3 and never reaches here,
      //    so a bridge can still claim a type whose name points elsewhere —
      //    which is required, because the SDK abbreviates often enough
      //    (`_StreamSinkWrapper` for `StreamSink`, `_ControllerSubscription`
      //    for `StreamSubscription`) that the naming convention alone is not
      //    sufficient.
      //    A LATENT BRIDGE (SCF44) is asked before the suffix guess: it is a
      //    precise match against a library the script did not import, and a
      //    precise answer beats a name-shaped one.
      final latent = _latentBridgeFor(runtimeType);
      if (latent != null) return latent;
      final match =
          _structuralSuffixBridge(runtimeType) ??
          _latentBridgeFor(runtimeType, structural: true);
      if (match == null) rethrow;
      if (Logger.isDebug) {
        Logger.debug(
          "[Environment] Matched native type '$runtimeType' to bridge "
          "'${match.name}' via structural suffix matching",
        );
      }
      return match;
    }
  }

  BridgedClass toBridgedClass(Type nativeType) {
    final resolved = _lookupBridgedClassForType(nativeType);
    if (resolved != null) return resolved;
    throw RuntimeD4rtException(
      'Cannot bridge native object: No registered bridged class found for native type $nativeType.',
    );
  }

  /// Cached, non-throwing implementation of [toBridgedClass].
  ///
  /// Stores both hits and misses (`null`) on [_cacheHostEnv] so repeat lookups
  /// for unbridged or private runtime types (e.g. `StatelessElement`,
  /// `_GrowableList<Widget>`, `_OneByteString`) return in O(1) without
  /// re-scanning every [LazyBridgeRegistry] or constructing a
  /// [RuntimeD4rtException] + guest stack trace.
  BridgedClass? _lookupBridgedClassForType(Type nativeType) {
    final cacheHost = _cacheHostEnv();
    final cache = cacheHost._toBridgedClassCacheRaw;
    if (cache != null && cache.containsKey(nativeType)) {
      return cache[nativeType];
    }

    // PASS 0 — exact Type lookup across the ENTIRE scope chain before any
    // linear `.entries` scan. Exact identity always beats name-based matching
    // and avoids materializing/iterating module bridges for stdlib types.
    Environment? current = this;
    while (current != null) {
      final exact = current._bridgedClassesLookupByType[nativeType];
      if (exact != null) {
        (cacheHost._toBridgedClassCacheRaw ??= {})[nativeType] = exact;
        return exact;
      }
      current = current._enclosing;
    }

    final String nativeTypeNameFull = nativeType.toString();

    // PASS A — precise matching across the whole scope chain: `_FooImpl → Foo`
    // canonicalization, generic-base `name`/`nativeNames` match, name-exact,
    // and longest-nativeName prefix.
    current = this;
    while (current != null) {
      BridgedClass? bridgedClass;

      String nativeTypeName = nativeTypeNameFull;

      if (nativeTypeName.substring(0, 1) == '_') {
        if (nativeTypeName.endsWith('Impl')) {
          nativeTypeName = nativeTypeName.substringBeforeLast('Impl');
        }
        final cleanedName = nativeTypeName.substring(1).substringBefore('<');
        bridgedClass = current._bridgedClassesLookupByType.entries
            .firstWhereOrNull((e) => e.value.name == cleanedName)
            ?.value;
        bridgedClass ??= _longestNativeNamePrefixMatch(current, nativeTypeName);
      } else if (nativeTypeName.contains('<')) {
        final baseTypeName = nativeTypeName.substring(
          0,
          nativeTypeName.indexOf('<'),
        );
        bridgedClass = current._bridgedClassesLookupByType.entries
            .firstWhereOrNull(
              (e) =>
                  baseTypeName == e.value.name ||
                  (e.value.nativeNames?.contains(baseTypeName) ?? false),
            )
            ?.value;
      }
      bridgedClass ??= current._bridgedClassesLookupByType.entries
          .firstWhereOrNull((e) => e.value.name == nativeTypeName)
          ?.value;
      bridgedClass ??= _longestNativeNamePrefixMatch(current, nativeTypeName);

      if (bridgedClass != null) {
        (cacheHost._toBridgedClassCacheRaw ??= {})[nativeType] = bridgedClass;
        return bridgedClass;
      }

      current = current._enclosing;
    }

    // PASS A2 — SUFFIX fallback across the whole chain.
    if (nativeTypeNameFull.contains('<')) {
      final suffixBase = nativeTypeNameFull.substring(
        0,
        nativeTypeNameFull.indexOf('<'),
      );
      current = this;
      while (current != null) {
        final match = _longestNameSuffixMatch(current, suffixBase);
        if (match != null) {
          (cacheHost._toBridgedClassCacheRaw ??= {})[nativeType] = match;
          return match;
        }
        current = current._enclosing;
      }
    }

    // PASS B — corroborated prefix fallback across the whole scope chain.
    current = this;
    while (current != null) {
      final bridgedClass = current._bridgedClassesLookupByType.entries
          .firstWhereOrNull((e) {
            final bridgeName = e.value.name;
            if (bridgeName.length < 3 ||
                !nativeTypeNameFull.startsWith(bridgeName) ||
                nativeTypeNameFull.length <= bridgeName.length) {
              return false;
            }
            return _prefixMatchIsCorroborated(e.value, nativeTypeNameFull);
          })
          ?.value;
      if (bridgedClass != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[Environment] Matched native type '$nativeTypeNameFull' to bridge '${bridgedClass.name}' via corroborated prefix matching",
          );
        }
        (cacheHost._toBridgedClassCacheRaw ??= {})[nativeType] = bridgedClass;
        return bridgedClass;
      }
      current = current._enclosing;
    }

    (cacheHost._toBridgedClassCacheRaw ??= {})[nativeType] = null;
    return null;
  }

  /// Whether [bridge] declares a relationship to [nativeTypeNameFull], beyond
  /// its name happening to be a prefix of it.
  ///
  /// SCD132. Two corroborations, and both are things somebody WROTE DOWN rather
  /// than things a string comparison noticed:
  ///
  ///   * `nativeNames` names the type (or its base, before any type arguments).
  ///     That is the bridge saying "I speak for this native type".
  ///   * the supertype registry relates the two names in either direction —
  ///     `BridgedClass.registerSupertypes` is how a bridge package declares a
  ///     hierarchy, and an edge between them is a declared relationship.
  ///
  /// Deliberately NOT a third rule for "the name looks close enough". That is
  /// what PASS B already was.
  static bool _prefixMatchIsCorroborated(
    BridgedClass bridge,
    String nativeTypeNameFull,
  ) {
    final base = nativeTypeNameFull.split('<').first;
    final declared = bridge.nativeNames;
    if (declared != null &&
        (declared.contains(nativeTypeNameFull) || declared.contains(base))) {
      return true;
    }
    // Either direction: the registry records "X's supertypes include Y", and
    // which of the pair is the subtype depends on which way the bridge package
    // wrote the hierarchy.
    if (BridgedClass.transitiveSupertypeNames(base).contains(bridge.name)) {
      return true;
    }
    if (BridgedClass.transitiveSupertypeNames(bridge.name).contains(base)) {
      return true;
    }
    return false;
  }

  /// Strips a native type name down to the part the structural suffix rule can
  /// match against: generic arguments and a leading private `_` both carry no
  /// dispatch information.
  ///
  /// `_CompactIterator<int, String>` → `CompactIterator`, which then suffix-
  /// matches the `Iterator` bridge.
  static String _structuralBaseName(String nativeTypeName) {
    var name = nativeTypeName;
    final angle = name.indexOf('<');
    if (angle >= 0) {
      name = name.substring(0, angle);
    }
    if (name.startsWith('_')) {
      name = name.substring(1);
    }
    return name;
  }

  /// Finds the bridged class in [env] whose `name` is the LONGEST proper suffix
  /// of [baseTypeName].
  ///
  /// Longest-wins is the specificity rule: `_BodyBoxConstraints` ends with both
  /// `Constraints` and `BoxConstraints`, and `_HashSetIterator` would end with
  /// a hypothetical `Iterator` and `SetIterator`. Picking the longer name picks
  /// the more derived bridge. Names shorter than three characters are ignored
  /// for the same reason PASS B ignores them — a two-letter bridge name is a
  /// coincidence generator, not evidence.
  ///
  /// A bridge whose name equals [baseTypeName] outright is deliberately NOT
  /// matched here: that is an exact-name hit, which the precise passes own.
  BridgedClass? _longestNameSuffixMatch(Environment env, String baseTypeName) {
    BridgedClass? best;
    int bestLen = 0;
    for (final entry in env._bridgedClassesLookupByType.entries) {
      final name = entry.value.name;
      if (name.length < 3 || name.length <= bestLen) continue;
      if (baseTypeName.length <= name.length) continue;
      if (!baseTypeName.endsWith(name)) continue;
      bestLen = name.length;
      best = entry.value;
    }
    return best;
  }

  /// Finds the bridged class whose `nativeNames` contains the LONGEST entry
  /// that is a prefix of [nativeTypeName].
  ///
  /// Cluster HASHSET fix (mirror of tom_d4rt/lib/src/environment.dart):
  /// when multiple bridges declare overlapping native name prefixes (e.g. Set
  /// has `_HashSet`, Iterator has `_HashSetIterator`), the previous
  /// `firstWhereOrNull` would match whichever bridge was registered first —
  /// typically Set, since it registers before Iterator in `core.dart`. That
  /// made `_HashSetIterator` resolve to Set's bridge and fail with
  /// `Bridged class 'Set' has no instance method named 'moveNext'`. Choosing
  /// the longest prefix means an exact `_HashSetIterator` entry on Iterator
  /// wins over Set's shorter `_HashSet` prefix.
  BridgedClass? _longestNativeNamePrefixMatch(
    Environment env,
    String nativeTypeName,
  ) {
    BridgedClass? best;
    int bestLen = 0;
    for (final entry in env._bridgedClassesLookupByType.entries) {
      final names = entry.value.nativeNames;
      if (names == null) continue;
      for (final name in names) {
        if (name.length > bestLen && nativeTypeName.startsWith(name)) {
          bestLen = name.length;
          best = entry.value;
        }
      }
    }
    return best;
  }

  // Method to define bridged enums
  void defineBridgedEnum(BridgedEnum bridgedEnum, {String? sourceUri}) {
    final name = bridgedEnum.name;
    if (_values.containsKey(name) ||
        _bridgedClasses.containsKey(name) ||
        _bridgedEnums.containsKey(name)) {
      // SCE25: same rule as classes and values — a cross-package same-name
      // enum is ambiguous, not last-wins. Before this, the displaced enum had
      // no `qualifier.Name` to be reached by either, so it was simply gone.
      final prior = _bridgedEnumsRaw?[name];
      if (sourceUri != null && prior != null) {
        if (_markAmbiguousBridgeName(name, prior, bridgedEnum, sourceUri)) {
          return;
        }
      } else {
        Logger.warn(
          "Redefining bridged enum or colliding with existing definition: $name",
        );
      }
    }
    if (sourceUri != null) _bridgeSourceUrisOrNew[name] = sourceUri;
    // SCD194: record before overwriting. The warning above is the only other
    // trace and it is off in a normal run, so without this the displaced enum
    // is simply gone — no candidate list, nothing for a guard to count. The
    // class path has done this unconditionally since SCC76; this is the same
    // bookkeeping on the namespace that lacked it.
    _recordShadowedEnum(name, _bridgedEnumsRaw?[name], bridgedEnum);
    _bridgedEnumsOrNew[name] = bridgedEnum;
    // ghissues21: an alias defined here follows its target's current
    // registration. Bridge files each register their own BridgedEnum of a
    // shared enum (Flutter's WidgetState is in three); an alias bound to the
    // first one kept it after a later registration replaced the name, so
    // `MaterialState` and `WidgetState` were two objects.
    _enumAliasTargetsRaw?.forEach((alias, target) {
      if (target == name) _bridgedEnumsOrNew[alias] = bridgedEnum;
    });
    Logger.debugLazy(() => "[Environment] Defined bridge for enum: $name");
  }

  /// Stashes a same-name enum that a new registration is about to displace, so
  /// every candidate stays enumerable via [findAllBridgedEnumsByName].
  ///
  /// The enum counterpart of [_recordShadowedBridge], with the same no-op
  /// cases: a null prior, or a prior that IS the replacement (a re-export of
  /// one definition through two paths, which is not a collision).
  void _recordShadowedEnum(
    String name,
    BridgedEnum? prior,
    BridgedEnum replacement,
  ) {
    if (prior == null || identical(prior, replacement)) return;
    final shadowed = _shadowedEnumsOrNew.putIfAbsent(name, () => []);
    if (!shadowed.any((e) => identical(e, prior))) shadowed.add(prior);
    shadowed.removeWhere((e) => identical(e, replacement));
  }

  /// Returns every bridged enum registered under [name] across the scope chain
  /// — the primary (last-wins) enum of each scope first, followed by any
  /// same-name enums it displaced.
  ///
  /// Mirrors [findAllBridgedClassesByName]. Returns an empty list when no enum
  /// with [name] is registered, and a single-element list in the ordinary case;
  /// a longer list means two different definitions are competing for the name,
  /// which is what `scc76_bridge_name_collision_test.dart` asserts against.
  List<BridgedEnum> findAllBridgedEnumsByName(String name) {
    final result = <BridgedEnum>[];
    Environment? current = this;
    while (current != null) {
      final primary = current._bridgedEnumsRaw?[name];
      if (primary != null && !result.any((e) => identical(e, primary))) {
        result.add(primary);
      }
      final shadowed = current._shadowedEnumsRaw?[name];
      if (shadowed != null) {
        for (final e in shadowed) {
          if (!result.any((x) => identical(x, e))) result.add(e);
        }
      }
      current = current._enclosing;
    }
    return result;
  }

  /// Checks if the given object is a bridged enum value
  BridgedEnum? findBridgedEnumForValue(Object value) {
    // Fast-path: bridged enums only ever wrap native Enum instances. Bailing
    // out early for non-enums avoids walking the entire enum registry (and,
    // since Cluster-D added a prefix-import recursion, prevents potential
    // cycles through `_prefixedImports` for non-enum values that callers in
    // `runtime_types.dart` may probe with).
    if (value is! Enum) return null;
    return _findBridgedEnumForValueImpl(value, <Environment>{});
  }

  BridgedEnum? _findBridgedEnumForValueImpl(
    Object value,
    Set<Environment> visited,
  ) {
    // Cluster-D follow-up (pointer_data_test stack overflow): prefixed
    // imports can form cycles in the env graph (a prefixed env's
    // `_enclosing` may point back into an env that already contains it
    // via `_prefixedImports`). Track visited envs to break the cycle.
    if (!visited.add(this)) return null;
    for (final bridgedEnum in _bridgedEnums.values) {
      for (final enumValue in bridgedEnum.values.values) {
        if (enumValue.nativeValue == value) {
          return bridgedEnum;
        }
      }
    }
    // Cluster-D (key_event_type_test): prefixed imports (e.g. `import 'dart:ui'
    // as ui`) store their bridged enums in a sibling environment under
    // _prefixedImports rather than on the _enclosing chain. Search those too
    // so enum-value lookup succeeds regardless of how the enum's library was
    // imported.
    for (final prefixedEnv in _prefixedImports.values) {
      final found = prefixedEnv._findBridgedEnumForValueImpl(value, visited);
      if (found != null) return found;
    }
    return _enclosing?._findBridgedEnumForValueImpl(value, visited);
  }

  /// Gets the BridgedEnumValue for a native enum value
  BridgedEnumValue? getBridgedEnumValue(Object value) {
    // Fast-path: bridged enums only ever wrap native Enum instances. Bailing
    // out early for non-enums avoids walking the entire enum registry (and,
    // since Cluster-D added a prefix-import recursion, prevents potential
    // cycles through `_prefixedImports` for non-enum values that callers in
    // `runtime_types.dart` may probe with).
    if (value is! Enum) return null;
    return _getBridgedEnumValueImpl(value, <Environment>{});
  }

  BridgedEnumValue? _getBridgedEnumValueImpl(
    Object value,
    Set<Environment> visited,
  ) {
    // Cluster-D follow-up (pointer_data_test stack overflow): prefixed
    // imports can form cycles in the env graph (a prefixed env's
    // `_enclosing` may point back into an env that already contains it
    // via `_prefixedImports`). Track visited envs to break the cycle.
    if (!visited.add(this)) return null;
    for (final bridgedEnum in _bridgedEnums.values) {
      for (final enumValue in bridgedEnum.values.values) {
        if (enumValue.nativeValue == value) {
          return enumValue;
        }
      }
    }
    // Cluster-D (key_event_type_test): prefixed imports (e.g. `import 'dart:ui'
    // as ui`) store their bridged enums in a sibling environment under
    // _prefixedImports rather than on the _enclosing chain. Search those too
    // so enum-value lookup succeeds regardless of how the enum's library was
    // imported.
    for (final prefixedEnv in _prefixedImports.values) {
      final found = prefixedEnv._getBridgedEnumValueImpl(value, visited);
      if (found != null) return found;
    }
    return _enclosing?._getBridgedEnumValueImpl(value, visited);
  }

  /// Sentinel returned by [lookup] when [name] resolves to no binding in the
  /// whole chain. A fresh identity object so it can never collide with a real
  /// stored value (including `null`). Lets callers on the hot path distinguish
  /// "absent" from "present-but-null" WITHOUT throwing — see [lookup].
  static final Object kNotFound = Object();

  /// Retrieves the value associated with [name], throwing
  /// `RuntimeD4rtException("Undefined variable: ...")` when it is absent.
  ///
  /// Thin wrapper over [lookup]: this is the throwing contract the bulk of the
  /// interpreter relies on. Resolution callers that fall back on a miss (e.g.
  /// implicit-`this` member access in [InterpreterVisitor.visitSimpleIdentifier])
  /// should call [lookup] directly to avoid the cost of constructing, throwing
  /// and catching an exception — with its stack-trace capture — on every miss.
  ///
  /// The message is built by [undefinedVariableMessage], which appends a reason
  /// when [name] is one of the deliberately-unbridged SDK identifiers (SCB30).
  ///
  /// A variable initialized lazily - a static or top-level one with an
  /// initializer, or a `late` one - reads as its VALUE, initializing it if
  /// needed (GitHub #10), as any read of it in a script does. Code that must
  /// see the [LateVariable] holder itself, to assign through it, uses
  /// [getBinding].
  dynamic get(String name) {
    final value = getBinding(name);
    return value is LateVariable ? value.value : value;
  }

  /// The binding of [name] as stored, throwing like [get] when it is absent:
  /// a [LateVariable] holder is returned as the holder, uninitialized or not.
  dynamic getBinding(String name) {
    final deferred = _deferredPrefix;
    if (deferred != null && !_deferredLoaded && name != 'loadLibrary') {
      throw DeferredLibraryNotLoadedD4rtException(deferred);
    }
    final value = lookup(name);
    if (identical(value, kNotFound)) {
      throw undefinedNameError(name);
    }
    return value;
  }

  /// Whether [name] is defined anywhere in this environment's chain, WITHOUT
  /// evaluating it (SCG6).
  ///
  /// [lookup] answers the same question but returns the VALUE, and for a
  /// registered global getter that means calling the host's getter. A
  /// pre-execution check that asks about every candidate name must not run
  /// host code, so it asks here. Every scope [lookup] consults is consulted:
  /// prefixed imports, values (a getter counts, uncalled), bridged classes and
  /// bridged enums, and an ambiguous name counts as defined — the ambiguity is
  /// reported where it is used.
  bool isDefined(String name) {
    // `prefix.Name` (PR #8): a relationship clause written with an import
    // prefix is asked about by its qualified name. It is defined when the
    // nearest scope importing [prefix] defines `Name`; an unknown prefix is
    // not defined, never a fallback to the bare name.
    final dot = name.indexOf('.');
    if (dot > 0) {
      final prefix = name.substring(0, dot);
      for (Environment? env = this; env != null; env = env._enclosing) {
        final imported = env._prefixedImports[prefix];
        if (imported != null) {
          return imported.isDefined(name.substring(dot + 1));
        }
      }
      return false;
    }
    for (Environment? env = this; env != null; env = env._enclosing) {
      if (env._prefixedImports.containsKey(name) ||
          env._values.containsKey(name) ||
          env._bridgedClasses.containsKey(name) ||
          env._bridgedEnums.containsKey(name) ||
          (env._ambiguousBridgeNamesRaw?.containsKey(name) ?? false)) {
        return true;
      }
    }
    return false;
  }

  /// Non-throwing variant of [get]: resolves [name] across the lexical chain
  /// (locals, bridged classes/enums, prefixed imports) and returns [kNotFound]
  /// instead of throwing when nothing matches.
  ///
  /// Why this exists: the lexical → implicit-`this` fallback in
  /// [InterpreterVisitor.visitSimpleIdentifier] runs on every bare-identifier
  /// read. For an instance-member reference (a field/getter named without
  /// `this.`) the lexical probe necessarily misses, and the old throwing [get]
  /// turned that routine miss into a thrown+caught `RuntimeD4rtException` with a
  /// captured stack trace — thousands per second under an animation loop,
  /// dominating both CPU and allocation. Returning a sentinel keeps the miss on
  /// the normal return path. (The rare malformed-prefix errors below still
  /// throw — they are genuine errors, not "not found".)
  Object? lookup(String name) {
    // Env.get is the single hottest interpreter path (perf plan round 2, T1).
    // Two structural choices keep it cheap:
    //   1. Walk the enclosing chain ITERATIVELY rather than via `get` recursion,
    //      so each scope level costs one loop turn instead of a virtual call
    //      plus re-entry of the per-level guards below.
    //   2. Probe `_values` ONCE on the local-hit path: read the value first and
    //      only fall back to `containsKey` when the read is null (to tell a key
    //      mapped to null from an absent key). The common non-null hit pays a
    //      single hash instead of `containsKey` + `[]`.
    Environment? env = this;
    while (env != null) {
      if (Logger.isDebug) {
        Logger.debug(
          '[Env.get] Attempting to get "$name" in env: ${env.hashCode}',
        ); // Log attempt + env hash
      }

      // Prefixed-import resolution only applies when this environment actually
      // holds prefixed imports — true only at import scopes (typically the
      // global env), never at the function/block/loop scopes walked on the hot
      // path. The `isNotEmpty` length-check is O(1) and lets us skip a
      // `containsKey` hash plus a `name.contains('.')` scan on every lookup.
      final prefixed = env._prefixedImportsRaw;
      if (prefixed != null && prefixed.isNotEmpty) {
        // Check first if the name directly corresponds to a prefixed import.
        final prefixedHit = prefixed[name];
        if (prefixedHit != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[Env.get] Name '$name' corresponds to a prefixed import. Returning the prefixed environment.",
            );
          }
          return prefixedHit; // Return the Environment itself.
        }

        // Check if it's a prefixed access (ex: math.pi)
        if (name.contains('.')) {
          final parts = name.split('.');
          if (parts.length == 2) {
            final prefix = parts[0];
            final identifier = parts[1];
            final prefixEnv = prefixed[prefix];
            if (prefixEnv != null) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[Env.get] Prefixed access for '$name'. Searching for '$identifier' in the prefixed environment '$prefix'.",
                );
              }
              // Recursive call on the stored environment for the prefix.
              // No need to check _enclosing here, the prefixed environment will do that.
              try {
                return prefixEnv.get(identifier);
              } on DeferredLibraryNotLoadedD4rtException {
                rethrow;
              } on RuntimeD4rtException catch (e) {
                // If the identifier is not found in the prefixed environment, we want the original error to be propagated.
                // Or, according to the desired semantics, we could raise a new error indicating that 'identifier' was not found IN 'prefix'.
                throw RuntimeD4rtException.resolutionFailure(
                  "Undefined name '$identifier' in imported prefix '$prefix'. Original error: ${e.message}",
                  originalException: e.originalException,
                  originalStackTrace: e.originalStackTrace,
                );
              }
            } else {
              // The prefix itself is not found as a prefixed import.
              // We could fall into the normal search if 'prefix.identifier' is a valid variable name.
              // However, in Dart, an identifier cannot contain a '.' except for access.
              // So, if the prefix is not in _prefixedImports, it's an error.
              if (Logger.isDebug) {
                Logger.debug(
                  "[Env.get] Prefix '$prefix' for '$name' not found in prefixed imports.",
                );
              }
            }
          } else {
            // Handle the case of multiple points, for example a.b.c. For now, we only support prefix.identifier.
            Logger.warn(
              "[Env.get] Name '$name' contains multiple points, not supported for simple prefixed access.",
            );
            // Falling into the normal search could be an option, but let's raise an error for now
            // because it probably indicates an unexpected usage or an invalid variable name.
            throw RuntimeD4rtException(
              "Complex prefixed access not supported: $name. Use the form prefix.identifier.",
            );
          }
        }
      }

      // Cell-backed binding wins over a raw entry. Null-skip on local frames.
      final cells = env._cellsRaw;
      if (cells != null) {
        final cell = cells[name];
        if (cell != null) {
          if (Logger.isDebug) {
            Logger.debug(
              '[Env.get] Found cell-backed \'$name\' locally in env: ${env.hashCode}',
            );
          }
          return cell.read();
        }
      }

      // Normal search. Single probe: read once, only re-check `containsKey`
      // when the read returned null (key-mapped-to-null vs absent).
      final localValue = env._values[name];
      // SCE25: a value bridged under one name by two packages is ambiguous,
      // and the check has to sit HERE, before the value is returned — this is
      // the first branch of the walk, so a check further down never runs for a
      // name that is in `_values`. The map is null until a real cross-package
      // collision occurs, so this is a null-read on the hot path.
      if (env._ambiguousBridgeNamesRaw?[name] case final ambiguous?
          when localValue != null || env._values.containsKey(name)) {
        return _resolveAmbiguityInImportScope(name, env, ambiguous);
      }
      if (localValue != null || env._values.containsKey(name)) {
        final snapshotOwner = env.staticFieldSnapshotOwner;
        if (snapshotOwner != null && env.holdsStaticFieldSnapshot(name)) {
          return snapshotOwner.staticFields[name];
        }
        if (Logger.isDebug) {
          Logger.debug(
            '[Env.get] Found \'$name\' locally in env: ${env.hashCode}',
          );
        }
        // Unwrap GlobalGetter for lazy evaluation
        if (localValue is GlobalGetter) {
          return localValue();
        }
        return localValue;
      }

      // Bridged classes/enums are registered only at import/global scopes, so
      // these backing fields are null at every function/block/loop frame.
      final bridgedClasses = env._bridgedClassesRaw;
      if (bridgedClasses != null && bridgedClasses.containsKey(name)) {
        final ambiguous = env._ambiguousBridgeNamesRaw?[name];
        if (ambiguous != null) {
          return _resolveAmbiguityInImportScope(name, env, ambiguous);
        }
        if (Logger.isDebug) {
          Logger.debug(
            " [Env.get] Found bridged class '$name' locally in env: ${env.hashCode}",
          );
        }
        return bridgedClasses[name];
      }

      final bridgedEnums = env._bridgedEnumsRaw;
      if (env._ambiguousBridgeNamesRaw?[name] case final ambiguous?
          when (bridgedEnums != null && bridgedEnums.containsKey(name)) ||
              env._values.containsKey(name)) {
        return _resolveAmbiguityInImportScope(name, env, ambiguous);
      }

      // Check for bridged enums
      if (bridgedEnums != null && bridgedEnums.containsKey(name)) {
        if (Logger.isDebug) {
          Logger.debug(
            " [Env.get] Found bridged enum '$name' locally in env: ${env.hashCode}",
          );
        }
        return bridgedEnums[name];
      }

      // Move up the lexical scope chain (iterative — no recursion).
      final parent = env._enclosing;
      if (Logger.isDebug && parent != null) {
        if (Logger.isDebug) {
          Logger.debug(
            '[Env.get] Looking for \'$name\' in parent env: ${parent.hashCode}',
          );
        }
      }
      env = parent;
    }

    if (Logger.isDebug) {
      Logger.debug(
        '[Env.get] \'$name\' not found in env chain starting from: $hashCode (no parent)',
      ); // Log chain end
    }
    return kNotFound;
  }

  /// Sentinel returned by [lookupForIdentifier] when [name] resolved directly
  /// to an instance member on the innermost `InterpretedInstance` `'this'`
  /// before reaching module/global scopes. The receiver is in [lastSeenThis].
  static final Object kImplicitThisHit = Object();

  /// Innermost `'this'` binding encountered by the most recent
  /// [lookupForIdentifier] call (read immediately by `visitSimpleIdentifier`
  /// before any re-entrant call).
  static Object? lastSeenThis;

  /// Single-pass identifier resolution for `visitSimpleIdentifier`.
  ///
  /// Walks the lexical chain ONCE:
  /// - Locals / method params / enclosing closures hit before `'this'` return
  ///   immediately with zero `'this'` or global re-lookup.
  /// - At the `'this'`-owning frame (detected in O(1) via [_thisBinding]), an
  ///   `InterpretedInstance` member short-circuits via [kImplicitThisHit]
  ///   before touching module/global bridge tables (matching Dart scoping:
  ///   locals → instance members → library/imports).
  /// - On [kNotFound], [lastSeenThis] already holds any `'this'` seen along
  ///   the chain, avoiding a second walk or exception from `environment.get('this')`.
  Object? lookupForIdentifier(
    String name, {
    bool skipImplicitThis = false,
    InterpretedClass? lexicalOwnerClass,
  }) {
    Environment? env = this;
    Object? seenThis;
    while (env != null) {
      final prefixed = env._prefixedImportsRaw;
      if (prefixed != null && prefixed.isNotEmpty) {
        final prefixedHit = prefixed[name];
        if (prefixedHit != null) {
          lastSeenThis = seenThis;
          return prefixedHit;
        }
        if (name.contains('.')) {
          final parts = name.split('.');
          if (parts.length == 2) {
            final prefixEnv = prefixed[parts[0]];
            if (prefixEnv != null) {
              try {
                final hit = prefixEnv.get(parts[1]);
                lastSeenThis = seenThis;
                return hit;
              } on DeferredLibraryNotLoadedD4rtException {
                rethrow;
              } on RuntimeD4rtException catch (e) {
                throw RuntimeD4rtException.resolutionFailure(
                  "Undefined name '${parts[1]}' in imported prefix '${parts[0]}'. Original error: ${e.message}",
                  originalException: e.originalException,
                  originalStackTrace: e.originalStackTrace,
                );
              }
            }
          } else {
            throw RuntimeD4rtException(
              "Complex prefixed access not supported: $name. Use the form prefix.identifier.",
            );
          }
        }
      }

      final cells = env._cellsRaw;
      if (cells != null) {
        final cell = cells[name];
        if (cell != null) {
          final val = cell.read();
          lastSeenThis = seenThis;
          return val;
        }
      }

      final localValue = env._values[name];
      if (env._ambiguousBridgeNamesRaw?[name] case final ambiguous?
          when localValue != null || env._values.containsKey(name)) {
        return _resolveAmbiguityInImportScope(name, env, ambiguous);
      }
      if (localValue != null || env._values.containsKey(name)) {
        final snapshotOwner = env.staticFieldSnapshotOwner;
        if (snapshotOwner != null && env.holdsStaticFieldSnapshot(name)) {
          lastSeenThis = seenThis;
          return snapshotOwner.staticFields[name];
        }
        if (localValue is GlobalGetter) {
          final val = localValue();
          lastSeenThis = seenThis;
          return val;
        }
        lastSeenThis = seenThis;
        return localValue;
      }

      // Check implicit `this.<name>` right at the `this`-owning frame before
      // climbing into module/global scopes (locals & params above already won).
      // Inside extension methods (skipImplicitThis: true), enclosing/global
      // scope shadows `this` members. Inside a class method, only the class's
      // own declared members shadow library/global declarations (inherited
      // superclass members lose to globals per Dart lexical scoping).
      if (seenThis == null) {
        final thisVal = env._thisBinding;
        if (thisVal != null) {
          seenThis = thisVal;
          if (!skipImplicitThis && thisVal is InterpretedInstance) {
            final inLexicalClass = lexicalOwnerClass != null
                ? lexicalOwnerClass.declaresOwnInstanceMember(name)
                : thisVal.hasInstanceMember(name);
            if (inLexicalClass) {
              lastSeenThis = thisVal;
              return kImplicitThisHit;
            }
          }
        }
      }

      final bridgedClasses = env._bridgedClassesRaw;
      if (bridgedClasses != null && bridgedClasses.containsKey(name)) {
        final ambiguous = env._ambiguousBridgeNamesRaw?[name];
        if (ambiguous != null) {
          return _resolveAmbiguityInImportScope(name, env, ambiguous);
        }
        final bc = bridgedClasses[name];
        lastSeenThis = seenThis;
        return bc;
      }

      final bridgedEnums = env._bridgedEnumsRaw;
      if (env._ambiguousBridgeNamesRaw?[name] case final ambiguous?
          when (bridgedEnums != null && bridgedEnums.containsKey(name)) ||
              env._values.containsKey(name)) {
        return _resolveAmbiguityInImportScope(name, env, ambiguous);
      }
      if (bridgedEnums != null && bridgedEnums.containsKey(name)) {
        final be = bridgedEnums[name];
        lastSeenThis = seenThis;
        return be;
      }

      env = env._enclosing;
    }

    lastSeenThis = seenThis;
    return kNotFound;
  }

  /// Unwraps bridge wrappers for setter assignment.
  ///
  /// GEN-054: BridgedEnumValue wraps native enum values during interpretation.
  /// When assigning to a native setter, we need to unwrap back to the native value.
  Object? _unwrapForSetter(Object? value) {
    if (value is BridgedEnumValue) {
      return value.nativeValue;
    }
    // Add other unwrapping cases here as needed
    return value;
  }

  Object? assign(String name, Object? value) {
    final deferred = _deferredPrefix;
    if (deferred != null && !_deferredLoaded) {
      throw DeferredLibraryNotLoadedD4rtException(deferred);
    }
    if (Logger.isDebug) {
      Logger.debug(
        "[Env.assign] Attempting to assign '$name' = $value in env: $hashCode",
      );
    }
    final cells = _cellsRaw;
    if (cells != null) {
      final cell = cells[name];
      if (cell != null) {
        cell.write(value);
        // S3b additive: a slotted local's slot mirror stays in sync when the
        // write arrives through a path other than the original `define`.
        if (_slotIndex != null) {
          final slot = _slotIndex![name];
          if (slot != null) _slots![slot] = value;
        }
        return value;
      }
    }
    if (_values.containsKey(name)) {
      final existing = _values[name];

      // Handle GlobalGetter with setter - call the native setter instead of replacing
      if (existing is GlobalGetter) {
        if (existing.hasSetter) {
          if (Logger.isDebug) {
            Logger.debug(
              " [Env.assign] Calling setter for GlobalGetter '$name'",
            );
          }
          // Unwrap BridgedEnumValue to its native value before calling the setter.
          // GEN-054: This ensures bridged enum values can be assigned to native setters.
          final unwrappedValue = _unwrapForSetter(value);
          existing.setter!(unwrappedValue);
          return value;
        } else {
          // GlobalGetter without setter - not assignable
          throw RuntimeD4rtException(
            "Cannot assign to read-only global getter '$name'. "
            "This global only has a getter, not a setter.",
          );
        }
      }

      if (Logger.isDebug) {
        Logger.debug(
          " [Env.assign] Assigned '$name' locally in env: $hashCode",
        );
      }
      // SCE103: a write to a typed local is checked against the type written
      // at its DECLARATION. The binding may widen the value — Dart's `int` to
      // `double` — so the checked value is what gets stored and returned, not
      // the one that came in.
      final declared = _declaredTypes?[name];
      if (declared != null) value = declared.bind(this, value);
      _values[name] = value;
      // S3b additive: keep a slotted local's slot in sync when its value is set
      // through `assign` (async-init resume, late init) rather than the original
      // `define`, so the debug parity assert holds. O(1) null-guarded — frames
      // with no slotted local skip the map probe entirely.
      if (_slotIndex != null) {
        final slot = _slotIndex![name];
        if (slot != null) _slots![slot] = value;
      }
      final snapshotOwner = staticFieldSnapshotOwner;
      if (snapshotOwner != null && holdsStaticFieldSnapshot(name)) {
        snapshotOwner.setStaticField(name, value);
      }
      return value;
    }

    if (_bridgedClasses.containsKey(name)) {
      throw RuntimeD4rtException(
        "Cannot assign to the name of a bridged class: $name",
      );
    }

    // Prevent assigning to bridged enum names
    if (_bridgedEnums.containsKey(name)) {
      throw RuntimeD4rtException(
        "Cannot assign to the name of a bridged enum: $name",
      );
    }

    final parent = _enclosing;
    if (parent != null) {
      if (Logger.isDebug) {
        Logger.debug(
          " [Env.assign] '$name' not found locally, assigning in parent env: ${parent.hashCode}",
        );
      }
      return parent.assign(name, value); // Delegate to the parent environment
    }

    if (Logger.isDebug) {
      Logger.debug(
        "[Env.assign] Variable '$name' not found for assignment, throwing error.",
      );
    }
    throw RuntimeD4rtException.resolutionFailure(
      "Assigning to undefined variable '$name'.",
    );
  }

  // Check if a variable is defined in *this* specific scope
  bool isDefinedLocally(String name) {
    return _values.containsKey(name);
  }

  Map<String, STypedefDeclaration>? _typeAliasesRaw;

  /// Records a generic or parameterized named-type alias AST declaration
  /// (e.g. `typedef T = C<num>;` or `typedef T<Y, X> = C<X, Y>;`) so
  /// constructor call sites can expand and substitute type arguments.
  void defineTypeAlias(String name, STypedefDeclaration decl) {
    (_typeAliasesRaw ??= {})[name] = decl;
  }

  /// Looks up a named-type alias declaration registered in this environment
  /// chain.
  STypedefDeclaration? lookupTypeAlias(String name) {
    final map = _typeAliasesRaw;
    if (map != null) {
      final hit = map[name];
      if (hit != null) return hit;
    }
    return _enclosing?.lookupTypeAlias(name);
  }

  /// Whether [name] is bound here to a class, mixin or enum that an import
  /// brought in, rather than one this environment declared. A library's own
  /// declaration shadows an imported one of the same name, as in Dart: pass 1
  /// creates its placeholder over the import (ghissues18).
  bool holdsImportedTypeDeclaration(String name) {
    final value = _values[name];
    return (value is InterpretedClass || value is InterpretedEnum) &&
        !_isOwnTypeDeclaration(value);
  }

  /// Whether [value] is a class, mixin or enum declared in this environment.
  bool _isOwnTypeDeclaration(Object? value) =>
      (value is InterpretedClass &&
          identical(value.classDefinitionEnvironment, this)) ||
      (value is InterpretedEnum &&
          identical(value.declarationEnvironment, this));

  /// Gets the raw value for a variable if defined locally, without GlobalGetter unwrapping.
  ///
  /// This is useful when you need to access the GlobalGetter wrapper itself
  /// rather than the value it returns. Returns null if not defined locally.
  Object? getRawValueIfDefined(String name) {
    if (_values.containsKey(name)) {
      return _values[name];
    }
    return null;
  }

  // Find the environment where a variable is defined
  Environment? findDefiningEnvironment(String name) {
    if (_cells.containsKey(name) || _values.containsKey(name)) {
      return this;
    }
    final parent = _enclosing;
    if (parent != null) {
      return parent.findDefiningEnvironment(name);
    }
    return null; // Not found in this scope or any enclosing scope
  }

  // Method to add unnamed extensions
  void addUnnamedExtension(InterpretedExtension extension) {
    _unnamedExtensionsOrNew.add(extension);
  }

  /// ghissues70 (GitHub #18): the extension the member access being
  /// evaluated goes to by its receiver's static type (a resolved bundle's
  /// static facts, see `InterpreterVisitor.noteExtensionReceiver`), with its
  /// receiver. Read by [findExtensionMember] for that receiver only. The
  /// extension is named by (library, name) as the fact names it - the name
  /// alone is null for every unnamed extension, so it cannot be the whole
  /// key - and [receiverType] is the receiver's static type, used only to
  /// choose among same-library candidates by their `on` type.
  static (Object?, String?, String?, RuntimeType?)? _preferredExtension;

  /// Records that a lookup on [receiver] prefers the named extension
  /// [extensionName]; null clears it.
  static void preferExtension(Object? receiver, String? extensionName) {
    _preferredExtension = extensionName == null
        ? null
        : (receiver, null, extensionName, null);
  }

  /// Records that a lookup on [receiver] prefers the extension a static
  /// fact names: [extensionName] (null for an unnamed extension) declared
  /// in [extensionLibraryUri], for a receiver of static type
  /// [receiverType].
  static void preferStaticExtension(
    Object? receiver,
    String extensionLibraryUri,
    String? extensionName,
    RuntimeType? receiverType,
  ) {
    _preferredExtension = (
      receiver,
      extensionLibraryUri,
      extensionName,
      receiverType,
    );
  }

  Callable? _preferredExtensionMember(
    Object? target,
    Callable? Function(InterpretedExtension extension) lookup,
  ) {
    final preferred = _preferredExtension;
    if (preferred == null) return null;
    Object? held(Object? v) => v is BridgedInstance ? v.nativeObject : v;
    if (!identical(held(preferred.$1), held(target))) return null;
    final libraryUri = preferred.$2;
    final name = preferred.$3;
    final candidates = <(InterpretedExtension, Callable)>[];
    for (final current in _extensionScopes()) {
      for (final ext in [
        ...current._unnamedExtensions,
        ...?current._namedExtensionsRaw,
      ]) {
        if (candidates.any((c) => identical(c.$1, ext))) continue;
        if (ext.name != name) continue;
        if (libraryUri != null &&
            ext.libraryUri != null &&
            ext.libraryUri != libraryUri) {
          continue;
        }
        final member = lookup(ext);
        if (member != null) candidates.add((ext, member));
      }
    }
    if (candidates.isEmpty) return null;
    if (candidates.length == 1) return candidates.first.$2;
    // Several extensions share the fact's (library, name) - unnamed
    // extensions on different `on` types in one library. Dart chose by the
    // receiver's static type: keep the candidates whose `on` type it is a
    // subtype of, then the most specific of those.
    final receiverType = preferred.$4;
    RuntimeType effectiveOnType(InterpretedExtension ext) =>
        ext.isOnNullableType && ext.onType is! NullableRuntimeType
        ? NullableRuntimeType(ext.onType)
        : ext.onType;
    var pool = candidates;
    if (receiverType != null) {
      final matching = [
        for (final c in candidates)
          if (c.$1.hasOnType &&
              _matchesExtensionType(receiverType, effectiveOnType(c.$1)))
            c,
      ];
      if (matching.isNotEmpty) pool = matching;
    }
    var best = pool.first;
    for (final candidate in pool.skip(1)) {
      if (!candidate.$1.hasOnType || !best.$1.hasOnType) continue;
      final candidateOn = effectiveOnType(candidate.$1);
      final bestOn = effectiveOnType(best.$1);
      if (candidateOn.isSubtypeOf(bestOn) &&
          !bestOn.isSubtypeOf(candidateOn)) {
        best = candidate;
      }
    }
    return best.$2;
  }

  // Method to find applicable extension members (Placeholder)
  ///
  /// ghissues56: [setter] looks up the setter [name] instead of the getter,
  /// method or operator - an extension may declare both under one name.
  Callable? findExtensionMember(
    Object? target,
    String name, {
    InterpreterVisitor? visitor,
    bool setter = false,
  }) {
    Callable? lookup(InterpretedExtension extension) =>
        setter ? extension.findSetter(name) : extension.findMember(name);
    // ghissues70: the extension the access's static fact names wins, as Dart
    // picks the extension by the receiver's static type. Checked before the
    // null-target search below: a fact can name an extension for a null
    // receiver too (`extension on T?`, or `E(null)?.m`).
    final preferred = _preferredExtensionMember(target, lookup);
    if (preferred != null) return preferred;
    // G-DOV-10/11 FIX: Handle null targets by searching extensions on nullable types
    if (target == null) {
      return _findNullableExtensionMember(name, setter: setter);
    }

    // Defer `getRuntimeType(target)` until an extension actually declares a
    // member with [name]. Checking `lookup(ext) != null` BEFORE
    // `_matchesExtensionType` turns misses (99%+ of calls, e.g. operators and
    // ordinary members) from O(extensions × subtype-walk) into a handful of
    // O(1) map probes with zero allocations.
    RuntimeType? targetType;
    bool targetTypeComputed = false;
    RuntimeType? resolveTargetType() {
      if (!targetTypeComputed) {
        targetTypeComputed = true;
        targetType = getRuntimeType(target);
      }
      return targetType;
    }

    Callable? searchEnv(Environment current) {
      final unnamed = current._unnamedExtensionsRaw;
      if (unnamed != null) {
        for (var i = 0; i < unnamed.length; i++) {
          final ext = unnamed[i];
          if (!ext.hasOnType) continue;
          final member = lookup(ext);
          if (member == null) continue;
          final tt = resolveTargetType();
          if (tt == null) return null;
          if (_matchesExtensionType(tt, ext.onType, value: target)) {
            if (Logger.isDebug) {
              Logger.debug(
                " [Environment] Found extension member '$name' in unnamed ext on ${ext.onType.name}",
              );
            }
            return member;
          }
        }
      }
      final named = current._namedExtensionsRaw;
      if (named != null) {
        for (var i = 0; i < named.length; i++) {
          final value = named[i];
          if (!value.hasOnType) continue;
          final member = lookup(value);
          if (member == null) continue;
          final tt = resolveTargetType();
          if (tt == null) return null;
          if (_matchesExtensionType(tt, value.onType, value: target)) {
            if (Logger.isDebug) {
              Logger.debug(
                "[Environment] Found extension member '$name' in named ext '${value.name}' on ${value.onType.name}",
              );
            }
            return member;
          } else if (tt is NativeFunction &&
              visitor != null &&
              value.onType is NativeFunction) {
            final valueType = value.onType as NativeFunction;
            if (valueType.name == tt.name) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[Environment] Found extension member '$name' in named ext '${value.name}' on ${value.onType.name}",
                );
              }
              return member;
            }
          }
        }
      }
      return null;
    }

    for (Environment? env = this; env != null; env = env._enclosing) {
      final found = searchEnv(env);
      if (found != null) return found;
      final prefixed = env._prefixedImportsRaw;
      if (prefixed != null) {
        for (final prefixedEnv in prefixed.values) {
          final pf = searchEnv(prefixedEnv);
          if (pf != null) return pf;
        }
      }
    }
    return null; // Not found
  }

  Iterable<Environment> _extensionScopes() sync* {
    for (Environment? env = this; env != null; env = env._enclosing) {
      yield env;
      final prefixed = env._prefixedImportsRaw;
      if (prefixed != null) yield* prefixed.values;
    }
  }

  /// G-DOV-10/11 FIX: Find extension members for null targets by checking
  /// extensions declared with nullable on-types (e.g., `extension on String?`).
  Callable? _findNullableExtensionMember(String name, {bool setter = false}) {
    Callable? lookup(InterpretedExtension extension) =>
        setter ? extension.findSetter(name) : extension.findMember(name);

    Callable? searchEnv(Environment current) {
      final unnamed = current._unnamedExtensionsRaw;
      if (unnamed != null) {
        for (var i = 0; i < unnamed.length; i++) {
          final ext = unnamed[i];
          if (ext.isOnNullableType && ext.hasOnType) {
            final member = lookup(ext);
            if (member != null) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[Environment] Found nullable extension member '$name' in unnamed ext on ${ext.onType.name}?",
                );
              }
              return member;
            }
          }
        }
      }
      final named = current._namedExtensionsRaw;
      if (named != null) {
        for (var i = 0; i < named.length; i++) {
          final value = named[i];
          if (value.isOnNullableType && value.hasOnType) {
            final member = lookup(value);
            if (member != null) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[Environment] Found nullable extension member '$name' in named ext '${value.name}' on ${value.onType.name}?",
                );
              }
              return member;
            }
          }
        }
      }
      return null;
    }

    for (Environment? env = this; env != null; env = env._enclosing) {
      final found = searchEnv(env);
      if (found != null) return found;
      final prefixed = env._prefixedImportsRaw;
      if (prefixed != null) {
        for (final prefixedEnv in prefixed.values) {
          final pf = searchEnv(prefixedEnv);
          if (pf != null) return pf;
        }
      }
    }
    return null;
  }

  /// Checks if a target type matches an extension's `on` type.
  ///
  /// This relaxes the matching for raw types (types without type arguments):
  /// - If target type is `List` (no type args) and extension is on `List<T>`, allow match
  /// - The extension itself handles type constraints at runtime
  bool _matchesExtensionType(
    RuntimeType targetType,
    RuntimeType extensionOnType, {
    Object? value,
  }) {
    if (extensionOnType is NullableRuntimeType) {
      if (targetType.name == 'Null') return true;
      final innerTarget = targetType is NullableRuntimeType
          ? targetType.inner
          : targetType;
      return _matchesExtensionType(
        innerTarget,
        extensionOnType.inner,
        value: value,
      );
    }
    if (extensionOnType.name == 'Object' ||
        extensionOnType.name == 'Object?' ||
        extensionOnType.name == 'dynamic') {
      return true;
    }
    // First try the normal subtype check. Pass the value through so types
    // that need a runtime hierarchy probe (e.g. BridgedEnum.isSubtypeOf
    // checking the underlying native enum against an interface like
    // WidgetStatesConstraint) can perform it.
    if (targetType.isSubtypeOf(extensionOnType, value: value)) {
      return true;
    }

    // Bug-98: a raw receiver type (a native `List`, whose type arguments are
    // not available at runtime) matches an extension on the same type with
    // type arguments (`List<int>`). Only when `targetType` is actually raw
    // (not an AppliedRuntimeType with explicit type arguments, for which
    // `isSubtypeOf` above already gave the exact answer) and nullability is
    // compatible (a nullable target cannot match a non-nullable extension).
    final targetUnwrapped = targetType is NullableRuntimeType
        ? targetType.inner
        : targetType;
    final nullCompatible =
        targetType is! NullableRuntimeType ||
        extensionOnType is NullableRuntimeType;
    if (nullCompatible &&
        targetUnwrapped is! AppliedRuntimeType &&
        _sameDeclaration(targetType, extensionOnType)) {
      if (Logger.isDebug) {
        Logger.debug(
          "[_matchesExtensionType] Allowing raw-type match: ${targetType.name}",
        );
      }
      return true;
    }

    return false;
  }

  /// Whether [a] and [b] are the same declaration once type arguments are
  /// removed: the same type object, or two bridges over the same native type.
  static bool _sameDeclaration(RuntimeType a, RuntimeType b) {
    if (a is NullableRuntimeType && b is NullableRuntimeType) {
      a = a.inner;
      b = b.inner;
    } else if (b is NullableRuntimeType) {
      b = b.inner;
    }
    while (a is AppliedRuntimeType) {
      a = a.baseType;
    }
    while (b is AppliedRuntimeType) {
      b = b.baseType;
    }
    if (identical(a, b)) return true;
    return a is BridgedClass &&
        b is BridgedClass &&
        a.nativeType == b.nativeType;
  }

  // Placeholder helper to get RuntimeType - needs actual implementation
  RuntimeType? getRuntimeType(Object? value) {
    if (value is InterpretedExtensionTypeInstance) {
      // The interpreter models extension-type values as wrappers; their
      // runtime type is the extension type itself (which knows how to compare
      // as a subtype of its representation type).
      return value.extensionType;
    }
    if (value is InterpretedInstance) {
      final args = value.typeArguments;
      if (args == null || args.isEmpty) {
        return value.klass;
      }
      return normalizeRuntimeType(
        resolveTypeParameterPlaceholders(value.valueType),
      );
    }
    if (value is InterpretedExtensionTypeInstance) {
      return value.extensionType;
    }
    if (value is BridgedInstance) {
      if (value.typeArguments.isNotEmpty) {
        return normalizeRuntimeType(
          AppliedRuntimeType(value.bridgedClass, value.typeArguments),
        );
      }
      return value.bridgedClass;
    }
    // G-DOV2-7 FIX: Handle InterpretedEnumValue - return its parent enum as the type
    if (value is InterpretedEnumValue) {
      return value.parentEnum;
    }
    // Bucket #4 fix: Handle BridgedEnumValue so extension lookups against the
    // enum's parent BridgedEnum can succeed (e.g. WidgetStateOperators on a
    // WidgetState value).
    if (value is BridgedEnumValue) {
      return value.enumType;
    }
    // SCC46: the same for a value that reaches us UNWRAPPED — a native `Enum`
    // straight off a bridge return or a call argument. Without this branch it
    // falls through to `toBridgedClass` below, whose PASS B fuzzy fallback
    // claims any bridge whose name is a >=3-char prefix of the native type
    // name. Flutter's registry is dense with such pairs, so `TextDirection`
    // resolved to the `Text` widget bridge, `ThemeMode` to `Theme`,
    // `BorderStyle` to `Border`, `CupertinoButtonSize` to `CupertinoButton`.
    // The declared-parameter check then rejected correct arguments with
    // `type 'Text' is not a subtype of type 'TextDirection'`.
    // Mirror of tom_d4rt/lib/src/environment.dart.
    if (value is Enum) {
      final bridgedEnum = findBridgedEnumForValue(value);
      if (bridgedEnum != null) return bridgedEnum;
    }
    // DFUB5: a tear-off / closure carries a structural function type so that
    // `is FunctionType` checks and function return-type validation compare real
    // parameter/return shapes instead of collapsing to plain `Function`.
    if (value is InterpretedFunction) {
      return normalizeRuntimeType(value.callableRuntimeType);
    }
    if (value is NativeFunction && value.typeParameterNames.isNotEmpty) {
      return normalizeRuntimeType(value.callableRuntimeType);
    }
    if (value is InstantiatedCallable) {
      final target = value.target;
      if (target is GenericCallable) {
        return normalizeRuntimeType(
          target.instantiateCallableRuntimeType(value.typeArguments),
        );
      }
    }
    if (value is Callable &&
        value is! RuntimeType &&
        value is! BridgedMethodCallable &&
        value is! BridgedStaticMethodCallable) {
      return const NamedRuntimeType('Function');
    }
    // DFUB5: derive a structural record type from the record's live field
    // values so `is RecordType` and record return-type validation see the real
    // shape (positional arity + named keys + per-field types).
    if (value is InterpretedRecord) {
      final positional = <RuntimeType>[
        for (final field in value.positionalFields)
          getRuntimeType(field) ?? const NamedRuntimeType('dynamic'),
      ];
      final named = <String, RuntimeType>{};
      value.namedFields.forEach((key, fieldValue) {
        named[key] =
            getRuntimeType(fieldValue) ?? const NamedRuntimeType('dynamic');
      });
      return normalizeRuntimeType(
        RecordRuntimeType(
          positionalFieldTypes: positional,
          namedFieldTypes: named,
        ),
      );
    }
    // Handle Dart primitive/core types by looking them up in the environment
    // Assumes core types (String, int, bool, List, Map, etc.) are registered as BridgedClass
    // `int` is tested before `double` and the chain stops at the first match:
    // compiled to JavaScript every number is a double, so `1 is double` is
    // true there, and testing both let `double` overwrite `int` — every
    // integer then typed as `double` and `[1, 2]` was refused where a
    // `List<int>` is declared (DFIN8, found by the browser test). `1.0 is int`
    // is also true on the web; that is Dart's own web semantics.
    final String? typeName = switch (value) {
      null => 'Null',
      String() => 'String',
      int() => 'int',
      double() => 'double',
      bool() => 'bool',
      List() => 'List',
      Map() => 'Map',
      _ => null,
    };

    if (typeName != null) {
      // Cluster C26 FIX: For List/Map, prefer a more-specific bridged class
      // (e.g. Uint8List, Int32List) registered for the actual runtime type.
      // `value is List` matches typed-data subclasses, which previously
      // collapsed their runtime type to plain `List` and broke return-type
      // checks on functions declared to return `Uint8List` and friends.
      // If `toBridgedClass` resolves to a more specific bridge, return it;
      // otherwise fall through to the generic lookup below.
      if (value != null && (typeName == 'List' || typeName == 'Map')) {
        if (!_isInterpreterOwned(value)) {
          final specific = _lookupBridgedClassForType(value.runtimeType);
          if (specific != null && specific.name != typeName) {
            return specific;
          }
        }
      }
      try {
        final typeObj = get(typeName); // Look up the type name
        if (typeObj is RuntimeType) {
          return typeObj;
        } else {
          Logger.warn(
            "[getRuntimeType] Found symbol '$typeName' but it's not a RuntimeType (${typeObj?.runtimeType})",
          );
        }
      } on RuntimeD4rtException {
        Logger.warn(
          "[getRuntimeType] RuntimeType for primitive '$typeName' not found in environment.",
        );
      }
    }

    // For other native objects (e.g., DateTime, Duration, StatelessElement,
    // Container, ...), consult the persistent cache on [_cacheHostEnv] first so
    // private/subclass types like StatelessElement never re-scan all bridges or
    // construct RuntimeD4rtException + guest stack traces on every build().
    if (value != null) {
      final rt = value.runtimeType;
      final cacheHost = _cacheHostEnv();
      final rtCache = cacheHost._runtimeTypeCacheRaw;
      if (rtCache != null && rtCache.containsKey(rt)) {
        return rtCache[rt];
      }

      BridgedClass? resolved;
      if (_isInterpreterOwned(value)) {
        for (Environment? env = this; env != null; env = env._enclosing) {
          final exact = env._bridgedClassesLookupByType[rt];
          if (exact != null) {
            resolved = exact;
            break;
          }
        }
      } else {
        resolved = _lookupBridgedClassForType(rt);
      }
      if (resolved != null) {
        (cacheHost._runtimeTypeCacheRaw ??= {})[rt] = resolved;
        return resolved;
      }

      // C20a fix: When the runtime type isn't a registered bridge (e.g.
      // StatelessElement, StatefulElement, _WidgetStateOr), fall back to
      // `isAssignable` iteration ONCE per distinct runtimeType and cache the
      // answer on [_cacheHostEnv].
      Environment? current = this;
      BridgedClass? bestMatch;
      while (current != null) {
        for (final entry in current._bridgedClassesLookupByType.entries) {
          final bridge = entry.value;
          if (bridge.isAssignable != null && bridge.isAssignable!(value)) {
            bestMatch = bridge;
          }
        }
        current = current._enclosing;
      }
      (cacheHost._runtimeTypeCacheRaw ??= {})[rt] = bestMatch;
      if (bestMatch != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[getRuntimeType] Resolved native $rt via "
            "isAssignable to BridgedClass(${bestMatch.name})",
          );
        }
        return bestMatch;
      }
    }

    return null; // Type couldn't be determined
  }

  /// SCD92: the applied runtime type of [value] when its type arguments are
  /// determinable, or null when they are not.
  ///
  /// A native collection carries no element type d4rt can read back — `<int>[1]`
  /// and `[1]` are the same object — so the arguments are derived from the
  /// CONTENTS, and only when every element agrees. An interpreted instance
  /// carries its own arguments and is simply asked for them. Everything else,
  /// including every bridged instance, returns null.
  ///
  /// A null result means "not determinable", and every caller must read it as
  /// permission to pass rather than as a mismatch: an empty or heterogeneous
  /// collection is a correct argument to a typed parameter, not a wrong one.
  ///
  /// DFUB6 wrote this derivation inside the visitor for the generic return
  /// check; SCD92 moved it here so the binding check ([ResolvedBinding]) — a
  /// parameter, a for-each variable — decides the same question the same way.
  AppliedRuntimeType? appliedRuntimeTypeOf(Object? value) {
    if (value is InterpretedInstance) {
      final args = value.typeArguments;
      if (args != null && args.isNotEmpty) {
        return AppliedRuntimeType(value.klass, [
          for (final a in args)
            normalizeRuntimeType(resolveTypeParameterPlaceholders(a)),
        ]);
      }
      final vt = value.valueType;
      return vt is AppliedRuntimeType ? vt : null;
    }
    if (value is BridgedInstance) {
      final native = value.nativeObject;
      if (native is List || native is Set || native is Map) {
        final written = writtenCollectionTypeArgumentsOf(native);
        final args = written != null && written.isNotEmpty
            ? written
            : value.typeArguments;
        if (args.isNotEmpty) {
          final base = getRuntimeType(value) ?? value.bridgedClass;
          return AppliedRuntimeType(base, args);
        }
      } else if (value.typeArguments.isNotEmpty) {
        return AppliedRuntimeType(value.bridgedClass, value.typeArguments);
      }
    }
    final native = value is BridgedInstance ? value.nativeObject : value;
    if (native is List || native is Set || native is Map) {
      final written = writtenCollectionTypeArgumentsOf(native);
      if (written != null && written.isNotEmpty) {
        final base = getRuntimeType(value);
        if (base != null) return AppliedRuntimeType(base, written);
      }
    }
    if (native is List) {
      final elem = _homogeneousElementType(native);
      if (elem == null) return null;
      final base = getRuntimeType(value);
      return base == null ? null : AppliedRuntimeType(base, [elem]);
    }
    if (native is Set) {
      final elem = _homogeneousElementType(native);
      if (elem == null) return null;
      final base = getRuntimeType(value);
      return base == null ? null : AppliedRuntimeType(base, [elem]);
    }
    if (native is Map) {
      final keyType = _homogeneousElementType(native.keys);
      final valType = _homogeneousElementType(native.values);
      if (keyType == null || valType == null) return null;
      final base = getRuntimeType(value);
      return base == null ? null : AppliedRuntimeType(base, [keyType, valType]);
    }
    return null;
  }

  /// How many elements [_homogeneousElementType] reads (SCF28).
  ///
  /// A native collection carries no element type the interpreter can read
  /// back, so a declared `List<T>` is checked against the type its CONTENTS
  /// share. Reading all of them made every binding of a typed collection cost
  /// time linear in its length — measured 2026-09-22 at about 0.096 us per
  /// element per binding, half a millisecond for 5000 elements. Reading a
  /// fixed prefix makes it O(1): measured 2026-09-29, the overhead of
  /// `List<int> v = c;` over `var v = c;` is flat at about 4 us from 100 to
  /// 5000 elements, against 98 us and 474 us before.
  ///
  /// The bound is 8 because of what the suites depend on, measured by
  /// running both interpreters' full suites with smaller bounds: at 1 exactly
  /// one case fails (F-SCD92-6, a heterogeneous `[1, 'a']` whose disagreement
  /// is at index 1); at 2 and at 4 none does. 8 is that deepest index with a
  /// fourfold margin.
  ///
  /// It changes one answer. Every homogeneous collection, and every one that
  /// disagrees within the prefix, is answered exactly as the full walk
  /// answered it. A collection that agrees for the whole prefix and disagrees
  /// later used to be "heterogeneous" and pass; it is now checked against the
  /// prefix's type — and refused only when that type is not the declared
  /// argument, i.e. only when an element is provably not a `T`, which Dart
  /// refuses too. The full walk never caught a wrong element anywhere: one
  /// disagreement made the whole collection pass.
  static const int elementTypeSample = 8;

  /// The shared runtime type of the first [elementTypeSample] elements of
  /// [items], or null when they are none, disagree, or include one whose type
  /// is unknown.
  RuntimeType? _homogeneousElementType(Iterable<Object?> items) {
    RuntimeType? common;
    var read = 0;
    bool isEnumType(RuntimeType r) =>
        r is InterpretedEnum || r is BridgedEnum || r.name == 'Enum';
    for (final item in items) {
      final t = getRuntimeType(item);
      if (t == null) return null;
      if (common == null) {
        common = t;
      } else if (common.name != t.name) {
        if (isEnumType(common) && isEnumType(t)) {
          common = findBridgedClassByName('Enum') ??
              const NamedRuntimeType('Enum');
        } else {
          return null;
        }
      }
      // After the element, not before: checking first would still fetch one
      // element past the prefix from the iterator.
      if (++read == elementTypeSample) break;
    }
    return common;
  }

  /// The environment an `import ... as prefix` of this exported environment
  /// binds to the prefix: the names the library exports, filtered by
  /// [showNames] / [hideNames], and nothing behind them, so a prefixed lookup
  /// that misses fails as it does in Dart (pull request #8).
  ///
  /// [scriptGlobal] is the script's global scope. `dart:core` and `dart:async`
  /// export it, because they are registered where the script inherits them
  /// rather than in a library of their own; a prefix on them reaches what that
  /// scope inherits, but not the script's own declarations.
  Environment prefixSurface(
    Environment scriptGlobal, {
    Set<String>? showNames,
    Set<String>? hideNames,
  }) {
    if (identical(this, scriptGlobal)) {
      return Environment(enclosing: _enclosing ?? this);
    }
    return shallowCopyFiltered(showNames: showNames, hideNames: hideNames);
  }

  /// Creates a shallow copy of this environment, optionally filtering symbols.
  ///
  /// If [showNames] is provided, only symbols (values, bridged classes, enums, prefixed imports)
  /// whose names are in [showNames] will be included in the new environment.
  /// If [hideNames] is provided, all symbols will be included *except* those
  /// whose names are in [hideNames].
  ///
  /// It is an error to provide both [showNames] and [hideNames].
  /// Unnamed extensions are always copied.
  ///
  /// The copy has no enclosing scope: it holds the names it was given and
  /// nothing behind them. An exported environment encloses the script's
  /// global scope, so a copy that kept it let a hidden or undeclared name fall
  /// through to a same-named script declaration (pull request #8).
  Environment shallowCopyFiltered({
    Set<String>? showNames,
    Set<String>? hideNames,
  }) {
    final newEnv = Environment();

    bool isIncluded(String name, {String? shownAs}) {
      bool include = true;
      if (showNames != null) {
        include =
            showNames.contains(name) ||
            (shownAs != null && showNames.contains(shownAs));
      }
      if (include && hideNames != null) {
        include =
            !hideNames.contains(name) &&
            (shownAs == null || !hideNames.contains(shownAs));
      }
      return include;
    }

    // Filter _values
    _values.forEach((name, value) {
      final shownAs = _combinatorName(name);
      if (isIncluded(name, shownAs: shownAs)) {
        newEnv._values[name] = value;
        if (value is InterpretedExtension) {
          (newEnv._namedExtensionsRaw ??= []).add(value);
        }
      }
    });

    // Share cell-backed bindings by reference (Phase 3): an importer must
    // observe the same storage as the exporting module, otherwise a reload or a
    // write in one frame would be invisible in the other.
    _cellsRaw?.forEach((name, cell) {
      if (isIncluded(name)) {
        newEnv._cellsOrNew[name] = cell;
      }
    });

    // Filter _bridgedClasses and rebuild _bridgedClassesLookupByType
    _bridgedClasses.forEach((name, bridgedClass) {
      if (isIncluded(name)) {
        newEnv._bridgedClassesOrNew[name] = bridgedClass;
        newEnv._bridgeNativeTypesOrNew[name] = bridgedClass.nativeType;
        newEnv._bridgedClassesLookupByTypeOrNew[bridgedClass.nativeType] =
            bridgedClass;
        final sourceUri = _bridgeSourceUrisRaw?[name];
        if (sourceUri != null) newEnv._bridgeSourceUrisOrNew[name] = sourceUri;
        final candidates = _ambiguousBridgeNamesRaw?[name];
        if (candidates != null) {
          newEnv._ambiguousBridgeNamesOrNew[name] = Map.of(candidates);
          for (final qualifier in candidates.keys) {
            final alias = _prefixedImports[qualifier];
            if (alias != null) newEnv._prefixedImportsOrNew[qualifier] = alias;
          }
        }
      }
    });

    // Filter _bridgedEnums
    _bridgedEnums.forEach((name, bridgedEnum) {
      if (isIncluded(name)) {
        newEnv._bridgedEnumsOrNew[name] = bridgedEnum;
      }
    });

    // Filter _prefixedImports
    _prefixedImports.forEach((name, environment) {
      if (isIncluded(name)) {
        newEnv._prefixedImportsOrNew[name] = environment;
      }
    });

    // Copy unnamed extensions (cannot be filtered by name)
    newEnv._unnamedExtensionsOrNew.addAll(_unnamedExtensions);

    if (Logger.isDebug) {
      Logger.debug(
        "[Environment.shallowCopyFiltered] Created filtered environment. Original size: ${_values.length} values. New size: ${newEnv._values.length} values.",
      );
    }
    return newEnv;
  }

  /// Whether [a] and [b] denote the same native class declaration, even when
  /// built in different generations.
  ///
  /// Hot reload rebuilds every stdlib surface per evaluation while bundle
  /// modules reuse their previous generation's environments, so a reload
  /// re-merge routinely compares two distinct-but-equivalent [BridgedClass]
  /// instances (e.g. `UnmodifiableListView` re-exported from
  /// `dart:collection` through `package:collection`). The native [Type] is
  /// the stable identity across generations; object identity is not.
  ///
  /// Placeholder bridges are excluded: `Function`-typed typedef shells and
  /// the `dynamic` bridge share one [Type] across genuinely different
  /// declarations, so they keep the legacy identity rule.
  static bool _sameBridgedClass(BridgedClass a, BridgedClass b) {
    if (identical(a, b)) return true;
    final t = a.nativeType;
    if (t != b.nativeType) return false;
    if (t == Function || t == dynamic) return false;
    return true;
  }

  /// Generation-tolerant identity for bridged enums: same name and same
  /// value set (e.g. a `dart:*` enum re-exported through an interpreted
  /// barrel, rebuilt on every evaluation). Falls back to the legacy identity
  /// rule on any mismatch, so genuinely different same-named enums still
  /// conflict.
  static bool _sameBridgedEnum(BridgedEnum a, BridgedEnum b) {
    if (identical(a, b)) return true;
    if (a.name != b.name) return false;
    if (a.values.length != b.values.length) return false;
    for (final key in a.values.keys) {
      if (!b.values.containsKey(key)) return false;
    }
    return true;
  }

  /// Imports definitions from another environment into this one.
  /// Can be filtered using [show] or [hide] combinators.
  /// If no filter is provided, all symbols from [other] are merged.
  /// This method directly modifies the current environment.
  ///
  /// When [errorOnConflict] is true (used by `export` directives merging into
  /// a library's exported environment — see Cluster EXPORT, I-MISC-40/41),
  /// duplicate symbols with non-identical definitions raise a
  /// `RuntimeD4rtException('Name conflict in environment: ...')` instead of
  /// silently overwriting. The default `false` preserves the import-wins
  /// semantics expected of regular `import` directives.
  void importEnvironment(
    Environment other, {
    Set<String>? show,
    Set<String>? hide,
    bool errorOnConflict = false,
  }) {
    Environment sourceEnvToImportFrom;

    if (show != null || hide != null) {
      sourceEnvToImportFrom = other.shallowCopyFiltered(
        showNames: show,
        hideNames: hide,
      );
      if (Logger.isDebug) {
        Logger.debug(
          "[Environment.importEnvironment] Importing from a filtered version of other env (hashCode: ${other.hashCode}).",
        );
      }
    } else {
      sourceEnvToImportFrom = other;
      if (Logger.isDebug) {
        Logger.debug(
          "[Environment.importEnvironment] Importing directly from other env (hashCode: ${other.hashCode}).",
        );
      }
    }

    // Perform the merge from sourceEnvToImportFrom
    sourceEnvToImportFrom._values.forEach((name, value) {
      if (_values.containsKey(name)) {
        // Allow if it's the same value (e.g., same class/function imported via different paths)
        if (!identical(_values[name], value)) {
          // A top-level getter and its corresponding setter may be imported or
          // exported from different libraries: merge them into a LibraryProperty
          // instead of overwriting or reporting a conflict.
          final existing = _values[name];
          if (existing is InterpretedFunction &&
              value is InterpretedFunction &&
              (existing.isGetter || existing.isSetter) &&
              (value.isGetter || value.isSetter) &&
              existing.isGetter != value.isGetter) {
            _values[name] = LibraryProperty(
              getter: existing.isGetter ? existing : value,
              setter: existing.isSetter ? existing : value,
            );
            return;
          }
          if (existing is LibraryProperty &&
              value is InterpretedFunction &&
              ((value.isGetter && existing.getter == null) ||
                  (value.isSetter && existing.setter == null))) {
            _values[name] = value.isGetter
                ? existing.withGetter(value)
                : existing.withSetter(value);
            return;
          }
          if (value is LibraryProperty &&
              existing is InterpretedFunction &&
              ((existing.isGetter && value.getter == null) ||
                  (existing.isSetter && value.setter == null))) {
            _values[name] = existing.isGetter
                ? value.withGetter(existing)
                : value.withSetter(existing);
            return;
          }
          // ghissues18: a class, mixin or enum this environment declares
          // shadows an imported one of the same name; the import does not
          // replace it.
          if (_isOwnTypeDeclaration(_values[name])) return;
          if (errorOnConflict) {
            // Cluster EXPORT (I-MISC-40/41): export-merge cannot silently
            // overwrite — a library that re-publishes two different
            // definitions of the same name is malformed.
            throw RuntimeD4rtException(
              "Name conflict in environment: Symbol '$name' is already defined.",
            );
          }
          // GEN-100 FIX: Import wins for value conflicts too.
          // This handles cases where a pre-registered function or variable
          // is overwritten by an explicit import.
          if (Logger.isDebug) {
            Logger.debug(
              "[Environment.importEnvironment] GEN-100: Overwriting pre-registered "
              "value '$name' with imported version",
            );
          }
          _values[name] = value;
          if (value is InterpretedExtension) {
            final list = _namedExtensionsRaw ??= [];
            if (!list.any((e) => identical(e, value))) list.add(value);
          }
        }
        // Same value, skip the duplicate
        return;
      }
      if (_bridgedClasses.containsKey(name) ||
          _bridgedEnums.containsKey(name) ||
          _prefixedImports.containsKey(name)) {
        if (errorOnConflict) {
          throw RuntimeD4rtException(
            "Name conflict in environment: Symbol '$name' is already defined.",
          );
        }
        // GEN-100 FIX: Import values can override pre-registered bridged
        // types when a library re-exports something with the same name.
        if (Logger.isDebug) {
          Logger.debug(
            "[Environment.importEnvironment] GEN-100: Import value '$name' "
            "replaces pre-registered type definition",
          );
        }
      }
      _values[name] = value;
      if (value is InterpretedExtension) {
        final list = _namedExtensionsRaw ??= [];
        if (!list.any((e) => identical(e, value))) list.add(value);
      }
    });

    // Share cell-backed bindings by reference: an imported top-level variable
    // must be the SAME storage the exporting module reads and writes, so a
    // reload (or a write through either frame) is visible on both sides.
    sourceEnvToImportFrom._cellsRaw?.forEach((name, cell) {
      final existingCell = _cellsRaw?[name];
      if (existingCell != null) {
        if (identical(existingCell, cell)) return;
        if (errorOnConflict) {
          throw RuntimeD4rtException(
            "Name conflict in environment: Symbol '$name' is already defined.",
          );
        }
        if (Logger.isDebug) {
          Logger.debug(
            "[Environment.importEnvironment] Overriding cell-backed value '$name' "
            "with the imported declaration",
          );
        }
      }
      _values.remove(name);
      _cellsOrNew[name] = cell;
    });

    sourceEnvToImportFrom._bridgedClasses.forEach((name, bridgedClass) {
      if (_bridgedClasses.containsKey(name)) {
        // Allow if it's the same bridged class. Identity covers the common
        // case; the native-type check covers the same declaration rebuilt in
        // another generation (reload re-merges of re-exported stdlib
        // bridges) — without it every reload throws a spurious conflict.
        if (_sameBridgedClass(_bridgedClasses[name]!, bridgedClass)) {
          return;
        }
        if (errorOnConflict) {
          throw RuntimeD4rtException(
            "Name conflict in environment: Symbol '$name' is already defined.",
          );
        }
        // GEN-100 FIX: When a bridged class with the same name but different
        // definition exists (e.g., dart:ui.TextStyle pre-registered vs
        // painting.TextStyle from an explicit import), the IMPORT WINS.
        // This matches Dart's import semantics: explicit imports take priority
        // over pre-registered (ambient) definitions.
        if (Logger.isDebug) {
          Logger.debug(
            "[Environment.importEnvironment] GEN-100: Overwriting pre-registered "
            "bridged class '$name' with imported version",
          );
        }
        // Preserve the displaced same-name bridge so every candidate stays
        // enumerable.
        final displaced = _bridgedClassesRaw?[name];
        _recordShadowedBridge(name, displaced, bridgedClass);
        // ...but "import wins" only settles import-vs-AMBIENT. Two *imports*
        // that each bring a different class under one name are peers, and Dart
        // rejects the bare name rather than picking one. [_importedBridgeNames]
        // is what tells the two situations apart: the displaced binding is
        // listed there only if it too arrived through an import.
        if (displaced != null &&
            displaced.nativeType != bridgedClass.nativeType &&
            _importedBridgeNames.contains(name)) {
          if (_markAmbiguousBridgeName(
            name,
            displaced,
            bridgedClass,
            sourceEnvToImportFrom._bridgeSourceUrisRaw?[name],
          )) {
            // The incoming declaration is a `dart:*` one that the sitting
            // non-platform declaration shadows: importing `dart:ui` after
            // `package:flutter/widgets.dart` must not move `TextStyle`.
            _bridgedClassesLookupByTypeOrNew[bridgedClass.nativeType] =
                bridgedClass;
            _invalidateResolutionCache();
            return;
          }
        }
        _bridgedClassesOrNew[name] = bridgedClass;
        _bridgeNativeTypesOrNew[name] = bridgedClass.nativeType;
        _bridgedClassesLookupByTypeOrNew[bridgedClass.nativeType] =
            bridgedClass;
        _noteImportedBridge(name, sourceEnvToImportFrom._bridgeSourceUrisRaw);
        _invalidateResolutionCache();
        return;
      }
      if (_values.containsKey(name) ||
          _bridgedEnums.containsKey(name) ||
          _prefixedImports.containsKey(name)) {
        if (errorOnConflict) {
          throw RuntimeD4rtException(
            "Name conflict in environment: Symbol '$name' is already defined.",
          );
        }
        // Cluster A fix: a local script-level declaration (interpreted enum,
        // class, function, or top-level variable) shadows an imported bridged
        // class with the same name. Per Dart import semantics local
        // declarations always win over imports for unprefixed names — silently
        // skip the import. Type-based lookups still find the bridge via the
        // global _bridgedClassesLookupByType map.
        if (Logger.isDebug) {
          Logger.debug(
            "[Environment.importEnvironment] Local declaration of '$name' "
            "shadows imported bridged class — skipping import",
          );
        }
        return;
      }
      _bridgedClassesOrNew[name] = bridgedClass;
      _bridgeNativeTypesOrNew[name] = bridgedClass.nativeType;
      _bridgedClassesLookupByTypeOrNew[bridgedClass.nativeType] = bridgedClass;
      _noteImportedBridge(name, sourceEnvToImportFrom._bridgeSourceUrisRaw);
      _invalidateResolutionCache();
    });

    // Carry over any same-name bridges the source itself had shadowed, so a
    // multi-hop import chain keeps every package's bridge reachable for
    // static/constructor fallback.
    sourceEnvToImportFrom._shadowedBridgesRaw?.forEach((name, bridges) {
      for (final bridge in bridges) {
        final current = _bridgedClassesRaw?[name];
        if (current != null && _sameBridgedClass(current, bridge)) continue;
        final shadowed = _shadowedBridgesOrNew.putIfAbsent(name, () => []);
        if (!shadowed.any((b) => identical(b, bridge))) shadowed.add(bridge);
      }
    });

    // Ambiguity travels with the names it describes. A module environment that
    // imports a scope in which `Foo` was ambiguous inherits the ambiguity —
    // otherwise the same bare name would resolve silently one hop away from
    // where it was rejected. The matching `<package>.Foo` aliases come across
    // with `_prefixedImports` below, so the qualified escape stays available.
    // Both maps are null in the overwhelmingly common no-collision case.
    sourceEnvToImportFrom._bridgeSourceUrisRaw?.forEach((name, sourceUri) {
      _bridgeSourceUrisOrNew.putIfAbsent(name, () => sourceUri);
    });
    sourceEnvToImportFrom._ambiguousBridgeNamesRaw?.forEach((name, candidates) {
      _ambiguousBridgeNamesOrNew.putIfAbsent(name, () => {}).addAll(candidates);
    });

    sourceEnvToImportFrom._bridgedEnums.forEach((name, bridgedEnum) {
      if (_bridgedEnums.containsKey(name)) {
        // Allow if it's the same bridged enum (identity, or same
        // declaration rebuilt in another generation — see _sameBridgedEnum).
        if (_sameBridgedEnum(_bridgedEnums[name]!, bridgedEnum)) {
          return;
        }
        if (errorOnConflict) {
          throw RuntimeD4rtException(
            "Name conflict in environment: Symbol '$name' is already defined.",
          );
        }
        // GEN-100 FIX: Import wins for enum conflicts too.
        if (Logger.isDebug) {
          Logger.debug(
            "[Environment.importEnvironment] GEN-100: Overwriting pre-registered "
            "bridged enum '$name' with imported version",
          );
        }
        // SCD194: preserve the displaced enum, as the bridged-class branch
        // above does. "Import wins" decides which one the bare name reaches;
        // it does not make the other one stop existing.
        _recordShadowedEnum(name, _bridgedEnumsRaw?[name], bridgedEnum);
        _bridgedEnumsOrNew[name] = bridgedEnum;
        return;
      }
      if (_values.containsKey(name) ||
          _bridgedClasses.containsKey(name) ||
          _prefixedImports.containsKey(name)) {
        if (errorOnConflict) {
          throw RuntimeD4rtException(
            "Name conflict in environment: Symbol '$name' is already defined.",
          );
        }
        // Cluster A fix: local declaration shadows imported bridged enum.
        // See comment on the bridged-class branch above.
        if (Logger.isDebug) {
          Logger.debug(
            "[Environment.importEnvironment] Local declaration of '$name' "
            "shadows imported bridged enum — skipping import",
          );
        }
        return;
      }
      _bridgedEnumsOrNew[name] = bridgedEnum;
    });

    sourceEnvToImportFrom._prefixedImports.forEach((name, env) {
      if (_prefixedImports.containsKey(name)) {
        // Same identity — nothing to do.
        if (identical(_prefixedImports[name], env)) {
          return;
        }
        // Different env objects bound to the same prefix. This is legal in
        // Dart: multiple files (or even a single file) may declare imports
        // with the same prefix, and the prefix scope is additive over all of
        // them (`import 'dart:math' as m;` and `import 'package:foo' as m;`
        // both expose names via `m.`). In our module loader the per-file
        // module environments each create their own `shallowCopyFiltered`
        // copy of the imported env, so even imports of the *same library*
        // under the same prefix produce non-identical env objects in two
        // different files. Merge the contents instead of throwing.
        _prefixedImports[name]!.importEnvironment(env, errorOnConflict: false);
        return;
      }
      if (_values.containsKey(name) ||
          _bridgedClasses.containsKey(name) ||
          _bridgedEnums.containsKey(name)) {
        throw RuntimeD4rtException(
          "Name conflict in environment: Symbol '$name' (prefixed import) is already defined or collides with another symbol type.",
        );
      }
      _prefixedImportsOrNew[name] = env;
    });

    // Unnamed extensions are additive. C11: Guard against the self-import /
    // shared-reference case where `this` and `sourceEnvToImportFrom` share the
    // same `_unnamedExtensions` list (observed in the foundation/
    // synchronousfuture_test corpus: the module loader returns the importing
    // environment itself for a transitive import, so `addAll(sameList)`
    // iterates the list while mutating it and throws
    // `ConcurrentModificationError`). Skipping the merge is correct: the
    // destination already contains every element of the source.
    if (!identical(
      _unnamedExtensions,
      sourceEnvToImportFrom._unnamedExtensions,
    )) {
      _unnamedExtensionsOrNew.addAll(sourceEnvToImportFrom._unnamedExtensions);
    }

    if (Logger.isDebug) {
      Logger.debug(
        "[Environment.importEnvironment] Merge complete. Current env (hashCode: $hashCode) updated.",
      );
    }
  }

  /// ghissues71: the prefix of a deferred import (`import 'z.dart' deferred
  /// as z;`) when this environment is that prefix's surface; null otherwise.
  String? _deferredPrefix;

  /// Whether the deferred library's `loadLibrary()` has run.
  bool _deferredLoaded = false;

  /// True when this environment is a deferred import prefix whose
  /// `loadLibrary()` has not yet completed.
  bool get isUnloadedDeferred => _deferredPrefix != null && !_deferredLoaded;

  /// Makes this prefix surface a deferred library's, as Dart does: its
  /// `loadLibrary()` returns a completed `Future<void>` (the library is
  /// already loaded with the program) and marks it loaded; a member read
  /// before that throws [DeferredLibraryNotLoadedD4rtException].
  void markDeferred(String prefix) {
    _deferredPrefix = prefix;
    _values['loadLibrary'] = NativeFunction(
      (visitor, positional, named, typeArgs) {
        _deferredLoaded = true;
        return Future<void>.value();
      },
      arity: 0,
      name: 'loadLibrary',
    );
  }

  // New method to handle prefixed imports
  void definePrefixedImport(String prefix, Environment importEnvironment) {
    if (Logger.isDebug) {
      Logger.debug(
        "[Env.definePrefixedImport] Defining prefixed import '$prefix' with environment $importEnvironment (hash: ${importEnvironment.hashCode})",
      );
    }
    final existing = _prefixedImportsRaw?[prefix];
    if (existing != null && !identical(existing, importEnvironment)) {
      final merged = existing.shallowCopyFiltered();
      merged.importEnvironment(importEnvironment, errorOnConflict: false);
      _prefixedImportsOrNew[prefix] = merged;
      return;
    }
    _prefixedImportsOrNew[prefix] = importEnvironment;
  }
}

/// One unprefixed `import` of a module, as the ambiguity check sees it: the
/// imported library, the export surface it brought in, and its combinators.
/// See [Environment.recordUnprefixedImport].
class _UnprefixedImport {
  _UnprefixedImport(this.libraryUri, this.surface, this.show, this.hide);

  final String libraryUri;
  final Environment surface;
  final Set<String>? show;
  final Set<String>? hide;

  // The packages this import reaches, recomputed only when the surface has
  // grown — it can while a cyclic import is still loading.
  Set<String>? _qualifiers;
  int _qualifiersFrom = -1;

  /// Whether the import's combinators let [name] through.
  bool admits(String name) =>
      (show == null || show!.contains(name)) &&
      (hide == null || !hide!.contains(name));

  /// Whether this import reaches the package [qualifier] names.
  bool reaches(String qualifier) {
    final sourceUris = surface._bridgeSourceUrisRaw;
    final size = sourceUris?.length ?? 0;
    var qualifiers = _qualifiers;
    if (qualifiers == null || _qualifiersFrom != size) {
      qualifiers = <String>{};
      for (final uri in [libraryUri, ...?sourceUris?.values]) {
        final q = Environment._qualifierForSourceUri(uri);
        if (q != null) qualifiers.add(q);
      }
      _qualifiers = qualifiers;
      _qualifiersFrom = size;
    }
    return qualifiers.contains(qualifier);
  }
}
