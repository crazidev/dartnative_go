import 'package:tom_d4rt_ast/runtime.dart';

/// Generation stamp per AST node, recorded when a function body is
/// published by [DeclarationRegistry.stabilizeFunction].
///
/// Hot-reload const canonicalization needs to tell code belonging to an
/// older generation (a suspended frame resumed after reload) apart from
/// code belonging to the current one: the older code's `const` literals
/// still denote the pre-reload canonical instances, while the new code's
/// denote instances of the reshaped class. AST nodes carry no generation
/// field of their own, so the registry keeps this side table.
final Expando<int> _astNodeGenerations = Expando<int>('d4rtAstNodeGeneration');

class _AstGenerationTagger extends SAstVisitor<void> {
  final int generation;
  _AstGenerationTagger(this.generation);

  @override
  void visitNode(SAstNode node) {
    _astNodeGenerations[node] = generation;
    node.visitChildren(this);
  }
}

/// Stable identity of a swappable declaration.
///
/// [moduleUri] scopes the name (so `a/foo.dart#Bar#baz` and
/// `b/foo.dart#Bar#baz` never collide), [qualifiedName] is either a top-level
/// name (`foo`) or a class-scoped member (`Bar#baz`, `Bar#new`,
/// `Bar#get value`), and [kind] separates the member tables that share a name
/// space (`method` / `getter` / `setter` / `constructor` / `operator`).
class DeclarationKey {
  final String moduleUri;
  final String qualifiedName;
  final String kind;

  const DeclarationKey(this.moduleUri, this.qualifiedName, this.kind);

  /// Key for declarations that are never registered (closures, bound copies):
  /// they are per-generation by nature, so their identity is irrelevant.
  static const DeclarationKey detached = DeclarationKey('', '', 'detached');

  /// The owning class name when this key addresses a class member.
  String? get ownerClassName {
    final hash = qualifiedName.indexOf('#');
    if (hash <= 0) return null;
    return qualifiedName.substring(0, hash);
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DeclarationKey &&
          other.moduleUri == moduleUri &&
          other.qualifiedName == qualifiedName &&
          other.kind == kind);

  @override
  int get hashCode => Object.hash(moduleUri, qualifiedName, kind);

  @override
  String toString() => 'DeclarationKey($moduleUri, $qualifiedName, $kind)';
}

/// Encodes the *call shape* of a parameter list: kinds, positions, optionality,
/// defaults and names. Two declarations with the same shape can share a
/// [FunctionCell] across generations; a different shape must not (callers,
/// native adapters and arity checks baked their view of the signature in).
String parameterShapeKey(SFormalParameterList? parameters) {
  final params = parameters?.parameters;
  if (params == null || params.isEmpty) return '()';
  final buffer = StringBuffer('(');
  for (final param in params) {
    buffer.write(_singleParameterShapeKey(param));
    buffer.write(',');
  }
  buffer.write(')');
  return buffer.toString();
}

String _singleParameterShapeKey(SAstNode param) {
  // The 0.3 AST model has ONE formal-parameter node kind: optionality and
  // defaults are fields (`isNamed`, `isRequired`, `defaultClause`) rather than
  // wrapper nodes, so the shape key is read from the parameter itself.
  if (param is SFormalParameter) {
    final hasDefault = param.defaultClause != null;
    return '${_simpleParameterShapeKey(param)}'
        '${param.isNamed ? 'n' : 'p'}'
        '${param.isRequired ? 'r' : 'o'}'
        '${hasDefault ? 'd' : ''}';
  }
  return 'x';
}

String _simpleParameterShapeKey(SAstNode param) {
  if (param is SRegularFormalParameter) {
    final isFunctionTyped = param.functionTypedSuffix != null;
    return '${isFunctionTyped ? 't' : 's'}'
        '${param.isNamed ? 'n' : 'p'}'
        '${param.isRequired ? 'r' : 'o'}:${param.name?.name ?? ''}';
  }
  if (param is SFieldFormalParameter) {
    return 'f:${param.name?.name ?? ''}';
  }
  if (param is SSuperFormalParameter) {
    return 'u:${param.name?.name ?? ''}';
  }
  return 'x';
}

/// Immutable payload for one generation of a function body.
///
/// Everything an [InterpretedFunction] needs in order to *execute* lives here;
/// the function object itself is a thin, stable shell that reads the current
/// payload from its [FunctionCell] on every access. Publishing a new
/// [FunctionCode] into a cell is therefore a body swap that every existing
/// reference (tear-offs, timers, stream listeners, class member tables) sees
/// immediately.
class FunctionCode {
  final SFormalParameterList? parameters;
  final SAstNode body;
  final String? name;
  final List<SAstNode>? constructorInitializers;
  final bool isInitializer;
  final bool isGetter;
  final bool isSetter;
  final bool isAbstract;
  final bool isAsync;
  final bool isGenerator;
  final bool isAsyncGenerator;
  final bool isFactory;
  final bool isNullable;
  final SConstructorName? redirectedFactoryTarget;
  final RuntimeType? ownerType;
  final RuntimeType? declaredReturnType;
  final AppliedRuntimeType? declaredReturnTypeApplied;
  final STypeAnnotation? returnTypeNode;
  final List<String> typeParameterNames;
  final Map<String, RuntimeType?> typeParameterBounds;

  /// Generation counter of the registry that published this payload. Purely
  /// diagnostic — it lets tests and the profiler tell which reload a body came
  /// from. Stamped by [FunctionCell.publish].
  int generation = 0;

  /// Structural function type cache. Stored per payload (not per shell) so a
  /// body swap can never leave a stale `T Function(...)` type behind.
  FunctionRuntimeType? cachedCallableRuntimeType;

  FunctionCode({
    required this.parameters,
    required this.body,
    required this.name,
    required this.constructorInitializers,
    required this.isInitializer,
    required this.isGetter,
    required this.isSetter,
    required this.isAbstract,
    required this.isAsync,
    required this.isGenerator,
    required this.isAsyncGenerator,
    required this.isFactory,
    required this.isNullable,
    required this.redirectedFactoryTarget,
    required this.ownerType,
    required this.declaredReturnType,
    required this.declaredReturnTypeApplied,
    this.returnTypeNode,
    required this.typeParameterNames,
    required this.typeParameterBounds,
  });

  /// Identity of the *callable shape*. Equal shapes may share a cell across
  /// generations; unequal shapes must get a fresh one.
  String? _cachedSignatureKey;
  String get signatureKey =>
      _cachedSignatureKey ??= parameterShapeKey(parameters);

  /// Whether [next] can safely replace `this` in place on the same
  /// [FunctionCell].
  ///
  /// Parameter shapes must match, and generic type parameter counts must be
  /// compatible: adding type parameters (`0 -> N`) is compatible with existing
  /// unparameterized call sites (Dart defaults omitted type arguments to
  /// `dynamic`), whereas changing or removing existing type parameters
  /// (`N > 0 -> M != N`) breaks existing generic call sites and must retire
  /// (and tombstone) the old cell.
  bool isCompatibleForSwap(
    FunctionCode next, {
    bool checkTypeParameters = true,
  }) {
    if (signatureKey != next.signatureKey) return false;
    if (checkTypeParameters &&
        typeParameterNames.isNotEmpty &&
        typeParameterNames.length != next.typeParameterNames.length) {
      return false;
    }
    return true;
  }
}

/// Synthetic AST expression used as the body of a tombstoned [FunctionCell].
///
/// Only throws when evaluated by [InterpreterVisitor] (after call-site
/// arguments have been evaluated, preserving Dart's argument evaluation order);
/// non-evaluating visitors (fast compiler, parent-map walkers) ignore it.
class _TombstoneExpression extends SExpression {
  final Object Function() buildError;

  _TombstoneExpression(this.buildError);

  @override
  int get offset => 0;

  @override
  int get length => 0;

  @override
  String get nodeType => 'TombstoneExpression';

  @override
  Map<String, dynamic> toJson() => const {'nodeType': 'TombstoneExpression'};

  @override
  R? accept<R>(SAstVisitor<R> visitor) {
    if (visitor is InterpreterVisitor) {
      throw buildError();
    }
    return null;
  }

  @override
  void visitChildren(SAstVisitor visitor) {}
}

String _tombstoneMessage(DeclarationKey key, {required bool isStatic}) {
  final owner = key.ownerClassName;
  if (owner != null) {
    final member = key.qualifiedName.substring(owner.length + 1);
    if (key.kind == 'constructor') {
      final ctorLabel = member.isEmpty ? owner : '$owner.$member';
      return "NoSuchMethodError: Class '$owner' has no constructor '$ctorLabel'.";
    }
    if (isStatic || key.kind == 'static') {
      if (key.kind == 'getter' || key.kind == 'static') {
        return "NoSuchMethodError: No static getter '$member' declared in class '$owner'.";
      }
      if (key.kind == 'setter') {
        return "NoSuchMethodError: No static setter '$member=' declared in class '$owner'.";
      }
      return "NoSuchMethodError: No static method '$member' declared in class '$owner'.";
    }
    if (key.kind == 'setter') {
      return "NoSuchMethodError: Class '$owner' has no instance setter '$member='.";
    }
    return "NoSuchMethodError: Class '$owner' has no instance ${key.kind} '$member'.";
  }
  final name = key.qualifiedName;
  if (key.kind == 'getter' || key.kind == 'variable') {
    return "NoSuchMethodError: No top-level getter '$name' declared.";
  }
  if (key.kind == 'setter') {
    return "NoSuchMethodError: No top-level setter '$name=' declared.";
  }
  return "NoSuchMethodError: No top-level method '$name' declared.";
}

SFormalParameterList? _sanitizeTombstoneParameters(
  SFormalParameterList? parameters,
) {
  if (parameters == null) return null;
  final sanitized = <SFormalParameter>[];
  var index = 0;
  for (final param in parameters.parameters) {
    sanitized.add(
      SRegularFormalParameter(
        offset: 0,
        length: 0,
        name:
            param.name ??
            SSimpleIdentifier(offset: 0, length: 0, name: '_p$index'),
        isNamed: param.isNamed,
        isRequired: param.isRequired,
      ),
    );
    index++;
  }
  return SFormalParameterList(offset: 0, length: 0, parameters: sanitized);
}

FunctionCode _buildTombstoneCode(
  DeclarationKey key,
  FunctionCode previous, {
  required bool isStatic,
}) {
  final message = _tombstoneMessage(key, isStatic: isStatic);
  return FunctionCode(
    parameters: _sanitizeTombstoneParameters(previous.parameters),
    body: SExpressionFunctionBody(
      offset: 0,
      length: 0,
      expression: _TombstoneExpression(() => D4rtNoSuchMethodError(message)),
    ),
    name: previous.name,
    constructorInitializers: null,
    isInitializer: previous.isInitializer,
    isGetter: previous.isGetter,
    isSetter: previous.isSetter,
    isAbstract: false,
    isAsync: false,
    isGenerator: false,
    isAsyncGenerator: false,
    isFactory: previous.isFactory,
    isNullable: previous.isNullable,
    redirectedFactoryTarget: null,
    ownerType: previous.ownerType,
    declaredReturnType: null,
    declaredReturnTypeApplied: null,
    typeParameterNames: previous.typeParameterNames,
    typeParameterBounds: const {},
  );
}

/// Stable, swappable holder for one function declaration.
///
/// The cell owns the current [FunctionCode] and the *current generation's*
/// home [Environment] for the declaration. Shells (the unbound function object
/// installed in class member tables / the module environment, plus every bound
/// copy produced by `bind()`) read both through the cell, so a publish is
/// visible to all of them at once.
class FunctionCell {
  final DeclarationKey key;
  FunctionCode _current;
  Environment? _home;
  bool _tombstoned = false;

  /// The last real payload before this cell was tombstoned.
  ///
  /// A frame that was active (suspended at an `await`) when the reload
  /// retired this cell still calls through it in the VM and executes the
  /// pre-reload code, so the retired payload is retained for that one
  /// dispatch path. Fresh calls observe only the tombstone.
  FunctionCode? _preTombstoneCode;

  FunctionCode? get preTombstoneCode => _preTombstoneCode;

  /// The canonical unbound shell for this cell. Bound copies are transient and
  /// are not registered here.
  late InterpretedFunction shell;

  /// Number of successful publishes (body swaps) on this cell.
  int version = 0;

  FunctionCell(this.key, FunctionCode initial, {Environment? home})
    : _current = initial,
      _home = home;

  void attach(InterpretedFunction function) {
    shell = function;
  }

  FunctionCode get current => _current;

  bool get isTombstoned => _tombstoned;

  /// The environment newly published code must resolve names in.
  ///
  /// Throws only for a cell that was never given a home — the registry always
  /// supplies one, and [homeOrNull] is the defensive accessor used on read
  /// paths.
  Environment get home {
    final env = _home;
    if (env == null) {
      throw StateError('FunctionCell $key has no home environment');
    }
    return env;
  }

  Environment? get homeOrNull => _home;

  String get signatureKey => _current.signatureKey;

  /// Swaps in [next] as the executable payload, re-points the home environment
  /// at the generation that produced it, and stamps the payload with
  /// [generation] for diagnostics.
  /// Restores a previously captured state (rollback of a failed generation).
  void restore(
    FunctionCode code, {
    Environment? home,
    required int version,
    int? generation,
    bool tombstoned = false,
  }) {
    _current = code;
    if (generation != null) code.generation = generation;
    _home = home;
    this.version = version;
    _tombstoned = tombstoned;
    if (!tombstoned) _preTombstoneCode = null;
  }

  /// Replaces the payload with a tombstoned stub that throws
  /// [NoSuchMethodError] when invoked, without bumping [version] (a retired
  /// cell keeps its last published version).
  void tombstone(FunctionCode tombstoneCode) {
    if (!_tombstoned) _preTombstoneCode = _current;
    _current = tombstoneCode;
    _tombstoned = true;
  }

  void publish(FunctionCode next, {Environment? home, int? generation}) {
    _tombstoned = false;
    _preTombstoneCode = null;
    if (generation != null) next.generation = generation;
    if (!identical(next, _current)) {
      _current = next;
      version++;
    }
    if (home != null) _home = home;
  }
}

/// Stable storage slot for one variable declaration (Phase 3).
///
/// A cell replaces the raw map entry a top-level variable, static field or enum
/// constant would otherwise occupy, which buys three things:
///
/// * **Reload keeps the value.** A new generation re-uses the cell and only
///   re-runs the initializer when the initializer expression actually changed —
///   the Dart VM hot-reload rule. Unchanged initializers keep whatever the
///   running program had put there.
/// * **Cross-generation aliasing.** Every environment that imports the
///   declaration (module env, exported env, prefixed import) shares the same
///   cell, so a reload cannot leave one frame looking at a stale copy.
/// * **Declaration flags.** `late` (lazy first read, `LateInitializationError`
///   when read too early), `final` (second write throws) and `const` are
///   enforced for top-levels, which the raw-value path ignored entirely.
class VariableCell {
  final String name;

  /// Storage. For a `late` declaration this holds the value only after the
  /// first read/write; [_initializer] is evaluated on demand.
  Object? _value;

  bool _initialized;

  /// Evaluates the current generation's initializer the first time the cell is
  /// read. Replaced (not re-run) when a reload changes the initializer.
  Object? Function()? _initializer;

  /// Initializer AST of the generation that produced this cell. Compared
  /// structurally across generations to decide keep-vs-reinitialize.
  SAstNode? _initializerNode;

  /// Offset-free canonical form of [_initializerNode], used for the
  /// keep-vs-reinitialize comparison. `SAstNode.equals` includes `offset` /
  /// `length`, so an edit anywhere earlier in the file would make every later
  /// initializer compare unequal and needlessly reset live state.
  String? _initializerKey;

  final bool isFinal;
  final bool isConst;
  final bool isLate;

  bool _tombstoned = false;
  String? _tombstoneMessage;
  bool _initializing = false;

  /// Read-time declared-type check installed when a hot reload adopts a new
  /// declared type over a value stored by an earlier generation
  /// (`existing_static_field_changes_type*`): the stored value is kept (VM
  /// rule), but reading it through the new declaration must throw when it
  /// provably no longer inhabits the type. Null / not enforced in the
  /// generation that created the cell — writes were checked (or not) then,
  /// and a read check would only duplicate that with worse information.
  Object? Function(Object? value)? _readTypeCheck;
  bool _enforceReadTypeCheck = false;

  Object? Function(Object? value)? get readTypeCheck => _readTypeCheck;

  bool get enforceReadTypeCheck => _enforceReadTypeCheck;

  /// Installs [check] as the enforced read-time declared-type check.
  void installReadTypeCheck(Object? Function(Object? value) check) {
    _readTypeCheck = check;
    _enforceReadTypeCheck = true;
  }

  /// Generation that last wrote [_value]. Diagnostics only.
  int generation = 0;

  VariableCell(
    this.name, {
    Object? initialValue,
    bool initialized = true,
    Object? Function()? initializer,
    SAstNode? initializerNode,
    this.isFinal = false,
    this.isConst = false,
    this.isLate = false,
  }) : _value = initialValue,
       _initialized = initialized || initialValue != null,
       _initializer = initializer,
       _initializerNode = initializerNode,
       _initializerKey = canonicalInitializerKey(initializerNode);

  bool get isInitialized => _initialized;

  bool get isTombstoned => _tombstoned;

  String? get tombstoneMessage => _tombstoneMessage;

  Object? get rawValue => _value;

  /// Initializer AST of the generation that produced this cell.
  SAstNode? get initializerNode => _initializerNode;

  /// Offset-free canonical key of the current initializer (null when the
  /// declaration has no initializer). Diagnostics / tests only.
  String? get initializerKey => _initializerKey;

  /// The lazy initializer currently installed (null when the declaration is
  /// eager or has no initializer).
  Object? Function()? get initializer => _initializer;

  /// Marks this cell as tombstoned so subsequent reads/writes throw
  /// [NoSuchMethodError].
  void tombstone(String message) {
    _tombstoned = true;
    _tombstoneMessage = message;
  }

  /// Restores a previously captured state (rollback of a failed generation).
  void restore({
    Object? value,
    required bool initialized,
    Object? Function()? initializer,
    SAstNode? initializerNode,
    String? initializerKey,
    bool tombstoned = false,
    String? tombstoneMessage,
    bool restoreTypeCheck = false,
    Object? Function(Object? value)? readTypeCheck,
    bool enforceReadTypeCheck = false,
  }) {
    _value = value;
    _initialized = initialized;
    if (initializer != null) _initializer = initializer;
    _initializerNode = initializerNode ?? _initializerNode;
    if (initializerKey != null) _initializerKey = initializerKey;
    _tombstoned = tombstoned;
    _tombstoneMessage = tombstoneMessage;
    if (restoreTypeCheck) {
      _readTypeCheck = readTypeCheck;
      _enforceReadTypeCheck = enforceReadTypeCheck;
    }
  }

  Object? _checkedValue(Object? value) {
    final check = _readTypeCheck;
    if (!_enforceReadTypeCheck || check == null) return value;
    return check(value);
  }

  bool get hasInitializer => _initializer != null || _initializerNode != null;

  /// Reads the value, lazily initializing a `late` declaration.
  Object? read() {
    if (_tombstoned) {
      throw D4rtNoSuchMethodError(
        _tombstoneMessage ?? "NoSuchMethodError: No getter '$name' declared.",
      );
    }
    if (!_initialized) {
      final initializer = _initializer;
      if (initializer != null) {
        if (_initializing) {
          if (isLate) {
            throw LateInitializationError(
              "LateInitializationError: Field '$name' has already been initialized.",
            );
          }
          throw StackOverflowError();
        }
        _initializing = true;
        try {
          _value = initializer();
          _initialized = true;
        } finally {
          _initializing = false;
        }
        return _checkedValue(_value);
      }
      if (isLate) {
        throw LateInitializationError(
          "LateInitializationError: Late variable '$name' without initializer "
          "is accessed before being assigned.",
        );
      }
    }
    return _checkedValue(_value);
  }

  /// Writes [next]. Throws on a second write to a `final` cell, matching Dart.
  void write(Object? next) {
    if (_tombstoned) {
      throw D4rtNoSuchMethodError(
        _tombstoneMessage ?? "NoSuchMethodError: No setter '$name=' declared.",
      );
    }
    if (isFinal && _initialized) {
      throw RuntimeD4rtException(
        "The final variable '$name' has already been assigned.",
      );
    }
    _value = next;
    _initialized = true;
  }

  /// Unconditional write used by the declaration pass (initializer evaluation
  /// and the keep-or-reinitialize decision) — bypasses the `final` guard,
  /// because running the declaration's own initializer is not an assignment.
  void setFromInitializer(Object? next) {
    _value = next;
    _initialized = true;
  }

  /// Adopts the initializer of a new generation without running it.
  ///
  /// Returns true when the stored value was kept — i.e. the declaration is an
  /// already-initialized non-`const` variable (Dart VM hot-reload semantics:
  /// existing static/top-level state is preserved even when the initializer
  /// expression changes), or its canonical (offset-free) initializer form is
  /// unchanged. Returns false when the cell was reset, in which case the caller
  /// must evaluate the new initializer.
  bool adoptInitializer(
    Object? Function() initializer,
    SAstNode? initializerNode,
  ) {
    final previousKey = _initializerKey;
    final nextKey = canonicalInitializerKey(initializerNode);
    final same = previousKey != null && nextKey != null
        ? previousKey == nextKey
        : previousKey == null && nextKey == null;
    _initializer = initializerNode == null ? null : initializer;
    _initializerNode = initializerNode;
    _initializerKey = nextKey;
    if (!isConst && _initialized) return true;
    if (same) return true;
    _initialized = false;
    _value = null;
    return false;
  }

  /// Evaluates the adopted initializer now and stores the result.
  void runInitializer() {
    final initializer = _initializer;
    if (initializer == null) {
      _initialized = true;
      return;
    }
    _value = initializer();
    _initialized = true;
  }

  /// Drops the stored value so the next read re-runs the initializer.
  void invalidate() {
    _initialized = false;
    _value = null;
  }

  @override
  String toString() =>
      'VariableCell($name, initialized: $_initialized, value: $_value)';
}

/// Offset-free canonical form of an initializer expression, used to decide
/// whether a reload changed it.
///
/// Fast structural hasher: walks the node's JSON map directly without allocating
/// intermediate stripped Maps/Lists or running `jsonEncode`. Returns an FNV-1a
/// 64-bit hex string.
String? canonicalInitializerKey(SAstNode? node) {
  if (node == null) return null;
  try {
    return _computeNodeStructuralHash(node.toJson()).toRadixString(16);
  } catch (_) {
    return null;
  }
}

int _computeNodeStructuralHash(Object? value) {
  var hash = 0xcbf29ce484222325;
  const prime = 0x100000001b3;

  void addByte(int b) {
    hash ^= b;
    hash = (hash * prime) & 0xFFFFFFFFFFFFFFFF;
  }

  void addString(String s) {
    for (final c in s.codeUnits) {
      addByte(c & 0xFF);
      addByte((c >> 8) & 0xFF);
    }
  }

  void walk(Object? v) {
    if (v == null) {
      addByte(0);
      return;
    }
    if (v is Map) {
      addByte(1);
      final keys = v.keys.map((k) => k.toString()).toList()..sort();
      for (final key in keys) {
        if (key == 'offset' || key == 'length') continue;
        addString(key);
        walk(v[key]);
      }
    } else if (v is List) {
      addByte(2);
      addByte(v.length & 0xFF);
      for (final item in v) {
        walk(item);
      }
    } else if (v is String) {
      addByte(3);
      addString(v);
    } else if (v is int) {
      addByte(4);
      addByte(v & 0xFF);
      addByte((v >> 8) & 0xFF);
      addByte((v >> 16) & 0xFF);
      addByte((v >> 24) & 0xFF);
    } else if (v is double) {
      addByte(5);
      addString(v.toString());
    } else if (v is bool) {
      addByte(6);
      addByte(v ? 1 : 0);
    } else {
      addByte(7);
      addString(v.toString());
    }
  }

  walk(value);
  return hash;
}

/// Stable holder for one class declaration across hot-reload generations
/// (Phase 4).
///
/// Every generation builds a fresh [InterpretedClass] (member tables are frozen
/// after wiring, so a class object cannot be re-wired in place) and publishes it
/// here once it is fully wired. Instances created in ANY generation read their
/// class through this cell, so an object built before a reload dispatches to
/// the reloaded class: new methods appear, edited bodies run, and `is` / `as`
/// against the reloaded type succeed.
class ClassCell {
  final DeclarationKey key;

  InterpretedClass? _current;

  /// Incremented on every publish. Diagnostics only.
  int version = 0;

  /// Records the VM lookup bucket (`@methods`, `@getters`, `@setters`) of
  /// instance members removed on hot reload, so lookup errors on pre-reload
  /// instances report the deleted member's original kind.
  final Map<String, String> deletedMemberBuckets = {};

  ClassCell(this.key, InterpretedClass initial) : _current = initial;

  InterpretedClass get current {
    final klass = _current;
    if (klass == null) {
      throw StateError('ClassCell $key has no published class');
    }
    return klass;
  }

  bool get hasCurrent => _current != null;

  /// Restores a previously captured state (rollback of a failed generation).
  void restore(InterpretedClass previous, int previousVersion) {
    _current = previous;
    version = previousVersion;
  }

  /// Drops the published class (rollback of a registration).
  void clear() {
    _current = null;
  }

  /// Publishes [next] as the current version of the declaration.
  void publish(InterpretedClass next) {
    if (identical(next, _current)) return;
    _current = next;
    version++;
  }

  @override
  String toString() =>
      'ClassCell($key, version: $version, current: ${_current?.name})';
}

/// Stable holder for one enum declaration across hot-reload generations.
///
/// Tracks all [InterpretedEnum] shells created across generations so that when
/// a new generation finishes instantiating an enum, every earlier generation's
/// reference (e.g. a suspended gen-0 `main()` reading `Fruit.Banana.index`)
/// observes the updated values, indices, and members.
class EnumCell {
  final DeclarationKey key;
  InterpretedEnum _current;
  final List<InterpretedEnum> _shells = [];
  int version = 0;

  EnumCell(this.key, InterpretedEnum initial) : _current = initial {
    _shells.add(initial);
  }

  InterpretedEnum get current => _current;

  List<InterpretedEnum> get shells => _shells;

  void registerShell(InterpretedEnum shell) {
    if (!_shells.any((s) => identical(s, shell))) {
      _shells.add(shell);
    }
  }

  void unregisterShell(InterpretedEnum shell) {
    _shells.removeWhere((s) => identical(s, shell));
  }

  void publish(InterpretedEnum next) {
    registerShell(next);
    if (!identical(next, _current)) {
      _current = next;
      version++;
    }
    for (final shell in _shells) {
      if (!identical(shell, next)) {
        shell.syncFromReload(next);
      }
    }
  }

  void restore(InterpretedEnum previous, int previousVersion) {
    _current = previous;
    version = previousVersion;
    for (final shell in _shells) {
      if (!identical(shell, previous)) {
        shell.syncFromReload(previous);
      }
    }
  }
}

/// One cached module plus the content fingerprint it was built from.
class _CachedModule {
  final String fingerprint;
  final Object module;

  _CachedModule(this.fingerprint, this.module);
}

/// Structural summary of a declared class, mixin, or enum used to reject
/// incompatible hot-reload transitions (P2.3).
class _TypeStructuralDescriptor {
  final String moduleUri;
  final String name;
  final String kind; // 'class' | 'mixin' | 'enum'
  final int typeParameterCount;
  final int superTypeArgCount;
  final bool hasConstConstructor;
  final bool hasConstInstances;
  final Set<String> instanceFieldNames;

  const _TypeStructuralDescriptor({
    required this.moduleUri,
    required this.name,
    required this.kind,
    required this.typeParameterCount,
    required this.superTypeArgCount,
    required this.hasConstConstructor,
    required this.hasConstInstances,
    required this.instanceFieldNames,
  });

  _TypeStructuralDescriptor withConstInstances(bool value) =>
      _TypeStructuralDescriptor(
        moduleUri: moduleUri,
        name: name,
        kind: kind,
        typeParameterCount: typeParameterCount,
        superTypeArgCount: superTypeArgCount,
        hasConstConstructor: hasConstConstructor,
        hasConstInstances: value,
        instanceFieldNames: instanceFieldNames,
      );
}

/// AST walker collecting class names instantiated via `const` expressions in a
/// compilation unit (so const-class field-removal checks apply only to classes
/// that actually have canonical const instances, matching the Dart VM).
class _ConstInstanceCollector extends GeneralizingSAstVisitor<void> {
  final Set<String> constClassNames = {};
  int _constDepth = 0;

  @override
  void visitNode(SAstNode node) {
    node.visitChildren(this);
  }

  @override
  void visitVariableDeclarationList(SVariableDeclarationList node) {
    if (node.isConst) {
      _constDepth++;
      try {
        node.visitChildren(this);
      } finally {
        _constDepth--;
      }
      return;
    }
    node.visitChildren(this);
  }

  @override
  void visitListLiteral(SListLiteral node) {
    if (node.isConst) {
      _constDepth++;
      try {
        node.visitChildren(this);
      } finally {
        _constDepth--;
      }
      return;
    }
    node.visitChildren(this);
  }

  @override
  void visitSetOrMapLiteral(SSetOrMapLiteral node) {
    if (node.isConst) {
      _constDepth++;
      try {
        node.visitChildren(this);
      } finally {
        _constDepth--;
      }
      return;
    }
    node.visitChildren(this);
  }

  @override
  void visitInstanceCreationExpression(SInstanceCreationExpression node) {
    final isConst = node.isConst || _constDepth > 0;
    if (isConst) {
      final typeName = node.constructorName?.type?.name?.name;
      if (typeName != null && typeName.isNotEmpty) {
        constClassNames.add(typeName);
      }
      _constDepth++;
      try {
        node.visitChildren(this);
      } finally {
        _constDepth--;
      }
      return;
    }
    node.visitChildren(this);
  }

  @override
  void visitMethodInvocation(SMethodInvocation node) {
    if (_constDepth > 0 && node.operator == null) {
      if (node.target == null) {
        final name = node.methodName?.name;
        if (name != null && name.isNotEmpty) constClassNames.add(name);
      } else if (node.target is SSimpleIdentifier) {
        final targetName = (node.target as SSimpleIdentifier).name;
        if (targetName.isNotEmpty) constClassNames.add(targetName);
      }
    }
    node.visitChildren(this);
  }
}

/// Declaration registry for state-preserving hot reload.
///
/// Owned by the embedder (one per app session, cleared on restart / unmount)
/// and handed to the runtime so both declaration passes can resolve a
/// declaration to the *same* function object across bundle generations:
///
/// * **cell hit, same signature** → publish the new body into the existing
///   cell and reuse the existing shell. Every live reference (instances,
///   tear-offs, native callbacks) now executes the new code.
/// * **cell miss** → register the fresh function as the canonical shell.
/// * **cell hit, different signature** → retire and tombstone the old cell so
///   in-flight callers of the old shape throw [NoSuchMethodError], while the
///   new declaration gets a fresh shell.
/// * **deleted declarations** → on [commitGeneration], any declaration in a
///   re-declared module that was not re-published is tombstoned (preserving
///   instance methods of deleted classes so existing instances stay alive).
class DeclarationRegistry {
  final Map<DeclarationKey, FunctionCell> _cells = {};
  final Map<String, Set<String>> _classMemberShapes = {};
  final Map<String, Set<DeclarationKey>> _classFunctionKeys = {};
  final Map<String, Set<DeclarationKey>> _classVariableKeys = {};

  /// Function keys known to be static class/enum members (as opposed to
  /// instance members). Used when formatting [NoSuchMethodError] messages and
  /// when deciding which members of a deleted class to tombstone.
  final Set<DeclarationKey> _staticFunctionKeys = {};

  /// Structural metadata of classes/mixins/enums from the last committed
  /// generation, keyed by `'$moduleUri#$typeName'`.
  final Map<String, _TypeStructuralDescriptor> _typeDescriptors = {};

  /// Per-generation tracking (populated between [beginGeneration] and
  /// [commitGeneration] / [rollbackGeneration]).
  final Set<String> _redeclaredModules = {};
  final Set<String> _cacheHitModulesInGen = {};
  final Set<DeclarationKey> _publishedFunctionsInGen = {};
  final Set<DeclarationKey> _publishedVariablesInGen = {};
  final Set<String> _publishedClassesInGen = {};

  /// Incremented once per evaluated generation; stamped onto published code.
  int generation = 0;

  /// Undo actions for the in-flight generation, in application order.
  ///
  /// A generation publishes function bodies, variable storage and class
  /// versions while it wires declarations. If evaluation then throws, the
  /// runner replays this journal in reverse so the previous generation's
  /// semantics are restored exactly — a half-applied reload would otherwise
  /// leave live objects (the still-mounted previous widget tree) calling into
  /// a mixture of old and new code.
  final List<void Function()> _journal = [];

  /// True while a generation is in flight (between [beginGeneration] and
  /// [commitGeneration] / [rollbackGeneration]).
  bool get hasOpenGeneration => _journalOpen;
  bool _journalOpen = false;

  /// Records [undo] to run if the in-flight generation is rolled back.
  void journalUndo(void Function() undo) {
    if (_journalOpen) _journal.add(undo);
  }

  /// Marks [moduleUri] as having been re-declared in the current generation.
  void markModuleRedeclared(String moduleUri) {
    if (_journalOpen && moduleUri.isNotEmpty) {
      _redeclaredModules.add(moduleUri);
    }
  }

  /// Whether [moduleUri] was reused from the module cache during the current
  /// generation (as opposed to being re-declared).
  bool wasCacheHitInGeneration(String moduleUri) =>
      _cacheHitModulesInGen.contains(moduleUri);

  /// Starts a new generation and opens the rollback journal.
  void beginGeneration() {
    generation++;
    _journal.clear();
    _redeclaredModules.clear();
    _cacheHitModulesInGen.clear();
    _publishedFunctionsInGen.clear();
    _publishedVariablesInGen.clear();
    _publishedClassesInGen.clear();
    _journalOpen = true;
  }

  /// Validates structural hot-reload compatibility for every non-cached module
  /// in [modules] and records the new type descriptors (journalled for
  /// rollback).
  ///
  /// Rejects incompatible transitions (throwing [RuntimeD4rtException], which
  /// triggers [rollbackGeneration] in the caller):
  /// * `enum` redefined as a non-`enum` class, or vice-versa
  /// * class/mixin/enum changing its type parameter count or superclass type
  ///   argument vector length
  /// * `const`-constructible class becoming non-`const`
  /// * `const` class with canonical `const` instances removing an instance field
  void validateAndRecordBundleTypes(
    Map<String, SCompilationUnit> modules, {
    Map<String, String>? moduleFingerprints,
  }) {
    // Collect all class declarations across the bundle so superclass type
    // argument chains resolve cleanly even across module boundaries.
    final allClassesByName = <String, SClassDeclaration>{};
    for (final unit in modules.values) {
      for (final decl in unit.declarations) {
        if (decl is SClassDeclaration) {
          allClassesByName[decl.namePart.typeName.name] = decl;
        }
      }
    }

    int effectiveSuperTypeArgs(SClassDeclaration decl) {
      var maxArgs = 0;
      final visited = <String>{};
      SClassDeclaration? current = decl;
      while (current != null) {
        final name = current.namePart.typeName.name;
        if (!visited.add(name)) break;
        final superNode = current.extendsClause?.superclass;
        if (superNode == null) break;
        final superArgs = superNode.typeArguments?.arguments.length ?? 0;
        if (superArgs > maxArgs) maxArgs = superArgs;
        final superName = superNode.name?.name;
        if (superName == null) break;
        final superDecl = allClassesByName[superName];
        if (superDecl != null) {
          final superParams =
              superDecl.namePart.typeParameters?.typeParameters.length ?? 0;
          if (superParams > maxArgs) maxArgs = superParams;
        }
        current = superDecl;
      }
      return maxArgs;
    }

    for (final entry in modules.entries) {
      final moduleUri = entry.key;
      final unit = entry.value;
      final fingerprint = moduleFingerprints?[moduleUri];
      if (fingerprint != null && cachedModule(moduleUri, fingerprint) != null) {
        // Unchanged module reused from cache — skip validation.
        continue;
      }

      // Collect class names that are instantiated via `const` in this module.
      final constCollector = _ConstInstanceCollector();
      unit.accept<void>(constCollector);

      for (final decl in unit.declarations) {
        if (decl is SClassDeclaration) {
          final name = decl.namePart.typeName.name;
          final typeParamCount =
              decl.namePart.typeParameters?.typeParameters.length ?? 0;
          final superTypeArgCount = effectiveSuperTypeArgs(decl);
          var hasConstCtor = false;
          final instanceFields = <String>{};
          for (final member in decl.body.members) {
            if (member is SConstructorDeclaration && member.isConst) {
              hasConstCtor = true;
            } else if (member is SFieldDeclaration && !member.isStatic) {
              for (final variable
                  in member.fields?.variables ??
                      const <SVariableDeclaration>[]) {
                final fieldName = variable.name?.name;
                if (fieldName != null && fieldName.isNotEmpty) {
                  instanceFields.add(fieldName);
                }
              }
            } else if (member is SMethodDeclaration && member.isStatic) {
              final memberName = member.name?.name;
              if (memberName != null && memberName.isNotEmpty) {
                final kind = member.isGetter
                    ? 'getter'
                    : member.isSetter
                    ? 'setter'
                    : member.isOperator
                    ? 'operator'
                    : 'method';
                _recordStaticFunctionKey(
                  DeclarationKey(moduleUri, '$name#$memberName', kind),
                );
              }
            }
          }
          final descriptor = _TypeStructuralDescriptor(
            moduleUri: moduleUri,
            name: name,
            kind: 'class',
            typeParameterCount: typeParamCount,
            superTypeArgCount: superTypeArgCount,
            hasConstConstructor: hasConstCtor,
            hasConstInstances: constCollector.constClassNames.contains(name),
            instanceFieldNames: instanceFields,
          );
          _validateAndRecordTypeDescriptor(descriptor);
        } else if (decl is SMixinDeclaration) {
          final name = decl.name?.name ?? '';
          if (name.isEmpty) continue;
          final typeParamCount =
              decl.typeParameters?.typeParameters.length ?? 0;
          final instanceFields = <String>{};
          for (final member in decl.body.members) {
            if (member is SFieldDeclaration && !member.isStatic) {
              for (final variable
                  in member.fields?.variables ??
                      const <SVariableDeclaration>[]) {
                final fieldName = variable.name?.name;
                if (fieldName != null && fieldName.isNotEmpty) {
                  instanceFields.add(fieldName);
                }
              }
            } else if (member is SMethodDeclaration && member.isStatic) {
              final memberName = member.name?.name;
              if (memberName != null && memberName.isNotEmpty) {
                final kind = member.isGetter
                    ? 'getter'
                    : member.isSetter
                    ? 'setter'
                    : member.isOperator
                    ? 'operator'
                    : 'method';
                _recordStaticFunctionKey(
                  DeclarationKey(moduleUri, '$name#$memberName', kind),
                );
              }
            }
          }
          final descriptor = _TypeStructuralDescriptor(
            moduleUri: moduleUri,
            name: name,
            kind: 'mixin',
            typeParameterCount: typeParamCount,
            superTypeArgCount: 0,
            hasConstConstructor: false,
            hasConstInstances: false,
            instanceFieldNames: instanceFields,
          );
          _validateAndRecordTypeDescriptor(descriptor);
        } else if (decl is SEnumDeclaration) {
          final name = decl.namePart.typeName.name;
          final typeParamCount =
              decl.namePart.typeParameters?.typeParameters.length ?? 0;
          for (final member in decl.body.members) {
            if (member is SMethodDeclaration && member.isStatic) {
              final memberName = member.name?.name;
              if (memberName != null && memberName.isNotEmpty) {
                final kind = member.isGetter
                    ? 'getter'
                    : member.isSetter
                    ? 'setter'
                    : 'method';
                _recordStaticFunctionKey(
                  DeclarationKey(moduleUri, '$name#$memberName', kind),
                );
              }
            }
          }
          final descriptor = _TypeStructuralDescriptor(
            moduleUri: moduleUri,
            name: name,
            kind: 'enum',
            typeParameterCount: typeParamCount,
            superTypeArgCount: 0,
            hasConstConstructor: false,
            hasConstInstances: false,
            instanceFieldNames: const {},
          );
          _validateAndRecordTypeDescriptor(descriptor);
        }
      }
    }
  }

  void _recordStaticFunctionKey(DeclarationKey key) {
    if (_staticFunctionKeys.add(key)) {
      journalUndo(() => _staticFunctionKeys.remove(key));
    }
  }

  void _validateAndRecordTypeDescriptor(_TypeStructuralDescriptor next) {
    final key = '${next.moduleUri}#${next.name}';
    final previous = _typeDescriptors[key];
    if (previous != null) {
      if (previous.kind == 'enum' && next.kind != 'enum') {
        throw RuntimeD4rtException(
          'Enum class cannot be redefined to be a non-enum class: ${next.name}',
        );
      }
      if (previous.kind != 'enum' && next.kind == 'enum') {
        throw RuntimeD4rtException(
          'Class cannot be redefined to be a enum class: ${next.name}',
        );
      }
      if (previous.typeParameterCount != next.typeParameterCount ||
          previous.superTypeArgCount != next.superTypeArgCount) {
        throw RuntimeD4rtException(
          'Limitation: changing type parameters does not work with hot reload: '
          '${next.name}',
        );
      }
      if (previous.hasConstConstructor && !next.hasConstConstructor) {
        throw RuntimeD4rtException(
          "Const class cannot become non-const: "
          "Library:'${next.moduleUri}' Class: ${next.name}",
        );
      }
      if (previous.hasConstConstructor &&
          previous.hasConstInstances &&
          !previous.instanceFieldNames.every(
            next.instanceFieldNames.contains,
          )) {
        throw RuntimeD4rtException(
          "Const class cannot remove fields: "
          "Library:'${next.moduleUri}' Class: ${next.name}",
        );
      }
    }

    final merged = previous != null && previous.hasConstInstances
        ? next.withConstInstances(true)
        : next;
    journalUndo(() {
      if (previous == null) {
        _typeDescriptors.remove(key);
      } else {
        _typeDescriptors[key] = previous;
      }
    });
    _typeDescriptors[key] = merged;
  }

  /// Accepts the in-flight generation: its publications become the new
  /// baseline, any declarations in re-declared modules that were not
  /// re-published are tombstoned, and the journal is dropped.
  void commitGeneration() {
    if (_redeclaredModules.isNotEmpty) {
      // 1. Tombstone function cells in re-declared modules that were not
      //    re-published in this generation.
      final orphanFunctions = <DeclarationKey>[];
      for (final key in _cells.keys) {
        if (!_redeclaredModules.contains(key.moduleUri)) continue;
        if (_publishedFunctionsInGen.contains(key)) continue;
        final owner = key.ownerClassName;
        final classDeleted =
            owner != null &&
            !_publishedClassesInGen.contains('${key.moduleUri}#$owner');
        if (classDeleted) {
          // Dart VM semantics: when an entire class is deleted, existing
          // instances keep their instance methods alive (e.g. `class_removed`),
          // while constructors and static members become inaccessible and must
          // throw NoSuchMethodError.
          final isStaticOrCtor =
              key.kind == 'constructor' || _staticFunctionKeys.contains(key);
          if (!isStaticOrCtor) continue;
        }
        orphanFunctions.add(key);
      }
      for (final key in orphanFunctions) {
        final cell = _cells.remove(key);
        if (cell != null) {
          final owner = key.ownerClassName;
          if (owner != null) {
            _classFunctionKeys['${key.moduleUri}#$owner']?.remove(key);
          }
          cell.tombstone(
            _buildTombstoneCode(
              key,
              cell.current,
              isStatic: _staticFunctionKeys.contains(key),
            ),
          );
          retirements++;
        }
      }

      // 2. Tombstone variable/static-field cells in re-declared modules that
      //    were not re-published in this generation. (`enum-value` cells are
      //    managed directly by enum declaration logic and are excluded.)
      final orphanVars = <DeclarationKey>[];
      for (final key in _variableCells.keys) {
        if (!_redeclaredModules.contains(key.moduleUri)) continue;
        if (_publishedVariablesInGen.contains(key)) continue;
        if (key.kind != 'variable' && key.kind != 'static') continue;
        orphanVars.add(key);
      }
      for (final key in orphanVars) {
        final cell = _variableCells.remove(key);
        if (cell != null) {
          final owner = key.ownerClassName;
          if (owner != null) {
            _classVariableKeys['${key.moduleUri}#$owner']?.remove(key);
          }
          cell.tombstone(
            _tombstoneMessage(key, isStatic: key.kind == 'static'),
          );
          retirements++;
        }
      }

      // 3. Drop structural descriptors and member shapes for classes/enums
      //    deleted from re-declared modules so a later re-addition starts fresh.
      final deletedTypeKeys = _typeDescriptors.keys.where((k) {
        final hash = k.indexOf('#');
        if (hash <= 0) return false;
        final uri = k.substring(0, hash);
        return _redeclaredModules.contains(uri) &&
            !_publishedClassesInGen.contains(k);
      }).toList();
      for (final typeKey in deletedTypeKeys) {
        _typeDescriptors.remove(typeKey);
        _classMemberShapes.remove(typeKey);
      }
    }

    _redeclaredModules.clear();
    _cacheHitModulesInGen.clear();
    _publishedFunctionsInGen.clear();
    _publishedVariablesInGen.clear();
    _publishedClassesInGen.clear();
    _journal.clear();
    _journalOpen = false;
  }

  /// Restores the previous generation by replaying the journal in reverse.
  ///
  /// Undo actions are isolated: one failing action must not prevent the rest of
  /// the rollback, or the runtime would be left in a mixed state.
  void rollbackGeneration() {
    for (final undo in _journal.reversed) {
      try {
        undo();
      } catch (e) {
        Logger.warn('[DeclarationRegistry] rollback action failed: $e');
      }
    }
    _redeclaredModules.clear();
    _cacheHitModulesInGen.clear();
    _publishedFunctionsInGen.clear();
    _publishedVariablesInGen.clear();
    _publishedClassesInGen.clear();
    _journal.clear();
    _journalOpen = false;
  }

  int hits = 0;
  int misses = 0;
  int swaps = 0;
  int retirements = 0;

  /// Records the declared member shape of a class and retires (and tombstones)
  /// only the member function cells whose signature disappeared or changed
  /// since the previous generation.
  ///
  /// The class's [ClassCell] is deliberately preserved so live instances from
  /// earlier generations observe the reloaded class version (deleted members
  /// disappear, updated methods run new code). Unchanged members keep their
  /// [FunctionCell]s so live tear-offs continue working across edits to sibling
  /// members.
  void reconcileClassShape(
    String moduleUri,
    String className,
    Set<String> memberKeys,
  ) {
    final classKey = '$moduleUri#$className';
    if (_journalOpen) {
      if (moduleUri.isNotEmpty) _redeclaredModules.add(moduleUri);
      _publishedClassesInGen.add(classKey);
    }
    final previous = _classMemberShapes[classKey];
    journalUndo(() {
      if (previous == null) {
        _classMemberShapes.remove(classKey);
      } else {
        _classMemberShapes[classKey] = previous;
      }
    });
    if (previous != null && !previous.every(memberKeys.contains)) {
      final removedOrChanged = previous.difference(memberKeys);
      final classCell =
          _classCells[DeclarationKey(moduleUri, className, 'class')];
      for (final entry in removedOrChanged) {
        final parsed = _parseShapeEntry(moduleUri, className, entry);
        if (parsed == null) continue;
        _retireAndTombstoneFunctionCell(parsed.key, isStatic: parsed.isStatic);
        if (classCell != null && !parsed.isStatic) {
          final bucket = switch (parsed.key.kind) {
            'method' => '@methods',
            'getter' => '@getters',
            'setter' => '@setters',
            _ => null,
          };
          if (bucket != null) {
            final hash = parsed.key.qualifiedName.indexOf('#');
            if (hash > 0) {
              final memberName = parsed.key.qualifiedName.substring(hash + 1);
              final prevBucket = classCell.deletedMemberBuckets[memberName];
              classCell.deletedMemberBuckets[memberName] = bucket;
              journalUndo(() {
                if (prevBucket == null) {
                  classCell.deletedMemberBuckets.remove(memberName);
                } else {
                  classCell.deletedMemberBuckets[memberName] = prevBucket;
                }
              });
            }
          }
        }
      }
    }
    _classMemberShapes[classKey] = memberKeys;
  }

  static ({DeclarationKey key, bool isStatic})? _parseShapeEntry(
    String moduleUri,
    String className,
    String entry,
  ) {
    final first = entry.indexOf(':');
    if (first <= 0) return null;
    final second = entry.indexOf(':', first + 1);
    if (second <= first) return null;
    final tag = entry.substring(0, first);
    final memberName = entry.substring(first + 1, second);
    final flags = entry.substring(second + 1);
    switch (tag) {
      case 'method':
        return (
          key: DeclarationKey(moduleUri, '$className#$memberName', 'method'),
          isStatic: flags.startsWith('s'),
        );
      case 'get':
        return (
          key: DeclarationKey(moduleUri, '$className#$memberName', 'getter'),
          isStatic: flags.startsWith('s'),
        );
      case 'set':
        return (
          key: DeclarationKey(moduleUri, '$className#$memberName', 'setter'),
          isStatic: flags.startsWith('s'),
        );
      case 'op':
        return (
          key: DeclarationKey(moduleUri, '$className#$memberName', 'operator'),
          isStatic: flags.startsWith('s'),
        );
      case 'ctor':
        return (
          key: DeclarationKey(
            moduleUri,
            '$className#$memberName',
            'constructor',
          ),
          isStatic: false,
        );
      default:
        return null;
    }
  }

  void _retireAndTombstoneFunctionCell(
    DeclarationKey key, {
    required bool isStatic,
  }) {
    final existing = _cells.remove(key);
    if (existing == null) return;
    final owner = key.ownerClassName;
    final ownerKey = owner != null ? '${key.moduleUri}#$owner' : null;
    if (ownerKey != null) {
      _classFunctionKeys[ownerKey]?.remove(key);
    }
    final previousCode = existing.current;
    final previousHome = existing.homeOrNull;
    final previousVersion = existing.version;
    final previousGeneration = previousCode.generation;
    final previousTombstoned = existing.isTombstoned;
    journalUndo(() {
      existing.restore(
        previousCode,
        home: previousHome,
        version: previousVersion,
        generation: previousGeneration,
        tombstoned: previousTombstoned,
      );
      _cells[key] = existing;
      if (ownerKey != null) {
        _classFunctionKeys.putIfAbsent(ownerKey, () => {}).add(key);
      }
    });
    existing.tombstone(
      _buildTombstoneCode(
        key,
        previousCode,
        isStatic: isStatic || _staticFunctionKeys.contains(key),
      ),
    );
    retirements++;
  }

  /// Drops every function cell owned by [className] in [moduleUri].
  ///
  /// Only function cells: variable storage is retired per declaration (see
  /// [retireMissingVariables]) because adding a static field must NOT reset the
  /// state of the statics that survived the edit.
  void retireClass(String moduleUri, String className) {
    final classCellKey = DeclarationKey(moduleUri, className, 'class');
    final previousClassCell = _classCells.remove(classCellKey);
    if (previousClassCell != null) {
      journalUndo(() => _classCells[classCellKey] = previousClassCell);
    }
    final classKey = '$moduleUri#$className';
    final memberKeys = _classFunctionKeys.remove(classKey);
    if (memberKeys != null && memberKeys.isNotEmpty) {
      for (final key in List<DeclarationKey>.of(memberKeys)) {
        _retireAndTombstoneFunctionCell(
          key,
          isStatic: _staticFunctionKeys.contains(key),
        );
      }
    } else {
      final prefix = '$className#';
      final stale = _cells.keys
          .where(
            (k) =>
                k.moduleUri == moduleUri && k.qualifiedName.startsWith(prefix),
          )
          .toList();
      for (final key in stale) {
        _retireAndTombstoneFunctionCell(
          key,
          isStatic: _staticFunctionKeys.contains(key),
        );
      }
    }
  }

  /// Drops the variable cells of [className] in [moduleUri] whose member name
  /// is no longer declared, or whose declaration flags changed.
  ///
  /// [declaredNames] maps member name → `isFinal|isConst|isLate` fingerprint.
  void retireMissingVariables(
    String moduleUri,
    String className,
    String kind,
    Map<String, String> declaredNames,
  ) {
    final classKey = '$moduleUri#$className';
    final memberKeys = _classVariableKeys[classKey];
    final prefix = '$className#';
    final stale = <DeclarationKey>[];
    final candidates = memberKeys != null
        ? List<DeclarationKey>.of(memberKeys)
        : _variableCells.keys.toList();
    for (final key in candidates) {
      if (key.moduleUri != moduleUri ||
          key.kind != kind ||
          !key.qualifiedName.startsWith(prefix)) {
        continue;
      }
      final cell = _variableCells[key];
      if (cell == null) continue;
      final member = key.qualifiedName.substring(prefix.length);
      final fingerprint = declaredNames[member];
      final current = '${cell.isFinal}|${cell.isConst}|${cell.isLate}';
      if (fingerprint == null || fingerprint != current) {
        stale.add(key);
      }
    }
    for (final key in stale) {
      final cell = _variableCells.remove(key);
      memberKeys?.remove(key);
      if (cell != null) {
        final prevValue = cell.rawValue;
        final prevInitialized = cell.isInitialized;
        final prevInitializer = cell.initializer;
        final prevInitializerNode = cell.initializerNode;
        final prevInitializerKey = cell.initializerKey;
        final prevTombstoned = cell.isTombstoned;
        final prevTombstoneMsg = cell.tombstoneMessage;
        journalUndo(() {
          cell.restore(
            value: prevValue,
            initialized: prevInitialized,
            initializer: prevInitializer,
            initializerNode: prevInitializerNode,
            initializerKey: prevInitializerKey,
            tombstoned: prevTombstoned,
            tombstoneMessage: prevTombstoneMsg,
          );
          _variableCells[key] = cell;
          _classVariableKeys.putIfAbsent(classKey, () => {}).add(key);
        });
        if (kind == 'variable' || kind == 'static') {
          cell.tombstone(_tombstoneMessage(key, isStatic: kind == 'static'));
        }
      }
    }
    if (stale.isNotEmpty) retirements += stale.length;
  }

  /// Resolves [fresh] to the shell that should be installed for [key].
  ///
  /// [fresh] is the function object the current generation just built; [home]
  /// is the environment its code must resolve names in (the current module or
  /// class-definition environment).
  InterpretedFunction stabilizeFunction(
    DeclarationKey key,
    InterpretedFunction fresh, {
    Environment? home,
  }) {
    if (_journalOpen) {
      // Stamp every node of the freshly published body with the current
      // generation so const canonicalization can later tell which bundle
      // generation an executing `const` literal belongs to.
      fresh.body.accept<void>(_AstGenerationTagger(generation));
    }
    if (_journalOpen) {
      if (key.moduleUri.isNotEmpty) _redeclaredModules.add(key.moduleUri);
      _publishedFunctionsInGen.add(key);
    }
    final existing = _cells[key];
    final owner = key.ownerClassName;
    if (existing == null) {
      final cell = FunctionCell(key, fresh.currentCode);
      fresh.adoptCell(cell);
      cell.publish(fresh.currentCode, home: home, generation: generation);
      _cells[key] = cell;
      if (owner != null) {
        _classFunctionKeys
            .putIfAbsent('${key.moduleUri}#$owner', () => {})
            .add(key);
      }
      journalUndo(() {
        if (identical(_cells[key], cell)) {
          _cells.remove(key);
        }
        if (owner != null) {
          _classFunctionKeys['${key.moduleUri}#$owner']?.remove(key);
        }
      });
      misses++;
      return fresh;
    }
    if (!existing.current.isCompatibleForSwap(
      fresh.currentCode,
      checkTypeParameters: owner == null,
    )) {
      // Incompatible call shape (arity/named params/removed type params):
      // the new declaration gets its own shell and the retired cell is
      // tombstoned so stale call sites and tear-offs throw NoSuchMethodError.
      final previousCode = existing.current;
      final previousHome = existing.homeOrNull;
      final previousVersion = existing.version;
      final previousGeneration = previousCode.generation;
      final previousTombstoned = existing.isTombstoned;
      final cell = FunctionCell(key, fresh.currentCode);
      fresh.adoptCell(cell);
      cell.publish(fresh.currentCode, home: home, generation: generation);
      _cells[key] = cell;
      if (owner != null) {
        _classFunctionKeys
            .putIfAbsent('${key.moduleUri}#$owner', () => {})
            .add(key);
      }
      journalUndo(() {
        existing.restore(
          previousCode,
          home: previousHome,
          version: previousVersion,
          generation: previousGeneration,
          tombstoned: previousTombstoned,
        );
        _cells[key] = existing;
      });
      existing.tombstone(
        _buildTombstoneCode(
          key,
          previousCode,
          isStatic: _staticFunctionKeys.contains(key),
        ),
      );
      retirements++;
      return fresh;
    }
    final previousCode = existing.current;
    final previousHome = existing.homeOrNull;
    final previousVersion = existing.version;
    final previousGeneration = previousCode.generation;
    final previousTombstoned = existing.isTombstoned;
    journalUndo(() {
      existing.restore(
        previousCode,
        home: previousHome,
        version: previousVersion,
        generation: previousGeneration,
        tombstoned: previousTombstoned,
      );
    });
    existing.publish(fresh.currentCode, home: home, generation: generation);
    hits++;
    swaps++;
    return existing.shell;
  }

  /// Live cell for [key], or null. Diagnostics / tests only.
  FunctionCell? cellFor(DeclarationKey key) => _cells[key];

  /// The bundle generation that published [node]'s enclosing function
  /// body, or 0 when the node was never stamped (registry-less embedders,
  /// nodes outside any stabilized function body).
  int astNodeGeneration(SAstNode node) => _astNodeGenerations[node] ?? 0;

  final Map<DeclarationKey, VariableCell> _variableCells = {};
  final Map<DeclarationKey, ClassCell> _classCells = {};

  /// Loaded bundle modules, keyed by module URI (Phase 5).
  ///
  /// A module whose content fingerprint is unchanged **since the previous
  /// generation** is not re-declared: its [LoadedModule] (with its environment,
  /// classes and functions) is reused as-is. That is safe because every mutable
  /// piece of a module's state lives in a registry cell, which the new
  /// generation shares.
  ///
  /// The stored fingerprint is the one from the *last* generation that loaded
  /// the module, never any historical value: a module whose content is edited
  /// and then reverted to a previously seen fingerprint MUST be re-declared,
  /// because the cells currently hold the newer generation's code. Matching
  /// against any historical fingerprint would silently resurrect the stale
  /// module while the cells stayed ahead of it.
  final Map<String, _CachedModule> _moduleCache = {};

  /// Records a loaded module for potential reuse in the next generation.
  void cacheModule(String uri, String? fingerprint, Object module) {
    if (_journalOpen && uri.isNotEmpty) {
      _redeclaredModules.add(uri);
    }
    if (fingerprint == null || fingerprint.isEmpty) return;
    final previous = _moduleCache[uri];
    journalUndo(() {
      if (previous == null) {
        _moduleCache.remove(uri);
      } else {
        _moduleCache[uri] = previous;
      }
    });
    _moduleCache[uri] = _CachedModule(fingerprint, module);
  }

  /// The module loaded for [uri] in the previous generation, when the content
  /// fingerprint still matches.
  Object? cachedModule(String uri, String? fingerprint) {
    if (fingerprint == null || fingerprint.isEmpty) return null;
    final entry = _moduleCache[uri];
    if (entry == null || entry.fingerprint != fingerprint) return null;
    if (_journalOpen && uri.isNotEmpty) {
      _cacheHitModulesInGen.add(uri);
    }
    return entry.module;
  }

  /// Number of cached modules. Diagnostics / tests only.
  int get moduleCacheCount => _moduleCache.length;

  /// Live cell for a top-level / static variable [key], or null.
  VariableCell? variableCellFor(DeclarationKey key) => _variableCells[key];

  /// Number of registered variable cells. Diagnostics / tests only.
  int get variableCellCount => _variableCells.length;

  /// Number of registered class cells. Diagnostics / tests only.
  int get classCellCount => _classCells.length;

  /// Returns the stable class cell for [key], creating it with [initial] the
  /// first time the declaration is seen.
  ClassCell classCellFor(DeclarationKey key, InterpretedClass initial) {
    if (_journalOpen) {
      if (key.moduleUri.isNotEmpty) _redeclaredModules.add(key.moduleUri);
      _publishedClassesInGen.add('${key.moduleUri}#${key.qualifiedName}');
    }
    final existing = _classCells[key];
    if (existing != null) return existing;
    final cell = ClassCell(key, initial);
    _classCells[key] = cell;
    journalUndo(() => _classCells.remove(key));
    misses++;
    return cell;
  }

  /// Registers [cell] as the stable storage for [key] (first generation).
  void registerVariable(DeclarationKey key, VariableCell cell) {
    if (_journalOpen) {
      if (key.moduleUri.isNotEmpty) _redeclaredModules.add(key.moduleUri);
      _publishedVariablesInGen.add(key);
    }
    _variableCells[key] = cell;
    final owner = key.ownerClassName;
    if (owner != null) {
      _classVariableKeys
          .putIfAbsent('${key.moduleUri}#$owner', () => {})
          .add(key);
    }
    journalUndo(() {
      _variableCells.remove(key);
      if (owner != null) {
        _classVariableKeys['${key.moduleUri}#$owner']?.remove(key);
      }
    });
    misses++;
  }

  /// Runs [initializer] and stores the result in [key]'s cell as the
  /// generation's initializer value. Journals the previous state so a failed
  /// generation restores it.
  void setVariableFromInitializer(DeclarationKey key, Object? value) {
    if (_journalOpen) {
      if (key.moduleUri.isNotEmpty) _redeclaredModules.add(key.moduleUri);
      _publishedVariablesInGen.add(key);
    }
    final cell = _variableCells[key];
    if (cell == null) return;
    final previousValue = cell.rawValue;
    final previousInitialized = cell.isInitialized;
    final previousTombstoned = cell.isTombstoned;
    final previousTombstoneMsg = cell.tombstoneMessage;
    journalUndo(() {
      cell.restore(
        value: previousValue,
        initialized: previousInitialized,
        tombstoned: previousTombstoned,
        tombstoneMessage: previousTombstoneMsg,
      );
    });
    cell.setFromInitializer(value);
  }

  /// Adopts a new `late` initializer into [key]'s cell, journalling the
  /// previous one.
  void adoptLateInitializer(
    DeclarationKey key,
    Object? Function() initializer,
    SAstNode? initializerNode, {
    Object? Function(Object? value)? readTypeCheck,
  }) {
    if (_journalOpen) {
      if (key.moduleUri.isNotEmpty) _redeclaredModules.add(key.moduleUri);
      _publishedVariablesInGen.add(key);
    }
    final cell = _variableCells[key];
    if (cell == null) return;
    final previousInitializerFn = cell.initializer;
    final previousInitializer = cell.initializerNode;
    final previousKey = cell.initializerKey;
    final previousValue = cell.rawValue;
    final previousInitialized = cell.isInitialized;
    final previousTombstoned = cell.isTombstoned;
    final previousTombstoneMsg = cell.tombstoneMessage;
    final previousReadTypeCheck = cell.readTypeCheck;
    final previousEnforceReadTypeCheck = cell.enforceReadTypeCheck;
    journalUndo(() {
      cell.restore(
        value: previousValue,
        initialized: previousInitialized,
        initializer: previousInitializerFn,
        initializerNode: previousInitializer,
        initializerKey: previousKey,
        tombstoned: previousTombstoned,
        tombstoneMessage: previousTombstoneMsg,
        restoreTypeCheck: true,
        readTypeCheck: previousReadTypeCheck,
        enforceReadTypeCheck: previousEnforceReadTypeCheck,
      );
    });
    if (readTypeCheck != null) cell.installReadTypeCheck(readTypeCheck);
    cell.adoptInitializer(initializer, initializerNode);
  }

  /// Publishes [klass] as the current version of its class declaration.
  void publishClass(InterpretedClass klass) {
    final moduleUri = klass.moduleUri ?? '';
    if (_journalOpen) {
      if (moduleUri.isNotEmpty) _redeclaredModules.add(moduleUri);
      _publishedClassesInGen.add('$moduleUri#${klass.name}');
    }
    // Record static member keys so we know which function cells belong to
    // static members if this class is later deleted.
    for (final name in klass.staticMethods.keys) {
      _recordStaticFunctionKey(
        DeclarationKey(moduleUri, '${klass.name}#$name', 'method'),
      );
    }
    for (final name in klass.staticGetters.keys) {
      _recordStaticFunctionKey(
        DeclarationKey(moduleUri, '${klass.name}#$name', 'getter'),
      );
    }
    for (final name in klass.staticSetters.keys) {
      _recordStaticFunctionKey(
        DeclarationKey(moduleUri, '${klass.name}#$name', 'setter'),
      );
    }

    final cell = klass.classCell;
    if (cell == null) return;
    if (!cell.hasCurrent) {
      journalUndo(() => cell.clear());
      cell.publish(klass);
      return;
    }
    final previous = cell.current;
    final previousVersion = cell.version;
    journalUndo(() {
      cell.restore(previous, previousVersion);
    });
    cell.publish(klass);
  }

  /// Adopts [initializer] / [initializerNode] from a new generation into
  /// [key]'s cell and reports whether the stored value survived.
  ///
  /// Returns true when the cell kept its value (initializer unchanged), false
  /// when it was invalidated and must be re-evaluated.
  bool adoptVariableInitializer(
    DeclarationKey key,
    Object? Function() initializer,
    SAstNode? initializerNode, {
    Object? Function(Object? value)? readTypeCheck,
  }) {
    if (_journalOpen) {
      if (key.moduleUri.isNotEmpty) _redeclaredModules.add(key.moduleUri);
      _publishedVariablesInGen.add(key);
    }
    final cell = _variableCells[key];
    if (cell == null) return false;
    final previousInitializerFn = cell.initializer;
    final previousInitializer = cell.initializerNode;
    final previousKey = cell.initializerKey;
    final previousValue = cell.rawValue;
    final previousInitialized = cell.isInitialized;
    final previousTombstoned = cell.isTombstoned;
    final previousTombstoneMsg = cell.tombstoneMessage;
    final previousReadTypeCheck = cell.readTypeCheck;
    final previousEnforceReadTypeCheck = cell.enforceReadTypeCheck;
    journalUndo(() {
      cell.restore(
        value: previousValue,
        initialized: previousInitialized,
        initializer: previousInitializerFn,
        initializerNode: previousInitializer,
        initializerKey: previousKey,
        tombstoned: previousTombstoned,
        tombstoneMessage: previousTombstoneMsg,
        restoreTypeCheck: true,
        readTypeCheck: previousReadTypeCheck,
        enforceReadTypeCheck: previousEnforceReadTypeCheck,
      );
    });
    if (readTypeCheck != null) cell.installReadTypeCheck(readTypeCheck);
    final kept = cell.adoptInitializer(initializer, initializerNode);
    if (!kept) swaps++;
    return kept;
  }

  /// Drops the variable cell registered for [key].
  void retireVariable(DeclarationKey key) {
    final cell = _variableCells.remove(key);
    final owner = key.ownerClassName;
    if (owner != null) {
      _classVariableKeys['${key.moduleUri}#$owner']?.remove(key);
    }
    if (cell != null) {
      final prevValue = cell.rawValue;
      final prevInitialized = cell.isInitialized;
      final prevInitializer = cell.initializer;
      final prevInitializerNode = cell.initializerNode;
      final prevInitializerKey = cell.initializerKey;
      final prevTombstoned = cell.isTombstoned;
      final prevTombstoneMsg = cell.tombstoneMessage;
      journalUndo(() {
        cell.restore(
          value: prevValue,
          initialized: prevInitialized,
          initializer: prevInitializer,
          initializerNode: prevInitializerNode,
          initializerKey: prevInitializerKey,
          tombstoned: prevTombstoned,
          tombstoneMessage: prevTombstoneMsg,
        );
        _variableCells[key] = cell;
        if (owner != null) {
          _classVariableKeys
              .putIfAbsent('${key.moduleUri}#$owner', () => {})
              .add(key);
        }
      });
      if (key.kind == 'variable' || key.kind == 'static') {
        cell.tombstone(_tombstoneMessage(key, isStatic: key.kind == 'static'));
      }
    }
  }

  /// Drops every variable cell whose key is owned by [className] in [moduleUri].
  void retireClassVariables(String moduleUri, String className) {
    final classKey = '$moduleUri#$className';
    final memberKeys = _classVariableKeys.remove(classKey);
    if (memberKeys != null && memberKeys.isNotEmpty) {
      for (final key in List<DeclarationKey>.of(memberKeys)) {
        retireVariable(key);
      }
      retirements += memberKeys.length;
    } else {
      final prefix = '$className#';
      final stale = _variableCells.keys
          .where(
            (k) =>
                k.moduleUri == moduleUri && k.qualifiedName.startsWith(prefix),
          )
          .toList();
      for (final key in stale) {
        retireVariable(key);
      }
      if (stale.isNotEmpty) retirements += stale.length;
    }
  }

  final Map<DeclarationKey, EnumCell> _enumCells = {};
  final Map<DeclarationKey, InterpretedEnumValue> _liveEnumValues = {};
  final Map<String, Set<DeclarationKey>> _enumValueKeys = {};

  /// Returns the stable [EnumCell] for [key], registering [shell] so later
  /// reloads sync this generation's enum shell as well.
  EnumCell enumCellFor(DeclarationKey key, InterpretedEnum shell) {
    if (_journalOpen) {
      if (key.moduleUri.isNotEmpty) _redeclaredModules.add(key.moduleUri);
      _publishedClassesInGen.add('${key.moduleUri}#${key.qualifiedName}');
    }
    final existing = _enumCells[key];
    if (existing != null) {
      existing.registerShell(shell);
      journalUndo(() => existing.unregisterShell(shell));
      return existing;
    }
    final cell = EnumCell(key, shell);
    _enumCells[key] = cell;
    journalUndo(() => _enumCells.remove(key));
    misses++;
    return cell;
  }

  /// Temporarily hides previous `enum-value` cells for [enumName] so Pass 2
  /// always evaluates the new generation's enum constructors and field
  /// initializers (even when a constant's index did not change, as in
  /// `enum_shape_change`). [finalizeReloadedEnums] then merges the newly
  /// evaluated state back into the preserved [InterpretedEnumValue] objects.
  void prepareEnumReload(String moduleUri, String enumName) {
    final enumKey = '$moduleUri#$enumName';
    final keys = _enumValueKeys[enumKey];
    if (keys == null || keys.isEmpty) return;
    for (final key in List<DeclarationKey>.of(keys)) {
      final cell = _variableCells.remove(key);
      if (cell != null) {
        journalUndo(() => _variableCells[key] = cell);
      }
    }
  }

  /// Reconciles every [InterpretedEnum] declared in [env] for [moduleUri]:
  /// - Preserves existing [InterpretedEnumValue] object identity & `hashCode`
  ///   while updating `parentEnum`, `index`, and instance `_fields` in place.
  /// - Marks deleted enum constants as deleted (`index == -1`,
  ///   `toString() == '<Enum>.Deleted enum value from <Enum>'`).
  /// - Publishes each reloaded enum to its [EnumCell] so earlier generations'
  ///   references (e.g. a suspended `main()`) observe the updated values list
  ///   and indices.
  void finalizeReloadedEnums(Environment env, String moduleUri) {
    for (final entry in env.values.entries) {
      final value = entry.value;
      if (value is! InterpretedEnum) continue;
      if (moduleUri.isNotEmpty &&
          value.moduleUri != null &&
          value.moduleUri!.isNotEmpty &&
          value.moduleUri != moduleUri) {
        continue;
      }
      final uri = value.moduleUri ?? moduleUri;
      _finalizeSingleEnum(uri, value);
    }
  }

  void _finalizeSingleEnum(String moduleUri, InterpretedEnum nextEnum) {
    final enumName = nextEnum.name;
    final enumKey = '$moduleUri#$enumName';
    final prevKeys = _enumValueKeys[enumKey] != null
        ? Set<DeclarationKey>.of(_enumValueKeys[enumKey]!)
        : <DeclarationKey>{};
    final nextKeys = <DeclarationKey>{};

    // Snapshot entries because we may replace values in nextEnum.values.
    final currentEntries = nextEnum.values.entries.toList(growable: false);
    for (final entry in currentEntries) {
      final valueName = entry.key;
      final freshVal = entry.value;
      final valueKey = DeclarationKey(
        moduleUri,
        '$enumName#$valueName',
        'enum-value',
      );
      nextKeys.add(valueKey);

      final preserved = _liveEnumValues[valueKey];
      if (preserved != null && !identical(preserved, freshVal)) {
        final oldParent = preserved.parentEnum;
        final oldIndex = preserved.index;
        final oldName = preserved.name;
        final oldFields = Map<String, Object?>.of(preserved.rawFields);
        journalUndo(() {
          preserved.restoreState(oldParent, oldName, oldIndex, oldFields);
        });
        preserved.adoptReloadedState(
          nextEnum,
          freshVal.index,
          freshVal.rawFields,
        );
        nextEnum.replaceEnumValue(valueName, preserved);
        final cell = _variableCells[valueKey];
        if (cell != null) {
          final prevCellVal = cell.rawValue;
          final prevCellInit = cell.isInitialized;
          journalUndo(() {
            cell.restore(value: prevCellVal, initialized: prevCellInit);
          });
          cell.setFromInitializer(preserved);
        } else {
          final newCell = VariableCell(valueName, initialValue: preserved);
          _variableCells[valueKey] = newCell;
          journalUndo(() => _variableCells.remove(valueKey));
        }
      } else if (preserved == null) {
        _liveEnumValues[valueKey] = freshVal;
        journalUndo(() => _liveEnumValues.remove(valueKey));
      }
    }

    // Mark deleted enum constants.
    for (final oldKey in prevKeys) {
      if (nextKeys.contains(oldKey)) continue;
      final deletedVal = _liveEnumValues.remove(oldKey);
      if (deletedVal != null) {
        final oldParent = deletedVal.parentEnum;
        final oldIndex = deletedVal.index;
        final oldName = deletedVal.name;
        final oldFields = Map<String, Object?>.of(deletedVal.rawFields);
        journalUndo(() {
          deletedVal.restoreState(oldParent, oldName, oldIndex, oldFields);
          _liveEnumValues[oldKey] = deletedVal;
        });
        deletedVal.markDeleted(enumName, nextEnum);
      }
    }

    final previousKeySet = _enumValueKeys[enumKey];
    journalUndo(() {
      if (previousKeySet == null) {
        _enumValueKeys.remove(enumKey);
      } else {
        _enumValueKeys[enumKey] = previousKeySet;
      }
    });
    _enumValueKeys[enumKey] = nextKeys;
    nextEnum.invalidateValuesListCache();

    final cell = nextEnum.enumCell;
    if (cell != null) {
      final previousEnum = cell.current;
      final previousVersion = cell.version;
      journalUndo(() => cell.restore(previousEnum, previousVersion));
      cell.publish(nextEnum);
    }
  }

  /// Registered keys. Diagnostics / tests only.
  Iterable<DeclarationKey> get keys => _cells.keys;

  /// Number of registered cells. Diagnostics / tests only.
  int get cellCount => _cells.length;

  /// Drops every declaration. Call on hot restart, runtime-mode switch and
  /// unmount — never on hot reload.
  void clear() {
    _cells.clear();
    _variableCells.clear();
    _classCells.clear();
    _enumCells.clear();
    _liveEnumValues.clear();
    _enumValueKeys.clear();
    _moduleCache.clear();
    _classMemberShapes.clear();
    _classFunctionKeys.clear();
    _classVariableKeys.clear();
    _staticFunctionKeys.clear();
    _typeDescriptors.clear();
    _redeclaredModules.clear();
    _cacheHitModulesInGen.clear();
    _publishedFunctionsInGen.clear();
    _publishedVariablesInGen.clear();
    _publishedClassesInGen.clear();
  }

  /// Counters for host-visible diagnostics.
  Map<String, int> get stats => {
    'generation': generation,
    'cells': _cells.length,
    'var_cells': _variableCells.length,
    'class_cells': _classCells.length,
    'modules': _moduleCache.length,
    'hits': hits,
    'misses': misses,
    'swaps': swaps,
    'retirements': retirements,
  };
}

/// Per-member shape entries of a class (bodies excluded), used to tell an
/// additive edit from a breaking one between generations. See
/// [DeclarationRegistry.reconcileClassShape].
Set<String> classMemberShapeKeys(Iterable<SAstNode> members) {
  final parts = <String>{};
  for (final member in members) {
    if (member is SMethodDeclaration) {
      final name = member.name?.name ?? '';
      final kind = member.isGetter
          ? 'get'
          : member.isSetter
          ? 'set'
          : member.isOperator
          ? 'op'
          : 'method';
      parts.add(
        '$kind:$name:${member.isStatic ? 's' : 'i'}'
        '${member.isAbstract ? 'a' : 'c'}'
        '${parameterShapeKey(member.parameters)}',
      );
    } else if (member is SConstructorDeclaration) {
      final name = member.name?.name ?? '';
      parts.add(
        'ctor:$name:${member.isFactory ? 'f' : 'g'}'
        '${parameterShapeKey(member.parameters)}',
      );
    } else if (member is SFieldDeclaration) {
      for (final variable
          in member.fields?.variables ?? const <SVariableDeclaration>[]) {
        parts.add(
          'field:${variable.name?.name ?? ''}:'
          '${member.isStatic ? 's' : 'i'}'
          '${variable.initializer != null ? 'h' : 'n'}',
        );
      }
    }
  }
  return parts;
}
