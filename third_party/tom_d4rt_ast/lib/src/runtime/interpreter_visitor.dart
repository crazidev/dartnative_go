import 'dart:async';

import 'package:tom_d4rt_ast/runtime.dart';

import 'declaration_registry.dart';
import 'frozen_name_map.dart';

import 'package:tom_d4rt_ast/src/runtime/unbridged_reasons.dart';
import 'package:tom_d4rt_ast/src/runtime/library_property.dart';

/// Detects whether any `SFunctionExpression` (closure) appears in a subtree.
/// Used by the classic-for loop optimization (T8/F5) to decide whether a
/// single reused `Environment` is safe. Mirrors `_ChildCollectorVisitor`'s
/// `visitNode` + `visitChildren` recursion; short-circuits once a closure is
/// found.
class _SClosurePresenceVisitor extends SAstVisitor<void> {
  bool found = false;

  @override
  void visitNode(SAstNode node) {
    if (found) return;
    if (node is SFunctionExpression) {
      found = true;
      return;
    }
    node.visitChildren(this);
  }
}

/// Members `Object` provides concretely to every class.
///
/// The interface-contract check must never demand them — not even when an
/// interface re-declares one (e.g. `QueueList.toString`) — because Dart
/// resolves them through the implicit `Object` superclass.
const _objectMembers = {
  'toString',
  '==',
  'hashCode',
  'runtimeType',
  'noSuchMethod',
};

/// Subclass of [BoundSuper] that preserves the lexical defining class so
/// `startLookupClass` and `superLookupChain` begin strictly after
/// `_definingClass` in `instance.klass`'s linearized class+mixin hierarchy
/// (resolved through [ClassCell] across hot reloads).
class _LexicalBoundSuper extends BoundSuper {
  final InterpretedClass _definingClass;
  final InterpretedClass _initialSuperclass;

  _LexicalBoundSuper(
    InterpretedInstance instance,
    this._definingClass,
    this._initialSuperclass,
  ) : super(instance, _initialSuperclass);

  /// Linearizes [klass] (including its `mixins` in reverse application order
  /// and its `superclass` chain) from most-derived to least-derived.
  static List<InterpretedClass> linearizeHierarchy(InterpretedClass klass) {
    final result = <InterpretedClass>[];
    final visited = <InterpretedClass>{};
    InterpretedClass? current = klass;
    while (current != null) {
      final live = current.classCell?.current ?? current;
      if (!visited.add(live)) break;
      result.add(live);
      for (int i = live.mixins.length - 1; i >= 0; i--) {
        final m = live.mixins[i].classCell?.current ?? live.mixins[i];
        if (visited.add(m)) {
          result.add(m);
        }
      }
      current = live.superclass;
    }
    return result;
  }

  /// Returns the classes to search for `super` members, strictly after
  /// [_definingClass] in `instance.klass`'s linearized hierarchy.
  List<InterpretedClass> get superLookupChain {
    final liveDefining = _definingClass.classCell?.current ?? _definingClass;
    final hierarchy = linearizeHierarchy(instance.klass);
    for (int i = 0; i < hierarchy.length; i++) {
      if (hierarchy[i].isSameClassAs(liveDefining)) {
        return hierarchy.sublist(i + 1);
      }
    }
    // Fallback when definingClass is not in instance.klass's linearization
    final liveSuper = liveDefining.superclass;
    final start = liveSuper != null
        ? (liveSuper.classCell?.current ?? liveSuper)
        : (_initialSuperclass.classCell?.current ?? _initialSuperclass);
    return linearizeHierarchy(start);
  }

  @override
  InterpretedClass get startLookupClass {
    final chain = superLookupChain;
    if (chain.isNotEmpty) return chain.first;
    final liveDefining = _definingClass.classCell?.current ?? _definingClass;
    final liveSuper = liveDefining.superclass;
    if (liveSuper != null) {
      return liveSuper.classCell?.current ?? liveSuper;
    }
    return _initialSuperclass.classCell?.current ?? _initialSuperclass;
  }
}

/// Comparability of a `==`/`!=` operand that denotes a type.
///
/// A bare type parameter (`T` in `T == String`) evaluates to a
/// [TypeParameter] placeholder, not a `Type` value — but the VM reifies it to
/// its bound (or `dynamic` when unbound), so the comparison must use that
/// meaning. Returns the name to compare by, or null for non-type operands.
String? _typeOperandName(Object? operand) {
  if (operand is TypeParameter) return operand.bound?.name ?? 'dynamic';
  if (operand is Type) return operand.toString();
  return null;
}

/// Whether a plain (non-`mixin`) interpreted class may appear in a `with`
/// clause.
///
/// Since Dart 2.1 any class qualifies when it extends `Object`, declares no
/// constructors, and is not `final`/`interface`/`sealed` (e.g. `class
/// DioForNative with DioMixin`, where `DioMixin` is an abstract class).
/// `base` is checked separately at each use site, as before.
bool _isPlainClassMixinApplication(InterpretedClass mixin) {
  if (mixin.superclass != null) return false;
  if (mixin.constructors.isNotEmpty) return false;
  if (mixin.isFinal || mixin.isInterface || mixin.isSealed) return false;
  return true;
}

/// Represents an active interpreted call frame in the guest call stack.
///
/// DARTNATIVE: the member name and module URI are derived ON DEMAND. They are
/// only read when a trace is rendered (an error path), and computing them per
/// call meant a string interpolation plus a `Uri.toString()` on every
/// interpreted call — measurable across the suite.
class InterpretedCallFrame {
  final InterpretedFunction function;

  /// The URI of the module the call site belongs to, when the caller knew it.
  final Uri? libraryUri;

  SAstNode? currentNode;

  InterpretedCallFrame({
    required this.function,
    this.libraryUri,
    this.currentNode,
  });

  /// `Class.method`, or just the function name for a top-level function.
  String get memberName {
    final owner = function.ownerType;
    final name = function.currentCode.name ?? 'anonymous';
    return owner is InterpretedClass ? '${owner.name}.$name' : name;
  }

  /// The declaring class's module when it has one, else the call-site library.
  String get moduleUri {
    final owner = function.ownerType;
    if (owner is InterpretedClass && owner.moduleUri != null) {
      return owner.moduleUri!;
    }
    return libraryUri?.toString() ?? '';
  }
}

/// Main visitor that walks the AST and interprets the code.
/// Uses a two-pass approach (DeclarationVisitor first).
class InterpreterVisitor extends GeneralizingSAstVisitor<Object?> {
  /// SCC33 — the dispatch backstop.
  ///
  /// `SAstVisitor.visitNode` answers `null`. For a visitor that *traverses*,
  /// that is the right default; for one that *evaluates*, it is a trapdoor. A
  /// node with no handler did not fail — it quietly produced `null`, and the
  /// program carried that `null` until it hit something that could not take it,
  /// several frames away and in unrelated code. `#foo` evaluated to `null` for
  /// the entire life of the project this way (SCB11); the error it eventually
  /// raised accused a bridge.
  ///
  /// Raising here converts that class of defect from "wrong answer, blamed
  /// elsewhere" into "named diagnostic, at the offset". The two node types that
  /// were legitimately reaching this default now have explicit handlers — see
  /// [visitNamedExpression] and [visitTypedefDeclaration], both found by
  /// instrumenting this method and running the suite rather than by reading the
  /// code.
  ///
  /// **This default differs from the analyzer twin's in one way that matters.**
  /// `GeneralizingAstVisitor.visitNode` recurses into the node's children;
  /// `SAstVisitor.visitNode` does not. So the same gap presented differently in
  /// the two trees: in `tom_d4rt` an unhandled `NamedExpression` walked into its
  /// [SLabel] and tried to resolve the label as a variable, while here it simply
  /// evaluated to `null`. Same defect, and the quieter of the two was this one.
  ///
  /// The twin's diagnostic also quotes a short source excerpt. This one cannot:
  /// [SAstNode] carries `offset` and `length` but not the source text, which is
  /// the whole reason a bundle can ship without it. The omission is deliberate,
  /// not drift.
  @override
  Object? visitNode(SAstNode node) {
    throw UnimplementedD4rtException(
      "Unsupported AST node '${node.runtimeType}' at offset ${node.offset}. "
      "The interpreter has no handler for this construct, so it cannot be "
      "evaluated.",
    );
  }

  /// A named argument evaluates to its expression — the label is a name, not a
  /// value.
  ///
  /// Without this the generalizing default returned `null`, so every site that
  /// dispatched a named argument rather than unwrapping it field-wise silently
  /// bound `null`. The redirecting-constructor initializer in `callable.dart`
  /// is exactly such a site: `A() : this.named(a: 5)` passed `null`, not `5`.
  @override
  Object? visitNamedArgument(SNamedArgument node) =>
      node.argumentExpression.accept<Object?>(this);

  /// A typedef has no runtime representation, so it evaluates to nothing.
  ///
  /// Deliberately does **not** recurse: the alias' type parameters, function
  /// type and formal parameters are type-level syntax with no value to compute.
  /// Type annotations that name an alias are resolved leniently elsewhere;
  /// making aliases actually resolve is separate work (SCD100).
  @override
  Object? visitTypedefDeclaration(STypedefDeclaration node) => null;

  Environment environment;
  final Environment globalEnvironment;
  final ModuleContext moduleContext; // Abstract module loading interface

  /// Guards recursive expansion of named-type typedef aliases.
  final Set<String> _resolvingTypeAliases = <String>{};

  /// Hot-reload declaration registry. When set, function declarations resolve
  /// to stable shells whose bodies are swapped in place across generations.
  /// Null disables the mechanism (each generation gets fresh functions).
  final DeclarationRegistry? declarationRegistry;
  InterpretedFunction? currentFunction; // Track the function being executed

  /// The extension whose member is currently executing, and its execution
  /// environment; set by `InterpretedExtensionMethod.call`. A bare
  /// identifier in the body resolves to this extension's own members ahead
  /// of the enclosing (global) scope, but behind locals and parameters.
  InterpretedExtension? executingExtension;
  Environment? executingExtensionEnv;

  /// The receiver of the member access being evaluated, noted by
  /// [noteExtensionReceiver] so an extension call can bind the extension's
  /// type parameters from the receiver's static type (its written type, or
  /// a resolved bundle's static fact for the access).
  Object? _extensionReceiver;
  SExpression? _extensionReceiverExpression;
  SAstNode? _extensionReceiverAccess;

  /// The explicit type arguments of the extension override whose member is
  /// being called (`E<T>(x).m()`), with its receiver; read once by
  /// [bindExtensionTypeParameters].
  (Object?, List<RuntimeType>)? _overrideTypeArguments;

  /// Runs [body] with [args] recorded as the explicit type arguments of an
  /// extension override on [receiver] (see [BoundExtensionCallable]).
  T withExtensionTypeArguments<T>(
    Object? receiver,
    List<RuntimeType>? args,
    T Function() body,
  ) {
    if (args == null) return body();
    final previous = _overrideTypeArguments;
    _overrideTypeArguments = (receiver, args);
    try {
      return body();
    } finally {
      _overrideTypeArguments = previous;
    }
  }

  /// Internal environment key used to preserve the defining [InterpretedClass]
  /// across closures created inside instance methods so `super` dispatch works
  /// inside nested closures (P2.6).
  static const String _kEnclosingSuperOwnerKey = '__d4rt_super_owner__';

  InterpretedClass? _enclosingSuperOwnerClass() {
    final fn = currentFunction;
    if (fn == null) return null;
    final fnOwner = fn.ownerType;
    if (fnOwner is InterpretedClass) {
      final thisVal = environment.lookup('this');
      if (!identical(thisVal, Environment.kNotFound) &&
          thisVal is InterpretedInstance) {
        return fnOwner;
      }
      return null;
    }
    final captured = environment.lookup(_kEnclosingSuperOwnerKey);
    if (captured is InterpretedClass) return captured;
    return null;
  }

  Environment _closureEnvironmentForSuper() {
    final superOwner = _enclosingSuperOwnerClass();
    if (superOwner == null) return environment;
    final existing = environment.lookup(_kEnclosingSuperOwnerKey);
    if (identical(existing, superOwner)) return environment;
    return Environment(enclosing: environment)
      ..define(_kEnclosingSuperOwnerKey, superOwner);
  }

  /// Whether [klass] (or a non-Object superclass/mixin/bridge) defines a
  /// concrete `noSuchMethod` implementation.
  bool _hasConcreteNoSuchMethod(InterpretedClass klass) {
    InterpretedClass? current = klass;
    while (current != null) {
      current = current.classCell?.current ?? current;
      if (_findConcreteLocalOrMixinMethod(current, 'noSuchMethod') != null) {
        return true;
      }
      current = current.superclass;
    }
    return klass.bridgedNoSuchMethodSource() != null;
  }

  bool _declaresLocalField(
    InterpretedClass klass,
    String name, {
    bool requireMutable = false,
  }) {
    for (final fieldDecl in klass.fieldDeclarations) {
      if (fieldDecl.isStatic) continue;
      if (requireMutable && fieldDecl.fields?.isFinal == true) continue;
      for (final variable in fieldDecl.fields?.variables ?? const []) {
        if ((variable.name?.name ?? '') == name) return true;
      }
    }
    return false;
  }

  bool _classOrMixinsDeclareField(
    InterpretedClass klass,
    String name, {
    bool requireMutable = false,
  }) {
    final live = klass.classCell?.current ?? klass;
    if (_declaresLocalField(live, name, requireMutable: requireMutable)) {
      return true;
    }
    for (int i = live.mixins.length - 1; i >= 0; i--) {
      if (_classOrMixinsDeclareField(
        live.mixins[i],
        name,
        requireMutable: requireMutable,
      )) {
        return true;
      }
    }
    return false;
  }

  bool _superHierarchyDeclaresField(
    InterpretedClass? startClass,
    String name, {
    bool requireMutable = false,
  }) {
    InterpretedClass? current = startClass;
    while (current != null) {
      current = current.classCell?.current ?? current;
      if (_classOrMixinsDeclareField(
        current,
        name,
        requireMutable: requireMutable,
      )) {
        return true;
      }
      current = current.superclass;
    }
    return false;
  }

  bool _isNonLateFinalField(InterpretedClass startClass, String name) {
    InterpretedClass? current = startClass;
    while (current != null) {
      current = current.classCell?.current ?? current;
      for (final cls in <InterpretedClass>[current, ...current.mixins.reversed]) {
        for (final fieldDecl in cls.fieldDeclarations) {
          if (fieldDecl.isStatic) continue;
          final list = fieldDecl.fields;
          if (list == null) continue;
          for (final variable in list.variables) {
            if ((variable.name?.name ?? '') == name) {
              return list.isFinal && !list.isLate;
            }
          }
        }
      }
      current = current.superclass;
    }
    return false;
  }

  InterpretedFunction? _findConcreteLocalOrMixinMethod(
    InterpretedClass klass,
    String name,
  ) {
    final live = klass.classCell?.current ?? klass;
    final local = live.methods[name];
    if (local != null && !local.isAbstract) return local;
    for (int i = live.mixins.length - 1; i >= 0; i--) {
      final m = _findConcreteLocalOrMixinMethod(live.mixins[i], name);
      if (m != null) return m;
    }
    return null;
  }

  InterpretedFunction? _findConcreteLocalOrMixinGetter(
    InterpretedClass klass,
    String name,
  ) {
    final live = klass.classCell?.current ?? klass;
    final local = live.getters[name];
    if (local != null && !local.isAbstract) return local;
    for (int i = live.mixins.length - 1; i >= 0; i--) {
      final g = _findConcreteLocalOrMixinGetter(live.mixins[i], name);
      if (g != null) return g;
    }
    return null;
  }

  InterpretedFunction? _findConcreteLocalOrMixinSetter(
    InterpretedClass klass,
    String name,
  ) {
    final live = klass.classCell?.current ?? klass;
    final local = live.setters[name];
    if (local != null && !local.isAbstract) return local;
    for (int i = live.mixins.length - 1; i >= 0; i--) {
      final s = _findConcreteLocalOrMixinSetter(live.mixins[i], name);
      if (s != null) return s;
    }
    return null;
  }

  InterpretedFunction? _findConcreteLocalOrMixinOperator(
    InterpretedClass klass,
    String name,
  ) {
    final live = klass.classCell?.current ?? klass;
    final local = live.operators[name];
    if (local != null && !local.isAbstract) return local;
    for (int i = live.mixins.length - 1; i >= 0; i--) {
      final op = _findConcreteLocalOrMixinOperator(live.mixins[i], name);
      if (op != null) return op;
    }
    return null;
  }

  List<InterpretedClass> _superLookupChain(BoundSuper boundSuper) {
    if (boundSuper is _LexicalBoundSuper) {
      return boundSuper.superLookupChain;
    }
    return _LexicalBoundSuper.linearizeHierarchy(boundSuper.startLookupClass);
  }

  InterpretedFunction? _findConcreteSuperMethodInChain(
    BoundSuper boundSuper,
    String name,
  ) {
    for (final c in _superLookupChain(boundSuper)) {
      final local = c.methods[name];
      if (local != null && !local.isAbstract) return local;
    }
    return null;
  }

  InterpretedFunction? _findConcreteSuperOperatorInChain(
    BoundSuper boundSuper,
    String name,
  ) {
    for (final c in _superLookupChain(boundSuper)) {
      final local = c.operators[name];
      if (local != null && !local.isAbstract) return local;
    }
    return null;
  }

  /// Probe value whose runtime type is bridged `Object`, used to discover
  /// extensions declared `on Object` / `on Object?` (such as
  /// `extension StaticType on Object?`) for interpreted targets whose
  /// `RuntimeType.isSubtypeOf(BridgedClass('Object'))` returns false.
  static const Object _kObjectExtensionProbe = Object();

  Callable? _findExtensionMemberWithObjectFallback(
    Object? target,
    String name, {
    bool setter = false,
  }) {
    final direct = environment.findExtensionMember(
      target,
      name,
      visitor: this,
      setter: setter,
    );
    if (direct != null) return direct;
    if (target is InterpretedInstance ||
        target is InterpretedEnumValue ||
        target is InterpretedRecord ||
        target is Callable ||
        target is Function) {
      return environment.findExtensionMember(
        _kObjectExtensionProbe,
        name,
        visitor: this,
        setter: setter,
      );
    }
    return null;
  }

  InterpretedFunction? _findConcreteInstanceSetter(
    InterpretedClass klass,
    String name,
  ) {
    InterpretedClass? current = klass;
    while (current != null) {
      current = current.classCell?.current ?? current;
      final local = current.setters[name];
      if (local != null && !local.isAbstract) return local;
      if (_declaresLocalField(current, name, requireMutable: true)) {
        return null;
      }
      for (int i = current.mixins.length - 1; i >= 0; i--) {
        final mixin = current.mixins[i].classCell?.current ?? current.mixins[i];
        final mixinSetter = _findConcreteLocalOrMixinSetter(mixin, name);
        if (mixinSetter != null) return mixinSetter;
        if (_classOrMixinsDeclareField(mixin, name, requireMutable: true)) {
          return null;
        }
      }
      current = current.superclass;
    }
    return null;
  }

  /// Whether [klass] already has a concrete implementation of [name] (of
  /// [kind] in `{'method', 'getter', 'setter', 'operator'}`) via `Object`, a
  /// bridged super/mixin, or its own/mixin/superclass declarations.
  bool _hasConcreteMemberImplementation(
    InterpretedClass klass,
    String name,
    String kind,
  ) {
    if (_objectMembers.contains(name) || klass.providesMember(name, this)) {
      return true;
    }
    InterpretedClass? current = klass;
    while (current != null) {
      current = current.classCell?.current ?? current;
      switch (kind) {
        case 'getter':
          if (_findConcreteLocalOrMixinGetter(current, name) != null ||
              _classOrMixinsDeclareField(current, name)) {
            return true;
          }
          break;
        case 'setter':
          if (_findConcreteLocalOrMixinSetter(current, name) != null ||
              _classOrMixinsDeclareField(current, name, requireMutable: true)) {
            return true;
          }
          break;
        case 'operator':
          if (_findConcreteLocalOrMixinOperator(current, name) != null) {
            return true;
          }
          break;
        default:
          if (_findConcreteLocalOrMixinMethod(current, name) != null) {
            return true;
          }
          break;
      }
      current = current.superclass;
    }
    return false;
  }

  /// The execution run this visitor serves when the execution has hooks
  /// (GitHub #19). Null for a hook-less run, which is the default.
  D4rtExecutionContext? executionContext;
  AsyncExecutionState? currentAsyncState;

  /// Active interpreted call stack for tracking execution frames and
  /// formatting guest stack traces.
  ///
  /// DARTNATIVE: this is the guest-trace frame list. The *error-snapshot*
  /// call stack the 0.260 runtime exposes is [callStack] (`D4rtCallStack`,
  /// held by the run's loader), so this list is named for what it is.
  final List<InterpretedCallFrame> guestFrames = [];

  /// Zero-throw synchronous control-flow signals (avoids throwing and
  /// capturing native stack traces on every `return` / `break` / `continue`
  /// in normal synchronous functions and loops).
  static const int kFlowNormal = 0;
  static const int kFlowReturn = 1;
  static const int kFlowBreak = 2;
  static const int kFlowContinue = 3;

  int controlFlow = kFlowNormal;
  Object? controlFlowValue;

  /// True while inside a synchronous block-bodied [InterpretedFunction] or
  /// [InterpretedExtensionMethod] that consumes [kFlowReturn].
  bool syncReturnActive = false;

  /// Depth of active synchronous loops (`for`, `for-in`, `while`, `do-while`)
  /// that consume unlabeled [kFlowBreak] / [kFlowContinue].
  int syncLoopDepth = 0;

  /// Depth of enclosing `try`, `switch`, or `labeled` statements where
  /// exception-based control flow (`ReturnException`/`BreakException`/
  /// `ContinueException`) is still used for exact `finally`/switch/label
  /// unwinding semantics.
  int exceptionControlFlowDepth = 0;

  /// Control-flow signal used inside [AstFastCompiler]-compiled loops & functions:
  /// 0 = normal, 1 = break, 2 = continue, 3 = return.
  int fastFlow = 0;
  Object? fastReturnValue;

  /// Completes a `return` executed inside an [AstFastCompiler]-compiled loop.
  /// Runs the exact same return-type fast path as [visitReturnStatement] and
  /// delivers the return via [controlFlow] (or [ReturnException] inside
  /// `try`/`switch`/`labeled`/`async`).
  void performCompiledReturn(Object? returnValue) {
    final currentCallable = currentFunction;
    if (currentCallable != null && !Logger.isDebug) {
      final declaredType = currentCallable.declaredReturnType;
      final isNullable = currentCallable.isNullable;
      final hasApplied = currentCallable.declaredReturnTypeApplied != null;
      bool ok = false;
      if (!hasApplied) {
        if (declaredType == null ||
            declaredType.name == 'dynamic' ||
            (declaredType.name == 'void' && returnValue == null) ||
            (declaredType.name == 'Object' && returnValue != null) ||
            (isNullable && returnValue == null)) {
          ok = true;
        } else if (returnValue is InterpretedInstance &&
            declaredType is InterpretedClass &&
            identical(returnValue.klass, declaredType)) {
          ok = true;
        } else if (returnValue != null &&
            declaredType is BridgedClass &&
            returnValue is! InterpretedInstance &&
            returnValue is! InterpretedEnumValue &&
            returnValue is! BridgedEnumValue) {
          final check = declaredType.isAssignable;
          if (check != null) {
            final native = returnValue is BridgedInstance
                ? returnValue.nativeObject
                : returnValue;
            if (check(native)) ok = true;
          }
        }
      }
      if (!ok) {
        // Defer full diagnostic validation to visitReturnStatement on mismatch
        // or applied generic return.
        if (returnValue == null &&
            declaredType != null &&
            !isNullable &&
            declaredType.name != 'void' &&
            declaredType.name != 'dynamic') {
          throw RuntimeD4rtException(
            "A value of type 'Null' can't be returned from function because it has a non-nullable return type '\${declaredType.name}'.",
          );
        }
      }
    }
    if (syncReturnActive &&
        exceptionControlFlowDepth == 0 &&
        currentAsyncState == null) {
      controlFlow = kFlowReturn;
      controlFlowValue = returnValue;
      return;
    }
    throw ReturnException(returnValue);
  }

  /// The run's interpreted call stack, used to snapshot the frames an error
  /// left so `toString()`/`onError` can report where it was raised.
  D4rtCallStack get callStack => moduleContext.callStack;

  /// Current AST node being evaluated by this visitor.
  SAstNode? currentNode;

  /// Pushes a new call frame onto the guest call stack.
  void pushCallFrame(InterpretedFunction function, {SAstNode? initialNode}) {
    // Hot path: record only references. The name and URI are derived when a
    // trace is rendered (see [InterpretedCallFrame]).
    guestFrames.add(
      InterpretedCallFrame(
        function: function,
        libraryUri: moduleContext.currentLibrary,
        currentNode: initialNode ?? function.currentCode.body,
      ),
    );
  }

  /// Pops the topmost call frame from the guest call stack.
  void popCallFrame() {
    if (guestFrames.isNotEmpty) {
      guestFrames.removeLast();
    }
  }

  /// Sets the currently executing AST node for the active call frame.
  void setCurrentNode(SAstNode node) {
    currentNode = node;
    if (guestFrames.isNotEmpty) {
      guestFrames.last.currentNode = node;
    }
  }

  /// Formats the current guest stack trace into a standard Dart stack trace string.
  String formatGuestStackTrace([SAstNode? errorNode]) {
    final nodeForTop = errorNode ?? currentNode;
    if (guestFrames.isEmpty) {
      if (nodeForTop != null) {
        final uri = moduleContext.currentLibrary?.toString() ?? '<unknown>';
        final (line, col) = moduleContext.getLineAndColumn(
          uri,
          nodeForTop.offset,
        );
        final loc = line > 0
            ? '$uri:$line:$col'
            : '$uri:offset ${nodeForTop.offset}';
        return '#0      <top-level> ($loc)';
      }
      return '';
    }

    final lines = <String>[];
    for (var i = 0; i < guestFrames.length; i++) {
      final frame =
          guestFrames[guestFrames.length - 1 - i]; // Top of stack first
      final frameNode = (i == 0 && errorNode != null)
          ? errorNode
          : (frame.currentNode ?? currentNode);
      final offset = frameNode?.offset ?? 0;
      // Hoisted: both are derived getters, and the URI is read three times.
      final uri = frame.moduleUri;
      final (line, col) = offset > 0
          ? moduleContext.getLineAndColumn(uri, offset)
          : (0, 0);
      final loc = line > 0
          ? '$uri:$line:$col'
          : (offset > 0 ? '$uri:offset $offset' : uri);
      lines.add('#$i      ${frame.memberName} ($loc)');
    }
    return lines.join('\n');
  }

  /// The statement [visitLabeledStatement] is about to run, and the labels
  /// written on it. A loop or switch reads its labels from here once, on
  /// entry — see [_labelsOf] — so a label reaches the statement it is written
  /// on and nothing nested inside it.
  SAstNode? _labelledStatement;
  Set<String> _labelledStatementLabels = const {};

  /// The labels written on [statement]: empty unless it is the statement a
  /// [SLabeledStatement] is running right now. Read once, on entry — a nested
  /// labelled statement replaces the record while the body runs.
  Set<String> _labelsOf(SAstNode statement) =>
      identical(statement, _labelledStatement)
      ? _labelledStatementLabels
      : const {};

  /// For sync* generators: the list to collect yielded values into.
  /// When non-null, yield statements add directly to this list.
  List<Object?>? syncGeneratorValues;

  /// For lazy sync* generators: when true, yield throws SyncYieldSuspension
  /// to pause execution and bubble up through the call stack.
  bool isLazySyncGeneratorContext = false;

  /// Deferred initializers for class static fields.
  ///
  /// Populated during [visitClassDeclaration] when static-field evaluation
  /// is deferred so that forward references between classes resolve correctly
  /// (e.g. a static const list in class A that uses class B's const
  /// constructor, where B is declared after A in source order).
  ///
  /// Drained after all class/mixin declarations have been visited, by
  /// calling [runDeferredStaticInitializers].
  final List<void Function()> _pendingStaticInitializers = <void Function()>[];

  /// When true, [visitClassDeclaration] will enqueue its static-field
  /// initializer evaluation onto [_pendingStaticInitializers] instead of
  /// running it immediately. The top-level runner flips this on for the
  /// multi-class declaration pass and then drains the queue.
  bool deferStaticFieldInits = false;

  /// T3 (perf, plan_2 §6 / F4): canonicalization cache for `const` set/map
  /// literals. A const collection literal is a compile-time constant whose
  /// value is environment-independent and immutable, so re-visiting the same
  /// node must yield the identical canonical instance (matching real Dart's
  /// const canonicalization). Without this, every evaluation re-ran the full
  /// type-inference + element walk and allocated a fresh
  /// `UnmodifiableSetView` / `UnmodifiableMapView` — surfacing as the F4
  /// `UnmodifiableSetView.UnmodifiableSetView` constructor hotspot. The cache
  /// is keyed by AST node identity and is only populated for const literals;
  /// non-const literals must still allocate fresh each time. The returned
  /// views are unmodifiable, so sharing one instance across hits is safe.
  final Map<SSetOrMapLiteral, Object> _constCollectionCache =
      <SSetOrMapLiteral, Object>{};

  /// Canonicalization caches for `const` constructor calls, `const` list
  /// literals, and local `const` variable initializers.
  ///
  /// Scoped to this [InterpreterVisitor] instance (a fresh visitor is created
  /// on every hot reload, and [clearConstCaches] clears them on component
  /// reloads), so canonical `const` widgets (`const SizedBox(...)`,
  /// `const _SectionHeader(...)`, etc.) return `identical()` instances across
  /// rebuilds within a generation — letting `DartNativeReconciler` skip
  /// rebuilding their subtrees — while still rebuilding cleanly after hot reload.
  static final Object _kNotCacheable = Object();
  static final List<Object?> _kNotCacheableList = List<Object?>.unmodifiable(
    const <Object?>[],
  );
  final Map<SInstanceCreationExpression, Object?> _constInstanceCache =
      <SInstanceCreationExpression, Object?>{};
  final Map<String, List<InterpretedInstance>> _canonicalConstInstances = {};
  final Map<String, Map<int, List<InterpretedInstance>>>
  _canonicalConstInstancesByHash = {};
  final Set<String> _canonicalConstShapeReshaped = {};
  final Expando<Set<String>> _constShapeByInstance = Expando<Set<String>>(
    'd4rtConstShape',
  );
  final Map<String, List<List<Object?>>> _canonicalConstLists = {};
  final Map<String, List<Map<Object?, Object?>>> _canonicalConstMaps = {};
  final Map<String, List<Set<Object?>>> _canonicalConstSets = {};
  int _constContextDepth = 0;
  bool get isInConstContext => _constContextDepth > 0;

  static final Map<String, Symbol> _canonicalSymbols = <String, Symbol>{
    '': Symbol.empty,
    'unary-': Symbol.unaryMinus,
  };

  /// Returns a canonicalized [Symbol] for [name] so `#name` and
  /// `const Symbol(name)` preserve Dart `identical()` semantics.
  static Symbol canonicalSymbol(String name) =>
      _canonicalSymbols.putIfAbsent(name, () => Symbol(name));

  static final NativeFunction _nullToStringFn = NativeFunction(
    (_, pos, named, __) {
      if (pos.isNotEmpty || named.isNotEmpty) {
        throw D4rtNoSuchMethodError(
          "Too many arguments to 'Null.toString'.",
        );
      }
      return 'null';
    },
    arity: 0,
    name: 'toString',
  );

  static final NativeFunction _nullNoSuchMethodFn = NativeFunction(
    (_, pos, named, __) {
      if (pos.length != 1 || named.isNotEmpty || pos[0] is! Invocation) {
        throw D4rtNoSuchMethodError(
          "Invalid arguments to 'Null.noSuchMethod'.",
        );
      }
      return null.noSuchMethod(pos[0] as Invocation);
    },
    arity: 1,
    name: 'noSuchMethod',
  );

  Object? _getRecordMember(InterpretedRecord record, String memberName) {
    if (memberName == 'hashCode') return record.hashCode;
    if (memberName == 'runtimeType') {
      return environment.getRuntimeType(record) ?? record.runtimeType;
    }
    if (memberName == 'toString') {
      return NativeFunction(
        (_, pos, named, __) {
          if (pos.isNotEmpty || named.isNotEmpty) {
            throw D4rtNoSuchMethodError(
              "Too many arguments to 'Record.toString'.",
            );
          }
          return record.toString();
        },
        arity: 0,
        name: 'toString',
      );
    }
    // Check named fields first: a record can have a named field like `$5`
    // when it has fewer than 5 positional fields.
    if (record.namedFields.containsKey(memberName)) {
      return record.namedFields[memberName];
    }
    if (memberName.startsWith('\$') && memberName.length > 1) {
      final parsed = int.tryParse(memberName.substring(1));
      if (parsed != null && parsed >= 1) {
        final index = parsed - 1;
        if (index < record.positionalFields.length) {
          return record.positionalFields[index];
        }
      }
    }
    throw D4rtNoSuchMethodError(
      "Record has no field named '$memberName'.",
    );
  }

  Object? _invokeSuperIndexGet(BoundSuper targetValue, Object? indexValue) {
    final instance = targetValue.instance;
    final operatorMethod = _findConcreteSuperOperatorInChain(targetValue, '[]');
    if (operatorMethod != null) {
      try {
        return operatorMethod.bind(instance).call(this, [indexValue], const {});
      } on ReturnException catch (e) {
        return e.value;
      }
    }
    final superNsm = _findConcreteSuperMethodInChain(
      targetValue,
      'noSuchMethod',
    );
    if (superNsm != null) {
      final inv = Invocation.method(const Symbol('[]'), [indexValue]);
      try {
        return superNsm.bind(instance).call(this, [inv], const {});
      } on ReturnException catch (e) {
        return e.value;
      }
    }
    throw D4rtNoSuchMethodError(
      "Operator '[]' not found in superclass chain of '${instance.klass.name}'.",
    );
  }

  void _invokeSuperIndexSet(
    BoundSuper targetValue,
    Object? indexValue,
    Object? value,
  ) {
    final instance = targetValue.instance;
    final operatorMethod = _findConcreteSuperOperatorInChain(
      targetValue,
      '[]=',
    );
    if (operatorMethod != null) {
      try {
        operatorMethod.bind(instance).call(this, [indexValue, value], const {});
      } on ReturnException catch (_) {}
      return;
    }
    final superNsm = _findConcreteSuperMethodInChain(
      targetValue,
      'noSuchMethod',
    );
    if (superNsm != null) {
      final inv = Invocation.method(const Symbol('[]='), [indexValue, value]);
      try {
        superNsm.bind(instance).call(this, [inv], const {});
      } on ReturnException catch (_) {}
      return;
    }
    throw D4rtNoSuchMethodError(
      "Operator '[]=' not found in superclass chain of '${instance.klass.name}'.",
    );
  }

  (bool, Object?) _tryReadBoundSuperProperty(
    BoundSuper targetValue,
    String propertyName,
  ) {
    final instance = targetValue.instance;
    for (final currentClass in _superLookupChain(targetValue)) {
      if (_declaresLocalField(currentClass, propertyName)) {
        try {
          return (true, instance.getField(propertyName));
        } on RuntimeD4rtException {
          // Fall through to getter/method lookup.
        }
      }
      final getter = currentClass.getters[propertyName];
      if (getter != null && !getter.isAbstract) {
        try {
          return (true, getter.bind(instance).call(this, const [], const {}));
        } on ReturnException catch (e) {
          return (true, e.value);
        }
      }
      final method = currentClass.methods[propertyName];
      if (method != null && !method.isAbstract) {
        return (true, method.bind(instance));
      }
    }
    return (false, null);
  }

  (Object?, Object?) _stepBoundSuperProperty(
    BoundSuper targetValue,
    String propertyName,
    String operatorType,
  ) {
    final instance = targetValue.instance;
    final read = _tryReadBoundSuperProperty(targetValue, propertyName);
    final Object? currentValue;
    if (read.$1) {
      currentValue = read.$2;
    } else {
      final superNsm = _findConcreteSuperMethodInChain(
        targetValue,
        'noSuchMethod',
      );
      if (superNsm != null) {
        final inv = Invocation.getter(Symbol(propertyName));
        currentValue = superNsm.bind(instance).call(this, [inv], const {});
      } else {
        throw D4rtNoSuchMethodError(
          "Getter '$propertyName' not found in superclass chain of '${instance.klass.name}'.",
        );
      }
    }

    final newValue = computeCompoundValue(
      currentValue,
      1,
      operatorType == '++' ? '+=' : '-=',
    );

    var wrote = false;
    for (final currentClass in _superLookupChain(targetValue)) {
      final setter = currentClass.setters[propertyName];
      if (setter != null && !setter.isAbstract) {
        setter.bind(instance).call(this, [newValue], const {});
        wrote = true;
        break;
      }
      if (_declaresLocalField(currentClass, propertyName)) {
        instance.setField(propertyName, newValue);
        wrote = true;
        break;
      }
    }
    if (!wrote) {
      final superNsm = _findConcreteSuperMethodInChain(
        targetValue,
        'noSuchMethod',
      );
      if (superNsm != null) {
        final inv = Invocation.setter(Symbol('$propertyName='), newValue);
        superNsm.bind(instance).call(this, [inv], const {});
      } else {
        throw D4rtNoSuchMethodError(
          "Setter '$propertyName' not found in superclass chain of '${instance.klass.name}'.",
        );
      }
    }
    return (currentValue, newValue);
  }

  List<RuntimeType>? _contextTypeArgs;
  String? _contextTypeName;

  /// Returns and clears pending context type arguments when their arity
  /// matches [expectedCount].
  List<RuntimeType>? consumeContextTypeArgs(int expectedCount) {
    final args = _contextTypeArgs;
    _contextTypeArgs = null;
    _contextTypeName = null;
    if (args != null && args.length == expectedCount) return args;
    return null;
  }

  (List<RuntimeType>?, String?) saveAndClearContextTypeArgs() {
    final saved = (_contextTypeArgs, _contextTypeName);
    _contextTypeArgs = null;
    _contextTypeName = null;
    return saved;
  }

  void restoreContextTypeArgs((List<RuntimeType>?, String?) saved) {
    _contextTypeArgs = saved.$1;
    _contextTypeName = saved.$2;
  }

  /// Expands a named-type alias such as `typedef T<Y, X> = C<X, Y>;` or
  /// `typedef T = C<num>;` using [aliasArgs] (explicit or context-inferred),
  /// returning the target class's resolved type arguments.
  List<RuntimeType>? _expandTypeAliasArgs(
    STypedefDeclaration alias,
    List<RuntimeType>? aliasArgs,
    int targetParamCount,
  ) {
    final target = alias.type;
    if (target is! SNamedType) return aliasArgs;
    final targetArgNodes = target.typeArguments?.arguments;
    if (targetArgNodes == null || targetArgNodes.isEmpty) {
      return targetParamCount == 0 ? null : aliasArgs;
    }
    final aliasParams =
        alias.typeParameters?.typeParameters ?? const <STypeParameter>[];
    final subEnv = Environment(enclosing: environment);
    for (var i = 0; i < aliasParams.length; i++) {
      final pName = aliasParams[i].name?.name;
      if (pName == null || pName.isEmpty) continue;
      if (aliasArgs != null && i < aliasArgs.length) {
        subEnv.define(pName, aliasArgs[i]);
      } else if (aliasParams[i].bound != null) {
        try {
          subEnv.define(
            pName,
            _resolveTypeAnnotationWithEnvironment(
              aliasParams[i].bound!,
              subEnv,
            ),
          );
        } catch (_) {
          subEnv.define(pName, const NamedRuntimeType('dynamic'));
        }
      } else {
        subEnv.define(pName, const NamedRuntimeType('dynamic'));
      }
    }
    final expanded = <RuntimeType>[];
    for (final argNode in targetArgNodes) {
      try {
        expanded.add(
          _resolveTypeAnnotationWithEnvironment(
            argNode,
            subEnv,
            preserveTypeArguments: true,
          ),
        );
      } catch (_) {
        expanded.add(const NamedRuntimeType('dynamic'));
      }
    }
    if (expanded.length != targetParamCount) return null;
    return expanded;
  }

  /// Infers type-alias type arguments from runtime `Type` values passed as
  /// constructor arguments (e.g. `T(typeOf<List<num>>())` where
  /// `typedef T<X> = C<List<X>>`).
  Map<String, RuntimeType> _inferAliasArgsFromRuntimeArgs(
    STypedefDeclaration alias,
    List<Object?> positionalArgs,
    Map<String, Object?> namedArgs,
  ) {
    final bindings = <String, RuntimeType>{};
    final target = alias.type;
    if (target is! SNamedType) return bindings;
    final targetArgNodes = target.typeArguments?.arguments;
    final aliasParams =
        alias.typeParameters?.typeParameters ?? const <STypeParameter>[];
    if (targetArgNodes == null ||
        targetArgNodes.isEmpty ||
        aliasParams.isEmpty) {
      return bindings;
    }
    final aliasParamNames = <String>{
      for (final p in aliasParams)
        if (p.name?.name case final n?) n,
    };
    final hasStructure = targetArgNodes.any((node) {
      if (node is! SNamedType) return false;
      final args = node.typeArguments?.arguments;
      return !(aliasParamNames.contains(node.name?.name) &&
          (args == null || args.isEmpty));
    });
    if (!hasStructure) return bindings;

    bool matchNode(SAstNode node, RuntimeType rt) {
      if (node is! SNamedType) return true;
      final name = node.name?.name;
      final argNodes = node.typeArguments?.arguments;
      if (name != null &&
          node.importPrefix == null &&
          (argNodes == null || argNodes.isEmpty) &&
          aliasParamNames.contains(name)) {
        final existing = bindings[name];
        if (existing == null || existing == rt) {
          bindings[name] = rt;
          return true;
        }
        return false;
      }
      var targetRt = rt;
      while (targetRt is NullableRuntimeType) {
        targetRt = targetRt.inner;
      }
      if (argNodes != null &&
          argNodes.isNotEmpty &&
          targetRt is AppliedRuntimeType &&
          targetRt.typeArguments.length == argNodes.length) {
        for (var i = 0; i < argNodes.length; i++) {
          if (!matchNode(argNodes[i], targetRt.typeArguments[i])) return false;
        }
      }
      return true;
    }

    final candidates = <RuntimeType>[
      for (final v in positionalArgs)
        if (v is RuntimeType) v,
      for (final v in namedArgs.values)
        if (v is RuntimeType) v,
    ];
    for (final candidate in candidates) {
      final snapshot = Map<String, RuntimeType>.of(bindings);
      var ok = true;
      for (final node in targetArgNodes) {
        if (!matchNode(node, candidate)) {
          ok = false;
          break;
        }
      }
      if (!ok) {
        bindings
          ..clear()
          ..addAll(snapshot);
      }
    }
    return bindings;
  }

  List<RuntimeType>? _aliasArgsFromInferred(
    STypedefDeclaration alias,
    Map<String, RuntimeType> inferred,
  ) {
    final aliasParams =
        alias.typeParameters?.typeParameters ?? const <STypeParameter>[];
    if (aliasParams.isEmpty || inferred.isEmpty) return null;
    final result = <RuntimeType>[];
    for (final p in aliasParams) {
      final name = p.name?.name;
      final value = name == null ? null : inferred[name];
      if (value == null) return null;
      result.add(value);
    }
    return result;
  }

  final Map<SListLiteral, List<Object?>> _constListCache =
      <SListLiteral, List<Object?>>{};
  final Map<SVariableDeclaration, Object?> _constLocalCache =
      <SVariableDeclaration, Object?>{};

  /// Clears per-visitor `const` canonicalization caches.
  ///
  /// Deliberately a no-op for the structural canonical buckets AND the
  /// node-keyed caches: canonical `const` identity is a property of the
  /// values, not of the generation that produced them. The VM keeps
  /// `const Fruit('Pear')` identical across a hot reload whose class shape
  /// is unchanged — including when the referencing expression is suspended
  /// pre-reload code resuming afterwards — and mints a new canonical
  /// instance only when the shape (fields) actually changed. New-generation
  /// code brings new AST nodes, so stale node entries are simply never
  /// consulted again; the bucket search enforces the shape distinction
  /// ([_canonicalizeConstInstance] compares class and field-by-field with
  /// `identical()`, so a reloaded class that gained a field misses the old
  /// entry and creates a fresh canonical instance, while an unchanged
  /// class hits and returns the pre-reload object suspended code holds).
  /// A fresh visitor (new run / hot restart) starts with empty caches, as
  /// before.
  void clearConstCaches() {}

  /// True when [typeArgsNode] references no in-scope [TypeParameter].
  bool _hasTypeParameterInTypeArgs(STypeArgumentList? typeArgsNode) {
    if (typeArgsNode == null) return false;
    for (final arg in typeArgsNode.arguments) {
      if (arg is SNamedType) {
        final name = arg.name?.name;
        if (name != null) {
          final resolved = environment.lookup(name);
          if (resolved is TypeParameter) return true;
        }
        if (_hasTypeParameterInTypeArgs(arg.typeArguments)) return true;
      } else {
        // Conservatively bail on complex function/record type args.
        return true;
      }
    }
    return false;
  }

  /// Returns true if all arguments in [argumentList] are syntactically pure
  /// compile-time constant expressions (no local variables, parameters, `this`,
  /// instance fields, or non-const calls). Evaluated once per AST node.
  bool _areArgsPureConst(SArgumentList? argumentList) {
    if (argumentList == null) return true;
    for (final arg in argumentList.arguments) {
      final expr = arg is SNamedArgument ? arg.argumentExpression : arg;
      if (!_isPureConstExpression(expr, inConstContext: true)) return false;
    }
    return true;
  }

  bool _isPureConstExpression(SAstNode? node, {bool inConstContext = false}) {
    if (node == null) return true;
    if (node is SIntegerLiteral ||
        node is SDoubleLiteral ||
        node is SBooleanLiteral ||
        node is SSimpleStringLiteral ||
        node is SNullLiteral ||
        node is SSymbolLiteral) {
      return true;
    }
    if (node is SAdjacentStrings) {
      for (final s in node.strings) {
        if (!_isPureConstExpression(s, inConstContext: inConstContext)) {
          return false;
        }
      }
      return true;
    }
    if (node is SStringInterpolation) {
      for (final elem in node.elements) {
        if (elem is SInterpolationString) continue;
        if (elem is SInterpolationExpression) {
          if (!_isPureConstExpression(
            elem.expression,
            inConstContext: inConstContext,
          )) {
            return false;
          }
        } else {
          return false;
        }
      }
      return true;
    }
    if (node is SParenthesizedExpression) {
      return _isPureConstExpression(
        node.expression,
        inConstContext: inConstContext,
      );
    }
    if (node is SPrefixExpression) {
      return _isPureConstExpression(
        node.operand,
        inConstContext: inConstContext,
      );
    }
    if (node is SBinaryExpression) {
      return _isPureConstExpression(
            node.leftOperand,
            inConstContext: inConstContext,
          ) &&
          _isPureConstExpression(
            node.rightOperand,
            inConstContext: inConstContext,
          );
    }
    if (node is SConditionalExpression) {
      return _isPureConstExpression(
            node.condition,
            inConstContext: inConstContext,
          ) &&
          _isPureConstExpression(
            node.thenExpression,
            inConstContext: inConstContext,
          ) &&
          _isPureConstExpression(
            node.elseExpression,
            inConstContext: inConstContext,
          );
    }
    if (node is SInstanceCreationExpression) {
      if (!node.isConst && !inConstContext) return false;
      if (_hasTypeParameterInTypeArgs(
        node.constructorName?.type?.typeArguments,
      )) {
        return false;
      }
      return _areArgsPureConst(node.argumentList);
    }
    if (node is SMethodInvocation) {
      // Inside a `const` context, unresolved ASTs represent nested implicit-const
      // constructors (e.g. `EdgeInsets.all(6)` inside `const Padding(...)`) as
      // SMethodInvocation. Allow only if target (if any) is pure and args are pure.
      if (!inConstContext) return false;
      if (_hasTypeParameterInTypeArgs(node.typeArguments)) return false;
      if (node.target != null &&
          !_isPureConstExpression(node.target, inConstContext: true)) {
        return false;
      }
      return _areArgsPureConst(node.argumentList);
    }
    if (node is SListLiteral) {
      if (!node.isConst && !inConstContext) return false;
      if (_hasTypeParameterInTypeArgs(node.typeArguments)) return false;
      for (final elem in node.elements) {
        if (!_isPureConstExpression(elem, inConstContext: true)) return false;
      }
      return true;
    }
    if (node is SSetOrMapLiteral) {
      if (!node.isConst && !inConstContext) return false;
      if (_hasTypeParameterInTypeArgs(node.typeArguments)) return false;
      for (final elem in node.elements) {
        if (elem is SMapLiteralEntry) {
          if (!_isPureConstExpression(elem.key, inConstContext: true) ||
              !_isPureConstExpression(elem.value, inConstContext: true)) {
            return false;
          }
        } else if (!_isPureConstExpression(elem, inConstContext: true)) {
          return false;
        }
      }
      return true;
    }
    if (node is SSimpleIdentifier) {
      if (node.resolvedSlot != null) return false;
      return !environment.isPotentiallyMutableOrLocalBinding(node.name);
    }
    if (node is SPrefixedIdentifier) {
      final prefix = node.prefix;
      if (prefix == null) return false;
      if (prefix.resolvedSlot != null) return false;
      return !environment.isPotentiallyMutableOrLocalBinding(prefix.name);
    }
    if (node is SPropertyAccess) {
      return _isPureConstExpression(
        node.target,
        inConstContext: inConstContext,
      );
    }
    return false;
  }

  /// Run the static lexical resolver over [declarations] (perf plan_3 §9). The
  /// resolver writes slot coordinates directly onto the mirror
  /// [SSimpleIdentifier] nodes ([SSimpleIdentifier.resolvedSlot]) and slot
  /// carriers onto blocks/declarations, so they also survive serialization for
  /// the analyzer-free Flutter precompute target. Bundles produced via
  /// `tom_ast_generator` already carry these coordinates; this execute-time
  /// pass covers hand-built / deserialized units and is idempotent (it
  /// recomputes identical coordinates). S3c consumes [SSimpleIdentifier.resolvedSlot]
  /// directly on the read path in [visitSimpleIdentifier] (current-frame
  /// [Environment.getSlot]).
  void resolveStaticCoordinates(Iterable<SAstNode> declarations) {
    StaticResolver().resolve(declarations);
  }

  /// Execute and clear all pending static-field initializers. Intended to be
  /// called by the top-level runner after every class declaration has been
  /// visited, so that forward-referenced class constructors are available.
  void runDeferredStaticInitializers() {
    // Take a snapshot: running an initializer could transitively trigger
    // another deferred block to enqueue (unlikely but possible), so we loop.
    while (_pendingStaticInitializers.isNotEmpty) {
      final batch = List<void Function()>.from(_pendingStaticInitializers);
      _pendingStaticInitializers.clear();
      for (final init in batch) {
        init();
      }
    }
  }

  /// Whether assignments to typed local variables and instance fields enforce
  /// runtime downcast checks (throwing [D4rtTypeError] on mismatch).
  bool checkedImplicitDowncasts;

  InterpreterVisitor({
    required this.globalEnvironment,
    required this.moduleContext, // Accept ModuleContext in the constructor
    Uri? initialLibrary, // Optional URI for the initial source
    this.declarationRegistry,
    this.checkedImplicitDowncasts = true,
  }) : environment = globalEnvironment {
    if (initialLibrary != null) {
      // Sets the base URI in the ModuleContext for the initial source code.
      // This is crucial for resolving relative imports in this initial source code.
      moduleContext.currentLibrary = initialLibrary;
      if (Logger.isDebug) {
        Logger.debug(
          "[InterpreterVisitor] Initial source URI set in ModuleContext to: $initialLibrary",
        );
      }
    }
    // Initialize currentAsyncState if it's null and we are in an async context implicitly
    // This might be more complex depending on how top-level async calls are handled
  }

  /// Renders [typeNode] for assignment error messages instead of the default
  /// `Instance of 'SNamedType'`.
  String _formatTypeAnnotation(STypeAnnotation typeNode) {
    if (typeNode is SNamedType) {
      final prefix = typeNode.importPrefix?.name;
      final base = typeNode.name?.name ?? '?';
      final qualified = prefix != null ? '$prefix.$base' : base;
      final args = typeNode.typeArguments?.arguments;
      final withArgs = args != null && args.isNotEmpty
          ? '$qualified<${args.map(_formatTypeAnnotation).join(', ')}>'
          : qualified;
      return typeNode.isNullable ? '$withArgs?' : withArgs;
    }
    if (typeNode is SGenericFunctionType) {
      final tps = typeNode.typeParameters?.typeParameters ?? const [];
      final tpSpelling = tps.isEmpty
          ? ''
          : '<${tps.map((tp) {
              final name = tp.name?.name ?? '?';
              final bound = tp.bound;
              return bound == null
                  ? name
                  : '$name extends ${_formatTypeAnnotation(bound)}';
            }).join(', ')}>';
      final ret = typeNode.returnType == null
          ? 'dynamic'
          : _formatTypeAnnotation(typeNode.returnType!);
      final params = (typeNode.parameters?.parameters ?? const []).map((p) {
        final pType = p.type == null ? 'dynamic' : _formatTypeAnnotation(p.type!);
        final pName = p.name?.name;
        final base = pName == null ? pType : '$pType $pName';
        if (p.isNamed) {
          return p.isRequired ? 'required $base' : base;
        }
        if (p.isOptionalPositional) return '[$base]';
        return base;
      }).join(', ');
      final result = '$ret Function$tpSpelling($params)';
      return typeNode.isNullable ? '$result?' : result;
    }
    if (typeNode is SRecordTypeAnnotation) {
      final parts = <String>[
        for (final f in typeNode.positionalFields)
          f.type == null ? 'dynamic' : _formatTypeAnnotation(f.type!),
        for (final f in typeNode.namedFields)
          '${f.type == null ? 'dynamic' : _formatTypeAnnotation(f.type!)} ${f.name?.name ?? ''}',
      ];
      final result = '(${parts.join(', ')})';
      return typeNode.isNullable ? '$result?' : result;
    }
    return typeNode.runtimeType.toString();
  }

  /// [value]'s type spelled as the VM spells it in subtype error messages
  /// (`List<B>`, `(A) => bool`, `B`), recovering a collection's written type
  /// arguments from the record made at creation when the host collection
  /// itself is erased.
  String _vmValueTypeName(Object? value) {
    if (value == null) return 'Null';
    if (value is InterpretedFunction) return value.vmFunctionTypeName;
    if (value is InstantiatedCallable) {
      final target = value.target;
      if (target is InterpretedFunction) return target.vmFunctionTypeName;
    }
    final native = value is BridgedInstance ? value.nativeObject : value;
    if (native is List || native is Set || native is Map) {
      final written = WrittenCollectionType.of(native);
      if (written != null) {
        var cn = written.className;
        if (cn.startsWith('_')) cn = cn.substring(1);
        return '$cn<${written.typeArguments.map(vmRuntimeTypeName).join(', ')}>';
      }
      if (value is BridgedInstance && value.typeArguments.isNotEmpty) {
        return '${value.bridgedClass.name}<'
            '${value.typeArguments.map(vmRuntimeTypeName).join(', ')}>';
      }
    }
    final rt = environment.getRuntimeType(value);
    if (rt != null) return vmRuntimeTypeName(rt);
    if (value is InterpretedInstance) return value.klass.name;
    return value.runtimeType.toString();
  }

  /// The VM-style subtype error message for [value] read through a
  /// declaration of [typeNode] (resolved in [env]) after a hot reload
  /// changed that declaration — or null when [value] provably inhabits it.
  ///
  /// Conservative by design, matching the interpreter's other binding
  /// checks: an unresolvable declared type, a top type, or a value whose
  /// type cannot be determined never produces an error. Collections are
  /// checked against their WRITTEN type arguments when recorded (an empty
  /// `List<B>` is not a `List<A>` even though it holds no elements), and
  /// function types structurally (`(A) => bool` vs `(B) => bool`).
  String? typeMismatchForReloadedRead(
    STypeAnnotation typeNode,
    Object? value,
    Environment env,
  ) {
    final saved = environment;
    environment = env;
    try {
      final RuntimeType declared;
      try {
        declared = InterpretedFunction.resolveTypeAnnotationDynamic(
          typeNode,
          env,
          preserveTypeArguments: true,
        );
      } catch (_) {
        return null;
      }
      if (isTopTypeName(declared.name) || declared.name == 'void') {
        return null;
      }
      if (value == null) {
        if (typeNode.isNullable || declared is NullableRuntimeType) {
          return null;
        }
        return "type 'Null' is not a subtype of type "
            "'${vmRuntimeTypeName(declared)}'";
      }
      // Written collection arguments first: _valueHasType can only see
      // elements, and an empty List<B> would pass a List<A> check there.
      if (declared is AppliedRuntimeType &&
          (declared.baseType.name == 'List' ||
              declared.baseType.name == 'Set' ||
              declared.baseType.name == 'Map')) {
        final native = value is BridgedInstance ? value.nativeObject : value;
        if (native is List || native is Set || native is Map) {
          List<RuntimeType>? actualArgs;
          final written = WrittenCollectionType.of(native);
          if (written != null) {
            actualArgs = written.typeArguments;
          } else if (value is BridgedInstance &&
              value.typeArguments.isNotEmpty) {
            actualArgs = value.typeArguments;
          } else {
            actualArgs = env.appliedRuntimeTypeOf(value)?.typeArguments;
          }
          if (actualArgs != null &&
              actualArgs.length == declared.typeArguments.length) {
            for (var i = 0; i < actualArgs.length; i++) {
              if (!writtenTypeArgumentIsSubtype(
                actualArgs[i],
                declared.typeArguments[i],
              )) {
                return "type '${_vmValueTypeName(value)}' is not a subtype "
                    "of type '${vmRuntimeTypeName(declared)}'";
              }
            }
          }
        }
      }
      bool ok;
      try {
        ok = _valueHasType(typeNode, value);
      } catch (_) {
        return null;
      }
      if (ok) return null;
      return "type '${_vmValueTypeName(value)}' is not a subtype of type "
          "'${vmRuntimeTypeName(declared)}'";
    } finally {
      environment = saved;
    }
  }

  /// A read-time checker for a [VariableCell] whose declared type may have
  /// been changed by a hot reload underneath a value stored by an earlier
  /// generation. Null when the declaration carries no type.
  Object? Function(Object?)? _makeReloadReadChecker(
    STypeAnnotation? typeNode,
    Environment env,
  ) {
    if (typeNode == null) return null;
    return (Object? value) {
      final message = typeMismatchForReloadedRead(typeNode, value, env);
      if (message != null) throw D4rtTypeError(message);
      return value;
    };
  }

  /// Checks [value] against [typeNode] when [checkedImplicitDowncasts] is
  /// enabled, throwing [D4rtTypeError] on mismatch. Uses primitive fast paths
  /// and delegates complex types (including [FunctionTypedefType] and
  /// [SGenericFunctionType]) to [_valueHasType].
  Object? checkAssignmentType(
    STypeAnnotation? typeNode,
    Object? value, {
    String? name,
  }) {
    if (!checkedImplicitDowncasts || typeNode == null) return value;
    if (typeNode is SNamedType && typeNode.importPrefix == null) {
      final typeName = typeNode.name?.name;
      if (typeName == 'dynamic' || typeName == 'void') return value;
      if (typeName == 'Object') {
        if (value == null && !typeNode.isNullable) {
          throw D4rtTypeError(
            "type 'Null' is not a subtype of type 'Object'${name != null ? " of '$name'" : ''}",
          );
        }
        return value;
      }
      final checkVal = value is BridgedInstance ? value.nativeObject : value;
      if (typeName == 'int') {
        if (checkVal is int || (value == null && typeNode.isNullable)) {
          return value;
        }
        throw D4rtTypeError(
          "type '${value.runtimeType}' is not a subtype of type 'int${typeNode.isNullable ? '?' : ''}'${name != null ? " of '$name'" : ''}",
        );
      }
      if (typeName == 'double') {
        if (checkVal is double || (value == null && typeNode.isNullable)) {
          return value;
        }
        if (checkVal is int) return checkVal.toDouble();
        throw D4rtTypeError(
          "type '${value.runtimeType}' is not a subtype of type 'double${typeNode.isNullable ? '?' : ''}'${name != null ? " of '$name'" : ''}",
        );
      }
      if (typeName == 'num') {
        if (checkVal is num || (value == null && typeNode.isNullable)) {
          return value;
        }
        throw D4rtTypeError(
          "type '${value.runtimeType}' is not a subtype of type 'num${typeNode.isNullable ? '?' : ''}'${name != null ? " of '$name'" : ''}",
        );
      }
      if (typeName == 'String') {
        if (checkVal is String || (value == null && typeNode.isNullable)) {
          return value;
        }
        throw D4rtTypeError(
          "type '${value.runtimeType}' is not a subtype of type 'String${typeNode.isNullable ? '?' : ''}'${name != null ? " of '$name'" : ''}",
        );
      }
      if (typeName == 'bool') {
        if (checkVal is bool || (value == null && typeNode.isNullable)) {
          return value;
        }
        throw D4rtTypeError(
          "type '${value.runtimeType}' is not a subtype of type 'bool${typeNode.isNullable ? '?' : ''}'${name != null ? " of '$name'" : ''}",
        );
      }
      if (typeName == 'Type') {
        if (value is RuntimeType || value is Type) return value;
      }
    }
    if (value == null) {
      if (typeNode.isNullable || _valueHasType(typeNode, null)) return null;
      throw D4rtTypeError(
        "type 'Null' is not a subtype of type '${_formatTypeAnnotation(typeNode)}'${name != null ? " of '$name'" : ''}",
      );
    }
    if (value is Function) {
      try {
        RuntimeType resolvedType = _resolveTypeAnnotationWithEnvironment(
          typeNode,
          environment,
          preserveTypeArguments: true,
        );
        // Annotations like `VoidCallback?` resolve to a nullable wrapper;
        // unwrap it so function values still satisfy the structural/typedef
        // check below.
        while (resolvedType is NullableRuntimeType) {
          resolvedType = resolvedType.inner;
        }
        if (resolvedType is FunctionRuntimeType ||
            (resolvedType is BridgedClass &&
                resolvedType.nativeType == Function)) {
          return value;
        }
      } on D4rtException {
        // Unresolvable annotation: fall through to the regular subtype check.
      }
    }
    bool ok;
    try {
      ok = _valueHasType(typeNode, value);
    } on RuntimeD4rtException {
      return value;
    } on InternalInterpreterD4rtException {
      return value;
    }
    if (!ok) {
      if (value is GenericCallable && value.typeParameterNames.isNotEmpty) {
        final instantiated = _maybeInstantiateGenericCallable(typeNode, value);
        if (!identical(instantiated, value)) return instantiated;
      }
      if (value is InterpretedInstance) {
        final callMethod = value.klass.findInstanceMethod('call');
        if (callMethod != null &&
            (!callMethod.isAbstract ||
                value.klass.findInstanceMethod('noSuchMethod') != null)) {
          final tornOff = callMethod.bind(value);
          bool tornOk = false;
          try {
            tornOk = _valueHasType(typeNode, tornOff);
          } catch (_) {
            tornOk = false;
          }
          if (tornOk) return tornOff;
        }
      }
      throw D4rtTypeError(
        "type '${value.runtimeType}' is not a subtype of type '${_formatTypeAnnotation(typeNode)}'${name != null ? " of '$name'" : ''}",
      );
    }
    return value;
  }

  /// Unifies the type parameters of a generic function type [source] with a
  /// concrete target function type [target], collecting inferred bindings in
  /// [inferred].
  void _unifyFunctionTypeParameters(
    RuntimeType source,
    RuntimeType target,
    Set<String> params,
    Map<String, RuntimeType> inferred,
  ) {
    if (source is TypeParameter && params.contains(source.name)) {
      final existing = inferred[source.name];
      if (existing == null || existing.name == 'dynamic') {
        inferred[source.name] = target;
      }
      return;
    }
    if (source is NullableRuntimeType) {
      _unifyFunctionTypeParameters(
        source.inner,
        target is NullableRuntimeType ? target.inner : target,
        params,
        inferred,
      );
      return;
    }
    if (source is FutureOrRuntimeType) {
      _unifyFunctionTypeParameters(
        source.inner,
        target is FutureOrRuntimeType ? target.inner : target,
        params,
        inferred,
      );
      return;
    }
    if (source is AppliedRuntimeType && target is AppliedRuntimeType) {
      if (source.typeArguments.length == target.typeArguments.length) {
        for (var i = 0; i < source.typeArguments.length; i++) {
          _unifyFunctionTypeParameters(
            source.typeArguments[i],
            target.typeArguments[i],
            params,
            inferred,
          );
        }
      }
      return;
    }
    if (source is RecordRuntimeType && target is RecordRuntimeType) {
      final count = source.positionalFieldTypes.length <
              target.positionalFieldTypes.length
          ? source.positionalFieldTypes.length
          : target.positionalFieldTypes.length;
      for (var i = 0; i < count; i++) {
        _unifyFunctionTypeParameters(
          source.positionalFieldTypes[i],
          target.positionalFieldTypes[i],
          params,
          inferred,
        );
      }
      for (final entry in source.namedFieldTypes.entries) {
        final theirs = target.namedFieldTypes[entry.key];
        if (theirs != null) {
          _unifyFunctionTypeParameters(
            entry.value,
            theirs,
            params,
            inferred,
          );
        }
      }
      return;
    }
    if (source is FunctionRuntimeType && target is FunctionRuntimeType) {
      _unifyFunctionTypeParameters(
        source.returnType,
        target.returnType,
        params,
        inferred,
      );
      final posCount = source.positionalParameterTypes.length <
              target.positionalParameterTypes.length
          ? source.positionalParameterTypes.length
          : target.positionalParameterTypes.length;
      for (var i = 0; i < posCount; i++) {
        _unifyFunctionTypeParameters(
          target.positionalParameterTypes[i],
          source.positionalParameterTypes[i],
          params,
          inferred,
        );
      }
      final optCount = source.optionalPositionalParameterTypes.length <
              target.optionalPositionalParameterTypes.length
          ? source.optionalPositionalParameterTypes.length
          : target.optionalPositionalParameterTypes.length;
      for (var i = 0; i < optCount; i++) {
        _unifyFunctionTypeParameters(
          target.optionalPositionalParameterTypes[i],
          source.optionalPositionalParameterTypes[i],
          params,
          inferred,
        );
      }
      for (final entry in source.namedParameterTypes.entries) {
        final theirs = target.namedParameterTypes[entry.key];
        if (theirs != null) {
          _unifyFunctionTypeParameters(
            theirs,
            entry.value,
            params,
            inferred,
          );
        }
      }
    }
  }

  /// Implicitly instantiates a generic [InterpretedFunction] for a concrete
  /// non-generic [target] function type, inferring the type arguments from
  /// [target] (falling back to bounds / `dynamic`). Returns [fn] unchanged
  /// when no instantiation satisfies [target].
  Object? _instantiateGenericCallableForTarget(
    InterpretedFunction fn,
    RuntimeType target,
  ) {
    if (fn.typeParameterNames.isEmpty) return fn;
    var resolvedTarget = target;
    while (resolvedTarget is NullableRuntimeType) {
      resolvedTarget = resolvedTarget.inner;
    }
    if (resolvedTarget is! FunctionRuntimeType ||
        resolvedTarget.typeParameterCount != 0) {
      return fn;
    }
    final inferred = <String, RuntimeType>{};
    final source = fn.callableRuntimeType;
    if (source is FunctionRuntimeType) {
      _unifyFunctionTypeParameters(
        source,
        resolvedTarget,
        fn.typeParameterNames.toSet(),
        inferred,
      );
    }
    final typeArgs = <RuntimeType>[];
    for (final name in fn.typeParameterNames) {
      final bound = fn.typeParameterBounds[name];
      typeArgs.add(
        inferred[name] ?? bound ?? const NamedRuntimeType('dynamic'),
      );
    }
    final instantiated = InstantiatedCallable(fn, typeArgs);
    final instType = environment.getRuntimeType(instantiated);
    if (instType != null &&
        instType.isSubtypeOf(resolvedTarget, value: instantiated)) {
      return instantiated;
    }
    return fn;
  }

  /// Applies context-type coercions for a value targeted at a concrete
  /// [target] type: int-to-double widening, generic function instantiation,
  /// and implicit `.call` tear-off.
  Object? _coerceValueForTargetType(Object? value, RuntimeType? target) {
    if (target == null) return value;
    var unwrapped = target;
    while (unwrapped is NullableRuntimeType) {
      unwrapped = unwrapped.inner;
    }
    if (unwrapped.name == 'double' && value is int) {
      return value.toDouble();
    }
    if (value is InterpretedFunction && value.typeParameterNames.isNotEmpty) {
      value = _instantiateGenericCallableForTarget(value, unwrapped);
    }
    if (value is InterpretedInstance) {
      value = ResolvedBinding.implicitCallTearOff(
        environment,
        unwrapped,
        value,
      );
    }
    return value;
  }

  /// Implicitly instantiates a generic callable for a non-generic function
  /// target type (e.g. `Fun f = genericFn;`).
  Object? _maybeInstantiateGenericCallable(
    STypeAnnotation typeNode,
    GenericCallable fn,
  ) {
    if (fn.typeParameterNames.isEmpty) return fn;
    if (InterpretedFunction.isMarkedNoImplicitInstantiation(fn)) return fn;
    RuntimeType? target;
    try {
      target = _resolveTypeAnnotationWithEnvironment(
        typeNode,
        environment,
        preserveTypeArguments: true,
      );
    } catch (_) {
      return fn;
    }
    var resolved = target;
    while (resolved is NullableRuntimeType) {
      resolved = resolved.inner;
    }
    if (resolved is FunctionTypedefType) {
      final typedefType = resolved;
      try {
        resolved = typedefType.resolveWithArgs(
          const [],
          resolver: (node, env) => node == null
              ? const NamedRuntimeType('dynamic')
              : InterpretedFunction.resolveTypeAnnotationDynamic(
                  node,
                  env,
                  preserveTypeArguments: true,
                ),
        );
      } catch (_) {
        return fn;
      }
      while (resolved is NullableRuntimeType) {
        resolved = resolved.inner;
      }
    }
    if (resolved is FunctionRuntimeType || resolved is BridgedClass) {
      final instantiated = fn.tryInstantiateForTarget(resolved!);
      if (instantiated != null) {
        final instType = environment.getRuntimeType(instantiated);
        if (instType != null &&
            instType.isSubtypeOf(resolved, value: instantiated)) {
          return instantiated;
        }
      }
    }
    if (fn is InterpretedFunction) {
      return _instantiateGenericCallableForTarget(fn, target);
    }
    return fn;
  }

  @override
  Object? visitCompilationUnit(SCompilationUnit node) {
    // Restore simple sequential processing
    Object? lastValue;
    for (final declaration in node.declarations) {
      lastValue = declaration.accept<Object?>(this);
    }
    return lastValue;
  }

  /// S4 (perf, particle-field freeze §"Remaining work" step 1): per-`SBlock`
  /// cache of "does this block introduce any name bindings into its own
  /// scope?". A block that declares nothing (no local variables, functions,
  /// pattern declarations, or local type declarations) needs no child
  /// `Environment` of its own — its statements observe and mutate exactly the
  /// enclosing frame. Collapsing such a frame is sound under the slot runtime:
  /// a depth-0 slot read only ever targets a local from its *declaring* block's
  /// frame, and a declaring block always introduces a binding (hence is never
  /// collapsed); every cross-block read uses the depth-agnostic name walk,
  /// which tolerates a shorter scope chain. The scan runs once per block node
  /// and is cached on the node's identity.
  final Expando<bool> _blockIntroducesBindings = Expando<bool>();

  @override
  Object? visitBlock(SBlock node) {
    if (_blockNeedsOwnFrame(node)) {
      return executeBlock(node.statements, Environment(enclosing: environment));
    }
    // No bindings introduced: run statements directly in the current frame.
    // Passing `environment` makes executeBlock's save/restore a no-op.
    return executeBlock(node.statements, environment);
  }

  /// True when [node] declares at least one name in its own block scope and
  /// therefore requires a dedicated child [Environment]. Cached per node.
  bool _blockNeedsOwnFrame(SBlock node) {
    final cached = _blockIntroducesBindings[node];
    if (cached != null) return cached;
    final result = _statementsIntroduceBindings(node.statements);
    _blockIntroducesBindings[node] = result;
    return result;
  }

  /// True if any statement binds a name into the enclosing block scope.
  /// Mirrors the declaration kinds handled by [executeBlock]; unwraps
  /// [SLabeledStatement] so a labelled declaration still counts.
  bool _statementsIntroduceBindings(List<SAstNode> statements) {
    for (var statement in statements) {
      while (statement is SLabeledStatement && statement.statement != null) {
        statement = statement.statement!;
      }
      if (statement is SVariableDeclarationStatement ||
          statement is SFunctionDeclarationStatement ||
          statement is SPatternVariableDeclarationStatement ||
          statement is SClassDeclaration ||
          statement is SMixinDeclaration ||
          statement is SEnumDeclaration) {
        return true;
      }
    }
    return false;
  }

  Object? executeBlock(
    List<SAstNode> statements,
    Environment blockEnvironment,
  ) {
    final previousEnvironment = environment;
    Object? lastValue;
    try {
      environment = blockEnvironment;
      for (final statement in statements) {
        // Explicitly handle declarations within blocks
        if (statement is SFunctionDeclaration ||
            statement is SClassDeclaration ||
            statement is SMixinDeclaration ||
            statement is STopLevelVariableDeclaration || // Technically not a statement, but might appear?
            statement is SVariableDeclarationStatement) {
          // This is a proper statement
          lastValue = statement.accept<Object?>(this);
          // Check for suspension after declaration execution
          if (lastValue is AsyncSuspensionRequest) {
            return lastValue; // Propagate suspension
          }
          if (controlFlow != kFlowNormal) return null;
          lastValue = null; // Declarations don't produce a carry value
        } else {
          lastValue = statement.accept<Object?>(this);
          // if the execution of the statement returns an async suspension request,
          // we propagate it immediately upwards.
          if (lastValue is AsyncSuspensionRequest) {
            return lastValue;
          }
          if (controlFlow != kFlowNormal) return null;
        }
        // Handle ReturnException, BreakException, ContinueException if needed (propagate or consume)
        // This simple version just propagates them implicitly by not catching them here.
      }
    } finally {
      environment = previousEnvironment;
    }
    return lastValue;
  }

  /// Returns true if the given expression chain contains a null-aware
  /// selector (`?.`, `?[…]`) somewhere along the receiver path.
  ///
  /// Dart's null-shorting semantics terminate at the outermost selector of
  /// a chain that contains *any* `?.` or `?[…]`. Concretely, when the
  /// interpreter evaluates `a?.b.c.d`:
  ///   - the inner `a?.b` short-circuits to `null` when `a` is `null`,
  ///   - the outer `.c` and `.d` selectors are then *also* required to
  ///     yield `null` (rather than throw on `null.c`).
  ///
  /// Each [visitPropertyAccess]/[visitMethodInvocation]/[visitIndexExpression]
  /// only knows its own immediate operator. To honour null-shorting, we walk
  /// down the syntactic target chain looking for any `?.`/`?[…]`. The walk
  /// stops at parentheses and other expressions that terminate null-shorting
  /// (e.g. `(a?.b).c` does *not* short-circuit on the outer `.c`).
  bool _chainHasNullAwareSelector(SExpression? expr) {
    if (expr == null) return false;
    if (expr is SPropertyAccess) {
      if (expr.operator == '?.') return true;
      return _chainHasNullAwareSelector(expr.target);
    }
    if (expr is SMethodInvocation) {
      if (expr.operator == '?.') return true;
      return _chainHasNullAwareSelector(expr.target);
    }
    if (expr is SIndexExpression) {
      if (expr.isNullAware) return true;
      return _chainHasNullAwareSelector(expr.target);
    }
    if (expr is SPostfixExpression) {
      // Postfix `!` (null-assertion) does not terminate null-shorting at
      // the syntax level: `a?.b!.c` short-circuits when `a` is null,
      // because `!` is part of the same selector chain. Walk through.
      return _chainHasNullAwareSelector(expr.operand);
    }
    // SParenthesizedExpression, SSimpleIdentifier, literals, etc. all
    // terminate the chain — null-shorting cannot reach past them.
    return false;
  }

  @override
  Object? visitTopLevelVariableDeclaration(STopLevelVariableDeclaration node) {
    final registry = declarationRegistry;
    final moduleUri = moduleContext.currentLibrary?.toString() ?? '';
    final list = node.variables!;
    for (final variable in list.variables) {
      final varName = variable.name!.name;

      final initializerNode = variable.initializer;
      Object? runInitializer() {
        if (list.isConst) {
          _constContextDepth++;
          try {
            return ResolvedBinding.fieldValue(
              list.type,
              initializerNode?.accept<Object?>(this),
            );
          } finally {
            _constContextDepth--;
          }
        }
        return ResolvedBinding.fieldValue(
          list.type,
          initializerNode?.accept<Object?>(this),
        );
      }

      if (registry == null) {
        if (list.isLate && initializerNode == null) {
          // `late int v;` with no initializer: reading before assignment
          // must throw LateInitializationError, not yield null. (The
          // registry branch below gets this from the cell's
          // initialized/isLate flags; this branch defined a plain null.)
          environment.define(
            varName,
            LateVariable(varName, null, isFinal: list.isFinal),
          );
        } else if (initializerNode != null && !list.isConst) {
          final definingEnv = environment;
          environment.define(
            varName,
            LateVariable(varName, () {
              final savedEnv = environment;
              environment = definingEnv;
              try {
                return runInitializer();
              } finally {
                environment = savedEnv;
              }
            }, isFinal: list.isFinal),
          );
        } else if (!list.isConst) {
          final cell = VariableCell(
            varName,
            isFinal: list.isFinal,
            isConst: false,
            isLate: false,
            initialized: true,
          );
          environment.defineCell(varName, cell);
        } else {
          environment.define(varName, runInitializer());
        }
        continue;
      }

      // Phase 3: the binding lives in a stable cell, so a reload keeps the
      // running program's value unless the initializer itself changed (the
      // Dart VM hot-reload rule). `late` defers the initializer to the first
      // read; `final`/`const` are enforced by the cell.
      final key = DeclarationKey(moduleUri, varName, 'variable');
      final existing = registry.variableCellFor(key);
      if (existing == null) {
        final cell = VariableCell(
          varName,
          initializer: initializerNode == null ? null : runInitializer,
          initializerNode: initializerNode,
          isFinal: list.isFinal,
          isConst: list.isConst,
          isLate: list.isLate,
          initialized: initializerNode == null && !list.isLate,
        );
        registry.registerVariable(key, cell);
        // Install BEFORE running the initializer so a self-referential or
        // re-entrant read observes the cell, never a half-built raw binding.
        environment.defineCell(varName, cell);
        if (initializerNode != null && !list.isLate) {
          cell.setFromInitializer(runInitializer());
        }
        continue;
      }
      // Reload: adopt the new generation's initializer, then decide whether the
      // stored value survives.
      final cell = existing;
      environment.defineCell(varName, cell);
      // The new generation's declared type now governs reads of the kept
      // value: install the read-time check so a value stored under the old
      // type that no longer inhabits the new one throws on read, as the VM's
      // typed load does.
      final readTypeCheck = _makeReloadReadChecker(list.type, environment);
      if (list.isLate) {
        registry.adoptLateInitializer(
          key,
          runInitializer,
          initializerNode,
          readTypeCheck: readTypeCheck,
        );
        continue;
      }
      final kept = registry.adoptVariableInitializer(
        key,
        runInitializer,
        initializerNode,
        readTypeCheck: readTypeCheck,
      );
      if (kept) continue;
      registry.setVariableFromInitializer(key, runInitializer());
    }
    return null;
  }

  @override
  Object? visitPatternVariableDeclarationStatement(
    SPatternVariableDeclarationStatement node,
  ) {
    final patternDecl = node.declaration;
    final pattern = patternDecl.pattern;
    final initializer = patternDecl.expression;

    // Evaluate the right-hand side value, propagating object-pattern type
    // arguments as context type args (e.g. `var Box<IntFn>(value: e) = Box(C())`).
    final savedCtx = saveAndClearContextTypeArgs();
    if (pattern is SObjectPattern) {
      final typeArgNodes = pattern.type?.typeArguments?.arguments;
      if (typeArgNodes != null && typeArgNodes.isNotEmpty) {
        try {
          _contextTypeArgs = [
            for (final a in typeArgNodes)
              _resolveTypeAnnotationWithEnvironment(
                a,
                environment,
                preserveTypeArguments: true,
              ),
          ];
          _contextTypeName = pattern.type?.name?.name;
        } catch (_) {}
      }
    }
    final Object? rhsValue;
    try {
      rhsValue = initializer.accept<Object?>(this);
    } finally {
      restoreContextTypeArgs(savedCtx);
    }

    // Match and bind the pattern to the value
    try {
      _matchAndBind(pattern, rhsValue, environment, irrefutable: true);
    } on PatternMatchD4rtException catch (e) {
      // Convert pattern match failures to standard RuntimeError for now
      throw RuntimeD4rtException("Pattern match failed: ${e.message}");
    } catch (e, s) {
      // Add stack trace capture
      Logger.error(
        "during pattern binding: $e\nStack trace:\n$s",
      ); // Display the stack trace
      // Catch other potential errors during binding
      throw RuntimeD4rtException("Error during pattern binding: $e");
    }
    return null;
  }

  @override
  Object? visitVariableDeclarationStatement(
    SVariableDeclarationStatement node,
  ) {
    // Simply visit the declaration list. The list visitor handles definition.
    return node.variables!.accept<Object?>(this);
    // return null; // Statements usually return null unless they are Return/Throw/etc.
  }

  // Handles the list of variables in a single declaration statement.

  @override
  Object? visitExpressionStatement(SExpressionStatement node) {
    return node.expression!.accept<Object?>(this);
  }

  @override
  Object? visitAsExpression(SAsExpression node) {
    final value = node.expression!.accept<Object?>(this);
    if (value is AsyncSuspensionRequest) return value;
    final typeNode = node.type;
    if (typeNode is SNamedType) {
      final rawTypeName = typeNode.name!.name;
      // GEN-100c: Handle import-prefixed cast types (e.g., value as ui.Color)
      final typeName = typeNode.importPrefix != null
          ? '${typeNode.importPrefix!.name}.$rawTypeName'
          : rawTypeName;
      final isNullable = typeNode.isNullable;
      if (typeName == 'dynamic' || typeName == 'void') {
        if (value is Callable) {
          InterpretedFunction.markNoImplicitInstantiation(value);
        }
        return value;
      }
      if (isNullable && value == null) {
        return value; // Null is valid for any nullable type
      }
      // GEN-094: int→double promotion for `x as double` mirrors the
      // INTER-003 promotion already done by extractBridgedArg and
      // matches the semantics the analyzer applies to `<double>[0,
      // 25, 50]` literals — the D4rt interpreter stores those
      // elements as int, so `list[0] as double` would otherwise
      // fail even though the same cast succeeds in native Dart.
      if (typeName == 'double' && value is int) {
        return value.toDouble();
      }
      // C21: If the value is a native interface-proxy that wraps an
      // InterpretedInstance and the cast target names a class in the
      // wrapped instance's class chain, unwrap to the InterpretedInstance
      // so subsequent property/method access dispatches against the
      // scripted class (which knows about user-defined fields and
      // methods that the bridged proxy alone cannot serve).
      if (value is D4InterpretedProxy) {
        final inner = value.d4rtInstance;
        if (inner is InterpretedInstance &&
            _interpretedClassChainHasName(inner.klass, typeName)) {
          return inner;
        }
      }
    }

    try {
      if (_valueHasType(typeNode, value)) {
        return value;
      }
    } on InternalInterpreterD4rtException {
      // Unregistered/unbridged type name: still reject null for non-nullable
      // targets, otherwise stay permissive for unbridged host types.
      if (value != null || (typeNode?.isNullable ?? false)) {
        return value;
      }
    }

    // GEN-094: Improve error message: toString()-based error was always
    // "Instance of 'SNamedType'" because SNamedType doesn't override
    // toString. Include the actual type name and value type so the
    // failure is actionable.
    final typeDesc = typeNode is SNamedType
        ? (typeNode.importPrefix != null
              ? '${typeNode.importPrefix!.name}.${typeNode.name?.name ?? '?'}'
              : typeNode.name?.name ?? '?')
        : typeNode.runtimeType.toString();
    final valueDesc = value?.runtimeType.toString() ?? 'Null';
    throw D4rtTypeError(
      "Cast failed with 'as' : value of type $valueDesc cannot be cast to $typeDesc",
    );
  }

  /// C21: Walk an [InterpretedClass]'s **interpreted** ancestor chain and
  /// return true if any class, mixin, or interface matches [typeName].
  ///
  /// Used by [visitAsExpression] to decide whether a `value as TypeName` cast
  /// against a [D4InterpretedProxy] should unwrap to the embedded
  /// [InterpretedInstance]. Only interpreted ancestors count — when [typeName]
  /// names a *bridged* ancestor (e.g. `RenderBox`), unwrapping would defeat
  /// the proxy's purpose of satisfying native `is`-checks and subsequent
  /// native API calls. The unwrap path exists to let scripts read
  /// user-defined fields after a downcast to a script class
  /// (`child.parentData! as _DefaultsParentData`); native casts must keep
  /// returning the proxy.
  bool _interpretedClassChainHasName(InterpretedClass? klass, String typeName) {
    if (klass == null) return false;
    final visited = <InterpretedClass>{};
    bool walk(InterpretedClass? c) {
      if (c == null || !visited.add(c)) return false;
      if (c.name == typeName) return true;
      if (walk(c.superclass)) return true;
      for (final m in c.mixins) {
        if (walk(m)) return true;
      }
      for (final i in c.interfaces) {
        if (walk(i)) return true;
      }
      return false;
    }

    return walk(klass);
  }

  @override
  Object? visitIntegerLiteral(SIntegerLiteral node) {
    return node.value;
  }

  @override
  Object? visitDoubleLiteral(SDoubleLiteral node) {
    return node.value;
  }

  @override
  Object? visitBooleanLiteral(SBooleanLiteral node) {
    return node.value;
  }

  @override
  Object? visitStringLiteral(SAstNode node) {
    if (node is SSimpleStringLiteral) {
      return node.value;
    } else if (node is SAdjacentStrings) {
      // Handle adjacent strings like 'Hello ' 'World!'
      final buffer = StringBuffer();
      for (final stringLiteral in node.strings) {
        if (stringLiteral is SSimpleStringLiteral) {
          buffer.write(stringLiteral.value);
        } else if (stringLiteral is SStringInterpolation) {
          // G-DOV-1/2 FIX: Handle SStringInterpolation children within SAdjacentStrings
          buffer.write(visitStringInterpolation(stringLiteral));
        } else {
          // Recursively handle nested adjacent strings or other string types
          final value = visitStringLiteral(stringLiteral);
          buffer.write(value.toString());
        }
      }
      return buffer.toString();
    }
    throw UnimplementedD4rtException(
      'Type de StringLiteral non géré: ${node.runtimeType}',
    );
  }

  @override
  Object? visitNullLiteral(SNullLiteral node) {
    return null;
  }

  @override
  Object? visitSymbolLiteral(SSymbolLiteral node) {
    // `#foo.bar.baz` is ONE library-qualified symbol named 'foo.bar.baz', not a
    // member access on `#foo`. `tom_ast_generator` already joins the analyzer's
    // component tokens with `.` into `SSymbolLiteral.value`, so this side just
    // reads the finished name. Operator symbols (`#+`, `#[]`) arrive as a single
    // component and need no special handling.
    //
    // A non-const `Symbol` is correct even though the literal is a compile-time
    // constant in real Dart: `Symbol` compares by name, so the value this builds
    // is `==` (and hash-equal) to the SDK's canonicalised `#foo`. That is what
    // lets a script mix `#foo` and `Symbol('foo')` freely, including as Map keys.
    return canonicalSymbol(node.value);
  }

  @override
  Object? visitSimpleIdentifier(SSimpleIdentifier node) {
    final name = node.name;

    if (Logger.isDebug) {
      Logger.debug(
        "[visitSimpleIdentifier] Looking for '$name'. Visitor env: ${environment.hashCode}",
      );
    }

    // Lexical search & Bridges.
    //
    // S3c (plan_3 §9.3 / §4.6): an eligible innermost-block local carries a
    // resolved slot directly on the node ([SSimpleIdentifier.resolvedSlot]);
    // read it straight from the current frame's slot array — one field read +
    // one list index, no name hashing and no chain walk (note-6 §10.4).
    // Eligibility (the resolver) guarantees the matching `defineSlot` ran in
    // this same frame before any read, and that the local is never assigned or
    // captured, so the slot is the sole live binding. Every other use (bridge
    // / prefixed / enum / non-local) carries no slot and takes the full
    // name-based [Environment.lookup] walk. The slot field also survives
    // serialization, so analyzer-free bundles take this fast path too.
    //
    // The lexical walk uses the NON-THROWING [Environment.lookup]: a miss here
    // is the COMMON case for an instance-member reference (a bare field/getter
    // that means `this.<name>`), so the old throwing `get()` turned every such
    // read into a thrown+caught `RuntimeD4rtException` with a captured stack
    // trace — thousands per second under an animation loop, dominating CPU and
    // allocation. A sentinel keeps the miss on the normal return path; we fall
    // through to the implicit-`this` lookup below without ever throwing.
    Object? value;
    final bool foundLexically;
    Object? seenThis;
    final slot = node.resolvedSlot;
    if (slot != null) {
      value = environment.getSlot(slot);
      foundLexically = true;
    } else {
      // Inside an extension member, a bare identifier that names one of
      // the extension's own members resolves to it ahead of the enclosing
      // scope (locals/parameters still win) - and ahead of the instance's
      // members, which a naked identifier only reaches when the extension
      // does not declare the name.
      final ownExtension = executingExtension;
      if (ownExtension != null && !_hasLocalAboveExtensionEnv(name)) {
        final thisValue = environment.lookup('this');
        final member = ownExtension.findMember(name);
        if (member is ExtensionMemberCallable) {
          if (member.isGetter) {
            try {
              return member.call(this, [thisValue], const {});
            } on ReturnException catch (e) {
              return e.value;
            }
          }
          if (!member.isSetter && !member.isOperator) {
            return BoundExtensionCallable(thisValue, member);
          }
        } else {
          final staticGetter = ownExtension.findStaticGetter(name);
          if (staticGetter != null) {
            return staticGetter.call(this, const [], const {});
          }
          final staticMethod = ownExtension.findStaticMethod(name);
          if (staticMethod != null) return staticMethod;
          if (ownExtension.staticFields.containsKey(name)) {
            return ownExtension.getStaticField(name);
          }
        }
      }
      final ownerType = currentFunction?.ownerType;
      final looked = environment.lookupForIdentifier(
        name,
        skipImplicitThis: ownExtension != null,
        lexicalOwnerClass: ownerType is InterpretedClass ? ownerType : null,
      );
      seenThis = Environment.lastSeenThis;
      if (identical(looked, Environment.kImplicitThisHit)) {
        final instance = seenThis as InterpretedInstance;
        final member = instance.get(name, visitor: this);
        if (Logger.isDebug) {
          Logger.debug(
            "[visitSimpleIdentifier] Found '$name' via implicit InterpretedInstance 'this'. Member: ${member?.runtimeType}",
          );
        }
        return member;
      }
      foundLexically = !identical(looked, Environment.kNotFound);
      value = foundLexically ? looked : null;
    }

    if (foundLexically) {
      if (Logger.isDebug) {
        Logger.debug(
          "[visitSimpleIdentifier] Found '$name' via environment.lookup() -> ${value?.runtimeType}",
        );
      }

      // Handle late variables. `.value` triggers lazy initialization and may
      // throw LateInitializationError; per Plan H that must surface unwrapped
      // (native Dart semantics), so we let it propagate rather than fall through
      // to the implicit-'this' lookup that would rewrap it as "Undefined
      // variable".
      if (value is LateVariable) {
        if (Logger.isDebug) {
          Logger.debug(
            "[visitSimpleIdentifier] Accessing late variable '$name'",
          );
        }
        return value.value;
      }

      // A type parameter used as an expression is a reified `Type` value
      // (e.g. `T` in `Type f<T>() => T`). When no explicit type argument was
      // supplied the placeholder stands for its bound, or `dynamic` when
      // unbounded.
      if (value is TypeParameter) {
        final bound = value.bound;
        return bound ?? const NamedRuntimeType('dynamic');
      }

      // note-6 (§10.4): keep the resolved-read return path free of any String
      // `==`/hash — the `name` comparison only runs when debug logging is on, so
      // a production read is just the slot index + LateVariable check above.
      if (Logger.isDebug && name == 'initialValue') {
        Logger.debug(
          "[visitSimpleIdentifier] Returning '$name' = $value (from lexical/bridge)",
        );
      }
      // Top-level (library) getters are declared as `InterpretedFunction`s and
      // stored in the module environment; a read of the name must INVOKE the
      // getter, not hand back the function object. Instance/static getters are
      // already invoked by their member-lookup paths, so this only fires for
      // library-scope getters — the common `Color get kHomeBg => ...` pattern
      // that every DartNative UI app uses. Dart has no getter tear-off, so
      // invoking unconditionally is correct.
      if (value is LibraryProperty) {
        return value.getter?.call(this, const [], const {});
      }
      if (value is InterpretedFunction && value.isGetter) {
        return value.call(this, const [], const {});
      }
      return value;
    }

    if (name == 'FutureOr') {
      // `FutureOr` without type arguments denotes `FutureOr<dynamic>`, whose
      // normalized form is `dynamic`.
      return const NamedRuntimeType('dynamic');
    }

    if (Logger.isDebug) {
      Logger.debug(
        "[visitSimpleIdentifier] '$name' not found lexically or as bridge. Trying implicit 'this'.",
      );
    }

    // Implicit attempt via 'this' — already captured during lookupForIdentifier.
    final Object? thisInstance = seenThis;
    if (thisInstance == null) {
      // 'this' does not exist in the current environment.
      // Before giving up, try searching static methods in the current class if we're in a static context
      if (currentFunction != null &&
          currentFunction!.ownerType is InterpretedClass) {
        final ownerClass = currentFunction!.ownerType as InterpretedClass;
        if (Logger.isDebug) {
          Logger.debug(
            "[visitSimpleIdentifier] 'this' not found, but we're in class '${ownerClass.name}'. Checking static members for '$name'.",
          );
        }

        // Check static methods
        final staticMethod = ownerClass.findStaticMethod(name);
        if (staticMethod != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[visitSimpleIdentifier] Found static method '$name' in current class '${ownerClass.name}'.",
            );
          }
          return staticMethod;
        }

        // Check static getters
        final staticGetter = ownerClass.findStaticGetter(name);
        if (staticGetter != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[visitSimpleIdentifier] Found static getter '$name' in current class '${ownerClass.name}'.",
            );
          }
          return staticGetter;
        }

        // Check static fields
        try {
          final staticField = ownerClass.getStaticField(name);
          if (Logger.isDebug) {
            Logger.debug(
              "[visitSimpleIdentifier] Found static field '$name' in current class '${ownerClass.name}'.",
            );
          }
          return staticField;
        } on RuntimeD4rtException {
          // Static field not found, continue to final error
        }
      }

      // This is the end of the search, the identifier is undefined.
      throw undefinedNameError(name);
    }

    // 'this' was found, now we try to access the member.
    try {
      if (thisInstance is InterpretedInstance) {
        // Access the property on 'this'
        final member = thisInstance.get(name, visitor: this);
        if (Logger.isDebug) {
          Logger.debug(
            "[visitSimpleIdentifier] Found '$name' via implicit InterpretedInstance 'this'. Member: ${member?.runtimeType}",
          );
        }
        return member; // Return the field value or bound function (getter/method)
      } else if (thisInstance is InterpretedRecord) {
        return _getRecordMember(thisInstance, name);
      } else if (toBridgedInstance(thisInstance).$2) {
        final bridgedInstance = toBridgedInstance(thisInstance).$1!;

        if (Logger.isDebug) {
          Logger.debug(
            "[visitSimpleIdentifier] Trying implicit 'this' access on BridgedInstance (${bridgedInstance.bridgedClass.name}) for member '$name'.",
          );
        }
        // Check instance getter FIRST
        final getterAdapter = bridgedInstance.bridgedClass
            .findInstanceGetterAdapter(name);
        if (getterAdapter != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[visitSimpleIdentifier] Found BRIDGED GETTER '$name' via implicit 'this'. Calling adapter...",
            );
          }
          final getterResult = getterAdapter(
            this,
            bridgedInstance.nativeObject,
          );
          if (name == 'initialValue') {
            if (Logger.isDebug) {
              Logger.debug(
                "[visitSimpleIdentifier] Returning '$name' = $getterResult (from BridgedInstance getter this)",
              );
            }
          }
          return getterResult;
        }
        if (Logger.isDebug) {
          Logger.debug(
            "[visitSimpleIdentifier]   Bridged getter '$name' not found. Checking for method...",
          );
        }
        // Then check instance method
        final methodAdapter = bridgedInstance.bridgedClass
            .findInstanceMethodAdapter(name);
        if (methodAdapter != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[visitSimpleIdentifier] Found BRIDGED METHOD '$name' via implicit 'this'. Binding...",
            );
          }
          // Return a callable bound to the instance

          final boundCallable = BridgedMethodCallable(
            bridgedInstance,
            methodAdapter,
            name,
          );
          if (name == 'initialValue') {
            if (Logger.isDebug) {
              Logger.debug(
                "[visitSimpleIdentifier] Returning '$name' = $boundCallable (bound method from BridgedInstance this)",
              );
            }
          }
          return boundCallable;
        }
        if (Logger.isDebug) {
          Logger.debug(
            "[visitSimpleIdentifier]   Bridged method '$name' not found either.",
          );
        }
        // Cluster-12 (priority 3): Walk the registered supertype chain when
        // the leaf bridge has no matching getter/method. See
        // [InterpreterVisitorExtension.lookupOnBridgedSupertypes].
        final supertypeMatch = lookupOnBridgedSupertypes(bridgedInstance, name);
        if (supertypeMatch.$2) {
          if (Logger.isDebug) {
            Logger.debug(
              "[visitSimpleIdentifier]   Resolved '$name' via supertype walk on '${bridgedInstance.bridgedClass.name}'.",
            );
          }
          return supertypeMatch.$1;
        }
        // GEN-075: Fallback for universal Object properties
        switch (name) {
          case 'hashCode':
            return bridgedInstance.nativeObject.hashCode;
          case 'runtimeType':
            return bridgedInstance.nativeObject.runtimeType;
          case 'toString':
            return BridgedMethodCallable(
              bridgedInstance,
              (visitor, nativeObj, positionalArgs, namedArgs, typeArgs) =>
                  nativeObj.toString(),
              name,
            );
          default:
        }
        // If neither getter, method, nor Object property, error
        throw UndefinedMemberD4rtException(
          "Undefined property or method '$name' on bridged instance of "
          "'${bridgedInstance.bridgedClass.name}' accessed via implicit 'this'."
          "${unbridgedMemberSuffix(bridgedInstance.bridgedClass.name, name)}",
          memberName: name,
        );
      } // +++ NEW BLOCK +++
      else if (thisInstance is InterpretedEnumValue) {
        if (Logger.isDebug) {
          Logger.debug(
            "[visitSimpleIdentifier] Found '$name' via implicit InterpretedEnumValue 'this'.",
          );
        }
        // Delegate to the get method of the enum value, passing visitor
        // This will execute getters or return bound methods/fields.
        final enumMember = thisInstance.get(name, this);
        if (name == 'initialValue') {
          if (Logger.isDebug) {
            Logger.debug(
              "[visitSimpleIdentifier] Returning '$name' = $enumMember (from EnumValue this)",
            );
          }
        }
        return enumMember;
      } else if (thisInstance is InterpretedExtensionTypeInstance) {
        // DFUB4: bare member access inside an extension-type method body —
        // `formatted`, `isValid()` resolve against the bound `this` instance
        // (representation field, getter or method).
        if (Logger.isDebug) {
          Logger.debug(
            "[visitSimpleIdentifier] Found '$name' via implicit InterpretedExtensionTypeInstance 'this'.",
          );
        }
        return thisInstance.get(name, this);
      } else if (name == 'runtimeType') {
        if (thisInstance is InterpretedFunction) {
          return thisInstance.callableRuntimeType;
        }
        return environment.getRuntimeType(thisInstance) ??
            thisInstance.runtimeType;
      } else if (name == 'hashCode') {
        return thisInstance.hashCode;
      } else if (name == 'toString') {
        return NativeFunction(
          (_, args, _, _) => thisInstance.toString(),
          arity: 0,
          name: 'toString',
        );
      }
      throw RuntimeD4rtException(
        "Undefined variable: $name (this exists as native type ${thisInstance.runtimeType}",
      );
    } on RuntimeD4rtException catch (thisErr) {
      // Plan H: rethrow LateInitializationError directly (without wrapping
      // as "Undefined variable") so it surfaces to the framework error
      // reporter unwrapped — matches native Dart behaviour and gives
      // accurate diagnostics for "late variable accessed before assigned".
      if (thisErr is LateInitializationError) {
        rethrow;
      }
      // 'this' not found OR instance.get() failed. Only a genuinely absent
      // member is a candidate for extension-method resolution; anything that
      // went wrong *inside* a member that does exist has to propagate.
      if (thisErr is UndefinedMemberD4rtException &&
          thisErr.memberName == name) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SSimpleIdentifier] Direct access failed for '$name' via implicit 'this'. Trying extension lookup on ${thisInstance.runtimeType}.",
          );
        }
        // Check that 'this' exists before searching
        try {
          final extensionMember = environment.findExtensionMember(
            thisInstance,
            name,
          );

          if (extensionMember is ExtensionMemberCallable) {
            if (extensionMember.isGetter) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[SSimpleIdentifier] Found extension getter '$name' via implicit 'this'. Calling...",
                );
              }
              // Extension getters are called with the instance as the only positional argument
              final extensionPositionalArgs = [thisInstance];
              try {
                return extensionMember.call(
                  this,
                  extensionPositionalArgs,
                  {},
                );
              } on ReturnException catch (e) {
                return e.value;
              } catch (e) {
                throw RuntimeD4rtException(
                  "Error executing extension getter '$name' via implicit 'this': $e",
                );
              }
            } else if (!extensionMember.isOperator && !extensionMember.isSetter) {
              // Return the extension method itself (not bound)
              if (Logger.isDebug) {
                Logger.debug(
                  "[SSimpleIdentifier] Found extension method '$name' via implicit 'this'. Returning callable.",
                );
              }
              // Return a bound instance instead of the raw method.
              return BoundExtensionCallable(thisInstance, extensionMember);
            }
            // Operators/setters are generally not accessible directly via a simple identifier
          }
          // No suitable extension member found, fall through to final error
          if (Logger.isDebug) {
            Logger.debug(
              "[SSimpleIdentifier] No suitable extension member found for '$name' via implicit 'this'.",
            );
          }
        } on RuntimeD4rtException catch (findError) {
          // Error during extension lookup itself
          if (Logger.isDebug) {
            Logger.debug(
              "[SSimpleIdentifier] Error during extension lookup for '$name' via implicit 'this': ${findError.message}",
            );
          }
          // Fall through to final error
        }
      }
      // Relaunch the error if the member was not merely absent, or if
      // extension lookup failed.
      else if (thisErr.message.contains(
        "non implémenté pour BridgedInstance",
      )) {
        // Relaunch the specific BridgeInstance errors
        rethrow;
      }

      // Before final error, try static method lookup in enclosing class
      final enclosingClass = _findEnclosingClass();
      if (enclosingClass != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[visitSimpleIdentifier] Final attempt: checking static members for '$name' in enclosing class '${enclosingClass.name}'.",
          );
        }

        // Check static methods
        final staticMethod = enclosingClass.findStaticMethod(name);
        if (staticMethod != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[visitSimpleIdentifier] Found static method '$name' in enclosing class '${enclosingClass.name}' (final attempt).",
            );
          }
          return staticMethod;
        }

        // Check static getters
        final staticGetter = enclosingClass.findStaticGetter(name);
        if (staticGetter != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[visitSimpleIdentifier] Found static getter '$name' in enclosing class '${enclosingClass.name}' (final attempt).",
            );
          }
          return staticGetter;
        }

        // Check static fields
        try {
          final staticField = enclosingClass.getStaticField(name);
          if (Logger.isDebug) {
            Logger.debug(
              "[visitSimpleIdentifier] Found static field '$name' in enclosing class '${enclosingClass.name}' (final attempt).",
            );
          }
          return staticField;
        } on RuntimeD4rtException {
          // Static field not found, continue to final error
        }
      }

      // If the member was absent AND extension lookup failed, or if the initial
      // error was something else entirely, raise the final "Undefined variable"
      // error.
      throw rewrapPreservingMemberSignal(
        thisErr,
        "Undefined variable: $name (Original error: ${thisErr.message})",
      );
    }
  }

  @override
  Object? visitThisExpression(SThisExpression node) {
    try {
      return environment.get('this');
    } on RuntimeD4rtException {
      // This should ideally not happen if called within a valid method/constructor context
      throw RuntimeD4rtException(
        "Keyword 'this' used outside of an instance context.",
      );
    }
  }

  /// Helper method to find an enclosing class that might contain static members
  /// Searches through the environment chain and currentFunction hierarchy
  InterpretedClass? _findEnclosingClass() {
    // First, try the current function's owner
    if (currentFunction != null &&
        currentFunction!.ownerType is InterpretedClass) {
      return currentFunction!.ownerType as InterpretedClass;
    }

    // If that doesn't work, search the environment chain for class instances
    // This is a fallback approach - look for any classes defined in parent scopes
    Environment? current = environment;
    while (current != null) {
      for (final value in current.values.values) {
        if (value is InterpretedClass) {
          // Found a class in this environment - this might be our enclosing class
          // We need to check if we're inside a method of this class
          // This is a heuristic - in a proper implementation, we'd track the lexical scope better
          if (Logger.isDebug) {
            Logger.debug(
              "[_findEnclosingClass] Found class '${value.name}' in environment chain",
            );
          }
          return value;
        }
      }
      current = current.enclosing;
    }

    return null;
  }

  @override
  Object? visitPrefixedIdentifier(SPrefixedIdentifier node) {
    final prefixValue = node.prefix!.accept<Object?>(this);
    noteExtensionReceiver(prefixValue, node.prefix, node);
    if (prefixValue is AsyncSuspensionRequest) {
      // Propagate the suspension so that the state machine resumes this node after resolution
      return prefixValue;
    }
    final memberName = node.identifier!.name;

    // ghissues53: `E(x).p` - the extension's getter or tear-off.
    if (prefixValue is ExtensionOverrideValue) {
      return _overrideGet(prefixValue, memberName);
    }

    // ghissues70: the access's static fact names the extension Dart picked
    // by the receiver's static type - it wins over the receiver's own
    // (runtime) members, which a more-derived runtime type may shadow.
    if (_extensionFactOf(node) != null && prefixValue is! Environment) {
      final member = environment.findExtensionMember(prefixValue, memberName);
      if (member is ExtensionMemberCallable) {
        if (member.isGetter) {
          try {
            return member.call(this, [prefixValue], const {});
          } on ReturnException catch (e) {
            return e.value;
          }
        } else if (!member.isOperator && !member.isSetter) {
          return BoundExtensionCallable(prefixValue, member);
        }
      }
    }

    // Handle the case where the prefix is an environment (prefixed import)
    if (prefixValue is Environment) {
      if (Logger.isDebug) {
        Logger.debug(
          "[SPrefixedIdentifier] The prefix '${node.prefix.toString()}' resolved to an Environment. Searching for '$memberName' in this environment.",
        );
      }
      try {
        // The call to get() on the prefixed environment could return a function (which must be called if it's a getter)
        // or a direct value.
        final member = prefixValue.get(memberName);
        if (member is LibraryProperty) {
          final getter = member.getter;
          if (getter == null) {
            throw RuntimeD4rtException(
              "Prefixed property '$memberName' has no getter.",
            );
          }
          return getter.call(this, const [], const {});
        }
        // If it's an InterpretedFunction and a getter, it must be called.
        if (member is InterpretedFunction && member.isGetter) {
          if (Logger.isDebug) {
            Logger.debug(
              "[SPrefixedIdentifier] Member '$memberName' is a getter. Calling...",
            );
          }
          return member.call(
            this,
            [],
            {},
          ); // Call without 'this' because it's a prefixed import
        }
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier] Member '$memberName' found directly: $member",
          );
        }
        return member; // Return the value/function directly
      } on DeferredLibraryNotLoadedD4rtException {
        rethrow;
      } on RuntimeD4rtException catch (e) {
        throw RuntimeD4rtException(
          "Erreur lors de la récupération du membre '$memberName' de l'import préfixé '${node.prefix.toString()}': ${e.message}",
        );
      }
    }

    if (prefixValue is InterpretedClass) {
      // Static access: check field maps before calling getStaticField so
      // static method/getter accesses never throw a RuntimeD4rtException.
      if (prefixValue.staticCells.containsKey(memberName) ||
          prefixValue.staticFields.containsKey(memberName)) {
        return prefixValue.getStaticField(memberName);
      }
      InterpretedFunction? staticMember = prefixValue.findStaticGetter(
        memberName,
      );
      staticMember ??= prefixValue.findStaticMethod(memberName);
      if (staticMember != null) {
        if (staticMember.isGetter) {
          return staticMember.call(this, const [], const {});
        } else {
          return staticMember;
        }
      }
      try {
        return prefixValue.getStaticField(memberName);
      } on RuntimeD4rtException catch (_) {
        if (memberName == 'new') {
          final constructor = prefixValue.findConstructor('');
          if (constructor != null) return prefixValue;
          if (prefixValue.constructors.isEmpty) return prefixValue;
        }
        final namedConstructor = prefixValue.findConstructor(memberName);
        if (namedConstructor != null) {
          return _NamedConstructorTearOff(
            prefixValue,
            namedConstructor,
            memberName,
          );
        }
        if (memberName == 'hashCode') {
          return prefixValue.hashCode;
        }
        if (memberName == 'runtimeType') {
          return prefixValue.runtimeType;
        }
        throw RuntimeD4rtException(
          "Undefined static member '$memberName' on class '${prefixValue.name}'.",
        );
      }
    } else if (prefixValue is InterpretedEnum) {
      if (memberName == 'values') {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier] Accessing static getter 'values' on enum '${prefixValue.name}'.",
          );
        }
        return prefixValue.valuesList;
      }

      // Check enum values first
      final value = prefixValue.values[memberName];
      if (value != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier] Accessing enum value '$memberName' on enum '${prefixValue.name}'.",
          );
        }
        return value;
      }

      // Check static fields (cell-backed first — Phase 3c)
      if (prefixValue.hasStaticField(memberName)) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier] Accessing static field '$memberName' on enum '${prefixValue.name}'.",
          );
        }
        return prefixValue.getStaticFieldValue(memberName);
      }

      // Check static getters
      final staticGetter = prefixValue.staticGetters[memberName];
      if (staticGetter != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier] Calling static getter '$memberName' on enum '${prefixValue.name}'.",
          );
        }
        return staticGetter.call(this, [], {});
      }

      // Check static methods
      final staticMethod = prefixValue.staticMethods[memberName];
      if (staticMethod != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier] Accessing static method '$memberName' on enum '${prefixValue.name}'.",
          );
        }
        return staticMethod;
      }

      // Check mixins for static members (reverse order)
      for (final mixin in prefixValue.mixins.reversed) {
        // Check static fields
        try {
          final mixinStaticField = mixin.getStaticField(memberName);
          if (Logger.isDebug) {
            Logger.debug(
              "[SPrefixedIdentifier] Found static field '$memberName' from mixin '${mixin.name}' for enum '${prefixValue.name}'",
            );
          }
          return mixinStaticField;
        } on RuntimeD4rtException {
          // Continue to next check
        }

        // Check static getters
        final mixinStaticGetter = mixin.findStaticGetter(memberName);
        if (mixinStaticGetter != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[SPrefixedIdentifier] Found static getter '$memberName' from mixin '${mixin.name}' for enum '${prefixValue.name}'",
            );
          }
          return mixinStaticGetter.call(this, [], {});
        }

        // Check static methods
        final mixinStaticMethod = mixin.findStaticMethod(memberName);
        if (mixinStaticMethod != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[SPrefixedIdentifier] Found static method '$memberName' from mixin '${mixin.name}' for enum '${prefixValue.name}'",
            );
          }
          return mixinStaticMethod;
        }
      }

      // Not found
      throw RuntimeD4rtException(
        "Undefined static member '$memberName' on enum '${prefixValue.name}'. Available enum values: ${prefixValue.valueNames.join(', ')}",
      );
    } else if (prefixValue is BridgedClass) {
      final bridgedClass = prefixValue;
      if (Logger.isDebug) {
        Logger.debug(
          "[SPrefixedIdentifier] Static access on BridgedClass: ${bridgedClass.name}.$memberName",
        );
      }
      final staticGetter = bridgedClass.findStaticGetterAdapter(memberName);
      if (staticGetter != null) {
        return wrapNativeReturnValue(staticGetter(this));
      }
      final staticMethod = bridgedClass.findStaticMethodAdapter(memberName);
      if (staticMethod != null) {
        // Return the static method as a callable value
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier] Returning bridged static method '$memberName' as value from '${bridgedClass.name}'.",
          );
        }
        return BridgedStaticMethodCallable(
          bridgedClass,
          staticMethod,
          memberName,
        );
      }
      // Constructor tear-off support for bridged classes:
      //   `EagerGestureRecognizer.new`            → unnamed-ctor tear-off
      //   `Foo.fromMap`                           → named-ctor tear-off
      // Mirrors the InterpretedClass branch above. Without this, scripts
      // using Dart 2.15+ tear-off syntax against a bridged class fail with
      // "Undefined static member 'new' on bridged class '...'".
      if (memberName == 'new') {
        final ctor = bridgedClass.findConstructorAdapter('');
        if (ctor != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[SPrefixedIdentifier] Returning bridged unnamed-constructor tear-off '${bridgedClass.name}.new'.",
            );
          }
          return _BridgedConstructorTearOff(bridgedClass, ctor, '');
        }
      }
      final namedCtor = bridgedClass.findConstructorAdapter(memberName);
      if (namedCtor != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier] Returning bridged named-constructor tear-off '${bridgedClass.name}.$memberName'.",
          );
        }
        return _BridgedConstructorTearOff(bridgedClass, namedCtor, memberName);
      }
      // Cluster C32: class-as-value (Type literal) semantics. A
      // PrefixedIdentifier like `slotType.hashCode` where `slotType` is
      // bound to a BridgedClass should dispatch
      // `Object.hashCode`/`Object.runtimeType` on the Type instance, not
      // look up a static member. Fall back before throwing.
      if (memberName == 'hashCode') {
        return bridgedClass.hashCode;
      }
      if (memberName == 'runtimeType') {
        return bridgedClass.runtimeType;
      }
      throw RuntimeD4rtException(
        "Undefined static member '$memberName' on bridged class '${bridgedClass.name}'.",
      );
    } else if (prefixValue is InterpretedExtensionType) {
      final extType = prefixValue;
      if (extType.staticFields.containsKey(memberName)) {
        return extType.getStaticField(memberName);
      }
      final staticGetter = extType.staticGetters[memberName];
      if (staticGetter != null) {
        return staticGetter.call(this, const [], const {});
      }
      final staticMethod = extType.staticMethods[memberName];
      if (staticMethod != null) {
        return staticMethod;
      }
      if (extType.constructors.containsKey(memberName) ||
          memberName == extType.primaryConstructorName ||
          (memberName == 'new' && extType.primaryConstructorName.isEmpty)) {
        return _ExtensionTypeCtorCallable(
          extType,
          memberName == 'new' ? '' : memberName,
        );
      }
      if (memberName == 'runtimeType') {
        return extType;
      }
      throw RuntimeD4rtException(
        "Undefined static member '$memberName' on extension type '${extType.name}'.",
      );
    } else if (prefixValue is InterpretedExtension) {
      // Handle static member access on extensions
      final extension = prefixValue;
      if (Logger.isDebug) {
        Logger.debug(
          "[SPrefixedIdentifier] Static access on Extension: ${extension.name ?? '<unnamed>'}.$memberName",
        );
      }

      // Check static field
      if (extension.staticFields.containsKey(memberName)) {
        return extension.staticFields[memberName];
      }

      // Check static getter
      final staticGetter = extension.findStaticGetter(memberName);
      if (staticGetter != null) {
        return staticGetter.call(this, [], {});
      }

      // Check static method
      final staticMethod = extension.findStaticMethod(memberName);
      if (staticMethod != null) {
        return staticMethod;
      }

      throw RuntimeD4rtException(
        "Undefined static member '$memberName' on extension '${extension.name ?? '<unnamed>'}'.",
      );
    } else if (prefixValue is InterpretedInstance) {
      try {
        final member = prefixValue.get(memberName, visitor: this);
        if (member is InterpretedFunction && member.isGetter) {
          return member.bind(prefixValue).call(this, [], {});
        } else {
          return member;
        }
      } on RuntimeD4rtException catch (e) {
        if (e is UndefinedMemberD4rtException && e.memberName == memberName) {
          final extensionMember = environment.findExtensionMember(
            prefixValue,
            memberName,
          );
          if (extensionMember is ExtensionMemberCallable) {
            if (extensionMember.isGetter) {
              return extensionMember.call(this, [prefixValue], {});
            } else if (!extensionMember.isOperator &&
                !extensionMember.isSetter) {
              return BoundExtensionCallable(prefixValue, extensionMember);
            }
          }
        }
        throw rewrapPreservingMemberSignal(
          e,
          "${e.message} (accessing property via SPrefixedIdentifier '$memberName')",
        );
      }
    } else if (prefixValue is InterpretedEnumValue) {
      if (memberName == 'index') {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier] Accessing getter 'index' on enum value '$prefixValue'.",
          );
        }
        return prefixValue.index;
      } else if (memberName == 'toString') {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier] Accessing method 'toString' on enum value '$prefixValue'. Returning callable.",
          );
        }
        // Return directly the string for simplicity in prefixed access?
        // No, return a callable function to be consistent with methods.
        return NativeFunction(
          (_, args, _, _) {
            if (args.isNotEmpty) {
              throw RuntimeD4rtException("toString() takes no arguments.");
            }
            return prefixValue.toString();
          },
          arity: 0,
          name: 'toString',
        );
      } else if (memberName == 'name') {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier] Explicitly accessing 'name' on enum value '$prefixValue'. Returning value.",
          );
        }
        return prefixValue.name; // Access directly the 'name' property
      } else {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier] Accessing member '$memberName' on enum value '$prefixValue'. Calling get()...",
          );
        }
        try {
          // Pass 'this' (the visitor) to allow getter execution if needed.
          return prefixValue.get(memberName, this);
        } on ReturnException catch (e) {
          // If get() executes a getter that throws ReturnException
          return e.value;
        } on RuntimeD4rtException catch (e) {
          // G-DOV2-7 FIX: Try extension lookup if direct access fails
          if (e is UndefinedMemberD4rtException && e.memberName == memberName) {
            if (Logger.isDebug) {
              Logger.debug(
                "[SPrefixedIdentifier] Direct access failed for '$memberName' on enum $prefixValue. Trying extension lookup...",
              );
            }
            final extensionMember = environment.findExtensionMember(
              prefixValue,
              memberName,
            );
            if (extensionMember is ExtensionMemberCallable) {
              if (extensionMember.isGetter) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[SPrefixedIdentifier] Found extension getter '$memberName' for enum. Calling...",
                  );
                }
                return extensionMember.call(this, [prefixValue], {});
              } else if (!extensionMember.isOperator &&
                  !extensionMember.isSetter) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[SPrefixedIdentifier] Found extension method '$memberName' for enum. Returning tear-off.",
                  );
                }
                return BoundExtensionCallable(prefixValue, extensionMember);
              }
            }
          }
          // Propagate error if extension lookup failed
          throw rewrapPreservingMemberSignal(
            e,
            "Error getting member '$memberName' from enum value '$prefixValue': ${e.message}",
          );
        } catch (e) {
          // Propagate other errors from get()
          throw RuntimeD4rtException(
            "Error getting member '$memberName' from enum value '$prefixValue': $e",
          );
        }
      }
    } else if (toBridgedInstance(prefixValue).$2) {
      final bridgedInstance = toBridgedInstance(prefixValue).$1!;
      // GEN-075: Check universal Object properties first
      switch (memberName) {
        case 'hashCode':
          return bridgedInstance.nativeObject.hashCode;
        case 'runtimeType':
          return bridgedInstance.nativeObject.runtimeType;
        default:
      }
      final getterAdapter = bridgedInstance.bridgedClass
          .findInstanceGetterAdapter(memberName);
      if (getterAdapter != null) {
        return getterAdapter(this, bridgedInstance.nativeObject);
      }
      final methodAdapter = bridgedInstance.bridgedClass
          .findInstanceMethodAdapter(memberName);
      if (methodAdapter != null) {
        // C20a fix: prefixed identifier `prefix.method` is a method tear-off
        // when not followed by an invocation. Return the callable rather than
        // invoking it with empty arguments. The previous `.call(this, [], {})`
        // crashed bridges that index `positionalArgs[0]` (e.g. Set.contains
        // used as `_kAllStates.where(states.contains)`), surfacing as
        // "Set.contains: Invalid value" RangeError.
        return BridgedMethodCallable(
          bridgedInstance,
          methodAdapter,
          memberName,
        );
      }

      // Cluster-12 (priority 3): Walk the registered supertype chain when
      // the leaf bridge has no matching getter/method. See
      // [InterpreterVisitorExtension.lookupOnBridgedSupertypes].
      final supertypeMatch = lookupOnBridgedSupertypes(
        bridgedInstance,
        memberName,
      );
      if (supertypeMatch.$2) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier]   Resolved '$memberName' via supertype walk on '${bridgedInstance.bridgedClass.name}'.",
          );
        }
        return supertypeMatch.$1;
      }

      // No adapter found, try extension methods/getters (unless the receiver's
      // static type is `dynamic` or a type parameter bounded by `dynamic`, in
      // which case Dart performs a dynamic dispatch with no implicit extension).
      if (!_isDynamicStaticReceiver(node.prefix)) {
        try {
          final extensionMember = environment.findExtensionMember(
            bridgedInstance,
            memberName,
          );
          if (extensionMember is ExtensionMemberCallable) {
            if (extensionMember.isGetter) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[SPrefixedIdentifier] Found extension getter '$memberName' for ${bridgedInstance.bridgedClass.name}. Calling...",
                );
              }
              final extensionArgs = <Object?>[bridgedInstance];
              return extensionMember.call(this, extensionArgs, {});
            } else if (!extensionMember.isOperator &&
                !extensionMember.isSetter) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[SPrefixedIdentifier] Found extension method '$memberName' for ${bridgedInstance.bridgedClass.name}. Returning callable.",
                );
              }
              return BoundExtensionCallable(bridgedInstance, extensionMember);
            }
          }
        } on RuntimeD4rtException catch (findError) {
          if (Logger.isDebug) {
            Logger.debug(
              "[SPrefixedIdentifier] Error finding extension '$memberName' for ${bridgedInstance.bridgedClass.name}: ${findError.message}",
            );
          }
        }
      }

      // RC-5: Enum property fallback — same as visitSPropertyAccess Fix I
      if (bridgedInstance.nativeObject is Enum) {
        final enumObj = bridgedInstance.nativeObject as Enum;
        switch (memberName) {
          case 'name':
            return enumObj.name;
          case 'index':
            return enumObj.index;
          case 'hashCode':
            return enumObj.hashCode;
          case 'runtimeType':
            return enumObj.runtimeType;
          case 'toString':
            return NativeFunction(
              (visitor, args, namedArgs, typeArgs) => enumObj.toString(),
              arity: 0,
              name: 'toString',
            );
        }
        // Cluster-26 (Key.label dispatch): If a custom getter was registered
        // on the BridgedEnumDefinition (e.g. KeyEventType.label), dispatch
        // through the BridgedEnumValue. Only entered for unknown properties
        // to keep built-in enum access on the fast path.
        // Walks the current scope chain (which extends from the per-module
        // env where bridges register the BridgedEnum). Falls back to the
        // global env for runners that pre-populate enums there.
        final bridgedEnumValue =
            environment.getBridgedEnumValue(enumObj) ??
            globalEnvironment.getBridgedEnumValue(enumObj);
        if (bridgedEnumValue != null) {
          try {
            return bridgedEnumValue.get(memberName);
          } on RuntimeD4rtException {
            // Fall through to the member-absent error below.
          }
        }
      }

      // D2: D4InterpretedProxy unwrap fallback (see visitSPropertyAccess).
      final nativeForUnwrap = bridgedInstance.nativeObject;
      if (nativeForUnwrap is D4InterpretedProxy) {
        final inner = nativeForUnwrap.d4rtInstance;
        if (inner is InterpretedInstance) {
          try {
            return inner.get(memberName, visitor: this);
          } catch (_) {
            // Fall through to the member-absent error below.
          }
        }
      }

      throw D4rtNoSuchMethodError(
        "Class '${bridgedInstance.bridgedClass.name}' has no instance getter "
        "'$memberName'."
        "${unbridgedMemberSuffix(bridgedInstance.bridgedClass.name, memberName)}",
      );
    } else if (prefixValue is InterpretedRecord) {
      return _getRecordMember(prefixValue, memberName);
    } else if (prefixValue is Record) {
      // E6: native Dart Record (e.g., produced by `Iterable.indexed` from
      // dart:core). Records do not implement reflection without
      // `dart:mirrors`, so we route positional access via `dynamic`
      // dispatch ($1..$9) and Object members directly.
      return _accessNativeRecordField(prefixValue, memberName);
    } else if (prefixValue is InterpretedExtensionTypeInstance) {
      // Lim-1 FIX: Handle property access on extension type instances
      final extensionInstance = prefixValue;
      if (Logger.isDebug) {
        Logger.debug(
          "[SPrefixedIdentifier] Access on InterpretedExtensionTypeInstance: .$memberName",
        );
      }

      // Check for Object methods first (hashCode, runtimeType, toString)
      switch (memberName) {
        case 'hashCode':
          return extensionInstance.representationValue.hashCode;
        case 'runtimeType':
          return extensionInstance.extensionType;
      }

      // Delegate to the extension type instance's get() method
      try {
        return extensionInstance.get(memberName, this);
      } on ReturnException catch (e) {
        // If get() executes a getter that throws ReturnException
        return e.value;
      } on RuntimeD4rtException {
        final ext = environment.findExtensionMember(
          extensionInstance,
          memberName,
        );
        if (ext is ExtensionMemberCallable) {
          if (ext.isGetter) {
            return ext.call(this, [extensionInstance], {});
          }
          return BoundExtensionCallable(extensionInstance, ext);
        }
        rethrow;
      }
    } else if (prefixValue is BridgedEnum) {
      if (Logger.isDebug) {
        Logger.debug(
          "[SPrefixedIdentifier] Accessing value on BridgedEnum: ${prefixValue.name}.$memberName",
        );
      }
      final enumValue = prefixValue.getValue(memberName);
      if (enumValue != null) {
        return enumValue; // Return the BridgedEnumValue
      } else {
        throw RuntimeD4rtException(
          "Undefined enum value '$memberName' on bridged enum '${prefixValue.name}'.",
        );
      }
    } else if (prefixValue is BridgedEnumValue) {
      final bridgedEnumValue = prefixValue;
      if (Logger.isDebug) {
        Logger.debug(
          "[SPrefixedIdentifier] Accessing property '$memberName' on BridgedEnumValue (within InterpretedEnumValue block): $bridgedEnumValue",
        );
      }
      try {
        // Use the get() method of BridgedEnumValue
        return bridgedEnumValue.get(memberName);
      } on ReturnException catch (e) {
        return e.value;
      } on RuntimeD4rtException {
        // Relaunch the RuntimeErrors directly
        rethrow;
      } catch (e, s) {
        // Catch other potential errors (ex: from the adapter)
        Logger.error(
          "[SPrefixedIdentifier] Native exception during bridged enum property get '$bridgedEnumValue.$memberName': $e\n$s",
        );
        throw RuntimeD4rtException(
          "Native error during bridged enum property get '$memberName' on $bridgedEnumValue: $e",
          originalException: e,
          originalStackTrace: s,
        );
      }
    } else if (prefixValue is Callable || prefixValue is Function) {
      // Handle property access on function types (InterpretedFunction, NativeFunction, etc.)
      if (Logger.isDebug) {
        Logger.debug("[SPrefixedIdentifier] Access on Callable: .$memberName");
      }
      switch (memberName) {
        case 'hashCode':
          return prefixValue.hashCode;
        case 'runtimeType':
          return environment.getRuntimeType(prefixValue) ??
              prefixValue.runtimeType;
        case 'toString':
          return NativeFunction(
            (_, args, _, _) {
              if (args.isNotEmpty) {
                throw RuntimeD4rtException("toString() takes no arguments.");
              }
              return prefixValue.toString();
            },
            arity: 0,
            name: 'toString',
          );
        case 'call':
          return prefixValue;
      }
      final extMember = _findExtensionMemberWithObjectFallback(
        prefixValue,
        memberName,
      );
      if (extMember is ExtensionMemberCallable) {
        if (extMember.isGetter) {
          return extMember.call(this, [prefixValue], const {});
        } else if (!extMember.isOperator && !extMember.isSetter) {
          return NativeFunction(
            (visitor, posArgs, namedArgs, typeArgs) => extMember.call(
              visitor,
              [prefixValue, ...posArgs],
              namedArgs,
              typeArgs,
            ),
            arity: extMember.arity > 0 ? extMember.arity - 1 : 0,
            name: memberName,
          );
        }
      }
      throw RuntimeD4rtException(
        "Cannot access property '$memberName' on function. Functions only support 'hashCode', 'runtimeType', 'toString', and 'call'.",
      );
    } else {
      try {
        final extensionMember = environment.findExtensionMember(
          prefixValue,
          memberName,
        );

        if (extensionMember is ExtensionMemberCallable) {
          // Handle extension getter call immediately
          if (extensionMember.isGetter) {
            if (Logger.isDebug) {
              Logger.debug(
                "[SPrefixedIdentifier] Found extension getter '$memberName' (fallback). Calling...",
              );
            }
            final extensionPositionalArgs = [
              prefixValue,
            ]; // Getter takes receiver
            return extensionMember.call(this, extensionPositionalArgs, {});
          } else if (!extensionMember.isOperator && !extensionMember.isSetter) {
            // Return extension method itself if it's not a getter/setter/operator
            if (Logger.isDebug) {
              Logger.debug(
                "[SPrefixedIdentifier] Found extension method '$memberName' (fallback). Returning callable.",
              );
            }
            return BoundExtensionCallable(prefixValue, extensionMember);
          }
          // If it's an operator or setter, we probably shouldn't reach here via SPrefixedIdentifier
          // Fall through to Stdlib if it wasn't a getter or regular method.
        }
        // If no suitable extension found, proceed to Stdlib call
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier] No suitable extension found for '$memberName' (fallback). Trying Stdlib...",
          );
        }
      } on RuntimeD4rtException catch (findError) {
        // If findExtensionMember itself threw (e.g., type not found), proceed to Stdlib
        if (Logger.isDebug) {
          Logger.debug(
            "[SPrefixedIdentifier] Error finding extension '$memberName' (fallback): ${findError.message}. Trying Stdlib...",
          );
        }
      }

      // Fix I: Generic Enum property getter — handles raw native enums
      // not wrapped in BridgedEnumValue (e.g., returned by bridge getters).
      // All Dart enums implement the Enum interface with .name and .index.
      if (prefixValue is Enum) {
        switch (memberName) {
          case 'name':
            return (prefixValue).name;
          case 'index':
            return (prefixValue).index;
          case 'hashCode':
            return prefixValue.hashCode;
          case 'runtimeType':
            return prefixValue.runtimeType;
          case 'toString':
            return NativeFunction(
              (_, args, _, _) => prefixValue.toString(),
              arity: 0,
              name: 'toString',
            );
        }
      }

      // GEN-C3c: Universal Object-member fallback for arbitrary native
      // targets reached via PrefixedIdentifier. Every Dart Object exposes
      // `toString`, `hashCode`, and `runtimeType`; these must always
      // resolve. Mirrors the BridgedInstance branch (GEN-075) above and
      // the same fallback in visitPropertyAccess.
      if (prefixValue == null) {
        switch (memberName) {
          case 'hashCode':
            return null.hashCode;
          case 'runtimeType':
            return Null;
          case 'toString':
            return _nullToStringFn;
          case 'noSuchMethod':
            return _nullNoSuchMethodFn;
        }
      } else {
        switch (memberName) {
          case 'hashCode':
            return prefixValue.hashCode;
          case 'runtimeType':
            return prefixValue.runtimeType;
          case 'toString':
            return NativeFunction(
              (_, args, _, _) => prefixValue.toString(),
              arity: 0,
              name: 'toString',
            );
        }
      }

      throw D4rtNoSuchMethodError(
        "Cannot access property '$memberName' on target of type ${prefixValue?.runtimeType}.",
      );
    }
  }

  @override
  Object? visitBinaryExpression(SBinaryExpression node) {
    final operator = node.operator;

    // Handle logical OR (||) with short-circuiting FIRST - don't evaluate right operand yet
    if (operator == '||') {
      final leftValue = node.leftOperand!.accept<Object?>(this);
      if (leftValue is AsyncSuspensionRequest) return leftValue;
      if (leftValue is! bool) {
        throw D4rtTypeError(
          "Left operand of '||' must be bool, got ${leftValue?.runtimeType}.",
        );
      }
      // If left is true, return true without evaluating right
      if (leftValue) return true;
      // Left is false, now evaluate right operand
      final rightValue = node.rightOperand!.accept<Object?>(this);
      if (rightValue is AsyncSuspensionRequest) return rightValue;
      if (rightValue is! bool) {
        throw D4rtTypeError(
          "Right operand of '||' must be bool, got ${rightValue?.runtimeType}.",
        );
      }
      return rightValue;
    }

    // Handle logical AND (&&) with short-circuiting SECOND - don't evaluate right operand yet
    if (operator == '&&') {
      final leftValue = node.leftOperand!.accept<Object?>(this);
      if (leftValue is AsyncSuspensionRequest) return leftValue;
      if (leftValue is! bool) {
        throw D4rtTypeError(
          "Left operand of '&&' must be bool, got ${leftValue?.runtimeType}.",
        );
      }
      // If left is false, return false without evaluating right
      if (!leftValue) return false;
      // Left is true, now evaluate right operand
      final rightValue = node.rightOperand!.accept<Object?>(this);
      if (rightValue is AsyncSuspensionRequest) return rightValue;
      if (rightValue is! bool) {
        throw D4rtTypeError(
          "Right operand of '&&' must be bool, got ${rightValue?.runtimeType}.",
        );
      }
      return rightValue;
    }

    // Handle null-coalescing (??) with short-circuiting - don't evaluate right operand yet
    if (operator == '??') {
      final leftValue = node.leftOperand!.accept<Object?>(this);
      if (leftValue is AsyncSuspensionRequest) return leftValue;
      // If left is not null, return it without evaluating right
      if (leftValue != null) return leftValue;
      // Left is null, evaluate right operand
      final rightValue = node.rightOperand!.accept<Object?>(this);
      if (rightValue is AsyncSuspensionRequest) return rightValue;
      return rightValue;
    }

    // For all other operators, evaluate both operands
    final leftOperandValue = node.leftOperand!.accept<Object?>(this);
    final rightOperandValue = node.rightOperand!.accept<Object?>(this);

    if (Logger.isDebug) {
      Logger.debug("[SBinaryExpression DEBUG] Operator: $operator");
      if (Logger.isDebug) {
        Logger.debug("  Left operand type: ${leftOperandValue?.runtimeType}");
      }
      if (Logger.isDebug) {
        Logger.debug("  Left operand value: $leftOperandValue");
      }
      if (Logger.isDebug) {
        Logger.debug("  Right operand type: ${rightOperandValue?.runtimeType}");
      }
      if (Logger.isDebug) {
        Logger.debug("  Right operand value: $rightOperandValue");
      }
    }

    if (leftOperandValue is AsyncSuspensionRequest) {
      return leftOperandValue;
    }
    if (rightOperandValue is AsyncSuspensionRequest) {
      return rightOperandValue;
    }

    // ghissues70: the operator's static fact names the extension Dart
    // picked by the left operand's static type - it wins over the runtime
    // type's own operators (an `Object`-typed int adds via the extension,
    // not `int.+`).
    if (_extensionFactOf(node) != null &&
        operator != '==' &&
        operator != '!=') {
      _noteOperatorReceiver(leftOperandValue, node.leftOperand, node);
      final extensionOperator = environment.findExtensionMember(
        leftOperandValue,
        operator,
      );
      if (extensionOperator is ExtensionMemberCallable &&
          extensionOperator.isOperator) {
        try {
          return extensionOperator.call(this, [
            leftOperandValue,
            rightOperandValue,
          ], const {});
        } on ReturnException catch (e) {
          return e.value;
        }
      }
    }

    // Perf (particle_field GC freeze): `num`/`String`/`bool` all have
    // direct-type stdlib bridges, so `toBridgedInstance` would mint a fresh
    // BridgedInstance for every arithmetic / comparison operand — millions of
    // throwaway wrappers per second in a physics+paint loop — only for the
    // value to be immediately unwrapped via `.nativeObject` (which equals the
    // primitive itself). Skip the wrap for these natively-handled value types:
    // numeric arithmetic is done inline below, and primitives never dispatch
    // through a bridged-operator adapter. `(null, false)` is identical in
    // effect to the wrapped-then-unwrapped result.
    final leftBridgedInstance =
        (leftOperandValue is num ||
            leftOperandValue is String ||
            leftOperandValue is bool)
        ? (null, false)
        : toBridgedInstance(leftOperandValue);
    // GEN-095 (D8f): an InterpretedFunction is a *function value*, not a
    // thunk. Auto-invoking it here corrupts equality / null-check semantics
    // for callbacks (e.g. `onTap == null` would invoke the closure with zero
    // args: a hot-reload loop of unexpected invocations and a wrong result).
    // Dart compares function objects by identity and NEVER invokes them, so
    // `==` / `!=` always pass the value through untouched. The zero-arg
    // auto-call below is kept ONLY for the remaining operators, preserving
    // the arithmetic-on-thunk leniency (e.g. a getter that yielded a
    // `() => 1` thunk) that existing guest code may rely on.
    final isEqualityOp = operator == '==' || operator == '!=';
    final left = leftBridgedInstance.$2
        ? leftBridgedInstance.$1!.nativeObject
        : (!isEqualityOp &&
              leftOperandValue is InterpretedFunction &&
              leftOperandValue.canCallWithoutArgs)
        ? leftOperandValue.call(this, [])
        : leftOperandValue;
    final rightBridgedInstance =
        (rightOperandValue is num ||
            rightOperandValue is String ||
            rightOperandValue is bool)
        ? (null, false)
        : toBridgedInstance(rightOperandValue);
    final right = rightBridgedInstance.$2
        ? rightBridgedInstance.$1!.nativeObject
        : (!isEqualityOp &&
              rightOperandValue is InterpretedFunction &&
              rightOperandValue.canCallWithoutArgs)
        ? rightOperandValue.call(this, [])
        : rightOperandValue;

    // Plan G: null-propagation for arithmetic and bitwise operators.
    //
    // In strict Dart, `null * x`, `x - null`, etc. throw `NoSuchMethodError`
    // (or a type-cast error inside a bridged adapter). The D4rt interpreter
    // is intentionally lenient for dynamic UI scripts that may sample
    // transient nulls — for example, an animated controller value read
    // before the bridged getter is ready, or a layout parameter that hasn't
    // been pumped yet — and returns `null` so the surrounding expression can
    // null-cascade rather than aborting the render pipeline mid-frame.
    //
    // Only arithmetic and bitwise operators participate; equality (`==`,
    // `!=`), comparison (`<`, `<=`, `>`, `>=`), and the short-circuit /
    // null-coalescing operators (`&&`, `||`, `??`) keep their normal
    // null-aware semantics. `+` is excluded because String concatenation
    // and other typed-`+` adapters expect to short-circuit on the dedicated
    // String/Bridged paths below.
    const nullPropagatingOps = <String>{
      '*',
      '/',
      '~/',
      '%',
      '-',
      '&',
      '|',
      '^',
      '<<',
      '>>',
      '>>>',
    };
    if (nullPropagatingOps.contains(operator) &&
        (left == null || right == null)) {
      return null;
    }

    if (left is num && right is num) {
      switch (operator) {
        case '+':
          return left + right;
        case '-':
          return left - right;
        case '*':
          return left * right;
        case '/':
          // `/` always produces a double, so a zero divisor is Infinity or
          // NaN rather than an error. Both operands are widened because
          // `int / int` is a double division too.
          return left.toDouble() / right.toDouble();
        case '>':
          return left > right;
        case '<':
          return left < right;
        case '>=':
          return left >= right;
        case '<=':
          return left <= right;
        // SCC30: deliberately NO zero-divisor guard on either operator.
        // `left` and `right` are native `num`s here, so these dispatch to the
        // SDK operators, which already raise
        // `IntegerDivisionByZeroException` — an `UnsupportedError` a script
        // can catch either by name or by supertype. A guard here can only
        // disagree with that: the previous one threw a `RuntimeD4rtException`
        // no `on` clause could name, and because `0.0 == 0` it also fired on
        // doubles, where `1.0 % 0.0` is NaN and `1.0 ~/ 0.0` is a different
        // SDK error entirely.
        case '%':
          return left % right;
        case '~/':
          return left ~/ right;
        case '==':
          return left == right;
        case '!=':
          return left != right;
        default:
          break;
      }
    }

    // Fast path for String / bool equality and String concatenation.
    // Dart forbids extensions from declaring `operator ==` or `!=`, and
    // `String + String` is built-in — skipping `findExtensionMember` here
    // avoids scanning every extension in scope on every string/bool compare.
    if (left is String && right is String) {
      if (operator == '==') return left == right;
      if (operator == '!=') return left != right;
      if (operator == '+') return left + right;
    } else if (left is bool && right is bool) {
      if (operator == '==') return left == right;
      if (operator == '!=') return left != right;
    } else if ((operator == '==' || operator == '!=') &&
        (leftOperandValue == null || rightOperandValue == null)) {
      final eq = leftOperandValue == null && rightOperandValue == null;
      return operator == '==' ? eq : !eq;
    }

    // Moved this block BEFORE standard ==, !=, <, <=, >, >= checks
    final operatorName = operator;

    // Check for class operator methods FIRST (before extensions and built-in operators)
    if (leftOperandValue is InterpretedInstance) {
      final operatorMethod = leftOperandValue.findOperator(operatorName);
      if (operatorMethod != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SBinaryExpression] Found class operator '$operatorName' on ${leftOperandValue.klass.name}. Calling...",
          );
        }
        try {
          return operatorMethod.bind(leftOperandValue).call(this, [
            rightOperandValue,
          ], {});
        } on ReturnException catch (e) {
          return e.value;
        } catch (e) {
          throw RuntimeD4rtException(
            "Error executing class operator '$operatorName': $e",
          );
        }
      }
    }

    if (leftOperandValue is BoundSuper) {
      final instance = leftOperandValue.instance;
      if (operatorName == '==' || operatorName == '!=') {
        if (rightOperandValue == null) {
          return operatorName == '!=';
        }
        InterpretedFunction? superEq;
        for (final cls in _superLookupChain(leftOperandValue)) {
          final op = cls.operators['=='];
          if (op != null && !op.isAbstract) {
            superEq = op;
            break;
          }
        }
        final bool eq;
        if (superEq != null) {
          final raw = superEq.bind(instance).call(this, [rightOperandValue], {});
          eq = raw == true;
        } else {
          eq = identical(instance, rightOperandValue);
        }
        return operatorName == '==' ? eq : !eq;
      }
      for (final cls in _superLookupChain(leftOperandValue)) {
        final op = cls.operators[operatorName];
        if (op != null && !op.isAbstract) {
          try {
            return op.bind(instance).call(this, [rightOperandValue], {});
          } on ReturnException catch (e) {
            return e.value;
          }
        }
      }
      final superNsm = _findConcreteSuperMethodInChain(
        leftOperandValue,
        'noSuchMethod',
      );
      if (superNsm != null) {
        final inv = Invocation.method(
          canonicalSymbol(operatorName),
          [rightOperandValue],
        );
        return superNsm.bind(instance).call(this, [inv], const {});
      }
      throw D4rtNoSuchMethodError(
        "Superclass of '${instance.klass.name}' has no operator '$operatorName'.",
      );
    }

    // DFUB9: dispatch a binary operator declared on an extension type before
    // the native comparison/arithmetic switch (operator methods are stored on
    // InterpretedExtensionType.methods keyed by the operator lexeme). This must
    // run early — comparison operators like `>` would otherwise reach
    // `left as dynamic > right` and throw NoSuchMethodError on the instance.
    if (leftOperandValue is InterpretedExtensionTypeInstance) {
      final operatorMethod =
          leftOperandValue.extensionType.methods[operatorName];
      if (operatorMethod != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SBinaryExpression] Found extension-type operator '$operatorName' on ${leftOperandValue.extensionType.name}. Calling...",
          );
        }
        try {
          return operatorMethod.bind(leftOperandValue).call(this, [
            rightOperandValue,
          ], {});
        } on ReturnException catch (e) {
          return e.value;
        } catch (e) {
          throw RuntimeD4rtException(
            "Error executing extension-type operator '$operatorName': $e",
          );
        }
      }
    }

    // Fix J: Intercept enum equality BEFORE toBridgedInstance wraps them incorrectly
    if ((operatorName == '==' || operatorName == '!=') &&
        (leftOperandValue is Enum ||
            leftOperandValue is BridgedEnumValue ||
            rightOperandValue is Enum ||
            rightOperandValue is BridgedEnumValue)) {
      // Unwrap BridgedEnumValue to native enum for comparison
      final leftNative = leftOperandValue is BridgedEnumValue
          ? leftOperandValue.nativeValue
          : leftOperandValue;
      final rightNative = rightOperandValue is BridgedEnumValue
          ? rightOperandValue.nativeValue
          : rightOperandValue;
      if (operatorName == '==') {
        return leftNative == rightNative;
      } else {
        return leftNative != rightNative;
      }
    }

    // A bare type parameter (`T` in `T == String`, as in dio's
    // `fetch<T>` response-type selection) evaluates to a [TypeParameter]
    // placeholder. The VM reifies it to its bound (`dynamic` when unbound),
    // so compare those meanings instead of letting the `Type` bridge cast
    // the placeholder and throw.
    if ((operatorName == '==' || operatorName == '!=') &&
        (leftOperandValue is TypeParameter ||
            rightOperandValue is TypeParameter)) {
      final leftName = _typeOperandName(leftOperandValue);
      final rightName = _typeOperandName(rightOperandValue);
      final equal =
          leftName != null && rightName != null && leftName == rightName;
      if (operatorName == '==') {
        return equal;
      } else {
        return !equal;
      }
    }

    // Check for bridged operator methods (e.g., +, -, *, /, etc. on BridgedInstance)
    // Reuse the wrappers already resolved above (leftBridgedInstance /
    // rightBridgedInstance): each `toBridgedInstance` call mints a fresh
    // BridgedInstance and re-runs the type-resolution walk, so re-calling here
    // would triple the per-operator bridged-wrapper churn that drives the
    // particle_field GC freeze.
    if (leftBridgedInstance.$2) {
      final bridgedInstance = leftBridgedInstance.$1!;
      final bridgedClass = bridgedInstance.bridgedClass;

      final methodAdapter = bridgedClass.findInstanceMethodAdapter(
        operatorName,
      );

      if (methodAdapter != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SBinaryExpression] Found bridged operator '$operatorName' for ${bridgedClass.name}. Calling adapter...",
          );
        }
        try {
          // Unwrap right operand if it's a BridgedInstance
          final rightArg = rightBridgedInstance.$2
              ? rightBridgedInstance.$1!.nativeObject
              : rightOperandValue;
          return methodAdapter(
            this,
            bridgedInstance.nativeObject,
            [rightArg],
            {},
            null,
          );
        } catch (e, s) {
          Logger.error(
            "[SBinaryExpression] Native exception during bridged operator '$operatorName' on ${bridgedClass.name}: $e\\n$s",
          );
          throw RuntimeD4rtException(
            "Native error during bridged operator '$operatorName' on ${bridgedClass.name}: $e",
            originalException: e,
            originalStackTrace: s,
          );
        }
      }
    }

    // Bridged enum operator methods (e.g. the `&`, `|`, `^` overloads Flutter's
    // `WidgetState` gains from the `WidgetStateOperators` mixin). `WidgetState`
    // is bridged as an enum whose definition carries operator adapters, so a
    // `WidgetState.hovered & ~WidgetState.disabled` expression has a
    // BridgedEnumValue left operand. Dispatch to the bridged operator adapter
    // before the built-in switch (which only knows int/BigInt) so these don't
    // fall through to "Unsupported binary operator".
    if (leftOperandValue is BridgedEnumValue &&
        leftOperandValue.hasMethod(operatorName)) {
      // Unwrap a BridgedEnumValue right operand to its native value so the
      // native operator receives the type it expects (e.g. a
      // WidgetStatesConstraint rather than the interpreter's wrapper).
      final rightArg = rightOperandValue is BridgedEnumValue
          ? rightOperandValue.nativeValue
          : rightOperandValue;
      return leftOperandValue.invoke(this, operatorName, [rightArg], {});
    }

    // Only try extension immediately for operators where standard checks might bypass it
    // (e.g., ==, !=, <, >, <=, >= which have generic fallbacks), unless the
    // runtime receiver natively implements that operator (static-fact
    // extension dispatch already ran above when the static type was a supertype).
    final bool hasNativeOp = switch (operatorName) {
      '&' || '|' || '^' => left is int || left is bool || left is BigInt,
      '<' || '<=' || '>' || '>=' => left is num || left is BigInt,
      _ => false,
    };
    final bool checkExtensionEarly =
        !hasNativeOp &&
        switch (operatorName) {
          '==' || '!=' || '<' || '<=' || '>' || '>=' || '|' || '&' || '^' =>
            true,
          _ => false,
        };

    if (checkExtensionEarly) {
      Callable? extensionOperator;
      try {
        _noteOperatorReceiver(leftOperandValue, node.leftOperand, node);
        extensionOperator = environment.findExtensionMember(
          leftOperandValue,
          operatorName,
        );
      } on RuntimeD4rtException catch (findError) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SBinaryExpression] No extension member '$operatorName' found (early check) for type ${leftOperandValue?.runtimeType}. Error: ${findError.message}",
          );
        }
      }
      if (extensionOperator is ExtensionMemberCallable &&
          extensionOperator.isOperator) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SBinaryExpression] Found extension operator '$operatorName' (early check) for type ${leftOperandValue?.runtimeType}. Calling...",
          );
        }
        final extensionPositionalArgs = [leftOperandValue, rightOperandValue];
        try {
          return extensionOperator.call(this, extensionPositionalArgs, {});
        } on ReturnException catch (e) {
          return e.value;
        } on RuntimeD4rtException {
          rethrow;
        } catch (e) {
          throw RuntimeD4rtException(
            "Error executing extension operator '$operatorName': $e",
          );
        }
      }
      if (Logger.isDebug) {
        Logger.debug(
          "[SBinaryExpression] No suitable extension operator '$operatorName' found (early check) for type ${leftOperandValue?.runtimeType}. Continuing...",
        );
      }
    }

    switch (operator) {
      case '+':
        if (left is String && right is String) return left + right;
        if (left is BigInt && right is BigInt) return left + right;
        if (left is Duration && right is Duration) return left + right;
        if (left is List && right is List) {
          // `List.+` demands `List<E>` for the *receiver's* element type, and
          // d4rt evaluates a list literal to `List<Object?>`. So on a
          // typed-data receiver `left + right` fails a container cast inside
          // the SDK even when every element is the right type — the failure is
          // about the list's type argument, not its contents. Concatenating
          // element-wise builds the result in the receiver's own element type
          // and still rejects an element that genuinely does not fit.
          final combined = left.toList();
          for (final element in right) {
            combined.add(element);
          }
          return combined;
        }
      case '-':
        if (left is BigInt && right is BigInt) return left - right;
        if (left is Duration && right is Duration) return left - right;
      case '*':
        if (left is String && right is int) return left * right;
        if (left is BigInt && right is BigInt) return left * right;
        if (left is Duration && right is num) return left * right;
      case '/':
        if (left is BigInt && right is BigInt) return left / right;
      case '~/':
        if (left is BigInt && right is BigInt) return left ~/ right;
        if (left is Duration && right is int) return left ~/ right;
      case '%':
        if (left is BigInt && right is BigInt) return left % right;
      case '==':
        // Special handling for BridgedEnumValue comparison
        if (leftOperandValue is BridgedEnumValue &&
            rightOperandValue is BridgedEnumValue) {
          final result = leftOperandValue == rightOperandValue;
          return result;
        }

        // Special handling for mixed native enum and BridgedEnumValue comparison
        if ((leftOperandValue is BridgedEnumValue &&
                rightOperandValue is Enum) ||
            (leftOperandValue is Enum &&
                rightOperandValue is BridgedEnumValue)) {
          // Convert both to their native enum values for comparison
          final leftNative = leftOperandValue is BridgedEnumValue
              ? leftOperandValue.nativeValue
              : leftOperandValue;
          final rightNative = rightOperandValue is BridgedEnumValue
              ? rightOperandValue.nativeValue
              : rightOperandValue;

          final result = leftNative == rightNative;
          return result;
        }

        // Special handling for Type vs BridgedClass comparison
        // (e.g., value.runtimeType == int)
        if (left is Type && right is BridgedClass) {
          return left == right.nativeType;
        }
        if (left is BridgedClass && right is Type) {
          return left.nativeType == right;
        }

        try {
          return left == right;
        } on UnimplementedError {
          try {
            final dynamic dl = left;
            final dynamic dr = right;
            if (dl.value != null && dr.value != null) {
              return dl.value == dr.value;
            }
          } catch (_) {}
          return identical(left, right);
        }
      case '!=':
        // Special handling for BridgedEnumValue comparison
        if (leftOperandValue is BridgedEnumValue &&
            rightOperandValue is BridgedEnumValue) {
          return leftOperandValue != rightOperandValue;
        }

        // Special handling for mixed native enum and BridgedEnumValue comparison
        if ((leftOperandValue is BridgedEnumValue &&
                rightOperandValue is Enum) ||
            (leftOperandValue is Enum &&
                rightOperandValue is BridgedEnumValue)) {
          final leftNative = leftOperandValue is BridgedEnumValue
              ? leftOperandValue.nativeValue
              : leftOperandValue;
          final rightNative = rightOperandValue is BridgedEnumValue
              ? rightOperandValue.nativeValue
              : rightOperandValue;
          return leftNative != rightNative;
        }

        // Special handling for Type vs BridgedClass comparison
        // (e.g., value.runtimeType != int)
        if (left is Type && right is BridgedClass) {
          return left != right.nativeType;
        }
        if (left is BridgedClass && right is Type) {
          return left.nativeType != right;
        }

        try {
          return left != right;
        } on UnimplementedError {
          try {
            final dynamic dl = left;
            final dynamic dr = right;
            if (dl.value != null && dr.value != null) {
              return dl.value != dr.value;
            }
          } catch (_) {}
          return !identical(left, right);
        }
      case '<':
        return left as dynamic < right;
      case '<=':
        return left as dynamic <= right;
      case '>':
        return left as dynamic > right;
      case '>=':
        return left as dynamic >= right;
      // `bool` declares `& | ^` as well as `int` does. They are the
      // non-short-circuiting siblings of `&& ||` — both operands are already
      // evaluated by the time we get here, which is exactly the semantics Dart
      // requires and the one case `&&` cannot express. Only bool-bool is
      // accepted: `true & 1` is a type error in Dart and must stay one here.
      case '^':
        if (left is int && right is int) return left ^ right;
        if (left is bool && right is bool) return left ^ right;
        if (left is BigInt && right is BigInt) return left ^ right;
        break;
      case '&':
        if (left is int && right is int) return left & right;
        if (left is bool && right is bool) return left & right;
        if (left is BigInt && right is BigInt) return left & right;
        break;
      case '|':
        if (left is int && right is int) return left | right;
        if (left is bool && right is bool) return left | right;
        if (left is BigInt && right is BigInt) return left | right;
        break;
      case '>>':
        if (left is int && right is int) return left >> right;
        if (left is BigInt && right is int) return left >> right;
        break;
      case '<<':
        if (left is int && right is int) return left << right;
        if (left is BigInt && right is int) return left << right;
        break;
      case '>>>':
        if (left is int && right is int) return left >>> right;
        break;
      default:
        break;
    }

    if (operator == '+' && (left is String || right is String)) {
      return '${stringify(left)}${stringify(right)}'; // stringify already handles BridgedInstance indirectly via toString
    }

    if (!checkExtensionEarly) {
      // Only run this if we didn't already check (and potentially succeed/fail) earlier
      try {
        _noteOperatorReceiver(leftOperandValue, node.leftOperand, node);
        final extensionOperator = environment.findExtensionMember(
          leftOperandValue,
          operatorName,
        );

        if (extensionOperator is ExtensionMemberCallable &&
            extensionOperator.isOperator) {
          if (Logger.isDebug) {
            Logger.debug(
              "[SBinaryExpression] Found extension operator '$operatorName' (late check) for type ${leftOperandValue?.runtimeType}. Calling...",
            );
          }
          final extensionPositionalArgs = [leftOperandValue, rightOperandValue];
          try {
            return extensionOperator.call(this, extensionPositionalArgs, {});
          } on ReturnException catch (e) {
            return e.value; // Should not happen for operators, but handle
          } catch (e) {
            throw RuntimeD4rtException(
              "Error executing extension operator '$operatorName': $e",
            );
          }
        }
        if (Logger.isDebug) {
          Logger.debug(
            "[SBinaryExpression] No suitable extension operator '$operatorName' found (late check) for type ${leftOperandValue?.runtimeType}.",
          );
        }
      } on RuntimeD4rtException catch (findError) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SBinaryExpression] No extension member '$operatorName' found (late check) for type ${leftOperandValue?.runtimeType}. Error: ${findError.message}",
          );
        }
        // Fall through to the final standard error below.
      }
    }

    if (leftOperandValue is InterpretedInstance &&
        leftOperandValue.klass.hasNonTrivialNoSuchMethod) {
      return leftOperandValue.invokeNoSuchMethod(
        this,
        Invocation.method(canonicalSymbol(operatorName), [rightOperandValue]),
      );
    }

    // Spell the failure the way the VM spells a missing operator method
    // (`Class 'String' has no instance method '-'`): an operator call is
    // an ordinary method dispatch on the left operand.
    throw D4rtNoSuchMethodError(
      "NoSuchMethodError: Class '${_vmValueTypeName(leftOperandValue)}' has no instance method '$operator'.",
    );
  }

  @override
  Object? visitIndexExpression(SIndexExpression node) {
    final target = node.target;
    final index = node.index;
    final targetValue = target?.accept<Object?>(this);

    // Handle null-aware indexing: x?[i] returns null if x is null
    if (node.isNullAware && targetValue == null) {
      return null;
    }
    // ghissues53: `E(x)?[i]` short-circuits on a null receiver before the
    // index is evaluated.
    if (node.isNullAware &&
        targetValue is ExtensionOverrideValue &&
        targetValue.receiver == null) {
      return null;
    }

    // C21 — Dart null-shorting: when an inner selector in this chain
    // uses `?.`/`?[…]` (e.g. `a?.b[i]` where `a == null`), the outer
    // index access must short-circuit to null instead of throwing.
    if (targetValue == null && _chainHasNullAwareSelector(node.target)) {
      return null;
    }

    final indexValue = index!.accept<Object?>(this);

    if (targetValue is AsyncSuspensionRequest) return targetValue;
    if (indexValue is AsyncSuspensionRequest) return indexValue;

    // ghissues53: `E(x)[i]` - the extension's own `operator []`.
    if (targetValue is ExtensionOverrideValue) {
      final member = targetValue.extension.findMember('[]');
      if (member is ExtensionMemberCallable) {
        return _callOverrideMember(targetValue, member, [indexValue]);
      }
      throw RuntimeD4rtException(
        "The extension '${targetValue.extensionName}' does not declare an index operator '[]'.",
      );
    }

    // ghissues70: the fact names the extension for `[]` by the target's
    // static type - it wins over Map/List/String indexing on the runtime
    // value when the static type is a supertype of it.
    if (_extensionFactOf(node) != null) {
      _noteOperatorReceiver(targetValue, node.target, node);
      final extensionOperator = environment.findExtensionMember(
        targetValue,
        '[]',
      );
      if (extensionOperator is ExtensionMemberCallable &&
          extensionOperator.isOperator) {
        try {
          return extensionOperator.call(this, [targetValue, indexValue], const {});
        } on ReturnException catch (e) {
          return e.value;
        }
      }
    }

    if (targetValue is Map) {
      // Unwrap BridgedEnumValue keys to nativeValue so lookups work
      // regardless of whether the map was built with native or wrapped keys.
      final key = indexValue is BridgedEnumValue
          ? indexValue.nativeValue
          : indexValue;
      return targetValue[key];
    }
    if (targetValue is String && indexValue is int) {
      return targetValue[indexValue];
    } else if (targetValue is List) {
      if (indexValue is int) {
        if (indexValue < 0 || indexValue >= targetValue.length) {
          throw indexRangeError(indexValue, targetValue.length);
        }
        return targetValue[indexValue];
      } else {
        throw RuntimeD4rtException('List index must be an integer');
      }
    } else if (targetValue is InterpretedInstance) {
      // Check for class operator [] method
      final operatorMethod = targetValue.findOperator('[]');
      if (operatorMethod != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[visitIndexExpression] Found class operator '[]' on ${targetValue.klass.name}. Calling...",
          );
        }
        try {
          return operatorMethod.bind(targetValue).call(this, [indexValue], {});
        } on ReturnException catch (e) {
          return e.value;
        } catch (e) {
          throw RuntimeD4rtException("Error executing class operator '[]': $e");
        }
      }
    } else if (targetValue is BoundSuper) {
      return _invokeSuperIndexGet(targetValue, indexValue);
    } else if (targetValue is InterpretedExtensionTypeInstance) {
      // DFUB9: index operator `[]` declared on an extension type.
      final operatorMethod = targetValue.extensionType.methods['[]'];
      if (operatorMethod != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[visitIndexExpression] Found extension-type operator '[]' on ${targetValue.extensionType.name}. Calling...",
          );
        }
        try {
          return operatorMethod.bind(targetValue).call(this, [indexValue], {});
        } on ReturnException catch (e) {
          return e.value;
        } catch (e) {
          throw RuntimeD4rtException(
            "Error executing extension-type operator '[]': $e",
          );
        }
      }
    } else if (toBridgedInstance(targetValue).$2) {
      final bridgedInstance = toBridgedInstance(targetValue).$1!;
      final bridgedClass = bridgedInstance.bridgedClass;
      final operatorName = '[]';

      final methodAdapter = bridgedClass.findInstanceMethodAdapter(
        operatorName,
      );

      if (methodAdapter != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[visitIndexExpression] Found bridged operator '$operatorName' for ${bridgedClass.name}. Calling adapter...",
          );
        }
        try {
          return methodAdapter(
            this,
            bridgedInstance.nativeObject,
            [indexValue],
            {},
            null,
          );
        } catch (e, s) {
          Logger.error(
            "[visitIndexExpression] Native exception during bridged operator '$operatorName' on ${bridgedClass.name}: $e\\n$s",
          );
          throw RuntimeD4rtException(
            "Native error during bridged operator '$operatorName' on ${bridgedClass.name}: $e",
            originalException: e,
            originalStackTrace: s,
          );
        }
      }
      if (Logger.isDebug) {
        Logger.debug(
          "[visitIndexExpression] Bridged operator '$operatorName' not found directly for ${bridgedClass.name}. Trying extensions.",
        );
      }
    }

    const operatorNameForExtension = '[]';
    try {
      _noteOperatorReceiver(targetValue, node.target, node);
      final extensionOperator = environment.findExtensionMember(
        targetValue,
        operatorNameForExtension,
      );

      if (extensionOperator is ExtensionMemberCallable &&
          extensionOperator.isOperator) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SIndexExpression] Found extension operator '[]' for type ${targetValue?.runtimeType}. Calling...",
          );
        }
        final extensionPositionalArgs = [targetValue, indexValue];
        try {
          return extensionOperator.call(this, extensionPositionalArgs, {});
        } on ReturnException catch (e) {
          return e.value;
        } catch (e) {
          throw RuntimeD4rtException(
            "Error executing extension operator '[]': $e",
          );
        }
      }
      if (Logger.isDebug) {
        Logger.debug(
          "[SIndexExpression] No suitable extension operator '[]' found for type ${targetValue?.runtimeType}.",
        );
      }
    } on RuntimeD4rtException catch (findError) {
      if (Logger.isDebug) {
        Logger.debug(
          "[SIndexExpression] No extension member '[]' found for type ${targetValue?.runtimeType}. Error: ${findError.message}",
        );
      }
    }

    if (targetValue == null) {
      throw D4rtNoSuchMethodError(
        "NoSuchMethodError: The method '[]' was called on null.",
      );
    }
    throw RuntimeD4rtException(
      'Unsupported target for indexing: ${targetValue.runtimeType}',
    );
  }

  @override
  Object? visitAssignmentExpression(SAssignmentExpression node) {
    final lhs = node.leftHandSide;
    final operatorType = node.operator;

    // Null-shorting on LHS: `a?.b = rhs`, `a?.b.c = rhs`, `a?[i] = rhs`,
    // `a?.b[i] = rhs` must short-circuit to null WITHOUT evaluating the RHS
    // (or index) when the null-aware receiver evaluates to null.
    if (lhs is SPropertyAccess && _chainHasNullAwareSelector(lhs)) {
      final probeTarget = lhs.target?.accept<Object?>(this);
      if (probeTarget is AsyncSuspensionRequest) return probeTarget;
      if (probeTarget == null) return null;
      if (operatorType == '??=') {
        final current = lhs.accept<Object?>(this);
        if (current is AsyncSuspensionRequest) return current;
        if (current != null) return current;
      }
    } else if (lhs is SIndexExpression && _chainHasNullAwareSelector(lhs)) {
      final probeTarget = lhs.target?.accept<Object?>(this);
      if (probeTarget is AsyncSuspensionRequest) return probeTarget;
      if (probeTarget == null) return null;
    } else if (operatorType == '??=' && lhs is SSimpleIdentifier) {
      // `x ??= rhs` must NOT evaluate `rhs` when `x` is already non-null.
      final current = lhs.accept<Object?>(this);
      if (current is AsyncSuspensionRequest) return current;
      if (current != null) return current;
    } else if (operatorType == '??=' &&
        (lhs is SPropertyAccess || lhs is SPrefixedIdentifier)) {
      final current = lhs!.accept<Object?>(this);
      if (current is AsyncSuspensionRequest) return current;
      if (current != null) return current;
    }

    // Deferred library check: `deferredLib.x = rhs` and
    // `deferredLib.list[i] = rhs` must throw DeferredLoadException BEFORE
    // evaluating the RHS (or index).
    if (lhs is SPrefixedIdentifier) {
      final prefixName = lhs.prefix?.name;
      if (prefixName != null) {
        final prefixVal = environment.lookup(prefixName);
        if (prefixVal is Environment && prefixVal.isUnloadedDeferred) {
          throw DeferredLibraryNotLoadedD4rtException(prefixName);
        }
      }
    } else if (lhs is SIndexExpression && lhs.target is SPrefixedIdentifier) {
      final pref = lhs.target as SPrefixedIdentifier;
      final prefixName = pref.prefix?.name;
      if (prefixName != null) {
        final prefixVal = environment.lookup(prefixName);
        if (prefixVal is Environment && prefixVal.isUnloadedDeferred) {
          throw DeferredLibraryNotLoadedD4rtException(prefixName);
        }
      }
    }

    // Evaluate RHS once, used by multiple branches below
    Object? rhsValue = node.rightHandSide!.accept<Object?>(this);

    // Handle suspension on the right-hand side
    if (rhsValue is AsyncSuspensionRequest) {
      if (Logger.isDebug) {
        Logger.debug(
          "[visitAssignmentExpression] RHS suspended. Propagating suspension.",
        );
      }
      // The state machine (_determineNextNodeAfterAwait) will handle resumption.
      // It needs to know this SAssignmentExpression was the context.
      return rhsValue;
    }
    // END NEW

    // Case 1: Simple variable assignment (lexical or implicit this)
    if (lhs is SSimpleIdentifier) {
      final variableName = lhs.name;

      // Inside an extension member, assigning a bare name the extension
      // itself declares (instance or static setter) goes to the extension,
      // ahead of a same-named global - locals/parameters still win.
      final ownExtension = executingExtension;
      if (ownExtension != null &&
          !_hasLocalAboveExtensionEnv(variableName)) {
        final thisValue = environment.lookup('this');
        final ownSetter = ownExtension.findSetter(variableName);
        if (ownSetter is ExtensionMemberCallable) {
          if (operatorType == '=') {
            ownSetter.call(this, [thisValue, rhsValue], const {});
            return rhsValue;
          }
          final ownGetter = ownExtension.findMember(variableName);
          final current = ownGetter is ExtensionMemberCallable
              ? ownGetter.call(this, [thisValue], const {})
              : null;
          final newValue = computeCompoundValue(
            current,
            rhsValue,
            operatorType,
          );
          ownSetter.call(this, [thisValue, newValue], const {});
          return newValue;
        }
        final ownStaticSetter = ownExtension.findStaticSetter(variableName);
        if (ownStaticSetter != null) {
          if (operatorType == '=') {
            ownStaticSetter.call(this, [rhsValue], const {});
            return rhsValue;
          }
          final staticGetter = ownExtension.findStaticGetter(variableName);
          final current = staticGetter?.call(this, const [], const {});
          final newValue = computeCompoundValue(
            current,
            rhsValue,
            operatorType,
          );
          ownStaticSetter.call(this, [newValue], const {});
          return newValue;
        }
        if (ownExtension.staticFields.containsKey(variableName)) {
          if (operatorType == '=') {
            ownExtension.setStaticField(variableName, rhsValue);
            return rhsValue;
          }
          final current = ownExtension.getStaticField(variableName);
          final newValue = computeCompoundValue(
            current,
            rhsValue,
            operatorType,
          );
          ownExtension.setStaticField(variableName, newValue);
          return newValue;
        }
      }

      Environment? definingEnv = environment.findDefiningEnvironment(
        variableName,
      );
      if (definingEnv != null && operatorType == '=') {
        // For `var f = (int x) => x; f = genericFn;` Dart infers the
        // variable's static function type from the initializer and implicitly
        // instantiates `genericFn` at the assignment.
        final inferredType = checkedImplicitDowncasts
            ? definingEnv.getInferredType(variableName)
            : null;
        if (inferredType != null) {
          rhsValue = InterpretedFunction.maybeImplicitlyInstantiateGenericCallable(
            rhsValue,
            inferredType,
          );
        }
      }

      if (definingEnv == null) {
        final setterKey = Environment.setterKey(variableName);
        final setterEnv = environment.findDefiningEnvironment(setterKey);
        if (setterEnv != null) {
          final setter = setterEnv.getRawValueIfDefined(setterKey);
          if (setter is Callable) {
            Object? valueToSet = rhsValue;
            if (operatorType != '=') {
              final current = environment.get(variableName);
              valueToSet = computeCompoundValue(
                current,
                rhsValue,
                operatorType,
              );
            }
            setter.call(this, [valueToSet], const {});
            return valueToSet;
          }
        }
      }

      if (definingEnv != null) {
        // Library-scope getter/setter pair (see [LibraryProperty]): assigning
        // must run the setter, not overwrite the property binding. Without
        // this, `playgroundPalette = p` replaced the getter/setter pair with
        // the value and every later read skipped the setter's side effects.
        final binding = definingEnv.isDefinedLocally(variableName)
            ? definingEnv.getRawValueIfDefined(variableName)
            : null;
        if (binding is LibraryProperty) {
          final setter = binding.setter;
          if (setter == null) {
            throw RuntimeD4rtException(
              'Cannot assign to "$variableName": it has no setter.',
            );
          }
          Object? valueToSet = rhsValue;
          if (operatorType != '=') {
            final current = binding.getter?.call(this, const [], const {});
            valueToSet = computeCompoundValue(current, rhsValue, operatorType);
          }
          setter.call(this, [valueToSet], const {});
          return valueToSet;
        }
        if (binding is InterpretedFunction && binding.isSetter) {
          Object? valueToSet = rhsValue;
          if (operatorType != '=') {
            final current = environment.get(variableName);
            valueToSet = computeCompoundValue(current, rhsValue, operatorType);
          }
          binding.call(this, [valueToSet], const {});
          return valueToSet;
        }
        // Cell-backed binding (Phase 3): check the cell BEFORE reading, because
        // reading an uninitialized `late` cell throws and a plain `x = v`
        // assignment must not read x at all.
        final declaredType = checkedImplicitDowncasts
            ? definingEnv.getDeclaredType(variableName)
            : null;
        final cell = definingEnv.cellFor(variableName);
        if (cell != null) {
          if (operatorType == '=') {
            final checked = checkAssignmentType(
              declaredType,
              rhsValue,
              name: variableName,
            );
            return environment.assign(variableName, checked);
          }
          final currentValue = cell.read();
          final newValue = computeCompoundValue(
            currentValue,
            rhsValue,
            operatorType,
          );
          final checked = checkAssignmentType(
            declaredType,
            newValue,
            name: variableName,
          );
          return environment.assign(variableName, checked);
        }
        // Check if the variable is a LateVariable
        final variableValue = definingEnv.getBinding(variableName);
        if (variableValue is LateVariable) {
          if (operatorType == '=') {
            // Simple assignment to late variable
            final checked = checkAssignmentType(
              declaredType,
              rhsValue,
              name: variableName,
            );
            variableValue.assign(checked);
            return checked;
          } else {
            // Compound assignment to late variable
            final currentValue =
                variableValue.value; // May throw if not initialized
            Object? newValue = computeCompoundValue(
              currentValue,
              rhsValue,
              operatorType,
            );
            final checked = checkAssignmentType(
              declaredType,
              newValue,
              name: variableName,
            );
            variableValue.assign(checked);
            return checked;
          }
        } else {
          // Regular variable handling
          if (operatorType == '=') {
            final checked = checkAssignmentType(
              declaredType,
              rhsValue,
              name: variableName,
            );
            final assigned = environment.assign(
              variableName,
              checked,
            ); // Use original assign for lexical
            return assigned;
          } else {
            // Handle compound assignments on lexical variables
            final currentValue = environment.get(
              variableName,
            ); // Get from lexical scope
            Object? newValue = computeCompoundValue(
              currentValue,
              rhsValue,
              operatorType,
            );
            final checked = checkAssignmentType(
              declaredType,
              newValue,
              name: variableName,
            );
            final assigned = environment.assign(
              variableName,
              checked,
            ); // Assign back to lexical scope
            return assigned;
          }
        }
      } else {
        try {
          final thisInstance = environment.get('this');
          if (thisInstance is InterpretedInstance) {
            if (operatorType == '=') {
              final k = thisInstance.klass;
              if (checkedImplicitDowncasts) {
                rhsValue = checkAssignmentType(
                  k.fieldDeclaredTypeOf(variableName),
                  rhsValue,
                  name: variableName,
                );
              }
              final fastSlot = k.fastFieldSlotOf(variableName);
              if (fastSlot != null) {
                thisInstance.fastSetSlot(k, fastSlot, rhsValue);
                return rhsValue;
              }
              if (Logger.isDebug) {
                Logger.debug(
                  "[Assignment - implicit this] Checking for direct setter '$variableName' on ${thisInstance.runtimeType}",
                );
              }
              final setter = _findConcreteInstanceSetter(k, variableName);
              if (setter != null) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[Assignment - implicit this] Found direct setter. Calling...",
                  );
                }
                // Call setter on 'this'
                setter.bind(thisInstance).call(this, [rhsValue], {});
                return rhsValue; // Assignment expression returns RHS value
              }
              final owner = currentFunction?.ownerType;
              if (owner is InterpretedClass) {
                final staticSetter = owner.findStaticSetter(variableName);
                if (staticSetter != null) {
                  staticSetter.call(this, [rhsValue], {});
                  return rhsValue;
                }
              }
              {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[Assignment - implicit this] No direct setter found. Trying extension setter for '$variableName' on ${thisInstance.runtimeType}",
                  );
                }
                final extensionSetter = environment.findExtensionMember(
                  thisInstance,
                  variableName,
                  setter: true,
                );
                if (extensionSetter is ExtensionMemberCallable &&
                    extensionSetter.isSetter) {
                  if (Logger.isDebug) {
                    Logger.debug(
                      "[Assignment - implicit this] Found extension setter '$variableName'. Calling...",
                    );
                  }
                  final extensionPositionalArgs = [
                    thisInstance, // Target is 'this'
                    rhsValue, // Value to assign
                  ];
                  try {
                    extensionSetter.call(this, extensionPositionalArgs, {});
                    if (Logger.isDebug) {
                      Logger.debug(
                        "[Assignment - implicit this] Extension setter call finished.",
                      );
                    }
                    return rhsValue; // Simple assignment returns RHS
                  } catch (e) {
                    throw RuntimeD4rtException(
                      "Error executing extension setter '$variableName' via implicit 'this': $e",
                    );
                  }
                } else {
                  if (k.hasNonTrivialNoSuchMethod &&
                      !k.getInstanceFieldNames().contains(variableName) &&
                      !k.bridgedProvides(variableName, this)) {
                    thisInstance.invokeNoSuchMethod(
                      this,
                      Invocation.setter(Symbol('$variableName='), rhsValue),
                    );
                    return rhsValue;
                  }
                  if (Logger.isDebug) {
                    Logger.debug(
                      "[Assignment - implicit this] No extension setter found for '$variableName'. Falling back to direct field set.",
                    );
                  }
                  // Assign directly to field on 'this' (original fallback)
                  // WARNING: This might be incorrect if the intent was purely extension based.
                  // Dart would typically throw if no setter (direct or extension) exists and no field exists.
                  // Consider throwing here if direct field assignment isn't desired.
                  try {
                    thisInstance.set(variableName, rhsValue, this);
                    if (Logger.isDebug) {
                      Logger.debug(
                        "[Assignment - implicit this] Direct field set successful (?).",
                      );
                    }
                    return rhsValue; // Assignment expression returns RHS value
                  } on RuntimeD4rtException catch (fieldSetError) {
                    if (Logger.isDebug) {
                      Logger.debug(
                        "[Assignment - implicit this] Direct field set failed: ${fieldSetError.message}",
                      );
                    }
                    // If both direct setter, extension setter, and direct field set fail, THEN throw.
                    throw RuntimeD4rtException(
                      "Cannot assign to '$variableName' on implicit 'this': No setter (direct or extension) or assignable field found.",
                    );
                  }
                }
              }
            } else {
              // 1. Get current value from 'this' (field or getter)
              final currentValue = thisInstance.get(
                variableName,
                visitor: this,
              ); // May throw if undefined on instance

              // 2. Calculate new value
              Object? newValue = computeCompoundValue(
                currentValue,
                rhsValue,
                operatorType,
              );

              // 3. Set new value on 'this' (field or setter)
              final setter = _findConcreteInstanceSetter(
                thisInstance.klass,
                variableName,
              );
              if (setter != null) {
                setter.bind(thisInstance).call(this, [newValue], {});
              } else if (thisInstance.klass.hasNonTrivialNoSuchMethod &&
                  !thisInstance.klass.getInstanceFieldNames().contains(
                    variableName,
                  ) &&
                  !thisInstance.klass.bridgedProvides(variableName, this)) {
                thisInstance.invokeNoSuchMethod(
                  this,
                  Invocation.setter(Symbol('$variableName='), newValue),
                );
              } else {
                thisInstance.set(variableName, newValue, this);
              }
              // Compound assignment returns the NEW value
              return newValue;
            }
          } else if (toBridgedInstance(thisInstance).$2) {
            if (rhsValue is BridgedEnumValue) {
              rhsValue = rhsValue.nativeValue;
            } else if (rhsValue is BridgedInstance) {
              // GEN-079: Unwrap BridgedInstance for native setter calls
              rhsValue = rhsValue.nativeObject;
            }
            final bridgedInstance = toBridgedInstance(thisInstance).$1!;
            final bridgedClass = bridgedInstance.bridgedClass;
            final setterAdapter = bridgedClass.findInstanceSetterAdapter(
              variableName,
            );

            if (setterAdapter != null) {
              if (operatorType == '=') {
                // Simple assignment: this.bridgedProp = value
                if (Logger.isDebug) {
                  Logger.debug(
                    "[Assignment] Assigning to bridged 'this'.$variableName via setter adapter.",
                  );
                }
                D4.withActiveVisitor<void>(
                  this,
                  () =>
                      setterAdapter(this, thisInstance.nativeObject, rhsValue),
                );
                return rhsValue; // Simple assignment returns RHS value
              } else {
                // Compound assignment: this.bridgedProp op= value
                // 1. Get current value (requires a getter adapter)
                final getterAdapter = bridgedClass.findInstanceGetterAdapter(
                  variableName,
                );
                if (getterAdapter == null) {
                  throw RuntimeD4rtException(
                    "Cannot perform compound assignment on '${bridgedClass.name}.$variableName' via implicit 'this': No getter found.",
                  );
                }
                final currentValue = getterAdapter(
                  this,
                  thisInstance.nativeObject,
                );
                // 2. Calculate new value
                Object? newValue = computeCompoundValue(
                  currentValue,
                  rhsValue,
                  operatorType,
                );
                // 3. Set new value via setter adapter
                if (Logger.isDebug) {
                  Logger.debug(
                    "[Assignment] Compound assigning to bridged 'this'.$variableName via setter adapter.",
                  );
                }
                D4.withActiveVisitor<void>(
                  this,
                  () =>
                      setterAdapter(this, thisInstance.nativeObject, newValue),
                );
                return newValue; // Compound assignment returns new value
              }
            } else {
              // No setter adapter found
              throw RuntimeD4rtException(
                "Cannot assign to property '$variableName' on bridged instance of '${bridgedClass.name}' accessed via implicit 'this': No setter found.",
              );
            }
          } else {
            final owner = currentFunction?.ownerType;
            if (owner is InterpretedClass && operatorType == '=') {
              final staticSetter = owner.findStaticSetter(variableName);
              if (staticSetter != null) {
                staticSetter.call(this, [rhsValue], {});
                return rhsValue;
              }
              if (owner.staticCells.containsKey(variableName) ||
                  owner.staticFields.containsKey(variableName)) {
                owner.setStaticField(variableName, rhsValue);
                return rhsValue;
              }
            }
            // 'this' exists but is not an InterpretedInstance or BridgedInstance
            throw RuntimeD4rtException(
              "Assigning to undefined variable '$variableName'.",
            );
          }
        } on RuntimeD4rtException catch (e) {
          // If 'this' doesn't exist or getting/setting on 'this' failed
          // Use the original error if it came from get/set, otherwise standard undefined.
          // SCD86: the static-member half is still a message test. It is a
          // different decision from member absence and carries no name check,
          // so it is not the fragility SCC28 removed — but it is the last one
          // in this file.
          if ((e is UndefinedMemberD4rtException &&
                  e.memberName == variableName) ||
              e.message.contains("Undefined static member")) {
            rethrow; // Propagate specific error from get/set
          }
          final owner = currentFunction?.ownerType;
          if (owner is InterpretedClass && operatorType == '=') {
            final staticSetter = owner.findStaticSetter(variableName);
            if (staticSetter != null) {
              staticSetter.call(this, [rhsValue], {});
              return rhsValue;
            }
            if (owner.staticCells.containsKey(variableName) ||
                owner.staticFields.containsKey(variableName)) {
              owner.setStaticField(variableName, rhsValue);
              return rhsValue;
            }
          }
          throw RuntimeD4rtException(
            "Assigning to undefined variable '$variableName'.",
          );
        }
      }
    }
    // Case 2: SPropertyAccess assignment (target.property op= value)
    else if (lhs is SPropertyAccess) {
      final targetExpression = lhs.target; // Keep expression for check below
      final targetValue = targetExpression?.accept<Object?>(this);
      final propertyName = lhs.propertyName!.name;
      // rhsValue and operatorType already available from the top

      // Dart null-shorting: `a?.b = v` (and compound `?.=` forms) evaluate
      // to null when the receiver is null — no read, no write. Without this
      // e.g. `requestOptions.cancelToken?.requestOptions = requestOptions`
      // (dio) throws instead of short-circuiting.
      if (targetValue == null && lhs.operator == '?.') return null;
      if (targetValue is ExtensionOverrideValue &&
          targetValue.receiver == null &&
          lhs.operator == '?.') {
        return null;
      }

      // ghissues70: the LHS fact names the extension setter Dart picked by
      // the target's static type - it wins over the runtime type's setter.
      if (_extensionFactOf(lhs) != null &&
          targetValue is! ExtensionOverrideValue) {
        _noteOperatorReceiver(targetValue, lhs.target, lhs);
        final factSetter = environment.findExtensionMember(
          targetValue,
          propertyName,
          setter: true,
        );
        if (factSetter is ExtensionMemberCallable) {
          if (operatorType == '=') {
            factSetter.call(this, [targetValue, rhsValue], const {});
            return rhsValue;
          }
          final factGetter = environment.findExtensionMember(
            targetValue,
            propertyName,
          );
          if (factGetter is ExtensionMemberCallable) {
            _noteOperatorReceiver(targetValue, lhs.target, lhs);
            final current = factGetter.call(this, [targetValue], const {});
            final newValue = computeCompoundValue(
              current,
              rhsValue,
              operatorType,
              preferExtensionOp: _staticReturnTypePrefersExtensionOp(factGetter),
            );
            _noteOperatorReceiver(targetValue, lhs.target, lhs);
            factSetter.call(this, [targetValue, newValue], const {});
            return newValue;
          }
        }
      }

      if (targetValue is BoundSuper) {
        // This handles cases like: super.value = expression; or super.value += expression;
        final instance = targetValue.instance;
        final superChain = _superLookupChain(targetValue);
        final startClass = superChain.isNotEmpty
            ? superChain.first
            : (targetValue.startLookupClass.classCell?.current ??
                  targetValue.startLookupClass);
        InterpretedFunction? superSetter;
        InterpretedFunction? superGetter;

        // Look for a concrete setter in the linearized superclass/mixin chain
        BridgedClass? bridgedSetter;
        for (final currentClass in superChain) {
          final localSetter = currentClass.setters[propertyName];
          if (localSetter != null && !localSetter.isAbstract) {
            superSetter = localSetter;
            break;
          }
          // Check bridged superclass
          if (currentClass.bridgedSuperclass != null) {
            final bridged = currentClass.bridgedSuperclass!;
            if (bridged.setters.containsKey(propertyName)) {
              bridgedSetter = bridged;
              break;
            }
          }
        }

        // For compound operators, we also need to get the current value
        Object? currentValue;
        BridgedClass? bridgedGetter;
        if (operatorType != '=') {
          // First try to find a concrete getter
          for (final currentClass in superChain) {
            final localGetter = currentClass.getters[propertyName];
            if (localGetter != null && !localGetter.isAbstract) {
              superGetter = localGetter;
              break;
            }
            // Check bridged superclass
            if (currentClass.bridgedSuperclass != null) {
              final bridged = currentClass.bridgedSuperclass!;
              if (bridged.getters.containsKey(propertyName)) {
                bridgedGetter = bridged;
                break;
              }
            }
          }

          // Get the current value using getter or bridged getter
          if (superGetter != null) {
            currentValue = superGetter.bind(instance).call(this, [], {});
          } else if (bridgedGetter != null) {
            // RC-6: Use nativeProxy as fallback for abstract class adapters
            final bridgedTarget =
                instance.bridgedSuperObject ?? instance.nativeProxy;
            if (bridgedTarget == null) {
              throw RuntimeD4rtException(
                "Cannot access bridged property '$propertyName': bridgedSuperObject is null",
              );
            }
            currentValue = bridgedGetter.getters[propertyName]!(
              this,
              bridgedTarget,
            );
          } else if (_superHierarchyDeclaresField(startClass, propertyName)) {
            try {
              currentValue = instance.getField(propertyName);
            } catch (e) {
              throw D4rtNoSuchMethodError(
                "Cannot read '$propertyName' from superclass chain of '${instance.klass.name}' for compound 'super' assignment: $e",
              );
            }
          } else {
            throw D4rtNoSuchMethodError(
              "Getter '$propertyName' not found in superclass chain of '${instance.klass.name}' for compound 'super' assignment.",
            );
          }
        }

        if (operatorType == '=') {
          // Simple assignment: super.value = rhsValue
          if (superSetter != null) {
            superSetter.bind(instance).call(this, [rhsValue], {});
            return rhsValue;
          } else if (bridgedSetter != null) {
            // RC-6: Use nativeProxy as fallback for abstract class adapters
            final bridgedTarget =
                instance.bridgedSuperObject ?? instance.nativeProxy;
            if (bridgedTarget == null) {
              throw RuntimeD4rtException(
                "Cannot set bridged property '$propertyName': bridgedSuperObject is null",
              );
            }
            bridgedSetter.setters[propertyName]!(this, bridgedTarget, rhsValue);
            return rhsValue;
          } else if (_superHierarchyDeclaresField(
            startClass,
            propertyName,
            requireMutable: true,
          )) {
            // Direct field assignment for a live mutable field in superclass
            instance.set(propertyName, rhsValue, this);
            return rhsValue;
          } else {
            // Check for abstract setter stub in super chain (forwards to
            // `this.noSuchMethod`), or concrete `super.noSuchMethod`.
            InterpretedFunction? abstractSuperSetter;
            for (final cls in _superLookupChain(targetValue)) {
              final s = cls.setters[propertyName];
              if (s != null && s.isAbstract) {
                abstractSuperSetter = s;
                break;
              }
            }
            if (abstractSuperSetter != null &&
                instance.klass.hasNonTrivialNoSuchMethod) {
              abstractSuperSetter.bind(instance).call(this, [rhsValue], {});
              return rhsValue;
            }
            final superNsm = _findConcreteSuperMethodInChain(
              targetValue,
              'noSuchMethod',
            );
            if (superNsm != null) {
              superNsm.bind(instance).call(
                this,
                [Invocation.setter(canonicalSymbol('$propertyName='), rhsValue)],
                const {},
              );
              return rhsValue;
            }
            throw D4rtNoSuchMethodError(
              "Setter for '$propertyName' not found in superclass chain of '${instance.klass.name}' for 'super' assignment.",
            );
          }
        } else {
          // Compound assignment: super.value += rhsValue, etc.
          // Compute new value
          final newValue = computeCompoundValue(
            currentValue,
            rhsValue,
            operatorType,
          );

          // Set new value
          if (superSetter != null) {
            superSetter.bind(instance).call(this, [newValue], {});
          } else if (bridgedSetter != null) {
            // RC-6: Use nativeProxy as fallback for abstract class adapters
            final bridgedTarget =
                instance.bridgedSuperObject ?? instance.nativeProxy;
            if (bridgedTarget == null) {
              throw RuntimeD4rtException(
                "Cannot set bridged property '$propertyName': bridgedSuperObject is null",
              );
            }
            bridgedSetter.setters[propertyName]!(this, bridgedTarget, newValue);
          } else if (_superHierarchyDeclaresField(
            startClass,
            propertyName,
            requireMutable: true,
          )) {
            instance.set(propertyName, newValue, this);
          } else {
            InterpretedFunction? abstractSuperSetter;
            for (final cls in _superLookupChain(targetValue)) {
              final s = cls.setters[propertyName];
              if (s != null && s.isAbstract) {
                abstractSuperSetter = s;
                break;
              }
            }
            if (abstractSuperSetter != null &&
                instance.klass.hasNonTrivialNoSuchMethod) {
              abstractSuperSetter.bind(instance).call(this, [newValue], {});
              return newValue;
            }
            final superNsm = _findConcreteSuperMethodInChain(
              targetValue,
              'noSuchMethod',
            );
            if (superNsm != null) {
              superNsm.bind(instance).call(
                this,
                [Invocation.setter(canonicalSymbol('$propertyName='), newValue)],
                const {},
              );
              return newValue;
            }
            throw D4rtNoSuchMethodError(
              "Setter for '$propertyName' not found in superclass chain of '${instance.klass.name}' for compound 'super' assignment.",
            );
          }

          return newValue;
        }
      } else if (targetValue is InterpretedInstance) {
        // This code block was accidentally removed or modified, restore it.
        if (operatorType == '=') {
          // Simple assignment: target.property = rhsValue
          final setter = _findConcreteInstanceSetter(
            targetValue.klass,
            propertyName,
          );
          if (setter != null) {
            setter.bind(targetValue).call(this, [rhsValue], {});
            if (Logger.isDebug) {
              Logger.debug(
                "[Assignment] Assigned via direct setter for '$propertyName'",
              );
            }
            return rhsValue;
          }
          // No direct setter, try extension setter
          _noteOperatorReceiver(targetValue, lhs.target, lhs);
          final extensionSetter = environment.findExtensionMember(
            targetValue,
            propertyName,
            setter: true,
          );
          if (extensionSetter is ExtensionMemberCallable &&
              extensionSetter.isSetter) {
            if (Logger.isDebug) {
              Logger.debug(
                "[Assignment] Assigning via extension setter for '$propertyName'",
              );
            }
            final extensionPositionalArgs = [
              targetValue,
              rhsValue,
            ]; // Target + value
            try {
              extensionSetter.call(this, extensionPositionalArgs, {});
              return rhsValue;
            } catch (e) {
              throw RuntimeD4rtException(
                "Error executing extension setter '$propertyName': $e",
              );
            }
          }
          if (!targetValue.klass.getInstanceFieldNames().contains(
                propertyName,
              ) &&
              !targetValue.klass.bridgedProvides(propertyName, this)) {
            if (targetValue.klass.hasNonTrivialNoSuchMethod) {
              targetValue.invokeNoSuchMethod(
                this,
                Invocation.setter(Symbol('$propertyName='), rhsValue),
              );
              return rhsValue;
            }
            if (targetValue.klass.bridgedSuperclass == null &&
                targetValue.klass.inheritedBridgedMixins.isEmpty) {
              if (targetValue.klass.classCell != null &&
                  targetValue.klass.classCell!.version > 0) {
                throw D4rtNoSuchMethodError(
                  "NoSuchMethodError: Class '${targetValue.klass.name}' has no instance setter '$propertyName=' "
                  "(Lookup failed: $propertyName in @setters in ${targetValue.klass.name}).",
                );
              }
              throw D4rtNoSuchMethodError(
                "Class '${targetValue.klass.name}' has no instance setter '$propertyName='.",
              );
            }
          }
          // A non-late `final` field has no implicit setter; writing to it
          // dynamically must throw NoSuchMethodError (or call noSuchMethod).
          if (_isNonLateFinalField(targetValue.klass, propertyName)) {
            if (targetValue.klass.hasNonTrivialNoSuchMethod) {
              targetValue.invokeNoSuchMethod(
                this,
                Invocation.setter(
                  canonicalSymbol('$propertyName='),
                  rhsValue,
                ),
              );
              return rhsValue;
            }
            throw D4rtNoSuchMethodError(
              "Class '${targetValue.klass.name}' has no instance setter '$propertyName='.",
            );
          }
          // No direct or extension setter, assign to field
          if (Logger.isDebug) {
            Logger.debug(
              "[Assignment] No direct or extension setter found for '$propertyName', assigning to field.",
            );
          }
          targetValue.set(propertyName, rhsValue, this);
          return rhsValue; // Simple Assignment returns RHS value
        } else {
          // Compound assignment: target.property op= rhsValue
          // 1. Get current value (instance getter/field, else extension getter)
          Object? currentValue;
          var viaExtension = false;
          try {
            currentValue = targetValue.get(
              propertyName,
              visitor: this,
            ); // Use instance.get (handles field/getter)
          } on RuntimeD4rtException catch (e) {
            final isMissingProp =
                (e is UndefinedMemberD4rtException &&
                    e.memberName == propertyName) ||
                e.message.startsWith("Undefined property '$propertyName'");
            if (!isMissingProp) rethrow;
            _noteOperatorReceiver(targetValue, lhs.target, lhs);
            final extensionGetter = environment.findExtensionMember(
              targetValue,
              propertyName,
            );
            if (extensionGetter is ExtensionMemberCallable &&
                extensionGetter.isGetter) {
              currentValue = extensionGetter.call(this, [targetValue], const {});
              viaExtension = true;
            } else {
              rethrow;
            }
          }
          // 2. Calculate new value
          Object? newValue = computeCompoundValue(
            currentValue,
            rhsValue,
            operatorType,
          );
          // 3. Set new value (via setter or direct field access)
          final setter = _findConcreteInstanceSetter(
            targetValue.klass,
            propertyName,
          );
          ExtensionMemberCallable? extensionSetter;
          if (setter == null) {
            _noteOperatorReceiver(targetValue, lhs.target, lhs);
            final found = environment.findExtensionMember(
              targetValue,
              propertyName,
              setter: true,
            );
            if (found is ExtensionMemberCallable) extensionSetter = found;
          }
          if (setter != null) {
            setter.bind(targetValue).call(this, [newValue], {});
          } else if (extensionSetter != null) {
            _noteOperatorReceiver(targetValue, lhs.target, lhs);
            extensionSetter.call(this, [targetValue, newValue], const {});
          } else if (!viaExtension &&
              targetValue.klass.hasNonTrivialNoSuchMethod &&
              !targetValue.klass.getInstanceFieldNames().contains(
                propertyName,
              ) &&
              !targetValue.klass.bridgedProvides(propertyName, this)) {
            targetValue.invokeNoSuchMethod(
              this,
              Invocation.setter(Symbol('$propertyName='), newValue),
            );
          } else if (viaExtension) {
            throw D4rtNoSuchMethodError(
              "Class '${targetValue.klass.name}' has no instance setter '$propertyName='.",
            );
          } else {
            // Assign directly to field if no setter (using the instance's set method)
            targetValue.set(propertyName, newValue, this);
          }
          return newValue; // Compound returns new value
        }
      }
      // Handle assignment to static property (targetValue is InterpretedClass)
      else if (targetValue is InterpretedClass) {
        if (operatorType == '=') {
          // Simple assignment: Class.property = rhsValue
          final staticSetter = targetValue.findStaticSetter(propertyName);
          if (staticSetter != null) {
            staticSetter.call(this, [rhsValue], {});
          } else {
            // Assign directly to static field if no setter
            targetValue.setStaticField(propertyName, rhsValue);
          }
          return rhsValue; // Simple Assignment returns RHS value
        } else {
          // Compound assignment: Class.property op= rhsValue
          // 1. Get current value (static field or getter)
          Object? currentValue;
          final staticGetter = targetValue.findStaticGetter(propertyName);
          if (staticGetter != null) {
            currentValue = staticGetter.call(this, [], {});
          } else {
            // If no getter, try getting the field directly
            try {
              currentValue = targetValue.getStaticField(propertyName);
            } catch (_) {
              throw RuntimeD4rtException(
                "Cannot get value for compound assignment on static member '$propertyName'. No getter or field found.",
              );
            }
          }

          // 2. Calculate new value
          Object? newValue = computeCompoundValue(
            currentValue,
            rhsValue,
            operatorType,
          );

          // 3. Set new value (static setter or direct field access)
          final staticSetter = targetValue.findStaticSetter(propertyName);
          if (staticSetter != null) {
            staticSetter.call(this, [newValue], {});
          } else {
            targetValue.setStaticField(propertyName, newValue);
          }
          return newValue; // Compound returns new value
        }
      } else if (toBridgedInstance(targetValue).$2) {
        if (rhsValue is BridgedEnumValue) {
          rhsValue = rhsValue.nativeValue;
        } else if (rhsValue is BridgedInstance) {
          // GEN-079: Unwrap BridgedInstance for native setter calls
          rhsValue = rhsValue.nativeObject;
        }
        final bridgedInstance = toBridgedInstance(targetValue).$1!;
        final setterAdapter = bridgedInstance.bridgedClass
            .findInstanceSetterAdapter(propertyName);

        if (setterAdapter != null) {
          if (operatorType == '=') {
            // Simple assignment: bridgedInstance.property = value
            if (Logger.isDebug) {
              Logger.debug(
                "[Assignment] Assigning to bridged instance property '${bridgedInstance.bridgedClass.name}.$propertyName' via setter adapter.",
              );
            }
            // Wrap with withActiveVisitor so that D4 helper methods (e.g.
            // extractBridgedArg) can access the visitor for interface proxy
            // creation when the setter coerces InterpretedInstance arguments.
            D4.withActiveVisitor<void>(
              this,
              () => setterAdapter(this, bridgedInstance.nativeObject, rhsValue),
            );
            return rhsValue; // Simple assignment returns RHS value
          } else {
            // Compound assignment: bridgedInstance.property op= value
            // 1. Get current value (requires a getter adapter)
            final getterAdapter = bridgedInstance.bridgedClass
                .findInstanceGetterAdapter(propertyName);
            if (getterAdapter == null) {
              throw RuntimeD4rtException(
                "Cannot perform compound assignment on '${bridgedInstance.bridgedClass.name}.$propertyName': No getter adapter found.",
              );
            }
            final currentValue = getterAdapter(
              this,
              bridgedInstance.nativeObject,
            );
            // 2. Calculate new value
            Object? newValue = computeCompoundValue(
              currentValue,
              rhsValue,
              operatorType,
            );
            // 3. Set new value via setter adapter
            if (Logger.isDebug) {
              Logger.debug(
                "[Assignment] Compound assigning to bridged instance property '${bridgedInstance.bridgedClass.name}.$propertyName' via setter adapter.",
              );
            }
            // Wrap with withActiveVisitor so that D4 helper methods (e.g.
            // extractBridgedArg) can access the visitor for interface proxy
            // creation when the setter coerces InterpretedInstance arguments.
            D4.withActiveVisitor<void>(
              this,
              () => setterAdapter(this, bridgedInstance.nativeObject, newValue),
            );
            return newValue; // Compound assignment returns new value
          }
        } else {
          // 1401-TODO #7 (F9): no setter adapter on the bridge. Before
          // throwing, check the native↔interpreted reverse map: if this
          // native object is the bridged super of an InterpretedInstance
          // that declares the property (script-defined field/setter),
          // route the assignment to the InterpretedInstance side.
          //
          // Triggers for scripts that subclass a concrete bridged class
          // (e.g. `_RenderMeasureBox extends RenderProxyBox`) and add
          // their own fields/setters. The framework hands back the
          // native bridged super to script callbacks (e.g.
          // `updateRenderObject`), and the regular assignment path
          // couldn't reach the script-side onLayout setter without this
          // fallback. The native↔interpreted map is populated by
          // [D4.extractBridgedArg] when it returns
          // `arg.bridgedSuperObject`.
          final interpretedObj = D4.interpretedForNative(
            bridgedInstance.nativeObject,
          );
          if (interpretedObj is InterpretedInstance) {
            final scriptSetter = interpretedObj.klass.findInstanceSetter(
              propertyName,
            );
            final hasField = interpretedObj.klass
                .getInstanceFieldNames()
                .contains(propertyName);
            if (scriptSetter != null || hasField) {
              if (operatorType == '=') {
                if (scriptSetter != null) {
                  scriptSetter.bind(interpretedObj).call(this, [rhsValue], {});
                } else {
                  interpretedObj.set(propertyName, rhsValue, this);
                }
                return rhsValue;
              } else {
                final getter = interpretedObj.klass.findInstanceGetter(
                  propertyName,
                );
                final Object? currentValue = getter != null
                    ? getter.bind(interpretedObj).call(this, [], {})
                    : interpretedObj.get(propertyName);
                final Object? newValue = computeCompoundValue(
                  currentValue,
                  rhsValue,
                  operatorType,
                );
                if (scriptSetter != null) {
                  scriptSetter.bind(interpretedObj).call(this, [newValue], {});
                } else {
                  interpretedObj.set(propertyName, newValue, this);
                }
                return newValue;
              }
            }
          }
          // No setter adapter found and no script-defined fallback: an
          // extension setter may still apply (`extension on Object?`).
          final viaExtension = _tryExtensionPropertyAssign(
            targetValue,
            propertyName,
            operatorType,
            rhsValue,
            lhs.target,
            lhs,
          );
          if (viaExtension.$1) return viaExtension.$2;
          throw RuntimeD4rtException(
            "Cannot assign to property '$propertyName' on bridged instance of '${bridgedInstance.bridgedClass.name}': No setter adapter found.",
          );
        }
      } else if (targetValue is BoundBridgedSuper) {
        if (rhsValue is BridgedEnumValue) {
          rhsValue = rhsValue.nativeValue;
        } else if (rhsValue is BridgedInstance) {
          // GEN-079: Unwrap BridgedInstance for native setter calls
          rhsValue = rhsValue.nativeObject;
        }
        // This handles: super.property = rhsValue; or super.property += rhsValue;
        final instance = targetValue.instance; // Instance 'this'
        final bridgedSuper = targetValue.startLookupClass;
        // RC-6: Use nativeProxy as fallback for abstract class adapters
        final nativeSuperObject =
            instance.bridgedSuperObject ?? instance.nativeProxy;

        if (nativeSuperObject == null) {
          throw RuntimeD4rtException(
            "Internal error: Cannot assign to super property '$propertyName' on bridged superclass '${bridgedSuper.name}' because the native super object is missing.",
          );
        }

        // Find the bridged setter adapter
        final setterAdapter = bridgedSuper.findInstanceSetterAdapter(
          propertyName,
        );

        if (operatorType == '=') {
          // Simple assignment
          if (setterAdapter != null) {
            try {
              // Call the setter adapter with the native object and the new value
              D4.withActiveVisitor<void>(
                this,
                () => setterAdapter(this, nativeSuperObject, rhsValue),
              );
              return rhsValue; // Assignment returns the right value
            } catch (e, s) {
              Logger.error(
                "Native exception during super assignment to bridged setter '${bridgedSuper.name}.$propertyName': $e\\n$s",
              );
              throw RuntimeD4rtException(
                "Native error during super assignment to bridged setter '$propertyName': $e",
                originalException: e,
                originalStackTrace: s,
              );
            }
          } else {
            // No setter found
            throw RuntimeD4rtException(
              "Setter for '$propertyName' not found in bridged superclass '${bridgedSuper.name}' for 'super' assignment.",
            );
          }
        } else {
          // Compound assignment: super.property += rhsValue, etc.
          // Need both getter and setter
          final getterAdapter = bridgedSuper.findInstanceGetterAdapter(
            propertyName,
          );
          if (getterAdapter == null) {
            throw RuntimeD4rtException(
              "Cannot perform compound assignment on bridged super property '${bridgedSuper.name}.$propertyName': No getter adapter found.",
            );
          }
          if (setterAdapter == null) {
            throw RuntimeD4rtException(
              "Cannot perform compound assignment on bridged super property '${bridgedSuper.name}.$propertyName': No setter adapter found.",
            );
          }

          try {
            // Get current value
            final currentValue = getterAdapter(this, nativeSuperObject);

            // Compute new value
            final newValue = computeCompoundValue(
              currentValue,
              rhsValue,
              operatorType,
            );

            // Set new value
            D4.withActiveVisitor<void>(
              this,
              () => setterAdapter(this, nativeSuperObject, newValue),
            );

            return newValue;
          } catch (e, s) {
            Logger.error(
              "Native exception during compound super assignment to bridged property '${bridgedSuper.name}.$propertyName': $e\\n$s",
            );
            throw RuntimeD4rtException(
              "Native error during compound super assignment to bridged property '$propertyName': $e",
              originalException: e,
              originalStackTrace: s,
            );
          }
        }
      } else if (targetValue is InterpretedExtensionTypeInstance) {
        // DFUB4: assignment to an extension-type setter (property access).
        if (operatorType == '=') {
          targetValue.set(propertyName, rhsValue, this);
          return rhsValue;
        } else {
          final currentValue = targetValue.get(propertyName, this);
          final newValue = computeCompoundValue(
            currentValue,
            rhsValue,
            operatorType,
          );
          targetValue.set(propertyName, newValue, this);
          return newValue;
        }
      } else if (targetValue is ExtensionOverrideValue) {
        final setter = targetValue.extension.findSetter(propertyName);
        if (setter is! ExtensionMemberCallable) {
          throw RuntimeD4rtException(
            "The extension '${targetValue.extensionName}' does not declare a setter '$propertyName'.",
          );
        }
        if (operatorType == '=') {
          _callOverrideMember(targetValue, setter, [rhsValue]);
          return rhsValue;
        }
        final currentValue = _callOverrideMember(
          targetValue,
          targetValue.member(propertyName),
          [],
        );
        final newValue = computeCompoundValue(
          currentValue,
          rhsValue,
          operatorType,
        );
        _callOverrideMember(targetValue, setter, [newValue]);
        return newValue;
      } else if (targetValue is InterpretedRecord) {
        final viaExtension = _tryExtensionPropertyAssign(
          targetValue,
          propertyName,
          operatorType,
          rhsValue,
          lhs.target,
          lhs,
        );
        if (viaExtension.$1) return viaExtension.$2;
        throw D4rtNoSuchMethodError(
          "Record has no instance setter '$propertyName='.",
        );
      } else {
        throw RuntimeD4rtException(
          "Assignment target must be an instance, class, or super property, got ${targetValue?.runtimeType}.",
        );
      }
    }
    // Case 3: SPrefixedIdentifier assignment (prefix.identifier op= value)
    else if (lhs is SPrefixedIdentifier) {
      final target = lhs.prefix!.accept<Object?>(this);
      final propertyName = lhs.identifier!.name;
      // rhsValue and operatorType already available from the top

      // ghissues53: `E(x).p op= v` - the extension's own setter/getter.
      if (target is ExtensionOverrideValue) {
        if (operatorType == '=') {
          _overrideSet(target, propertyName, rhsValue);
          return rhsValue;
        }
        final current = _overrideGet(target, propertyName);
        final newValue = computeCompoundValue(current, rhsValue, operatorType);
        _overrideSet(target, propertyName, newValue);
        return newValue;
      }

      // ghissues70: the LHS fact names the extension setter Dart picked by
      // the target's static type.
      if (_extensionFactOf(lhs) != null) {
        final viaExtension = _tryExtensionPropertyAssign(
          target,
          propertyName,
          operatorType,
          rhsValue,
          lhs.prefix,
          lhs,
        );
        if (viaExtension.$1) return viaExtension.$2;
      }

      if (target is InterpretedInstance) {
        if (operatorType == '=') {
          // Simple assignment: target.property = rhsValue
          final setter = _findConcreteInstanceSetter(
            target.klass,
            propertyName,
          );
          if (setter != null) {
            setter.bind(target).call(this, [rhsValue], {});
            if (Logger.isDebug) {
              Logger.debug(
                "[Assignment] Assigned via direct setter for SPrefixedIdentifier '$propertyName'",
              );
            }
            return rhsValue;
          }

          _noteOperatorReceiver(target, lhs.prefix, lhs);
          final extensionSetter = environment.findExtensionMember(
            target,
            propertyName,
            setter: true,
          );
          if (extensionSetter is ExtensionMemberCallable &&
              extensionSetter.isSetter) {
            if (Logger.isDebug) {
              Logger.debug(
                "[Assignment] Assigning via extension setter for SPrefixedIdentifier '$propertyName'",
              );
            }
            final extensionPositionalArgs = [
              target,
              rhsValue,
            ]; // Target + value
            try {
              extensionSetter.call(this, extensionPositionalArgs, {});
              return rhsValue;
            } catch (e) {
              throw RuntimeD4rtException(
                "Error executing extension setter '$propertyName': $e",
              );
            }
          }

          if (!target.klass.getInstanceFieldNames().contains(propertyName) &&
              !target.klass.bridgedProvides(propertyName, this)) {
            if (target.klass.hasNonTrivialNoSuchMethod) {
              target.invokeNoSuchMethod(
                this,
                Invocation.setter(Symbol('$propertyName='), rhsValue),
              );
              return rhsValue;
            }
            if (target.klass.bridgedSuperclass == null &&
                target.klass.inheritedBridgedMixins.isEmpty) {
              throw D4rtNoSuchMethodError(
                "Class '${target.klass.name}' has no instance setter '$propertyName='.",
              );
            }
          }

          if (_isNonLateFinalField(target.klass, propertyName)) {
            if (target.klass.hasNonTrivialNoSuchMethod) {
              target.invokeNoSuchMethod(
                this,
                Invocation.setter(canonicalSymbol('$propertyName='), rhsValue),
              );
              return rhsValue;
            }
            throw D4rtNoSuchMethodError(
              "Class '${target.klass.name}' has no instance setter '$propertyName='.",
            );
          }

          if (Logger.isDebug) {
            Logger.debug(
              "[Assignment] No direct or extension setter found for SPrefixedIdentifier '$propertyName', assigning to field.",
            );
          }
          target.set(propertyName, rhsValue, this);
          return rhsValue; // Simple Assignment returns RHS value
        } else {
          // Compound assignment: target.property op= rhsValue
          Object? currentValue;
          var viaExtension = false;
          try {
            currentValue = target.get(propertyName, visitor: this);
          } on UndefinedMemberD4rtException catch (e) {
            if (e.memberName != propertyName) rethrow;
            _noteOperatorReceiver(target, lhs.prefix, lhs);
            final extensionGetter = environment.findExtensionMember(
              target,
              propertyName,
            );
            if (extensionGetter is ExtensionMemberCallable &&
                extensionGetter.isGetter) {
              currentValue = extensionGetter.call(this, [target], const {});
              viaExtension = true;
            } else {
              rethrow;
            }
          }
          Object? newValue = computeCompoundValue(
            currentValue,
            rhsValue,
            operatorType,
          );
          final setter = _findConcreteInstanceSetter(
            target.klass,
            propertyName,
          );
          ExtensionMemberCallable? extensionSetter;
          if (setter == null) {
            _noteOperatorReceiver(target, lhs.prefix, lhs);
            final found = environment.findExtensionMember(
              target,
              propertyName,
              setter: true,
            );
            if (found is ExtensionMemberCallable) extensionSetter = found;
          }
          if (setter != null) {
            setter.bind(target).call(this, [newValue], {});
          } else if (extensionSetter != null) {
            _noteOperatorReceiver(target, lhs.prefix, lhs);
            extensionSetter.call(this, [target, newValue], const {});
          } else if (!viaExtension &&
              target.klass.hasNonTrivialNoSuchMethod &&
              !target.klass.getInstanceFieldNames().contains(propertyName) &&
              !target.klass.bridgedProvides(propertyName, this)) {
            target.invokeNoSuchMethod(
              this,
              Invocation.setter(Symbol('$propertyName='), newValue),
            );
          } else if (viaExtension) {
            throw D4rtNoSuchMethodError(
              "Class '${target.klass.name}' has no instance setter '$propertyName='.",
            );
          } else {
            target.set(propertyName, newValue, this);
          }
          return newValue; // Compound returns new value
        }
      } else if (target is InterpretedClass) {
        if (operatorType == '=') {
          // Simple assignment: Class.property = rhsValue
          final staticSetter = target.findStaticSetter(propertyName);
          if (staticSetter != null) {
            staticSetter.call(this, [rhsValue], {});
          } else {
            // Assign directly to static field if no setter
            target.setStaticField(propertyName, rhsValue);
          }
          return rhsValue; // Simple Assignment returns RHS value
        } else {
          // Compound assignment: Class.property op= rhsValue
          Object? currentValue;
          final staticGetter = target.findStaticGetter(propertyName);
          if (staticGetter != null) {
            currentValue = staticGetter.call(this, [], {});
          } else {
            try {
              currentValue = target.getStaticField(propertyName);
            } catch (_) {
              throw RuntimeD4rtException(
                "Cannot get value for compound assignment on static member '$propertyName'. No getter or field found.",
              );
            }
          }
          Object? newValue = computeCompoundValue(
            currentValue,
            rhsValue,
            operatorType,
          );
          final staticSetter = target.findStaticSetter(propertyName);
          if (staticSetter != null) {
            staticSetter.call(this, [newValue], {});
          } else {
            target.setStaticField(propertyName, newValue);
          }
          return newValue; // Compound returns new value
        }
      } else if (target is BridgedClass) {
        final bridgedClass = target;
        if (operatorType == '=') {
          // Simple assignment: BridgedClass.property = rhsValue
          final staticSetter = bridgedClass.findStaticSetterAdapter(
            propertyName,
          );
          if (staticSetter == null) {
            throw RuntimeD4rtException(
              "Bridged class '${bridgedClass.name}' has no static setter named '$propertyName'.",
            );
          }
          if (Logger.isDebug) {
            Logger.debug(
              "[Assignment] Assigning to static bridged property '${bridgedClass.name}.$propertyName' via setter adapter.",
            );
          }
          staticSetter(this, rhsValue);
          return rhsValue; // Simple Assignment returns RHS value
        } else {
          // Compound assignment: BridgedClass.property op= rhsValue
          // 1. Get current static value
          final staticGetter = bridgedClass.findStaticGetterAdapter(
            propertyName,
          );
          if (staticGetter == null) {
            throw RuntimeD4rtException(
              "Cannot perform compound assignment on static '${bridgedClass.name}.$propertyName': No static getter found.",
            );
          }
          final currentValue = staticGetter(this);
          // 2. Calculate new value
          Object? newValue = computeCompoundValue(
            currentValue,
            rhsValue,
            operatorType,
          );
          // 3. Set new static value
          final staticSetter = bridgedClass.findStaticSetterAdapter(
            propertyName,
          );
          if (staticSetter == null) {
            // Should have been caught by getter check, but defensive programming
            throw RuntimeD4rtException(
              "Cannot perform compound assignment on static '${bridgedClass.name}.$propertyName': No static setter found after getter.",
            );
          }
          if (Logger.isDebug) {
            Logger.debug(
              "[Assignment] Compound assigning to static bridged property '${bridgedClass.name}.$propertyName' via setter adapter.",
            );
          }
          staticSetter(this, newValue);
          return newValue; // Compound returns new value
        }
      } else if (target is InterpretedExtension) {
        final extension = target;
        if (operatorType == '=') {
          // Simple assignment: Extension.staticField = rhsValue
          final staticSetter = extension.findStaticSetter(propertyName);
          if (staticSetter != null) {
            staticSetter.call(this, [rhsValue], {});
            if (Logger.isDebug) {
              Logger.debug(
                "[Assignment] Assigned to static extension property '${extension.name ?? '<unnamed>'}.$propertyName' via setter.",
              );
            }
          } else if (extension.staticFields.containsKey(propertyName)) {
            extension.setStaticField(propertyName, rhsValue);
            if (Logger.isDebug) {
              Logger.debug(
                "[Assignment] Assigned to static extension field '${extension.name ?? '<unnamed>'}.$propertyName'.",
              );
            }
          } else {
            throw RuntimeD4rtException(
              "Extension '${extension.name ?? '<unnamed>'}' has no static setter or field named '$propertyName'.",
            );
          }
          return rhsValue;
        } else {
          // Compound assignment: Extension.property op= rhsValue
          // 1. Get current value
          Object? currentValue;
          final staticGetter = extension.findStaticGetter(propertyName);
          if (staticGetter != null) {
            currentValue = staticGetter.call(this, [], {});
          } else if (extension.staticFields.containsKey(propertyName)) {
            currentValue = extension.getStaticField(propertyName);
          } else {
            throw RuntimeD4rtException(
              "Cannot get value for compound assignment on static extension member '$propertyName'. No getter or field found.",
            );
          }
          // 2. Calculate new value
          Object? newValue = computeCompoundValue(
            currentValue,
            rhsValue,
            operatorType,
          );
          // 3. Set new value
          final staticSetter = extension.findStaticSetter(propertyName);
          if (staticSetter != null) {
            staticSetter.call(this, [newValue], {});
          } else if (extension.staticFields.containsKey(propertyName)) {
            extension.setStaticField(propertyName, newValue);
          } else {
            throw RuntimeD4rtException(
              "Cannot set value for compound assignment on static extension member '$propertyName'. No setter or field found.",
            );
          }
          return newValue;
        }
      } else if (toBridgedInstance(target).$2) {
        if (rhsValue is BridgedEnumValue) {
          rhsValue = rhsValue.nativeValue;
        } else if (rhsValue is BridgedInstance) {
          // GEN-079: Unwrap BridgedInstance for native setter calls
          rhsValue = rhsValue.nativeObject;
        }
        final bridgedInstance = toBridgedInstance(target).$1!;

        final setterAdapter = bridgedInstance.bridgedClass
            .findInstanceSetterAdapter(propertyName);

        if (setterAdapter != null) {
          if (operatorType == '=') {
            // Simple assignment: bridgedInstance.property = value
            if (Logger.isDebug) {
              Logger.debug(
                "[Assignment - SPropertyAccess] Assigning to bridged instance property '${bridgedInstance.bridgedClass.name}.$propertyName' via setter adapter.",
              );
            }
            // Wrap with withActiveVisitor so D4 helpers can resolve the
            // visitor for interface proxy creation when coercing args.
            D4.withActiveVisitor<void>(
              this,
              () => setterAdapter(this, bridgedInstance.nativeObject, rhsValue),
            );
            return rhsValue; // Simple assignment returns RHS value
          } else {
            // Compound assignment: bridgedInstance.property op= value
            // 1. Get current value (requires a getter adapter)
            final getterAdapter = bridgedInstance.bridgedClass
                .findInstanceGetterAdapter(propertyName);
            if (getterAdapter == null) {
              throw RuntimeD4rtException(
                "Cannot perform compound assignment on '${bridgedInstance.bridgedClass.name}.$propertyName': No getter adapter found.",
              );
            }
            final currentValue = getterAdapter(
              this,
              bridgedInstance.nativeObject,
            );
            // 2. Calculate new value
            Object? newValue = computeCompoundValue(
              currentValue,
              rhsValue,
              operatorType,
            );
            // 3. Set new value via setter adapter
            if (Logger.isDebug) {
              Logger.debug(
                "[Assignment - SPropertyAccess] Compound assigning to bridged instance property '${bridgedInstance.bridgedClass.name}.$propertyName' via setter adapter.",
              );
            }
            // Wrap with withActiveVisitor so D4 helpers can resolve the
            // visitor for interface proxy creation when coercing args.
            D4.withActiveVisitor<void>(
              this,
              () => setterAdapter(this, bridgedInstance.nativeObject, newValue),
            );
            return newValue; // Compound assignment returns new value
          }
        } else {
          // 1401-TODO #7 (F9): SPrefixedIdentifier variant — same shape
          // as the SPropertyAccess branch above. The script's
          // `renderObject.onLayout = …` may be parsed as a prefixed
          // identifier; if the bridge has no `onLayout` setter, check
          // the native↔interpreted reverse map for a script-defined
          // setter/field on the wrapping InterpretedInstance.
          final interpretedObj = D4.interpretedForNative(
            bridgedInstance.nativeObject,
          );
          if (interpretedObj is InterpretedInstance) {
            final scriptSetter = interpretedObj.klass.findInstanceSetter(
              propertyName,
            );
            final hasField = interpretedObj.klass
                .getInstanceFieldNames()
                .contains(propertyName);
            if (scriptSetter != null || hasField) {
              if (operatorType == '=') {
                if (scriptSetter != null) {
                  scriptSetter.bind(interpretedObj).call(this, [rhsValue], {});
                } else {
                  interpretedObj.set(propertyName, rhsValue, this);
                }
                return rhsValue;
              } else {
                final getter = interpretedObj.klass.findInstanceGetter(
                  propertyName,
                );
                final Object? currentValue = getter != null
                    ? getter.bind(interpretedObj).call(this, [], {})
                    : interpretedObj.get(propertyName);
                final Object? newValue = computeCompoundValue(
                  currentValue,
                  rhsValue,
                  operatorType,
                );
                if (scriptSetter != null) {
                  scriptSetter.bind(interpretedObj).call(this, [newValue], {});
                } else {
                  interpretedObj.set(propertyName, newValue, this);
                }
                return newValue;
              }
            }
          }
          // No setter adapter found and no script-defined fallback: an
          // extension setter may still apply (`extension on Object?`).
          final viaExtension = _tryExtensionPropertyAssign(
            target,
            propertyName,
            operatorType,
            rhsValue,
            lhs.prefix,
            lhs,
          );
          if (viaExtension.$1) return viaExtension.$2;
          throw RuntimeD4rtException(
            "Cannot assign to property '$propertyName' on bridged instance of '${bridgedInstance.bridgedClass.name}': No setter adapter found.",
          );
        }
      } else if (target is InterpretedExtensionTypeInstance) {
        // DFUB4: assignment to an extension-type setter (prefixed identifier).
        if (operatorType == '=') {
          target.set(propertyName, rhsValue, this);
          return rhsValue;
        } else {
          final currentValue = target.get(propertyName, this);
          final newValue = computeCompoundValue(
            currentValue,
            rhsValue,
            operatorType,
          );
          target.set(propertyName, newValue, this);
          return newValue;
        }
      } else if (target is Environment) {
        final setterKey = Environment.setterKey(propertyName);
        final setterEnv = target.findDefiningEnvironment(setterKey);
        if (setterEnv != null) {
          final setter = setterEnv.getRawValueIfDefined(setterKey);
          if (setter is Callable) {
            Object? valueToSet = rhsValue;
            if (operatorType != '=') {
              final current = target.get(propertyName);
              valueToSet = computeCompoundValue(
                current,
                rhsValue,
                operatorType,
              );
            }
            setter.call(this, [valueToSet], const {});
            return valueToSet;
          }
        }
        final propEnv = target.findDefiningEnvironment(propertyName);
        final binding =
            propEnv != null && propEnv.isDefinedLocally(propertyName)
            ? propEnv.getRawValueIfDefined(propertyName)
            : null;
        if (binding is LibraryProperty) {
          final setter = binding.setter;
          if (setter == null) {
            throw RuntimeD4rtException(
              'Cannot assign to "$propertyName": it has no setter.',
            );
          }
          Object? valueToSet = rhsValue;
          if (operatorType != '=') {
            final current = binding.getter?.call(this, const [], const {});
            valueToSet = computeCompoundValue(current, rhsValue, operatorType);
          }
          setter.call(this, [valueToSet], const {});
          return valueToSet;
        }
        if (operatorType == '=') {
          target.assign(propertyName, rhsValue);
          return rhsValue;
        } else {
          final currentValue = target.get(propertyName);
          final newValue = computeCompoundValue(
            currentValue,
            rhsValue,
            operatorType,
          );
          target.assign(propertyName, newValue);
          return newValue;
        }
      } else if (target is InterpretedRecord) {
        final viaExtension = _tryExtensionPropertyAssign(
          target,
          propertyName,
          operatorType,
          rhsValue,
          lhs.prefix,
          lhs,
        );
        if (viaExtension.$1) return viaExtension.$2;
        throw D4rtNoSuchMethodError(
          "Record has no instance setter '$propertyName='.",
        );
      } else {
        throw RuntimeD4rtException(
          "Assignment target must be an instance or class for SPrefixedIdentifier, got ${target?.runtimeType}.",
        );
      }
    } else {
      if (lhs is SIndexExpression) {
        final targetValue = lhs.target?.accept<Object?>(this);
        // Dart null-shorting: `a?[i] = v` evaluates to null when `a` is
        // null — index and value are not evaluated. (Mirrors the read path
        // in visitIndexExpression.)
        if (targetValue == null && lhs.isNullAware) return null;
        if (targetValue is ExtensionOverrideValue &&
            targetValue.receiver == null &&
            lhs.isNullAware) {
          return null;
        }
        final rawIndexValue = lhs.index!.accept<Object?>(this);
        // Unwrap BridgedEnumValue for Map key operations
        final indexValue = rawIndexValue is BridgedEnumValue
            ? rawIndexValue.nativeValue
            : rawIndexValue;

        // ghissues53: `E(x)[i] op= v` - the extension's own `[]`/`[]=`.
        if (targetValue is ExtensionOverrideValue) {
          final writeMember = targetValue.extension.findMember('[]=');
          if (writeMember is! ExtensionMemberCallable) {
            throw RuntimeD4rtException(
              "The extension '${targetValue.extensionName}' does not declare an index-set operator '[]='.",
            );
          }
          if (operatorType == '=') {
            _callOverrideMember(targetValue, writeMember, [
              indexValue,
              rhsValue,
            ]);
            return rhsValue;
          }
          final readMember = targetValue.extension.findMember('[]');
          if (readMember is! ExtensionMemberCallable) {
            throw RuntimeD4rtException(
              "The extension '${targetValue.extensionName}' does not declare an index operator '[]'.",
            );
          }
          final current = _callOverrideMember(targetValue, readMember, [
            indexValue,
          ]);
          final newValue = computeCompoundValue(
            current,
            rhsValue,
            operatorType,
          );
          _callOverrideMember(targetValue, writeMember, [indexValue, newValue]);
          return newValue;
        }

        // ghissues70: the LHS fact names the extension for `[]=`.
        if (_extensionFactOf(lhs) != null) {
          _noteOperatorReceiver(targetValue, lhs.target, lhs);
          final writeMember = environment.findExtensionMember(
            targetValue,
            '[]=',
          );
          if (writeMember is ExtensionMemberCallable &&
              writeMember.isOperator) {
            if (operatorType == '=') {
              writeMember.call(this, [targetValue, indexValue, rhsValue], const {});
              return rhsValue;
            }
            final readMember = environment.findExtensionMember(
              targetValue,
              '[]',
            );
            if (readMember is ExtensionMemberCallable &&
                readMember.isOperator) {
              _noteOperatorReceiver(targetValue, lhs.target, lhs);
              final current = readMember.call(
                this,
                [targetValue, indexValue],
                const {},
              );
              final newValue = computeCompoundValue(
                current,
                rhsValue,
                operatorType,
                preferExtensionOp: _staticReturnTypePrefersExtensionOp(
                  readMember,
                ),
              );
              _noteOperatorReceiver(targetValue, lhs.target, lhs);
              writeMember.call(
                this,
                [targetValue, indexValue, newValue],
                const {},
              );
              return newValue;
            }
          }
        }

        // Determine the value to actually assign
        Object? finalValueToAssign;
        if (operatorType == '=') {
          finalValueToAssign = rhsValue; // Simple assignment
        } else {
          // Compound assignment (e.g., list[i] += 10)
          // 1. Get current value using index operator []
          Object? currentValue;
          if (targetValue is Map) {
            currentValue = targetValue[indexValue];
          } else if (targetValue is List && indexValue is int) {
            if (indexValue < 0 || indexValue >= targetValue.length) {
              throw indexRangeError(indexValue, targetValue.length);
            }
            currentValue = targetValue[indexValue];
          } else if (targetValue is InterpretedInstance) {
            // Check for class operator [] method for reading current value
            final operatorMethod = targetValue.findOperator('[]');
            if (operatorMethod != null) {
              try {
                currentValue = operatorMethod.bind(targetValue).call(this, [
                  indexValue,
                ], {});
              } on ReturnException catch (e) {
                currentValue = e.value;
              } catch (e) {
                throw RuntimeD4rtException(
                  "Error executing class operator '[]' for compound read: $e",
                );
              }
            } else {
              // No class operator found, try extensions
              try {
                _noteOperatorReceiver(targetValue, lhs.target, lhs);
                final extensionGetter = environment.findExtensionMember(
                  targetValue,
                  '[]',
                );
                if (extensionGetter is ExtensionMemberCallable &&
                    extensionGetter.isOperator) {
                  final extensionPositionalArgs = [targetValue, indexValue];
                  try {
                    currentValue = extensionGetter.call(
                      this,
                      extensionPositionalArgs,
                      {},
                    );
                  } on ReturnException catch (e) {
                    currentValue = e.value;
                  } catch (e) {
                    throw RuntimeD4rtException(
                      "Error executing extension operator '[]' for compound read: $e",
                    );
                  }
                } else {
                  throw RuntimeD4rtException(
                    'Cannot read current value for compound index assignment on ${targetValue.klass.name}: No operator [] found (class or extension).',
                  );
                }
              } on RuntimeD4rtException catch (e) {
                throw RuntimeD4rtException(
                  'Cannot read current value for compound index assignment on ${targetValue.klass.name}: ${e.message}',
                );
              }
            }
          } else if (targetValue is BoundSuper) {
            currentValue = _invokeSuperIndexGet(targetValue, indexValue);
          } else if (toBridgedInstance(targetValue).$2) {
            // Handle BridgedInstance for reading current value via [] operator
            final bridgedInstance = toBridgedInstance(targetValue).$1!;
            final bridgedClass = bridgedInstance.bridgedClass;
            final operatorName = '[]';

            final methodAdapter = bridgedClass.findInstanceMethodAdapter(
              operatorName,
            );
            if (methodAdapter != null) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[visitAssignmentExpression-Index] Found bridged operator '$operatorName' for ${bridgedClass.name}. Calling adapter for compound read...",
                );
              }
              try {
                currentValue = methodAdapter(
                  this,
                  bridgedInstance.nativeObject,
                  [indexValue],
                  {},
                  null,
                );
              } catch (e, s) {
                Logger.error(
                  "[visitAssignmentExpression-Index] Native exception during bridged operator '$operatorName' read on ${bridgedClass.name}: $e\\n$s",
                );
                throw RuntimeD4rtException(
                  "Native error during bridged operator '$operatorName' read on ${bridgedClass.name}: $e",
                  originalException: e,
                  originalStackTrace: s,
                );
              }
            } else {
              throw RuntimeD4rtException(
                'Cannot read current value for compound index assignment on ${bridgedClass.name}: No bridged operator [] found.',
              );
            }
          } else {
            try {
              _noteOperatorReceiver(targetValue, lhs.target, lhs);
              final extensionGetter = environment.findExtensionMember(
                targetValue,
                '[]',
              );
              if (extensionGetter is ExtensionMemberCallable &&
                  extensionGetter.isOperator) {
                final extensionPositionalArgs = [targetValue, indexValue];
                try {
                  currentValue = extensionGetter.call(
                    this,
                    extensionPositionalArgs,
                    {},
                  );
                } on ReturnException catch (e) {
                  currentValue = e.value;
                } // Handle potential returns
                catch (e) {
                  throw RuntimeD4rtException(
                    "Error executing extension operator '[]' for compound read: $e",
                  );
                }
              } else {
                throw RuntimeD4rtException(
                  'Cannot read current value for compound index assignment on type ${targetValue?.runtimeType}: No standard or extension operator [] found.',
                );
              }
            } on RuntimeD4rtException catch (e) {
              throw RuntimeD4rtException(
                'Cannot read current value for compound index assignment on type ${targetValue?.runtimeType}: ${e.message}',
              );
            }
          }

          // 2. Calculate the new value
          finalValueToAssign = computeCompoundValue(
            currentValue,
            rhsValue,
            operatorType,
          );
        }

        // Now, perform the assignment with finalValueToAssign
        if (targetValue is Map) {
          targetValue[indexValue] = finalValueToAssign;
          return finalValueToAssign;
        } else if (targetValue is List && indexValue is int) {
          if (indexValue < 0 || indexValue >= targetValue.length) {
            throw indexRangeError(indexValue, targetValue.length);
          }
          targetValue[indexValue] = finalValueToAssign;
          return finalValueToAssign;
        } else if (targetValue is InterpretedInstance) {
          // Check for class operator []= method
          final operatorMethod = targetValue.findOperator('[]=');
          if (operatorMethod != null) {
            if (Logger.isDebug) {
              Logger.debug(
                "[visitAssignmentExpression-Index] Found class operator '[]=' on ${targetValue.klass.name}. Calling...",
              );
            }
            try {
              operatorMethod.bind(targetValue).call(this, [
                indexValue,
                finalValueToAssign,
              ], {});
              return finalValueToAssign;
            } on ReturnException catch (_) {
              return finalValueToAssign; // []= should not return a value, but assignment expression returns assigned value
            } catch (e) {
              throw RuntimeD4rtException(
                "Error executing class operator '[]=': $e",
              );
            }
          } else {
            // No class operator found, try extensions
            const operatorName = '[]=';
            try {
              _noteOperatorReceiver(targetValue, lhs.target, lhs);
              final extensionSetter = environment.findExtensionMember(
                targetValue,
                operatorName,
              );
              if (extensionSetter is ExtensionMemberCallable &&
                  extensionSetter.isOperator) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[Assignment] Found extension operator '[]=' for ${targetValue.klass.name}. Calling...",
                  );
                }
                // Args: receiver (targetValue), index (indexValue), value (finalValueToAssign)
                final extensionPositionalArgs = [
                  targetValue,
                  indexValue,
                  finalValueToAssign,
                ];
                try {
                  extensionSetter.call(this, extensionPositionalArgs, {});
                  // '[]=' operator should not return a meaningful value, but the assignment expression returns the assigned value
                  return finalValueToAssign;
                } catch (e) {
                  throw RuntimeD4rtException(
                    "Error executing extension operator '[]=': $e",
                  );
                }
              } else {
                throw RuntimeD4rtException(
                  'Cannot assign to index on ${targetValue.klass.name}: No operator []= found (class or extension).',
                );
              }
            } on RuntimeD4rtException catch (findError) {
              throw RuntimeD4rtException(
                'Cannot assign to index on ${targetValue.klass.name}: ${findError.message}',
              );
            }
          }
        } else if (targetValue is BoundSuper) {
          _invokeSuperIndexSet(targetValue, indexValue, finalValueToAssign);
          return finalValueToAssign;
        } else if (targetValue is InterpretedExtensionTypeInstance) {
          // DFUB9: index-set operator `[]=` declared on an extension type.
          final operatorMethod = targetValue.extensionType.methods['[]='];
          if (operatorMethod != null) {
            if (Logger.isDebug) {
              Logger.debug(
                "[visitAssignmentExpression-Index] Found extension-type operator '[]=' on ${targetValue.extensionType.name}. Calling...",
              );
            }
            try {
              operatorMethod.bind(targetValue).call(this, [
                indexValue,
                finalValueToAssign,
              ], {});
              return finalValueToAssign;
            } on ReturnException catch (_) {
              return finalValueToAssign;
            } catch (e) {
              throw RuntimeD4rtException(
                "Error executing extension-type operator '[]=': $e",
              );
            }
          }
          throw RuntimeD4rtException(
            'Cannot assign to index on extension type '
            '${targetValue.extensionType.name}: No operator []= found.',
          );
        } else if (toBridgedInstance(targetValue).$2) {
          final bridgedInstance = toBridgedInstance(targetValue).$1!;
          final bridgedClass = bridgedInstance.bridgedClass;
          final operatorName = '[]=';

          final methodAdapter = bridgedClass.findInstanceMethodAdapter(
            operatorName,
          );
          if (methodAdapter != null) {
            if (Logger.isDebug) {
              Logger.debug(
                "[visitAssignmentExpression-Index] Found bridged operator '$operatorName' for ${bridgedClass.name}. Calling adapter...",
              );
            }
            try {
              methodAdapter(
                this,
                bridgedInstance.nativeObject,
                [indexValue, finalValueToAssign],
                {},
                null,
              );
              return finalValueToAssign;
            } catch (e, s) {
              Logger.error(
                "[visitAssignmentExpression-Index] Native exception during bridged operator '$operatorName' on ${bridgedClass.name}: $e\\n$s",
              );
              throw RuntimeD4rtException(
                "Native error during bridged operator '$operatorName' on ${bridgedClass.name}: $e",
                originalException: e,
                originalStackTrace: s,
              );
            }
          }
          throw RuntimeD4rtException(
            "[Bridged operator '$operatorName' not found directly for ${bridgedClass.name}. Trying extensions.",
          );
        } else {
          const operatorName = '[]=';
          try {
            _noteOperatorReceiver(targetValue, lhs.target, lhs);
            final extensionSetter = environment.findExtensionMember(
              targetValue,
              operatorName,
            );
            if (extensionSetter is ExtensionMemberCallable &&
                extensionSetter.isOperator) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[Assignment] Found extension operator '[]=' for type ${targetValue?.runtimeType}. Calling...",
                );
              }
              // Args: receiver (targetValue), index (indexValue), value (finalValueToAssign)
              final extensionPositionalArgs = [
                targetValue,
                indexValue,
                finalValueToAssign,
              ];
              try {
                extensionSetter.call(this, extensionPositionalArgs, {});
                // '[]=' operator should not return a meaningful value, but the assignment expression returns the assigned value
                return finalValueToAssign;
              } catch (e) {
                throw RuntimeD4rtException(
                  "Error executing extension operator '[]=': $e",
                );
              }
            } // else: No suitable extension operator found, fall through
            if (Logger.isDebug) {
              Logger.debug(
                "[Assignment] No suitable extension operator '[]=' found for type ${targetValue?.runtimeType}.",
              );
            }
          } on RuntimeD4rtException catch (findError) {
            if (Logger.isDebug) {
              Logger.debug(
                "[Assignment] No extension member '[]=' found for type ${targetValue?.runtimeType}. Error: ${findError.message}",
              );
            }
            // Fall through to the final error
          }

          // If neither standard nor extension assignment worked
          throw RuntimeD4rtException(
            'Unsupported target for index assignment: ${targetValue?.runtimeType}',
          );
        }
      } else {
        throw UnimplementedD4rtException(
          'Assignation à une cible non gérée: ${lhs.runtimeType}',
        );
      }
    }
  }

  /// Builds the [Invocation] a `noSuchMethod` fallback receives for a method
  /// call, preserving explicit type arguments as [Invocation.genericMethod].
  Invocation _methodInvocationForNoSuchMethod(
    SMethodInvocation node,
    String methodName,
    List<Object?> positionalArgs,
    Map<String, Object?> namedArgs,
  ) {
    final namedSymbols = namedArgs.map(
      (key, value) => MapEntry(Symbol(key), value),
    );
    final typeArgsNode = node.typeArguments;
    if (typeArgsNode != null && typeArgsNode.arguments.isNotEmpty) {
      final typeArguments = typeArgsNode.arguments
          .map(
            (typeNode) =>
                _resolveTypeAnnotation(typeNode, preserveTypeArguments: true),
          )
          .toList();
      if (typeArguments.isNotEmpty) {
        return Invocation.genericMethod(
          Symbol(methodName),
          typeArguments,
          positionalArgs,
          namedSymbols,
        );
      }
    }
    return Invocation.method(
      Symbol(methodName),
      positionalArgs,
      namedSymbols,
    );
  }

  @override
  Object? visitMethodInvocation(SMethodInvocation node) {
    Object? calleeValue;
    Object? targetValue; // Keep track of the target object/class
    // Argument lists - declared here, evaluated later if needed

    // Determine if this is a conditional call by checking the operator field
    final isNullAware = node.operator == '?.';

    if (node.target == null) {
      // Simple function call (or class constructor call)
      calleeValue = node.methodName!.accept<Object?>(this);
      targetValue = null; // No target
    } else {
      // Property/Method call on a target (instance or class).
      // Save and clear context type args while evaluating the receiver so an
      // inner call (e.g. `.foo("x")` in `C<bool> c = .foo("x").cast()`) does
      // not consume the outer expression's context type.
      final savedTargetCtx = saveAndClearContextTypeArgs();
      try {
        targetValue = node.target!.accept<Object?>(this);
      } finally {
        restoreContextTypeArgs(savedTargetCtx);
      }

      // SCB14 — `await` in RECEIVER position, e.g. `(await f).join(',')`.
      // Why: evaluating the target can suspend, and the sentinel must travel
      // back up to the statement machine so it can re-enter this statement once
      // the future completes. Without this the sentinel is treated as an
      // ordinary receiver and surfaces as "Undefined property or method '<x>'
      // on AsyncSuspensionRequest". The argument lists below already propagate
      // (see the `_evaluateArgumentsAsync` sites); the receiver slot did not.
      // Matches the idiom used by visitIndexExpression.
      if (targetValue is AsyncSuspensionRequest) return targetValue;

      noteExtensionReceiver(targetValue, node.target!, node);

      final methodName = node.methodName!.name;

      // Null safety support: if the target is null and the call is null-aware, return null
      if (targetValue == null) {
        if (isNullAware) {
          return null;
        }
        // C21 — Dart null-shorting: when an inner selector in this chain
        // uses `?.` (e.g. `a?.b.c()` where `a == null`), the outer `.c()`
        // must short-circuit to null instead of throwing. The chain
        // terminates at parentheses or non-selector expressions.
        if (_chainHasNullAwareSelector(node.target)) {
          return null;
        }
        final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
        if (evaluationResult is AsyncSuspensionRequest) {
          return evaluationResult;
        }
        final (positionalArgs, namedArgs) =
            evaluationResult as (List<Object?>, Map<String, Object?>);
        List<RuntimeType>? evaluatedTypeArguments;
        final typeArgsNode = node.typeArguments;
        if (typeArgsNode != null) {
          evaluatedTypeArguments = typeArgsNode.arguments
              .map(
                (typeNode) => _resolveTypeAnnotation(
                  typeNode,
                  preserveTypeArguments: true,
                ),
              )
              .toList();
        }

        if (methodName == 'toString' &&
            positionalArgs.isEmpty &&
            namedArgs.isEmpty) {
          return 'null';
        }
        if (methodName == 'noSuchMethod' &&
            positionalArgs.length == 1 &&
            namedArgs.isEmpty &&
            positionalArgs[0] is Invocation) {
          return null.noSuchMethod(positionalArgs[0] as Invocation);
        }
        if (methodName == '==' &&
            positionalArgs.length == 1 &&
            namedArgs.isEmpty) {
          return positionalArgs[0] == null;
        }

        final extensionCallable = environment.findExtensionMember(
          null,
          methodName,
          visitor: this,
        );
        if (extensionCallable is ExtensionMemberCallable) {
          try {
            return extensionCallable.call(
              this,
              [null, ...positionalArgs],
              namedArgs,
              evaluatedTypeArguments,
            );
          } on ReturnException catch (e) {
            return e.value;
          }
        }

        throw D4rtNoSuchMethodError(
          "Cannot invoke method '$methodName' on null. Use '?.' for null-aware method invocation.",
        );
      }

      // ghissues53: `E(x)?.m(...)` - the extension's own member, with
      // null-shorting on a null receiver before arguments are evaluated.
      if (targetValue is ExtensionOverrideValue) {
        if (targetValue.receiver == null && isNullAware) return null;
        final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
        if (evaluationResult is AsyncSuspensionRequest) {
          return evaluationResult;
        }
        final (positionalArgs, namedArgs) =
            evaluationResult as (List<Object?>, Map<String, Object?>);
        final typeArgsNode = node.typeArguments;
        final evaluatedTypeArguments = typeArgsNode?.arguments
            .map(
              (typeNode) =>
                  _resolveTypeAnnotation(typeNode, preserveTypeArguments: true),
            )
            .toList();
        return _callOverrideMember(
          targetValue,
          targetValue.member(methodName),
          positionalArgs,
          namedArgs,
          evaluatedTypeArguments,
        );
      }

      // ghissues70: the fact names the extension Dart picked by the
      // target's static type - it wins over the runtime type's own method
      // of the same name. The member is confirmed before arguments are
      // evaluated, so a miss falls through to the ordinary dispatch with
      // arguments still unevaluated.
      if (_extensionFactOf(node) != null) {
        final member = environment.findExtensionMember(
          targetValue,
          methodName,
        );
        if (member is ExtensionMemberCallable &&
            !member.isGetter &&
            !member.isSetter) {
          final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
          if (evaluationResult is AsyncSuspensionRequest) {
            return evaluationResult;
          }
          final (positionalArgs, namedArgs) =
              evaluationResult as (List<Object?>, Map<String, Object?>);
          final typeArgsNode = node.typeArguments;
          final evaluatedTypeArguments = typeArgsNode?.arguments
              .map(
                (typeNode) =>
                    _resolveTypeAnnotation(typeNode, preserveTypeArguments: true),
              )
              .toList();
          // Re-note: evaluating arguments may have noted another receiver.
          noteExtensionReceiver(targetValue, node.target!, node);
          try {
            return member.call(
              this,
              [targetValue, ...positionalArgs],
              namedArgs,
              evaluatedTypeArguments,
            );
          } on ReturnException catch (e) {
            return e.value;
          }
        }
      }

      // Fast path for core `num` instance methods (Dart extensions cannot
      // shadow built-in instance members, so skipping extension + bridge
      // wrapping is semantically exact and avoids per-call allocations).
      if (targetValue is num && node.typeArguments == null) {
        final args = node.argumentList?.arguments;
        if (args == null || args.isEmpty) {
          switch (methodName) {
            case 'toDouble':
              return targetValue.toDouble();
            case 'toInt':
              return targetValue.toInt();
            case 'abs':
              return targetValue.abs();
            case 'round':
              return targetValue.round();
            case 'floor':
              return targetValue.floor();
            case 'ceil':
              return targetValue.ceil();
          }
        } else if (methodName == 'clamp' &&
            args.length == 2 &&
            args[0] is! SNamedArgument &&
            args[1] is! SNamedArgument) {
          final lo = args[0].accept<Object?>(this);
          if (lo is AsyncSuspensionRequest) return lo;
          final hi = args[1].accept<Object?>(this);
          if (hi is AsyncSuspensionRequest) return hi;
          if (lo is num && hi is num) {
            return targetValue.clamp(lo, hi);
          }
        }
      }

      // BLOCK FOR HANDLING PREFIXED IMPORTS
      if (targetValue is Environment) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SMethodInvocation] Target is an Environment (prefixed import '${node.target!.toString()}'). Looking for method '$methodName' in this environment.",
          );
        }
        try {
          calleeValue = targetValue.get(methodName);
          // The 'targetValue' for the call will be null because this is not an instance method on the environment itself,
          // but a function retrieved from this environment.
          // Functions obtained in this way are already "autonomous" or correctly bound if they come from classes.
        } on DeferredLibraryNotLoadedD4rtException {
          rethrow;
        } on RuntimeD4rtException catch (e) {
          final moduleName = node.target is SSimpleIdentifier
              ? (node.target as SSimpleIdentifier).name
              : node.target.toString();
          throw RuntimeD4rtException(
            "Method '$methodName' not found in imported module '$moduleName'. Error: ${e.message}",
          );
        }
        // calleeValue is now the function/method of the imported module.
        // The call logic will be handled in the final visitMethodInvocation.
      } else if (targetValue is InterpretedInstance) {
        // Instance method call
        try {
          // Get should return the BOUND method. Pass `this` so member lookup
          // can reach the visitor-gated resolution paths — notably the SDK
          // collection-mixin helpers (`SdkMixinHelpers`), which supply the
          // inherited `List`/`Set`/`Map` algorithms for an interpreted class
          // extending or mixing in `ListMixin` & co. Without a visitor those
          // helpers were invisible to a method call (`interceptors.add(...)`
          // failed) even though property access resolved them.
          calleeValue = targetValue.getForInvocation(
            methodName,
            visitor: this,
          );
          if (Logger.isDebug) {
            Logger.debug(
              "[SMethodInvocation] Found direct instance member '$methodName' on ${targetValue.klass.name}. Type: ${calleeValue?.runtimeType}",
            );
          }
        } on RuntimeD4rtException catch (e) {
          if (e is UndefinedMemberD4rtException && e.memberName == methodName) {
            if (Logger.isDebug) {
              Logger.debug(
                "[SMethodInvocation] Direct instance method '$methodName' failed/not found on ${targetValue.klass.name}. Error: ${e.message}. Trying extension method...",
              );
            }
            try {
              final extensionCallable = _findExtensionMemberWithObjectFallback(
                targetValue,
                methodName,
              );

              if (extensionCallable is ExtensionMemberCallable &&
                  !extensionCallable
                      .isOperator && // Ensure it's a regular method
                  !extensionCallable.isGetter &&
                  !extensionCallable.isSetter) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[SMethodInvocation] Found extension method '$methodName'. Evaluating args and calling...",
                  );
                }

                // Evaluate arguments (must be done here as direct call failed)
                final evaluationResult = _evaluateArgumentsAsync(
                  node.argumentList,
                );
                if (evaluationResult is AsyncSuspensionRequest) {
                  return evaluationResult; // Propagate suspension
                }
                final (positionalArgs, namedArgs) =
                    evaluationResult as (List<Object?>, Map<String, Object?>);
                List<RuntimeType>? evaluatedTypeArguments;
                final typeArgsNode = node.typeArguments;
                if (typeArgsNode != null) {
                  evaluatedTypeArguments = typeArgsNode.arguments
                      .map(
                        (typeNode) => _resolveTypeAnnotation(
                          typeNode,
                          preserveTypeArguments: true,
                        ),
                      )
                      .toList();
                }

                // Prepare arguments for extension method:
                // First arg is the receiver (the target instance)
                final extensionPositionalArgs = [
                  targetValue,
                  ...positionalArgs,
                ];

                // Call the extension method
                try {
                  // Return the result of the extension call directly
                  return extensionCallable.call(
                    this,
                    extensionPositionalArgs,
                    namedArgs,
                    evaluatedTypeArguments,
                  );
                } on ReturnException catch (returnExc) {
                  return returnExc.value;
                } catch (execError) {
                  throw RuntimeD4rtException(
                    "Error executing extension method '$methodName': $execError",
                  );
                }
              } else {
                // No suitable extension found - check for noSuchMethod
                if (Logger.isDebug) {
                  Logger.debug(
                    "[SMethodInvocation] Extension method '$methodName' not found or not applicable. Checking for noSuchMethod...",
                  );
                }

                // Bug-78 FIX: Check for noSuchMethod before throwing error
                final noSuchMethod = targetValue.klass.findInstanceMethod(
                  'noSuchMethod',
                );
                if (noSuchMethod != null) {
                  if (Logger.isDebug) {
                    Logger.debug(
                      "[SMethodInvocation] Found noSuchMethod on ${targetValue.klass.name}. Invoking...",
                    );
                  }

                  // Evaluate arguments for the noSuchMethod call
                  final evaluationResult = _evaluateArgumentsAsync(
                    node.argumentList,
                  );
                  if (evaluationResult is AsyncSuspensionRequest) {
                    return evaluationResult;
                  }
                  final (positionalArgs, namedArgs) =
                      evaluationResult as (List<Object?>, Map<String, Object?>);

                  final invocation = _methodInvocationForNoSuchMethod(
                    node,
                    methodName,
                    positionalArgs,
                    namedArgs,
                  );

                  final boundNoSuchMethod = noSuchMethod.bind(targetValue);
                  try {
                    return boundNoSuchMethod.call(this, [invocation], {});
                  } on ReturnException catch (returnExc) {
                    return returnExc.value;
                  }
                }

                throw D4rtNoSuchMethodError(
                  "Instance of '${targetValue.klass.name}' has no method named '$methodName' and no suitable extension method found. Original error: (${e.message})",
                );
              }
            } on RuntimeD4rtException catch (findError) {
              // Error during the findExtensionMember call itself
              if (Logger.isDebug) {
                Logger.debug(
                  "[SMethodInvocation] Error during extension lookup for '$methodName': ${findError.message}. Checking for noSuchMethod...",
                );
              }

              // Bug-78 FIX: Check for noSuchMethod before throwing error
              final noSuchMethod = targetValue.klass.findInstanceMethod(
                'noSuchMethod',
              );
              if (noSuchMethod != null) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[SMethodInvocation] Found noSuchMethod on ${targetValue.klass.name}. Invoking...",
                  );
                }

                // Evaluate arguments for the noSuchMethod call
                final evaluationResult = _evaluateArgumentsAsync(
                  node.argumentList,
                );
                if (evaluationResult is AsyncSuspensionRequest) {
                  return evaluationResult;
                }
                final (positionalArgs, namedArgs) =
                    evaluationResult as (List<Object?>, Map<String, Object?>);

                final invocation = _methodInvocationForNoSuchMethod(
                  node,
                  methodName,
                  positionalArgs,
                  namedArgs,
                );

                final boundNoSuchMethod = noSuchMethod.bind(targetValue);
                try {
                  return boundNoSuchMethod.call(this, [invocation], {});
                } on ReturnException catch (returnExc) {
                  return returnExc.value;
                }
              }

              throw RuntimeD4rtException(
                "Instance of '${targetValue.klass.name}' has no method named '$methodName'. Error during extension lookup: ${findError.message}. Original error: (${e.message})",
              );
            }
          } else {
            // The member exists and its own execution failed — rethrow.
            rethrow;
          }
        }
        // We check if it's callable later (if direct lookup succeeded)
      } else if (targetValue is InterpretedEnumValue) {
        try {
          // Get should return the BOUND method (or execute getter)
          // Pass the visitor to potentially execute getters
          calleeValue = targetValue.get(methodName, this);
          if (Logger.isDebug) {
            Logger.debug(
              "[SMethodInvocation] Found enum instance member '$methodName' on $targetValue. Type: ${calleeValue?.runtimeType}",
            );
          }
        } on RuntimeD4rtException catch (e) {
          // Try Extension Method if Direct Fails (similar to InterpretedInstance)
          if (e is UndefinedMemberD4rtException && e.memberName == methodName) {
            if (Logger.isDebug) {
              Logger.debug(
                "[SMethodInvocation] Direct enum method '$methodName' failed/not found on $targetValue. Error: ${e.message}. Trying extension method...",
              );
            }
            try {
              final extensionCallable = environment.findExtensionMember(
                targetValue,
                methodName,
              );
              if (extensionCallable is ExtensionMemberCallable &&
                  !extensionCallable.isOperator &&
                  !extensionCallable.isGetter &&
                  !extensionCallable.isSetter) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[SMethodInvocation] Found extension method '$methodName' for enum value. Evaluating args and calling...",
                  );
                }
                final evaluationResult = _evaluateArgumentsAsync(
                  node.argumentList,
                );
                if (evaluationResult is AsyncSuspensionRequest) {
                  return evaluationResult; // Propagate suspension
                }
                final (positionalArgs, namedArgs) =
                    evaluationResult as (List<Object?>, Map<String, Object?>);
                List<RuntimeType>?
                evaluatedTypeArguments; // Handle type args if needed

                final extensionPositionalArgs = [
                  targetValue,
                  ...positionalArgs,
                ];
                try {
                  return extensionCallable.call(
                    this,
                    extensionPositionalArgs,
                    namedArgs,
                    evaluatedTypeArguments,
                  );
                } on ReturnException catch (returnExc) {
                  return returnExc.value;
                } catch (execError) {
                  throw RuntimeD4rtException(
                    "Error executing extension method '$methodName' on enum value: $execError",
                  );
                }
              } else {
                if (methodName == 'toString') {
                  return targetValue.toString();
                } else if (methodName == 'runtimeType') {
                  return targetValue.runtimeType;
                }
                if (Logger.isDebug) {
                  Logger.debug(
                    "[SMethodInvocation] Extension method '$methodName' for enum value not found or not applicable. Rethrowing original error.",
                  );
                }
                throw D4rtNoSuchMethodError(
                  "Enum value '$targetValue' has no method named '$methodName' and no suitable extension method found. Original error: (${e.message})",
                );
              }
            } on RuntimeD4rtException catch (findError) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[SMethodInvocation] Error during extension lookup for '$methodName' on enum value: ${findError.message}. Rethrowing original error.",
                );
              }
              throw RuntimeD4rtException(
                "Enum value '$targetValue' has no method named '$methodName'. Error during extension lookup: ${findError.message}. Original error: (${e.message})",
              );
            }
          } else {
            rethrow; // Rethrow other errors from get()
          }
        }
      } else if (toBridgedInstance(targetValue) case (
        final bridgedInstance?,
        true,
      )) {
        final bridgedClass = bridgedInstance.bridgedClass;
        switch (methodName) {
          case 'toString':
            return targetValue.toString();
          default:
        }
        // Check target-level method interceptors (e.g. Listenable listener
        // identity tracking) before the bridged class method table.
        final adapter =
            D4.findTargetMethodInterceptor(
              methodName,
              bridgedInstance.nativeObject,
            ) ??
            bridgedClass.methods[methodName];

        if (adapter != null) {
          final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
          if (evaluationResult is AsyncSuspensionRequest) {
            return evaluationResult; // Propagate suspension
          }
          final (positionalArgs, namedArgs) =
              evaluationResult as (List<Object?>, Map<String, Object?>);

          // Plan E: forward script-supplied generic type arguments to the
          // bridged method adapter so interceptors (e.g. for
          // `Element.dependOnInheritedWidgetOfExactType<T>`) can act on `T`.
          List<RuntimeType>? evaluatedTypeArguments;
          final typeArgsNode = node.typeArguments;
          if (typeArgsNode != null) {
            evaluatedTypeArguments = typeArgsNode.arguments
                .map(
                  (typeNode) => _resolveTypeAnnotation(
                    typeNode,
                    preserveTypeArguments: true,
                  ),
                )
                .toList();
          }

          final prevVisitor = D4.pushActiveVisitor(this);
          try {
            return adapter(
              this,
              bridgedInstance.nativeObject,
              positionalArgs,
              namedArgs,
              evaluatedTypeArguments,
            );
          } on ReturnException catch (e) {
            // Native calls shouldn't throw ReturnException directly, but handle defensively
            return e.value;
          } catch (e, s) {
            // Mirror of the tom_d4rt removal.
            // The historical `findRenderObject` /
            // `'Cannot get renderObject of inactive element'` catch
            // that returned `null` has been REMOVED. Discovery sweep
            // across both projects' full corpora found ZERO
            // `[A8_CATCH_FIRED]` hits — the catch was dead code in
            // the current script-set. See `interpreter_unfixable.md`
            // §U27 for the architectural framing and the rationale
            // for restoring this narrow null-return catch if a future
            // script regresses on the same pattern.
            // Add the stack trace for debugging
            Logger.log("Native Error Stack Trace: $s"); // Print stack trace
            // Catch potential errors from the native code/adapter
            // SCB28: an unguarded adapter indexed past the end of the
            // argument list -- report the arity, not the RangeError.
            final arityError = D4.describeArityError(
              e,
              positionalArgs,
              '${bridgedClass.name}.$methodName',
            );
            if (arityError != null) throw RuntimeD4rtException(arityError);
            throw RuntimeD4rtException(
              "Native error during bridged method call '$methodName' on ${bridgedClass.name}: $e",
              originalException: e,
              originalStackTrace: s,
            );
          } finally {
            D4.popActiveVisitor(prevVisitor);
          }
        } else {
          // C13 follow-up: before falling back to extensions, try a getter
          // with the same name. Dart allows `obj.foo()` where `foo` is a
          // getter returning a callable value (e.g. dart:foundation
          // Factory<T>.constructor returns ValueGetter<T>); the call-site
          // expects getter+invoke semantics, not method-not-found.
          final getterAdapter = bridgedClass.findInstanceGetterAdapter(
            methodName,
          );
          if (getterAdapter != null) {
            final prevVisitor = D4.pushActiveVisitor(this);
            final Object? getterValue;
            try {
              getterValue = getterAdapter(this, bridgedInstance.nativeObject);
            } finally {
              D4.popActiveVisitor(prevVisitor);
            }
            if (getterValue is Callable ||
                getterValue is Function ||
                (getterValue is InterpretedInstance &&
                    getterValue.klass.findInstanceMethod('call') != null)) {
              final evaluationResult = _evaluateArgumentsAsync(
                node.argumentList,
              );
              if (evaluationResult is AsyncSuspensionRequest) {
                return evaluationResult;
              }
              final (positionalArgs, namedArgs) =
                  evaluationResult as (List<Object?>, Map<String, Object?>);
              List<RuntimeType>? evalTypeArgs;
              if (node.typeArguments != null) {
                evalTypeArgs = [
                  for (final arg in node.typeArguments!.arguments)
                    _resolveTypeAnnotation(arg, preserveTypeArguments: true),
                ];
              }
              if (getterValue is Callable) {
                return getterValue.call(
                  this,
                  positionalArgs,
                  namedArgs,
                  evalTypeArgs,
                );
              }
              if (getterValue is InterpretedInstance) {
                final callFn = getterValue.klass.findInstanceMethod('call')!;
                return callFn.bind(getterValue).call(
                  this,
                  positionalArgs,
                  namedArgs,
                  evalTypeArgs,
                );
              }
              final symbolNamed = namedArgs.isEmpty
                  ? const <Symbol, Object?>{}
                  : namedArgs.map<Symbol, Object?>(
                      (k, v) => MapEntry(Symbol(k), v),
                    );
              try {
                return Function.apply(
                  getterValue as Function,
                  positionalArgs,
                  symbolNamed,
                );
              } on ReturnException catch (e) {
                return e.value;
              }
            }
            // Getter returned a non-callable — fall through to the
            // "not a method" error path below for a clear message.
          }
          // D2 sync: If the bridged target wraps a [D4InterpretedProxy]
          // (a native proxy that holds a back-reference to the
          // originating [InterpretedInstance]), retry the method lookup
          // on the wrapped instance. Mirrors the analyzer-side fix in
          // tom_d4rt for the MethodInvocation bridged-instance path.
          // Used when a script-defined State subclass is reached via
          // `GlobalKey.currentState` (which returns the native
          // `_InterpretedState` proxy) and the call-site invokes a
          // user-defined method like `flyOff(dir)` — without this
          // unwrap, the interpreter only sees the bridged State
          // methods and throws "no instance method named X". Generic:
          // applies to every D4InterpretedProxy (CustomPainter, State,
          // SingleTickerProviderState, …).
          final nativeTarget = bridgedInstance.nativeObject;
          if (nativeTarget is D4InterpretedProxy) {
            final inner = nativeTarget.d4rtInstance;
            if (inner is InterpretedInstance) {
              try {
                final bound = inner.get(methodName);
                if (bound is Callable) {
                  final evaluationResult = _evaluateArgumentsAsync(
                    node.argumentList,
                  );
                  if (evaluationResult is AsyncSuspensionRequest) {
                    return evaluationResult;
                  }
                  final (positionalArgs, namedArgs) =
                      evaluationResult as (List<Object?>, Map<String, Object?>);
                  List<RuntimeType>? evaluatedTypeArguments;
                  final typeArgsNode = node.typeArguments;
                  if (typeArgsNode != null) {
                    evaluatedTypeArguments = typeArgsNode.arguments
                        .map(
                          (typeNode) => _resolveTypeAnnotation(
                            typeNode,
                            preserveTypeArguments: true,
                          ),
                        )
                        .toList();
                  }
                  return bound.call(
                    this,
                    positionalArgs,
                    namedArgs,
                    evaluatedTypeArguments,
                  );
                }
              } on RuntimeD4rtException {
                // Method not found on the inner interpreted instance —
                // fall through to extension lookup / not-found error.
              }
            }
          }
          // SC6: walk the registered supertype chain before giving up. The
          // Cluster-12 walk was wired into the three property-access paths but
          // not into method INVOCATION, so `v.map(...)` on a bridge that
          // inherits `map` from a registered supertype failed with
          // "has no instance method named" even though `v.map` as a tear-off
          // resolved. Generic: applies to every bridge whose hierarchy is
          // declared via `BridgedClass.registerSupertypes`, not just the
          // dart:async ones — bridge dispatch is per-bridge, so inherited
          // members are only reachable through this walk.
          final supertypeMatch = lookupOnBridgedSupertypes(
            bridgedInstance,
            methodName,
          );
          if (supertypeMatch.$2 && supertypeMatch.$1 is Callable) {
            if (Logger.isDebug) {
              Logger.debug(
                "[visitMethodInvocation] Resolved '$methodName' via supertype walk on '${bridgedClass.name}'.",
              );
            }
            final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
            if (evaluationResult is AsyncSuspensionRequest) {
              return evaluationResult;
            }
            final (positionalArgs, namedArgs) =
                evaluationResult as (List<Object?>, Map<String, Object?>);
            List<RuntimeType>? evaluatedTypeArguments;
            final typeArgsNode = node.typeArguments;
            if (typeArgsNode != null) {
              evaluatedTypeArguments = typeArgsNode.arguments
                  .map(
                    (typeNode) => _resolveTypeAnnotation(
                      typeNode,
                      preserveTypeArguments: true,
                    ),
                  )
                  .toList();
            }
            return (supertypeMatch.$1 as Callable).call(
              this,
              positionalArgs,
              namedArgs,
              evaluatedTypeArguments,
            );
          }
          // No adapter found for this method name, try extension methods
          if (Logger.isDebug) {
            Logger.debug(
              "[visitMethodInvocation] Bridged method '$methodName' not found directly for ${bridgedClass.name}. Trying extensions.",
            );
          }
          try {
            final extensionMethod = environment.findExtensionMember(
              targetValue,
              methodName,
            );
            if (extensionMethod is ExtensionMemberCallable) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[visitMethodInvocation] Found extension method '$methodName' for ${bridgedClass.name}. Calling...",
                );
              }
              final evaluationResult = _evaluateArgumentsAsync(
                node.argumentList,
              );
              if (evaluationResult is AsyncSuspensionRequest) {
                return evaluationResult; // Propagate suspension
              }
              final (positionalArgs, namedArgs) =
                  evaluationResult as (List<Object?>, Map<String, Object?>);

              final extensionArgs = <Object?>[targetValue];
              extensionArgs.addAll(positionalArgs);
              return extensionMethod.call(this, extensionArgs, namedArgs);
            } else {
              throw D4rtNoSuchMethodError(
                "Bridged class '${bridgedClass.name}' has no instance "
                "method named '$methodName'."
                "${unbridgedMemberSuffix(bridgedClass.name, methodName)}",
              );
            }
          } on RuntimeD4rtException catch (findError) {
            throw RuntimeD4rtException(
              "Bridged class '${bridgedClass.name}' has no instance method named '$methodName'. Error during extension lookup: ${findError.message}",
            );
          }
        }
        // Note: This block returns directly or throws, it does not set calleeValue.
      }
      // Handle static method call OR NAMED CONSTRUCTOR call
      else if (targetValue is InterpretedClass) {
        if (methodName == 'new') {
          final defaultCtor = targetValue.findConstructor('');
          if (defaultCtor != null || targetValue.constructors.isEmpty) {
            if (targetValue.isAbstract && defaultCtor?.isFactory != true) {
              throw RuntimeD4rtException(
                "Cannot instantiate abstract class '${targetValue.name}'.",
              );
            }
            calleeValue = targetValue;
          } else {
            throw RuntimeD4rtException(
              "Class '${targetValue.name}' does not have an unnamed constructor.",
            );
          }
        } else {
          // Check for NAMED CONSTRUCTOR first
          final namedConstructor = targetValue.findConstructor(methodName);
          if (namedConstructor != null) {
            // It's a named constructor call
            // G-DOV2-3 FIX: Check abstract AFTER finding constructor, skip if factory
            if (targetValue.isAbstract && !namedConstructor.isFactory) {
              throw RuntimeD4rtException(
                "Cannot instantiate abstract class '${targetValue.name}'.",
              );
            }

            final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
            if (evaluationResult is AsyncSuspensionRequest) {
              return evaluationResult; // Propagate suspension
            }
            final (positionalArgs, namedArgs) =
                evaluationResult as (List<Object?>, Map<String, Object?>);

            try {
              // Handle factory constructors differently from regular constructors
              if (namedConstructor.isFactory) {
                // Factory constructors should create and return their own instance
                // Do NOT create an instance beforehand
                if (Logger.isDebug) {
                  Logger.debug(
                    "[SMethodInvocation] Calling factory constructor '$methodName' directly",
                  );
                }
                final result = namedConstructor.call(
                  this,
                  positionalArgs,
                  namedArgs,
                );
                return result;
              } else {
                // Regular constructor: create instance first, then call constructor
                // 1. Create and initialize instance fields (using the class's public helper)
                // Pass null for type arguments as they aren't applicable to named constructor resolution here
                final instance = targetValue.createAndInitializeInstance(
                  this,
                  null,
                );
                // 2. Bind 'this' and call the named constructor logic
                final boundConstructor = namedConstructor.bind(instance);
                if (_constContextDepth > 0) {
                  _constContextDepth++;
                  try {
                    boundConstructor.call(this, positionalArgs, namedArgs);
                  } finally {
                    _constContextDepth--;
                  }
                  return _canonicalizeConstInstance(instance, sourceNode: node);
                }
                boundConstructor.call(
                  this,
                  positionalArgs,
                  namedArgs,
                ); // Pass evaluated args
                // Constructor call implicitly returns the bound instance.
                return instance; // Return the created and potentially modified instance
              }
            } on ReturnException catch (e) {
              return e.value;
            } on RuntimeD4rtException catch (e) {
              throw RuntimeD4rtException(
                "Error during named constructor '$methodName' for class '${targetValue.name}': ${e.message}",
              );
            }
          } else {
            // Not a named constructor, check for STATIC METHOD
            final staticMethod = targetValue.findStaticMethod(methodName);
            if (staticMethod != null) {
              calleeValue =
                  staticMethod; // It's already the function, no binding needed
            } else if (targetValue.staticCells.containsKey(methodName) ||
                targetValue.staticFields.containsKey(methodName)) {
              calleeValue = targetValue.getStaticField(methodName);
            } else {
              final staticGetter = targetValue.findStaticGetter(methodName);
              if (staticGetter != null) {
                calleeValue = staticGetter.call(this, const [], const {});
              } else {
                // Cluster C33: class-as-value (Type literal) semantics. A script
                // that does `final Type t = SomeClass; t.toString();` expects
                // `Object.toString()` on the Type instance, which in real Dart
                // returns the class name. Fall back here before reporting an
                // undefined-method error.
                if (methodName == 'toString' &&
                    (node.argumentList?.arguments.isEmpty ?? true)) {
                  return targetValue.name;
                }
                throw RuntimeD4rtException(
                  "Class '${targetValue.name}' has no static method or named constructor named '$methodName'.",
                );
              }
            }
          }
        }
      } else if (targetValue is InterpretedEnum) {
        final staticMethod = targetValue.staticMethods[methodName];
        if (staticMethod != null) {
          calleeValue = staticMethod; // Static method, no binding needed
        } else {
          // Check mixins for static methods (reverse order)
          bool found = false;
          for (final mixin in targetValue.mixins.reversed) {
            final mixinStaticMethod = mixin.findStaticMethod(methodName);
            if (mixinStaticMethod != null) {
              calleeValue = mixinStaticMethod;
              found = true;
              if (Logger.isDebug) {
                Logger.debug(
                  "[SMethodInvocation] Found static method '$methodName' from mixin '${mixin.name}' for enum '${targetValue.name}'",
                );
              }
              break;
            }
          }

          if (!found) {
            // Before throwing, let's check if it's a built-in method call like 'values'
            // This could potentially be handled by the stdlib call later, but maybe check here?
            // For now, assume only user-defined static methods are intended.
            throw RuntimeD4rtException(
              "Enum '${targetValue.name}' has no static method named '$methodName'.",
            );
          }
        }
      } else if (targetValue is InterpretedExtensionType) {
        final extType = targetValue;
        final staticMethod = extType.staticMethods[methodName];
        if (staticMethod != null) {
          calleeValue = staticMethod;
        } else if (extType.constructors.containsKey(methodName) ||
            methodName == extType.primaryConstructorName) {
          calleeValue = _ExtensionTypeCtorCallable(extType, methodName);
        } else {
          throw RuntimeD4rtException(
            "Extension type '${extType.name}' has no static method or constructor named '$methodName'.",
          );
        }
      } else if (targetValue is ExtensionOverrideValue) {
        final member = targetValue.member(methodName);
        calleeValue = BoundExtensionCallable(targetValue.receiver, member);
      } else if (targetValue is InterpretedExtension) {
        // Static method call on extension
        final extension = targetValue;
        final staticMethod = extension.findStaticMethod(methodName);
        if (staticMethod != null) {
          calleeValue = staticMethod;
          if (Logger.isDebug) {
            Logger.debug(
              "[SMethodInvocation] Found static method '$methodName' on extension '${extension.name ?? '<unnamed>'}'",
            );
          }
        } else {
          throw RuntimeD4rtException(
            "Extension '${extension.name ?? '<unnamed>'}' has no static method named '$methodName'.",
          );
        }
      } else if (targetValue is BridgedEnumValue) {
        // This is a method call on a bridged enum value.
        // It must use the invoke() method of BridgedEnumValue.
        final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
        if (evaluationResult is AsyncSuspensionRequest) {
          return evaluationResult; // Propagate suspension
        }
        final (positionalArgs, namedArgs) =
            evaluationResult as (List<Object?>, Map<String, Object?>);
        try {
          return targetValue.invoke(
            this,
            methodName,
            positionalArgs,
            namedArgs,
          );
        } on RuntimeD4rtException {
          // Relaunch the RuntimeErrors directly
          rethrow;
        } catch (e, s) {
          // Catch other potential errors (ex: from the adapter)
          Logger.error(
            "[visitMethodInvocation] Native exception during bridged enum method call '$targetValue.$methodName': $e\n$s",
          );
          // SCB28: an unguarded adapter indexed past the end of the
          // argument list -- report the arity, not the RangeError.
          final arityError = D4.describeArityError(
            e,
            positionalArgs,
            '$targetValue.$methodName',
          );
          if (arityError != null) throw RuntimeD4rtException(arityError);
          throw RuntimeD4rtException(
            "Native error during bridged enum method call '$methodName' on $targetValue: $e",
            originalException: e,
            originalStackTrace: s,
          );
        }
      } else if (targetValue is BridgedEnum) {
        // Static method call on a bridged enum type, e.g.
        // `PageFormat.fromString('A4')` (GitHub issue #2). Instance methods go
        // through the BridgedEnumValue branch above; this branch handles the
        // enum TYPE as the target.
        final staticMethodAdapter = targetValue.findStaticMethodAdapter(
          methodName,
        );
        if (staticMethodAdapter == null) {
          // Cluster-C33 (enum flavour): the enum TYPE reached this branch as a
          // runtime value — typically via `enumValue.runtimeType`, which yields
          // the BridgedEnum itself. Object members must then resolve against the
          // type object rather than a static method. In real Dart
          // `SomeEnum.toString()` (and `Type.toString()`) returns the type name,
          // so mirror the InterpretedClass class-as-value fallback above before
          // reporting an undefined-method error.
          if ((node.argumentList?.arguments.isEmpty ?? true) &&
              methodName == 'toString') {
            return targetValue.name;
          }
          throw RuntimeD4rtException(
            "Undefined static method '$methodName' on bridged enum '${targetValue.name}'.",
          );
        }
        final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
        if (evaluationResult is AsyncSuspensionRequest) {
          return evaluationResult; // Propagate suspension
        }
        final (positionalArgs, namedArgs) =
            evaluationResult as (List<Object?>, Map<String, Object?>);
        List<RuntimeType>? evaluatedTypeArguments;
        final typeArgsNode = node.typeArguments;
        if (typeArgsNode != null) {
          evaluatedTypeArguments = typeArgsNode.arguments
              .map(
                (typeNode) => _resolveTypeAnnotation(
                  typeNode,
                  preserveTypeArguments: true,
                ),
              )
              .toList();
        }
        try {
          return D4.withActiveVisitor(
            this,
            () => staticMethodAdapter(
              this,
              positionalArgs,
              namedArgs,
              evaluatedTypeArguments,
            ),
          );
        } on RuntimeD4rtException {
          rethrow;
        } catch (e, s) {
          Logger.error(
            "[visitMethodInvocation] Native exception during bridged enum static method '${targetValue.name}.$methodName': $e\n$s",
          );
          // SCB28: an unguarded adapter indexed past the end of the
          // argument list -- report the arity, not the RangeError.
          final arityError = D4.describeArityError(
            e,
            positionalArgs,
            '${targetValue.name}.$methodName',
          );
          if (arityError != null) throw RuntimeD4rtException(arityError);
          throw RuntimeD4rtException(
            "Native error during bridged enum static method '$methodName' on '${targetValue.name}': $e",
            originalException: e,
            originalStackTrace: s,
          );
        }
      } else if (targetValue is BridgedClass) {
        // This is a method call on a bridged class (bridged constructor or static method)
        final methodName = node.methodName!.name;
        // No same-name scavenging here: when two libraries in scope each
        // declare a class under this name, the bare name never resolves —
        // Environment.lookup throws AmbiguousBridgedNameException and the
        // script must write `<package>.Name`. Picking whichever same-name
        // bridge happened to declare the requested member bound the name to a
        // class the author never named.
        final bridgedClass = targetValue;
        if (Logger.isDebug) {
          Logger.debug(
            "[visitMethodInvocation] Target is BridgedClass: '$methodName' on '${bridgedClass.name}'",
          );
        }

        // 1. Try to find a constructor adapter (`Class.new(...)` aliases `''`).
        final constructorAdapter = bridgedClass.findConstructorAdapter(
          methodName == 'new' ? '' : methodName,
        );

        if (constructorAdapter != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[visitMethodInvocation] Found Bridged CONSTRUCTOR adapter for '$methodName'",
            );
          }
          final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
          if (evaluationResult is AsyncSuspensionRequest) {
            return evaluationResult; // Propagate suspension
          }
          final (positionalArgs, namedArgs) =
              evaluationResult as (List<Object?>, Map<String, Object?>);

          final prevVisitor = D4.pushActiveVisitor(this);
          try {
            final nativeObject = constructorAdapter(
              this,
              positionalArgs,
              namedArgs,
            );

            if (nativeObject == null) {
              throw RuntimeD4rtException(
                "Bridged constructor adapter for '${bridgedClass.name}.$methodName' returned null unexpectedly.",
              );
            }

            // Don't wrap Futures or Streams - they need to be usable directly
            if (nativeObject is Future || nativeObject is Stream) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[visitMethodInvocation]   Returning native ${nativeObject.runtimeType} directly (not wrapping)",
                );
              }
              return nativeObject;
            }

            final bridgedInstance = BridgedInstance(bridgedClass, nativeObject);
            if (Logger.isDebug) {
              Logger.debug(
                "[visitMethodInvocation]   Created BridgedInstance wrapping native: ${nativeObject.runtimeType}",
              );
            }
            return bridgedInstance; // Retourner l'instance pontée créée
          } on RuntimeD4rtException catch (e) {
            // Relaunch the adapter error
            throw RuntimeD4rtException(
              "Error during bridged constructor '$methodName' for class '${bridgedClass.name}': ${e.message}",
            );
          } catch (e, s) {
            // Catch native errors from the adapter/native constructor
            Logger.error(
              "[visitMethodInvocation] Native exception during bridged constructor '${bridgedClass.name}.$methodName': $e\n$s",
            );
            // SCB28: an unguarded adapter indexed past the end of the
            // argument list -- report the arity, not the RangeError.
            final arityError = D4.describeArityError(
              e,
              positionalArgs,
              '${bridgedClass.name}.$methodName',
            );
            if (arityError != null) throw RuntimeD4rtException(arityError);
            throw RuntimeD4rtException(
              "Native error during bridged constructor '$methodName' for class '${bridgedClass.name}': $e",
              originalException: e,
              originalStackTrace: s,
            );
          } finally {
            D4.popActiveVisitor(prevVisitor);
          }
        } else {
          final staticMethodAdapter = bridgedClass.findStaticMethodAdapter(
            methodName,
          );

          if (staticMethodAdapter != null) {
            if (Logger.isDebug) {
              Logger.debug(
                "[visitMethodInvocation] Found Bridged STATIC METHOD adapter for '$methodName'",
              );
            }
            final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
            if (evaluationResult is AsyncSuspensionRequest) {
              return evaluationResult; // Propagate suspension
            }
            final (positionalArgs, namedArgs) =
                evaluationResult as (List<Object?>, Map<String, Object?>);

            // Evaluate type arguments for generic methods
            List<RuntimeType>? evaluatedTypeArguments;
            final typeArgsNode = node.typeArguments;
            if (typeArgsNode != null) {
              evaluatedTypeArguments = typeArgsNode.arguments
                  .map(
                    (typeNode) => _resolveTypeAnnotation(
                      typeNode,
                      preserveTypeArguments: true,
                    ),
                  )
                  .toList();
            }

            final prevVisitor = D4.pushActiveVisitor(this);
            try {
              return staticMethodAdapter(
                this,
                positionalArgs,
                namedArgs,
                evaluatedTypeArguments,
              );
            } on RuntimeD4rtException catch (e) {
              throw RuntimeD4rtException(
                "Error during static bridged method call '$methodName' on ${bridgedClass.name}: ${e.message}",
              );
            } catch (e, s) {
              Logger.warn(
                "[visitMethodInvocation] Native exception during static bridged method call '${bridgedClass.name}.$methodName': $e\n$s",
              );
              // SCB28: an unguarded adapter indexed past the end of the
              // argument list -- report the arity, not the RangeError.
              final arityError = D4.describeArityError(
                e,
                positionalArgs,
                '${bridgedClass.name}.$methodName',
              );
              if (arityError != null) throw RuntimeD4rtException(arityError);
              throw RuntimeD4rtException(
                "Native error during static bridged method call '$methodName' on ${bridgedClass.name}: $e",
                originalException: e,
                originalStackTrace: s,
              );
            } finally {
              D4.popActiveVisitor(prevVisitor);
            }
          } else {
            // Cluster C32: class-as-value (Type literal) semantics. A script
            // that does `final Type t = SomeBridgedClass; t.toString();`
            // expects `Object.toString()` on the Type instance. Real Dart
            // returns the class name. Fall back here before reporting an
            // undefined-method error.
            if (methodName == 'toString' &&
                (node.argumentList?.arguments.isEmpty ?? true)) {
              return bridgedClass.name;
            }
            throw RuntimeD4rtException(
              "Bridged class '${bridgedClass.name}' has no constructor or static method named '$methodName'.",
            );
          }
        }
      } else if (targetValue is BoundSuper) {
        final instance = targetValue.instance;
        final superMethod = _findConcreteSuperMethodInChain(
          targetValue,
          methodName,
        );

        if (superMethod != null) {
          // Bind the found super method to the original instance ('this')
          calleeValue = superMethod.bind(instance);
        } else if (methodName == 'toString') {
          calleeValue = NativeFunction(
            (_, args, _, _) {
              if (args.isNotEmpty) {
                throw RuntimeD4rtException("toString() takes no arguments.");
              }
              return "Instance of '${instance.klass.name}'";
            },
            arity: 0,
            name: 'toString',
          );
        } else {
          // Check super fields/getters returning a callable (e.g. `Function foo = ...; super.foo(x)`).
          final prop = _tryReadBoundSuperProperty(targetValue, methodName);
          if (prop.$1) {
            final val = prop.$2;
            if (val is Callable) {
              calleeValue = val;
            } else if (val is Function) {
              calleeValue = NativeFunction(
                (_, pos, named, __) {
                  final symNamed = named.isEmpty
                      ? const <Symbol, Object?>{}
                      : named.map<Symbol, Object?>(
                          (k, v) => MapEntry(Symbol(k), v),
                        );
                  return Function.apply(val, pos, symNamed);
                },
                arity: 0,
                name: methodName,
              );
            } else if (val is InterpretedInstance) {
              final callFn = val.klass.findInstanceMethod('call');
              if (callFn != null && !callFn.isAbstract) {
                calleeValue = callFn.bind(val);
              }
            }
          }
          if (calleeValue == null) {
            // Check abstract method stubs in the super chain: in Dart, an
            // abstract forwarder on a concrete superclass dispatches to
            // `this.noSuchMethod` (virtual), not `super.noSuchMethod`.
            for (final cls in _superLookupChain(targetValue)) {
              final stub = cls.methods[methodName];
              if (stub != null &&
                  stub.isAbstract &&
                  instance.klass.hasNonTrivialNoSuchMethod) {
                calleeValue = stub.bind(instance);
                break;
              }
            }
          }
          if (calleeValue == null) {
            // Fall back to `super.noSuchMethod` if defined in the super chain.
            final superNsm = _findConcreteSuperMethodInChain(
              targetValue,
              'noSuchMethod',
            );
            if (superNsm != null) {
              calleeValue = NativeFunction(
                (v, pos, named, typeArgs) {
                  final symNamed = {
                    for (final e in named.entries) Symbol(e.key): e.value,
                  };
                  final inv = (typeArgs != null && typeArgs.isNotEmpty)
                      ? Invocation.genericMethod(
                          Symbol(methodName),
                          typeArgs,
                          pos,
                          symNamed,
                        )
                      : Invocation.method(Symbol(methodName), pos, symNamed);
                  return superNsm.bind(instance).call(v, [inv], const {});
                },
                arity: 0,
                name: methodName,
              );
            } else {
              throw D4rtNoSuchMethodError(
                "Method '$methodName' not found in superclass chain of '${instance.klass.name}'.",
              );
            }
          }
        }
        // Arguments are evaluated below, calleeValue is now the bound super method
      } else if (targetValue is BoundBridgedSuper) {
        final instance = targetValue.instance; // L'instance 'this' interprétée
        final bridgedSuper = targetValue.startLookupClass;
        // RC-6: Use nativeProxy as fallback when bridgedSuperObject is null.
        // This supports abstract class adapters (like _InterpretedState for State).
        final nativeSuperObject =
            instance.bridgedSuperObject ?? instance.nativeProxy;

        if (nativeSuperObject == null) {
          // RC-8: super.<method>() on a bridged superclass that has no
          // realised native target (e.g. State without nativeProxy on a
          // plain `_InterpretedState` after the narrowed-#82 fix; scripts
          // that mix in `AutomaticKeepAliveClientMixin` need to call
          // `super.build(context)` for spec compliance even though the
          // mixin's native side isn't reachable from the bridge). Return
          // null silently — these calls are typically made for side-effects
          // the bridge can't observe and the script discards the result.
          if (Logger.isDebug) {
            Logger.debug(
              "[visitMethodInvocation] super.$methodName() on bridged super "
              "'${bridgedSuper.name}' has no native target — treating as no-op.",
            );
          }
          return null;
        }

        // Find the method adapter in the bridged class
        final methodAdapter = bridgedSuper.findInstanceMethodAdapter(
          methodName,
        );

        if (methodAdapter != null) {
          // Evaluate the arguments
          final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
          if (evaluationResult is AsyncSuspensionRequest) {
            return evaluationResult; // Propagate suspension
          }
          final (positionalArgs, namedArgs) =
              evaluationResult as (List<Object?>, Map<String, Object?>);

          // Evaluate type arguments for generic methods
          List<RuntimeType>? evaluatedTypeArguments;
          final typeArgsNode = node.typeArguments;
          if (typeArgsNode != null) {
            evaluatedTypeArguments = typeArgsNode.arguments
                .map(
                  (typeNode) => _resolveTypeAnnotation(
                    typeNode,
                    preserveTypeArguments: true,
                  ),
                )
                .toList();
          }

          // Call the adapter with the native object as target
          try {
            return methodAdapter(
              this,
              nativeSuperObject,
              positionalArgs,
              namedArgs,
              evaluatedTypeArguments,
            );
          } catch (e, s) {
            Logger.error(
              "Native exception during super call to bridged method '${bridgedSuper.name}.$methodName': $e\n$s",
            );
            // SCB28: an unguarded adapter indexed past the end of the
            // argument list -- report the arity, not the RangeError.
            final arityError = D4.describeArityError(
              e,
              positionalArgs,
              '${bridgedSuper.name}.$methodName',
            );
            if (arityError != null) throw RuntimeD4rtException(arityError);
            throw RuntimeD4rtException(
              "Native error during super call to bridged method '$methodName': $e",
              originalException: e,
              originalStackTrace: s,
            );
          }
        } else {
          throw RuntimeD4rtException(
            "Method '$methodName' not found in bridged superclass '${bridgedSuper.name}'.",
          );
        }
        // This block returns directly or throws an exception
      }
      // DFUB4: extension-type instance method dispatch. The `methods` map and
      // `get()` binding already exist; recognise the instance here so the shared
      // callable tail invokes the bound method with the evaluated args.
      else if (targetValue is InterpretedExtensionTypeInstance) {
        calleeValue = targetValue.get(methodName, this);
      }
      // Handle Function.call() - all Dart functions have an implicit 'call' method
      else if (targetValue is Callable && methodName == 'call') {
        // Calling .call() on a function is equivalent to invoking the function
        final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
        if (evaluationResult is AsyncSuspensionRequest) {
          return evaluationResult; // Propagate suspension
        }
        final (positionalArgs, namedArgs) =
            evaluationResult as (List<Object?>, Map<String, Object?>);
        List<RuntimeType>? evaluatedTypeArguments;
        final typeArgsNode = node.typeArguments;
        if (typeArgsNode != null) {
          evaluatedTypeArguments = typeArgsNode.arguments
              .map(
                (typeNode) => _resolveTypeAnnotation(
                  typeNode,
                  preserveTypeArguments: true,
                ),
              )
              .toList();
        }

        try {
          return targetValue.call(
            this,
            positionalArgs,
            namedArgs,
            evaluatedTypeArguments,
          );
        } on ReturnException catch (e) {
          return e.value;
        }
      }
      //
      else {
        final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
        if (evaluationResult is AsyncSuspensionRequest) {
          return evaluationResult; // Propagate suspension
        }
        final (positionalArgs, namedArgs) =
            evaluationResult as (List<Object?>, Map<String, Object?>);
        List<RuntimeType>? evaluatedTypeArguments;
        final typeArgsNode = node.typeArguments;
        if (typeArgsNode != null) {
          evaluatedTypeArguments = typeArgsNode.arguments
              .map(
                (typeNode) => _resolveTypeAnnotation(
                  typeNode,
                  preserveTypeArguments: true,
                ),
              )
              .toList();
        }

        final extensionCallable = environment.findExtensionMember(
          targetValue,
          methodName,
        );

        if (extensionCallable is ExtensionMemberCallable) {
          if (Logger.isDebug) {
            Logger.debug(
              "[SMethodInvocation] Found extension method '$methodName'. Calling...",
            );
          }
          // Prepend the target instance to the positional arguments for the extension call
          final extensionPositionalArgs = [targetValue, ...positionalArgs];
          try {
            // Call the extension method
            return extensionCallable.call(
              this,
              extensionPositionalArgs,
              namedArgs,
              evaluatedTypeArguments,
            );
          } on ReturnException catch (e) {
            return e.value;
          } catch (e) {
            throw RuntimeD4rtException(
              "Error executing extension method '$methodName': $e",
            );
          }
        } else {
          // RC-5b: Enum method fallback for raw native enum values
          if (targetValue is Enum) {
            switch (methodName) {
              case 'toString':
                return targetValue.toString();
              case 'noSuchMethod':
                break;
            }
          }

          // GEN-C3b: Universal `Object.toString()` fallback.
          // Every Dart Object has `toString()`. If a script catches a native
          // exception (e.g. `RuntimeD4rtException`, `ArgumentError`,
          // `JsonUnsupportedObjectError`) and calls `.toString()` on it,
          // dispatch to the native method directly when no bridge or
          // extension provides one. The method is no-arg and never fails.
          if (targetValue is InterpretedRecord) {
            final recMember = _getRecordMember(targetValue, methodName);
            if (recMember is Callable) {
              try {
                return recMember.call(
                  this,
                  positionalArgs,
                  namedArgs,
                  evaluatedTypeArguments,
                );
              } on ReturnException catch (e) {
                return e.value;
              }
            } else if (recMember is Function) {
              return Function.apply(
                recMember,
                positionalArgs,
                namedArgs.map((k, v) => MapEntry(Symbol(k), v)),
              );
            } else if (recMember is InterpretedInstance) {
              final callFn = recMember.klass.findInstanceMethod('call');
              if (callFn != null && !callFn.isAbstract) {
                try {
                  return callFn
                      .bind(recMember)
                      .call(
                        this,
                        positionalArgs,
                        namedArgs,
                        evaluatedTypeArguments,
                      );
                } on ReturnException catch (e) {
                  return e.value;
                }
              }
            }
            throw D4rtNoSuchMethodError(
              "Record field '$methodName' is not callable.",
            );
          }

          if (methodName == 'toString' &&
              positionalArgs.isEmpty &&
              namedArgs.isEmpty) {
            return targetValue.toString();
          }

          // No extension method found either, rethrow the original stdlib error
          if (Logger.isDebug) {
            Logger.debug(
              "[SMethodInvocation] Extension method '$methodName' not found. Rethrowing original error.",
            );
          }
          throw UndefinedMemberD4rtException(
            "Undefined property or method '$methodName' on ${targetValue.runtimeType}.",
            memberName: methodName,
          );
        }
      }
    }

    // Check if the resolved value is callable
    if (calleeValue is Callable) {
      final savedArgsCtx = saveAndClearContextTypeArgs();
      final Object? evaluationResult;
      try {
        evaluationResult = _evaluateArgumentsAsync(node.argumentList);
      } finally {
        restoreContextTypeArgs(savedArgsCtx);
      }
      if (evaluationResult is AsyncSuspensionRequest) {
        return evaluationResult; // Propagate suspension
      }
      final (positionalArgs, namedArgs) =
          evaluationResult as (List<Object?>, Map<String, Object?>);

      // Evaluate Type Arguments for Method Invocation
      List<RuntimeType>? evaluatedTypeArguments;
      final typeArgsNode = node.typeArguments;
      if (typeArgsNode != null) {
        evaluatedTypeArguments = typeArgsNode.arguments
            .map(
              (typeNode) =>
                  _resolveTypeAnnotation(typeNode, preserveTypeArguments: true),
            )
            .toList();
        if (Logger.isDebug) {
          Logger.debug(
            "[SMethodInvocation] Evaluated type arguments: $evaluatedTypeArguments",
          );
        }
      } else if (calleeValue is InterpretedFunction &&
          calleeValue.typeParameterNames.isNotEmpty &&
          _contextTypeArgs != null) {
        final retNode = calleeValue.currentCode.returnTypeNode;
        final ctxArgs = _contextTypeArgs!;
        final ctxName = _contextTypeName;
        if (retNode is SNamedType &&
            retNode.name?.name == ctxName &&
            retNode.typeArguments?.arguments.length == ctxArgs.length) {
          final retArgNodes = retNode.typeArguments!.arguments;
          final tpNames = calleeValue.typeParameterNames;
          final inferred = <String, RuntimeType>{};
          for (var i = 0; i < retArgNodes.length; i++) {
            final argNode = retArgNodes[i];
            if (argNode is SNamedType &&
                argNode.importPrefix == null &&
                (argNode.typeArguments?.arguments.isEmpty ?? true)) {
              final n = argNode.name?.name;
              if (n != null && tpNames.contains(n)) {
                inferred.putIfAbsent(n, () => ctxArgs[i]);
              }
            }
          }
          if (inferred.length == tpNames.length) {
            evaluatedTypeArguments = [
              for (final n in tpNames) inferred[n]!,
            ];
            consumeContextTypeArgs(ctxArgs.length);
          }
        }
      }

      if (calleeValue is InterpretedClass && node.target == null) {
        final calleeName = node.methodName!.name;
        final aliasDecl = environment.lookupTypeAlias(calleeName);
        if (aliasDecl != null && aliasDecl.type is SNamedType) {
          final ctxName = _contextTypeName;
          final targetType = aliasDecl.type as SNamedType;
          final targetName = targetType.name?.name;
          final aliasParamNames =
              aliasDecl.typeParameters?.typeParameters
                  .map((tp) => tp.name?.name)
                  .whereType<String>()
                  .toSet() ??
              const <String>{};
          final isBareParamAlias =
              targetType.typeArguments?.arguments.every(
                (a) =>
                    a is SNamedType &&
                    (a.typeArguments?.arguments.isEmpty ?? true) &&
                    aliasParamNames.contains(a.name?.name),
              ) ??
              false;
          if (evaluatedTypeArguments == null &&
              isBareParamAlias &&
              ctxName != null &&
              ctxName != calleeName &&
              ctxName == targetName) {
            evaluatedTypeArguments = consumeContextTypeArgs(
              calleeValue.typeParameterNames.length,
            );
          } else {
            final ctxArgs = evaluatedTypeArguments == null
                ? consumeContextTypeArgs(
                    aliasDecl.typeParameters?.typeParameters.length ?? 0,
                  )
                : null;
            final inferredArgs = evaluatedTypeArguments == null
                ? _aliasArgsFromInferred(
                    aliasDecl,
                    _inferAliasArgsFromRuntimeArgs(
                      aliasDecl,
                      positionalArgs,
                      namedArgs,
                    ),
                  )
                : null;
            final aliasArgs = evaluatedTypeArguments ?? inferredArgs ?? ctxArgs;
            if (aliasArgs != null || !isBareParamAlias) {
              evaluatedTypeArguments = _expandTypeAliasArgs(
                aliasDecl,
                aliasArgs,
                calleeValue.typeParameterNames.length,
              );
            }
          }
        }
      }

      // Perform the call
      try {
        // The call logic now works for functions, bound instance methods,
        // static methods, and constructors (which are handled by InterpretedClass.call)
        // Pass the evaluated type arguments
        return calleeValue.call(
          this,
          positionalArgs,
          namedArgs,
          evaluatedTypeArguments,
        );
      } on ReturnException catch (e) {
        return e.value;
      }
      // Catch other potential runtime errors from the call itself
    } else if (calleeValue is BridgedClass &&
        (node.target == null || targetValue is Environment)) {
      // GEN-101: Call of a bridged default constructor (ex: StringBuffer())
      // Also handles prefixed imports (ex: ui.PictureRecorder()) where targetValue
      // is the Environment. Previously the `node.target == null` check excluded
      // prefixed imports, causing the BridgedClass to be returned instead of an instance.
      final bridgedClass = calleeValue;

      // RC-2: Evaluate type arguments (e.g., GlobalKey<NavigatorState>())
      List<RuntimeType>? evaluatedTypeArguments;
      final typeArgsNode = node.typeArguments;
      if (typeArgsNode != null) {
        evaluatedTypeArguments = typeArgsNode.arguments
            .map(
              (typeNode) =>
                  _resolveTypeAnnotation(typeNode, preserveTypeArguments: true),
            )
            .toList();
      }

      // RC-2: Check generic constructor registry first.
      // Fires for both generic calls (GlobalKey<NavigatorState>()) and
      // non-generic constructor overrides (StrutStyle()).
      // Returns null to fall through to regular bridge constructor.
      final genericCtor = D4.findGenericConstructor(bridgedClass.name, '');
      if (genericCtor != null) {
        final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
        if (evaluationResult is AsyncSuspensionRequest) {
          return evaluationResult;
        }
        final (positionalArgs, namedArgs) =
            evaluationResult as (List<Object?>, Map<String, Object?>);
        try {
          final nativeObject = D4.withActiveVisitor(
            this,
            () => genericCtor(
              this,
              positionalArgs,
              namedArgs,
              evaluatedTypeArguments,
            ),
          );
          // null means "fall through to regular constructor"
          if (nativeObject != null) {
            if (nativeObject is Future || nativeObject is Stream) {
              return nativeObject;
            }
            if (D4.usageLogEnabled) {
              D4.recordUsageHit(
                'ctor',
                bridgedClass.name,
                evaluatedTypeArguments?.map((t) => t.toString()).join(',') ??
                    '',
              );
            }
            final bridgedInstance = BridgedInstance(bridgedClass, nativeObject);
            if (Logger.isDebug) {
              Logger.debug(
                "[visitMethodInvocation]   Created via generic constructor factory: ${nativeObject.runtimeType}",
              );
            }
            return bridgedInstance;
          }
        } on RuntimeD4rtException {
          rethrow;
        } catch (e) {
          throw RuntimeD4rtException(
            "Error in generic constructor factory for '${bridgedClass.name}': $e",
          );
        }
      }

      final constructorAdapter = bridgedClass.findConstructorAdapter(
        '',
      ); // Search for the default constructor ''

      if (constructorAdapter != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[visitMethodInvocation] Calling default bridged constructor for '${bridgedClass.name}'",
          );
        }

        final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
        if (evaluationResult is AsyncSuspensionRequest) {
          return evaluationResult; // Propagate suspension
        }
        final (positionalArgs, namedArgs) =
            evaluationResult as (List<Object?>, Map<String, Object?>);

        final prevVisitor = D4.pushActiveVisitor(this);
        try {
          final nativeObject = constructorAdapter(
            this,
            positionalArgs,
            namedArgs,
          );
          if (nativeObject == null) {
            throw RuntimeD4rtException(
              "Default bridged constructor adapter for '${bridgedClass.name}' returned null.",
            );
          }

          // Don't wrap Futures or Streams - they need to be usable directly
          if (nativeObject is Future || nativeObject is Stream) {
            if (Logger.isDebug) {
              Logger.debug(
                "[visitMethodInvocation]   Returning native ${nativeObject.runtimeType} directly (not wrapping)",
              );
            }
            return nativeObject;
          }

          final bridgedInstance = BridgedInstance(bridgedClass, nativeObject);
          if (Logger.isDebug) {
            Logger.debug(
              "[visitMethodInvocation]   Created BridgedInstance wrapping native: ${nativeObject.runtimeType}",
            );
          }
          return bridgedInstance;
        } on RuntimeD4rtException catch (e) {
          throw RuntimeD4rtException(
            "Error during default bridged constructor for '${bridgedClass.name}': ${e.message}",
          );
        } catch (e, s) {
          Logger.error(
            "[visitMethodInvocation] Native exception during default bridged constructor '${bridgedClass.name}': $e\n$s",
          );
          // SCB28: an unguarded adapter indexed past the end of the
          // argument list -- report the arity, not the RangeError.
          final arityError = D4.describeArityError(
            e,
            positionalArgs,
            '${bridgedClass.name}.new',
          );
          if (arityError != null) throw RuntimeD4rtException(arityError);
          throw RuntimeD4rtException(
            "Native error during default bridged constructor for '${bridgedClass.name}': $e",
            originalException: e,
            originalStackTrace: s,
          );
        } finally {
          D4.popActiveVisitor(prevVisitor);
        }
      } else {
        // If we have a BridgedClass but no default constructor ''
        throw RuntimeD4rtException(
          "'${bridgedClass.name}' is not callable (no default constructor bridge found).",
        );
      }
    } else {
      // DFUB9: invoke a `call` method declared on an extension type instance,
      // e.g. `calc(5)` where calc's extension type declares `int call(int x)`.
      // Without this the callee falls through to the `return calleeValue`
      // no-op below and the call silently yields the instance itself.
      if (calleeValue is InterpretedExtension) {
        final args = node.argumentList?.arguments ?? const <SArgument>[];
        if (args.length != 1) {
          throw RuntimeD4rtException(
            "Extension override '${calleeValue.name ?? '<unnamed>'}' expects exactly 1 argument, got ${args.length}.",
          );
        }
        final argExpr = args.first as SExpression;
        final receiver = argExpr.accept<Object?>(this);
        List<RuntimeType>? evaluatedTypeArguments;
        final typeArgsNode = node.typeArguments;
        if (typeArgsNode != null) {
          evaluatedTypeArguments = typeArgsNode.arguments
              .map(
                (typeNode) => _resolveTypeAnnotationWithEnvironment(
                  typeNode,
                  environment,
                  preserveTypeArguments: true,
                ),
              )
              .toList();
        }
        return ExtensionOverrideValue(
          calleeValue,
          receiver,
          argExpr,
          evaluatedTypeArguments,
        );
      }

      if (calleeValue is InterpretedExtensionTypeInstance) {
        final callMethod = calleeValue.extensionType.methods['call'];
        if (callMethod != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[MethodInvoke] Found 'call' method on extension type ${calleeValue.extensionType.name}. Invoking...",
            );
          }
          final (positionalArgs, namedArgs) = _evaluateArguments(
            node.argumentList,
          );
          List<RuntimeType>? evaluatedTypeArguments;
          final typeArgsNode = node.typeArguments;
          if (typeArgsNode != null) {
            evaluatedTypeArguments = typeArgsNode.arguments
                .map(
                  (typeNode) => _resolveTypeAnnotation(
                    typeNode,
                    preserveTypeArguments: true,
                  ),
                )
                .toList();
          }
          try {
            return callMethod
                .bind(calleeValue)
                .call(this, positionalArgs, namedArgs, evaluatedTypeArguments);
          } on ReturnException catch (e) {
            return e.value;
          }
        }
      }

      // INTER-001 FIX: Check for BridgedInstance with call() method
      final bridgedResult = toBridgedInstance(calleeValue);
      if (bridgedResult.$2) {
        final bridgedInstance = bridgedResult.$1!;
        final callMethodAdapter = bridgedInstance.bridgedClass
            .findInstanceMethodAdapter('call');
        if (callMethodAdapter != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[MethodInvoke] Found 'call' method on BridgedInstance (${bridgedInstance.bridgedClass.name}). Invoking...",
            );
          }
          final (positionalArgs, namedArgs) = _evaluateArguments(
            node.argumentList,
          );
          List<RuntimeType>? evaluatedTypeArguments;
          final typeArgsNode = node.typeArguments;
          if (typeArgsNode != null) {
            evaluatedTypeArguments = typeArgsNode.arguments
                .map(
                  (typeNode) => _resolveTypeAnnotation(
                    typeNode,
                    preserveTypeArguments: true,
                  ),
                )
                .toList();
          }
          try {
            return callMethodAdapter(
              this,
              bridgedInstance.nativeObject,
              positionalArgs,
              namedArgs,
              evaluatedTypeArguments,
            );
          } on ReturnException catch (e) {
            return e.value;
          }
        }
      }

      // An interpreted object with an instance `call` method is a Dart
      // callable object (`locator<User>()`). Resolve this before extensions so
      // an extension named `call` cannot shadow the instance's own call method.
      if (calleeValue is InterpretedInstance) {
        // A concrete `call` method first. `get('call')` must not be used to
        // find it: on a miss `get` answers through `noSuchMethod` with a
        // GETTER invocation, so a class like `A2 { int noSuchMethod(_) =>
        // 42; }` (no `call` at all) handed back `42` here and was reported
        // as having a "non-callable member named 'call'" — instead of the
        // invocation reaching `noSuchMethod` as a method call (regress
        // 30121/36084, where `Mock implements Foo` / an nsm-only class is
        // invoked through a dynamic).
        Object? callMember;
        final callMethod = calleeValue.klass.findInstanceMethod('call');
        if (callMethod != null && !callMethod.isAbstract) {
          callMember = callMethod.bind(calleeValue);
        }

        if (callMember is Callable) {
          final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
          if (evaluationResult is AsyncSuspensionRequest) {
            return evaluationResult;
          }
          final (positionalArgs, namedArgs) =
              evaluationResult as (List<Object?>, Map<String, Object?>);
          final evaluatedTypeArguments = node.typeArguments?.arguments
              .map(
                (typeNode) => _resolveTypeAnnotation(
                  typeNode,
                  preserveTypeArguments: true,
                ),
              )
              .toList();
          try {
            return callMember.call(
              this,
              positionalArgs,
              namedArgs,
              evaluatedTypeArguments,
            );
          } on ReturnException catch (e) {
            return e.value;
          }
        }

        // No concrete `call`: a non-trivial `noSuchMethod` receives the
        // invocation as `Invocation.method(#call, ...)` — that is how a
        // mock (`class MockFoo extends Mock implements Foo`) answers
        // `foo()`. An abstract `call` declaration forwards the same way.
        if ((callMember == null || callMember is! Callable) &&
            calleeValue.klass.hasNonTrivialNoSuchMethod) {
          final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
          if (evaluationResult is AsyncSuspensionRequest) {
            return evaluationResult;
          }
          final (positionalArgs, namedArgs) =
              evaluationResult as (List<Object?>, Map<String, Object?>);
          final invocation = Invocation.method(
            Symbol('call'),
            positionalArgs,
            namedArgs.map((k, v) => MapEntry(Symbol(k), v)),
          );
          final answer = calleeValue.invokeNoSuchMethod(this, invocation);
          if (!identical(answer, InterpretedInstance.noNoSuchMethod)) {
            return answer;
          }
        }

        if (callMember != null) {
          throw RuntimeD4rtException(
            "Instance of '${calleeValue.klass.name}' has a non-callable "
            "member named 'call'.",
          );
        }
      }

      // Callee is NOT a standard Callable or a BridgedClass constructor
      // Try Extension 'call' Method
      const methodName = 'call';
      try {
        final extensionMethod = environment.findExtensionMember(
          calleeValue,
          methodName,
        );

        if (extensionMethod is ExtensionMemberCallable &&
            !extensionMethod
                .isOperator && // Ensure it's a regular method named 'call'
            !extensionMethod.isGetter &&
            !extensionMethod.isSetter) {
          if (Logger.isDebug) {
            Logger.debug(
              "[MethodInvoke] Found extension method 'call' for non-callable type ${calleeValue?.runtimeType}. Calling...",
            );
          }

          // Need to re-evaluate args here as they weren't necessarily evaluated
          // if calleeValue wasn't Callable earlier.
          final (positionalArgs, namedArgs) = _evaluateArguments(
            node.argumentList,
          );
          List<RuntimeType>? evaluatedTypeArguments;
          final typeArgsNode = node.typeArguments;
          if (typeArgsNode != null) {
            evaluatedTypeArguments = typeArgsNode.arguments
                .map(
                  (typeNode) => _resolveTypeAnnotation(
                    typeNode,
                    preserveTypeArguments: true,
                  ),
                )
                .toList();
          }

          // Prepare arguments for extension method:
          // First arg is the receiver (the object being called)
          final extensionPositionalArgs = [calleeValue, ...positionalArgs];

          try {
            // Call the extension method
            return extensionMethod.call(
              this,
              extensionPositionalArgs,
              namedArgs,
              evaluatedTypeArguments,
            );
          } on ReturnException catch (e) {
            return e.value;
          } catch (e) {
            throw RuntimeD4rtException(
              "Error executing extension method 'call': $e",
            );
          }
        }
        if (Logger.isDebug) {
          Logger.debug(
            "[MethodInvoke] No suitable extension method 'call' found for non-callable type ${calleeValue?.runtimeType}.",
          );
        }
      } on RuntimeD4rtException catch (findError) {
        if (Logger.isDebug) {
          Logger.debug(
            "[MethodInvoke] No extension member 'call' found for non-callable type ${calleeValue?.runtimeType}. Error: ${findError.message}",
          );
        }
        // Fall through to the final standard error below.
      }

      // Original Error: The expression evaluated did not yield a callable function or an object with a callable 'call' extension.
      String nameForError = "<unknown>";
      if (node.target == null) {
        nameForError = node.methodName!.name;
      } else {
        nameForError = node.toString(); // Approximate representation
      }

      // GEN-110 — Allow invoking native Dart Function values via the
      // `MethodInvocation` shape (`fn(args)` where `fn` is a local
      // parameter of a bridged builder, e.g. the `setState` argument
      // of `StatefulBuilder.builder`). Without this branch the call
      // would fall through to the silent `return calleeValue;` below,
      // dropping the user callback. Mirrors `tom_d4rt` per the quest
      // sync rule. Interpreted Callable args are wrapped via
      // `D4.coerceCallableToFunction` so they satisfy the native
      // function's typed parameters (e.g. `VoidCallback`).
      if (calleeValue is Function) {
        final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
        if (evaluationResult is AsyncSuspensionRequest) {
          return evaluationResult;
        }
        final (positionalArgs, namedArgs) =
            evaluationResult as (List<Object?>, Map<String, Object?>);
        final wrappedPositional = positionalArgs
            .map((a) => D4.coerceCallableToFunction(this, a))
            .toList();
        final wrappedNamed = namedArgs.map(
          (k, v) => MapEntry(k, D4.coerceCallableToFunction(this, v)),
        );
        final symbolNamed = wrappedNamed.isEmpty
            ? const <Symbol, Object?>{}
            : wrappedNamed.map<Symbol, Object?>(
                (k, v) => MapEntry(Symbol(k), v),
              );
        try {
          return Function.apply(calleeValue, wrappedPositional, symbolNamed);
        } on ReturnException catch (e) {
          return e.value;
        }
      }

      if (calleeValue is InterpretedInstance) {
        throw D4rtNoSuchMethodError(
          "'$nameForError' (type: ${calleeValue.klass.name}) is not callable "
          "and has no 'call' method or extension.",
        );
      }

      if (calleeValue != null) {
        return calleeValue;
      }
      throw D4rtNoSuchMethodError(
        "NoSuchMethodError: The method 'call' was called on null ('$nameForError').",
      );
    }
  }

  // Update SPropertyAccess to call getters AND handle 'super'
  @override
  Object? visitPropertyAccess(SPropertyAccess node) {
    final target = node.target?.accept<Object?>(this);
    if (node.target != null) {
      noteExtensionReceiver(target, node.target!, node);
    }
    if (target is AsyncSuspensionRequest) {
      // Propagate suspension so the state machine resumes this node after resolution
      return target;
    }

    // Determine if this is a conditional access by checking the operator field
    final isNullAware = node.operator == '?.';
    final propertyName = node.propertyName!.name;

    // Null safety support: if the target is null and the access is null-aware, return null
    if (target == null) {
      if (isNullAware) {
        return null;
      }
      // C21 — Dart null-shorting: when an inner selector in this chain uses
      // `?.` (e.g. `a?.b.c.d` where `a == null`), every subsequent selector
      // up to the chain's termination point must also yield null instead of
      // throwing. The chain terminates at parentheses or non-selector
      // expressions; the helper walks the syntactic target chain and stops
      // there. Without this fix, `a?.b.c` throws "Cannot access property 'c'
      // on null" because the outer `.c` only sees `operator == '.'`.
      if (_chainHasNullAwareSelector(node.target)) {
        return null;
      }
      if (propertyName == 'hashCode') {
        return null.hashCode;
      }
      if (propertyName == 'runtimeType') {
        return Null;
      }
      if (propertyName == 'toString') {
        return _nullToStringFn;
      }
      if (propertyName == 'noSuchMethod') {
        return _nullNoSuchMethodFn;
      }
      // G-DOV-10/11 FIX: Try extension lookup on nullable types before throwing
      if (node.target != null) {
        noteExtensionReceiver(target, node.target!, node);
      }
      final extensionMember = environment.findExtensionMember(
        target,
        propertyName,
        visitor: this,
      );
      if (extensionMember != null) {
        if (extensionMember is ExtensionMemberCallable &&
            extensionMember.isGetter) {
          try {
            return extensionMember.call(this, [null], const {});
          } on ReturnException catch (e) {
            return e.value;
          }
        }
        if (extensionMember is InterpretedFunction &&
            extensionMember.isGetter) {
          // Execute extension getter with 'this' bound to null
          final extensionEnv = Environment(enclosing: environment);
          extensionEnv.define('this', null);
          final prevEnv = environment;
          environment = extensionEnv;
          try {
            return extensionMember.call(this, [], {});
          } finally {
            environment = prevEnv;
          }
        }
        return extensionMember;
      }
      throw D4rtNoSuchMethodError(
        "Cannot access property '$propertyName' on null. Use '?.' for null-aware access.",
      );
    }

    if (Logger.isDebug) {
      Logger.debug(
        "[SPropertyAccess: ${node.toString()}] Target type: ${target.runtimeType}, Target value: ${target.toString()}",
      );
    }

    // GEN-100c: Handle prefixed import access (e.g., prefix.SomeClass.staticMember)
    // When the AST produces SPropertyAccess with a prefix target that resolved to an Environment,
    // delegate to that environment for member lookup.
    if (target is Environment) {
      if (Logger.isDebug) {
        Logger.debug(
          "[SPropertyAccess] Target resolved to Environment (prefixed import). Looking up '$propertyName'.",
        );
      }
      try {
        final member = target.get(propertyName);
        if (member is InterpretedFunction && member.isGetter) {
          return member.call(this, [], {});
        }
        return member;
      } on RuntimeD4rtException catch (e) {
        throw RuntimeD4rtException(
          "Undefined member '$propertyName' in prefixed import: ${e.message}",
        );
      }
    }

    // ghissues70: the fact names the extension Dart picked by the target's
    // static type - it wins over the runtime type's own member.
    if (_extensionFactOf(node) != null && target is! Environment) {
      final member = environment.findExtensionMember(target, propertyName);
      if (member is ExtensionMemberCallable) {
        if (member.isGetter) {
          try {
            return member.call(this, [target], const {});
          } on ReturnException catch (e) {
            return e.value;
          }
        } else if (!member.isOperator && !member.isSetter) {
          return BoundExtensionCallable(target, member);
        }
      }
    }

    if (target is InterpretedInstance) {
      // Standard Instance Access: Try direct first, then extension
      try {
        final member = target.get(
          propertyName,
          visitor: this,
        ); // .get() handles inheritance
        if (member is InterpretedFunction && member.isGetter) {
          return member.call(
            this,
            [],
            {},
          ); // .get already returned bound getter
        } else {
          return member; // field value or bound method
        }
      } on RuntimeD4rtException catch (e) {
        // Try Extension Lookup Before Error
        if (e is UndefinedMemberD4rtException && e.memberName == propertyName) {
          if (Logger.isDebug) {
            Logger.debug(
              "[SPropertyAccess] Direct access failed for '$propertyName'. Trying extension lookup on ${target.runtimeType}.",
            );
          }
          try {
            final extensionMember = environment.findExtensionMember(
              target,
              propertyName,
            );

            if (extensionMember is ExtensionMemberCallable) {
              if (extensionMember.isGetter) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[SPropertyAccess] Found extension getter '$propertyName'. Calling...",
                  );
                }
                // Getters are called with the instance as the first (and only) positional argument
                final extensionPositionalArgs = [target];
                return extensionMember.call(this, extensionPositionalArgs, {});
              } else if (!extensionMember.isOperator &&
                  !extensionMember.isSetter) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[SPropertyAccess] Found extension method '$propertyName'. Returning callable.",
                  );
                }
                return BoundExtensionCallable(target, extensionMember);
              }
            }
            // No suitable extension found, fall through to rethrow original error
            if (Logger.isDebug) {
              Logger.debug(
                "[SPropertyAccess] No suitable extension member found for '$propertyName'.",
              );
            }
          } on RuntimeD4rtException catch (findError) {
            // Error during extension lookup itself
            if (Logger.isDebug) {
              Logger.debug(
                "[SPropertyAccess] Error during extension lookup for '$propertyName': ${findError.message}",
              );
            }
            // Fall through to rethrow original error
          }
        }
        // Rethrow the original error if the member was not merely absent, or if
        // extension lookup failed.
        throw rewrapPreservingMemberSignal(
          e,
          "${e.message} (accessing property via SPropertyAccess '$propertyName')",
        );
      }
    } else if (target is ExtensionOverrideValue) {
      // ghissues53: `E(x)?.p` short-circuits on a null receiver.
      if (target.receiver == null && isNullAware) return null;
      return _overrideGet(target, propertyName);
    } else if (target is InterpretedExtensionTypeInstance) {
      // DFUB4: property access on an extension-type instance (e.g. chained
      // `Value(5).double().val`). get() resolves the representation field,
      // calls a getter, or returns a bound method.
      try {
        return target.get(propertyName, this);
      } on RuntimeD4rtException {
        final ext = environment.findExtensionMember(target, propertyName);
        if (ext is ExtensionMemberCallable) {
          if (ext.isGetter) {
            return ext.call(this, [target], {});
          }
          return BoundExtensionCallable(target, ext);
        }
        rethrow;
      }
    } else if (target is InterpretedEnumValue) {
      try {
        // Get should execute the getter or return the field/bound method
        // Pass the visitor to potentially execute getters
        final member = target.get(propertyName, this);

        // Check if the result from get was already the final value (field or executed getter)
        // or if it's a bound method that shouldn't be called here.
        if (member is Callable) {
          // Property access should generally not return a raw callable method.
          // If get() returned a bound method, it means the propertyName matched a method name,
          // which is not what property access typically expects.
          // However, Dart allows accessing methods like properties to get a tear-off.
          // So, we return the bound method (Callable) here.
          if (Logger.isDebug) {
            Logger.debug(
              "[SPropertyAccess] Accessed enum method '$propertyName' on $target as tear-off. Returning bound method.",
            );
          }
          return member;
        } else {
          // Must be a field value or the result of an executed getter.
          if (Logger.isDebug) {
            Logger.debug(
              "[SPropertyAccess] Accessed enum field/getter '$propertyName' on $target. Value: $member",
            );
          }
          return member;
        }
      } on RuntimeD4rtException catch (e) {
        // Try Extension Getter if Direct Fails (similar to InterpretedInstance)
        if (e is UndefinedMemberD4rtException && e.memberName == propertyName) {
          if (Logger.isDebug) {
            Logger.debug(
              "[SPropertyAccess] Direct access failed for '$propertyName' on enum $target. Trying extension lookup...",
            );
          }
          try {
            final extensionMember = environment.findExtensionMember(
              target,
              propertyName,
            );
            if (extensionMember is ExtensionMemberCallable) {
              if (extensionMember.isGetter) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[SPropertyAccess] Found extension getter '$propertyName' for enum. Calling...",
                  );
                }
                final extensionPositionalArgs = [target];
                return extensionMember.call(this, extensionPositionalArgs, {});
              } else if (!extensionMember.isOperator &&
                  !extensionMember.isSetter) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[SPropertyAccess] Found extension method '$propertyName' for enum. Returning tear-off.",
                  );
                }
                return BoundExtensionCallable(target, extensionMember);
              }
            }
            if (Logger.isDebug) {
              Logger.debug(
                "[SPropertyAccess] No suitable extension member found for '$propertyName' on enum.",
              );
            }
          } on RuntimeD4rtException catch (findError) {
            if (Logger.isDebug) {
              Logger.debug(
                "[SPropertyAccess] Error during extension lookup for '$propertyName' on enum: ${findError.message}",
              );
            }
          }
        }
        // Rethrow original error or error from extension lookup
        throw rewrapPreservingMemberSignal(
          e,
          "${e.message} (accessing property via SPropertyAccess '$propertyName' on enum value '$target')",
        );
      }
    } else if (target is InterpretedEnum) {
      // Accessing static member on the enum itself
      InterpretedFunction? staticGetter = target.staticGetters[propertyName];
      if (staticGetter != null) {
        // Call the static getter
        return staticGetter.call(this, [], {});
      }
      if (target.hasStaticField(propertyName)) {
        // Return static field value (could be null)
        return target.getStaticFieldValue(propertyName);
      }
      InterpretedFunction? staticMethod = target.staticMethods[propertyName];
      if (staticMethod != null) {
        // Return the static method itself (tear-off)
        return staticMethod;
      }

      // Check mixins for static members (reverse order)
      for (final mixin in target.mixins.reversed) {
        final mixinStaticGetter = mixin.findStaticGetter(propertyName);
        if (mixinStaticGetter != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[SPropertyAccess] Found static getter '$propertyName' from mixin '${mixin.name}' for enum '${target.name}'",
            );
          }
          return mixinStaticGetter.call(this, [], {});
        }

        final mixinStaticMethod = mixin.findStaticMethod(propertyName);
        if (mixinStaticMethod != null) {
          if (Logger.isDebug) {
            Logger.debug(
              "[SPropertyAccess] Found static method '$propertyName' from mixin '${mixin.name}' for enum '${target.name}'",
            );
          }
          return mixinStaticMethod;
        }

        // Check static fields - use try/catch since getStaticField throws if not found
        try {
          final mixinStaticField = mixin.getStaticField(propertyName);
          if (Logger.isDebug) {
            Logger.debug(
              "[SPropertyAccess] Found static field '$propertyName' from mixin '${mixin.name}' for enum '${target.name}'",
            );
          }
          return mixinStaticField;
        } on RuntimeD4rtException {
          // Continue to next mixin
        }
      }

      // Check for built-in 'values'
      if (propertyName == 'values') {
        return target.valuesList;
      }

      // Not found
      throw RuntimeD4rtException(
        "Undefined static property '$propertyName' on enum '${target.name}'.",
      );
    } else if (target is AppliedRuntimeType) {
      // `Check<int>.new` / `Check<int>.named` — a generic class constructor
      // tear-off instantiated with `target.typeArguments`.
      final base = target.baseType;
      if (base is InterpretedClass) {
        final ctorName = propertyName == 'new' ? '' : propertyName;
        final ctor = base.findConstructor(ctorName);
        if (ctor != null) {
          return InstantiatedCallable(ctor, target.typeArguments);
        }
        if (propertyName == 'new' && base.constructors.isEmpty) {
          return InstantiatedCallable(base, target.typeArguments);
        }
        if (propertyName == 'new') {
          throw RuntimeD4rtException(
            "Class '${base.name}' does not have an unnamed constructor.",
          );
        }
      } else if (base is BridgedClass && propertyName == 'new') {
        final ctor = base.findConstructorAdapter('');
        if (ctor != null) {
          return _BridgedConstructorTearOff(base, ctor, '');
        }
      }
      if (propertyName == 'hashCode') return target.hashCode;
      if (propertyName == 'runtimeType') return (Type).runtimeType;
      throw RuntimeD4rtException(
        "Undefined static member '$propertyName' on class '${base.name}'.",
      );
    } else if (target is InterpretedClass) {
      // Static Access (no change)
      try {
        // Check static fields first (no inheritance for static fields in Dart)
        return target.getStaticField(propertyName);
      } on RuntimeD4rtException catch (_) {
        // If not a field, check static methods/getters
        InterpretedFunction? staticMember = target.findStaticGetter(
          propertyName,
        );
        staticMember ??= target.findStaticMethod(propertyName);

        if (staticMember != null) {
          if (staticMember.isGetter) {
            return staticMember.call(this, [], {}); // Call static getter
          } else {
            // Return static method function itself (not bound)
            return staticMember;
          }
        } else {
          // Constructor tear-off: `C.new` or `C.named`
          final ctorName = propertyName == 'new' ? '' : propertyName;
          final ctor = target.findConstructor(ctorName);
          if (ctor != null) {
            return ctor;
          }
          if (propertyName == 'new' && target.constructors.isEmpty) {
            return target;
          }
          // Cluster C32/C33: class-as-value (Type literal) semantics. When
          // a script binds a class identifier to a `Type` variable and
          // reads `Object` getters off it (`hashCode`, `runtimeType`), the
          // expected behaviour is `Object.hashCode` / `Object.runtimeType`
          // on the Type instance, not a static-member lookup on the class.
          // Fall back to the underlying Dart object's getters before
          // reporting an undefined-static error.
          if (propertyName == 'hashCode') {
            return target.hashCode;
          }
          if (propertyName == 'runtimeType') {
            return (Type).runtimeType;
          }
          throw RuntimeD4rtException(
            "Undefined static member '$propertyName' on class '${target.name}'.",
          );
        }
      }
    } else if (target is BoundSuper) {
      // Super Property Access
      final instance = target.instance;
      for (final currentClass in _superLookupChain(target)) {
        // Check instance field declared on this superclass or mixin.
        // Verifying declaration on the live class avoids reading fields
        // deleted in a hot reload and preserves subclass getter overrides.
        if (_declaresLocalField(currentClass, propertyName)) {
          try {
            return instance.getField(propertyName);
          } on RuntimeD4rtException {
            // Field not initialized on instance; continue to getter/method lookup
          }
        }

        // Check concrete instance getter on the current class
        final getter = currentClass.getters[propertyName];
        if (getter != null && !getter.isAbstract) {
          // Bind getter to the original instance and call
          return getter.bind(instance).call(this, [], {});
        }
        // Check concrete instance method on the current class
        final method = currentClass.methods[propertyName];
        if (method != null && !method.isAbstract) {
          // Bind method to the original instance and return the bound method
          return method.bind(instance);
        }
      }
      // Implicit Object superclass members
      switch (propertyName) {
        case 'hashCode':
          return instance.hashCode;
        case 'runtimeType':
          return instance.runtimeTypeValue;
        case 'toString':
          return NativeFunction(
            (_, args, _, _) {
              if (args.isNotEmpty) {
                throw RuntimeD4rtException("toString() takes no arguments.");
              }
              return "Instance of '${instance.klass.name}'";
            },
            arity: 0,
            name: 'toString',
          );
      }
      // Check abstract getter/method stubs in the super chain (in Dart, an
      // abstract forwarder on a concrete superclass dispatches to
      // `this.noSuchMethod`, or returns a bound tear-off for methods).
      for (final currentClass in _superLookupChain(target)) {
        final abstractGetter = currentClass.getters[propertyName];
        if (abstractGetter != null &&
            abstractGetter.isAbstract &&
            instance.klass.hasNonTrivialNoSuchMethod) {
          return abstractGetter.bind(instance).call(this, [], {});
        }
        final abstractMethod = currentClass.methods[propertyName];
        if (abstractMethod != null &&
            abstractMethod.isAbstract &&
            instance.klass.hasNonTrivialNoSuchMethod) {
          return abstractMethod.bind(instance);
        }
      }
      final superNsm = _findConcreteSuperMethodInChain(target, 'noSuchMethod');
      if (superNsm != null) {
        return superNsm.bind(instance).call(
          this,
          [Invocation.getter(canonicalSymbol(propertyName))],
          const {},
        );
      }
      // Not found in superclass hierarchy
      throw UndefinedMemberD4rtException(
        "Undefined property '$propertyName' accessed via 'super' on instance of '${instance.klass.name}'.",
        memberName: propertyName,
      );
    } else if (target is BridgedClass) {
      final bridgedClass = target;
      if (Logger.isDebug) {
        Logger.debug(
          "[SPropertyAccess] Static access on BridgedClass: ${bridgedClass.name}.$propertyName",
        );
      }

      final staticGetter = bridgedClass.findStaticGetterAdapter(propertyName);
      if (staticGetter != null) {
        if (Logger.isDebug) {
          Logger.debug("[SPropertyAccess]   Found static getter adapter.");
        }
        return wrapNativeReturnValue(
          staticGetter(this),
        ); // Call static getter adapter
      }

      final staticMethod = bridgedClass.findStaticMethodAdapter(propertyName);
      if (staticMethod != null) {
        if (Logger.isDebug) {
          Logger.debug("[SPropertyAccess]   Found static method adapter.");
        }
        throw UnimplementedD4rtException(
          "Returning bridged static methods as values from SPropertyAccess is not yet supported.",
        );
        // return BridgedStaticMethodCallable(bridgedClass, staticMethod, propertyName);
      } else {
        // Cluster C32: class-as-value (Type literal) semantics. A script
        // that does `final Type t = SomeBridgedClass; t.hashCode;` expects
        // `Object.hashCode` on the Type instance, not a static-member
        // lookup on the bridged class. Fall back to the underlying Dart
        // object's getters before reporting an undefined-static error.
        if (propertyName == 'hashCode') {
          return bridgedClass.hashCode;
        }
        if (propertyName == 'runtimeType') {
          return (Type).runtimeType;
        }
        throw RuntimeD4rtException(
          "Undefined static member '$propertyName' on bridged class '${bridgedClass.name}'.",
        );
      }
    } else if (toBridgedInstance(target).$2) {
      final bridgedInstance = toBridgedInstance(target).$1!;
      if (Logger.isDebug) {
        Logger.debug(
          "[SPropertyAccess] Access on BridgedInstance: ${bridgedInstance.bridgedClass.name}.$propertyName",
        );
      }
      // GEN-075: Use nativeObject for Object properties
      switch (propertyName) {
        case 'runtimeType':
          return bridgedInstance.nativeObject.runtimeType;
        case 'hashCode':
          return bridgedInstance.nativeObject.hashCode;
        default:
      }
      final getterAdapter = bridgedInstance.bridgedClass
          .findInstanceGetterAdapter(propertyName);
      if (getterAdapter != null) {
        if (Logger.isDebug) {
          Logger.debug("[SPropertyAccess]   Found instance getter adapter.");
        }
        return getterAdapter(
          this,
          bridgedInstance.nativeObject,
        ); // Call instance getter adapter
      }

      final methodAdapter = bridgedInstance.bridgedClass
          .findInstanceMethodAdapter(propertyName);
      if (methodAdapter != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPropertyAccess]   Found instance method adapter. Binding...",
          );
        }
        // Return a callable bound to the instance
        return BridgedMethodCallable(
          bridgedInstance,
          methodAdapter,
          propertyName,
        );
      }

      // Cluster-12 (priority 3): Walk the registered supertype chain when
      // the leaf bridge has no matching getter/method. See
      // [InterpreterVisitorExtension.lookupOnBridgedSupertypes].
      final supertypeMatch = lookupOnBridgedSupertypes(
        bridgedInstance,
        propertyName,
      );
      if (supertypeMatch.$2) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPropertyAccess]   Resolved '$propertyName' via supertype walk on '${bridgedInstance.bridgedClass.name}'.",
          );
        }
        return supertypeMatch.$1;
      }

      // Try extension lookup before throwing error
      if (Logger.isDebug) {
        Logger.debug(
          "[SPropertyAccess] Direct access failed for '$propertyName' on BridgedInstance. Trying extension lookup...",
        );
      }
      final extensionMember = environment.findExtensionMember(
        bridgedInstance,
        propertyName,
      );

      if (extensionMember is ExtensionMemberCallable) {
        if (extensionMember.isGetter) {
          if (Logger.isDebug) {
            Logger.debug(
              "[SPropertyAccess] Found extension getter '$propertyName' for BridgedInstance. Calling...",
            );
          }
          // Getters are called with the native object as the first positional argument
          final extensionPositionalArgs = [bridgedInstance.nativeObject];
          return extensionMember.call(this, extensionPositionalArgs, {});
        } else if (!extensionMember.isOperator && !extensionMember.isSetter) {
          if (Logger.isDebug) {
            Logger.debug(
              "[SPropertyAccess] Found extension method '$propertyName' for BridgedInstance. Returning tear-off.",
            );
          }
          return BoundExtensionCallable(
            bridgedInstance.nativeObject,
            extensionMember,
          );
        }
      }

      // Fix I: Check if the nativeObject is actually an Enum
      if (bridgedInstance.nativeObject is Enum) {
        final enumObj = bridgedInstance.nativeObject as Enum;
        // Fast path: built-in enum members. Keep this BEFORE the
        // BridgedEnumValue lookup — the lookup is O(N*M) over all registered
        // bridged enums and would dominate hot paths like `.name`/`.index`.
        switch (propertyName) {
          case 'name':
            return enumObj.name;
          case 'index':
            return enumObj.index;
          case 'hashCode':
            return enumObj.hashCode;
          case 'runtimeType':
            return enumObj.runtimeType;
          case 'toString':
            return NativeFunction(
              (visitor, args, namedArgs, typeArgs) => enumObj.toString(),
              arity: 0,
              name: 'toString',
            );
        }
        // Cluster-26 (Key.label dispatch): If the enum has a registered
        // BridgedEnumValue, dispatch through it so custom getters (e.g.
        // KeyEventType.label) registered on the BridgedEnumDefinition resolve.
        // The G-DCLI-05 prefix match in toBridgedClass can otherwise wrap a
        // native enum (KeyEventType) under an unrelated BridgedClass (Key).
        // Walks the current scope chain (which extends from the per-module
        // env where bridges register the BridgedEnum). Falls back to the
        // global env for runners that pre-populate enums there.
        final bridgedEnumValue =
            environment.getBridgedEnumValue(enumObj) ??
            globalEnvironment.getBridgedEnumValue(enumObj);
        if (bridgedEnumValue != null) {
          try {
            return bridgedEnumValue.get(propertyName);
          } on RuntimeD4rtException {
            // Fall through to the member-absent error below.
          }
        }
      }

      // D2: If the bridged instance wraps a D4InterpretedProxy (a native
      // proxy that holds a back-reference to the originating
      // [InterpretedInstance]), retry the property access on the wrapped
      // instance. Used for proxies like D4rtCustomPainter that route
      // bridged-callback dispatch to script-defined fields/getters
      // (e.g. `progress`) declared on the script's CustomPainter subclass.
      final native = bridgedInstance.nativeObject;
      if (native is D4InterpretedProxy) {
        final inner = native.d4rtInstance;
        if (inner is InterpretedInstance) {
          try {
            return inner.get(propertyName, visitor: this);
          } catch (_) {
            // Fall through to the member-absent error below.
          }
        }
      }

      throw UndefinedMemberD4rtException(
        "Class '${bridgedInstance.bridgedClass.name}' has no instance getter "
        "'$propertyName'.",
        memberName: propertyName,
      );
    } else if (target is InterpretedRecord) {
      return _getRecordMember(target, propertyName);
    } else if (target is Record) {
      // E6: native Dart Record (e.g., produced by `Iterable.indexed`).
      // Route positional access via dynamic dispatch — see
      // _accessNativeRecordField for the limitations.
      return _accessNativeRecordField(target, propertyName);
    } else if (target is BridgedEnumValue) {
      return target.get(propertyName);
    } else if (target is BridgedEnum) {
      if (Logger.isDebug) {
        Logger.debug(
          "[SPropertyAccess] Accessing value on BridgedEnum: ${target.name}.$propertyName",
        );
      }
      final enumValue = target.getValue(propertyName);
      if (enumValue != null) {
        return enumValue; // Return the BridgedEnumValue
      } else {
        throw RuntimeD4rtException(
          "Undefined enum value '$propertyName' on bridged enum '${target.name}'.",
        );
      }
    } else if (target is BoundBridgedSuper) {
      final instance = target.instance; // The interpreted 'this' instance
      final bridgedSuper = target.startLookupClass;
      // RC-6: Use nativeProxy as fallback when bridgedSuperObject is null.
      // This supports abstract class adapters (like _InterpretedState for State).
      final nativeSuperObject =
          instance.bridgedSuperObject ?? instance.nativeProxy;

      if (nativeSuperObject == null) {
        throw RuntimeD4rtException(
          "Internal error: Cannot access super property '$propertyName' on bridged superclass '${bridgedSuper.name}' because the native super object is missing.",
        );
      }

      // Try the bridged getter
      final getterAdapter = bridgedSuper.findInstanceGetterAdapter(
        propertyName,
      );
      if (getterAdapter != null) {
        try {
          return getterAdapter(this, nativeSuperObject);
        } catch (e, s) {
          Logger.error(
            "Native exception during super access to bridged getter '${bridgedSuper.name}.$propertyName': $e\n$s",
          );
          throw RuntimeD4rtException(
            "Native error during super access to bridged getter '$propertyName': $e",
            originalException: e,
            originalStackTrace: s,
          );
        }
      }

      // Try the bridged method (for tear-off)
      final methodAdapter = bridgedSuper.findInstanceMethodAdapter(
        propertyName,
      );
      if (methodAdapter != null) {
        // Return a callable bound to the native object
        return BridgedSuperMethodCallable(
          nativeSuperObject,
          methodAdapter,
          propertyName,
          bridgedSuper.name,
        );
      }

      // Not found
      throw UndefinedMemberD4rtException(
        "Undefined property or method '$propertyName' accessed via 'super' on bridged superclass '${bridgedSuper.name}'.",
        memberName: propertyName,
      );
    } else if (target is Callable) {
      // ENG-006: Handle property access on function objects (closures, NativeFunctions)
      if (Logger.isDebug) {
        Logger.debug(
          "[SPropertyAccess] Access on Callable: ${target.runtimeType}.$propertyName",
        );
      }
      switch (propertyName) {
        case 'runtimeType':
          return environment.getRuntimeType(target) ?? target.runtimeType;
        case 'hashCode':
          return target.hashCode;
        case 'toString':
          return NativeFunction(
            (visitor, args, namedArgs, typeArgs) => target.toString(),
            arity: 0,
            name: 'toString',
          );
        case 'call':
          return target; // Tear-off
        default:
          throw UndefinedMemberD4rtException(
            "Undefined property '$propertyName' on function object (${target.runtimeType}).",
            memberName: propertyName,
          );
      }
    } else {
      // Check if target is a native enum that has been bridged
      final bridgedEnumValue = environment.getBridgedEnumValue(target);
      if (bridgedEnumValue != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPropertyAccess] Found bridged enum value for native enum ${target.runtimeType}",
          );
        }
        try {
          return bridgedEnumValue.get(propertyName);
        } catch (e) {
          throw UndefinedMemberD4rtException(
            "Undefined property '$propertyName' on bridged enum value '${bridgedEnumValue.name}'.",
            memberName: propertyName,
          );
        }
      }

      // Fix I: Generic Enum property access for raw Enum targets
      if (target is Enum) {
        switch (propertyName) {
          case 'name':
            return (target).name;
          case 'index':
            return (target).index;
          case 'hashCode':
            return target.hashCode;
          case 'runtimeType':
            return target.runtimeType;
          case 'toString':
            return NativeFunction(
              (visitor, args, namedArgs, typeArgs) => target.toString(),
              arity: 0,
              name: 'toString',
            );
        }
      }

      if (Logger.isDebug) {
        Logger.debug(
          "[SPropertyAccess] Looking for extension getter '$propertyName' for target type ${target.runtimeType}.",
        );
      }
      final extensionCallable = environment.findExtensionMember(
        target,
        propertyName,
      );

      if (extensionCallable is ExtensionMemberCallable &&
          extensionCallable.isGetter) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SPropertyAccess] Found extension getter '$propertyName'. Calling...",
          );
        }
        // Prepend the target instance to the positional arguments for the extension call
        final extensionPositionalArgs = [
          target,
        ]; // Getters take no explicit args
        try {
          // Call the extension getter
          return extensionCallable.call(this, extensionPositionalArgs, {});
        } on ReturnException catch (e) {
          return e.value;
        } catch (e) {
          throw RuntimeD4rtException(
            "Error executing extension getter '$propertyName': $e",
          );
        }
      } else {
        // GEN-C3c: Universal Object-member fallback for arbitrary native
        // targets. Every Dart Object has `toString`, `hashCode`, and
        // `runtimeType`; these must always resolve regardless of whether the
        // runtime type is bridged or not. Mirrors the BridgedInstance branch
        // (GEN-075) above and the Callable branch at ENG-006. `target` is
        // non-null here — the early-return at the top of visitPropertyAccess
        // handles the null-receiver case.
        switch (propertyName) {
          case 'hashCode':
            return target.hashCode;
          case 'runtimeType':
            return target.runtimeType;
          case 'toString':
            return NativeFunction(
              (visitor, args, namedArgs, typeArgs) => target.toString(),
              arity: 0,
              name: 'toString',
            );
        }

        // No extension getter found either, rethrow the original stdlib error
        if (Logger.isDebug) {
          Logger.debug(
            "[SPropertyAccess] Extension getter '$propertyName' not found. Rethrowing original error.",
          );
        }
        throw UndefinedMemberD4rtException(
          "Undefined property or method '$propertyName' on ${target.runtimeType}.",
          memberName: propertyName,
        );
      }
    }
  }

  String stringify(Object? value) {
    if (value == null) return 'null';
    if (value is bool) return value.toString();
    if (value is InterpretedInstance) {
      // Dispatch to the user-defined toString() method if present so string
      // interpolation honours overrides like `class Foo { String toString() => ... }`.
      final toStringMethod = value.klass.findInstanceMethod('toString');
      if (toStringMethod != null) {
        Object? result;
        try {
          result = toStringMethod
              .bind(value)
              .call(this, const <Object?>[], const <String, Object?>{});
        } on ReturnException catch (e) {
          result = e.value;
        }
        if (result is String) return result;
        if (result == null) return 'null';
        return result.toString();
      }
    }
    return value.toString();
  }

  @override
  Object? visitIfStatement(SIfStatement node) {
    // Evaluate the expression
    final expressionValue = node.condition!.accept<Object?>(this);

    // If the evaluation returns an AsyncSuspensionRequest, return it immediately
    if (expressionValue is AsyncSuspensionRequest) {
      if (Logger.isDebug) {
        Logger.debug(
          "[SIfStatement] Expression suspended (AsyncSuspensionRequest). Propagating.",
        );
      }
      return expressionValue;
    }

    // Check if this is an if-case statement (pattern matching)
    final caseClause = node.caseClause;
    if (caseClause != null) {
      // This is an if-case statement: if (expr case Pattern when guard) { ... }
      final cc = caseClause;
      final gp = cc.guardedPattern;
      final pattern = gp.pattern;
      final guard = gp.whenClause?.expression;
      Object? matchValue = expressionValue;
      while (matchValue is InterpretedExtensionTypeInstance) {
        matchValue = matchValue.representationValue;
      }

      // Create a temporary environment for pattern variable bindings
      final caseEnvironment = Environment(enclosing: environment);

      try {
        // Attempt to match the pattern against the expression value
        _matchAndBind(pattern, matchValue, caseEnvironment);
        if (Logger.isDebug) {
          Logger.debug(
            "[SIfStatement] Pattern ${pattern.runtimeType} matched value ${expressionValue?.runtimeType}",
          );
        }

        // Pattern matched, now check the guard (if it exists)
        bool guardPassed = true;
        if (guard != null) {
          final previousVisitorEnv = environment;
          try {
            environment = caseEnvironment; // Evaluate guard in case scope
            final guardResult = guard.accept<Object?>(this);
            if (guardResult is! bool) {
              throw RuntimeD4rtException(
                "If-case 'when' clause must evaluate to a boolean.",
              );
            }
            guardPassed = guardResult;
            if (Logger.isDebug) {
              Logger.debug("[SIfStatement] Guard evaluated to: $guardPassed");
            }
          } finally {
            environment = previousVisitorEnv;
          }
        }

        // If pattern matched and guard passed, execute thenStatement
        if (guardPassed) {
          final previousVisitorEnv = environment;
          try {
            environment = caseEnvironment; // Execute body in case scope
            node.thenStatement!.accept<Object?>(this);
          } finally {
            environment = previousVisitorEnv;
          }
        } else if (node.elseStatement != null) {
          // Guard failed, execute elseStatement
          node.elseStatement!.accept<Object?>(this);
        }
      } on PatternMatchD4rtException {
        // Pattern didn't match, execute elseStatement if present
        if (Logger.isDebug) {
          Logger.debug(
            "[SIfStatement] Pattern ${pattern.runtimeType} did not match. Executing else if present.",
          );
        }
        if (node.elseStatement != null) {
          node.elseStatement!.accept<Object?>(this);
        }
      }

      return null;
    }

    // Regular boolean condition if statement
    bool conditionResult;
    final bridgedInstance = toBridgedInstance(expressionValue);
    if (expressionValue is bool) {
      conditionResult = expressionValue;
    } else if (bridgedInstance.$2 && bridgedInstance.$1?.nativeObject is bool) {
      conditionResult = bridgedInstance.$1!.nativeObject as bool;
    } else {
      throw D4rtTypeError(
        "The condition of an 'if' must be a boolean, but was ${expressionValue?.runtimeType}.",
      );
    }

    if (conditionResult) {
      String? promotedVar;
      final cond = node.condition;
      if (cond is SIsExpression &&
          !cond.isNot &&
          cond.expression is SSimpleIdentifier) {
        final targetTypeName = cond.type is SNamedType
            ? (cond.type as SNamedType).name?.name
            : null;
        if (targetTypeName != 'dynamic') {
          promotedVar = (cond.expression as SSimpleIdentifier).name;
        }
      }
      if (promotedVar != null) {
        final added = _promotedNonDynamicVars.add(promotedVar);
        try {
          node.thenStatement!.accept<Object?>(this);
        } finally {
          if (added) _promotedNonDynamicVars.remove(promotedVar);
        }
      } else {
        node.thenStatement!.accept<Object?>(this);
      }
    } else if (node.elseStatement != null) {
      node.elseStatement!.accept<Object?>(this);
    }

    return null; // The If instruction normally ends with null
  }

  @override
  Object? visitWhileStatement(SWhileStatement node) {
    final labels = _labelsOf(node);
    if (labels.isEmpty && AstFastCompiler.tryRunWhileStatement(this, node)) {
      return null;
    }
    syncLoopDepth++;
    try {
      while (true) {
        final conditionValue = node.condition!.accept<Object?>(this);
        bool conditionResult;
        if (conditionValue is bool) {
          conditionResult = conditionValue;
        } else {
          final bridgedInstance = toBridgedInstance(conditionValue);
          if (bridgedInstance.$2 && bridgedInstance.$1?.nativeObject is bool) {
            conditionResult = bridgedInstance.$1!.nativeObject as bool;
          } else {
            throw D4rtTypeError(
              "The condition of a 'while' loop must be a boolean, but was ${conditionValue?.runtimeType}.",
            );
          }
        }

        if (!conditionResult) {
          break;
        }

        try {
          node.body!.accept<Object?>(this);
        } on BreakException catch (e) {
          if (e.label == null || labels.contains(e.label)) {
            break;
          } else {
            rethrow;
          }
        } on ContinueException catch (e) {
          if (e.label == null || labels.contains(e.label)) {
            continue;
          } else {
            rethrow;
          }
        }

        if (controlFlow != kFlowNormal) {
          if (controlFlow == kFlowBreak) {
            controlFlow = kFlowNormal;
            break;
          }
          if (controlFlow == kFlowContinue) {
            controlFlow = kFlowNormal;
            continue;
          }
          return null;
        }
      }
    } finally {
      syncLoopDepth--;
    }
    return null;
  }

  @override
  Object? visitDoStatement(SDoStatement node) {
    final labels = _labelsOf(node);
    if (labels.isEmpty && AstFastCompiler.tryRunDoStatement(this, node)) {
      return null;
    }
    syncLoopDepth++;
    try {
      do {
        try {
          node.body!.accept<Object?>(this);
        } on BreakException catch (e) {
          if (e.label == null || labels.contains(e.label)) {
            break;
          } else {
            rethrow;
          }
        } on ContinueException catch (e) {
          if (e.label == null || labels.contains(e.label)) {
            // Fall through to condition check.
          } else {
            rethrow;
          }
        }

        if (controlFlow != kFlowNormal) {
          if (controlFlow == kFlowBreak) {
            controlFlow = kFlowNormal;
            break;
          }
          if (controlFlow == kFlowContinue) {
            controlFlow = kFlowNormal;
          } else {
            return null;
          }
        }

        final conditionValue = node.condition!.accept<Object?>(this);
        bool conditionResult;
        if (conditionValue is bool) {
          conditionResult = conditionValue;
        } else {
          final bridgedInstance = toBridgedInstance(conditionValue);
          if (bridgedInstance.$2 && bridgedInstance.$1?.nativeObject is bool) {
            conditionResult = bridgedInstance.$1!.nativeObject as bool;
          } else {
            throw D4rtTypeError(
              "The condition of a 'do-while' loop must be a boolean, but was ${conditionValue?.runtimeType}.",
            );
          }
        }

        if (!conditionResult) {
          break;
        }
      } while (true);
    } finally {
      syncLoopDepth--;
    }

    return null;
  }

  @override
  Object? visitForStatement(SForStatement node) {
    final labels = _labelsOf(node);
    if (labels.isEmpty && AstFastCompiler.tryRunForStatement(this, node)) {
      return null;
    }
    final loopParts = node.forLoopParts;

    if (loopParts is SForPartsWithDeclarations) {
      // Classic for loop: for (var i = 0; ... ; ...)
      _executeClassicFor(
        loopParts.variables,
        loopParts.condition,
        loopParts.updaters,
        node.body!,
        labels,
      );
    } else if (loopParts is SForPartsWithExpression) {
      // Classic for loop: for (i = 0; ... ; ...)
      _executeClassicFor(
        loopParts.initialization,
        loopParts.condition,
        loopParts.updaters,
        node.body!,
        labels,
      );
    } else if (loopParts is SForEachPartsWithDeclaration) {
      // For-in loop: for (var item in list) or await for (var item in stream)
      if (loopParts.isAwait) {
        // await for loop - expect Stream
        return _executeAwaitForIn(
          loopParts.loopVariable!,
          loopParts.iterable!,
          node.body!,
          labels,
        );
      } else {
        // Regular for-in loop - expect Iterable
        _executeForIn(
          loopParts.loopVariable!,
          loopParts.iterable!,
          node.body!,
          labels,
        );
      }
    } else if (loopParts is SForEachPartsWithIdentifier) {
      // For-in loop: for (item in list) or await for (item in stream)
      if (loopParts.isAwait) {
        // await for loop - expect Stream
        return _executeAwaitForIn(
          loopParts.identifier!,
          loopParts.iterable!,
          node.body!,
          labels,
        );
      } else {
        // Regular for-in loop - expect Iterable
        _executeForIn(
          loopParts.identifier!,
          loopParts.iterable!,
          node.body!,
          labels,
        );
      }
    } else if (loopParts is SForEachPartsWithPattern) {
      // Dart 3 record-pattern for-in:
      //   for (final (int i, String label) in list.indexed) { ... }
      _executeForInWithPattern(
        loopParts.pattern!,
        loopParts.iterable!,
        node.body!,
        labels,
      );
    } else {
      // Should not happen with valid Dart code
      throw StateD4rtException(
        'Unknown ForLoopParts type: ${loopParts.runtimeType}',
      );
    }

    return null; // For loops don't produce a value
  }

  // T8/F5 — per-classic-for cache of "does the loop body / condition /
  // updaters contain a closure (SFunctionExpression)?", keyed by the body
  // node's identity. The subtree walk runs once per for-statement, not per
  // execution. Mirror of the analyzer-based version in `tom_d4rt`.
  final Expando<bool> _classicForHasClosure = Expando<bool>();

  bool _subtreeContainsClosure(SAstNode node) {
    final v = _SClosurePresenceVisitor();
    v.visitNode(node);
    return v.found;
  }

  /// True when any closure may capture this classic-for's per-iteration loop
  /// binding (closure present in the body, condition, or updaters). When
  /// false, a single reused `Environment` is observably identical to a fresh
  /// per-iteration one — letting us skip two `Environment` allocations per
  /// iteration. Result is cached on the `body` node (one per for-statement).
  bool _classicForCapturesClosure(
    SAstNode? condition,
    List<SAstNode>? updaters,
    SAstNode body,
  ) {
    final cached = _classicForHasClosure[body];
    if (cached != null) return cached;
    var result = _subtreeContainsClosure(body);
    if (!result && condition != null) {
      result = _subtreeContainsClosure(condition);
    }
    if (!result && updaters != null) {
      for (final u in updaters) {
        if (_subtreeContainsClosure(u)) {
          result = true;
          break;
        }
      }
    }
    _classicForHasClosure[body] = result;
    return result;
  }

  /// Evaluate a `for`-loop condition to a `bool`, unwrapping a bridged bool.
  bool _evalForCondition(SAstNode condition) {
    final evalResult = condition.accept<Object?>(this);
    if (evalResult is bool) return evalResult;
    final bridgedInstance = toBridgedInstance(evalResult);
    if (bridgedInstance.$2 && bridgedInstance.$1?.nativeObject is bool) {
      return bridgedInstance.$1!.nativeObject as bool;
    }
    throw D4rtTypeError(
      "The condition of a 'for' loop must be a boolean, but was ${evalResult?.runtimeType}.",
    );
  }

  // Helper method to execute the logic of a classic for loop.
  //
  // GEN-111 — per-iteration scope (mirror of `tom_d4rt`). Each iteration
  // introduces a fresh binding of every loop variable; closures created
  // in the body must capture that per-iteration binding so calling them
  // later returns the iteration's value rather than the post-loop one.
  void _executeClassicFor(
    SAstNode? initialization,
    SAstNode? condition,
    List<SAstNode>? updaters,
    SAstNode body,
    Set<String> labels,
  ) {
    final outerEnv = environment;

    final loopVarNames = <String>[];
    if (initialization is SVariableDeclarationList) {
      for (final v in initialization.variables) {
        loopVarNames.add(v.name!.name);
      }
    }

    final scratchEnv = Environment(enclosing: outerEnv);
    environment = scratchEnv;
    try {
      if (initialization != null) {
        initialization.accept<Object?>(this);
      }
    } finally {
      environment = outerEnv;
    }
    final currentValues = <String, Object?>{
      for (final name in loopVarNames) name: scratchEnv.get(name),
    };

    // T8/F5 fast path — no closure can capture the loop binding, so reuse a
    // single environment across all iterations instead of allocating a fresh
    // `iterEnv` + `updateEnv` per iteration.
    if (!_classicForCapturesClosure(condition, updaters, body)) {
      final loopEnv = Environment(enclosing: outerEnv);
      for (final name in loopVarNames) {
        loopEnv.define(name, currentValues[name]);
      }
      environment = loopEnv;
      syncLoopDepth++;
      try {
        while (true) {
          if (condition != null && !_evalForCondition(condition)) break;

          try {
            body.accept<Object?>(this);
          } on BreakException catch (e) {
            if (e.label == null || labels.contains(e.label)) {
              break;
            }
            rethrow;
          } on ContinueException catch (e) {
            if (e.label != null && !labels.contains(e.label)) {
              rethrow;
            }
          }

          if (controlFlow != kFlowNormal) {
            if (controlFlow == kFlowBreak) {
              controlFlow = kFlowNormal;
              break;
            }
            if (controlFlow == kFlowContinue) {
              controlFlow = kFlowNormal;
            } else {
              return;
            }
          }

          if (updaters != null && updaters.isNotEmpty) {
            try {
              for (final updater in updaters) {
                updater.accept<Object?>(this);
              }
            } on BreakException {
              break;
            }
          }
        }
      } finally {
        syncLoopDepth--;
        environment = outerEnv;
      }
      return;
    }

    syncLoopDepth++;
    try {
      while (true) {
        final iterEnv = Environment(enclosing: outerEnv);
        for (final name in loopVarNames) {
          iterEnv.define(name, currentValues[name]);
        }
        environment = iterEnv;

        bool conditionResult = true;
        if (condition != null) {
          conditionResult = _evalForCondition(condition);
        }
        if (!conditionResult) break;

        try {
          body.accept<Object?>(this);
        } on BreakException catch (e) {
          if (e.label == null || labels.contains(e.label)) {
            break;
          } else {
            rethrow;
          }
        } on ContinueException catch (e) {
          if (e.label == null || labels.contains(e.label)) {
            // Fall through to the updater section.
          } else {
            rethrow;
          }
        }

        if (controlFlow != kFlowNormal) {
          if (controlFlow == kFlowBreak) {
            controlFlow = kFlowNormal;
            break;
          }
          if (controlFlow == kFlowContinue) {
            controlFlow = kFlowNormal;
          } else {
            return;
          }
        }

        for (final name in loopVarNames) {
          currentValues[name] = iterEnv.get(name);
        }

        if (updaters != null && updaters.isNotEmpty) {
          final updateEnv = Environment(enclosing: outerEnv);
          for (final name in loopVarNames) {
            updateEnv.define(name, currentValues[name]);
          }
          environment = updateEnv;
          try {
            for (final updater in updaters) {
              updater.accept<Object?>(this);
            }
          } on BreakException {
            break;
          }
          for (final name in loopVarNames) {
            currentValues[name] = updateEnv.get(name);
          }
        }
      }
    } finally {
      syncLoopDepth--;
      environment = outerEnv;
    }
  }

  // Helper method to execute the logic of a for-in loop (simplified)
  void _executeForIn(
    SAstNode loopVariableOrIdentifier,
    SAstNode iterableExpression,
    SAstNode body,
    Set<String> labels,
  ) {
    final expressionValue = iterableExpression.accept<Object?>(this);

    // Handle iterable being BridgedInstance<Iterable>
    Object? iterableValue;
    if (toBridgedInstance(expressionValue).$2) {
      final bridgedInstance = toBridgedInstance(expressionValue).$1!;
      if (bridgedInstance.nativeObject is Iterable) {
        iterableValue = bridgedInstance.nativeObject;
      } else {
        throw RuntimeD4rtException(
          'Value used in for-in loop must be an Iterable, but got BridgedInstance containing ${bridgedInstance.nativeObject.runtimeType}',
        );
      }
    } else if (expressionValue is Iterable) {
      iterableValue = expressionValue;
    } else {
      // Interpreted iterables resolve through their `iterator` member.
      final resolved = forInIterableOf(expressionValue, this);
      if (resolved == null) {
        throw RuntimeD4rtException(
          'Value used in for-in loop must be an Iterable, but got ${expressionValue?.runtimeType}',
        );
      }
      iterableValue = resolved;
    }

    if (iterableValue is Iterable) {
      // Check the unwrapped iterableValue
      final loopEnvironment = Environment(enclosing: environment);
      final previousEnvironment = environment;
      environment = loopEnvironment;

      try {
        String variableName;
        InterpretedInstance? thisAssignTarget;
        final declaresVariable =
            loopVariableOrIdentifier is SDeclaredIdentifier;
        if (loopVariableOrIdentifier is SDeclaredIdentifier) {
          variableName = loopVariableOrIdentifier.identifier!.name;
        } else if (loopVariableOrIdentifier is SSimpleIdentifier) {
          variableName = loopVariableOrIdentifier.name;
          try {
            environment.get(variableName); // Check existence
          } catch (e) {
            Object? selfVal;
            try {
              selfVal = environment.get('this');
            } catch (_) {}
            if (selfVal is InterpretedInstance &&
                (selfVal.klass.declaresInstanceField(variableName) ||
                    selfVal.klass.findInstanceSetter(variableName) != null)) {
              thisAssignTarget = selfVal;
            } else {
              throw RuntimeD4rtException(
                "Variable '$variableName' for for-in loop is not defined.",
              );
            }
          }
        } else {
          throw StateD4rtException(
            'Unexpected for-in loop variable type: ${loopVariableOrIdentifier.runtimeType}',
          );
        }

        // Reuse a single iteration (and block) frame when the body contains no
        // closure that could capture per-iteration bindings.
        final capturesClosure = _classicForHasClosure[body] ??=
            _subtreeContainsClosure(body);
        final reusableBlock = !capturesClosure && body is SBlock ? body : null;
        final reusableBlockEnv =
            reusableBlock != null && _blockNeedsOwnFrame(reusableBlock)
            ? Environment(enclosing: loopEnvironment)
            : null;

        // Iterate over the native list
        syncLoopDepth++;
        try {
          for (final element in iterableValue) {
            if (declaresVariable) {
              if (capturesClosure) {
                final iterationEnvironment = Environment(
                  enclosing: loopEnvironment,
                )..define(variableName, element);
                environment = iterationEnvironment;
              } else {
                loopEnvironment.setLoopLocal(variableName, element);
                environment = loopEnvironment;
              }
            } else if (thisAssignTarget != null) {
              thisAssignTarget.set(variableName, element, this);
            } else {
              environment.assign(variableName, element);
            }

            try {
              if (reusableBlock != null) {
                if (reusableBlockEnv != null) {
                  reusableBlockEnv.clearLocals();
                  executeBlock(reusableBlock.statements, reusableBlockEnv);
                } else {
                  executeBlock(reusableBlock.statements, environment);
                }
              } else {
                body.accept<Object?>(this);
              }
            } on BreakException catch (e) {
              if (e.label == null || labels.contains(e.label)) {
                break;
              } else {
                rethrow;
              }
            } on ContinueException catch (e) {
              if (e.label == null || labels.contains(e.label)) {
                continue;
              } else {
                rethrow;
              }
            }

            if (controlFlow != kFlowNormal) {
              if (controlFlow == kFlowBreak) {
                controlFlow = kFlowNormal;
                break;
              }
              if (controlFlow == kFlowContinue) {
                controlFlow = kFlowNormal;
                continue;
              }
              return;
            }
          }
        } finally {
          syncLoopDepth--;
        }
      } finally {
        // Restore previous environment
        environment = previousEnvironment;
      }
    } else {
      // Should not happen after the check above
      throw StateD4rtException(
        'Internal error: Expected Iterable but got ${iterableValue.runtimeType}',
      );
    }
  }

  // Helper: execute `for (final/var <pattern> in <iterable>) <body>`
  // The pattern is destructured via _matchAndBind on each iteration, binding
  // its named captures into a fresh per-iteration environment so break/continue
  // behave identically to the other for-in variants.
  void _executeForInWithPattern(
    SDartPattern pattern,
    SAstNode iterableExpression,
    SAstNode body,
    Set<String> labels,
  ) {
    final expressionValue = iterableExpression.accept<Object?>(this);

    Iterable<Object?> iterableValue;
    if (expressionValue is Iterable) {
      iterableValue = expressionValue;
    } else if (toBridgedInstance(expressionValue).$2) {
      final bridgedInstance = toBridgedInstance(expressionValue).$1!;
      if (bridgedInstance.nativeObject is Iterable) {
        iterableValue = bridgedInstance.nativeObject as Iterable;
      } else {
        throw RuntimeD4rtException(
          'Value used in for-in loop must be an Iterable, but got BridgedInstance containing ${bridgedInstance.nativeObject.runtimeType}',
        );
      }
    } else {
      // Interpreted iterables resolve through their `iterator` member.
      final resolved = forInIterableOf(expressionValue, this);
      if (resolved == null) {
        throw RuntimeD4rtException(
          'Value used in for-in loop must be an Iterable, but got ${expressionValue?.runtimeType}',
        );
      }
      iterableValue = resolved;
    }

    final previousEnvironment = environment;
    syncLoopDepth++;
    try {
      for (final element in iterableValue) {
        final iterationEnv = Environment(enclosing: previousEnvironment);
        environment = iterationEnv;
        try {
          _matchAndBind(
            pattern,
            element,
            iterationEnv,
            irrefutable: true,
          );
          body.accept<Object?>(this);
        } on BreakException catch (e) {
          if (e.label == null || labels.contains(e.label)) {
            break;
          } else {
            rethrow;
          }
        } on ContinueException catch (e) {
          if (e.label == null || labels.contains(e.label)) {
            continue;
          } else {
            rethrow;
          }
        }

        if (controlFlow != kFlowNormal) {
          if (controlFlow == kFlowBreak) {
            controlFlow = kFlowNormal;
            break;
          }
          if (controlFlow == kFlowContinue) {
            controlFlow = kFlowNormal;
            continue;
          }
          return;
        }
      }
    } finally {
      syncLoopDepth--;
      environment = previousEnvironment;
    }
  }

  // Helper method to execute the logic of an await for-in loop (for streams)
  Object? _executeAwaitForIn(
    SAstNode loopVariableOrIdentifier,
    SAstNode iterableExpression,
    SAstNode body,
    Set<String> labels,
  ) {
    final expressionValue = iterableExpression.accept<Object?>(this);

    // Handle stream being BridgedInstance<Stream>
    Object? streamValue;
    if (toBridgedInstance(expressionValue).$2) {
      final bridgedInstance = toBridgedInstance(expressionValue).$1!;
      if (bridgedInstance.nativeObject is Stream) {
        streamValue = bridgedInstance.nativeObject;
      } else {
        throw RuntimeD4rtException(
          'Value used in await for-in loop must be a Stream, but got BridgedInstance containing ${bridgedInstance.nativeObject.runtimeType}',
        );
      }
    } else if (expressionValue is Stream) {
      streamValue = expressionValue;
    } else {
      throw RuntimeD4rtException(
        'Value used in await for-in loop must be a Stream, but got ${expressionValue?.runtimeType}',
      );
    }

    if (streamValue is Stream) {
      // Create a suspension request for converting the stream to a list first
      if (currentAsyncState == null) {
        throw RuntimeD4rtException(
          "await for statement can only be used inside async functions",
        );
      }

      // Convert the stream to a list first, then process it as a regular for-in loop
      return AsyncSuspensionRequest(
        _convertStreamAndProcessForIn(
          loopVariableOrIdentifier,
          streamValue,
          body,
          labels,
        ),
        currentAsyncState!,
      );
    } else {
      // Should not happen after the check above
      throw StateD4rtException(
        'Internal error: Expected Stream but got ${streamValue.runtimeType}',
      );
    }
  }

  // Convert stream to list and then process as regular for-in loop
  Future<Object?> _convertStreamAndProcessForIn(
    SAstNode loopVariableOrIdentifier,
    Stream<Object?> stream,
    SAstNode body,
    Set<String> labels,
  ) async {
    // Convert stream to list
    final List<Object?> items = await stream.toList();

    // Now process as a regular for-in loop with the list
    _executeForInWithItems(loopVariableOrIdentifier, items, body, labels);

    return null; // await for loops don't produce a value
  }

  // Execute for-in loop with a list of items (reused logic from _executeForIn)
  void _executeForInWithItems(
    SAstNode loopVariableOrIdentifier,
    List<Object?> items,
    SAstNode body,
    Set<String> labels,
  ) {
    // G-DOV-12 FIX: Create a dedicated loop environment (like _executeForIn does)
    // to ensure the loop variable is properly scoped and accessible.
    final loopEnvironment = Environment(enclosing: environment);
    final previousEnvironment = environment;
    environment = loopEnvironment;
    try {
      String variableName;
      if (loopVariableOrIdentifier is SDeclaredIdentifier) {
        variableName = loopVariableOrIdentifier.identifier!.name;
        // Define the loop variable in the loop environment
        environment.define(variableName, null);
      } else if (loopVariableOrIdentifier is SSimpleIdentifier) {
        variableName = loopVariableOrIdentifier.name;
        try {
          environment.get(variableName); // Check existence in enclosing scope
        } catch (e) {
          throw RuntimeD4rtException(
            "Variable '$variableName' for for-in loop is not defined.",
          );
        }
      } else {
        throw StateD4rtException(
          'Unexpected for-in loop variable type: ${loopVariableOrIdentifier.runtimeType}',
        );
      }

      // Iterate over the items
      for (final element in items) {
        // Assign current element to the loop variable
        environment.assign(variableName, element);

        // Execute the body
        try {
          body.accept<Object?>(this);
        } on BreakException catch (e) {
          if (Logger.isDebug) {
            Logger.debug(
              "[AwaitForIn] Caught BreakException (label: ${e.label}) with labels: $labels",
            );
          }
          if (e.label == null || labels.contains(e.label)) {
            if (Logger.isDebug) {
              Logger.debug("[AwaitForIn] Breaking loop.");
            }
            break; // Exit the for-in loop
          } else {
            if (Logger.isDebug) {
              Logger.debug("[AwaitForIn] Rethrowing outer break...");
            }
            rethrow;
          }
        } on ContinueException catch (e) {
          if (Logger.isDebug) {
            Logger.debug(
              "[AwaitForIn] Caught ContinueException (label: ${e.label}) with labels: $labels",
            );
          }
          if (e.label == null || labels.contains(e.label)) {
            if (Logger.isDebug) {
              Logger.debug("[AwaitForIn] Continuing loop.");
            }
            continue; // Go to the next element
          } else {
            if (Logger.isDebug) {
              Logger.debug("[AwaitForIn] Rethrowing outer continue...");
            }
            rethrow;
          }
        }
      }
    } finally {
      environment = previousEnvironment;
    }
  }

  // Add handler for SVariableDeclarationList used in SForPartsWithDeclarations
  @override
  Object? visitVariableDeclarationList(SVariableDeclarationList node) {
    // We need to ensure variables are defined in the current environment.
    // visitVariableDeclaration is NOT automatically called for node.variables
    // by the generalizing visitor when visiting the list itself.
    for (final variable in node.variables) {
      if (variable.name!.name == '_') {
        // Evaluate initializer for potential side effects, but don't define
        variable.initializer?.accept<Object?>(this);
      } else {
        // Check if this is a late variable
        final isLate = node.isLate;
        final isFinal = node.isFinal;
        final variableName = variable.name!.name;

        // S3c (plan_3 §4.6 / §9.3): a slotted local dual-writes into BOTH the
        // frame's slot array and the name map [_values]. Resolved reads go
        // through [Environment.getSlot] (see [visitSimpleIdentifier]) — the hot
        // path that previously paid the per-level name hash — while name-based
        // resolution paths the interpreter still uses for the SAME local (the
        // function-invocation callee lookup `environment.get(name)` for
        // tear-offs / bridged-static / extension-call values) keep working
        // against [_values]. Full demotion out of [_values] is deferred until
        // every name-read site is audited (plan_3 §11). The slot index lives on
        // the mirror node itself ([SVariableDeclaration.declSlot]) — no Expando,
        // so it survives serialization.
        final declSlot = variable.declSlot;
        void def(Object? v) {
          environment.define(variableName, v);
          if (node.type != null) {
            environment.declareAnnotation(variableName, node.type!);
          }
          if (checkedImplicitDowncasts && node.type != null) {
            environment.setDeclaredType(variableName, node.type!);
          }
          if (declSlot != null) {
            environment.defineSlot(declSlot, variableName, v);
          }
        }

        if (isLate) {
          // Handle late variable
          if (variable.initializer != null) {
            // Late variable with lazy initializer
            final lateVar = LateVariable(variableName, () {
              // Create a closure that will evaluate the initializer when accessed
              return ResolvedBinding.fieldValue(
                node.type,
                variable.initializer!.accept<Object?>(this),
              );
            }, isFinal: isFinal);
            def(lateVar);
            if (Logger.isDebug) {
              Logger.debug(
                "[VariableDeclList] Defined late variable '$variableName' with lazy initializer.",
              );
            }
          } else {
            // Late variable without initializer
            final lateVar = LateVariable(variableName, null, isFinal: isFinal);
            def(lateVar);
            if (Logger.isDebug) {
              Logger.debug(
                "[VariableDeclList] Defined late variable '$variableName' without initializer.",
              );
            }
          }
        } else {
          // Regular (non-late) variable handling
          Object? initValue;
          Object? result; // Value returned by accept() (could be suspension)

          if (variable.initializer != null) {
            if (node.isConst) {
              final cached = _constLocalCache[variable];
              if (cached != null && !identical(cached, _kNotCacheable)) {
                def(cached);
                continue;
              }
            }
            final prevContextTypeArgs = _contextTypeArgs;
            final prevContextTypeName = _contextTypeName;
            if (node.type is SNamedType &&
                (node.type as SNamedType).typeArguments?.arguments.isNotEmpty ==
                    true) {
              final named = node.type as SNamedType;
              try {
                _contextTypeArgs = named.typeArguments!.arguments
                    .map(
                      (t) => _resolveTypeAnnotation(
                        t,
                        preserveTypeArguments: true,
                      ),
                    )
                    .toList();
                _contextTypeName = named.name?.name;
              } catch (_) {
                _contextTypeArgs = null;
                _contextTypeName = null;
              }
            } else {
              _contextTypeArgs = null;
              _contextTypeName = null;
            }
            try {
              if (node.isConst) {
                _constContextDepth++;
                try {
                  result = variable.initializer!.accept<Object?>(this);
                } finally {
                  _constContextDepth--;
                }
              } else {
                result = variable.initializer!.accept<Object?>(this);
              }
            } finally {
              _contextTypeArgs = prevContextTypeArgs;
              _contextTypeName = prevContextTypeName;
            }
            if (result is AsyncSuspensionRequest) {
              // Async initializer: Define as null for now, result holds suspension
              if (Logger.isDebug) {
                Logger.debug(
                  "[VariableDeclList] Async init for '$variableName'. Defined as null.",
                );
              }
              def(null);
              // Propagate the suspension request.
              // If there are multiple async inits, the LAST suspension request wins.
            } else {
              // Sync initializer: Use the computed value (applying declared-type
              // coercions like `double` widening and empty `{}` -> Set).
              initValue = ResolvedBinding.fieldValue(node.type, result);
              initValue = checkAssignmentType(
                node.type,
                initValue,
                name: variableName,
              );
              if (node.type != null &&
                  initValue is GenericCallable &&
                  initValue.typeParameterNames.isNotEmpty) {
                initValue = _maybeInstantiateGenericCallable(
                  node.type!,
                  initValue,
                );
              }
              if (node.type != null && initValue is InterpretedInstance) {
                try {
                  final declared = _resolveTypeAnnotationWithEnvironment(
                    node.type!,
                    environment,
                    preserveTypeArguments: true,
                  );
                  initValue = ResolvedBinding.implicitCallTearOff(
                    environment,
                    declared,
                    initValue,
                  );
                } catch (_) {
                  // Leave the value as-is if the annotation is unresolvable.
                }
              }
              if (node.isConst && !_constLocalCache.containsKey(variable)) {
                if (initValue != null &&
                    _isPureConstExpression(
                      variable.initializer,
                      inConstContext: true,
                    )) {
                  _constLocalCache[variable] = initValue;
                } else {
                  _constLocalCache[variable] = _kNotCacheable;
                }
              }
              if (Logger.isDebug) {
                Logger.debug(
                  "[VariableDeclList] Sync init for '$variableName'. Defined as $initValue.",
                );
              }
              def(initValue);
              if (node.type == null &&
                  (initValue is InterpretedFunction ||
                      initValue is NativeFunction ||
                      initValue is InstantiatedCallable)) {
                final inferredType = environment.getRuntimeType(initValue);
                if (inferredType != null) {
                  environment.setInferredType(variableName, inferredType);
                }
              }
            }
          } else {
            // No initializer: Define as null
            if (Logger.isDebug) {
              Logger.debug(
                "[VariableDeclList] No init for '$variableName'. Defined as null.",
              );
            }
            def(null);
            result = null; // No suspension
          }

          // If the result of the variable's init was a suspension, we need to return it
          // to signal the state machine.
          if (result is AsyncSuspensionRequest) {
            // If any variable initialization caused suspension, return that suspension immediately.
            // The state machine needs to handle this before processing subsequent variables.
            if (Logger.isDebug) {
              Logger.debug(
                "[VariableDeclList] Propagating suspension from initializer of '$variableName'.",
              );
            }
            return result;
          }
        }
      }
    }
    // If no suspension occurred (or only sync initializers for all variables)
    return null; // Original behavior
  }

  @override
  Object? visitBreakStatement(SBreakStatement node) {
    final label = node.label?.name.name;
    if (label == null &&
        syncLoopDepth > 0 &&
        exceptionControlFlowDepth == 0 &&
        currentAsyncState == null) {
      controlFlow = kFlowBreak;
      return null;
    }
    if (Logger.isDebug) {
      Logger.debug(
        "[SBreakStatement] BREAKING: About to throw BreakException (label: $label). Current async state: ${currentAsyncState?.hashCode}",
      );
      Logger.debug(
        "[SBreakStatement] Stack trace for break: ${StackTrace.current}",
      );
    }
    throw BreakException(label);
  }

  @override
  Object? visitContinueStatement(SContinueStatement node) {
    final label = node.label?.name.name;
    if (label == null &&
        syncLoopDepth > 0 &&
        exceptionControlFlowDepth == 0 &&
        currentAsyncState == null) {
      controlFlow = kFlowContinue;
      return null;
    }
    if (Logger.isDebug) {
      Logger.debug(
        "[SContinueStatement] Throwing ContinueException (label: $label)",
      );
    }
    throw ContinueException(label);
  }

  @override
  Object? visitYieldStatement(SYieldStatement node) {
    final rawValue = node.expression!.accept<Object?>(this);
    if (rawValue is AsyncSuspensionRequest) return rawValue;
    var value = rawValue;
    if (node.isStar) {
      while (value is InterpretedExtensionTypeInstance) {
        value = value.representationValue;
      }
    }
    if (Logger.isDebug) {
      Logger.debug(
        "[SYieldStatement] Yielding value: $value (star: ${node.isStar})",
      );
    }

    // If we're in an async* generator (with real async state), create a suspension
    if (currentAsyncState?.isGenerator == true) {
      final controller = currentAsyncState!.generatorStreamController!;

      if (node.isStar) {
        // yield* - handle asynchronously
        return AsyncSuspensionRequest(
          _handleYieldStarAsync(value, controller),
          currentAsyncState!,
          isYieldSuspension: true,
        );
      } else {
        // regular yield - send to stream and create minimal suspension
        controller.add(value);
        // Create a completed future suspension to continue execution
        return AsyncSuspensionRequest(
          Future.value(null),
          currentAsyncState!,
          isYieldSuspension: true,
        );
      }
    }

    // If we're in a sync* generator context, add directly to the values list
    if (syncGeneratorValues != null) {
      if (node.isStar) {
        // yield* - expand iterable
        if (value is Iterable) {
          syncGeneratorValues!.addAll(value);
        } else {
          final resolved = forInIterableOf(value, this);
          if (resolved != null) {
            syncGeneratorValues!.addAll(resolved);
          } else {
            throw D4rtTypeError(
              "yield* expression must be an Iterable, got ${value.runtimeType}",
            );
          }
        }
      } else {
        syncGeneratorValues!.add(value);
      }
      return null; // Continue execution
    }

    // Lim-4/Bug-43 FIX: If we're in a lazy sync* context, throw suspension to pause
    if (isLazySyncGeneratorContext) {
      throw SyncGeneratorYieldSuspension(value, isYieldStar: node.isStar);
    }

    // Fallback for other contexts
    return YieldValue(value, isYieldStar: node.isStar);
  }

  // Handle yield* in async generator context asynchronously
  Future<Object?> _handleYieldStarAsync(
    Object? value,
    StreamController<Object?> controller,
  ) async {
    if (value is Stream) {
      await for (final item in value) {
        controller.add(item);
      }
    } else if (value is Iterable) {
      for (final item in value) {
        controller.add(item);
      }
    } else {
      controller.addError(
        D4rtTypeError(
          "type '${value.runtimeType}' is not a subtype of type 'Stream<dynamic>' in yield*",
        ),
      );
    }
    return null;
  }

  String _inferConstElementTypeName(Iterable<Object?> elements) {
    String? common;
    for (final e in elements) {
      final String t;
      if (e == null) {
        t = 'Null';
      } else if (e is int) {
        t = 'int';
      } else if (e is double) {
        t = 'double';
      } else if (e is String) {
        t = 'String';
      } else if (e is bool) {
        t = 'bool';
      } else if (e is Symbol) {
        t = 'Symbol';
      } else if (e is Type || e is RuntimeType) {
        t = 'Type';
      } else if (e is List) {
        t = 'List';
      } else if (e is Map) {
        t = 'Map';
      } else if (e is Set) {
        t = 'Set';
      } else if (e is InterpretedInstance) {
        t = e.klass.name;
      } else {
        return 'Object';
      }
      if (common == null) {
        common = t;
      } else if (common != t) {
        if ((common == 'int' && t == 'double') ||
            (common == 'double' && t == 'int')) {
          common = 'num';
        } else {
          return 'Object';
        }
      }
    }
    return common ?? 'dynamic';
  }

  List<Object?> _canonicalizeConstList(String typeKey, List<Object?> list) {
    final effectiveKey = list.isEmpty
        ? ''
        : (typeKey.isEmpty ? _inferConstElementTypeName(list) : typeKey);
    final bucket = _canonicalConstLists.putIfAbsent(
      effectiveKey,
      () => <List<Object?>>[],
    );
    for (final existing in bucket) {
      if (existing.length == list.length) {
        var same = true;
        for (var i = 0; i < list.length; i++) {
          if (!identical(existing[i], list[i])) {
            same = false;
            break;
          }
        }
        if (same) return existing;
      }
    }
    final canonical = List<Object?>.unmodifiable(list);
    bucket.add(canonical);
    return canonical;
  }

  String _constListTypeKey(STypeArgumentList? typeArgs) {
    final args = typeArgs?.arguments;
    if (args == null || args.isEmpty) return '';
    return args
        .map((t) {
          try {
            return _resolveTypeAnnotation(t).name;
          } catch (_) {
            return t.toString();
          }
        })
        .join(',');
  }

  /// Resolves explicit literal type arguments, or null when absent.
  List<RuntimeType>? _resolveLiteralTypeArguments(STypeArgumentList? typeArgs) {
    final args = typeArgs?.arguments;
    if (args == null || args.isEmpty) return null;
    try {
      return <RuntimeType>[
        for (final arg in args)
          _resolveTypeAnnotation(arg, preserveTypeArguments: true),
      ];
    } catch (_) {
      return null;
    }
  }

  void _recordLiteralWrittenTypeArguments(
    Object? collection,
    STypeArgumentList? typeArgs,
  ) {
    bool shouldCheck(SAstNode typeNode, Object? val) =>
        val != null &&
        typeNode is SNamedType &&
        !(val is Map &&
            val.isEmpty &&
            (typeNode.name?.name == 'Set' ||
                typeNode.name?.name == 'Iterable'));
    final argNodes = typeArgs?.arguments;
    if (argNodes != null && argNodes.isNotEmpty) {
      if (collection is List && collection.isNotEmpty && argNodes.length == 1) {
        final elemType = argNodes[0];
        for (final item in collection) {
          if (shouldCheck(elemType, item)) {
            checkAssignmentType(elemType, item);
          }
        }
      } else if (collection is Set &&
          collection.isNotEmpty &&
          argNodes.length == 1) {
        final elemType = argNodes[0];
        for (final item in collection) {
          if (shouldCheck(elemType, item)) {
            checkAssignmentType(elemType, item);
          }
        }
      } else if (collection is Map &&
          collection.isNotEmpty &&
          argNodes.length == 2) {
        final keyType = argNodes[0];
        final valType = argNodes[1];
        for (final entry in collection.entries) {
          if (shouldCheck(keyType, entry.key)) {
            checkAssignmentType(keyType, entry.key);
          }
          if (shouldCheck(valType, entry.value)) {
            checkAssignmentType(valType, entry.value);
          }
        }
      }
    }
    final resolved = _resolveLiteralTypeArguments(typeArgs);
    if (resolved != null) {
      recordWrittenCollectionTypeArguments(collection, resolved);
    }
  }

  @override
  Object? visitListLiteral(SListLiteral node) {
    final inConst = node.isConst || _constContextDepth > 0;
    if (node.isConst) {
      final cached = _constListCache[node];
      if (cached != null) {
        if (!identical(cached, _kNotCacheableList)) return cached;
      } else {
        final cacheable =
            !_hasTypeParameterInTypeArgs(node.typeArguments) &&
            node.elements.every(
              (e) => _isPureConstExpression(e, inConstContext: true),
            );
        if (cacheable) {
          final List<Object?> list = [];
          _constContextDepth++;
          try {
            for (final element in node.elements) {
              _processCollectionElement(element, list, isMap: false);
            }
          } finally {
            _constContextDepth--;
          }
          final canonical = _canonicalizeConstList(
            _constListTypeKey(node.typeArguments),
            list,
          );
          if (canonical.isNotEmpty) {
            _recordLiteralWrittenTypeArguments(canonical, node.typeArguments);
          }
          _constListCache[node] = canonical;
          return canonical;
        }
        _constListCache[node] = _kNotCacheableList;
      }
    }

    if (!inConst &&
        node.elements.length == 1 &&
        node.elements.first is SForElement) {
      final fast = AstFastCompiler.tryEvalSingleForListLiteral(
        this,
        node.elements.first as SForElement,
      );
      if (fast != null) {
        _recordLiteralWrittenTypeArguments(fast, node.typeArguments);
        return fast;
      }
    }

    final List<Object?> list = [];
    if (inConst) {
      _constContextDepth++;
      try {
        for (final element in node.elements) {
          final suspended = _processCollectionElement(
            element,
            list,
            isMap: false,
          );
          if (suspended != null) return suspended;
        }
      } finally {
        _constContextDepth--;
      }
      final canonical = _canonicalizeConstList(
        _constListTypeKey(node.typeArguments),
        list,
      );
      if (canonical.isNotEmpty) {
        _recordLiteralWrittenTypeArguments(canonical, node.typeArguments);
      }
      return canonical;
    }
    for (final element in node.elements) {
      final suspended = _processCollectionElement(element, list, isMap: false);
      if (suspended != null) return suspended;
    }

    // If this is a const list, return an unmodifiable version
    if (node.isConst) {
      final result = List.unmodifiable(list);
      _recordLiteralWrittenTypeArguments(result, node.typeArguments);
      return result;
    }

    _recordLiteralWrittenTypeArguments(list, node.typeArguments);
    return list;
  }

  @override
  Object? visitParenthesizedExpression(SParenthesizedExpression node) {
    return node.expression!.accept<Object?>(this);
  }

  @override
  Object? visitCascadeExpression(SCascadeExpression node) {
    // 1. Evaluate the target expression ONCE.
    final targetValue = node.target!.accept<Object?>(this);
    if (targetValue is AsyncSuspensionRequest) {
      return targetValue;
    }

    // 2. Execute each cascade section ON THE ORIGINAL targetValue.
    for (final section in node.cascadeSections) {
      // We need to manually handle each section type, forcing the target.
      if (section is SMethodInvocation) {
        final res = _executeCascadeMethodInvocation(targetValue, section);
        if (res is AsyncSuspensionRequest) return res;
      } else if (section is SPropertyAccess) {
        // Evaluate property access for potential side effects (getters), but discard result.
        final res = _executeCascadePropertyAccess(targetValue, section);
        if (res is AsyncSuspensionRequest) return res;
      } else if (section is SAssignmentExpression) {
        _executeCascadeAssignment(targetValue, section);
      } else if (section is SIndexExpression) {
        // Evaluate index expression for potential side effects (getters?), but discard result.
        _executeCascadeIndexAccess(targetValue, section);
      } else if (section is SFunctionExpressionInvocation) {
        // Handle e.g. `obj..getter()(args)` or `fn..()`
        final fnTarget = section.function != null
            ? _resolveCascadeTarget(targetValue, section.function!)
            : targetValue;
        final evalArgs = _evaluateArgumentsAsync(section.argumentList);
        if (evalArgs is AsyncSuspensionRequest) return evalArgs;
        final (posArgs, namedArgs) =
            evalArgs as (List<Object?>, Map<String, Object?>);
        List<RuntimeType>? typeArgs;
        if (section.typeArguments != null) {
          typeArgs = section.typeArguments!.arguments
              .map(
                (t) => _resolveTypeAnnotation(t, preserveTypeArguments: true),
              )
              .toList();
        }
        if (fnTarget is Callable) {
          try {
            fnTarget.call(this, posArgs, namedArgs, typeArgs);
          } on ReturnException {
            // Cascade ignores return value
          }
        } else if (fnTarget is Function) {
          Function.apply(
            fnTarget,
            posArgs,
            namedArgs.map((k, v) => MapEntry(Symbol(k), v)),
          );
        } else if (fnTarget is InterpretedInstance) {
          final callMethod = fnTarget.klass.findInstanceMethod('call');
          if (callMethod != null) {
            try {
              callMethod
                  .bind(fnTarget)
                  .call(this, posArgs, namedArgs, typeArgs);
            } on ReturnException {
              // Cascade ignores return value
            }
          } else {
            throw D4rtNoSuchMethodError(
              "Cannot invoke '${fnTarget.klass.name}' in cascade.",
            );
          }
        } else {
          throw D4rtNoSuchMethodError(
            "Cannot invoke '${fnTarget?.runtimeType}' in cascade.",
          );
        }
      } else if (section is SPostfixExpression && section.operator == '!') {
        final res = _resolveCascadeTarget(targetValue, section);
        if (res is AsyncSuspensionRequest) return res;
      } else {
        // Should not happen with valid cascade sections
        throw UnimplementedD4rtException(
          'Cascade section type not handled: ${section.runtimeType}',
        );
      }
    }

    // 3. The cascade expression evaluates to the original target value.
    return targetValue;
  }

  /// Resolves an intermediate target chain inside a cascade section
  /// (e.g. `..a.b.c()`, `..[0].foo()`, `..m().n()`).
  Object? _resolveCascadeTarget(Object? cascadeTarget, SExpression nodeTarget) {
    if (nodeTarget is SCascadeExpression) {
      return cascadeTarget;
    }
    if (nodeTarget is SPropertyAccess) {
      final base = nodeTarget.target == null
          ? cascadeTarget
          : _resolveCascadeTarget(cascadeTarget, nodeTarget.target!);
      if (base is AsyncSuspensionRequest) return base;
      // The receiver is already resolved: read the property on it directly
      // instead of re-resolving nodeTarget.target against it.
      return _executeCascadePropertyAccessOn(base, nodeTarget);
    }
    if (nodeTarget is SIndexExpression) {
      final base = nodeTarget.target == null
          ? cascadeTarget
          : _resolveCascadeTarget(cascadeTarget, nodeTarget.target!);
      if (base is AsyncSuspensionRequest) return base;
      return _executeCascadeIndexAccess(base, nodeTarget);
    }
    if (nodeTarget is SMethodInvocation) {
      final base = nodeTarget.target == null
          ? cascadeTarget
          : _resolveCascadeTarget(cascadeTarget, nodeTarget.target!);
      if (base is AsyncSuspensionRequest) return base;
      return _invokeCascadeMethodOnTarget(base, nodeTarget);
    }
    if (nodeTarget is SPostfixExpression && nodeTarget.operator == '!') {
      final base = _resolveCascadeTarget(cascadeTarget, nodeTarget.operand!);
      if (base is AsyncSuspensionRequest) return base;
      if (base == null) {
        throw D4rtTypeError('Null check operator used on a null value');
      }
      return base;
    }
    return nodeTarget.accept<Object?>(this);
  }

  Object? _executeCascadeMethodInvocation(
    Object? targetValue,
    SMethodInvocation node,
  ) {
    if (targetValue == null &&
        (node.operator == '?..' || node.operator == '?.')) {
      return null;
    }

    // Check if the method invocation has its own target (e.g., ..members.add('Alice'))
    Object? actualTarget = targetValue;
    if (node.target != null) {
      actualTarget = _resolveCascadeTarget(targetValue, node.target!);
      if (actualTarget is AsyncSuspensionRequest) return actualTarget;
    }

    final res = _invokeCascadeMethodOnTarget(actualTarget, node);
    if (res is AsyncSuspensionRequest) return res;
    return null;
  }

  Object? _invokeCascadeMethodOnTarget(
    Object? actualTarget,
    SMethodInvocation node,
  ) {
    final methodName = node.methodName!.name;
    final isNullAware = node.operator == '?.' || node.operator == '?..';

    if (actualTarget == null && isNullAware) {
      return null;
    }

    final evalResult = _evaluateArgumentsAsync(node.argumentList);
    if (evalResult is AsyncSuspensionRequest) return evalResult;
    final (positionalArgs, namedArgs) =
        evalResult as (List<Object?>, Map<String, Object?>);

    List<RuntimeType>? evaluatedTypeArguments;
    final typeArgsNode = node.typeArguments;
    if (typeArgsNode != null) {
      evaluatedTypeArguments = typeArgsNode.arguments
          .map(
            (typeNode) =>
                _resolveTypeAnnotation(typeNode, preserveTypeArguments: true),
          )
          .toList();
    }

    // Handle null target (non-null-aware cascade on null)
    if (actualTarget == null) {
      if (methodName == 'toString' &&
          positionalArgs.isEmpty &&
          namedArgs.isEmpty) {
        return 'null';
      }
      if (methodName == 'noSuchMethod' &&
          positionalArgs.length == 1 &&
          namedArgs.isEmpty &&
          positionalArgs[0] is Invocation) {
        return null.noSuchMethod(positionalArgs[0] as Invocation);
      }
      if (methodName == '==' &&
          positionalArgs.length == 1 &&
          namedArgs.isEmpty) {
        return positionalArgs[0] == null;
      }
      final ext = environment.findExtensionMember(
        null,
        methodName,
        visitor: this,
      );
      if (ext is ExtensionMemberCallable) {
        try {
          return ext.call(
            this,
            [null, ...positionalArgs],
            namedArgs,
            evaluatedTypeArguments,
          );
        } on ReturnException catch (e) {
          return e.value;
        }
      }
      if (Logger.isDebug) {
        Logger.debug("[Cascade] Method '$methodName' called on null target.");
      }
      return null;
    }

    // 1. InterpretedInstance (or D4InterpretedProxy wrapping one)
    final interpreted = _cascadeInterpretedTarget(actualTarget);
    if (interpreted != null) {
      Object? callee;
      try {
        callee = interpreted.getForInvocation(methodName, visitor: this);
      } on RuntimeD4rtException {
        callee = null;
      }
      if (callee is Callable) {
        try {
          return callee.call(
            this,
            positionalArgs,
            namedArgs,
            evaluatedTypeArguments,
          );
        } on ReturnException catch (e) {
          return e.value;
        }
      } else if (callee is Function) {
        return Function.apply(
          callee,
          positionalArgs,
          namedArgs.map((k, v) => MapEntry(Symbol(k), v)),
        );
      } else if (callee is InterpretedInstance) {
        final callMethod = callee.klass.findInstanceMethod('call');
        if (callMethod != null) {
          try {
            return callMethod
                .bind(callee)
                .call(this, positionalArgs, namedArgs, evaluatedTypeArguments);
          } on ReturnException catch (e) {
            return e.value;
          }
        }
      }

      // Universal Object methods fallback on InterpretedInstance
      if (callee == null &&
          methodName == 'toString' &&
          positionalArgs.isEmpty &&
          namedArgs.isEmpty) {
        return interpreted.toString();
      }

      // Extension method/getter fallback on InterpretedInstance (including
      // extensions declared `on Object` / `on Object?`, e.g. `expectStaticType`)
      final ext = _findExtensionMemberWithObjectFallback(
        actualTarget,
        methodName,
      );
      if (ext is ExtensionMemberCallable) {
        if (ext.isGetter) {
          Object? getterVal;
          try {
            getterVal = ext.call(this, [actualTarget], const {});
          } on ReturnException catch (e) {
            getterVal = e.value;
          }
          if (getterVal is Callable) {
            try {
              return getterVal.call(
                this,
                positionalArgs,
                namedArgs,
                evaluatedTypeArguments,
              );
            } on ReturnException catch (e) {
              return e.value;
            }
          } else if (getterVal is Function) {
            return Function.apply(
              getterVal,
              positionalArgs,
              namedArgs.map((k, v) => MapEntry(Symbol(k), v)),
            );
          } else if (getterVal is InterpretedInstance) {
            final callMethod = getterVal.klass.findInstanceMethod('call');
            if (callMethod != null) {
              try {
                return callMethod
                    .bind(getterVal)
                    .call(
                      this,
                      positionalArgs,
                      namedArgs,
                      evaluatedTypeArguments,
                    );
              } on ReturnException catch (e) {
                return e.value;
              }
            }
          }
        } else if (!ext.isSetter && !ext.isOperator) {
          try {
            return ext.call(
              this,
              [actualTarget, ...positionalArgs],
              namedArgs,
              evaluatedTypeArguments,
            );
          } on ReturnException catch (e) {
            return e.value;
          }
        }
      }

      // noSuchMethod fallback on InterpretedInstance
      final nsm = interpreted.klass.findInstanceMethod('noSuchMethod');
      if (nsm != null) {
        final namedSymbols = namedArgs.map(
          (k, v) => MapEntry(Symbol(k), v),
        );
        final invocation =
            (evaluatedTypeArguments != null &&
                evaluatedTypeArguments.isNotEmpty)
            ? Invocation.genericMethod(
                Symbol(methodName),
                evaluatedTypeArguments,
                positionalArgs,
                namedSymbols,
              )
            : Invocation.method(
                Symbol(methodName),
                positionalArgs,
                namedSymbols,
              );
        try {
          return nsm.bind(interpreted).call(this, [invocation], const {});
        } on ReturnException catch (e) {
          return e.value;
        }
      }

      if (callee != null) {
        throw RuntimeD4rtException(
          "Member '$methodName' on interpreted instance is not callable in cascade.",
        );
      }
      // If proxy target, fall through to bridged dispatch below; otherwise throw.
      if (identical(interpreted, actualTarget)) {
        throw D4rtNoSuchMethodError(
          "Instance of '${interpreted.klass.name}' has no method named '$methodName' in cascade.",
        );
      }
    }

    // 2. BridgedInstance (or native object backed by a BridgedClass)
    final bridgedPair = toBridgedInstance(actualTarget);
    if (bridgedPair.$2) {
      final bridgedInstance = bridgedPair.$1!;
      final adapter = bridgedInstance.bridgedClass.findReachableMethodAdapter(
        methodName,
        this,
      );
      if (adapter != null) {
        final prevVisitor = D4.pushActiveVisitor(this);
        try {
          return wrapNativeReturnValue(
            adapter(
              this,
              bridgedInstance.nativeObject,
              positionalArgs,
              namedArgs,
              evaluatedTypeArguments,
            ),
          );
        } finally {
          D4.popActiveVisitor(prevVisitor);
        }
      }

      // Check bridged getter returning a callable (e.g. `obj..callback()`)
      final getterAdapter = bridgedInstance.bridgedClass
          .findReachableGetterAdapter(methodName, this);
      if (getterAdapter != null) {
        final getterVal = getterAdapter(this, bridgedInstance.nativeObject);
        if (getterVal is Callable) {
          try {
            return getterVal.call(
              this,
              positionalArgs,
              namedArgs,
              evaluatedTypeArguments,
            );
          } on ReturnException catch (e) {
            return e.value;
          }
        } else if (getterVal is Function) {
          return Function.apply(
            getterVal,
            positionalArgs,
            namedArgs.map((k, v) => MapEntry(Symbol(k), v)),
          );
        }
      }

      // Extension method fallback on bridged/native target (e.g. `x..expectStaticType<T>()`)
      final ext = environment.findExtensionMember(
        actualTarget,
        methodName,
        visitor: this,
      );
      if (ext is ExtensionMemberCallable) {
        try {
          return ext.call(
            this,
            [actualTarget, ...positionalArgs],
            namedArgs,
            evaluatedTypeArguments,
          );
        } on ReturnException catch (e) {
          return e.value;
        }
      }

      // Universal Object.toString() fallback
      if (methodName == 'toString' &&
          positionalArgs.isEmpty &&
          namedArgs.isEmpty) {
        return bridgedInstance.nativeObject.toString();
      }

      throw D4rtNoSuchMethodError(
        "Bridged instance method '$methodName' not found on '${bridgedInstance.bridgedClass.name}' in cascade.",
      );
    }

    // 3. Callable `.call(...)` in cascade
    if (actualTarget is Callable && methodName == 'call') {
      try {
        return actualTarget.call(
          this,
          positionalArgs,
          namedArgs,
          evaluatedTypeArguments,
        );
      } on ReturnException catch (e) {
        return e.value;
      }
    }

    if (actualTarget is InterpretedExtensionTypeInstance) {
      try {
        final member = actualTarget.get(methodName, this);
        if (member is Callable) {
          return member.call(
            this,
            positionalArgs,
            namedArgs,
            evaluatedTypeArguments,
          );
        }
        if (member is Function) {
          final symbolNamed = namedArgs.isEmpty
              ? const <Symbol, Object?>{}
              : namedArgs.map<Symbol, Object?>((k, v) => MapEntry(Symbol(k), v));
          return Function.apply(member, positionalArgs, symbolNamed);
        }
      } on RuntimeD4rtException {
        // Fall through to extension method lookup on actualTarget.
      }
    }

    // 4. Extension method fallback for non-bridged targets (e.g. records, functions, enums)
    final ext = _findExtensionMemberWithObjectFallback(
      actualTarget,
      methodName,
    );
    if (ext is ExtensionMemberCallable) {
      try {
        return ext.call(
          this,
          [actualTarget, ...positionalArgs],
          namedArgs,
          evaluatedTypeArguments,
        );
      } on ReturnException catch (e) {
        return e.value;
      }
    }

    // 5. Fallback for raw un-bridged collections & Object.toString()
    if (actualTarget is List) {
      return _invokeListMethod(
        actualTarget,
        methodName,
        positionalArgs,
        namedArgs,
      );
    } else if (actualTarget is Map) {
      return _invokeMapMethod(
        actualTarget,
        methodName,
        positionalArgs,
        namedArgs,
      );
    } else if (actualTarget is Set) {
      return _invokeSetMethod(
        actualTarget,
        methodName,
        positionalArgs,
        namedArgs,
      );
    } else if (methodName == 'toString' &&
        positionalArgs.isEmpty &&
        namedArgs.isEmpty) {
      return actualTarget.toString();
    } else {
      throw D4rtNoSuchMethodError(
        "Cannot invoke method '$methodName' on ${actualTarget.runtimeType} in cascade.",
      );
    }
  }

  /// Helper to invoke List methods directly
  Object? _invokeListMethod(
    List list,
    String methodName,
    List<Object?> positionalArgs,
    Map<String, Object?> namedArgs,
  ) {
    switch (methodName) {
      case 'add':
        list.add(positionalArgs.first);
        return null;
      case 'addAll':
        list.addAll(positionalArgs.first as Iterable);
        return null;
      case 'insert':
        list.insert(positionalArgs[0] as int, positionalArgs[1]);
        return null;
      case 'remove':
        return list.remove(positionalArgs.first);
      case 'removeAt':
        return list.removeAt(positionalArgs.first as int);
      case 'clear':
        list.clear();
        return null;
      case 'removeLast':
        return list.removeLast();
      case 'insertAll':
        list.insertAll(positionalArgs[0] as int, positionalArgs[1] as Iterable);
        return null;
      default:
        throw RuntimeD4rtException(
          "List method '$methodName' not supported in cascade context.",
        );
    }
  }

  /// Helper to invoke Map methods directly
  Object? _invokeMapMethod(
    Map map,
    String methodName,
    List<Object?> positionalArgs,
    Map<String, Object?> namedArgs,
  ) {
    switch (methodName) {
      case 'addAll':
        map.addAll(positionalArgs.first as Map);
        return null;
      case 'remove':
        return map.remove(positionalArgs.first);
      case 'clear':
        map.clear();
        return null;
      case 'putIfAbsent':
        return map.putIfAbsent(positionalArgs[0], () => positionalArgs[1]);
      default:
        throw RuntimeD4rtException(
          "Map method '$methodName' not supported in cascade context.",
        );
    }
  }

  /// Helper to invoke Set methods directly
  Object? _invokeSetMethod(
    Set set,
    String methodName,
    List<Object?> positionalArgs,
    Map<String, Object?> namedArgs,
  ) {
    switch (methodName) {
      case 'add':
        return set.add(positionalArgs.first);
      case 'addAll':
        set.addAll(positionalArgs.first as Iterable);
        return null;
      case 'remove':
        return set.remove(positionalArgs.first);
      case 'clear':
        set.clear();
        return null;
      default:
        throw RuntimeD4rtException(
          "Set method '$methodName' not supported in cascade context.",
        );
    }
  }

  Object? _executeCascadePropertyAccess(
    Object? targetValue,
    SPropertyAccess node,
  ) {
    final isNullAware = node.operator == '?.' || node.operator == '?..';

    if (targetValue == null && isNullAware) {
      return null;
    }

    Object? actualTarget = targetValue;
    if (node.target != null) {
      actualTarget = _resolveCascadeTarget(targetValue, node.target!);
      if (actualTarget is AsyncSuspensionRequest) return actualTarget;
    }

    return _executeCascadePropertyAccessOn(actualTarget, node);
  }

  /// Reads [node]'s property ON [actualTarget] directly, without resolving
  /// [node.target] again. [_resolveCascadeTarget] already resolved the
  /// receiver chain (`.._t?.d` resolves `_t` on the cascade target, then
  /// reads `d` on the result); routing back through
  /// [_executeCascadePropertyAccess] would re-resolve the inner chain
  /// against the already-resolved receiver (`_t` on a `D`, not on the
  /// cascade target) and fail.
  Object? _executeCascadePropertyAccessOn(
    Object? actualTarget,
    SPropertyAccess node,
  ) {
    final propertyName = node.propertyName!.name;

    if (actualTarget == null) {
      if (propertyName == 'hashCode') return null.hashCode;
      if (propertyName == 'runtimeType') return Null;
      final ext = environment.findExtensionMember(
        null,
        propertyName,
        visitor: this,
      );
      if (ext is ExtensionMemberCallable && ext.isGetter) {
        try {
          return ext.call(this, [null], const {});
        } on ReturnException catch (e) {
          return e.value;
        }
      }
      if (Logger.isDebug) {
        Logger.debug(
          "[Cascade] Target is null, skipping property access section.",
        );
      }
      return null;
    }

    // Cascade target unwrap.
    // Mirror of tom_d4rt/interpreter_visitor.dart::_executeCascadePropertyAccess.
    // See [_cascadeInterpretedTarget] there for the full rationale.
    final interpreted = _cascadeInterpretedTarget(actualTarget);

    // Resolve property/getter ON actualTarget
    if (interpreted != null) {
      try {
        return interpreted.getForAccess(propertyName, visitor: this);
      } on RuntimeD4rtException {
        final ext = environment.findExtensionMember(
          actualTarget,
          propertyName,
          visitor: this,
        );
        if (ext is ExtensionMemberCallable) {
          if (ext.isGetter) {
            try {
              return ext.call(this, [actualTarget], const {});
            } on ReturnException catch (e) {
              return e.value;
            }
          }
          return ext;
        }
        if (identical(interpreted, actualTarget)) rethrow;
        // Proxy target: fall through to bridge path on miss.
      }
    }

    if (actualTarget is InterpretedExtensionTypeInstance) {
      return actualTarget.get(propertyName, this);
    }
    if (actualTarget is InterpretedRecord) {
      return _getRecordMember(actualTarget, propertyName);
    }

    final bridgedPair = toBridgedInstance(actualTarget);
    if (bridgedPair.$2) {
      final bridgedInstance = bridgedPair.$1!;
      final getter = bridgedInstance.bridgedClass.findReachableGetterAdapter(
        propertyName,
        this,
      );
      if (getter != null) {
        return wrapNativeReturnValue(
          getter(this, bridgedInstance.nativeObject),
        );
      }
      final method = bridgedInstance.bridgedClass.findReachableMethodAdapter(
        propertyName,
        this,
      );
      if (method != null) {
        return BridgedMethodCallable(bridgedInstance, method, propertyName);
      }
      final ext = environment.findExtensionMember(
        actualTarget,
        propertyName,
        visitor: this,
      );
      if (ext is ExtensionMemberCallable) {
        if (ext.isGetter) {
          try {
            return ext.call(this, [actualTarget], const {});
          } on ReturnException catch (e) {
            return e.value;
          }
        }
        return ext;
      }
      if (propertyName == 'hashCode') {
        return bridgedInstance.nativeObject.hashCode;
      }
      if (propertyName == 'runtimeType') {
        return bridgedInstance.nativeObject.runtimeType;
      }
      throw D4rtNoSuchMethodError(
        "Bridged instance property '$propertyName' (getter) not found on '${bridgedInstance.bridgedClass.name}' in cascade.",
      );
    }

    final ext = environment.findExtensionMember(
      actualTarget,
      propertyName,
      visitor: this,
    );
    if (ext is ExtensionMemberCallable) {
      if (ext.isGetter) {
        try {
          return ext.call(this, [actualTarget], const {});
        } on ReturnException catch (e) {
          return e.value;
        }
      }
      return ext;
    }
    if (propertyName == 'hashCode') return actualTarget.hashCode;
    if (propertyName == 'runtimeType') return actualTarget.runtimeType;

    throw D4rtNoSuchMethodError(
      "property '$propertyName' (getter) not found on ${actualTarget.runtimeType} in cascade.",
    );
  }

  /// Mirror of tom_d4rt/interpreter_visitor.dart::_cascadeInterpretedTarget.
  /// If [targetValue] is an [InterpretedInstance] directly, returns it. If it
  /// is a [D4InterpretedProxy] that wraps one, returns the wrapped instance.
  /// Returns `null` otherwise — callers should fall through to the bridge
  /// path.
  InterpretedInstance? _cascadeInterpretedTarget(Object? targetValue) {
    if (targetValue is InterpretedInstance) return targetValue;
    if (targetValue is D4InterpretedProxy) {
      final inner = targetValue.d4rtInstance;
      if (inner is InterpretedInstance) return inner;
    }
    return null;
  }

  Object? _executeCascadeIndexAccess(
    Object? targetValue,
    SIndexExpression node,
  ) {
    if (targetValue == null) {
      if (Logger.isDebug) {
        Logger.debug(
          "[Cascade] Target is null, skipping index access section.",
        );
      }
      return null;
    }

    final indexValue = node.index!.accept<Object?>(this);
    if (indexValue is AsyncSuspensionRequest) return indexValue;
    // Perform index access ON targetValue
    if (targetValue is List) {
      if (indexValue is int) {
        if (indexValue < 0 || indexValue >= targetValue.length) {
          throw indexRangeError(indexValue, targetValue.length);
        }
        return targetValue[indexValue];
      } else {
        throw RuntimeD4rtException('List index must be an integer in cascade.');
      }
    } else if (targetValue is Map) {
      return targetValue[indexValue];
    } else if (targetValue is String && indexValue is int) {
      return targetValue[indexValue];
    } else if (targetValue is InterpretedInstance) {
      // `..f()!.g()['Hi!']!` / `.._t?[0].f()`: the indexable is whatever the
      // chain produced, and a user class indexes through its `operator []`
      // — the same dispatch visitIndexExpression performs.
      final operatorMethod = targetValue.findOperator('[]');
      if (operatorMethod != null) {
        try {
          return operatorMethod.bind(targetValue).call(this, [indexValue], {});
        } on ReturnException catch (e) {
          return e.value;
        }
      }
      throw RuntimeD4rtException(
        'Unsupported target for index access in cascade: ${targetValue.runtimeType}',
      );
    } else if (targetValue is InterpretedExtensionTypeInstance) {
      final operatorMethod = targetValue.extensionType.methods['[]'];
      if (operatorMethod != null) {
        try {
          return operatorMethod.bind(targetValue).call(this, [indexValue], {});
        } on ReturnException catch (e) {
          return e.value;
        }
      }
      throw RuntimeD4rtException(
        'Unsupported target for index access in cascade: ${targetValue.runtimeType}',
      );
    } else if (toBridgedInstance(targetValue).$2) {
      final bridgedInstance = toBridgedInstance(targetValue).$1!;
      final getAdapter = bridgedInstance.bridgedClass.findInstanceMethodAdapter(
        '[]',
      );
      if (getAdapter != null) {
        return getAdapter(
          this,
          bridgedInstance.nativeObject,
          [indexValue],
          {},
          null,
        );
      }
      throw RuntimeD4rtException(
        'Unsupported target for index access in cascade: ${targetValue.runtimeType}',
      );
    } else {
      throw RuntimeD4rtException(
        'Unsupported target for index access in cascade: ${targetValue.runtimeType}',
      );
    }
    // Return the accessed value (needed for assignment LHS)
  }

  void _executeCascadeAssignment(
    Object? targetValue,
    SAssignmentExpression node,
  ) {
    if (targetValue == null) {
      if (Logger.isDebug) {
        Logger.debug("[Cascade] Target is null, skipping assignment section.");
      }
      return;
    }

    final rhsValue = node.rightHandSide!.accept<Object?>(this);
    final operatorType = node.operator;
    final lhs = node.leftHandSide;

    // Cascade target unwrap.
    // Mirror of tom_d4rt/interpreter_visitor.dart::_executeCascadeAssignment.
    // See [_cascadeInterpretedTarget] there for the full rationale.
    final interpreted = _cascadeInterpretedTarget(targetValue);
    final isProxyTarget =
        interpreted != null && !identical(interpreted, targetValue);

    if (lhs is SSimpleIdentifier) {
      // Property assignment: targetValue.propertyName op= rhsValue
      final propertyName = lhs.name;
      Object? newValue;
      if (operatorType == '=') {
        newValue = rhsValue;
      } else {
        // Compound assignment
        Object? currentValue;
        var resolvedCurrent = false;
        if (interpreted != null) {
          final getter = interpreted.klass.findInstanceGetter(propertyName);
          if (getter != null) {
            currentValue = getter.bind(interpreted).call(this, [], {});
            resolvedCurrent = true;
          } else if (!isProxyTarget ||
              interpreted.klass.getInstanceFieldNames().contains(
                propertyName,
              )) {
            currentValue = interpreted.get(propertyName);
            resolvedCurrent = true;
          }
        }
        if (!resolvedCurrent) {
          if (toBridgedInstance(targetValue).$2) {
            final bridgedInstance = toBridgedInstance(targetValue).$1!;
            final getter = bridgedInstance.bridgedClass
                .findInstanceGetterAdapter(propertyName);
            if (getter == null) {
              throw RuntimeD4rtException(
                "No getter '$propertyName' for compound assignment in cascade.",
              );
            }
            currentValue = getter(this, bridgedInstance.nativeObject);
          } else {
            throw RuntimeD4rtException(
              "Cannot get property '$propertyName' for compound assignment on ${targetValue.runtimeType} in cascade.",
            );
          }
        }
        newValue = computeCompoundValue(currentValue, rhsValue, operatorType);
      }

      // Set the value on the target — InterpretedInstance side first, then
      // bridge fallback.
      var assigned = false;
      if (interpreted != null) {
        final setter = interpreted.klass.findInstanceSetter(propertyName);
        if (setter != null) {
          setter.bind(interpreted).call(this, [newValue], {});
          assigned = true;
        } else if (!isProxyTarget ||
            interpreted.klass.getInstanceFieldNames().contains(propertyName)) {
          interpreted.set(propertyName, newValue, this);
          assigned = true;
        }
      }
      if (!assigned) {
        if (toBridgedInstance(targetValue).$2) {
          final bridgedInstance = toBridgedInstance(targetValue).$1!;
          final setter = bridgedInstance.bridgedClass.findInstanceSetterAdapter(
            propertyName,
          );
          if (setter == null) {
            throw RuntimeD4rtException(
              "No setter '$propertyName' for assignment in cascade.",
            );
          }
          setter(this, bridgedInstance.nativeObject, newValue);
        } else if (interpreted != null) {
          interpreted.set(propertyName, newValue, this);
        } else {
          throw RuntimeD4rtException(
            "Cannot set property '$propertyName' on ${targetValue.runtimeType} in cascade.",
          );
        }
      }
    } else if (lhs is SIndexExpression) {
      // Index assignment in cascade. The SIndexExpression may target:
      // 1. The cascade target directly: ..[index] = value (lhs.target is null or SCascadeExpression)
      // 2. A property on the cascade target: ..property[index] = value (lhs.target is SPropertyAccess)
      final indexValue = lhs.index!.accept<Object?>(this);

      // Bug-94 FIX: Resolve the actual indexable target. If the SIndexExpression
      // has an explicit target (e.g. SPropertyAccess for ..headers['key']),
      // resolve that property on the cascade target first.
      Object? indexTarget = targetValue;
      final lhsTarget = lhs.target;
      if (lhsTarget != null) {
        // Resolve the whole receiver chain (`..t[0]`, `..m()[0]`, `..a.b[0]`)
        // against the cascade target, not just a single property hop.
        indexTarget = _resolveCascadeTarget(targetValue, lhsTarget);
        if (indexTarget is AsyncSuspensionRequest) return;
      }

      Object? newValue;

      if (operatorType == '=') {
        newValue = rhsValue;
      } else {
        // Compound assignment
        Object? currentValue;
        if (indexTarget is List) {
          if (indexValue is! int) {
            throw RuntimeD4rtException('List index must be int.');
          }
          if (indexValue < 0 || indexValue >= indexTarget.length) {
            throw indexRangeError(indexValue, indexTarget.length);
          }
          currentValue = indexTarget[indexValue];
        } else if (indexTarget is Map) {
          currentValue = indexTarget[indexValue];
        } else if (indexTarget is InterpretedInstance) {
          final getMethod = indexTarget.findOperator('[]');
          if (getMethod == null) {
            throw RuntimeD4rtException(
              "No operator '[]' on ${indexTarget.klass.name} "
              "for compound index assignment in cascade.",
            );
          }
          try {
            currentValue = getMethod.bind(indexTarget).call(this, [
              indexValue,
            ], {});
          } on ReturnException catch (e) {
            currentValue = e.value;
          }
        } else if (indexTarget is InterpretedExtensionTypeInstance) {
          final getMethod = indexTarget.extensionType.methods['[]'];
          if (getMethod == null) {
            throw RuntimeD4rtException(
              "No operator '[]' on ${indexTarget.extensionType.name} "
              "for compound index assignment in cascade.",
            );
          }
          try {
            currentValue = getMethod.bind(indexTarget).call(this, [
              indexValue,
            ], {});
          } on ReturnException catch (e) {
            currentValue = e.value;
          }
        } else if (toBridgedInstance(indexTarget).$2) {
          // C13: bridged operator[] for compound assignment in cascade
          // (e.g. dart:foundation BitField<T>).
          final bridgedInstance = toBridgedInstance(indexTarget).$1!;
          final getAdapter = bridgedInstance.bridgedClass
              .findInstanceMethodAdapter('[]');
          if (getAdapter == null) {
            throw RuntimeD4rtException(
              "No operator '[]' on ${bridgedInstance.bridgedClass.name} "
              "for compound index assignment in cascade.",
            );
          }
          currentValue = getAdapter(
            this,
            bridgedInstance.nativeObject,
            [indexValue],
            {},
            null,
          );
        } else {
          throw RuntimeD4rtException(
            "Compound index assignment target must be List or Map in cascade.",
          );
        }
        newValue = computeCompoundValue(currentValue, rhsValue, operatorType);
      }

      // Set the value
      if (indexTarget is List) {
        if (indexValue is! int) {
          throw RuntimeD4rtException('List index must be int.');
        }
        if (indexValue < 0 || indexValue >= indexTarget.length) {
          throw indexRangeError(indexValue, indexTarget.length);
        }
        indexTarget[indexValue] = newValue;
      } else if (indexTarget is Map) {
        indexTarget[indexValue] = newValue;
      } else if (indexTarget is InterpretedInstance) {
        final setMethod = indexTarget.findOperator('[]=');
        if (setMethod == null) {
          throw RuntimeD4rtException(
            "No operator '[]=' on ${indexTarget.klass.name} "
            "for index assignment in cascade.",
          );
        }
        try {
          setMethod.bind(indexTarget).call(this, [indexValue, newValue], {});
        } on ReturnException {
          // Index assignment as a statement discards the value.
        }
      } else if (indexTarget is InterpretedExtensionTypeInstance) {
        final setMethod = indexTarget.extensionType.methods['[]='];
        if (setMethod == null) {
          throw RuntimeD4rtException(
            "No operator '[]=' on ${indexTarget.extensionType.name} "
            "for index assignment in cascade.",
          );
        }
        try {
          setMethod.bind(indexTarget).call(this, [indexValue, newValue], {});
        } on ReturnException {
          // Index assignment as a statement discards the value.
        }
      } else if (toBridgedInstance(indexTarget).$2) {
        // C13: bridged operator[]= in cascade (e.g. dart:foundation
        // BitField<T> used via `..[key] = value`).
        final bridgedInstance = toBridgedInstance(indexTarget).$1!;
        final setAdapter = bridgedInstance.bridgedClass
            .findInstanceMethodAdapter('[]=');
        if (setAdapter == null) {
          throw RuntimeD4rtException(
            "No operator '[]=' on ${bridgedInstance.bridgedClass.name} "
            "for index assignment in cascade.",
          );
        }
        setAdapter(
          this,
          bridgedInstance.nativeObject,
          [indexValue, newValue],
          {},
          null,
        );
      } else {
        throw RuntimeD4rtException(
          "Index assignment target must be List or Map in cascade.",
        );
      }
    } else if (lhs is SPropertyAccess) {
      // Cascade assignment like: target..property = value or target..property += value
      // The receiver is lhs.target resolved against the cascade target:
      // plain `..y = v` has a cascade/null target, but `..h()!.y = v`
      // assigns on whatever `h()` returned, not on the cascade target.
      //
      // Cascade target unwrap — mirror of tom_d4rt's
      // PropertyAccess branch fix. See [_cascadeInterpretedTarget] for
      // the full rationale.
      Object? receiver = targetValue;
      final lhsTarget = lhs.target;
      if (lhsTarget != null && lhsTarget is! SCascadeExpression) {
        receiver = _resolveCascadeTarget(targetValue, lhsTarget);
        if (receiver is AsyncSuspensionRequest) return;
        if (receiver == null) return;
      }
      final interpretedP = _cascadeInterpretedTarget(receiver);
      final isProxyTargetP =
          interpretedP != null && !identical(interpretedP, receiver);
      final propertyName = lhs.propertyName!.name;
      Object? newValue;

      if (operatorType == '=') {
        newValue = rhsValue; // Simple assignment
      } else {
        // Compound assignment
        Object? currentValue;
        var resolvedCurrent = false;
        if (interpretedP != null) {
          final getter = interpretedP.klass.findInstanceGetter(propertyName);
          if (getter != null) {
            currentValue = getter.bind(interpretedP).call(this, [], {});
            resolvedCurrent = true;
          } else if (interpretedP.klass.getInstanceFieldNames().contains(
                propertyName,
              )) {
            currentValue = interpretedP.get(propertyName);
            resolvedCurrent = true;
          }
        }
        if (!resolvedCurrent) {
          final extGetter = environment.findExtensionMember(
            receiver,
            propertyName,
          );
          if (extGetter is ExtensionMemberCallable && extGetter.isGetter) {
            currentValue = extGetter.call(this, [receiver], const {});
            resolvedCurrent = true;
          }
        }
        if (!resolvedCurrent) {
          if (toBridgedInstance(receiver).$2) {
            final bridgedInstance = toBridgedInstance(receiver).$1!;
            final getter = bridgedInstance.bridgedClass
                .findInstanceGetterAdapter(propertyName);
            if (getter == null) {
              throw RuntimeD4rtException(
                "No getter '$propertyName' for compound assignment in cascade.",
              );
            }
            currentValue = getter(this, bridgedInstance.nativeObject);
          } else if (interpretedP != null && !isProxyTargetP) {
            currentValue = interpretedP.get(propertyName);
          } else {
            throw RuntimeD4rtException(
              "Cannot get property '$propertyName' for compound assignment on ${receiver.runtimeType} in cascade.",
            );
          }
        }
        // 2. Compute new value
        newValue = computeCompoundValue(currentValue, rhsValue, operatorType);
      }

      // 3. Set the new value — InterpretedInstance first, extension / bridge fallback.
      var assigned = false;
      if (interpretedP != null) {
        final setter = interpretedP.klass.findInstanceSetter(propertyName);
        if (setter != null) {
          setter.bind(interpretedP).call(this, [newValue], {});
          assigned = true;
        } else if (interpretedP.klass.getInstanceFieldNames().contains(
          propertyName,
        )) {
          interpretedP.set(propertyName, newValue, this);
          assigned = true;
        }
      }
      if (!assigned) {
        final extSetter = environment.findExtensionMember(
          receiver,
          propertyName,
          setter: true,
        );
        if (extSetter is ExtensionMemberCallable) {
          extSetter.call(this, [receiver, newValue], const {});
          assigned = true;
        }
      }
      if (!assigned) {
        if (toBridgedInstance(receiver).$2) {
          final bridgedInstance = toBridgedInstance(receiver).$1!;
          final setter = bridgedInstance.bridgedClass.findInstanceSetterAdapter(
            propertyName,
          );
          if (setter == null) {
            throw RuntimeD4rtException(
              "No setter '$propertyName' for assignment in cascade.",
            );
          }
          setter(this, bridgedInstance.nativeObject, newValue);
        } else if (interpretedP != null) {
          interpretedP.set(propertyName, newValue, this);
        } else {
          throw RuntimeD4rtException(
            "Cannot set property '$propertyName' on ${receiver.runtimeType} in cascade.",
          );
        }
      }
    } else {
      throw UnimplementedD4rtException(
        'Unsupported assignment LHS in cascade: ${lhs.runtimeType}',
      );
    }
    // Assignment in cascade doesn't produce a value to be used further.
  }

  /// A bridged value used as a hash key is stored as its wrapped native.
  ///
  /// SCC32, generalizing RC-7. That rule already existed for
  /// [BridgedEnumValue] and for exactly this reason; the same argument covers
  /// every bridged wrapper, so this replaces the enum-only special case rather
  /// than sitting beside it.
  ///
  /// Storing the native is what makes the two lookup spellings agree. d4rt
  /// reaches a map by two different routes: `m[k]` passes `k` through
  /// untouched, while `m.containsKey(k)` is a bridge method call whose
  /// arguments are unwrapped on the way in. So the lookup key arrives as a
  /// wrapper down one path and as a native down the other, and no equality
  /// definition on the wrapper can satisfy both — Dart's hash lookup asks
  /// `lookupKey == storedKey`, and when the lookup key is a bare native its own
  /// `==` rejects a wrapper, which is not something this code can override.
  /// Normalizing the *stored* key removes the choice: a native compares equal
  /// to a native directly, and to a wrapper through
  /// [BridgedInstance.operator ==].
  ///
  /// Only values that are already wrappers are unwrapped. `toBridgedInstance`
  /// is deliberately not used here — it *wraps* bare natives rather than
  /// reporting on them, so asking it would allocate a wrapper for every native
  /// key just to take it apart again.
  Object? _unwrapHashKey(Object? key) {
    if (key is BridgedEnumValue) return key.nativeValue;
    if (key is BridgedInstance) return key.nativeObject;
    return key;
  }

  /// `await for` inside a collection literal: `[await for (x in stream) x]`.
  ///
  /// The stream is drained asynchronously on the first pass, and its items are
  /// cached against the [SForElement] node in
  /// [AsyncExecutionState.resolvedAwaitResults] so the statement replay that
  /// follows resumption can process them synchronously.
  AsyncSuspensionRequest? _processAwaitForCollectionElement(
    SForElement element,
    SForEachParts loopParts,
    Object collection, {
    required bool isMap,
  }) {
    final state = currentAsyncState;
    if (state == null) {
      throw RuntimeD4rtException(
        "'await for' can only be used inside an async function",
      );
    }

    final Iterable<Object?> items;
    final cachedItems = state.resolvedAwaitResults[element];
    if (cachedItems is Iterable) {
      items = cachedItems.cast<Object?>();
    } else {
      final SAstNode? iterableExpression = switch (loopParts) {
        SForEachPartsWithDeclaration() => loopParts.iterable,
        SForEachPartsWithIdentifier() => loopParts.iterable,
        SForEachPartsWithPattern() => loopParts.iterable,
        _ => null,
      };
      final streamResult = iterableExpression!.accept<Object?>(this);
      if (streamResult is AsyncSuspensionRequest) return streamResult;

      Object? streamValue;
      if (toBridgedInstance(streamResult).$2) {
        final bridgedInstance = toBridgedInstance(streamResult).$1!;
        if (bridgedInstance.nativeObject is Stream) {
          streamValue = bridgedInstance.nativeObject;
        } else {
          throw RuntimeD4rtException(
            'Value used in await for-in loop must be a Stream, but got BridgedInstance containing ${bridgedInstance.nativeObject.runtimeType}',
          );
        }
      } else if (streamResult is Stream) {
        streamValue = streamResult;
      } else {
        throw RuntimeD4rtException(
          'Value used in await for-in loop must be a Stream, but got ${streamResult?.runtimeType}',
        );
      }

      return AsyncSuspensionRequest(
        (streamValue as Stream).cast<Object?>().toList(),
        state,
        awaitNode: element,
      );
    }

    final previousEnvironment = environment;
    try {
      if (loopParts is SForEachPartsWithPattern) {
        for (final item in items) {
          final iterationEnv = Environment(enclosing: previousEnvironment);
          environment = iterationEnv;
          _matchAndBind(
            loopParts.pattern!,
            item,
            iterationEnv,
            irrefutable: true,
          );
          final suspended = _processCollectionElement(
            element.body!,
            collection,
            isMap: isMap,
          );
          if (suspended != null) return suspended;
        }
      } else {
        final SAstNode? loopVariableNode =
            loopParts is SForEachPartsWithDeclaration
            ? loopParts.loopVariable
            : (loopParts as SForEachPartsWithIdentifier).identifier;
        final loopEnvironment = Environment(enclosing: previousEnvironment);
        environment = loopEnvironment;
        for (final item in items) {
          if (loopVariableNode is SDeclaredIdentifier) {
            environment = Environment(enclosing: loopEnvironment)
              ..define(loopVariableNode.identifier!.name, item);
          } else if (loopVariableNode is SSimpleIdentifier) {
            environment = loopEnvironment;
            loopEnvironment.assign(loopVariableNode.name, item);
          } else {
            throw StateD4rtException(
              'Unexpected for-in loop variable type: ${loopVariableNode.runtimeType}',
            );
          }
          final suspended = _processCollectionElement(
            element.body!,
            collection,
            isMap: isMap,
          );
          if (suspended != null) return suspended;
        }
      }
    } finally {
      environment = previousEnvironment;
    }
    return null;
  }

  AsyncSuspensionRequest? _processCollectionElement(
    SAstNode element,
    Object collection, {
    required bool isMap,
  }) {
    if (element is SMapLiteralEntry) {
      if (!isMap) {
        throw RuntimeD4rtException(
          "Unexpected SMapLiteralEntry ('key: value') in a non-map literal.",
        );
      }
      if (collection is Map) {
        final rawKey = element.key!.accept<Object?>(this);
        if (rawKey is AsyncSuspensionRequest) return rawKey;
        final key = _unwrapHashKey(rawKey);
        final value = element.value!.accept<Object?>(this);
        if (value is AsyncSuspensionRequest) return value;
        collection[key] = value;
      } else {
        // Should not happen if isMap is true
        throw StateD4rtException(
          "Internal error: Expected Map for map literal.",
        );
      }
    } else if (element is SSpreadElement) {
      final rawExpressionValue = element.expression!.accept<Object?>(this);
      if (rawExpressionValue is AsyncSuspensionRequest) {
        return rawExpressionValue;
      }
      var expressionValue = rawExpressionValue;
      while (expressionValue is InterpretedExtensionTypeInstance) {
        expressionValue = expressionValue.representationValue;
      }
      if (element.isNullAware && expressionValue == null) {
        // Null-aware spread with null value, do nothing
        return null;
      }
      if (isMap) {
        Map? mapToAdd;
        final bridgedInstance = toBridgedInstance(expressionValue);
        if (expressionValue is Map) {
          mapToAdd = expressionValue;
        } else if (bridgedInstance.$2 &&
            bridgedInstance.$1?.nativeObject is Map) {
          mapToAdd = bridgedInstance.$1!.nativeObject as Map;
        } else {
          throw D4rtTypeError(
            'Spread element in a Map literal requires a Map, but got ${expressionValue?.runtimeType}',
          );
        }
        (collection as Map).addAll(mapToAdd);
      } else {
        // List or Set Spread Logic...
        Iterable<Object?>? iterableToAdd;
        if (expressionValue is Iterable) {
          iterableToAdd = expressionValue;
        } else {
          final bridgedPair = toBridgedInstance(expressionValue);
          if (bridgedPair.$2 && bridgedPair.$1?.nativeObject is Iterable) {
            iterableToAdd = bridgedPair.$1!.nativeObject as Iterable;
          } else {
            iterableToAdd = forInIterableOf(expressionValue, this);
          }
        }
        if (iterableToAdd == null) {
          throw D4rtTypeError(
            'Spread element in a ${collection is List ? 'List' : 'Set'} literal requires an Iterable, but got ${expressionValue?.runtimeType}',
          );
        }

        if (collection is List) {
          collection.addAll(iterableToAdd);
        } else if (collection is Set) {
          collection.addAll(iterableToAdd);
        } else {
          throw StateD4rtException(
            "Internal error: Expected List or Set for non-map literal.",
          );
        }
      }
    } else if (element is SIfElement) {
      final conditionValue = element.condition!.accept<Object?>(this);
      if (conditionValue is AsyncSuspensionRequest) return conditionValue;
      final caseClause = element.caseClause;
      if (caseClause != null) {
        final gp = caseClause.guardedPattern;
        final pattern = gp.pattern;
        final guard = gp.whenClause?.expression;
        final caseEnvironment = Environment(enclosing: environment);
        bool matched = false;
        try {
          _matchAndBind(pattern, conditionValue, caseEnvironment);
          bool guardPassed = true;
          if (guard != null) {
            final previousEnv = environment;
            try {
              environment = caseEnvironment;
              final guardResult = guard.accept<Object?>(this);
              if (guardResult is AsyncSuspensionRequest) return guardResult;
              if (guardResult is! bool) {
                throw RuntimeD4rtException(
                  "If-case 'when' clause must evaluate to a boolean.",
                );
              }
              guardPassed = guardResult;
            } finally {
              environment = previousEnv;
            }
          }
          matched = guardPassed;
        } on PatternMatchD4rtException {
          matched = false;
        }
        if (matched) {
          final previousEnv = environment;
          try {
            environment = caseEnvironment;
            return _processCollectionElement(
              element.thenElement!,
              collection,
              isMap: isMap,
            );
          } finally {
            environment = previousEnv;
          }
        } else if (element.elseElement != null) {
          return _processCollectionElement(
            element.elseElement!,
            collection,
            isMap: isMap,
          );
        }
      } else {
        bool conditionResult;
        final bridgedInstance = toBridgedInstance(conditionValue);
        if (conditionValue is bool) {
          conditionResult = conditionValue;
        } else if (bridgedInstance.$2 &&
            bridgedInstance.$1?.nativeObject is bool) {
          conditionResult = bridgedInstance.$1!.nativeObject as bool;
        } else {
          throw D4rtTypeError(
            'Condition in collection \'if\' must be a boolean, but got ${conditionValue?.runtimeType}',
          );
        }

        if (conditionResult) {
          return _processCollectionElement(
            element.thenElement!,
            collection,
            isMap: isMap,
          );
        } else if (element.elseElement != null) {
          return _processCollectionElement(
            element.elseElement!,
            collection,
            isMap: isMap,
          );
        }
      }
    } else if (element is SForElement) {
      if (!isMap &&
          collection is List<Object?> &&
          AstFastCompiler.tryRunForElement(
            this,
            element,
            collection,
            unwrapNative: true,
          )) {
        return null;
      }
      final loopParts = element.forLoopParts;
      final isAwaitFor = switch (loopParts) {
        SForEachPartsWithDeclaration() => loopParts.isAwait,
        SForEachPartsWithIdentifier() => loopParts.isAwait,
        SForEachPartsWithPattern() => loopParts.isAwait,
        _ => false,
      };
      if (isAwaitFor) {
        return _processAwaitForCollectionElement(
          element,
          loopParts as SForEachParts,
          collection,
          isMap: isMap,
        );
      }
      if (loopParts is SForEachPartsWithDeclaration ||
          loopParts is SForEachPartsWithIdentifier) {
        final iterableExpression = loopParts is SForEachPartsWithDeclaration
            ? loopParts.iterable
            : (loopParts as SForEachPartsWithIdentifier).iterable;
        final loopVariableNode = loopParts is SForEachPartsWithDeclaration
            ? loopParts.loopVariable
            : (loopParts as SForEachPartsWithIdentifier).identifier;

        final iterableValue = iterableExpression!.accept<Object?>(this);
        if (iterableValue is AsyncSuspensionRequest) return iterableValue;
        var rawIterableValue = iterableValue;
        while (rawIterableValue is InterpretedExtensionTypeInstance) {
          rawIterableValue = rawIterableValue.representationValue;
        }

        // Cluster IT-1: collection-literal `for (final x in expr)` must
        // accept a `BridgedInstance` whose native value is an `Iterable`.
        // Native bridge calls (e.g. `data.take(8)`) return `Iterable<T>`
        // wrapped in `BridgedInstance<Object>` because the script-side
        // type is not a primitive. Mirror the unwrap that the pattern
        // variant below already does. Affects scripts like
        // `painting/axis_test.dart`, `widgets/web_browser_detection_test.dart`,
        // `widgets/windowing_owner_mac_o_s_test.dart`.
        Iterable<Object?>? unwrappedIterable;
        if (rawIterableValue is Iterable) {
          unwrappedIterable = rawIterableValue;
        } else {
          final bridged = toBridgedInstance(rawIterableValue);
          if (bridged.$2 && bridged.$1?.nativeObject is Iterable) {
            unwrappedIterable = bridged.$1!.nativeObject as Iterable;
          } else {
            // Interpreted iterables resolve through their `iterator` member.
            unwrappedIterable = forInIterableOf(rawIterableValue, this);
          }
        }

        if (unwrappedIterable != null) {
          final loopEnvironment = Environment(enclosing: environment);
          final previousEnvironment = environment;
          environment = loopEnvironment;

          try {
            String variableName;
            final declaresVariable = loopVariableNode is SDeclaredIdentifier;
            if (loopVariableNode is SDeclaredIdentifier) {
              variableName = loopVariableNode.identifier!.name;
            } else if (loopVariableNode is SSimpleIdentifier) {
              variableName = loopVariableNode.name;
            } else {
              throw StateD4rtException(
                'Unexpected for-in loop variable type: ${loopVariableNode.runtimeType}',
              );
            }

            final elemBody = element.body!;
            final capturesClosure = _classicForHasClosure[elemBody] ??=
                _subtreeContainsClosure(elemBody);
            for (final item in unwrappedIterable) {
              if (declaresVariable) {
                if (capturesClosure) {
                  // A collection-for declaration has a distinct binding per
                  // iteration so closures keep the item used to build it.
                  environment = Environment(enclosing: loopEnvironment)
                    ..define(variableName, item);
                } else {
                  loopEnvironment.setLoopLocal(variableName, item);
                  environment = loopEnvironment;
                }
              } else {
                try {
                  loopEnvironment.assign(variableName, item);
                } on RuntimeD4rtException {
                  // Implicit instance/static field or setter on enclosing class.
                  final thisVal = loopEnvironment.lookup('this');
                  if (thisVal is InterpretedInstance) {
                    thisVal.set(variableName, item, this);
                  } else if (currentFunction?.ownerType is InterpretedClass) {
                    final owner =
                        currentFunction!.ownerType as InterpretedClass;
                    final staticSetter = owner.findStaticSetter(variableName);
                    if (staticSetter != null) {
                      staticSetter.call(this, [item], {});
                    } else if (owner.staticFields.containsKey(variableName)) {
                      owner.setStaticField(variableName, item);
                    } else {
                      rethrow;
                    }
                  } else {
                    rethrow;
                  }
                }
                environment = loopEnvironment;
              }
              final bodyResult = _processCollectionElement(
                element.body!,
                collection,
                isMap: isMap,
              );
              if (bodyResult is AsyncSuspensionRequest) return bodyResult;
            }
          } finally {
            environment = previousEnvironment;
          }
        } else {
          throw D4rtTypeError(
            'Value used in collection \'for-in\' must be an Iterable, but got ${iterableValue?.runtimeType}',
          );
        }
      } else if (loopParts is SForEachPartsWithPattern) {
        // C20b — Dart 3 record-pattern destructuring in collection-literal
        // for-in:  for (final (IconData icon, String label) in entries) ...
        // Each iteration creates a fresh scope, binds the pattern, then runs
        // the body to add the produced element(s) to the collection.
        final iterableExpression = loopParts.iterable;
        final pattern = loopParts.pattern;
        final iterableValue = iterableExpression!.accept<Object?>(this);
        if (iterableValue is AsyncSuspensionRequest) return iterableValue;
        var rawIterableValue = iterableValue;
        while (rawIterableValue is InterpretedExtensionTypeInstance) {
          rawIterableValue = rawIterableValue.representationValue;
        }

        Iterable<Object?> iterable;
        if (rawIterableValue is Iterable) {
          iterable = rawIterableValue;
        } else {
          final bridged = toBridgedInstance(rawIterableValue);
          if (bridged.$2 && bridged.$1?.nativeObject is Iterable) {
            iterable = bridged.$1!.nativeObject as Iterable;
          } else {
            // Interpreted iterables resolve through their `iterator` member.
            final resolved = forInIterableOf(rawIterableValue, this);
            if (resolved == null) {
              throw D4rtTypeError(
                'Value used in collection \'for-in\' must be an Iterable, but got ${iterableValue?.runtimeType}',
              );
            }
            iterable = resolved;
          }
        }

        final previousEnvironment = environment;
        try {
          for (final item in iterable) {
            // Fresh per-iteration env so pattern-declared variables are
            // scoped to a single trip through the body.
            final iterationEnv = Environment(enclosing: previousEnvironment);
            environment = iterationEnv;
            _matchAndBind(
              pattern!,
              item,
              iterationEnv,
              irrefutable: true,
            );
            _processCollectionElement(element.body!, collection, isMap: isMap);
          }
        } finally {
          environment = previousEnvironment;
        }
      } else if (loopParts is SForPartsWithDeclarations ||
          loopParts is SForPartsWithExpression) {
        SAstNode? initialization;
        SAstNode? condition;
        List<SAstNode>? updaters;
        if (loopParts is SForPartsWithDeclarations) {
          initialization = loopParts.variables;
          condition = loopParts.condition;
          updaters = loopParts.updaters;
        } else if (loopParts is SForPartsWithExpression) {
          initialization = loopParts.initialization;
          condition = loopParts.condition;
          updaters = loopParts.updaters;
        }
        // GEN-111 — per-iteration scope; closures created in the body
        // capture each iteration's fresh env so the loop variable
        // resolves to the iteration's value, not the post-loop one.
        // Mirror of `tom_d4rt` per the quest sync rule.
        final outerEnv = environment;
        final loopVarNames = <String>[];
        if (initialization is SVariableDeclarationList) {
          for (final v in initialization.variables) {
            loopVarNames.add(v.name!.name);
          }
        }
        final scratchEnv = Environment(enclosing: outerEnv);
        environment = scratchEnv;
        try {
          if (initialization != null) {
            initialization.accept<Object?>(this);
          }
        } finally {
          environment = outerEnv;
        }
        final currentValues = <String, Object?>{
          for (final name in loopVarNames) name: scratchEnv.get(name),
        };
        try {
          while (true) {
            final iterEnv = Environment(enclosing: outerEnv);
            for (final name in loopVarNames) {
              iterEnv.define(name, currentValues[name]);
            }
            environment = iterEnv;

            bool conditionResult = true;
            if (condition != null) {
              final evalResult = condition.accept<Object?>(this);
              final bridgedInstance = toBridgedInstance(evalResult);
              if (evalResult is bool) {
                conditionResult = evalResult;
              } else if (bridgedInstance.$2 &&
                  bridgedInstance.$1?.nativeObject is bool) {
                conditionResult = bridgedInstance.$1!.nativeObject as bool;
              } else {
                throw D4rtTypeError(
                  "The condition of a 'for' loop must be a boolean, but was ${evalResult?.runtimeType}.",
                );
              }
            }
            if (!conditionResult) break;

            final suspended = _processCollectionElement(
              element.body!,
              collection,
              isMap: isMap,
            );
            if (suspended != null) return suspended;

            for (final name in loopVarNames) {
              currentValues[name] = iterEnv.get(name);
            }

            if (updaters != null && updaters.isNotEmpty) {
              final updateEnv = Environment(enclosing: outerEnv);
              for (final name in loopVarNames) {
                updateEnv.define(name, currentValues[name]);
              }
              environment = updateEnv;
              for (final updater in updaters) {
                updater.accept<Object?>(this);
              }
              for (final name in loopVarNames) {
                currentValues[name] = updateEnv.get(name);
              }
            }
          }
        } finally {
          environment = outerEnv;
        }
      } else {
        throw UnimplementedD4rtException(
          'Unsupported for-loop type in collection literal: ${loopParts.runtimeType}',
        );
      }
    } else if (element is SNullAwareElement) {
      final value = element.value?.accept<Object?>(this);
      if (value is AsyncSuspensionRequest) return value;
      Object? unwrapped = value;
      while (unwrapped is InterpretedExtensionTypeInstance) {
        unwrapped = unwrapped.representationValue;
      }
      if (unwrapped != null) {
        if (collection is List) {
          collection.add(value);
        } else if (collection is Set) {
          collection.add(_unwrapHashKey(value));
        } else {
          // Should not happen if isMap is false
          throw StateD4rtException(
            "Internal error: Expected List or Set for NullAwareElement.",
          );
        }
      }
      // If value is null, do nothing.
    } else {
      // General expression element (not a specific collection element type)
      final value = element.accept<Object?>(this);
      if (value is AsyncSuspensionRequest) return value;
      if (isMap) {
        throw RuntimeD4rtException(
          "Expected a MapLiteralEntry ('key: value') but got an expression in map literal.",
        );
      } else if (collection is List) {
        // A list is not hash-keyed, so its elements keep their representation:
        // `contains` and `indexOf` reach the wrapper's own `==`, which now
        // answers correctly on its own.
        collection.add(value);
      } else if (collection is Set) {
        // A set element IS a hash key, so it normalizes like a map key.
        collection.add(_unwrapHashKey(value));
      }
    }
    return null;
  }

  @override
  Object? visitFunctionDeclarationStatement(
    SFunctionDeclarationStatement node,
  ) {
    return visitFunctionDeclaration(node.functionDeclaration);
  }

  @override
  Object? visitFunctionDeclaration(SFunctionDeclaration node) {
    // Create a function object that captures the current environment (closure)
    // Use the .declaration constructor
    final returnType = node.returnType;
    final body0 = node.functionExpression!.body;
    bool isAsync = (body0 is SBlockFunctionBody)
        ? body0.isAsync
        : (body0 is SExpressionFunctionBody)
        ? body0.isAsync
        : false;
    bool isNullable = false;
    if (returnType is SNamedType) {
      isNullable = returnType.isNullable;
      // For async functions: Future<T?> → extract nullability from inner type T
      if (isAsync && !isNullable && returnType.name?.name == 'Future') {
        final typeArgs = returnType.typeArguments;
        if (typeArgs != null && typeArgs.arguments.isNotEmpty) {
          final innerType = typeArgs.arguments.first;
          if (innerType is SNamedType) {
            isNullable = innerType.isNullable;
          }
        }
      }
    }

    // Handle type parameters for generic functions
    Environment? tempEnvironment;
    final typeParameters = node.functionExpression!.typeParameters;

    if (typeParameters != null) {
      if (Logger.isDebug) {
        Logger.debug(
          "[InterpreterVisitor.visitFunctionDeclaration] Function '${node.name!.name}' has ${typeParameters.typeParameters.length} type parameters",
        );
      }

      // Create a temporary environment for type resolution
      tempEnvironment = Environment(enclosing: environment);

      // Create temporary type parameter placeholders
      for (final typeParam in typeParameters.typeParameters) {
        final paramName = typeParam.name!.name;
        if (paramName == '_') continue;

        // Create a simple STypeParameter placeholder in the temp environment
        final typeParamPlaceholder = TypeParameter(paramName);
        tempEnvironment.define(paramName, typeParamPlaceholder);

        if (Logger.isDebug) {
          Logger.debug(
            "[InterpreterVisitor.visitFunctionDeclaration]   Defined type parameter '$paramName' in temp environment",
          );
        }
      }
    }

    // Use the temp environment (if any) for type resolution, otherwise use the normal environment
    final resolveEnvironment = tempEnvironment ?? environment;

    final declaredReturnType = node.returnType == null
        ? null
        : tempEnvironment != null
        ? _resolveTypeAnnotationWithEnvironment(
            node.returnType,
            resolveEnvironment,
            isAsync: isAsync,
          )
        : _resolveTypeAnnotation(node.returnType, isAsync: isAsync);

    // DFUB6: capture the applied return type (`Box<int>`, `List<String>`) at
    // declaration time. SAstNode has no parent references, so the return
    // statement cannot re-read the annotation — it must be stored on the
    // function. Async/generator return types (`Future<T>` / `Stream<T>` /
    // `Iterable<T>`) are wrappers over the returned value and are skipped by
    // the return-time check, so we do not compute them here.
    final declaredReturnTypeApplied = _resolveAppliedReturnType(
      node.returnType,
      resolveEnvironment,
    );

    final closureEnv = _closureEnvironmentForSuper();
    final freshFunction = InterpretedFunction.declaration(
      node,
      closureEnv,
      declaredReturnType,
      isNullable,
      declaredReturnTypeApplied: declaredReturnTypeApplied,
    );
    // Hot reload: resolve top-level declarations to their stable shell. On a
    // body-only edit the existing shell is kept and the new body is published
    // into its cell, so every live reference (timers, stream listeners, other
    // modules' imports) executes the new code. A signature change retires the
    // shell. Local function declarations (currentFunction != null) are scoped
    // closures and must not overwrite top-level registry entries.
    final functionName = node.name!.name;
    final registry = currentFunction == null ? declarationRegistry : null;
    final function = registry == null
        ? freshFunction
        : registry.stabilizeFunction(
            DeclarationKey(
              moduleContext.currentLibrary?.toString() ?? '',
              functionName,
              node.isGetter
                  ? 'getter'
                  : node.isSetter
                  ? 'setter'
                  : 'function',
            ),
            freshFunction,
            home: closureEnv,
          );
    // Dart 3.7 wildcard variables: a local function named `_` is non-binding,
    // while a top-level function/getter/setter named `_` still binds.
    if (functionName == '_' && currentFunction != null) {
      return null;
    }
    // Define the function in the current environment.
    //
    // A library-scope getter and setter may share a name. Both are
    // InterpretedFunctions bound by name, so a plain `define` would let the
    // second declaration overwrite the first and silently drop half the
    // property. Merge them into a [LibraryProperty] instead.
    if (node.isGetter || node.isSetter) {
      final existing = environment.isDefinedLocally(functionName)
          ? environment.getRawValueIfDefined(functionName)
          : null;
      final asFunction = function;
      if (existing is LibraryProperty) {
        environment.define(
          functionName,
          node.isGetter
              ? existing.withGetter(asFunction)
              : existing.withSetter(asFunction),
        );
        return null;
      }
      final existingFn = existing is InterpretedFunction ? existing : null;
      if (existingFn != null && existingFn.isGetter != node.isGetter) {
        environment.define(
          functionName,
          LibraryProperty(
            getter: node.isGetter ? asFunction : existingFn,
            setter: node.isGetter ? existingFn : asFunction,
          ),
        );
        return null;
      }
    }
    environment.define(functionName, function);
    return null; // Declaration itself doesn't return a value
  }

  // Handle function expressions (anonymous functions)
  @override
  Object? visitFunctionExpression(SFunctionExpression node) {
    // Create a function object capturing the current environment (closure),
    // preserving the enclosing class for `super` expressions inside closures.
    final function = InterpretedFunction.expression(
      node,
      _closureEnvironmentForSuper(),
    );
    final registry = declarationRegistry;
    if (registry != null) {
      function.stampDetachedGeneration(registry.generation);
    }
    // Return the function object itself as the value of the expression
    return function;
  }

  @override
  Object? visitReturnStatement(SReturnStatement node) {
    Object? returnValue;
    if (node.expression != null) {
      final savedRetCtx = saveAndClearContextTypeArgs();
      final retTypeNode = currentFunction?.currentCode.returnTypeNode;
      if (retTypeNode is SNamedType &&
          retTypeNode.typeArguments?.arguments.isNotEmpty == true) {
        try {
          _contextTypeArgs = [
            for (final t in retTypeNode.typeArguments!.arguments)
              _resolveTypeAnnotation(t, preserveTypeArguments: true),
          ];
          _contextTypeName = retTypeNode.name?.name;
        } catch (_) {
          _contextTypeArgs = null;
          _contextTypeName = null;
        }
      }
      try {
        returnValue = node.expression!.accept<Object?>(this);
      } finally {
        restoreContextTypeArgs(savedRetCtx);
      }
      if (returnValue is AsyncSuspensionRequest) {
        return returnValue;
      }
    } else {
      returnValue = null;
    }

    // Use currentFunction (set by InterpretedFunction.call) to get the
    // declared return type. SAstNode has no parent references, so we cannot
    // walk up the AST to find the enclosing function declaration.
    final currentCallable = currentFunction;
    if (currentCallable != null) {
      bool isNullable = currentCallable.isNullable;
      RuntimeType? declaredType;
      final returnTypeNode = currentCallable.currentCode.returnTypeNode;
      if (currentCallable.typeParameterNames.isNotEmpty &&
          returnTypeNode != null) {
        try {
          declaredType = _resolveTypeAnnotationWithEnvironment(
            returnTypeNode,
            environment,
            preserveTypeArguments: true,
          );
        } catch (_) {
          declaredType = currentCallable.declaredReturnType;
        }
      } else {
        declaredType = currentCallable.declaredReturnType;
      }
      if (declaredType != null) {
        declaredType = eraseTypeParametersToBounds(declaredType);
        if (currentCallable.isAsync &&
            declaredType is AppliedRuntimeType &&
            declaredType.baseType.name == 'Future' &&
            declaredType.typeArguments.isNotEmpty) {
          final inner = declaredType.typeArguments.first;
          declaredType = FutureOrRuntimeType(inner);
          if (inner is NullableRuntimeType ||
              isTopTypeName(inner.name) ||
              inner.name == 'Null') {
            isNullable = true;
          }
        }
      }
      final bool hasAppliedReturn =
          currentCallable.declaredReturnTypeApplied != null;
      final bool skipAppliedGenericReturn =
          !hasAppliedReturn ||
          currentCallable.isAsync ||
          currentCallable.isGenerator ||
          currentCallable.isAsyncGenerator;

      // Fast path when debug logging is off and no generic return check applies:
      // avoid calling toString() + substring() + environment.getRuntimeType()
      // on every single return statement (e.g. every widget build()).
      bool fastPathMatched = false;
      if (!Logger.isDebug && skipAppliedGenericReturn) {
        if (currentCallable.isAsyncGenerator && returnValue == null) {
          throw ReturnException(returnValue);
        }
        if (declaredType == null ||
            declaredType.name == 'dynamic' ||
            (declaredType.name == 'void' && returnValue == null) ||
            (declaredType.name == 'Null' && returnValue == null) ||
            (declaredType.name == 'Object' && returnValue != null) ||
            (isNullable && returnValue == null)) {
          fastPathMatched = true;
        } else if (returnValue is InterpretedInstance &&
            declaredType is InterpretedClass &&
            identical(returnValue.klass, declaredType)) {
          fastPathMatched = true;
        } else if (returnValue != null &&
            declaredType is BridgedClass &&
            returnValue is! InterpretedInstance &&
            returnValue is! InterpretedEnumValue &&
            returnValue is! BridgedEnumValue) {
          final check = declaredType.isAssignable;
          if (check != null) {
            final native = returnValue is BridgedInstance
                ? returnValue.nativeObject
                : returnValue;
            if (check(native)) {
              fastPathMatched = true;
            }
          }
        }
      }

      if (!fastPathMatched) {
        String computeFunctionName() {
          final fnStr = currentCallable.toString();
          if (fnStr.startsWith('<fn ') && fnStr.endsWith('>')) {
            return fnStr.substring(4, fnStr.length - 1);
          }
          // Function toString() is the VM's `Closure: ...` spelling; the
          // SDK's return-mismatch messages name the function itself.
          return currentCallable.entryName ?? '<anonymous>';
        }

        String? cachedFunctionName;
        String getFunctionName() =>
            cachedFunctionName ??= computeFunctionName();
        RuntimeType? valueRuntimeType;

        try {
          // Special handling for async* generators: return without value should be allowed
          if (currentCallable.isAsyncGenerator && returnValue == null) {
            throw ReturnException(returnValue); // Exit generator cleanly
          }

          valueRuntimeType = environment.getRuntimeType(returnValue);

          // Guard: skip building these interpolated diagnostics on every return
          // when debug logging is off.
          if (Logger.isDebug) {
            final fnName = getFunctionName();
            if (Logger.isDebug) {
              Logger.debug("[visitReturnStatement] Function: '$fnName'");
            }
            if (Logger.isDebug) {
              Logger.debug(
                "[visitReturnStatement]   Declared Type: ${declaredType?.name ?? 'N/A'}",
              );
            }
            if (Logger.isDebug) {
              Logger.debug(
                "[visitReturnStatement]   Value Runtime Type: ${valueRuntimeType?.name ?? 'N/A'}",
              );
            }
            if (Logger.isDebug) {
              Logger.debug(
                "[visitReturnStatement]   Return Value: $returnValue (Type: ${returnValue?.runtimeType})",
              );
            }
            if (Logger.isDebug) {
              Logger.debug(
                "[visitReturnStatement]   Is Declared Type Nullable: $isNullable",
              );
            }
          }

          // Check null return value against non-nullable declared type
          if (returnValue == null &&
              declaredType != null &&
              !isNullable &&
              declaredType is! NullableRuntimeType &&
              !declaredType.name.endsWith('?') &&
              declaredType.name != 'void' &&
              declaredType.name != 'Null' &&
              declaredType.name != 'dynamic') {
            final declaredTypeName = declaredType.name;
            throw RuntimeD4rtException(
              "A value of type 'Null' can't be returned from the function '${getFunctionName()}' because it has a return type of '$declaredTypeName'.",
            );
          }

          if (valueRuntimeType != null) {
            if (declaredType != null) {
              // `FutureOr<T>` accepts a `T` value or any future; the lattice
              // does not model the union, so consult it here.
              if (declaredType is FutureOrRuntimeType) {
                if (!futureOrAcceptsValue(
                  returnValue,
                  valueRuntimeType,
                  declaredType.inner,
                )) {
                  throw RuntimeD4rtException(
                    "A value of type '${valueRuntimeType.name}' can't be returned from the function '${getFunctionName()}' because it has a return type of '${declaredType.name}'.",
                  );
                }
              } else if (declaredType.name != "dynamic" &&
                  !valueRuntimeType.isSubtypeOf(
                    declaredType,
                    value: returnValue,
                  ) &&
                  !eraseTypeParametersToBounds(
                    valueRuntimeType,
                  ).isSubtypeOf(declaredType, value: returnValue)) {
                bool showError = true;
                if ((isNullable ||
                        declaredType is NullableRuntimeType ||
                        declaredType.name.endsWith('?')) &&
                    returnValue == null) {
                  showError = false;
                }
                if ((declaredType.name == "void" ||
                        declaredType.name == "Null") &&
                    returnValue == null) {
                  showError = false;
                }
                if (declaredType.name == "Object" && returnValue != null) {
                  showError = false;
                }
                // Bug-73 FIX: In async functions, returning a Future<T> when declared type is T is allowed
                if (currentCallable.isAsync && returnValue is Future) {
                  showError = false;
                }

                // Bug-93 FIX: Dart implicitly promotes int to double
                if (declaredType.name == 'double' && returnValue is int) {
                  showError = false;
                  returnValue = returnValue.toDouble();
                }

                if (showError) {
                  final declaredTypeName = isNullable
                      ? '${declaredType.name}?'
                      : declaredType.name;
                  throw RuntimeD4rtException(
                    "A value of type '${valueRuntimeType.name}' can't be returned from the function '${getFunctionName()}' because it has a return type of '$declaredTypeName'.",
                  );
                }
              }
            }
          }

          if (!skipAppliedGenericReturn) {
            _checkAppliedGenericReturn(
              returnValue,
              currentCallable,
              getFunctionName(),
              isNullable,
            );
          }
        } catch (e) {
          Logger.error(
            "[visitReturnStatement] Error during type check for function '${getFunctionName()}': $e",
          );
          if (e is Error) {
            Logger.error("Stack trace: ${e.stackTrace}");
          }
          rethrow;
        }
      }
    }

    // Zero-throw synchronous return fast path: avoids native exception throw +
    // stack-trace capture on every normal `return` (especially expensive in AOT).
    if (syncReturnActive &&
        exceptionControlFlowDepth == 0 &&
        currentAsyncState == null) {
      controlFlow = kFlowReturn;
      controlFlowValue = returnValue;
      return null;
    }
    throw ReturnException(returnValue);
  }

  /// DFUB6: build an [AppliedRuntimeType] for a generic return-type annotation
  /// (`Box<int>`, `List<String>`) captured at declaration time. Returns null
  /// (permissive) for raw, non-generic, or unresolvable annotations. Because
  /// SAstNode carries no parent references, the result is stored on the
  /// [InterpretedFunction] so [visitReturnStatement] can validate against it.
  AppliedRuntimeType? _resolveAppliedReturnType(
    SAstNode? returnTypeNode,
    Environment env,
  ) {
    if (returnTypeNode is! SNamedType) return null;
    final argNodes = returnTypeNode.typeArguments?.arguments;
    if (argNodes == null || argNodes.isEmpty) return null;
    try {
      final baseType = _resolveTypeAnnotationWithEnvironment(
        returnTypeNode,
        env,
      );
      final declaredArgs = [
        for (final argNode in argNodes)
          _resolveTypeAnnotationWithEnvironment(argNode, env),
      ];
      return AppliedRuntimeType(baseType, declaredArgs);
    } catch (_) {
      return null; // Unresolvable annotation → stay permissive.
    }
  }

  /// DFUB6: validate a return value's applied type arguments against the
  /// declared applied return type, throwing the standard "can't be returned"
  /// error when the arguments are incompatible. Fires only when both the
  /// declared return type is a generic `SNamedType` (captured as
  /// [InterpretedFunction.declaredReturnTypeApplied]) and the value's applied
  /// arguments can be determined (an interpreted instance carrying type
  /// arguments, or a homogeneous native List/Set/Map). Empty/heterogeneous
  /// collections and unresolvable annotations stay permissive.
  void _checkAppliedGenericReturn(
    Object? returnValue,
    InterpretedFunction currentCallable,
    String functionName,
    bool isNullable,
  ) {
    AppliedRuntimeType? appliedDeclared =
        currentCallable.declaredReturnTypeApplied;
    if (appliedDeclared == null) return;
    final returnTypeNode = currentCallable.currentCode.returnTypeNode;
    if (currentCallable.typeParameterNames.isNotEmpty &&
        returnTypeNode != null) {
      appliedDeclared =
          _resolveAppliedReturnType(returnTypeNode, environment) ??
          appliedDeclared;
    }
    final erased = eraseTypeParametersToBounds(appliedDeclared);
    if (erased is AppliedRuntimeType) {
      appliedDeclared = erased;
    }

    final appliedValue = _appliedValueType(returnValue);
    if (appliedValue == null) return;

    if (!appliedValue.isSubtypeOf(appliedDeclared)) {
      final declaredTypeName = isNullable
          ? '${appliedDeclared.name}?'
          : appliedDeclared.name;
      throw RuntimeD4rtException(
        "A value of type '${appliedValue.name}' can't be returned from the function '$functionName' because it has a return type of '$declaredTypeName'.",
      );
    }
  }

  /// DFUB6: derive an [AppliedRuntimeType] for a runtime value when its applied
  /// type arguments are determinable — an interpreted instance carrying type
  /// arguments, or a homogeneous native List/Set/Map. Returns null (permissive)
  /// for anything else, including empty or heterogeneous collections.
  AppliedRuntimeType? _appliedValueType(Object? value) {
    if (value is InterpretedInstance) {
      final vt = value.valueType;
      return vt is AppliedRuntimeType ? vt : null;
    }
    if (value is List) {
      final elem = _homogeneousElementType(value);
      if (elem == null) return null;
      final base = environment.getRuntimeType(value);
      if (base == null) return null;
      return AppliedRuntimeType(base, [elem]);
    }
    if (value is Set) {
      final elem = _homogeneousElementType(value);
      if (elem == null) return null;
      final base = environment.getRuntimeType(value);
      if (base == null) return null;
      return AppliedRuntimeType(base, [elem]);
    }
    if (value is Map) {
      final keyType = _homogeneousElementType(value.keys);
      final valType = _homogeneousElementType(value.values);
      if (keyType == null || valType == null) return null;
      final base = environment.getRuntimeType(value);
      if (base == null) return null;
      return AppliedRuntimeType(base, [keyType, valType]);
    }
    return null;
  }

  /// DFUB6: the shared runtime type of every element in [items], or null when
  /// the collection is empty, heterogeneous, or an element type is unknown. A
  /// null result keeps applied-generic checks permissive.
  RuntimeType? _homogeneousElementType(Iterable<Object?> items) {
    RuntimeType? common;
    for (final item in items) {
      final t = environment.getRuntimeType(item);
      if (t == null) return null;
      if (common == null) {
        common = t;
      } else if (common.name != t.name) {
        return null;
      }
    }
    return common;
  }

  @override
  Object? visitConditionalExpression(SConditionalExpression node) {
    final conditionValue = node.condition!.accept<Object?>(this);
    bool conditionResult;
    if (conditionValue is bool) {
      conditionResult = conditionValue;
    } else {
      final bridgedInstance = toBridgedInstance(conditionValue);
      if (bridgedInstance.$2 && bridgedInstance.$1?.nativeObject is bool) {
        conditionResult = bridgedInstance.$1!.nativeObject as bool;
      } else {
        throw D4rtTypeError(
          "The condition of a conditional expression must be a boolean, but was ${conditionValue?.runtimeType}.",
        );
      }
    }

    if (conditionResult) {
      return node.thenExpression!.accept<Object?>(this);
    } else {
      return node.elseExpression!.accept<Object?>(this);
    }
  }

  /// Assigns [newValue] to an unqualified identifier [variableName], handling
  /// lexical/late variables, implicit `this` fields/setters, and static
  /// fields/setters on the enclosing class or mixin.
  Object? _assignIdentifierValue(String variableName, Object? newValue) {
    try {
      final binding = environment.getBinding(variableName);
      if (binding is LateVariable) {
        binding.assign(newValue);
        return newValue;
      }
      return environment.assign(variableName, newValue);
    } on RuntimeD4rtException {
      // Not lexically defined; fall through to implicit `this` and static owner.
    }
    try {
      final self = environment.get('this');
      if (self is InterpretedInstance) {
        final setter = self.klass.findInstanceSetter(variableName);
        if (setter != null) {
          setter.bind(self).call(this, [newValue], {});
          return newValue;
        }
        if (self.klass.declaresInstanceField(variableName)) {
          self.set(variableName, newValue, this);
          return newValue;
        }
      }
    } on RuntimeD4rtException {
      // No `this` in scope; fall through to enclosing static owner.
    }
    final owner = currentFunction?.ownerType;
    if (owner is InterpretedClass) {
      final staticSetter = owner.findStaticSetter(variableName);
      if (staticSetter != null) {
        staticSetter.call(this, [newValue], {});
        return newValue;
      }
      if (owner.staticCells.containsKey(variableName) ||
          owner.staticFields.containsKey(variableName)) {
        owner.setStaticField(variableName, newValue);
        return newValue;
      }
    }
    return environment.assign(variableName, newValue);
  }

  @override
  Object? visitPrefixExpression(SPrefixExpression node) {
    final operatorType = node.operator;
    final operandNode = node.operand!;
    final Object? operandValue;
    final Object? operand;
    if (operatorType == '++' || operatorType == '--') {
      operandValue = null;
      operand = null;
    } else {
      operandValue = operandNode.accept<Object?>(this);
      if (operandValue == null ||
          operandValue is num ||
          operandValue is bool ||
          operandValue is String) {
        operand = operandValue;
      } else if (operandValue is BridgedInstance) {
        operand = operandValue.nativeObject;
      } else {
        final bridgedInstance = toBridgedInstance(operandValue);
        operand = bridgedInstance.$2
            ? bridgedInstance.$1!.nativeObject
            : operandValue;
      }
    }

    switch (operatorType) {
      case '!': // Logical NOT
        // Use unwrapped operand for check
        if (operand is bool) {
          return !operand;
        } else {
          // Error uses original value type
          throw D4rtTypeError(
            "Operand for '!' must be a boolean, but was ${operandValue?.runtimeType}.",
          );
        }

      case '-': // Unary minus (negation)
        final minusExtension = _prefixExtensionOperator(
          operandValue,
          operandNode,
          node,
          '-',
        );
        if (minusExtension.$1) return minusExtension.$2;
        // Use unwrapped operand for check
        if (operand is num) {
          return -operand;
        } else if (operand is BigInt) {
          return -operand;
        } else if (operandValue is InterpretedInstance) {
          // Check for class unary `-` operator method (stored under `unary-`)
          final operatorMethod =
              operandValue.findOperator('unary-') ??
              operandValue.findOperator('-');
          if (operatorMethod != null) {
            if (Logger.isDebug) {
              Logger.debug(
                "[PrefixExpr] Found class operator '-' on ${operandValue.klass.name}. Calling...",
              );
            }
            try {
              return operatorMethod.bind(operandValue).call(this, [], {});
            } on ReturnException catch (e) {
              return e.value;
            } catch (e) {
              throw RuntimeD4rtException(
                "Error executing class operator '-': $e",
              );
            }
          }
          // No class operator found, try extensions
        } else if (operandValue is InterpretedExtensionTypeInstance) {
          // DFUB9: unary operator `-` declared on an extension type. The
          // declaration is a zero-arg `operator -()`; the binary `-` (one arg)
          // lives under the same `-` key, so only the prefix site may bind it
          // with an empty argument list.
          final operatorMethod = operandValue.extensionType.methods['-'];
          if (operatorMethod != null) {
            if (Logger.isDebug) {
              Logger.debug(
                "[PrefixExpr] Found extension-type operator '-' on ${operandValue.extensionType.name}. Calling...",
              );
            }
            try {
              return operatorMethod.bind(operandValue).call(this, [], {});
            } on ReturnException catch (e) {
              return e.value;
            } catch (e) {
              throw RuntimeD4rtException(
                "Error executing extension-type operator '-': $e",
              );
            }
          }
        }

        // Check for bridged operator methods (unary -)
        if (toBridgedInstance(operandValue).$2) {
          final bridgedInstance = toBridgedInstance(operandValue).$1!;
          final bridgedClass = bridgedInstance.bridgedClass;
          final methodAdapter = bridgedClass.findInstanceMethodAdapter('-');
          if (methodAdapter != null) {
            if (Logger.isDebug) {
              Logger.debug(
                "[PrefixExpr] Found bridged unary operator '-' for ${bridgedClass.name}. Calling adapter...",
              );
            }
            try {
              // Unary operator - call with empty positional args
              return methodAdapter(
                this,
                bridgedInstance.nativeObject,
                [],
                {},
                null,
              );
            } catch (e, s) {
              Logger.error(
                "[PrefixExpr] Native exception during bridged unary operator '-' on ${bridgedClass.name}: $e\\n$s",
              );
              throw RuntimeD4rtException(
                "Native error during bridged unary operator '-' on ${bridgedClass.name}: $e",
                originalException: e,
                originalStackTrace: s,
              );
            }
          }
        }

        const operatorName = '-';
        try {
          _noteOperatorReceiver(operandValue, operandNode, node);
          final extensionOperator = environment.findExtensionMember(
            operandValue,
            operatorName,
          );
          if (extensionOperator is ExtensionMemberCallable &&
              extensionOperator.isOperator) {
            if (Logger.isDebug) {
              Logger.debug(
                "[PrefixExpr] Found extension operator '-' for type ${operandValue?.runtimeType}. Calling...",
              );
            }
            // Args: receiver (operandValue)
            try {
              return extensionOperator.call(this, [operandValue], {});
            } on ReturnException catch (e) {
              return e.value;
            } catch (e) {
              throw RuntimeD4rtException(
                "Error executing extension operator '-': $e",
              );
            }
          }
        } on RuntimeD4rtException catch (findError) {
          if (Logger.isDebug) {
            Logger.debug(
              "[PrefixExpr] Extension operator '-' not found for type ${operandValue?.runtimeType}. Error: ${findError.message}",
            );
          }
          // Fall through
        }
        // Error uses original value type if extension not found/failed
        throw D4rtNoSuchMethodError(
          "Operand for unary '-' must be a number or have an operator defined, but was ${operandValue?.runtimeType}.",
        );

      case '~': // Bitwise NOT (~)
        final tildeExtension = _prefixExtensionOperator(
          operandValue,
          operandNode,
          node,
          '~',
        );
        if (tildeExtension.$1) return tildeExtension.$2;
        if (operand is int) {
          return ~operand;
        } else if (operand is BigInt) {
          // BigInt does not have a standard unary ~ operator in Dart
          // We rely solely on extensions for BigInt bitwise NOT
        } else if (operandValue is InterpretedInstance) {
          // Check for class operator ~ method
          final operatorMethod = operandValue.findOperator('~');
          if (operatorMethod != null) {
            if (Logger.isDebug) {
              Logger.debug(
                "[PrefixExpr] Found class operator '~' on ${operandValue.klass.name}. Calling...",
              );
            }
            try {
              return operatorMethod.bind(operandValue).call(this, [], {});
            } on ReturnException catch (e) {
              return e.value;
            } catch (e) {
              throw RuntimeD4rtException(
                "Error executing class operator '~': $e",
              );
            }
          }
          // No class operator found, try extensions
        } else if (operandValue is InterpretedExtensionTypeInstance) {
          // DFUB9: unary operator `~` declared on an extension type.
          final operatorMethod = operandValue.extensionType.methods['~'];
          if (operatorMethod != null) {
            if (Logger.isDebug) {
              Logger.debug(
                "[PrefixExpr] Found extension-type operator '~' on ${operandValue.extensionType.name}. Calling...",
              );
            }
            try {
              return operatorMethod.bind(operandValue).call(this, [], {});
            } on ReturnException catch (e) {
              return e.value;
            } catch (e) {
              throw RuntimeD4rtException(
                "Error executing extension-type operator '~': $e",
              );
            }
          }
        }

        // Bridged enum unary operator `~` (e.g. `~WidgetState.disabled`, where
        // WidgetState is bridged as an enum with a `~` operator adapter).
        if (operandValue is BridgedEnumValue && operandValue.hasMethod('~')) {
          return operandValue.invoke(this, '~', const [], const {});
        }

        // Check for bridged operator methods (unary ~)
        if (toBridgedInstance(operandValue).$2) {
          final bridgedInstance = toBridgedInstance(operandValue).$1!;
          final bridgedClass = bridgedInstance.bridgedClass;
          final methodAdapter = bridgedClass.findInstanceMethodAdapter('~');
          if (methodAdapter != null) {
            if (Logger.isDebug) {
              Logger.debug(
                "[PrefixExpr] Found bridged unary operator '~' for ${bridgedClass.name}. Calling adapter...",
              );
            }
            try {
              // Unary operator - call with empty positional args
              return methodAdapter(
                this,
                bridgedInstance.nativeObject,
                [],
                {},
                null,
              );
            } catch (e, s) {
              Logger.error(
                "[PrefixExpr] Native exception during bridged unary operator '~' on ${bridgedClass.name}: $e\\n$s",
              );
              throw RuntimeD4rtException(
                "Native error during bridged unary operator '~' on ${bridgedClass.name}: $e",
                originalException: e,
                originalStackTrace: s,
              );
            }
          }
        }

        // Try Extension Operator '~' (for non-int or BigInt)
        const operatorNameTilde = '~';
        try {
          _noteOperatorReceiver(operandValue, operandNode, node);
          final extensionOperator = environment.findExtensionMember(
            operandValue,
            operatorNameTilde,
          );
          if (extensionOperator is ExtensionMemberCallable &&
              extensionOperator.isOperator) {
            if (Logger.isDebug) {
              Logger.debug(
                "[PrefixExpr] Found extension operator '~' for type ${operandValue?.runtimeType}. Calling...",
              );
            }
            // Args: receiver (operandValue)
            try {
              return extensionOperator.call(this, [operandValue], {});
            } on ReturnException catch (e) {
              return e.value;
            } catch (e) {
              throw RuntimeD4rtException(
                "Error executing extension operator '~': $e",
              );
            }
          }
        } on RuntimeD4rtException catch (findError) {
          if (Logger.isDebug) {
            Logger.debug(
              "[PrefixExpr] Extension operator '~' not found for type ${operandValue?.runtimeType}. Error: ${findError.message}",
            );
          }
          // Fall through
        }
        // Error if neither standard nor extension worked
        throw D4rtNoSuchMethodError(
          "Operand for unary '~' must be an int or have an operator defined, but was ${operandValue?.runtimeType}.",
        );

      case '++': // Prefix increment (++x)
      case '--': // Prefix decrement (--x)
        // Check if AST node is assignable (SSimpleIdentifier or SPropertyAccess for now)
        if (operandNode is SSimpleIdentifier) {
          final operandValue = operandNode.accept<Object?>(this);
          final bridgedInstance = toBridgedInstance(operandValue);
          final assignOperand = bridgedInstance.$2
              ? bridgedInstance.$1!.nativeObject
              : operandValue;
          final variableName = operandNode.name;
          // We need the current value (already got it as assignOperand)
          final currentValue = assignOperand;

          if (currentValue is num) {
            final newValue = operatorType == '++'
                ? currentValue + 1
                : currentValue - 1;
            // Assign the new value back to the variable (lexical, late,
            // implicit `this`, or enclosing class/mixin static field/setter).
            _assignIdentifierValue(variableName, newValue);
            // Return the *new* value
            return newValue;
          } else if (operandValue is InterpretedInstance) {
            // Use custom + operator with literal 1
            final operatorMethod = operandValue.findOperator('+');
            if (operatorMethod != null) {
              try {
                // For ++x, we create appropriate operand and call x + operand
                final operand = _createIncrementOperand(
                  currentValue,
                  operatorType == '++',
                );
                // Note: For --, we could either call x + (-1) or x - 1
                // Let's use + with -1 for consistency
                final newValue = operatorMethod.bind(operandValue).call(this, [
                  operand,
                ], {});
                // Assign the new value back to the variable
                environment.assign(variableName, newValue);
                // Return the *new* value
                return newValue;
              } on ReturnException catch (e) {
                final newValue = e.value;
                // Assign the new value back to the variable
                environment.assign(variableName, newValue);
                // Return the *new* value
                return newValue;
              } catch (e) {
                throw RuntimeD4rtException(
                  "Error executing custom operator '+' for prefix '${operatorType == '++' ? '++' : '--'}': $e",
                );
              }
            } else {
              throw RuntimeD4rtException(
                "Cannot increment/decrement object of type '${operandValue.klass.name}': No operator '+' found.",
              );
            }
          } else {
            // Requires finding operator +/-, then assigning back.
            // Complex, skip for now.
            // Error uses original value type
            throw RuntimeD4rtException(
              "Operand for prefix '${operatorType == '++' ? '++' : '--'}' must be a number, but was ${operandValue?.runtimeType}. Extension support TBD.",
            );
          }
        } else if (operandNode is SPropertyAccess) {
          // Handle property access like obj.field++ or ++c?.f
          final targetValue = operandNode.target?.accept<Object?>(this);
          if (targetValue == null && _chainHasNullAwareSelector(operandNode)) {
            return null;
          }
          final propertyName = operandNode.propertyName!.name;

          if (targetValue is InterpretedInstance) {
            // Get current value via getter or field
            final currentValue = targetValue.get(propertyName, visitor: this);

            // Calculate new value
            Object? newValue;
            if (currentValue is num) {
              newValue = operatorType == '++'
                  ? currentValue + 1
                  : currentValue - 1;
            } else if (currentValue is InterpretedInstance) {
              // Use custom + operator with literal 1
              final operatorMethod = currentValue.findOperator('+');
              if (operatorMethod != null) {
                try {
                  // For ++x, we create a literal 1 and call x + 1
                  operatorType == '++' ? 1 : -1;
                  // Note: For --, we could either call x + (-1) or x - 1
                  // Let's use + with -1 for consistency
                  newValue = operatorMethod.bind(currentValue).call(this, [
                    operand,
                  ], {});
                } on ReturnException catch (e) {
                  newValue = e.value;
                } catch (e) {
                  throw RuntimeD4rtException(
                    "Error executing custom operator '+' for prefix '${operatorType == '++' ? '++' : '--'}': $e",
                  );
                }
              } else {
                throw RuntimeD4rtException(
                  "Cannot increment/decrement object of type '${currentValue.klass.name}': No operator '+' found.",
                );
              }
            } else {
              throw RuntimeD4rtException(
                "Cannot increment/decrement property '$propertyName' of type '${currentValue?.runtimeType}': Expected number or object with '+' operator.",
              );
            }

            // Set new value via setter or field
            final setter = targetValue.klass.findInstanceSetter(propertyName);
            if (setter != null) {
              setter.bind(targetValue).call(this, [newValue], {});
            } else {
              targetValue.set(propertyName, newValue, this);
            }

            // Return the *new* value for prefix operators
            return newValue;
          } else if (targetValue is ExtensionOverrideValue) {
            final getter = targetValue.member(propertyName);
            final currentValue = getter.call(
              this,
              [targetValue.receiver],
              const {},
              targetValue.typeArguments,
            );
            final setter = targetValue.extension.findSetter(propertyName);
            if (setter == null) {
              throw RuntimeD4rtException(
                "The extension '${targetValue.extensionName}' does not declare a setter '$propertyName'.",
              );
            }
            final newValue = computeCompoundValue(
              currentValue,
              1,
              operatorType == '++' ? '+=' : '-=',
              preferExtensionOp: _staticReturnTypePrefersExtensionOp(getter),
            );
            setter.call(
              this,
              [targetValue.receiver, newValue],
              const {},
              targetValue.typeArguments,
            );
            return newValue;
          } else if (targetValue is BoundSuper) {
            return _stepBoundSuperProperty(
              targetValue,
              propertyName,
              operatorType,
            ).$2;
          } else if (targetValue is InterpretedClass) {
            return _stepStaticProperty(
              targetValue,
              propertyName,
              operatorType,
            ).$2;
          } else {
            final stepped =
                _stepBridgedProperty(targetValue, propertyName, operatorType) ??
                _stepExtensionProperty(
                  targetValue,
                  propertyName,
                  operatorType,
                  operandNode.target,
                  operandNode,
                );
            if (stepped != null) return stepped.$2;
            throw RuntimeD4rtException(
              "Cannot increment/decrement property on non-instance object of type '${targetValue?.runtimeType}'.",
            );
          }
        } else if (operandNode is SPrefixedIdentifier) {
          // Handle prefixed identifier like obj.field++ (parsed as SPrefixedIdentifier)
          final targetValue = operandNode.prefix!.accept<Object?>(this);
          final propertyName = operandNode.identifier!.name;

          if (_extensionFactOf(operandNode) != null &&
              targetValue is! ExtensionOverrideValue) {
            final extStepped = _stepExtensionProperty(
              targetValue,
              propertyName,
              operatorType,
              operandNode.prefix,
              operandNode,
            );
            if (extStepped != null) return extStepped.$2;
          }

          if (targetValue is InterpretedInstance) {
            // Get current value via getter or field (or fall back to extension)
            final Object? currentValue;
            try {
              currentValue = targetValue.get(propertyName, visitor: this);
            } on RuntimeD4rtException {
              final extStepped = _stepExtensionProperty(
                targetValue,
                propertyName,
                operatorType,
                operandNode.prefix,
                operandNode,
              );
              if (extStepped != null) return extStepped.$2;
              rethrow;
            }

            // Calculate new value
            Object? newValue;
            if (currentValue is num) {
              newValue = operatorType == '++'
                  ? currentValue + 1
                  : currentValue - 1;
            } else if (currentValue is InterpretedInstance) {
              // Use custom + operator with literal 1
              final operatorMethod = currentValue.findOperator('+');
              if (operatorMethod != null) {
                try {
                  // For ++x, we create a literal 1 and call x + 1
                  operatorType == '++' ? 1 : -1;
                  // Note: For --, we could either call x + (-1) or x - 1
                  // Let's use + with -1 for consistency
                  newValue = operatorMethod.bind(currentValue).call(this, [
                    operand,
                  ], {});
                } on ReturnException catch (e) {
                  newValue = e.value;
                } catch (e) {
                  throw RuntimeD4rtException(
                    "Error executing custom operator '+' for prefix '${operatorType == '++' ? '++' : '--'}': $e",
                  );
                }
              } else {
                throw RuntimeD4rtException(
                  "Cannot increment/decrement object of type '${currentValue.klass.name}': No operator '+' found.",
                );
              }
            } else {
              throw RuntimeD4rtException(
                "Cannot increment/decrement property '$propertyName' of type '${currentValue?.runtimeType}': Expected number or object with '+' operator.",
              );
            }

            // Set new value via setter or field
            final setter = targetValue.klass.findInstanceSetter(propertyName);
            if (setter != null) {
              setter.bind(targetValue).call(this, [newValue], {});
            } else {
              targetValue.set(propertyName, newValue, this);
            }

            // Return the *new* value for prefix operators
            return newValue;
          } else if (targetValue is ExtensionOverrideValue) {
            final getter = targetValue.member(propertyName);
            final currentValue = getter.call(
              this,
              [targetValue.receiver],
              const {},
              targetValue.typeArguments,
            );
            final setter = targetValue.extension.findSetter(propertyName);
            if (setter == null) {
              throw RuntimeD4rtException(
                "The extension '${targetValue.extensionName}' does not declare a setter '$propertyName'.",
              );
            }
            final newValue = computeCompoundValue(
              currentValue,
              1,
              operatorType == '++' ? '+=' : '-=',
            );
            setter.call(
              this,
              [targetValue.receiver, newValue],
              const {},
              targetValue.typeArguments,
            );
            return newValue;
          } else if (targetValue is InterpretedExtension) {
            // Handle static field/getter increment/decrement on extension (prefix)
            final extension = targetValue;

            // Get current value via static getter or field
            Object? currentValue;
            final staticGetter = extension.findStaticGetter(propertyName);
            if (staticGetter != null) {
              currentValue = staticGetter.call(this, [], {});
            } else if (extension.staticFields.containsKey(propertyName)) {
              currentValue = extension.getStaticField(propertyName);
            } else {
              throw RuntimeD4rtException(
                "Extension '${extension.name}' has no static field or getter named '$propertyName'.",
              );
            }

            // Calculate new value
            Object? newValue;
            if (currentValue is num) {
              newValue = operatorType == '++'
                  ? currentValue + 1
                  : currentValue - 1;
            } else {
              throw RuntimeD4rtException(
                "Cannot increment/decrement static property '$propertyName' of type '${currentValue?.runtimeType}': Expected number.",
              );
            }

            // Set new value via static setter or field
            final staticSetter = extension.findStaticSetter(propertyName);
            if (staticSetter != null) {
              staticSetter.call(this, [newValue], {});
            } else if (extension.staticFields.containsKey(propertyName)) {
              extension.setStaticField(propertyName, newValue);
            } else {
              throw RuntimeD4rtException(
                "Extension '${extension.name}' has no static setter or field named '$propertyName'.",
              );
            }

            // Return the *new* value for prefix operators
            return newValue;
          } else if (targetValue is BoundSuper) {
            return _stepBoundSuperProperty(
              targetValue,
              propertyName,
              operatorType,
            ).$2;
          } else if (targetValue is InterpretedClass) {
            return _stepStaticProperty(
              targetValue,
              propertyName,
              operatorType,
            ).$2;
          } else {
            final stepped =
                _stepBridgedProperty(targetValue, propertyName, operatorType) ??
                _stepExtensionProperty(
                  targetValue,
                  propertyName,
                  operatorType,
                  operandNode.prefix,
                  operandNode,
                );
            if (stepped != null) return stepped.$2;
            throw RuntimeD4rtException(
              "Cannot increment/decrement property on non-instance object of type '${targetValue?.runtimeType}'.",
            );
          }
        } else if (operandNode is SIndexExpression) {
          // Handle index access like ++array[i] or ++c?[i]
          final targetValue = operandNode.target?.accept<Object?>(this);
          if (targetValue == null && _chainHasNullAwareSelector(operandNode)) {
            return null;
          }
          final indexValue = operandNode.index!.accept<Object?>(this);

          if (_extensionFactOf(operandNode) != null ||
              (targetValue is! List &&
                  targetValue is! Map &&
                  targetValue is! InterpretedInstance &&
                  targetValue is! BoundSuper)) {
            final extStepped = _stepExtensionIndex(
              targetValue,
              indexValue,
              operatorType,
              operandNode.target,
              operandNode,
            );
            if (extStepped != null) return extStepped.$2;
          }

          // Get current value via [] operator or direct access
          Object? currentValue;
          if (targetValue is List) {
            final index = indexValue as int;
            currentValue = targetValue[index];
          } else if (targetValue is Map) {
            currentValue = targetValue[indexValue];
          } else if (targetValue is InterpretedInstance) {
            // Use class operator [] if available
            final operatorMethod = targetValue.findOperator('[]');
            if (operatorMethod != null) {
              try {
                currentValue = operatorMethod.bind(targetValue).call(this, [
                  indexValue,
                ], {});
              } on ReturnException catch (e) {
                currentValue = e.value;
              } catch (e) {
                throw RuntimeD4rtException(
                  "Error executing class operator '[]' for prefix '${operatorType == '++' ? '++' : '--'}': $e",
                );
              }
            } else {
              throw RuntimeD4rtException(
                "Cannot read index for prefix increment/decrement on ${targetValue.klass.name}: No operator '[]' found.",
              );
            }
          } else if (targetValue is BoundSuper) {
            currentValue = _invokeSuperIndexGet(targetValue, indexValue);
          } else {
            throw RuntimeD4rtException(
              "Cannot apply prefix '${operatorType == '++' ? '++' : '--'}' to index of type '${targetValue?.runtimeType}'.",
            );
          }

          // Calculate new value
          Object? newValue;
          if (currentValue is num) {
            newValue = operatorType == '++'
                ? currentValue + 1
                : currentValue - 1;
          } else if (currentValue is InterpretedInstance) {
            // Use custom + operator with literal 1
            final operatorMethod = currentValue.findOperator('+');
            if (operatorMethod != null) {
              try {
                final operand = _createIncrementOperand(
                  currentValue,
                  operatorType == '++',
                );
                newValue = operatorMethod.bind(currentValue).call(this, [
                  operand,
                ], {});
              } on ReturnException catch (e) {
                newValue = e.value;
              } catch (e) {
                throw RuntimeD4rtException(
                  "Error executing custom operator '+' for prefix '${operatorType == '++' ? '++' : '--'}': $e",
                );
              }
            } else {
              throw RuntimeD4rtException(
                "Cannot increment/decrement object at index of type '${currentValue.klass.name}': No operator '+' found.",
              );
            }
          } else {
            throw RuntimeD4rtException(
              "Cannot increment/decrement value at index of type '${currentValue?.runtimeType}': Expected number or object with '+' operator.",
            );
          }

          // Set new value via []= operator or direct access
          if (targetValue is List) {
            final index = indexValue as int;
            targetValue[index] = newValue;
          } else if (targetValue is Map) {
            targetValue[indexValue] = newValue;
          } else if (targetValue is InterpretedInstance) {
            // Use class operator []= if available
            final operatorMethod = targetValue.findOperator('[]=');
            if (operatorMethod != null) {
              try {
                operatorMethod.bind(targetValue).call(this, [
                  indexValue,
                  newValue,
                ], {});
              } on ReturnException catch (_) {
                // []= should not return a value, but assignment expression returns assigned value
              } catch (e) {
                throw RuntimeD4rtException(
                  "Error executing class operator '[]=' for prefix '${operatorType == '++' ? '++' : '--'}': $e",
                );
              }
            } else {
              throw RuntimeD4rtException(
                "Cannot write index for prefix increment/decrement on ${targetValue.klass.name}: No operator '[]=' found.",
              );
            }
          } else if (targetValue is BoundSuper) {
            _invokeSuperIndexSet(targetValue, indexValue, newValue);
          }

          // Return the *new* value for prefix operators
          return newValue;
        } else {
          if (Logger.isDebug) {
            Logger.debug("Operand type: ${operandNode.runtimeType}");
          }
          throw RuntimeD4rtException(
            "Operand for prefix '${operatorType == '++' ? '++' : '--'}' must be an assignable variable, property, or index.",
          );
        }
      default:
        // Check for class operators first for any other unary operators
        final String operatorLexeme = node.operator;
        if (operandValue is InterpretedInstance) {
          final operatorMethod = operandValue.findOperator(operatorLexeme);
          if (operatorMethod != null) {
            if (Logger.isDebug) {
              Logger.debug(
                "[PrefixExpr] Found class operator '$operatorLexeme' on ${operandValue.klass.name}. Calling...",
              );
            }
            try {
              return operatorMethod.bind(operandValue).call(this, [], {});
            } on ReturnException catch (e) {
              return e.value;
            } catch (e) {
              throw RuntimeD4rtException(
                "Error executing class operator '$operatorLexeme': $e",
              );
            }
          }
        }

        // Check for extension operators if no class operator found
        try {
          final extensionOperator = environment.findExtensionMember(
            operandValue,
            operatorLexeme,
          );
          if (extensionOperator is ExtensionMemberCallable &&
              extensionOperator.isOperator) {
            if (Logger.isDebug) {
              Logger.debug(
                "[PrefixExpr] Found generic extension operator '$operatorLexeme' for type ${operandValue?.runtimeType}. Calling...",
              );
            }
            try {
              return extensionOperator.call(this, [operandValue], {});
            } on ReturnException catch (e) {
              return e.value;
            } catch (e) {
              throw RuntimeD4rtException(
                "Error executing extension operator '$operatorLexeme': $e",
              );
            }
          }
        } on RuntimeD4rtException {
          // Fall through if no generic extension op found
        }
        throw UnimplementedD4rtException(
          'Unary prefix operator not handled: ${node.operator} ($operatorType)',
        );
    }
  }

  @override
  Object? visitPostfixExpression(SPostfixExpression node) {
    final operatorType = node.operator;

    // Support for the non-null assertion operator (!)
    if (operatorType == '!') {
      final operandValue = node.operand!.accept<Object?>(this);
      if (operandValue == null) {
        // Real Dart raises TypeError here, the same type a failing cast raises.
        throw D4rtTypeError(
          "Null check operator used on a null value at ${node.toString()}",
        );
      }
      return operandValue;
    }

    // Check if operand is assignable (SSimpleIdentifier or SPropertyAccess)
    if (node.operand is SSimpleIdentifier) {
      final variableName = (node.operand as SSimpleIdentifier).name;
      Object? operandValue;
      InterpretedInstance? thisInstance;
      bool isInstanceField = false;

      // Non-throwing single-pass lexical + implicit-`this` lookup.
      final looked = environment.lookupForIdentifier(variableName);
      int fastFieldSlot = -1;
      if (identical(looked, Environment.kImplicitThisHit) ||
          identical(looked, Environment.kNotFound)) {
        final potentialThis = Environment.lastSeenThis;
        if (potentialThis is InterpretedInstance) {
          thisInstance = potentialThis;
          isInstanceField = true;
          final k = potentialThis.klass;
          final slot = k.fastFieldSlotOf(variableName);
          if (slot != null) {
            fastFieldSlot = slot;
            operandValue = potentialThis.fastGetSlot(k, slot);
          } else {
            try {
              operandValue = potentialThis.get(variableName, visitor: this);
            } on LateInitializationError {
              rethrow;
            } on RuntimeD4rtException {
              throw undefinedNameError(variableName);
            }
          }
        } else {
          throw undefinedNameError(variableName);
        }
      } else {
        operandValue = looked;
      }

      final LateVariable? lateOperand = operandValue is LateVariable
          ? operandValue
          : null;
      if (lateOperand != null) {
        operandValue = lateOperand.value;
      }

      final Object? currentValue;
      if (operandValue is num) {
        currentValue = operandValue;
      } else {
        final bridgedInstance = toBridgedInstance(operandValue);
        currentValue = bridgedInstance.$2
            ? bridgedInstance.$1!.nativeObject
            : operandValue;
      }

      if (currentValue is num) {
        final newValue = operatorType == '++'
            ? currentValue + 1
            : currentValue - 1;

        if (isInstanceField && thisInstance != null) {
          if (fastFieldSlot >= 0) {
            thisInstance.fastSetSlot(
              thisInstance.klass,
              fastFieldSlot,
              newValue,
            );
          } else {
            final setter = thisInstance.klass.findInstanceSetter(variableName);
            if (setter != null) {
              setter.bind(thisInstance).call(this, [newValue], {});
            } else {
              thisInstance.set(variableName, newValue, this);
            }
          }
        } else if (lateOperand != null) {
          lateOperand.assign(newValue);
        } else {
          _assignIdentifierValue(variableName, newValue);
        }

        return operandValue; // Return the original value
      } else if (operandValue is InterpretedInstance) {
        // Use custom + operator with literal 1
        final operatorMethod = operandValue.findOperator('+');
        if (operatorMethod != null) {
          try {
            // For x++, we create a literal 1 and call x + 1
            final operand = _createIncrementOperand(
              currentValue,
              operatorType == '++',
            );
            Object? newValue = operatorMethod.bind(operandValue).call(this, [
              operand,
            ], {});

            // Assign back to correct target (lexical or instance)
            if (isInstanceField && thisInstance != null) {
              final setter = thisInstance.klass.findInstanceSetter(
                variableName,
              );
              if (setter != null) {
                setter.bind(thisInstance).call(this, [newValue], {});
              } else {
                thisInstance.set(
                  variableName,
                  newValue,
                  this,
                ); // Assign to instance field
              }
            } else {
              environment.assign(
                variableName,
                newValue,
              ); // Assign to lexical variable
            }

            return operandValue; // Return the original value for postfix
          } on ReturnException catch (e) {
            final newValue = e.value;

            // Assign back to correct target (lexical or instance)
            if (isInstanceField && thisInstance != null) {
              final setter = thisInstance.klass.findInstanceSetter(
                variableName,
              );
              if (setter != null) {
                setter.bind(thisInstance).call(this, [newValue], {});
              } else {
                thisInstance.set(
                  variableName,
                  newValue,
                  this,
                ); // Assign to instance field
              }
            } else {
              environment.assign(
                variableName,
                newValue,
              ); // Assign to lexical variable
            }

            return operandValue; // Return the original value for postfix
          } catch (e) {
            throw RuntimeD4rtException(
              "Error executing custom operator '+' for postfix '${operatorType == '++' ? '++' : '--'}': $e",
            );
          }
        } else {
          throw RuntimeD4rtException(
            "Cannot increment/decrement object of type '${operandValue.klass.name}': No operator '+' found.",
          );
        }
      } else {
        throw RuntimeD4rtException(
          "Operand for postfix '${operatorType == '++' ? '++' : '--'}' must be a number, but was ${operandValue?.runtimeType}.",
        );
      }
    } else if (node.operand is SPropertyAccess) {
      // Handle property access like obj.field++ or c?.f++
      final propertyAccess = node.operand as SPropertyAccess;
      final targetValue = propertyAccess.target?.accept<Object?>(this);
      if (targetValue == null && _chainHasNullAwareSelector(propertyAccess)) {
        return null;
      }
      final propertyName = propertyAccess.propertyName!.name;

      if (targetValue is InterpretedInstance) {
        // Get current value via getter or field
        final currentValue = targetValue.get(propertyName, visitor: this);
        final originalValue = currentValue; // Save for return

        // Calculate new value
        Object? newValue;
        if (currentValue is num) {
          newValue = operatorType == '++' ? currentValue + 1 : currentValue - 1;
        } else if (currentValue is InterpretedInstance) {
          // Use custom + operator with literal 1
          final operatorMethod = currentValue.findOperator('+');
          if (operatorMethod != null) {
            try {
              // For x++, we create a literal 1 and call x + 1
              final operand = _createIncrementOperand(
                currentValue,
                operatorType == '++',
              );
              newValue = operatorMethod.bind(currentValue).call(this, [
                operand,
              ], {});
            } on ReturnException catch (e) {
              newValue = e.value;
            } catch (e) {
              throw RuntimeD4rtException(
                "Error executing custom operator '+' for postfix '${operatorType == '++' ? '++' : '--'}': $e",
              );
            }
          } else {
            throw RuntimeD4rtException(
              "Cannot increment/decrement object of type '${currentValue.klass.name}': No operator '+' found.",
            );
          }
        } else {
          throw RuntimeD4rtException(
            "Cannot increment/decrement property '$propertyName' of type '${currentValue?.runtimeType}': Expected number or object with '+' operator.",
          );
        }

        // Set new value via setter or field
        final setter = targetValue.klass.findInstanceSetter(propertyName);
        if (setter != null) {
          setter.bind(targetValue).call(this, [newValue], {});
        } else {
          targetValue.set(propertyName, newValue, this);
        }

        // Return the *original* value for postfix operators
        return originalValue;
      } else if (targetValue is ExtensionOverrideValue) {
        final getter = targetValue.member(propertyName);
        final originalValue = getter.call(
          this,
          [targetValue.receiver],
          const {},
          targetValue.typeArguments,
        );
        final setter = targetValue.extension.findSetter(propertyName);
        if (setter == null) {
          throw RuntimeD4rtException(
            "The extension '${targetValue.extensionName}' does not declare a setter '$propertyName'.",
          );
        }
        final newValue = computeCompoundValue(
          originalValue,
          1,
          operatorType == '++' ? '+=' : '-=',
          preferExtensionOp: _staticReturnTypePrefersExtensionOp(getter),
        );
        setter.call(
          this,
          [targetValue.receiver, newValue],
          const {},
          targetValue.typeArguments,
        );
        return originalValue;
      } else if (targetValue is BoundSuper) {
        return _stepBoundSuperProperty(
          targetValue,
          propertyName,
          operatorType,
        ).$1;
      } else if (targetValue is InterpretedClass) {
        return _stepStaticProperty(targetValue, propertyName, operatorType).$1;
      } else {
        final stepped =
            _stepBridgedProperty(targetValue, propertyName, operatorType) ??
            _stepExtensionProperty(
              targetValue,
              propertyName,
              operatorType,
              propertyAccess.target,
              propertyAccess,
            );
        if (stepped != null) return stepped.$1;
        throw RuntimeD4rtException(
          "Cannot increment/decrement property on non-instance object of type '${targetValue?.runtimeType}'.",
        );
      }
    } else if (node.operand is SPrefixedIdentifier) {
      // Handle prefixed identifier like obj.field++ (parsed as SPrefixedIdentifier)
      final prefixedIdentifier = node.operand as SPrefixedIdentifier;
      final targetValue = prefixedIdentifier.prefix!.accept<Object?>(this);
      final propertyName = prefixedIdentifier.identifier!.name;

      if (_extensionFactOf(prefixedIdentifier) != null &&
          targetValue is! ExtensionOverrideValue) {
        final extStepped = _stepExtensionProperty(
          targetValue,
          propertyName,
          operatorType,
          prefixedIdentifier.prefix,
          prefixedIdentifier,
        );
        if (extStepped != null) return extStepped.$1;
      }

      if (targetValue is InterpretedInstance) {
        // Get current value via getter or field (or fall back to extension)
        final Object? currentValue;
        try {
          currentValue = targetValue.get(propertyName, visitor: this);
        } on RuntimeD4rtException {
          final extStepped = _stepExtensionProperty(
            targetValue,
            propertyName,
            operatorType,
            prefixedIdentifier.prefix,
            prefixedIdentifier,
          );
          if (extStepped != null) return extStepped.$1;
          rethrow;
        }
        final originalValue = currentValue; // Save for return

        // Calculate new value
        Object? newValue;
        if (currentValue is num) {
          newValue = operatorType == '++' ? currentValue + 1 : currentValue - 1;
        } else if (currentValue is InterpretedInstance) {
          // Use custom + operator with literal 1
          final operatorMethod = currentValue.findOperator('+');
          if (operatorMethod != null) {
            try {
              // For x++, we create a literal 1 and call x + 1
              final operand = _createIncrementOperand(
                currentValue,
                operatorType == '++',
              );
              newValue = operatorMethod.bind(currentValue).call(this, [
                operand,
              ], {});
            } on ReturnException catch (e) {
              newValue = e.value;
            } catch (e) {
              throw RuntimeD4rtException(
                "Error executing custom operator '+' for postfix '${operatorType == '++' ? '++' : '--'}': $e",
              );
            }
          } else {
            throw RuntimeD4rtException(
              "Cannot increment/decrement object of type '${currentValue.klass.name}': No operator '+' found.",
            );
          }
        } else {
          throw RuntimeD4rtException(
            "Cannot increment/decrement property '$propertyName' of type '${currentValue?.runtimeType}': Expected number or object with '+' operator.",
          );
        }

        // Set new value via setter or field
        final setter = targetValue.klass.findInstanceSetter(propertyName);
        if (setter != null) {
          setter.bind(targetValue).call(this, [newValue], {});
        } else {
          targetValue.set(propertyName, newValue, this);
        }

        // Return the *original* value for postfix operators
        return originalValue;
      } else if (targetValue is ExtensionOverrideValue) {
        final getter = targetValue.member(propertyName);
        final originalValue = getter.call(
          this,
          [targetValue.receiver],
          const {},
          targetValue.typeArguments,
        );
        final setter = targetValue.extension.findSetter(propertyName);
        if (setter == null) {
          throw RuntimeD4rtException(
            "The extension '${targetValue.extensionName}' does not declare a setter '$propertyName'.",
          );
        }
        final newValue = computeCompoundValue(
          originalValue,
          1,
          operatorType == '++' ? '+=' : '-=',
        );
        setter.call(
          this,
          [targetValue.receiver, newValue],
          const {},
          targetValue.typeArguments,
        );
        return originalValue;
      } else if (targetValue is InterpretedExtension) {
        // Handle static field/getter increment/decrement on extension
        final extension = targetValue;

        // Get current value via static getter or field
        Object? currentValue;
        final staticGetter = extension.findStaticGetter(propertyName);
        if (staticGetter != null) {
          currentValue = staticGetter.call(this, [], {});
        } else if (extension.staticFields.containsKey(propertyName)) {
          currentValue = extension.getStaticField(propertyName);
        } else {
          throw RuntimeD4rtException(
            "Extension '${extension.name}' has no static field or getter named '$propertyName'.",
          );
        }

        final originalValue = currentValue; // Save for return

        // Calculate new value
        Object? newValue;
        if (currentValue is num) {
          newValue = operatorType == '++' ? currentValue + 1 : currentValue - 1;
        } else {
          throw RuntimeD4rtException(
            "Cannot increment/decrement static property '$propertyName' of type '${currentValue?.runtimeType}': Expected number.",
          );
        }

        // Set new value via static setter or field
        final staticSetter = extension.findStaticSetter(propertyName);
        if (staticSetter != null) {
          staticSetter.call(this, [newValue], {});
        } else if (extension.staticFields.containsKey(propertyName)) {
          extension.setStaticField(propertyName, newValue);
        } else {
          throw RuntimeD4rtException(
            "Extension '${extension.name}' has no static setter or field named '$propertyName'.",
          );
        }

        // Return the *original* value for postfix operators
        return originalValue;
      } else if (targetValue is BoundSuper) {
        return _stepBoundSuperProperty(
          targetValue,
          propertyName,
          operatorType,
        ).$1;
      } else if (targetValue is InterpretedClass) {
        return _stepStaticProperty(targetValue, propertyName, operatorType).$1;
      } else {
        final stepped =
            _stepBridgedProperty(targetValue, propertyName, operatorType) ??
            _stepExtensionProperty(
              targetValue,
              propertyName,
              operatorType,
              prefixedIdentifier.prefix,
              prefixedIdentifier,
            );
        if (stepped != null) return stepped.$1;
        throw RuntimeD4rtException(
          "Cannot increment/decrement property on non-instance object of type '${targetValue?.runtimeType}'.",
        );
      }
    } else if (node.operand is SIndexExpression) {
      // Handle index access like array[i]++ or c?[i]++
      final indexExpression = node.operand as SIndexExpression;
      final rawTargetValue = indexExpression.target?.accept<Object?>(this);
      final targetValue = rawTargetValue is BridgedInstance
          ? rawTargetValue.nativeObject
          : rawTargetValue;
      if (targetValue == null && _chainHasNullAwareSelector(indexExpression)) {
        return null;
      }
      final indexValue = indexExpression.index!.accept<Object?>(this);

      if (_extensionFactOf(indexExpression) != null ||
          (targetValue is! List &&
              targetValue is! Map &&
              targetValue is! InterpretedInstance &&
              targetValue is! BoundSuper)) {
        final extStepped = _stepExtensionIndex(
          targetValue,
          indexValue,
          operatorType,
          indexExpression.target,
          indexExpression,
        );
        if (extStepped != null) return extStepped.$1;
      }

      // Get current value via [] operator or direct access
      Object? currentValue;
      if (targetValue is List) {
        final index = indexValue as int;
        currentValue = targetValue[index];
      } else if (targetValue is Map) {
        currentValue = targetValue[indexValue];
      } else if (targetValue is InterpretedInstance) {
        // Use class operator [] if available
        final operatorMethod = targetValue.findOperator('[]');
        if (operatorMethod != null) {
          try {
            currentValue = operatorMethod.bind(targetValue).call(this, [
              indexValue,
            ], {});
          } on ReturnException catch (e) {
            currentValue = e.value;
          } catch (e) {
            throw RuntimeD4rtException(
              "Error executing class operator '[]' for postfix '${operatorType == '++' ? '++' : '--'}': $e",
            );
          }
        } else {
          throw RuntimeD4rtException(
            "Cannot read index for postfix increment/decrement on ${targetValue.klass.name}: No operator '[]' found.",
          );
        }
      } else if (targetValue is BoundSuper) {
        currentValue = _invokeSuperIndexGet(targetValue, indexValue);
      } else {
        throw RuntimeD4rtException(
          "Cannot apply postfix '${operatorType == '++' ? '++' : '--'}' to index of type '${targetValue?.runtimeType}'.",
        );
      }

      final originalValue = currentValue; // Save for return

      // Calculate new value
      Object? newValue;
      if (currentValue is num) {
        newValue = operatorType == '++' ? currentValue + 1 : currentValue - 1;
      } else if (currentValue is InterpretedInstance) {
        // Use custom + operator with literal 1
        final operatorMethod = currentValue.findOperator('+');
        if (operatorMethod != null) {
          try {
            final operand = _createIncrementOperand(
              currentValue,
              operatorType == '++',
            );
            newValue = operatorMethod.bind(currentValue).call(this, [
              operand,
            ], {});
          } on ReturnException catch (e) {
            newValue = e.value;
          } catch (e) {
            throw RuntimeD4rtException(
              "Error executing custom operator '+' for postfix '${operatorType == '++' ? '++' : '--'}': $e",
            );
          }
        } else {
          throw RuntimeD4rtException(
            "Cannot increment/decrement object at index of type '${currentValue.klass.name}': No operator '+' found.",
          );
        }
      } else {
        throw RuntimeD4rtException(
          "Cannot increment/decrement value at index of type '${currentValue?.runtimeType}': Expected number or object with '+' operator.",
        );
      }

      // Set new value via []= operator or direct access
      if (targetValue is List) {
        final index = indexValue as int;
        targetValue[index] = newValue;
      } else if (targetValue is Map) {
        targetValue[indexValue] = newValue;
      } else if (targetValue is InterpretedInstance) {
        // Use class operator []= if available
        final operatorMethod = targetValue.findOperator('[]=');
        if (operatorMethod != null) {
          try {
            operatorMethod.bind(targetValue).call(this, [
              indexValue,
              newValue,
            ], {});
          } on ReturnException catch (_) {
            // []= should not return a value, but assignment expression returns assigned value
          } catch (e) {
            throw RuntimeD4rtException(
              "Error executing class operator '[]=' for postfix '${operatorType == '++' ? '++' : '--'}': $e",
            );
          }
        } else {
          throw RuntimeD4rtException(
            "Cannot write index for postfix increment/decrement on ${targetValue.klass.name}: No operator '[]=' found.",
          );
        }
      } else if (targetValue is BoundSuper) {
        _invokeSuperIndexSet(targetValue, indexValue, newValue);
      }

      // Return the *original* value for postfix operators
      return originalValue;
    } else {
      throw RuntimeD4rtException(
        "Operand for postfix '${operatorType == '++' ? '++' : '--'}' must be an assignable variable or property.",
      );
    }
  }

  static final Map<String, String> _canonicalStrings = <String, String>{};

  static String canonicalString(String value) =>
      _canonicalStrings.putIfAbsent(value, () => value);

  // Handle String Interpolation: "Value is ${expr}"
  @override
  Object? visitStringInterpolation(SStringInterpolation node) {
    final buffer = StringBuffer();
    var allConst = true;
    for (final element in node.elements) {
      if (element is SInterpolationString) {
        buffer.write(element.value);
      } else if (element is SInterpolationExpression) {
        if (allConst &&
            !_isPureConstExpression(element.expression, inConstContext: true)) {
          allConst = false;
        }
        final value = element.expression!.accept<Object?>(this);
        // If the value is an async suspension, propagate it upward
        if (value is AsyncSuspensionRequest) {
          return value;
        }
        buffer.write(stringify(value)); // Use stringify helper
      } else {
        // Should not happen based on AST structure
        throw StateD4rtException(
          'Unknown interpolation element: ${element.runtimeType}',
        );
      }
    }
    final result = buffer.toString();
    if (_constContextDepth > 0 || allConst) {
      return canonicalString(result);
    }
    return result;
  }

  @override
  Object? visitSuperExpression(SSuperExpression node) {
    InterpretedClass? definingClass;
    final fnOwner = currentFunction?.ownerType;
    if (fnOwner is InterpretedClass) {
      definingClass = fnOwner;
    } else if (fnOwner == null) {
      final capturedOwner = environment.lookup(_kEnclosingSuperOwnerKey);
      if (capturedOwner is InterpretedClass) {
        definingClass = capturedOwner;
      }
    }

    if (definingClass == null) {
      if (currentFunction == null || currentFunction?.ownerType == null) {
        throw RuntimeD4rtException(
          "'super' can only be used within an instance method.",
        );
      }
      throw RuntimeD4rtException(
        "'super' used outside of a class context (found ${fnOwner.runtimeType}).",
      );
    }

    // Hot reload: resolve to the latest generation of the defining class and
    // its superclass so closures created in earlier generations see updated or
    // deleted superclass members.
    definingClass = definingClass.classCell?.current ?? definingClass;

    // Get the current 'this' instance first so mixin `super` resolution can
    // inspect the receiver's linearized class+mixin hierarchy.
    final InterpretedInstance thisInstance;
    try {
      final rawThis = environment.get('this');
      if (rawThis is InterpretedInstance) {
        thisInstance = rawThis;
      } else {
        throw RuntimeD4rtException(
          "Cannot find 'this' instance when using 'super'.",
        );
      }
    } on RuntimeD4rtException {
      throw RuntimeD4rtException(
        "Cannot find 'this' instance when using 'super'.",
      );
    }

    InterpretedClass? standardSuperclass = definingClass.superclass;
    if (standardSuperclass != null) {
      standardSuperclass =
          standardSuperclass.classCell?.current ?? standardSuperclass;
    }
    BridgedClass? bridgedSuperclass = definingClass.bridgedSuperclass;

    // Linearize the receiver's hierarchy (most-derived -> least-derived):
    // for `class C extends S with M, N`, this is `[C, N, M, S]`.
    // `super` inside `C` starts at `N`; inside `N` starts at `M`; inside `M`
    // starts at `S`.
    final hierarchy = _LexicalBoundSuper.linearizeHierarchy(thisInstance.klass);
    for (int i = 0; i < hierarchy.length; i++) {
      if (hierarchy[i].isSameClassAs(definingClass)) {
        if (i + 1 < hierarchy.length) {
          standardSuperclass = hierarchy[i + 1];
        } else if (bridgedSuperclass == null) {
          // If definingClass is a mixin at the end of the interpreted chain,
          // check if any class in the hierarchy carries a bridged superclass
          // or bridged mixin.
          for (final c in hierarchy) {
            if (c.bridgedSuperclass != null) {
              bridgedSuperclass = c.bridgedSuperclass;
              break;
            }
            if (c.bridgedMixins.isNotEmpty) {
              bridgedSuperclass = c.bridgedMixins.last;
              break;
            }
          }
        }
        break;
      }
    }

    if (standardSuperclass == null && definingClass.mixins.isNotEmpty) {
      final lastMixin = definingClass.mixins.last;
      standardSuperclass = lastMixin.classCell?.current ?? lastMixin;
    }

    // Step 3 (testlog 20260518-1449): when the class has neither a standard
    // nor a bridged superclass but DOES apply bridged mixins (e.g.
    // `class _Node with DiagnosticableTreeMixin`), Dart's mixin desugaring
    // produces an implicit super of `(Object with M1 with M2 ...)`. Treat
    // the most-derived bridged mixin (last in the `with` clause) as the
    // bridged superclass for super-call resolution so that scripts can
    // invoke the mixin's default implementation via `super.foo(...)`.
    if (standardSuperclass == null &&
        bridgedSuperclass == null &&
        definingClass.bridgedMixins.isNotEmpty) {
      bridgedSuperclass = definingClass.bridgedMixins.last;
    }

    if (standardSuperclass == null && bridgedSuperclass == null) {
      // Every Dart class/mixin implicitly extends Object, so `super` can still
      // access Object members (`toString`, `hashCode`, `runtimeType`, `==`).
      // `_LexicalBoundSuper.superLookupChain` yields `[]` when `definingClass`
      // is at the end of `thisInstance.klass`'s linearized hierarchy.
      return _LexicalBoundSuper(thisInstance, definingClass, definingClass);
    }

    if (standardSuperclass != null) {
      return _LexicalBoundSuper(
        thisInstance,
        definingClass,
        standardSuperclass,
      );
    }
    return BoundBridgedSuper(thisInstance, bridgedSuperclass!);
  }

  @override
  Object? visitLabeledStatement(SLabeledStatement node) {
    final labelNames = node.labels.map((l) => l.name.name).toSet();
    // A statement written `a: b: ...` may arrive as nested labelled
    // statements; the statement they wrap answers to every one of them.
    if (identical(node, _labelledStatement)) {
      labelNames.addAll(_labelledStatementLabels);
    }
    final previousStatement = _labelledStatement;
    final previousLabels = _labelledStatementLabels;
    _labelledStatement = node.statement;
    _labelledStatementLabels = labelNames;
    if (Logger.isDebug) {
      Logger.debug("[SLabeledStatement] Entering with labels: $labelNames");
    }

    exceptionControlFlowDepth++;
    try {
      return node.statement!.accept<Object?>(this);
    } on BreakException catch (e) {
      if (e.label != null && labelNames.contains(e.label)) {
        if (Logger.isDebug) {
          Logger.debug(
            "[SLabeledStatement] Consuming labeled break: '${e.label}'.",
          );
        }
        return null;
      }
      rethrow;
    } finally {
      exceptionControlFlowDepth--;
      if (Logger.isDebug) {
        Logger.debug("[SLabeledStatement] Exiting labels: $labelNames");
      }
      _labelledStatement = previousStatement;
      _labelledStatementLabels = previousLabels;
    }
  }

  @override
  Object? visitClassDeclaration(SClassDeclaration node) {
    final className = node.namePart.typeName.name;
    if (Logger.isDebug) {
      Logger.debug(
        "[Visitor.visitClassDeclaration] START for '$className' in env: ${environment.hashCode}",
      );
    }

    // Retrieve the placeholder class object created in Pass 1
    Object? placeholder = environment.get(className);
    if (placeholder == null || placeholder is! InterpretedClass) {
      // This should not happen if Pass 1 worked correctly
      throw StateD4rtException(
        "Placeholder for class '$className' not found or invalid during Pass 2.",
      );
    }
    InterpretedClass klass = placeholder;
    if (klass.constructors is FrozenNameMap &&
        (klass.constructors as FrozenNameMap).isFrozen) {
      final moduleUri = moduleContext.currentLibrary?.toString() ?? '';
      klass = InterpretedClass(
        className,
        null,
        environment,
        <SFieldDeclaration>[],
        FrozenNameMap<InterpretedFunction>(),
        FrozenNameMap<InterpretedFunction>(),
        FrozenNameMap<InterpretedFunction>(),
        FrozenNameMap<InterpretedFunction>(),
        FrozenNameMap<InterpretedFunction>(),
        FrozenNameMap<InterpretedFunction>(),
        <String, Object?>{},
        FrozenNameMap<InterpretedFunction>(),
        FrozenNameMap<InterpretedFunction>(),
        isAbstract: node.isAbstract || node.isSealed,
        isMixin: node.isMixin,
        interfaces: [],
        onClauseTypes: [],
        mixins: [],
        isFinal: node.isFinal,
        isInterface: node.isInterface,
        isBase: node.isBase,
        isSealed: node.isSealed,
      );
      klass.moduleUri = moduleUri;
      environment.define(className, klass);
    }
    if (Logger.isDebug) {
      Logger.debug(
        "[Visitor.visitClassDeclaration] Retrieved placeholder for '$className' (hash: ${klass.hashCode})",
      );
    }

    // SCE130 & wildcard `_` bounds: resolve any deferred/wildcard type
    // parameter bounds now that imports and type aliases are in scope.
    klass.declaringVisitor = this;
    klass.resolveDeferredTypeParameterBounds(
      node.namePart.typeParameters,
      environment,
    );

    // Resolve and populate relationships ON THE EXISTING klass object
    // Superclass lookup
    // InterpretedClass? superclass; // Keep this commented or remove
    if (node.extendsClause != null) {
      final superNode = node.extendsClause!.superclass!;
      final superclassName = superNode.importPrefix != null
          ? '${superNode.importPrefix!.name}.${superNode.name!.name}'
          : superNode.name!.name;
      if (Logger.isDebug) {
        Logger.debug(
          "[Visitor.visitClassDeclaration]   Trying to get superclass '$superclassName' from env: ${environment.hashCode}",
        );
      }
      Object? potentialSuperclass;
      try {
        potentialSuperclass = environment.get(superclassName);
      } on RuntimeD4rtException {
        throw RuntimeD4rtException(
          "Superclass '$superclassName' not found for class '$className'. Ensure it's defined.",
        );
      }

      if (potentialSuperclass is InterpretedClass) {
        // Standard Dart Superclass
        final superclass = potentialSuperclass;

        // Add checks for final and interface modifiers
        // Note: sealed and interface classes CAN be extended within the same library/file,
        // and in D4rt all interpreted code is considered the same library
        //
        // Same-library `final`, `interface`, and `sealed` classes can all be
        // extended in Dart 3; cross-library modifier checks are static.

        // Set the superclass and clear bridged superclass
        klass.superclass = superclass;
        klass.bridgedSuperclass = null;
        final superTypeArgs =
            node.extendsClause!.superclass!.typeArguments?.arguments;
        if (superTypeArgs != null && superTypeArgs.isNotEmpty) {
          (klass.directSuperTypeArgNodes ??= {})[superclass] = superTypeArgs;
        }
        if (Logger.isDebug) {
          Logger.debug(
            "[Visitor.visitClassDeclaration] Set standard superclass '$superclassName' for '$className'",
          );
        }
      } else if (potentialSuperclass is BridgedClass) {
        final bridgedSuperclass = potentialSuperclass;
        // No modifier checks needed for bridged classes (yet?)

        // Set the bridged superclass and clear standard superclass
        klass.bridgedSuperclass = bridgedSuperclass;
        klass.superclass = null;

        // Capture the reified type arguments from the extends clause so
        // proxy factories can pick the right typed variant (e.g.
        // `extends CustomClipper<RRect>` → pick the RRect proxy, not the
        // default Path one). See [InterpretedClass.bridgedSuperTypeArgNames].
        final superTypeArgs =
            node.extendsClause!.superclass!.typeArguments?.arguments;
        if (superTypeArgs != null && superTypeArgs.isNotEmpty) {
          klass.bridgedSuperTypeArgNames = superTypeArgs
              .map((arg) => arg is SNamedType ? (arg.name?.name ?? '') : '')
              .toList();
        }

        if (Logger.isDebug) {
          Logger.debug(
            "[Visitor.visitClassDeclaration] Set BRIDGED superclass '$superclassName' for '$className' (typeArgs=${klass.bridgedSuperTypeArgNames})",
          );
        }
      } else {
        throw RuntimeD4rtException(
          "Superclass '$superclassName' for class '$className' resolved to ${potentialSuperclass?.runtimeType}, which is not a class or bridged class.",
        );
      }
    }

    // Interface lookup
    if (node.implementsClause != null) {
      if (Logger.isDebug) {
        Logger.debug(
          "[Visitor.visitClassDeclaration] Processing 'implements' clause for '$className' in env: ${environment.hashCode}",
        );
      }
      for (final interfaceType in node.implementsClause!.interfaces) {
        final interfaceName = interfaceType.importPrefix != null
            ? '${interfaceType.importPrefix!.name}.${interfaceType.name!.name}'
            : interfaceType.name!.name;
        if (Logger.isDebug) {
          Logger.debug(
            "[Visitor.visitClassDeclaration]   Trying to get interface '$interfaceName' from env: ${environment.hashCode}",
          );
        }
        try {
          final potentialInterface = environment.get(interfaceName);
          if (potentialInterface is InterpretedClass) {
            // Same-library `base` / `sealed` / `final` implementations are
            // valid at runtime; cross-library modifier restrictions are
            // enforced statically by the analyzer.

            // Add to the interfaces list of the existing klass object
            klass.interfaces.add(potentialInterface);
            final ifaceTypeArgs = interfaceType.typeArguments?.arguments;
            if (ifaceTypeArgs != null && ifaceTypeArgs.isNotEmpty) {
              (klass.directSuperTypeArgNodes ??= {})[potentialInterface] =
                  ifaceTypeArgs;
            }
            if (Logger.isDebug) {
              Logger.debug(
                "[Visitor.visitClassDeclaration] Added interface '$interfaceName' for '$className'",
              );
            }
          } else if (potentialInterface is BridgedClass) {
            // Support for bridged interfaces like Comparable, Exception
            klass.bridgedInterfaces.add(potentialInterface);
            if (Logger.isDebug) {
              Logger.debug(
                "[Visitor.visitClassDeclaration] Added bridged interface '$interfaceName' for '$className'",
              );
            }
          } else {
            throw RuntimeD4rtException(
              "Class '$className' cannot implement non-class '$interfaceName' (${potentialInterface?.runtimeType}).",
            );
          }
        } on RuntimeD4rtException {
          throw RuntimeD4rtException(
            "Interface '$interfaceName' not found for class '$className'. Ensure it's defined.",
          );
        }
      }
    }

    // Mixin application lookup
    if (node.withClause != null) {
      if (Logger.isDebug) {
        Logger.debug(
          "[Visitor.visitClassDeclaration] Processing 'with' clause for '$className' in env: ${environment.hashCode}",
        );
      }
      for (final mixinType in node.withClause!.mixinTypes) {
        final mixinName = mixinType.importPrefix != null
            ? '${mixinType.importPrefix!.name}.${mixinType.name!.name}'
            : mixinType.name!.name;
        if (Logger.isDebug) {
          Logger.debug(
            "[Visitor.visitClassDeclaration]   Trying to get mixin '$mixinName' from env: ${environment.hashCode}",
          );
        }

        Object? mixin;
        try {
          mixin = environment.get(mixinName);
        } on RuntimeD4rtException {
          throw RuntimeD4rtException(
            "Mixin '$mixinName' not found during lookup for class '$className'. Ensure it's defined (as a mixin or class mixin).",
          );
        }

        if (mixin is InterpretedClass) {
          if (!mixin.isMixin && !_isPlainClassMixinApplication(mixin)) {
            throw RuntimeD4rtException(
              "Class '$mixinName' cannot be used as a mixin because it's not declared with 'mixin' or 'class mixin'.",
            );
          }

          // Add checks for base modifier only
          // Note: sealed classes CAN be mixed in within the same library/file
          if (mixin.isBase) {
            throw RuntimeD4rtException(
              "Class '$className' cannot mix in base class '$mixinName' outside of its library.",
            );
          }
          // sealed classes are allowed to be mixed in - they restrict external libraries only

          // Add to the mixins list of the existing klass object
          klass.mixins.add(mixin);
          final mixinTypeArgs = mixinType.typeArguments?.arguments;
          if (mixinTypeArgs != null && mixinTypeArgs.isNotEmpty) {
            (klass.directSuperTypeArgNodes ??= {})[mixin] = mixinTypeArgs;
          }
          if (Logger.isDebug) {
            Logger.debug(
              "[Visitor.visitClassDeclaration] Applied interpreted mixin '$mixinName' to '$className'",
            );
          }
        } else if (mixin is BridgedClass) {
          // Support for bridged classes as mixins
          if (!mixin.canBeUsedAsMixin) {
            throw RuntimeD4rtException(
              "Bridged class '$mixinName' cannot be used as a mixin. Set canBeUsedAsMixin=true when registering the bridge.",
            );
          }

          // Add to the bridged mixins list
          klass.bridgedMixins.add(mixin);
          if (Logger.isDebug) {
            Logger.debug(
              "[Visitor.visitClassDeclaration] Applied bridged mixin '$mixinName' to '$className'",
            );
          }
        } else {
          throw RuntimeD4rtException(
            "Identifier '$mixinName' resolved to ${mixin?.runtimeType}, which is not a class/mixin, for class '$className'.",
          );
        }
      }
    }

    // Populate members ON THE EXISTING klass object
    final staticInitEnv = environment; // Statics use the class definition env
    final originalVisitorEnv = environment; // Backup visitor env

    final moduleUri = moduleContext.currentLibrary?.toString() ?? '';

    if (Logger.isDebug) {
      Logger.debug(
        "[Visitor.visitClassDeclaration] Processing members for '$className' (hash: ${klass.hashCode})",
      );
    }

    InterpretedFunction stabilizeMethod(
      SMethodDeclaration member,
      String kind,
    ) {
      final function = InterpretedFunction.method(member, staticInitEnv, klass);
      final registry = declarationRegistry;
      if (registry == null) return function;
      return registry.stabilizeFunction(
        DeclarationKey(
          moduleUri,
          '${klass.name}#${member.name?.name ?? ''}',
          kind,
        ),
        function,
        home: staticInitEnv,
      );
    }

    final declaredAbstractMembers =
        <(String, SMethodDeclaration, InterpretedFunction)>[];

    for (final member in node.body.members) {
      if (member is SMethodDeclaration) {
        final methodName = member.name!.name;
        // Pass the ALREADY RETRIEVED klass object
        final function = stabilizeMethod(
          member,
          member.isGetter
              ? 'getter'
              : member.isSetter
              ? 'setter'
              : member.isOperator
              ? 'operator'
              : 'method',
        );

        if (member.isStatic) {
          if (member.isGetter) {
            klass.staticGetters[methodName] = function;
          } else if (member.isSetter) {
            klass.staticSetters[methodName] = function;
          } else {
            klass.staticMethods[methodName] = function;
          }
        } else if (!member.isAbstract) {
          if (member.isGetter) {
            klass.getters[methodName] = function;
          } else if (member.isSetter) {
            klass.setters[methodName] = function;
          } else if (member.isOperator) {
            // Add operator methods to the operators map
            final opKey =
                (methodName == '-' &&
                    (member.parameters?.parameters.isEmpty ?? true))
                ? 'unary-'
                : methodName;
            klass.operators[opKey] = function;
          } else {
            klass.methods[methodName] = function;
          }
        } else {
          // Abstract member: validate body immediately, then defer
          // concrete-class & shadowing checks until all members (including
          // noSuchMethod and fields) are collected.
          if (member.body is! SEmptyFunctionBody) {
            throw RuntimeD4rtException(
              "Abstract methods cannot have a body. Method '${klass.name}.$methodName'.",
            );
          }
          declaredAbstractMembers.add((methodName, member, function));
        }
      } else if (member is SConstructorDeclaration) {
        final freshConstructor = InterpretedFunction.constructor(
          member,
          staticInitEnv,
          klass,
        );
        final rawConstructorName = member.name?.name ?? '';
        final constructorName = rawConstructorName == 'new'
            ? ''
            : rawConstructorName;
        final registry = declarationRegistry;
        final function = registry == null
            ? freshConstructor
            : registry.stabilizeFunction(
                DeclarationKey(
                  moduleUri,
                  '${klass.name}#$constructorName',
                  'constructor',
                ),
                freshConstructor,
                home: staticInitEnv,
              );
        klass.constructors[constructorName] = function;
      } else if (member is SFieldDeclaration) {
        // Defer static field processing - collect them for later
        if (!member.isStatic) {
          klass.fieldDeclarations.add(member);
        }
      } else {
        throw StateD4rtException('Unknown member type: ${member.runtimeType}');
      }
    }

    // Validate and register abstract instance members now that all concrete
    // members (including noSuchMethod and instance fields) are known.
    final hasCustomNoSuchMethod = _hasConcreteNoSuchMethod(klass);
    for (final (methodName, member, function) in declaredAbstractMembers) {
      final kind = member.isGetter
          ? 'getter'
          : member.isSetter
          ? 'setter'
          : member.isOperator
          ? 'operator'
          : 'method';
      final hasConcrete = _hasConcreteMemberImplementation(
        klass,
        methodName,
        kind,
      );
      if (hasConcrete) {
        // An abstract re-declaration of a member already concretely provided
        // by Object, a superclass, a mixin, or a field only narrows the static
        // signature and has no runtime override effect. Do not overwrite/shadow
        // the concrete implementation in the member table.
        continue;
      }
      if (!klass.isAbstract && !hasCustomNoSuchMethod) {
        throw RuntimeD4rtException(
          "Abstract methods can only be declared in abstract classes. Method '${klass.name}.$methodName'.",
        );
      }
      if (member.isGetter) {
        klass.getters[methodName] = function;
      } else if (member.isSetter) {
        klass.setters[methodName] = function;
      } else if (member.isOperator) {
        if (klass.isAbstract) {
          final opKey =
              (methodName == '-' &&
                  (member.parameters?.parameters.isEmpty ?? true))
              ? 'unary-'
              : methodName;
          klass.operators[opKey] = function;
        }
      } else {
        klass.methods[methodName] = function;
      }
    }

    // TWO-PASS STATIC FIELD PROCESSING to handle sibling references (Bug-23)
    final registry = declarationRegistry;
    // Pass 1: Register all static field names with their stable storage cell.
    final staticFieldDecls = <SVariableDeclaration>[];
    final staticFieldMeta =
        <
          String,
          (
            bool isLate,
            bool isFinal,
            bool isConst,
            SAstNode? initializer,
            STypeAnnotation? declaredType,
          )
        >{};
    final staticFieldFlags = <String, String>{};
    // Statics whose cell predates this generation: only these get the
    // reload read-time type check (see VariableCell.installReadTypeCheck).
    final reloadedStaticFieldNames = <String>{};
    for (final member in node.body.members) {
      if (member is SFieldDeclaration && member.isStatic) {
        final isLate = member.fields!.isLate;
        final isFinal = member.fields!.isFinal;
        final isConst = member.fields!.isConst;
        for (final variable in member.fields!.variables) {
          final fieldName = variable.name!.name;
          staticFieldDecls.add(variable);
          staticFieldMeta[fieldName] = (
            isLate,
            isFinal,
            isConst,
            variable.initializer,
            member.fields!.type,
          );
          staticFieldFlags[fieldName] = '$isFinal|$isConst|$isLate';
          if (isConst) {
            klass.markStaticConstField(fieldName);
          }
          // Pre-register all static fields so they can reference each other.
          // With a registry the storage is a stable cell (Phase 3); without one
          // this keeps the legacy null pre-registration.
          if (registry == null) {
            klass.staticFields[fieldName] = null;
          } else {
            final key = DeclarationKey(
              moduleUri,
              '${klass.name}#$fieldName',
              'static',
            );
            if (registry.variableCellFor(key) != null) {
              reloadedStaticFieldNames.add(fieldName);
            }
            if (registry.variableCellFor(key) == null) {
              final initializerNode = variable.initializer;
              registry.registerVariable(
                key,
                VariableCell(
                  fieldName,
                  initializer: initializerNode == null
                      ? null
                      : () => initializerNode.accept<Object?>(this),
                  initializerNode: initializerNode,
                  isFinal: isFinal,
                  isConst: isConst,
                  isLate: isLate,
                  initialized: initializerNode == null && !isLate,
                ),
              );
            }
            klass.staticCells[fieldName] = registry.variableCellFor(key)!;
          }
        }
      }
    }

    // Pass 2: Evaluate all static field initializers (now all fields are known)
    // Create a child environment that can shadow with evaluated field values.
    //
    // Bug-43 / forward-class-reference FIX: evaluating `static const`
    // initializers can require other classes (and their constructors) that
    // appear later in source order. We support deferring this whole block
    // to after every class has been visited.
    // Statics that disappeared (or whose declaration flags changed) lose their
    // cell here; the ones that survived keep their state.
    registry?.retireMissingVariables(
      moduleUri,
      klass.name,
      'static',
      staticFieldFlags,
    );
    final staticFieldEvalEnv = Environment(enclosing: staticInitEnv);
    // Sibling access inside an initializer must see the authoritative storage,
    // so the eval env shares the cells rather than copying values.
    klass.staticCells.forEach((name, cell) {
      staticFieldEvalEnv.defineCell(name, cell);
    });
    // Unqualified names in a static initializer also resolve against the
    // class's own static methods and getters (Dart class scope). Member
    // tables live on the class object, not in any environment, so without
    // this `static final platform = _getPlatformStyle();` fails with
    // "Undefined variable". Shells match top-level function/getter behavior
    // elsewhere in the engine (methods are invoked at the call site).
    for (final entry in klass.staticMethods.entries) {
      if (!staticFieldEvalEnv.isDefinedLocally(entry.key)) {
        staticFieldEvalEnv.define(entry.key, entry.value);
      }
    }
    for (final entry in klass.staticGetters.entries) {
      if (!staticFieldEvalEnv.isDefinedLocally(entry.key)) {
        staticFieldEvalEnv.define(entry.key, entry.value);
      }
    }

    void evaluateStaticFields() {
      final savedEnvOnEntry = environment;
      try {
        environment = staticFieldEvalEnv;
        for (final variable in staticFieldDecls) {
          final fieldName = variable.name!.name;
          final (isLate, isFinal, isConst, initializer, declaredType) =
              staticFieldMeta[fieldName]!;
          final cell = klass.staticCells[fieldName];

          if (cell != null) {
            final readTypeCheck = reloadedStaticFieldNames.contains(fieldName)
                ? _makeReloadReadChecker(declaredType, savedEnvOnEntry)
                : null;
            // Phase 3: keep the stored value unless the initializer changed.
            if (isLate) {
              registry!.adoptLateInitializer(
                DeclarationKey(moduleUri, '${klass.name}#$fieldName', 'static'),
                () {
                  final savedEnv = environment;
                  try {
                    environment = staticFieldEvalEnv;
                    return initializer?.accept<Object?>(this);
                  } finally {
                    environment = savedEnv;
                  }
                },
                initializer,
                readTypeCheck: readTypeCheck,
              );
              continue;
            }
            final kept = registry!.adoptVariableInitializer(
              DeclarationKey(moduleUri, '${klass.name}#$fieldName', 'static'),
              () {
                final savedEnv = environment;
                if (isConst) _constContextDepth++;
                try {
                  environment = staticFieldEvalEnv;
                  return initializer?.accept<Object?>(this);
                } finally {
                  if (isConst) _constContextDepth--;
                  environment = savedEnv;
                }
              },
              initializer,
              readTypeCheck: readTypeCheck,
            );
            if (kept) continue;
            if (isConst) _constContextDepth++;
            Object? nextValue;
            try {
              nextValue = initializer?.accept<Object?>(this);
            } finally {
              if (isConst) _constContextDepth--;
            }
            registry.setVariableFromInitializer(
              DeclarationKey(moduleUri, '${klass.name}#$fieldName', 'static'),
              nextValue,
            );
            continue;
          }

          if (isLate) {
            // Handle late static field
            if (initializer != null) {
              // Late static field with lazy initializer
              final lateVar = LateVariable(fieldName, () {
                // Closure evaluates the initializer on first access.
                final savedEnv = environment;
                try {
                  environment = staticFieldEvalEnv;
                  return initializer.accept<Object?>(this);
                } finally {
                  environment = savedEnv;
                }
                },
                isFinal: isFinal,
                isField: true,
              );
              klass.staticFields[fieldName] = lateVar;
              // Also define in eval environment for sibling access
              staticFieldEvalEnv.define(fieldName, lateVar);
              if (Logger.isDebug) {
                Logger.debug(
                  "[ClassDecl] Defined late static field '$fieldName' with lazy initializer for class '${klass.name}'.",
                );
              }
            } else {
              // Late static field without initializer
              final lateVar = LateVariable(
                fieldName,
                null,
                isFinal: isFinal,
                isField: true,
              );
              klass.staticFields[fieldName] = lateVar;
              staticFieldEvalEnv.define(fieldName, lateVar);
              if (Logger.isDebug) {
                Logger.debug(
                  "[ClassDecl] Defined late static field '$fieldName' without initializer for class '${klass.name}'.",
                );
              }
            }
          } else {
            // Regular static field handling. Evaluation is eager, but a
            // throwing initializer must not fail class loading: Dart
            // initializes statics lazily on first use, so fall back to a
            // lazy thunk — exactly like `late` fields above and the
            // registry path, which also defers to first read — and let the
            // first access surface the original error.
            if (initializer != null) {
              Object? value;
              try {
                if (isConst) _constContextDepth++;
                try {
                  value = initializer.accept<Object?>(this);
                } finally {
                  if (isConst) _constContextDepth--;
                }
              } on StackOverflowError {
                rethrow;
              } catch (e) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[ClassDecl] Static initializer for '${klass.name}.$fieldName' "
                    'threw at declaration time ($e); deferring to first access.',
                  );
                }
                final lazy = LateVariable(fieldName, () {
                  final savedEnv = environment;
                  if (isConst) _constContextDepth++;
                  try {
                    environment = staticFieldEvalEnv;
                    return initializer.accept<Object?>(this);
                  } finally {
                    if (isConst) _constContextDepth--;
                    environment = savedEnv;
                  }
                }, isFinal: isFinal);
                klass.staticFields[fieldName] = lazy;
                staticFieldEvalEnv.define(fieldName, lazy);
                continue;
              }
              klass.staticFields[fieldName] = value;
              // Define the evaluated value in the environment so subsequent fields can access it
              staticFieldEvalEnv.define(fieldName, value);
            } else {
              klass.staticFields[fieldName] = null;
              staticFieldEvalEnv.define(fieldName, null);
            }
          }
        }
      } finally {
        environment = savedEnvOnEntry;
      }
    }

    if (deferStaticFieldInits) {
      if (Logger.isDebug) {
        Logger.debug(
          "[ClassDecl] Deferring static-field initialization for class '${klass.name}' until all classes are declared.",
        );
      }
      _pendingStaticInitializers.add(evaluateStaticFields);
      // Leave environment where the caller expects it (originalVisitorEnv).
      environment = originalVisitorEnv;
    } else {
      try {
        evaluateStaticFields();
      } finally {
        environment = originalVisitorEnv;
      }
    }

    if (Logger.isDebug) {
      Logger.debug(
        "[Visitor.visitClassDeclaration] Finished processing members for '$className'",
      );
    }

    // Final Checks (run on the populated klass object)
    // Check for unimplemented abstract members
    if (!klass.isAbstract && !hasCustomNoSuchMethod) {
      final inheritedAbstract = klass.getAbstractInheritedMembers(
        subclassModuleUri: klass.moduleUri,
      );
      // G-DOV-6/7 FIX: Use getAllConcreteMembers() to walk the full superclass chain
      // (not just this class + mixins), so grandparent concrete implementations are found.
      final concreteMembers = klass.getAllConcreteMembers();
      final fieldNames = klass
          .getInstanceFieldNames(); // Fields also satisfy abstract getters
      for (final abstractName in inheritedAbstract.keys) {
        if (klass.providesMember(abstractName, this)) continue;
        // Check if the abstract member is satisfied by a concrete method/getter/setter OR a field
        if (!concreteMembers.containsKey(abstractName) &&
            !fieldNames.contains(abstractName)) {
          final abstractMember = inheritedAbstract[abstractName]!;
          String memberType = "method";
          if (abstractMember.isGetter) memberType = "getter";
          if (abstractMember.isSetter) memberType = "setter";
          throw RuntimeD4rtException(
            "Missing concrete implementation for inherited abstract $memberType '$abstractName' in class '${klass.name}'.",
          );
        }
      }
    }

    // Check for unimplemented interface members. Like the inherited check
    // above, an instance field satisfies its implicit getter — and a
    // non-final field its setter — exactly as the VM accepts them. A field
    // never satisfies a method requirement. Private (`_`) requirements from
    // another library are skipped: they are invisible to this class, so Dart
    // does not require them (e.g. `SpanScanner implements LineScanner` need
    // not implement `LineScanner._adjustLineAndColumn`). Finally, an applied
    // SDK mixin natively provides its interface's concrete helpers (e.g.
    // `ListMixin.addAll`), so a member covered by such a mixin's contract
    // counts as implemented.
    if (!klass.isAbstract && !hasCustomNoSuchMethod) {
      final requiredInterfaceMembers = klass.getAllInterfaceMembers();
      final availableConcreteMembers = klass.getAllConcreteMembers();
      final fieldNames = klass.getInstanceFieldNames();
      final mutableFieldNames = klass.getInstanceMutableFieldNames();
      bool contractCovers(String contractName, String member, String kind) {
        if (contractName.isEmpty) return false;
        Object? contract;
        try {
          contract = environment.get(contractName);
        } on RuntimeD4rtException {
          return false;
        }
        if (contract is! BridgedClass) return false;
        switch (kind) {
          case 'getter':
            return contract.getters.containsKey(member);
          case 'setter':
            return contract.setters.containsKey(member);
          default:
            return contract.methods.containsKey(member);
        }
      }

      final bridgedMixins = klass.inheritedBridgedMixins;
      for (final requiredEntry in requiredInterfaceMembers.entries) {
        final requiredName = requiredEntry.key;
        final memberType = requiredEntry.value;
        // `Object` provides these concretely to every class, so Dart never
        // requires re-implementing them — even when an interface re-declares
        // one (e.g. `QueueList.toString`). Bridged superclasses/mixins also
        // provide their adapted members.
        if (_objectMembers.contains(requiredName) ||
            klass.providesMember(requiredName, this)) {
          continue;
        }
        // A private (`_`) member is part of the interface only for a class of
        // the same library (ghissues71).
        if (requiredName.startsWith('_') &&
            !klass.bindsInterfaceMember(requiredName)) {
          continue;
        }
        final satisfied =
            availableConcreteMembers.containsKey(requiredName) ||
            (memberType == 'getter' && fieldNames.contains(requiredName)) ||
            (memberType == 'setter' &&
                mutableFieldNames.contains(requiredName)) ||
            bridgedMixins.any(
              (mixin) =>
                  mixin.providesContract != null &&
                  contractCovers(
                    mixin.providesContract!,
                    requiredName,
                    memberType,
                  ),
            );
        if (!satisfied) {
          throw RuntimeD4rtException(
            "Missing concrete implementation for interface $memberType '$requiredName' in class '${klass.name}'.",
          );
        }
      }
    }
    // Perf T6: all function tables are fully populated; compact them into
    // their read-only form. staticFields is excluded (deferred init).
    klass.freezeMemberTables();

    // Phase 4: the class is fully wired — publish it as the current version of
    // this declaration. Instances created in earlier generations (and in this
    // one) now dispatch through it, so a hot reload's new members and edited
    // bodies are visible to objects that already exist.
    registry?.publishClass(klass);

    if (Logger.isDebug) {
      Logger.debug("[Visitor.visitClassDeclaration] END for '$className'");
    }
    // No need to define/assign klass in the environment here, it was done in Pass 1.
    return null; // Class declaration statement doesn't return a value
  }

  @override
  Object? visitAssertStatement(SAssertStatement node) {
    // Assertions are always enabled in this interpreter for now.
    final conditionValue = node.condition!.accept<Object?>(this);
    if (conditionValue is AsyncSuspensionRequest) {
      return conditionValue;
    }

    final bridgedInstance = toBridgedInstance(conditionValue);
    bool conditionResult;
    if (conditionValue is bool) {
      conditionResult = conditionValue;
    } else if (bridgedInstance.$2 && bridgedInstance.$1?.nativeObject is bool) {
      conditionResult = bridgedInstance.$1!.nativeObject as bool;
    } else {
      throw D4rtTypeError(
        "Assertion condition must be a boolean, but was ${conditionValue?.runtimeType}.",
      );
    }

    if (!conditionResult) {
      // Condition is false, evaluate the message and throw. The SDK's own
      // AssertionError is used rather than a d4rt one, because it is the rare
      // case where the SDK constructor DOES take the message — so `e.message`
      // returns the script's raw message object, as it would natively, instead
      // of a string we pre-formatted.
      Object? assertionMessage;
      if (node.message != null) {
        assertionMessage = node.message!.accept<Object?>(this);
        if (assertionMessage is AsyncSuspensionRequest) {
          return assertionMessage;
        }
      }
      throw _StatementAssertionError(assertionMessage);
    }

    return null; // Assert statements don't produce a value.
  }

  // Visit Mixin Declaration (Adjusted for Two-Pass)
  @override
  Object? visitMixinDeclaration(SMixinDeclaration node) {
    final mixinName = node.name!.name;
    if (Logger.isDebug) {
      Logger.debug(
        "[Visitor.visitMixinDeclaration] START for '$mixinName' in env: ${environment.hashCode}",
      );
    }

    // Retrieve the placeholder mixin object created in Pass 1
    Object? placeholder = environment.get(mixinName);
    if (placeholder == null ||
        placeholder is! InterpretedClass ||
        !placeholder.isMixin) {
      throw StateD4rtException(
        "Placeholder for mixin '$mixinName' not found or invalid during Pass 2.",
      );
    }
    final mixinClass = placeholder;
    if (Logger.isDebug) {
      Logger.debug(
        "[Visitor.visitMixinDeclaration] Retrieved placeholder for mixin '$mixinName' (hash: ${mixinClass.hashCode})",
      );
    }

    // Resolve 'on' clause constraints ON THE EXISTING mixinClass object
    if (node.onClause != null) {
      mixinClass.onClauseTypes.clear(); // Clear existing before populating
      for (final typeNode in node.onClause!.superclassConstraints) {
        final typeName = typeNode.name!.name;
        try {
          final potentialType = environment.get(typeName);
          if (potentialType is InterpretedClass ||
              potentialType is BridgedClass) {
            // RC-7b: Accept both InterpretedClass and BridgedClass as valid
            // on-clause constraints. Bridged types like State, ChangeNotifier
            // are BridgedClass instances resolved from the environment.
            mixinClass.onClauseTypes.add(potentialType as RuntimeType);
            if (Logger.isDebug) {
              Logger.debug(
                "[Visitor.visitMixinDeclaration] Added 'on' constraint '$typeName' for '$mixinName'",
              );
            }
          } else {
            throw RuntimeD4rtException(
              "Type '$typeName' in 'on' clause of mixin '$mixinName' is not a class (${potentialType?.runtimeType}).",
            );
          }
        } on RuntimeD4rtException {
          throw RuntimeD4rtException(
            "Type '$typeName' in 'on' clause of mixin '$mixinName' not found. Ensure it's defined.",
          );
        }
      }
    }

    // Cluster-18: Resolve 'implements' clause for mixins. Without this, an
    // interpreted mixin like
    //   mixin _TickerProviderShim on State<T> implements TickerProvider { ... }
    // never records TickerProvider as a bridged interface, so callers using
    // `vsync: this` (where `this` is a State that mixes in this shim) cannot
    // satisfy a TickerProvider parameter through interface-proxy resolution.
    if (node.implementsClause != null) {
      if (Logger.isDebug) {
        Logger.debug(
          "[Visitor.visitMixinDeclaration] Processing 'implements' clause for '$mixinName' in env: ${environment.hashCode}",
        );
      }
      for (final interfaceType in node.implementsClause!.interfaces) {
        final interfaceName = interfaceType.name!.name;
        try {
          final potentialInterface = environment.get(interfaceName);
          if (potentialInterface is InterpretedClass) {
            if (potentialInterface.isBase) {
              throw RuntimeD4rtException(
                "Mixin '$mixinName' cannot implement base class '$interfaceName' outside of its library.",
              );
            }
            mixinClass.interfaces.add(potentialInterface);
            final ifaceTypeArgs = interfaceType.typeArguments?.arguments;
            if (ifaceTypeArgs != null && ifaceTypeArgs.isNotEmpty) {
              (mixinClass.directSuperTypeArgNodes ??= {})[potentialInterface] =
                  ifaceTypeArgs;
            }
            if (Logger.isDebug) {
              Logger.debug(
                "[Visitor.visitMixinDeclaration] Added interface '$interfaceName' for '$mixinName'",
              );
            }
          } else if (potentialInterface is BridgedClass) {
            mixinClass.bridgedInterfaces.add(potentialInterface);
            if (Logger.isDebug) {
              Logger.debug(
                "[Visitor.visitMixinDeclaration] Added bridged interface '$interfaceName' for '$mixinName'",
              );
            }
          } else {
            throw RuntimeD4rtException(
              "Mixin '$mixinName' cannot implement non-class '$interfaceName' (${potentialInterface?.runtimeType}).",
            );
          }
        } on RuntimeD4rtException {
          throw RuntimeD4rtException(
            "Interface '$interfaceName' not found for mixin '$mixinName'. Ensure it's defined.",
          );
        }
      }
    }

    // Populate members ON THE EXISTING mixinClass object
    final declarationEnv =
        environment; // Members use the mixin's declaration env
    final originalVisitorEnv = environment;

    if (Logger.isDebug) {
      Logger.debug(
        "[Visitor.visitMixinDeclaration] Processing members for mixin '$mixinName' (hash: ${mixinClass.hashCode})",
      );
    }

    final mixinRegistry = declarationRegistry;
    try {
      environment = declarationEnv;
      final mixinModuleUri = moduleContext.currentLibrary?.toString() ?? '';
      for (final member in node.body.members) {
        if (member is SMethodDeclaration) {
          final methodName = member.name!.name;
          // Methods capture the GLOBAL environment via the mixinClass
          final freshMethod = InterpretedFunction.method(
            member,
            globalEnvironment,
            mixinClass,
          );
          final registry = declarationRegistry;
          final function = registry == null
              ? freshMethod
              : registry.stabilizeFunction(
                  DeclarationKey(
                    mixinModuleUri,
                    '$mixinName#$methodName',
                    member.isGetter
                        ? 'getter'
                        : member.isSetter
                        ? 'setter'
                        : member.isOperator
                        ? 'operator'
                        : 'method',
                  ),
                  freshMethod,
                  home: globalEnvironment,
                );
          if (member.isStatic) {
            // Static members belong to the mixin definition itself
            if (member.isGetter) {
              mixinClass.staticGetters[methodName] = function;
            } else if (member.isSetter) {
              mixinClass.staticSetters[methodName] = function;
            } else {
              mixinClass.staticMethods[methodName] = function;
            }
          } else {
            if (member.isGetter) {
              mixinClass.getters[methodName] = function;
            } else if (member.isSetter) {
              mixinClass.setters[methodName] = function;
            } else if (member.isOperator) {
              // Add operator methods to the operators map for mixins
              final opKey =
                  (methodName == '-' &&
                      (member.parameters?.parameters.isEmpty ?? true))
                  ? 'unary-'
                  : methodName;
              mixinClass.operators[opKey] = function;
            } else {
              mixinClass.methods[methodName] = function;
            }
          }
        } else if (member is SFieldDeclaration) {
          if (member.isStatic) {
            final fieldEnv = environment;
            for (final variable in member.fields!.variables) {
              final fieldName = variable.name!.name;
              final initializer = variable.initializer;
              if (initializer != null) {
                mixinClass.staticFields[fieldName] = LateVariable(
                  fieldName,
                  () {
                    final savedEnv = environment;
                    environment = fieldEnv;
                    try {
                      return initializer.accept<Object?>(this);
                    } finally {
                      environment = savedEnv;
                    }
                  },
                  isFinal: member.fields!.isFinal || member.fields!.isConst,
                );
              } else {
                mixinClass.staticFields[fieldName] = null;
              }
            }
          } else {
            mixinClass.fieldDeclarations.add(member);
          }
        } else if (member is SConstructorDeclaration) {
          throw RuntimeD4rtException(
            "Mixins cannot declare constructors ('$mixinName').",
          );
        }
      }
    } finally {
      environment = originalVisitorEnv;
    }

    // Perf T6: compact the mixin's function tables now that wiring is done.
    mixinClass.freezeMemberTables();
    // Phase 4: publish the wired mixin as the current class version.
    mixinRegistry?.publishClass(mixinClass);

    if (Logger.isDebug) {
      Logger.debug("[Visitor.visitMixinDeclaration] END for '$mixinName'");
    }
    return null; // Mixin declaration doesn't return a value
  }

  @override
  Object? visitEnumDeclaration(SEnumDeclaration node) {
    final enumName = node.namePart.typeName.name;
    final enumModuleUri = moduleContext.currentLibrary?.toString() ?? '';
    final registry = declarationRegistry;
    if (Logger.isDebug) {
      Logger.debug(
        "[Visitor.visitEnumDeclaration] START (Pass 2) for '$enumName'",
      );
    }

    // Retrieve the enum placeholder object created in Pass 1
    final enumObj = environment.get(enumName);
    if (enumObj == null || enumObj is! InterpretedEnum) {
      throw StateD4rtException(
        "Enum placeholder object for '$enumName' not found or invalid during Pass 2.",
      );
    }
    enumObj.declaringVisitor = this;

    // Process Mixin Application (similar to class mixin handling)
    if (node.withClause != null) {
      if (Logger.isDebug) {
        Logger.debug(
          "[Visitor.visitEnumDeclaration] Processing 'with' clause for '$enumName'",
        );
      }
      for (final mixinType in node.withClause!.mixinTypes) {
        final mixinName = mixinType.importPrefix != null
            ? '${mixinType.importPrefix!.name}.${mixinType.name!.name}'
            : mixinType.name!.name;
        if (Logger.isDebug) {
          Logger.debug(
            "[Visitor.visitEnumDeclaration]   Trying to get mixin '$mixinName'",
          );
        }

        Object? mixin;
        try {
          mixin = environment.get(mixinName);
        } on RuntimeD4rtException {
          throw RuntimeD4rtException(
            "Mixin '$mixinName' not found during lookup for enum '$enumName'. Ensure it's defined (as a mixin or class mixin).",
          );
        }

        if (mixin is InterpretedClass) {
          if (!mixin.isMixin && !_isPlainClassMixinApplication(mixin)) {
            throw RuntimeD4rtException(
              "Class '$mixinName' cannot be used as a mixin because it's not declared with 'mixin' or 'class mixin'.",
            );
          }

          // Add to the mixins list of the enum object
          enumObj.mixins.add(mixin);
          if (Logger.isDebug) {
            Logger.debug(
              "[Visitor.visitEnumDeclaration] Applied interpreted mixin '$mixinName' to '$enumName'",
            );
          }
        } else if (mixin is BridgedClass) {
          // Support for bridged classes as mixins
          if (!mixin.canBeUsedAsMixin) {
            throw RuntimeD4rtException(
              "Bridged class '$mixinName' cannot be used as a mixin. Set canBeUsedAsMixin=true when registering the bridge.",
            );
          }

          // Add to the bridged mixins list
          enumObj.bridgedMixins.add(mixin);
          if (Logger.isDebug) {
            Logger.debug(
              "[Visitor.visitEnumDeclaration] Applied bridged mixin '$mixinName' to '$enumName'",
            );
          }
        } else {
          throw RuntimeD4rtException(
            "Identifier '$mixinName' resolved to ${mixin?.runtimeType}, which is not a class/mixin, for enum '$enumName'.",
          );
        }
      }
    }

    // Interface lookup for enum implements clauses.
    if (node.implementsClause != null) {
      for (final interfaceType in node.implementsClause!.interfaces) {
        final bareName = interfaceType.name!.name;
        final qualifiedName = interfaceType.importPrefix != null
            ? '${interfaceType.importPrefix!.name}.$bareName'
            : bareName;
        final potentialInterface = environment.get(qualifiedName);
        if (potentialInterface is InterpretedClass) {
          enumObj.interfaces.add(potentialInterface);
        } else if (potentialInterface is BridgedClass) {
          enumObj.bridgedInterfaces.add(potentialInterface);
        } else if (potentialInterface is InterpretedEnum) {
          // Enums can implement other enums only as interface types.
          if (!enumObj.enumInterfaces.any(potentialInterface.isSameEnumAs)) {
            enumObj.enumInterfaces.add(potentialInterface);
          }
        } else {
          throw RuntimeD4rtException(
            "Interface '$bareName' not found for enum '$enumName'. Ensure it's defined.",
          );
        }
      }
    }

    // Process Members (Static and Instance)
    // Members defined in the enum body (methods, getters, fields, constructors)
    final originalVisitorEnv = environment; // Save original environment
    try {
      // Members are defined in the enum's declaration scope
      environment = enumObj.declarationEnvironment;
      for (final member in node.body.members) {
        if (member is SMethodDeclaration) {
          final methodName = member.name!.name;
          // Methods capture the enum's declaration environment implicitly
          final freshMethod = InterpretedFunction.method(
            member,
            environment,
            enumObj,
          );
          final registry = declarationRegistry;
          final function = registry == null
              ? freshMethod
              : registry.stabilizeFunction(
                  DeclarationKey(
                    enumModuleUri,
                    '$enumName#$methodName',
                    member.isGetter
                        ? 'getter'
                        : member.isSetter
                        ? 'setter'
                        : 'method',
                  ),
                  freshMethod,
                  home: environment,
                );

          if (member.isStatic) {
            if (member.isGetter) {
              enumObj.staticGetters[methodName] = function;
            } else if (member.isSetter) {
              enumObj.staticSetters[methodName] = function;
            } else {
              enumObj.staticMethods[methodName] = function;
            }
            if (Logger.isDebug) {
              Logger.debug(
                "[Visitor.visitEnumDeclaration]   Processed static method/getter/setter: $methodName",
              );
            }
          } else {
            if (member.isAbstract) {
              throw RuntimeD4rtException(
                "Enums cannot have abstract members ('$enumName.$methodName').",
              );
            }
            if (member.isGetter) {
              enumObj.getters[methodName] = function;
            } else if (member.isSetter) {
              enumObj.setters[methodName] = function;
            } else {
              enumObj.methods[methodName] = function;
            }
            if (Logger.isDebug) {
              Logger.debug(
                "[Visitor.visitEnumDeclaration]   Processed instance method/getter/setter: $methodName",
              );
            }
          }
        } else if (member is SConstructorDeclaration) {
          if (member.isFactory) {
            if (member.redirectedConstructor != null) {
              throw UnimplementedD4rtException(
                "Redirecting factory constructors in enums are not yet supported.",
              );
            }
            final factoryName = member.name?.name ?? '';
            final factoryFunc = InterpretedFunction.constructor(
              member,
              environment,
              enumObj,
            );
            enumObj.staticMethods[factoryName] = factoryFunc;
            continue;
          }
          if (member.redirectedConstructor != null) {
            throw UnimplementedD4rtException(
              "Redirecting constructors in enums are not yet supported.",
            );
          }
          // Check if it's the default unnamed constructor or a named one
          final constructorName = member.name?.name ?? '';
          // Constructors also capture the enum's declaration environment
          final freshConstructor = InterpretedFunction.constructor(
            member,
            environment,
            enumObj,
          );
          final registry = declarationRegistry;
          final function = registry == null
              ? freshConstructor
              : registry.stabilizeFunction(
                  DeclarationKey(
                    enumModuleUri,
                    '$enumName#$constructorName',
                    'constructor',
                  ),
                  freshConstructor,
                  home: environment,
                );

          enumObj.constructors[constructorName] = function;
          if (Logger.isDebug) {
            Logger.debug(
              "[Visitor.visitEnumDeclaration]   Processed constructor: ${constructorName.isEmpty ? enumName : '$enumName.$constructorName'}",
            );
          }
        } else if (member is SFieldDeclaration) {
          // Store field declarations for instance initialization
          // Only non-static fields are relevant for enum value instances
          if (!member.isStatic) {
            enumObj.fieldDeclarations.add(member);
            for (final variable in member.fields!.variables) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[Visitor.visitEnumDeclaration]   Stored instance field declaration: ${variable.name!.name}",
                );
              }
            }
          } else {
            // Evaluate static fields immediately
            for (final variable in member.fields!.variables) {
              final fieldName = variable.name!.name;
              final initializerNode = variable.initializer;
              final isLate = member.fields!.isLate;
              final isFinal = member.fields!.isFinal;
              final isConst = member.fields!.isConst;
              final key = DeclarationKey(
                enumModuleUri,
                '$enumName#$fieldName',
                'static',
              );
              final cell = registry?.variableCellFor(key);
              if (registry != null) {
                // Phase 3c: enum statics share the registry's storage cells, so
                // their values survive a reload unless the initializer changed.
                final active =
                    cell ??
                    VariableCell(
                      fieldName,
                      initializer: initializerNode == null
                          ? null
                          : () => initializerNode.accept<Object?>(this),
                      initializerNode: initializerNode,
                      isFinal: isFinal,
                      isConst: isConst,
                      isLate: isLate,
                      initialized: initializerNode == null && !isLate,
                    );
                if (cell == null) {
                  registry.registerVariable(key, active);
                } else {
                  final kept = registry.adoptVariableInitializer(
                    key,
                    () => initializerNode?.accept<Object?>(this),
                    initializerNode,
                  );
                  if (!kept) {
                    registry.setVariableFromInitializer(
                      key,
                      initializerNode?.accept<Object?>(this),
                    );
                  }
                }
                enumObj.staticCells[fieldName] = active;
              } else {
                Object? value;
                if (initializerNode != null) {
                  value = initializerNode.accept<Object?>(this);
                }
                enumObj.staticFields[fieldName] = value;
              }
              if (Logger.isDebug) {
                Logger.debug(
                  "[Visitor.visitEnumDeclaration]   Evaluated static field: $fieldName",
                );
              }
            }
          }
        } else {
          Logger.warn(
            "[Visitor.visitEnumDeclaration]   Ignoring unknown member type: ${member.runtimeType}",
          );
        }
      }
    } finally {
      environment = originalVisitorEnv; // Restore environment
    }

    // Perf T6: function tables are populated; freeze before value
    // instantiation (which only reads constructors). Skip when hot reload
    // is active so later generations can repopulate the enum in place.
    if (registry == null) {
      enumObj.freezeMemberTables();
    }

    // Instantiate Enum Values
    if (Logger.isDebug) {
      Logger.debug(
        "[Visitor.visitEnumDeclaration]   Instantiating enum values...",
      );
    }
    final enumConstants = node.body.constants;
    for (int i = 0; i < enumConstants.length; i++) {
      final constantDecl = enumConstants[i];
      final valueName = constantDecl.name!.name;

      if (enumObj.values.containsKey(valueName)) {
        Logger.warn(
          "[Visitor.visitEnumDeclaration] Enum value '$enumName.$valueName' already exists (should not happen).",
        );
        continue;
      }

      // Phase 3c: reuse the previous generation's value object when the enum's
      // constant list is unchanged, so a value captured before the reload keeps
      // its identity (and its field state) and still compares equal to the
      // enum's current `values` entry. A structural change to the constant list
      // retires these cells (see the enum shape reconciliation above), so a
      // reused value always has the same index.
      final valueKey = DeclarationKey(
        enumModuleUri,
        '$enumName#$valueName',
        'enum-value',
      );
      final preserved = registry?.variableCellFor(valueKey);
      if (preserved != null) {
        final previous = preserved.rawValue;
        if (previous is InterpretedEnumValue && previous.index == i) {
          final previousParent = previous.parentEnum;
          registry?.journalUndo(() => previous.rebindParent(previousParent));
          previous.rebindParent(enumObj);
          enumObj.values[valueName] = previous;
          continue;
        }
        registry!.retireVariable(valueKey);
      }

      // Create the runtime value instance (without initialized fields yet)
      final enumValueInstance = InterpretedEnumValue(enumObj, valueName, i);
      if (registry != null) {
        registry.registerVariable(
          valueKey,
          VariableCell(valueName, initialValue: enumValueInstance),
        );
      }

      // Initialize Instance Fields using Constructor
      final constructorInvocation = constantDecl.arguments;
      String constructorName = '';
      for (final meta in constantDecl.metadata) {
        final metaName = meta.name;
        if (metaName is SSimpleIdentifier &&
            metaName.name == '__dn_enum_ctor__' &&
            meta.constructorName != null) {
          constructorName = meta.constructorName!.name;
          break;
        }
      }
      final constructorFunc = enumObj.constructors[constructorName];

      if (constructorFunc == null && constructorInvocation != null) {
        throw RuntimeD4rtException(
          "Enum '$enumName' does not have a constructor named '$constructorName' required by constant '$valueName'.",
        );
      }
      if (constructorFunc == null &&
          enumObj.constructors.isNotEmpty &&
          enumObj.constructors.containsKey('')) {
        throw RuntimeD4rtException(
          "Enum '$enumName' has a default constructor but constant '$valueName' doesn't call it implicitly (requires explicit `()` if args are needed or constructor exists).",
        );
      }
      // If there are NO constructors defined at all, and no args are passed, it's okay.
      if (constructorFunc != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[Visitor.visitEnumDeclaration]     Calling constructor '${constructorName.isEmpty ? enumName : '$enumName.$constructorName'}' for value '$valueName'",
          );
        }
        // Evaluate arguments for the constructor call (empty when omitted, e.g. `e1,`)
        final (positionalArgs, namedArgs) = constructorInvocation != null
            ? _evaluateArguments(constructorInvocation)
            : (const <Object?>[], const <String, Object?>{});

        // Call the constructor function, binding `this` to the enumValueInstance.
        // The constructor's call method needs to handle field initialization.
        try {
          // Use the _prepareExecutionEnvironment helper? Or call directly?
          // Need to ensure constructor initializers (: this.field = arg) run.
          // Let's assume constructorFunc.call handles this when isInitializer is true.
          final boundConstructor = constructorFunc.bind(enumValueInstance);
          boundConstructor.call(this, positionalArgs, namedArgs);
          if (Logger.isDebug) {
            Logger.debug(
              "[Visitor.visitEnumDeclaration]     Constructor call finished for '$valueName'. Fields: $enumValueInstance",
            ); // Log instance directly for now
          }
        } on RuntimeD4rtException catch (e) {
          throw RuntimeD4rtException(
            "Error executing constructor for enum value '$enumName.$valueName': ${e.message}",
          );
        } catch (e) {
          throw RuntimeD4rtException(
            "Unexpected error executing constructor for enum value '$enumName.$valueName': $e",
          );
        }
      } else if (constructorFunc == null &&
          constructorInvocation == null &&
          enumObj.constructors.isNotEmpty) {
        // Has constructors, but none called and no default exists implicitly.
        throw RuntimeD4rtException(
          "Enum constant '$enumName.$valueName' must call a constructor if the enum defines any.",
        );
      } else {
        if (Logger.isDebug) {
          Logger.debug(
            "[Visitor.visitEnumDeclaration]     No constructor called for '$valueName' (enum has no explicit constructors or constant has no args).",
          );
        }
        // Initialize fields from declarations if no constructor called?
        // This might mirror class field initialization before constructor body.
        final fieldInitEnv = Environment(
          enclosing: enumObj.declarationEnvironment,
        );
        fieldInitEnv.define('this', enumValueInstance);
        final originalVisitorEnvForFields = environment;
        try {
          environment = fieldInitEnv;
          for (final fieldDecl in enumObj.fieldDeclarations) {
            for (final variable in fieldDecl.fields!.variables) {
              if (variable.initializer != null) {
                final fieldName = variable.name!.name;
                final value = variable.initializer!.accept<Object?>(this);
                enumValueInstance.setField(fieldName, value);
                if (Logger.isDebug) {
                  Logger.debug(
                    "[Visitor.visitEnumDeclaration]     Initialized instance field '$fieldName'=$value for '$valueName' (default init).",
                  );
                }
              }
            }
          }
        } finally {
          environment = originalVisitorEnvForFields;
        }
      }

      // Store the fully initialized instance in the enum object's map
      enumObj.values[valueName] = enumValueInstance;
      if (!enumObj.declarationEnvironment.isDefinedLocally(valueName)) {
        enumObj.declarationEnvironment.define(valueName, enumValueInstance);
      }
      if (Logger.isDebug) {
        Logger.debug(
          "[Visitor.visitEnumDeclaration]   Created and initialized instance for '$enumName.$valueName' with index $i",
        );
      }
    }

    // Pre-cache the values list
    try {
      enumObj.valuesList; // Access the getter to trigger cache creation
      if (Logger.isDebug) {
        Logger.debug(
          "[Visitor.visitEnumDeclaration]   Cached 'values' list for '$enumName'.",
        );
      }
    } catch (e) {
      // Log error if caching fails (shouldn't happen ideally)
      Logger.error(
        "[Visitor.visitEnumDeclaration] Failed to cache 'values' for '$enumName': $e",
      );
    }

    if (Logger.isDebug) {
      Logger.debug(
        "[Visitor.visitEnumDeclaration] END (Pass 2) for '$enumName'",
      );
    }
    return null; // Declaration doesn't return a value
  }

  /// Steps a static property (`Class.n++` / `++Class.n` / `--`) on an
  /// [InterpretedClass], returning `(oldValue, newValue)`.
  (Object?, Object?) _stepStaticProperty(
    InterpretedClass klass,
    String name,
    String operatorType,
  ) {
    final getter = klass.findStaticGetter(name);
    final Object? oldValue;
    if (getter != null) {
      oldValue = getter.call(this, [], {});
    } else if (klass.staticCells.containsKey(name) ||
        klass.staticFields.containsKey(name)) {
      oldValue = klass.getStaticField(name);
    } else {
      throw RuntimeD4rtException(
        "Class '${klass.name}' has no static field or getter named '$name'.",
      );
    }
    final newValue = computeCompoundValue(
      oldValue,
      1,
      operatorType == '++' ? '+=' : '-=',
    );
    final setter = klass.findStaticSetter(name);
    if (setter != null) {
      setter.call(this, [newValue], {});
    } else if (klass.staticCells.containsKey(name) ||
        klass.staticFields.containsKey(name)) {
      klass.setStaticField(name, newValue);
    } else {
      throw RuntimeD4rtException(
        "Class '${klass.name}' has no static setter or field named '$name'.",
      );
    }
    return (oldValue, newValue);
  }

  /// Steps a property (`obj.p++` / `++obj.p` / `--`) on a bridged native
  /// receiver (e.g. `Signal<int>.value++`), or returns `null` when [target] is
  /// not a bridged instance. Returns `(oldValue, newValue)`.
  (Object?, Object?)? _stepBridgedProperty(
    Object? target,
    String propertyName,
    String operatorType,
  ) {
    final (bridged, isBridged) = toBridgedInstance(target);
    if (!isBridged) return null;
    final bridgedClass = bridged!.bridgedClass;
    final getter = bridgedClass.findReachableGetterAdapter(propertyName, this);
    final setter = bridgedClass.findReachableSetterAdapter(propertyName, this);
    if (getter == null || setter == null) {
      return null;
    }
    final oldValue = getter(this, bridged.nativeObject);
    final newValue = computeCompoundValue(
      oldValue,
      1,
      operatorType == '++' ? '+=' : '-=',
    );
    D4.withActiveVisitor<void>(
      this,
      () => setter(this, bridged.nativeObject, newValue),
    );
    return (oldValue, newValue);
  }

  /// Returns true when [member]'s static return type is `Object` (which
  /// declares no arithmetic/bitwise operators), so compound operators on its
  /// result should check extensions before runtime-type built-in operators.
  bool _staticReturnTypePrefersExtensionOp(Callable? member) {
    if (member is InterpretedExtensionMethod) {
      final rt = member.declaration.returnType;
      if (rt is SNamedType && rt.name?.name == 'Object') return true;
    }
    return false;
  }

  /// Steps an extension property (`obj.p++` / `++obj.p` / `--`), returning
  /// `(oldValue, newValue)`, or `null` if no extension getter+setter applies.
  (Object?, Object?)? _stepExtensionProperty(
    Object? target,
    String propertyName,
    String operatorType,
    SExpression? targetExpr,
    SAstNode? accessNode,
  ) {
    _noteOperatorReceiver(target, targetExpr, accessNode);
    final getter = environment.findExtensionMember(target, propertyName);
    final setter = environment.findExtensionMember(
      target,
      propertyName,
      setter: true,
    );
    if (getter is! ExtensionMemberCallable ||
        setter is! ExtensionMemberCallable) {
      return null;
    }
    _noteOperatorReceiver(target, targetExpr, accessNode);
    final oldValue = getter.call(this, [target], const {});
    final newValue = computeCompoundValue(
      oldValue,
      1,
      operatorType == '++' ? '+=' : '-=',
      preferExtensionOp: _staticReturnTypePrefersExtensionOp(getter),
    );
    _noteOperatorReceiver(target, targetExpr, accessNode);
    setter.call(this, [target, newValue], const {});
    return (oldValue, newValue);
  }

  /// Steps an extension index (`a[i]++` / `++a[i]` / `--`), returning
  /// `(oldValue, newValue)`, or `null` if no extension `[]`+`[]=` applies.
  (Object?, Object?)? _stepExtensionIndex(
    Object? target,
    Object? indexValue,
    String operatorType,
    SExpression? targetExpr,
    SAstNode? accessNode,
  ) {
    _noteOperatorReceiver(target, targetExpr, accessNode);
    final readMember = environment.findExtensionMember(target, '[]');
    final writeMember = environment.findExtensionMember(target, '[]=');
    if (readMember is! ExtensionMemberCallable ||
        !readMember.isOperator ||
        writeMember is! ExtensionMemberCallable ||
        !writeMember.isOperator) {
      return null;
    }
    _noteOperatorReceiver(target, targetExpr, accessNode);
    final oldValue = readMember.call(this, [target, indexValue], const {});
    final newValue = computeCompoundValue(
      oldValue,
      1,
      operatorType == '++' ? '+=' : '-=',
      preferExtensionOp: _staticReturnTypePrefersExtensionOp(readMember),
    );
    _noteOperatorReceiver(target, targetExpr, accessNode);
    writeMember.call(this, [target, indexValue, newValue], const {});
    return (oldValue, newValue);
  }

  // Helper function to compute compound assignment values
  Object? computeCompoundValue(
    Object? currentValue,
    Object? rhsValue,
    String operatorType, {
    bool preferExtensionOp = false,
  }) {
    if (preferExtensionOp) {
      final opName = _mapCompoundToOperatorName(operatorType);
      if (opName != null) {
        final extOp = environment.findExtensionMember(currentValue, opName);
        if (extOp is ExtensionMemberCallable && extOp.isOperator) {
          try {
            return extOp.call(this, [currentValue, rhsValue], const {});
          } on ReturnException catch (e) {
            return e.value;
          }
        }
      }
    }

    // Unwrap BridgedInstance if necessary
    final bridgedInstance = toBridgedInstance(currentValue);
    final left = bridgedInstance.$2
        ? bridgedInstance.$1!.nativeObject
        : currentValue;
    final right = rhsValue;

    if (operatorType == '+=') {
      // Use unwrapped left/right for calculation
      if (left is num && right is num) {
        return left + right;
      } else if (left is String && right != null) {
        return left + stringify(right);
      } else if (left is List && right is List) {
        // For List += List, create a new list with both elements
        // This is how Dart's List + operator works
        return [...left, ...right];
      }
      // Fall through to extension check if standard types don't match
    } else if (operatorType == '-=') {
      // Use unwrapped left/right for calculation
      if (left is num && right is num) {
        return left - right;
      }
      // Fall through
    } else if (operatorType == '*=') {
      // Use unwrapped left/right for calculation
      if (left is num && right is num) {
        return left * right;
      }
      // Fall through
      // SCC30: these three carried their own copy of the zero-divisor guards,
      // which is how `x /= 0` came to throw while `x / 0` twenty lines away
      // returned Infinity — one operator disagreeing with itself depending on
      // which form was written. They now delegate to the SDK operators like
      // their binary counterparts, and for the same reason: the SDK's outcome
      // is the one a script expects and the only one it can catch.
    } else if (operatorType == '/=') {
      // Use unwrapped left/right for calculation
      if (left is num && right is num) {
        return left.toDouble() / right.toDouble();
      }
      // Fall through
    } else if (operatorType == '~/=') {
      // Use unwrapped left/right for calculation
      if (left is num && right is num) {
        return left ~/ right;
      }
      // Fall through
    } else if (operatorType == '%=') {
      // Use unwrapped left/right for calculation
      if (left is num && right is num) {
        return left % right;
      }
      // Fall through
    } else if (operatorType == '??=') {
      // Note: Uses original currentValue, not unwrapped 'left'
      if (currentValue == null) {
        return rhsValue; // If left is null, assign right
      } else {
        return currentValue; // If left is not null, keep left
      }
    } else if (operatorType == '&=') {
      // Bitwise AND assignment (&=). The bool arm mirrors the binary `&` case:
      // this is a separate dispatch site, so it needs its own bool handling
      // rather than inheriting it.
      if (left is int && right is int) {
        return left & right;
      } else if (left is bool && right is bool) {
        return left & right;
      } else if (left is BigInt && right is BigInt) {
        return left & right;
      }
      // Fall through to extension search
    } else if (operatorType == '|=') {
      // Bitwise OR assignment (|=)
      if (left is int && right is int) {
        return left | right;
      } else if (left is bool && right is bool) {
        return left | right;
      } else if (left is BigInt && right is BigInt) {
        return left | right;
      }
      // Fall through to extension search
    } else if (operatorType == '^=') {
      // Bitwise XOR assignment (^=)
      if (left is int && right is int) {
        return left ^ right;
      } else if (left is bool && right is bool) {
        return left ^ right;
      } else if (left is BigInt && right is BigInt) {
        return left ^ right;
      }
      // Fall through to extension search
    } else if (operatorType == '>>=') {
      // Right shift assignment (>>=)
      if (left is int && right is int) {
        return left >> right;
      } else if (left is BigInt && right is int) {
        return left >> right;
      }
      // Fall through to extension search
    } else if (operatorType == '<<=') {
      // Left shift assignment (<<=)
      if (left is int && right is int) {
        return left << right;
      } else if (left is BigInt && right is int) {
        return left << right;
      }
      // Fall through to extension search
    } else if (operatorType == '>>>=') {
      // Unsigned right shift assignment (>>>=)
      if (left is int && right is int) {
        return left >>> right;
      }
      // Note: BigInt doesn't support >>> operator
      // Fall through to extension search
    }

    if (Logger.isDebug) {
      Logger.debug(
        "[CompoundAssign] Standard op failed for $operatorType. Trying extension operator.",
      );
    }
    final String? operatorName = _mapCompoundToOperatorName(operatorType);

    // DFUB9: dispatch a compound-assignment operator declared on an extension
    // type (e.g. `c += 5` where c's type declares `operator +`). Uses the
    // wrapped instance (not the unwrapped representation) as the receiver.
    if (operatorName != null &&
        currentValue is InterpretedExtensionTypeInstance) {
      final operatorMethod = currentValue.extensionType.methods[operatorName];
      if (operatorMethod != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[CompoundAssign] Found extension-type operator '$operatorName' on ${currentValue.extensionType.name}. Calling...",
          );
        }
        try {
          return operatorMethod.bind(currentValue).call(this, [rhsValue], {});
        } on ReturnException catch (e) {
          return e.value;
        }
      }
    }

    if (operatorName != null && currentValue is InterpretedInstance) {
      final operatorMethod = currentValue.klass.findOperator(operatorName);
      if (operatorMethod != null) {
        try {
          return operatorMethod.bind(currentValue).call(this, [rhsValue], {});
        } on ReturnException catch (e) {
          return e.value;
        }
      }
    }

    if (operatorName != null) {
      try {
        final extensionOperator = environment.findExtensionMember(
          currentValue,
          operatorName,
        );

        if (extensionOperator is ExtensionMemberCallable &&
            extensionOperator.isOperator) {
          if (Logger.isDebug) {
            Logger.debug(
              "[CompoundAssign] Found extension operator '$operatorName' for type ${currentValue?.runtimeType}. Calling...",
            );
          }
          // Call the extension operator method
          // Args: receiver (currentValue), right-hand-side (rhsValue)
          final extensionPositionalArgs = [currentValue, rhsValue];
          try {
            return extensionOperator.call(this, extensionPositionalArgs, {});
          } on ReturnException catch (e) {
            return e.value; // Should not happen for operators, but handle
          } catch (e) {
            throw RuntimeD4rtException(
              "Error executing extension operator '$operatorName' for compound assignment: $e",
            );
          }
        }
        if (Logger.isDebug) {
          Logger.debug(
            "[CompoundAssign] No suitable extension operator '$operatorName' found for type ${currentValue?.runtimeType}.",
          );
        }
      } on RuntimeD4rtException catch (findError) {
        if (Logger.isDebug) {
          Logger.debug(
            "[CompoundAssign] No extension member '$operatorName' found for type ${currentValue?.runtimeType}. Error: ${findError.message}",
          );
        }
        // Fall through to the final unimplemented error
      }
    }

    if (currentValue is InterpretedInstance &&
        currentValue.klass.hasNonTrivialNoSuchMethod &&
        operatorName != null) {
      return currentValue.invokeNoSuchMethod(
        this,
        Invocation.method(canonicalSymbol(operatorName), [rhsValue]),
      );
    }

    throw UnimplementedD4rtException(
      'Compound assignment operator $operatorType not handled for types ${currentValue?.runtimeType} and ${rhsValue?.runtimeType}',
    );
  }

  // Map compound assignment token to operator method name
  String? _mapCompoundToOperatorName(String compoundOp) {
    switch (compoundOp) {
      case '+=':
        return '+';
      case '-=':
        return '-';
      case '*=':
        return '*';
      case '/=':
        return '/';
      case '%=':
        return '%';
      case '~/=':
        return '~/';
      case '&=':
        return '&';
      case '|=':
        return '|';
      case '^=':
        return '^';
      case '>>=':
        return '>>';
      case '<<=':
        return '<<';
      case '>>>=':
        return '>>>';
      // '??=' (??=) doesn't map to a binary operator method.
      default:
        return null;
    }
  }

  /// Strict applied-type check when the value's own type arguments are known
  /// (recorded written collection arguments, bridged constructor arguments, or
  /// homogeneous element inference). Returns null when they are not
  /// determinable, so the caller keeps its permissive fallback.
  bool? _strictAppliedTypeCheck(
    Object? expressionValue,
    RuntimeType base,
    List<SAstNode> typeArgNodes,
  ) {
    final valueType = environment.appliedRuntimeTypeOf(expressionValue);
    if (valueType == null) return null;
    final resolvedArgs = <RuntimeType>[];
    for (final node in typeArgNodes) {
      try {
        resolvedArgs.add(
          _resolveTypeAnnotationWithEnvironment(
            node,
            environment,
            preserveTypeArguments: true,
          ),
        );
      } catch (_) {
        return null;
      }
    }
    final target = AppliedRuntimeType(base, resolvedArgs);
    return valueType.isSubtypeOf(target, value: expressionValue);
  }

  /// Check if a List matches the expected generic type argument
  bool _checkGenericListType(List list, SAstNode elementTypeNode) {
    final written = writtenCollectionTypeArgumentsOf(list);
    if (written != null && written.length == 1) {
      try {
        final expected = _resolveTypeAnnotation(
          elementTypeNode,
          preserveTypeArguments: true,
        );
        return writtenTypeArgumentIsSubtype(written[0], expected);
      } catch (_) {
        // Fall through to the element-wise check.
      }
    }
    // If list is empty, we can't verify element types
    if (list.isEmpty) {
      return true; // Accept empty lists for any type
    }

    // Check each element
    for (final element in list) {
      if (!_checkValueMatchesType(element, elementTypeNode)) {
        return false;
      }
    }
    return true;
  }

  /// Check if a Map matches the expected generic type arguments
  bool _checkGenericMapType(
    Map map,
    SAstNode keyTypeNode,
    SAstNode valueTypeNode,
  ) {
    final written = writtenCollectionTypeArgumentsOf(map);
    if (written != null && written.length == 2) {
      try {
        final expectedKey = _resolveTypeAnnotation(
          keyTypeNode,
          preserveTypeArguments: true,
        );
        final expectedValue = _resolveTypeAnnotation(
          valueTypeNode,
          preserveTypeArguments: true,
        );
        return writtenTypeArgumentIsSubtype(written[0], expectedKey) &&
            writtenTypeArgumentIsSubtype(written[1], expectedValue);
      } catch (_) {
        // Fall through to the entry-wise check.
      }
    }
    // If map is empty, we can't verify key/value types
    if (map.isEmpty) {
      return true; // Accept empty maps for any type
    }

    // Check each key-value pair
    for (final entry in map.entries) {
      if (!_checkValueMatchesType(entry.key, keyTypeNode)) {
        return false;
      }
      if (!_checkValueMatchesType(entry.value, valueTypeNode)) {
        return false;
      }
    }
    return true;
  }

  /// Check if a value matches a type annotation
  bool _checkValueMatchesType(Object? value, SAstNode typeNode) {
    if (typeNode is! SNamedType) {
      // For now, only handle SNamedType
      return true;
    }

    final typeName = typeNode.name!.name;

    // Handle nullable types
    if (typeNode.isNullable && value == null) {
      return true; // null matches nullable types
    }

    // Check built-in types
    switch (typeName) {
      case 'int':
        return value is int;
      case 'double':
        return value is double;
      case 'num':
        return value is num;
      case 'String':
        return value is String;
      case 'bool':
        return value is bool;
      case 'List':
        if (value is! List) return false;
        // Check nested generic type if present
        if (typeNode.typeArguments != null &&
            typeNode.typeArguments!.arguments.isNotEmpty) {
          return _checkGenericListType(
            value,
            typeNode.typeArguments!.arguments[0],
          );
        }
        return true;
      case 'Map':
        if (value is! Map) return false;
        // Check nested generic types if present
        if (typeNode.typeArguments != null &&
            typeNode.typeArguments!.arguments.length >= 2) {
          return _checkGenericMapType(
            value,
            typeNode.typeArguments!.arguments[0],
            typeNode.typeArguments!.arguments[1],
          );
        }
        return true;
      case 'Type':
        return value is Type || value is RuntimeType;
      case 'Function':
        return value is Function || value is Callable;
      case 'dynamic':
        return true;
      case 'Object':
        return value != null;
      default:
        // For user-defined types, try to resolve from environment
        try {
          final targetType = environment.get(typeName);
          if (targetType is InterpretedClass) {
            return value is InterpretedInstance &&
                value.klass.isSubtypeOf(targetType);
          } else if (targetType is BridgedClass) {
            if (value is BridgedInstance) {
              return value.bridgedClass.isSubtypeOf(targetType);
            }
            if (value != null && targetType.isAssignable != null) {
              return targetType.isAssignable!(value);
            }
            return false;
          }
        } catch (_) {
          // If type not found, assume it matches (lenient approach)
          return true;
        }
        return true;
    }
  }

  @override
  dynamic visitIdentifier(SAstNode node) {
    final identName = (node as SSimpleIdentifier).name;
    final value = environment.get(identName);
    if (value == null) {
      // Log environment ID on failure
      if (Logger.isDebug) {
        Logger.debug(
          "[visitIdentifier] Failed to find '$identName' in env: ${environment.hashCode}",
        );
      }
      throw undefinedNameError(identName);
    }
    return value;
  }

  bool _isInCatchBlock = false;

  InternalInterpreterD4rtException? _originalCaughtInternalExceptionForRethrow;
  StackTrace? _originalCaughtStackTraceForRethrow;

  (bool, InternalInterpreterD4rtException?, StackTrace?) pushSyncCatchRethrow(
    InternalInterpreterD4rtException error,
    StackTrace? stackTrace,
  ) {
    final prev = (
      _isInCatchBlock,
      _originalCaughtInternalExceptionForRethrow,
      _originalCaughtStackTraceForRethrow,
    );
    _isInCatchBlock = true;
    _originalCaughtInternalExceptionForRethrow = error;
    _originalCaughtStackTraceForRethrow = stackTrace;
    return prev;
  }

  void popSyncCatchRethrow(
    (bool, InternalInterpreterD4rtException?, StackTrace?) prev,
  ) {
    _isInCatchBlock = prev.$1;
    _originalCaughtInternalExceptionForRethrow = prev.$2;
    _originalCaughtStackTraceForRethrow = prev.$3;
  }

  @override
  Object? visitTryStatement(STryStatement node) {
    exceptionControlFlowDepth++;
    try {
      return _visitTryStatementImpl(node);
    } finally {
      exceptionControlFlowDepth--;
    }
  }

  Object? _visitTryStatementImpl(STryStatement node) {
    // Store the internal exception if caught
    InternalInterpreterD4rtException? caughtInternalException;
    StackTrace? caughtStackTrace;

    Object? tryResult;
    Object? returnValue; // Store either the try result or the catch result

    // SCC12: a `return` / `break` / `continue` out of the try or a catch block is
    // held here rather than rethrown on the spot, so that the finally block still
    // runs before it leaves the statement. It used to rethrow immediately — with
    // a comment saying "the finally must execute" next to the line that ensured
    // it did not.
    Object? pendingControlFlow;

    final originalEnv = environment; // Save to restore after catch/finally

    try {
      // 1. Execute the try block
      if (Logger.isDebug) {
        Logger.debug("[STryStatement] Entering try block");
      }
      tryResult = node.body!.accept<Object?>(this);
      returnValue = tryResult; // Default value if no exception
      if (Logger.isDebug) {
        Logger.debug("[STryStatement] Try block completed normally");
      }
    } on ReturnException catch (e) {
      if (Logger.isDebug) {
        Logger.debug(
          "[STryStatement] Holding ReturnException from try block until the "
          "finally block has run.",
        );
      }
      pendingControlFlow = e;
    } on BreakException catch (e) {
      if (Logger.isDebug) {
        Logger.debug("[STryStatement] Holding BreakException from try block");
      }
      pendingControlFlow = e;
    } on ContinueException catch (e) {
      if (Logger.isDebug) {
        Logger.debug(
          "[STryStatement] Holding ContinueException from try block",
        );
      }
      pendingControlFlow = e;
    } on SyncGeneratorYieldSuspension {
      rethrow;
    } on InternalInterpreterD4rtException catch (e, s) {
      // Catch ONLY the exceptions already encapsulated (coming from a 'throw')
      if (Logger.isDebug) {
        Logger.debug(
          "[STryStatement] Caught internal exception in try block: ${e.originalThrownValue}",
        );
      }
      caughtInternalException = e; // Store the internal exception
      caughtStackTrace = s;
      returnValue = null; // No normal try result
    } catch (userException, userStack) {
      // Catch any other exception (potentially native)
      if (Logger.isDebug) {
        Logger.debug(
          "[STryStatement] Caught unexpected non-InternalInterpreterException in TRY: $userException",
        );
      }
      // OPEN B.5: a bridged adapter that threw a native/user exception wraps it
      // in a RuntimeError carrying the original object. Recover the original so
      // `on <NativeType>` / bare `catch` dispatch matches the real exception
      // type rather than the RuntimeError wrapper.
      final thrownValue =
          (userException is RuntimeD4rtException &&
              userException.originalException != null)
          ? userException.originalException
          : userException;
      // Encapsulate the user/native exception in our internal type
      caughtInternalException = InternalInterpreterD4rtException(thrownValue);
      // SCC11: recovering the value without the trace left `catch (e, st)`
      // reporting the *wrap site* inside the interpreter. That reads as an
      // interpreter bug in any script that prints a trace, and it makes
      // `Error.throwWithStackTrace` — whose entire purpose is carrying an
      // earlier trace — indistinguishable from a plain `throw`.
      caughtStackTrace =
          (userException is RuntimeD4rtException
              ? userException.originalStackTrace
              : null) ??
          userStack;
      returnValue = null;
    }

    // 2. Execute the catch blocks (if an internal exception was raised AND stored)
    if (caughtInternalException != null) {
      // Use the ORIGINAL value from the internal exception for checks
      final originalThrownValue = caughtInternalException.originalThrownValue;

      // Diagnostics only. A bridged error constructed in script code
      // (`throw StateError('x')`) arrives as a `BridgedInstance`, and the
      // native type behind the wrapper is what makes a log line readable.
      // MATCHING no longer uses this view: SCC20 hands the wrapper itself to
      // [_valueHasType], whose bridged path consults the wrapper's own
      // `bridgedClass` before falling back to the native object — strictly more
      // precise than unwrapping up front, which is what SC5 had to do when the
      // matching code here was a hand-written switch.
      final thrownValueNativeView = originalThrownValue is BridgedInstance
          ? originalThrownValue.nativeObject
          : originalThrownValue;

      if (Logger.isDebug) {
        Logger.debug(
          "[STryStatement] Looking for catch clauses for thrown value: ${stringify(originalThrownValue)} (type: ${thrownValueNativeView?.runtimeType})",
        );
      }

      // SCC31: an undefined name is a defect in the program text, not a runtime
      // condition, so no clause may claim it — not `on Object`, not a bare
      // `catch (e)`. Real Dart rejects such a program at compile time, where no
      // handler exists to run; the nearest honest equivalent for an interpreter
      // that has already started executing is an error that unwinds past every
      // handler to the host. Skipping the loop rather than short-circuiting the
      // whole block is deliberate: `caughtInternalException` stays non-null, so
      // the finally block below still runs and the error still rethrows.
      final isUnhandleable = originalThrownValue is UndefinedNameD4rtException;

      for (final clause
          in isUnhandleable ? const <SCatchClause>[] : node.catchClauses) {
        bool typeMatch = false;
        String? targetCatchTypeName;

        // Type check (on Type)
        if (clause.exceptionType == null) {
          // No 'on Type' clause, matches anything
          typeMatch = true;
          if (Logger.isDebug) {
            Logger.debug("[STryStatement] Catch clause matches any type.");
          }
        } else {
          final typeNode = clause.exceptionType!;
          targetCatchTypeName = typeNode is SNamedType
              ? typeNode.name!.name
              : '$typeNode';

          // SCC20: `on T` asks exactly the question `x is T` asks, so it asks
          // it through the same predicate. This used to be a flat switch over
          // sixteen hardcoded type names plus a bridge-identity probe — a
          // SMALLER predicate than [_valueHasType], not a copy of it — and the
          // difference was measurable from a script: `on Exception` missed a
          // script class that implements `Exception`, `on List<int>` caught a
          // `List<String>` because the type arguments were discarded,
          // `on Box<int>` caught a `Box<String>` for the same reason,
          // `on int Function(int)` was rejected as an "unsupported type node",
          // and a prefixed `on c.HashSet` never resolved. The two trees had
          // also drifted apart on the prefixed case, because SCB7's fix had to
          // be placed differently in each; one predicate re-converges them.
          //
          // The WRAPPER is passed, not the unwrapped native view: the shared
          // predicate does its own unwrapping where the host `is` operator
          // needs it, and its bridged path prefers the wrapper's own bridge.
          try {
            typeMatch = _valueHasType(typeNode, originalThrownValue);
          } on InternalInterpreterD4rtException catch (e) {
            // The one thing a catch clause needs that `is` does not: an
            // unresolvable `on T` must MISS, not throw. [_valueHasType] reports
            // a failed type lookup by throwing, and letting that escape here
            // would replace the exception being dispatched with a lookup
            // failure and lose the original — so a resolution failure is read
            // as "this clause does not match", which is what the old
            // warn-and-continue path did.
            Logger.warn(
              "[STryStatement] Could not resolve catch clause type '$targetCatchTypeName': ${e.originalThrownValue}",
            );
            typeMatch = false;
          } on UnimplementedD4rtException catch (e) {
            Logger.warn(
              "[STryStatement] Unsupported catch clause type node ${typeNode.runtimeType}: ${e.message}",
            );
            typeMatch = false;
          }
        }

        if (typeMatch) {
          if (Logger.isDebug) {
            Logger.debug(
              "[STryStatement] Found matching catch clause${targetCatchTypeName != null ? ' for type $targetCatchTypeName' : ''}.",
            );
          }
          final exceptionParameterName = clause.exceptionParameter?.name;
          final stackTraceParameterName = clause.stackTraceParameter?.name;

          // Create an environment for the catch block
          environment = originalEnv; // Restore the environment before creating the catch environment
          final catchEnv = Environment(enclosing: environment);
          if (exceptionParameterName != null && exceptionParameterName != '_') {
            // Define with the ORIGINAL thrown value
            catchEnv.define(exceptionParameterName, originalThrownValue);
            if (Logger.isDebug) {
              Logger.debug(
                "[STryStatement] Defined exception var '$exceptionParameterName' with original value: ${stringify(originalThrownValue)}",
              );
            }
          }
          if (stackTraceParameterName != null &&
              stackTraceParameterName != '_') {
            // Bind the real trace object: `catch (e, s)` gives `s` the
            // static type StackTrace on the VM, and guest code forwards it
            // to StackTrace-typed parameters (completer.completeError,
            // DioException(stackTrace:), Error.throwWithStackTrace). A
            // stringified trace breaks those call sites with a cast error.
            catchEnv.define(
              stackTraceParameterName,
              caughtStackTrace ?? StackTrace.empty,
            );
            if (Logger.isDebug) {
              Logger.debug(
                "[STryStatement] Defined stacktrace var '$stackTraceParameterName'.",
              ); // Don't print full trace here
            }
          }

          // Execute the catch block in its environment, preserving outer catch
          // state so nested try/catch does not clobber an enclosing `rethrow`.
          environment = catchEnv;
          final previousIsInCatchBlock = _isInCatchBlock;
          final previousOriginalCaughtForRethrow =
              _originalCaughtInternalExceptionForRethrow;
          final previousOriginalStackTraceForRethrow =
              _originalCaughtStackTraceForRethrow;
          _isInCatchBlock = true;
          _originalCaughtInternalExceptionForRethrow = caughtInternalException; // Store the internal exception for potential rethrow
          _originalCaughtStackTraceForRethrow = caughtStackTrace;
          //
          try {
            if (Logger.isDebug) {
              Logger.debug("[STryStatement] Entering catch block body");
            }
            returnValue = clause.body!.accept<Object?>(this);
            if (Logger.isDebug) {
              Logger.debug("[STryStatement] Catch block completed normally");
            }
            // The exception is handled, clear caughtInternalException to not rethrow it after finally
            caughtInternalException = null;
          } on ReturnException catch (e) {
            // SCC12: held, not rethrown. The finally block has to run on the way
            // out of a `return` in a catch clause, exactly as it does on the way
            // out of one in the try body.
            if (Logger.isDebug) {
              Logger.debug(
                "[STryStatement] Holding ReturnException from CATCH block until "
                "the finally block has run.",
              );
            }
            caughtInternalException = null; // The catch handled the exception.
            pendingControlFlow = e;
          } on BreakException catch (e) {
            caughtInternalException = null;
            pendingControlFlow = e;
          } on ContinueException catch (e) {
            caughtInternalException = null;
            pendingControlFlow = e;
          } on SyncGeneratorYieldSuspension {
            rethrow;
          } on InternalInterpreterD4rtException catch (
            catchInternalError,
            catchStack
          ) {
            if (identical(
              catchInternalError,
              _originalCaughtInternalExceptionForRethrow,
            )) {
              // This is the exception rethrown by 'rethrow'. Save it so the
              // finally block still executes before it propagates outward.
              if (Logger.isDebug) {
                Logger.debug(
                  "[STryStatement] Identified rethrown exception. Deferring until after finally.",
                );
              }
              caughtInternalException = catchInternalError;
              caughtStackTrace = _originalCaughtStackTraceForRethrow ?? catchStack;
              returnValue = null;
            } else {
              // This is a NEW internal exception coming from the catch body.
              if (Logger.isDebug) {
                Logger.debug(
                  "[STryStatement] Caught NEW internal exception in CATCH block: ${catchInternalError.originalThrownValue}",
                );
              }
              caughtInternalException = catchInternalError; // The new internal exception replaces the old one
              caughtStackTrace = catchStack; // Update stack trace too
              // The new exception is NOT handled by this try/catch
              returnValue = null;
            }
          } catch (nativeError, nativeStack) {
            // Catch other unexpected errors from catch block
            if (Logger.isDebug) {
              Logger.debug(
                "[STryStatement] Caught unexpected non-InternalInterpreterException in CATCH: $nativeError",
              );
            }
            // Wrap it as InternalInterpreterException to propagate
            caughtInternalException = InternalInterpreterD4rtException(
              nativeError,
            );
            caughtStackTrace = nativeStack;
            returnValue = null;
          } finally {
            // IMPORTANT: Restore the enclosing catch/rethrow state when exiting
            // this catch block (nested try/catch inside a catch must not clear
            // the outer catch's rethrow target).
            _isInCatchBlock = previousIsInCatchBlock;
            _originalCaughtInternalExceptionForRethrow =
                previousOriginalCaughtForRethrow;
            _originalCaughtStackTraceForRethrow =
                previousOriginalStackTraceForRethrow;
            environment =
                originalEnv; // Restore the environment after the catch
          }
          // Exit the for loop of catch clauses, because we found a match
          break;
        } else {
          if (Logger.isDebug) {
            Logger.debug(
              "[STryStatement] Skipping catch clause (type mismatch: needed $targetCatchTypeName, got ${originalThrownValue?.runtimeType})",
            );
          }
        }
      } // fin boucle for catchClauses
    } // fin if (caughtInternalException != null)

    // SCC12: the protected region suspended on an `await`, so it has NOT
    // finished — the async driver will replay this whole statement once the
    // future completes. Running the finally block now would run it twice, and a
    // teardown clause that releases a resource twice is a behavioural difference
    // a script can see. Native Dart runs a finally exactly once.
    if (returnValue is AsyncSuspensionRequest) {
      if (Logger.isDebug) {
        Logger.debug(
          "[STryStatement] Protected region suspended; deferring the finally "
          "block to the resumed pass.",
        );
      }
      environment = originalEnv;
      return returnValue;
    }

    // 3. Execute the finally block (always)
    // Store potential exception from finally block (must be internal type now)
    InternalInterpreterD4rtException? finallyInternalException;
    StackTrace? finallyStackTrace;

    if (node.finallyBlock != null) {
      environment = originalEnv; // Ensure we are in the correct environment
      if (Logger.isDebug) {
        Logger.debug("[STryStatement] Entering finally block");
      }
      try {
        final finallyResult = node.finallyBlock!.accept<Object?>(this);
        // SCC12: the finally block's value was discarded, and with it any
        // `AsyncSuspensionRequest` an `await` inside it raised. The interpreter
        // drives `await` by returning that sentinel up through every statement
        // visitor to the async driver, so swallowing it does not lose a value —
        // it loses the *future*, and the program then never completes at all.
        // `try { … } finally { await release(); }` hung forever.
        if (finallyResult is AsyncSuspensionRequest) {
          if (Logger.isDebug) {
            Logger.debug(
              "[STryStatement] Finally block suspended. Propagating.",
            );
          }
          environment = originalEnv;
          return finallyResult;
        }
        if (Logger.isDebug) {
          Logger.debug("[STryStatement] Finally block completed normally");
        }
      } on ReturnException {
        // If finally returns, it overrides everything
        if (Logger.isDebug) {
          Logger.debug(
            "[STryStatement] Caught ReturnException in FINALLY block",
          );
        }
        rethrow; // The return of the finally is the final value
      } on BreakException {
        rethrow;
      } on ContinueException {
        rethrow;
      } on SyncGeneratorYieldSuspension {
        rethrow;
      } on InternalInterpreterD4rtException catch (e, s) {
        // Catch internal exceptions coming from finally (throw/rethrow in finally)
        if (Logger.isDebug) {
          Logger.debug(
            "[STryStatement] Caught internal exception in FINALLY block: ${e.originalThrownValue}",
          );
        }
        // The internal exception of the finally prevails
        finallyInternalException = e; // Store internal exception
        finallyStackTrace = s;
      } catch (e, s) {
        // Catch other unexpected errors from finally block
        if (Logger.isDebug) {
          Logger.debug(
            "[STryStatement] Caught unexpected non-InternalInterpreterException in FINALLY: $e",
          );
        }
        // Wrap it as InternalInterpreterException
        finallyInternalException = InternalInterpreterD4rtException(e);
        finallyStackTrace = s;
      }
    }

    // 4. Déterminer le résultat final
    if (finallyInternalException != null) {
      if (Logger.isDebug) {
        Logger.debug(
          "[STryStatement] Rethrowing internal exception from FINALLY: ${finallyInternalException.originalThrownValue}",
        );
      }
      if (finallyStackTrace != null) {
        Error.throwWithStackTrace(finallyInternalException, finallyStackTrace);
      }
      throw finallyInternalException; // The internal exception of the Finally always prevails
    }

    // SCC12: the held `return` / `break` / `continue` resumes here, after the
    // finally block has run. An exception raised by the finally outranks it —
    // checked above — which is what native Dart does too.
    if (pendingControlFlow != null) {
      if (Logger.isDebug) {
        Logger.debug(
          "[STryStatement] Resuming held control flow: "
          "${pendingControlFlow.runtimeType}",
        );
      }
      throw pendingControlFlow;
    }

    // If there is an unhandled internal exception (either original, or from a catch) and no exception from the finally
    if (caughtInternalException != null /* && !exceptionHandled */ ) {
      // Note: If it was handled, caughtInternalException was set to null inside the matching catch block.
      // So, if caughtInternalException is still non-null here, it means it wasn't handled.
      if (Logger.isDebug) {
        Logger.debug(
          "[STryStatement] Rethrowing unhandled internal exception from TRY/CATCH: ${caughtInternalException.originalThrownValue}",
        );
      }
      if (caughtStackTrace != null) {
        Error.throwWithStackTrace(caughtInternalException, caughtStackTrace);
      }
      throw caughtInternalException;
    }

    // Otherwise, return the value (either from the try, or from the catch that handled the exception)
    // Note: if a catch made a return, it was already propagated by the 'rethrow' above.
    if (Logger.isDebug) {
      Logger.debug("[STryStatement] Exiting normally, returning: $returnValue");
    }
    return returnValue;
  }

  @override
  Object? visitThrowExpression(SThrowExpression node) {
    // 1. Evaluate the expression that is thrown
    final thrownValue = node.expression!.accept<Object?>(this);

    // 2. Create and throw an InternalInterpreterException.
    final message = stringify(thrownValue); // Keep for debug log
    if (Logger.isDebug) {
      Logger.debug("[SThrowExpression] Throwing (original value): $message");
    }
    // Throw the specific internal exception, wrapping the original value
    throw InternalInterpreterD4rtException(thrownValue);
    // We don't capture stack trace here, the 'catch' block does it.
  }

  @override
  Object? visitRethrowExpression(SRethrowExpression node) {
    // A synchronous try/catch inside an async function runs via
    // `_visitTryStatementImpl` and is always strictly more inner than the
    // enclosing async state machine catch, so check `_isInCatchBlock` first.
    if (_isInCatchBlock && _originalCaughtInternalExceptionForRethrow != null) {
      final originalError = _originalCaughtInternalExceptionForRethrow!;
      final originalStack = _originalCaughtStackTraceForRethrow;
      if (Logger.isDebug) {
        Logger.debug(
          "[Rethrow] Rethrowing original internal exception: ${originalError.originalThrownValue}",
        );
      }
      if (originalStack != null) {
        Error.throwWithStackTrace(originalError, originalStack);
      }
      throw originalError;
    }
    final asyncState = currentAsyncState;
    if (asyncState == null) {
      throw RuntimeD4rtException(
        "'rethrow' can only be used within a catch block.",
      );
    }
    final structuralTarget = InterpretedFunction.rethrowTargetFor(
      asyncState,
      node,
    );
    final originalError =
        structuralTarget?.$1 ??
        (asyncState.isHandlingErrorForRethrow
            ? asyncState.originalErrorForRethrow
            : null);
    final originalStack =
        structuralTarget?.$2 ?? asyncState.originalStackTraceForRethrow;
    if (originalError == null) {
      throw RuntimeD4rtException(
        "'rethrow' can only be used within a catch block.",
      );
    }
    if (Logger.isDebug) {
      Logger.debug(
        "[Rethrow] Rethrowing original internal exception: ${originalError.originalThrownValue}",
      );
    }
    // Set flag to indicate this is a rethrow, not a new exception
    asyncState.isCurrentlyRethrowing = true;
    if (originalStack != null) {
      Error.throwWithStackTrace(originalError, originalStack);
    }
    throw originalError;
  }

  @override
  Object? visitIsExpression(SIsExpression node) {
    final result = _valueHasType(
      node.type,
      node.expression!.accept<Object?>(this),
    );
    return node.isNot ? !result : result;
  }

  /// Whether [clause]'s `on T` matches [thrownValue] — the shared predicate the
  /// synchronous dispatch loop already uses, exposed so the `async` state
  /// machine can select a clause the same way instead of taking the first
  /// (SCC20). An unresolvable or unsupported `on T` MISSES rather than
  /// throwing: a lookup failure must not replace the exception being
  /// dispatched, exactly as the sync loop treats it.
  /// The clause of [node] that handles [thrownValue], or null when none does.
  ///
  /// SCC31: an undefined name is a defect in the program text, not a runtime
  /// condition, so no clause may claim it — not `on Object`, not a bare
  /// `catch (e)`. Real Dart rejects such a program at compile time, where no
  /// handler exists to run.
  SCatchClause? selectCatchClause(STryStatement node, Object? thrownValue) {
    if (thrownValue is UndefinedNameD4rtException) return null;
    for (final clause in node.catchClauses) {
      if (catchClauseMatches(clause, thrownValue)) return clause;
    }
    return null;
  }

  /// Matches [value] against [clause]'s pattern and guard, binding pattern
  /// variables in [caseEnvironment]; true when the case is taken.
  ///
  /// ghissues62: shared by [visitIfStatement] and the async state machine,
  /// which runs an if-case of an async function itself and treated it as a
  /// plain condition ("If condition must evaluate to a boolean, but got
  /// int").
  Object matchCaseClause(
    SCaseClause clause,
    Object? value,
    Environment caseEnvironment,
  ) {
    final pattern = clause.guardedPattern.pattern;
    try {
      _matchAndBind(pattern, value, caseEnvironment);
    } on PatternMatchD4rtException {
      return false;
    }
    final guard = clause.guardedPattern.whenClause?.expression;
    if (guard == null) return true;
    final previousVisitorEnv = environment;
    try {
      environment = caseEnvironment; // Evaluate guard in case scope
      final guardResult = guard.accept<Object?>(this);
      if (guardResult is AsyncSuspensionRequest) return guardResult;
      if (guardResult is! bool) {
        throw RuntimeD4rtException(
          "If-case 'when' clause must evaluate to a boolean.",
        );
      }
      return guardResult;
    } finally {
      environment = previousVisitorEnv;
    }
  }

  /// The static fact recorded for [node] (a resolved bundle's), or null.
  SExtensionCallFact? _extensionFactOf(SAstNode node) {
    final entry = StaticFactsIndex.of(node);
    final fact = entry?.fact;
    return fact is SExtensionCallFact ? fact : null;
  }

  final Set<String> _promotedNonDynamicVars = <String>{};

  /// True when [expr] is a variable/parameter whose declared static type is
  /// `dynamic` or a type parameter explicitly bounded by `dynamic` (and not
  /// promoted by a surrounding `is T` check). In Dart, implicit extensions
  /// never apply to such receivers (member access is a dynamic invocation).
  bool _isDynamicStaticReceiver(SExpression? expr) {
    if (expr is! SSimpleIdentifier) return false;
    if (_promotedNonDynamicVars.contains(expr.name)) return false;
    final ann = environment.declaredAnnotationOf(expr.name);
    if (ann is! SNamedType) return false;
    final typeName = ann.name?.name;
    if (typeName == null) return false;
    if (typeName == 'dynamic') return true;
    final owner = currentFunction?.ownerType;
    if (owner is InterpretedClass &&
        owner.typeParameterBounds[typeName]?.name == 'dynamic') {
      return true;
    }
    final thisVal = environment.lookup('this');
    if (thisVal is InterpretedInstance &&
        thisVal.klass.typeParameterBounds[typeName]?.name == 'dynamic') {
      return true;
    }
    return false;
  }

  /// Notes [value], produced by [expression], as the receiver of the member
  /// access being evaluated (see [bindExtensionTypeParameters]); [access] is
  /// that access. ghissues70: an extension named by the access's static fact
  /// is the one an extension lookup on [value] prefers, as Dart picks it by
  /// the receiver's static type.
  void noteExtensionReceiver(
    Object? value,
    SExpression? expression, [
    SAstNode? access,
  ]) {
    _extensionReceiver = value;
    _extensionReceiverExpression = expression;
    _extensionReceiverAccess = access;
    final fact = access == null ? null : _extensionFactOf(access);
    if (fact == null) {
      Environment.preferExtension(value, null);
    } else {
      Environment.preferStaticExtension(
        value,
        fact.extensionLibraryUri,
        fact.extensionName,
        _staticFactReceiverType(fact, access),
      );
    }
  }

  /// ghissues75: [noteExtensionReceiver] for an operator, index or setter
  /// access, whose receiver [expression] may be absent (a cascade section's
  /// `..[k]`); [access] is the node the static facts key the access by - the
  /// operator or index expression, an assignment's left-hand side.
  void _noteOperatorReceiver(
    Object? value,
    SExpression? expression, [
    SAstNode? access,
  ]) {
    if (expression != null) noteExtensionReceiver(value, expression, access);
  }

  /// Resolves a fact type's name through the current scope; null when it
  /// does not resolve to a type there.
  RuntimeType? _lookupFactType(String name) {
    try {
      final resolved = environment.get(name);
      if (resolved is RuntimeType) return resolved;
    } catch (_) {}
    return _getBridgedClassForNativeType(name);
  }

  /// The receiver's static type a [fact] recorded, resolved by name in the
  /// current scope; null when it cannot be named there (the preferred
  /// extension then matches on (library, name) alone).
  RuntimeType? _staticFactReceiverType(SExtensionCallFact fact, SAstNode? node) {
    if (node == null) return null;
    final entry = StaticFactsIndex.of(node);
    if (entry == null) return null;
    final types = staticFactTypes(
      [fact.receiverType],
      entry.table,
      _lookupFactType,
    );
    return types?.firstOrNull;
  }

  /// The extension type arguments a resolved bundle's fact recorded for
  /// [access], resolved by name in the current scope; null when the fact
  /// has none or one cannot be named there.
  List<RuntimeType>? _staticExtensionTypeArgumentsOf(SAstNode access) {
    final entry = StaticFactsIndex.of(access);
    final fact = entry?.fact;
    if (entry == null || fact is! SExtensionCallFact) return null;
    if (fact.typeArguments.isEmpty) return null;
    return staticFactTypes(fact.typeArguments, entry.table, _lookupFactType);
  }

  /// The extension type parameters [names] bound for a call on [target]:
  /// matched in [onType] against the receiver's written type when the
  /// receiver is a typed local, parameter or field (the static type Dart
  /// infers them from), else against its runtime type arguments (a native
  /// generic object, an interpreted generic instance); a parameter neither
  /// determines is `dynamic`. An expression with no written type (a call
  /// result, an index) falls back to the runtime type - the interpreter has
  /// no static types (limitations doc, Lim-13). A resolved bundle's static
  /// fact for the access, when present, answers directly.
  Map<String, RuntimeType> bindExtensionTypeParameters(
    List<String> names,
    STypeAnnotation? onType,
    Object? target,
  ) {
    // The receiver may reach the member wrapped or unwrapped (a native
    // object and its BridgedInstance), so the comparison is of what it holds.
    Object? held(Object? v) => v is BridgedInstance ? v.nativeObject : v;
    // ghissues53: `E<int>(x).m()` binds the extension's type parameters as
    // written.
    final explicit = _overrideTypeArguments;
    if (explicit != null &&
        identical(held(explicit.$1), held(target)) &&
        explicit.$2.length == names.length) {
      _overrideTypeArguments = null;
      _extensionReceiver = null;
      _extensionReceiverExpression = null;
      _extensionReceiverAccess = null;
      return {for (var i = 0; i < names.length; i++) names[i]: explicit.$2[i]};
    }
    final noted = identical(held(_extensionReceiver), held(target));
    final expression = noted ? _extensionReceiverExpression : null;
    final access = noted ? _extensionReceiverAccess : null;
    _extensionReceiver = null;
    _extensionReceiverExpression = null;
    _extensionReceiverAccess = null;
    // ghissues70: the type arguments Dart inferred for this call, from the
    // static receiver type, when the bundle's static facts know them.
    // Note: StaticFactsCollector leaves non-InterfaceType matches (such as
    // FunctionType or FutureOr) as `dynamic`; if any slot is `dynamic`, also
    // attempt AST/runtime matching to recover concrete type arguments.
    final known = access == null
        ? null
        : _staticExtensionTypeArgumentsOf(access);
    if (known != null &&
        known.length == names.length &&
        known.every((t) => t.name != 'dynamic')) {
      return {for (var i = 0; i < names.length; i++) names[i]: known[i]};
    }
    final source =
        (expression == null ? null : _writtenTypeOfReceiver(expression)) ??
        _reifiedTypeOf(target);
    final bound = <String, RuntimeType>{};
    if (known != null && known.length == names.length) {
      for (var i = 0; i < names.length; i++) {
        if (known[i].name != 'dynamic') {
          bound[names[i]] = known[i];
        }
      }
    }
    if (onType != null) {
      if (onType is SGenericFunctionType && target is InterpretedFunction) {
        _matchFunctionExtensionTypeParameters(
          onType,
          target,
          names.toSet(),
          bound,
        );
      } else if (source != null) {
        _matchExtensionTypeParameters(onType, source, names.toSet(), bound);
      }
    }
    for (final name in names) {
      final type = bound[name];
      // `dynamic` resolves to the interpreter's placeholder for it; bind the
      // type every other unbound parameter gets, which reads as `dynamic`.
      bound[name] = type == null || type.name == 'dynamic'
          ? const NamedRuntimeType('dynamic')
          : type;
    }
    return bound;
  }

  /// Extracts type parameter bindings for an extension `on R Function(P...)`
  /// when the receiver is an [InterpretedFunction].
  void _matchFunctionExtensionTypeParameters(
    SGenericFunctionType pattern,
    InterpretedFunction fn,
    Set<String> names,
    Map<String, RuntimeType> bound,
  ) {
    final retPattern = pattern.returnType;
    if (retPattern != null) {
      final retType = fn.declaredReturnTypeApplied ?? fn.declaredReturnType;
      if (retType != null) {
        _matchExtensionTypeParameters(retPattern, retType, names, bound);
      }
    }
    final patternParams = pattern.parameters?.parameters ?? const [];
    final fnParams = fn.currentCode.parameters?.parameters ?? const [];
    var posIdx = 0;
    for (final pp in patternParams) {
      if (pp.isNamed) continue;
      if (posIdx >= fnParams.length) break;
      final fp = fnParams[posIdx++];
      final ppType = pp.type;
      final fpTypeNode = fp.type;
      if (ppType != null && fpTypeNode != null) {
        try {
          final resolved = _resolveTypeAnnotationWithEnvironment(
            fpTypeNode,
            fn.closure,
            preserveTypeArguments: true,
          );
          _matchExtensionTypeParameters(ppType, resolved, names, bound);
        } catch (_) {}
      }
    }
  }

  /// The resolved written type of a receiver that is a typed local or
  /// parameter (`x`), a field of `this` (`f`, `this.f`) or a field of a
  /// typed-or-not variable's interpreted instance (`x.f`); null otherwise.
  RuntimeType? _writtenTypeOfReceiver(SExpression expression) {
    Object? annotation;
    if (expression is SSimpleIdentifier) {
      annotation = environment.declaredAnnotationOf(expression.name);
      annotation ??= _fieldAnnotation(
        environment.lookup('this'),
        expression.name,
      );
    } else if (expression is SPrefixedIdentifier) {
      final prefix = expression.prefix;
      annotation = _fieldAnnotation(
        prefix is SSimpleIdentifier
            ? environment.lookup(prefix.name)
            : null,
        expression.identifier!.name,
      );
    } else if (expression is SPropertyAccess &&
        expression.target is SThisExpression) {
      annotation = _fieldAnnotation(
        environment.lookup('this'),
        expression.propertyName!.name,
      );
    }
    if (annotation is! STypeAnnotation) return null;
    try {
      return _resolveTypeAnnotation(annotation, preserveTypeArguments: true);
    } catch (_) {
      return null;
    }
  }

  /// The written type of the instance field [name] of [instance]'s class or
  /// a superclass; null when [instance] is not an interpreted instance or the
  /// field is untyped.
  STypeAnnotation? _fieldAnnotation(Object? instance, String name) {
    if (instance is! InterpretedInstance) return null;
    for (InterpretedClass? klass = instance.klass;
        klass != null;
        klass = klass.superclass) {
      for (final fieldDecl in klass.fieldDeclarations) {
        if (fieldDecl.isStatic) continue;
        for (final variable in fieldDecl.fields?.variables ?? const []) {
          if (variable.name?.name == name) return fieldDecl.fields?.type;
        }
      }
    }
    return null;
  }

  /// The runtime type of [value] with the type arguments it carries: an
  /// interpreted generic instance's, or a native generic object's as its
  /// runtime type names them (`_Map<String, int>`). Collections a script
  /// creates are not reified (`Map<Object?, Object?>`), so an `Object?`
  /// argument reads as unknown (`dynamic`). Null when nothing is known.
  RuntimeType? _reifiedTypeOf(Object? value) {
    if (value is InterpretedInstance) {
      final args = value.typeArguments;
      return args == null || args.isEmpty
          ? null
          : AppliedRuntimeType(value.klass, args);
    }
    final native = value is BridgedInstance ? value.nativeObject : value;
    if (native is! Map && native is! Iterable) return null;
    // ghissues67: the type arguments a script wrote for the collection.
    final written = writtenCollectionTypeArgumentsOf(native);
    if (written != null) {
      return AppliedRuntimeType(const NamedRuntimeType('Object'), written);
    }
    final text = native.runtimeType.toString();
    final open = text.indexOf('<');
    if (open < 0 || !text.endsWith('>')) return null;
    final args = _splitTypeArguments(text.substring(open + 1, text.length - 1));
    return AppliedRuntimeType(const NamedRuntimeType('Object'), [
      for (final arg in args) _typeFromName(arg),
    ]);
  }

  /// [text] (`String, List<int?>`) split at its top-level commas.
  static List<String> _splitTypeArguments(String text) {
    final parts = <String>[];
    var depth = 0;
    var start = 0;
    for (var i = 0; i < text.length; i++) {
      final c = text[i];
      if (c == '<' || c == '(') depth++;
      if (c == '>' || c == ')') depth--;
      if (c == ',' && depth == 0) {
        parts.add(text.substring(start, i).trim());
        start = i + 1;
      }
    }
    parts.add(text.substring(start).trim());
    return parts;
  }

  /// A runtime type for the type name [text] as a native runtime type spells
  /// it; `Object?` (an unreified script collection) reads as `dynamic`.
  RuntimeType _typeFromName(String text) {
    if (text == 'Object?') return const NamedRuntimeType('dynamic');
    if (text.endsWith('?')) {
      return NullableRuntimeType(_typeFromName(text.substring(0, text.length - 1)));
    }
    final open = text.indexOf('<');
    final baseName = open < 0 ? text : text.substring(0, open);
    final found = environment.lookup(baseName);
    final RuntimeType baseType = found is RuntimeType
        ? found
        : NamedRuntimeType(baseName);
    if (open < 0 || !text.endsWith('>')) return baseType;
    return AppliedRuntimeType(baseType, [
      for (final arg in _splitTypeArguments(
        text.substring(open + 1, text.length - 1),
      ))
        _typeFromName(arg),
    ]);
  }

  /// Binds the type parameters [names] written in [pattern] (the extension's
  /// `on` type, e.g. `Map<K, V>`) to the corresponding parts of [source],
  /// position by position.
  void _matchExtensionTypeParameters(
    STypeAnnotation pattern,
    RuntimeType source,
    Set<String> names,
    Map<String, RuntimeType> bound,
  ) {
    if (pattern is! SNamedType) return;
    final patternName = pattern.name?.name;
    final patternArgs = pattern.typeArguments?.arguments;
    if (patternName != null &&
        names.contains(patternName) &&
        (patternArgs == null || patternArgs.isEmpty)) {
      bound.putIfAbsent(patternName, () => source);
      return;
    }
    if (patternArgs == null || patternArgs.isEmpty) return;
    if (patternName == 'FutureOr' && patternArgs.length == 1) {
      final unwrapped = source is NullableRuntimeType ? source.inner : source;
      if (unwrapped is FutureOrRuntimeType) {
        _matchExtensionTypeParameters(
          patternArgs[0],
          unwrapped.inner,
          names,
          bound,
        );
        return;
      }
      if (unwrapped is AppliedRuntimeType &&
          unwrapped.baseType.name == 'Future' &&
          unwrapped.typeArguments.isNotEmpty) {
        _matchExtensionTypeParameters(
          patternArgs[0],
          unwrapped.typeArguments[0],
          names,
          bound,
        );
        return;
      }
      _matchExtensionTypeParameters(patternArgs[0], source, names, bound);
      return;
    }
    final unwrapped = source is NullableRuntimeType ? source.inner : source;
    if (unwrapped is! AppliedRuntimeType) return;
    final sourceArgs = unwrapped.typeArguments;
    if (sourceArgs.length != patternArgs.length) return;
    for (var i = 0; i < patternArgs.length; i++) {
      _matchExtensionTypeParameters(patternArgs[i], sourceArgs[i], names, bound);
    }
  }

  /// ghissues53: calls [member] of [override] with its receiver as `this`.
  Object? _callOverrideMember(
    ExtensionOverrideValue override,
    ExtensionMemberCallable member,
    List<Object?> arguments, [
    Map<String, Object?> namedArguments = const {},
    List<RuntimeType>? typeArguments,
  ]) {
    return withExtensionTypeArguments(
      override.receiver,
      override.typeArguments,
      () {
        noteExtensionReceiver(override.receiver, override.receiverExpression);
        try {
          return member.call(
            this,
            [override.receiver, ...arguments],
            namedArguments,
            typeArguments,
          );
        } on ReturnException catch (e) {
          return e.value;
        }
      },
    );
  }

  /// ghissues53: `E(x).name` - the getter, or a tear-off of the method.
  Object? _overrideGet(ExtensionOverrideValue override, String name) {
    final member = override.member(name);
    if (member.isGetter) return _callOverrideMember(override, member, []);
    if (member.isSetter) {
      throw RuntimeD4rtException(
        "The extension '${override.extensionName}' declares no getter "
        "'$name' (only a setter).",
      );
    }
    return BoundExtensionCallable(
      override.receiver,
      member,
      extensionTypeArguments: override.typeArguments,
    );
  }

  /// Prefix `-`/`~`: dispatches the extension operator when the access's
  /// static fact names one, or - facts aside - when the operand's written
  /// type is `Object`, so the static type has no operator of its own and
  /// the extension applies whatever the runtime value is. Returns
  /// (handled, result).
  (bool, Object?) _prefixExtensionOperator(
    Object? operandValue,
    SExpression operandNode,
    SAstNode node,
    String operator,
  ) {
    var useExtension = _extensionFactOf(node) != null;
    if (!useExtension) {
      final written = _writtenTypeOfReceiver(operandNode);
      if (written != null) {
        final base = written is NullableRuntimeType ? written.inner : written;
        useExtension = base.name == 'Object';
      }
    }
    if (!useExtension) return (false, null);
    _noteOperatorReceiver(operandValue, operandNode, node);
    final member = environment.findExtensionMember(operandValue, operator);
    if (member is ExtensionMemberCallable && member.isOperator) {
      try {
        return (true, member.call(this, [operandValue], const {}));
      } on ReturnException catch (e) {
        return (true, e.value);
      }
    }
    return (false, null);
  }

  /// Whether [name] is defined by a local or parameter at or below the
  /// executing extension's environment - locals shadow the extension's own
  /// members for a bare identifier, globals (further out) do not.
  bool _hasLocalAboveExtensionEnv(String name) {
    final boundary = executingExtensionEnv;
    if (boundary == null) return false;
    for (Environment? env = environment; env != null; env = env.enclosing) {
      if (env.isDefinedLocally(name)) return true;
      if (identical(env, boundary)) return false;
    }
    return false;
  }

  /// `receiver.name op= rhs` through an extension setter (and getter, for
  /// a compound operator), noted for [access]'s static fact. Returns
  /// (handled, result); unhandled when no extension declares the setter.
  (bool, Object?) _tryExtensionPropertyAssign(
    Object? receiver,
    String name,
    String operatorType,
    Object? rhs,
    SExpression? receiverExpression,
    SAstNode? access,
  ) {
    _noteOperatorReceiver(receiver, receiverExpression, access);
    final setter = environment.findExtensionMember(
      receiver,
      name,
      setter: true,
    );
    if (setter is! ExtensionMemberCallable) return (false, null);
    if (operatorType == '=') {
      setter.call(this, [receiver, rhs], const {});
      return (true, rhs);
    }
    final getter = environment.findExtensionMember(receiver, name);
    if (getter is! ExtensionMemberCallable) return (false, null);
    _noteOperatorReceiver(receiver, receiverExpression, access);
    final current = getter.call(this, [receiver], const {});
    final newValue = computeCompoundValue(
      current,
      rhs,
      operatorType,
      preferExtensionOp: _staticReturnTypePrefersExtensionOp(getter),
    );
    _noteOperatorReceiver(receiver, receiverExpression, access);
    setter.call(this, [receiver, newValue], const {});
    return (true, newValue);
  }

  /// ghissues53: `E(x).name = value`.
  Object? _overrideSet(ExtensionOverrideValue override, String name, Object? value) {
    // ghissues56: the setter of the name, which may sit beside a getter.
    final member = override.extension.findSetter(name);
    if (member is! ExtensionMemberCallable) {
      throw RuntimeD4rtException(
        "The extension '${override.extensionName}' does not declare a setter '$name'.",
      );
    }
    return _callOverrideMember(override, member, [value]);
  }

  /// Whether [value] has the resolved type [type], answered as the `is`
  /// operator answers `value is T` for the type `T` that resolved to [type].
  ///
  /// For the stdlib bridges, which receive a generic call's type arguments
  /// already resolved: `whereType<T>()` filters with it (ghissues22).
  bool valueHasRuntimeType(Object? value, RuntimeType type) {
    if (type is NullableRuntimeType) {
      return value == null || valueHasRuntimeType(value, type.inner);
    }
    final base = type is AppliedRuntimeType ? type.baseType : type;
    final args = type is AppliedRuntimeType ? type.typeArguments : null;
    if (base is InterpretedExtensionType) {
      if (value is InterpretedExtensionTypeInstance &&
          identical(value.extensionType, base)) {
        return true;
      }
      final rep = value is InterpretedExtensionTypeInstance
          ? value.representationValue
          : value;
      final rawRepType = base.representationType;
      if (rawRepType == null) return true;
      final repType = eraseTypeParametersToBounds(rawRepType);
      return valueHasRuntimeType(rep, repType);
    }
    if (value is InterpretedExtensionTypeInstance) {
      return valueHasRuntimeType(value.representationValue, type);
    }
    final shape = value is BridgedInstance ? value.nativeObject : value;
    switch (base.name) {
      case 'dynamic':
        return true;
      case 'void':
        return true;
      case 'Object':
        return value != null;
      case 'Null':
        return value == null;
      case 'int':
        return shape is int;
      case 'double':
        return shape is double;
      case 'num':
        return shape is num;
      case 'String':
        return shape is String;
      case 'bool':
        return shape is bool;
      case 'Record':
        return value is InterpretedRecord || value is Record;
      case 'List':
        return shape is List &&
            (args == null ||
                args.isEmpty ||
                shape.every((e) => valueHasRuntimeType(e, args.first)));
      case 'Map':
        return shape is Map &&
            (args == null ||
                args.length < 2 ||
                shape.entries.every(
                  (e) =>
                      valueHasRuntimeType(e.key, args[0]) &&
                      valueHasRuntimeType(e.value, args[1]),
                ));
    }
    if (base is BridgedClass ||
        base is InterpretedClass ||
        base is InterpretedEnum ||
        base is BridgedEnum) {
      if (value == null) return false;
      return base.isSubtypeOf(base, value: value) &&
          _valueInhabits(value, base);
    }
    // A structural type (function, record) or a name-only placeholder: the
    // value's own runtime type decides.
    final valueType = environment.getRuntimeType(value);
    return valueType != null && valueType.isSubtypeOf(type, value: value);
  }

  /// Whether [value]'s runtime type is a subtype of the nominal [base].
  bool _valueInhabits(Object? value, RuntimeType base) {
    final valueType = environment.getRuntimeType(value);
    if (valueType == null) return false;
    return valueType.isSubtypeOf(base, value: value) ||
        base.isSubtypeOf(valueType, value: value);
  }

  /// The elements of [source] that have the call's type argument - the
  /// `whereType<T>()` of the stdlib bridges (ghissues22). Without a type
  /// argument the call is `whereType<dynamic>()` and keeps every element.
  Iterable<Object?> whereTypeFilter(
    Iterable<Object?> source,
    List<RuntimeType>? typeArguments,
  ) {
    if (typeArguments == null || typeArguments.isEmpty) {
      return source.whereType<dynamic>();
    }
    final type = typeArguments.first;
    return source.where((element) => valueHasRuntimeType(element, type));
  }

  /// The element check of `cast<T>()` for the stdlib bridges.
  ///
  /// DARTNATIVE: the fork's visitor has no `_castChecks`/`_castAccepts`
  /// machinery, so the check stays LENIENT (null) — the cast view behaves as
  /// `cast<dynamic>()` and never throws on an element, which is what the old
  /// engine did. A failing element is caught at the next typed use.
  Object? Function(Object?)? castElementCheck(
    List<RuntimeType>? typeArguments, [
    int index = 0,
  ]) => null;

  /// Bind [node]'s name to its target type, if the target resolves now.
  ///
  /// Returns true when a binding was made, so the caller can run this to a
  /// fixpoint and resolve alias chains written in any order.
  bool registerTypeAlias(STypedefDeclaration node) {
    final aliasName = node.name?.name;
    final target = node.type;
    if (aliasName == null || target == null) return false;
    if (environment.isDefinedLocally(aliasName)) return false;
    if (node.typeParameters != null) return false; // generic alias
    final RuntimeType resolved;
    try {
      resolved = _resolveTypeAnnotationWithEnvironment(target, environment);
    } catch (_) {
      return false;
    }
    environment.define(aliasName, resolved);
    return true;
  }

  bool catchClauseMatches(SCatchClause clause, Object? thrownValue) {
    final typeNode = clause.exceptionType;
    if (typeNode == null) return true;
    try {
      return _valueHasType(typeNode, thrownValue);
    } on InternalInterpreterD4rtException catch (e) {
      Logger.warn(
        "[catchClauseMatches] Could not resolve catch clause type: ${e.originalThrownValue}",
      );
      return false;
    } on UnimplementedD4rtException catch (e) {
      Logger.warn(
        "[catchClauseMatches] Unsupported catch clause type node ${typeNode.runtimeType}: ${e.message}",
      );
      return false;
    }
  }

  /// Whether [expressionValue] satisfies the type written as [typeNode] — the
  /// predicate behind the `is` operator.
  ///
  /// SCC18 lifted this out of [visitIsExpression] so that typed *patterns*
  /// could ask the same question. They previously did not ask at all, and the
  /// two shapes that did (the object pattern's name heuristic, the catch
  /// clause's `isAssignable` probe) each answered differently — which is how
  /// SCB7's unwrap fix reached one copy and not the others. Anything that needs
  /// "does this value have this type" belongs here; do not grow a private
  /// switch beside it. The catch-clause copy is the last one still outstanding
  /// (SCC20).
  bool _valueHasType(STypeAnnotation? typeNode, Object? expressionValue) {
    // Null is assignable to every nullable type, including applied user types
    // (`null is Box<int>?`). Handle this before the shape-specific checks
    // below: their native/user-class branches otherwise reject null before
    // consulting the annotation's nullability. `Null` and `dynamic` also
    // accept null without a nullable suffix.
    if (expressionValue == null) {
      if (typeNode is SNamedType) {
        final name = typeNode.name?.name;
        final isUnprefixedBuiltin = typeNode.importPrefix == null;
        if (typeNode.isNullable ||
            (isUnprefixedBuiltin && (name == 'Null' || name == 'dynamic'))) {
          return true;
        }
        if (name == 'FutureOr') {
          final argNodes = typeNode.typeArguments?.arguments;
          if (argNodes == null || argNodes.isEmpty) return true;
          final innerArg = argNodes.first;
          if (innerArg is SNamedType &&
              innerArg.importPrefix == null &&
              innerArg.name?.name == 'void') {
            return true;
          }
          return _valueHasType(innerArg, null);
        }
        // `null is T` where `T` is bound to a nullable type (`B<int>`
        // extends `A<T?>`, so inside A the parameter stands for `int?`):
        // the annotation node is not itself nullable, but the type it
        // resolves to is.
        if (name != null) {
          try {
            final resolved = _resolveTypeAnnotation(typeNode);
            RuntimeType candidate = resolved;
            if (candidate is TypeParameter) {
              candidate = candidate.bound ?? const NamedRuntimeType('dynamic');
            }
            if (candidate is InterpretedExtensionType) {
              final rep = candidate.representationType;
              if (rep == null || valueHasRuntimeType(null, rep)) return true;
            }
            if (valueHasRuntimeType(null, candidate)) return true;
          } catch (_) {
            // Unresolvable name: not nullable.
          }
        }
        return false;
      }
      return typeNode?.isNullable ?? false;
    }

    // Extension types are erased to their representation at run time.
    while (expressionValue is InterpretedExtensionTypeInstance) {
      expressionValue = expressionValue.representationValue;
      if (expressionValue == null) {
        return _valueHasType(typeNode, null);
      }
    }

    bool result = false;

    if (typeNode is SNamedType) {
      final bareTypeName = typeNode.name!.name;
      // GEN-100c: Prefixed type-tests (e.g. `attribute is ui.LocaleStringAttribute`)
      // need to resolve the right-hand side via the prefixed import environment,
      // not as the bare identifier. Mirrors the same fix in
      // `_resolveTypeAnnotationWithEnvironment` and the `tom_d4rt` visitor.
      // Built-in primitives (`int`, `String`, …) are never prefixed, so a
      // non-null `importPrefix` always routes to the user-type lookup.
      final typePrefix = typeNode.importPrefix?.name;
      final typeName = typePrefix != null
          ? '$typePrefix.$bareTypeName'
          : bareTypeName;

      // `FutureOr<T>` is a union: a `T` value or any future satisfies it.
      if (typeName == 'FutureOr') {
        final argNodes = typeNode.typeArguments?.arguments;
        RuntimeType eraseExt(RuntimeType t) {
          if (t is InterpretedExtensionType) {
            final rep = t.representationType;
            return rep == null
                ? const NamedRuntimeType('dynamic')
                : eraseExt(rep);
          }
          if (t is NullableRuntimeType) {
            return normalizeRuntimeType(NullableRuntimeType(eraseExt(t.inner)));
          }
          if (t is FutureOrRuntimeType) {
            return normalizeRuntimeType(FutureOrRuntimeType(eraseExt(t.inner)));
          }
          return t;
        }

        final inner = eraseExt(
          (argNodes != null && argNodes.isNotEmpty)
              ? _resolveTypeAnnotation(
                  argNodes.first,
                  preserveTypeArguments: true,
                )
              : const NamedRuntimeType('dynamic'),
        );
        return futureOrAcceptsValue(
          expressionValue,
          environment.getRuntimeType(expressionValue),
          inner,
        );
      }

      // SCB7: the cases below answer with the host's own `is` operator, so
      // they need the underlying native object. A bridged value arrives as a
      // `BridgedInstance` wrapper, which is neither a `List` nor a `Map` — so
      // `UnmodifiableListView(...) is List` and `HashMap() is Map` were false
      // for every bridged `dart:collection` type. `Set` and `Iterable` are not
      // in this switch, fall through to `default`, and were therefore already
      // answered correctly by the bridged-subtype path, which is why the Set
      // side looked healthy while the Map and List sides did not.
      //
      // Only the shape cases use this; `Null` / `Object` / `dynamic` / `void`
      // and the `default` branch keep the operand as it arrived, because they
      // ask about the value's identity or its bridge, not its native shape.
      final shapeValue = expressionValue is BridgedInstance
          ? expressionValue.nativeObject
          : expressionValue;

      // Handle built-in types first
      switch (typeName) {
        case 'int':
          result = shapeValue is int;
          break;
        case 'double':
          result = shapeValue is double;
          break;
        case 'num':
          result = shapeValue is num;
          break;
        case 'String':
          result = shapeValue is String;
          break;
        case 'bool':
          result = shapeValue is bool;
          break;
        case 'Iterable':
          if (shapeValue is Iterable) {
            result = true;
          } else if (expressionValue is InterpretedInstance) {
            try {
              final iterableBridge = environment.get('Iterable');
              result =
                  iterableBridge is RuntimeType &&
                  expressionValue.klass.isSubtypeOf(
                    iterableBridge,
                    value: expressionValue,
                  );
            } on RuntimeD4rtException {
              result = false;
            }
          } else {
            result = false;
          }
          break;
        case 'List':
          if (shapeValue is! List) {
            result = false;
          } else if (typeNode.typeArguments == null ||
              typeNode.typeArguments!.arguments.isEmpty) {
            // No type arguments specified, just check if it's a List
            result = true;
          } else {
            final typeArgs = typeNode.typeArguments!.arguments;
            final base = environment.getRuntimeType(shapeValue);
            final strict = base == null
                ? null
                : _strictAppliedTypeCheck(
                    expressionValue,
                    base,
                    [typeArgs[0]],
                  );
            // Prefer recorded/inferred arguments, falling back to element
            // inspection when the collection carries no determinable type.
            result =
                strict ??
                _checkGenericListType(shapeValue, typeArgs[0]);
          }
          break;
        case 'Map':
          if (shapeValue is! Map) {
            result = false;
          } else if (typeNode.typeArguments == null ||
              typeNode.typeArguments!.arguments.isEmpty) {
            // No type arguments specified, just check if it's a Map
            result = true;
          } else {
            // Check generic type arguments
            final typeArgs = typeNode.typeArguments!.arguments;
            if (typeArgs.length >= 2) {
              final base = environment.getRuntimeType(shapeValue);
              final strict = base == null
                  ? null
                  : _strictAppliedTypeCheck(
                      expressionValue,
                      base,
                      [typeArgs[0], typeArgs[1]],
                    );
              result =
                  strict ??
                  _checkGenericMapType(shapeValue, typeArgs[0], typeArgs[1]);
            } else {
              result = true; // Partial generic, just accept
            }
          }
          break;
        case 'Null':
        case 'Never':
          // Null operands were handled by the nullable-type fast path above.
          result = false;
          break;
        case 'Function':
          result = shapeValue is Callable || shapeValue is Function;
          break;
        case 'Type':
          result = expressionValue is Type || expressionValue is RuntimeType;
          break;
        case 'Object':
          // Null operands were handled by the nullable-type fast path above.
          result = true;
          break;
        case 'dynamic': // 'is dynamic' is always true
        case 'void': // 'is void' is always false (or error?) - let's say false
          result = typeName == 'dynamic';
          break;
        default:
          final aliasDecl = environment.lookupTypeAlias(typeName);
          if (aliasDecl != null && aliasDecl.type is SNamedType) {
            try {
              final expanded = _resolveTypeAnnotationWithEnvironment(
                typeNode,
                environment,
                preserveTypeArguments: true,
              );
              final expandedBase = expanded is AppliedRuntimeType
                  ? expanded.baseType
                  : expanded;
              if (expandedBase is InterpretedExtensionType) {
                result = valueHasRuntimeType(expressionValue, expanded);
              } else {
                final valueType = environment.getRuntimeType(expressionValue);
                result =
                    valueType != null &&
                    valueType.isSubtypeOf(expanded, value: expressionValue);
              }
              break;
            } catch (_) {
              // Fall through to the regular lookup below.
            }
          }
          try {
            final targetType = environment.get(typeName);

            if (targetType is BridgedClass) {
              var handledApplied = false;
              final typeArgNodes = typeNode.typeArguments?.arguments;
              if (typeArgNodes != null && typeArgNodes.isNotEmpty) {
                final strict = _strictAppliedTypeCheck(
                  expressionValue,
                  targetType,
                  typeArgNodes,
                );
                if (strict != null) {
                  result = strict;
                  handledApplied = true;
                }
              }
              if (handledApplied) {
                // The applied check is authoritative; do not fall through to
                // the raw nominal/RuntimeType branch below.
              } else {
              // Resolve `is BridgedX` for any operand shape:
              //   • BridgedInstance     — try the registered supertype walk,
              //                            fall through to the native `is`
              //                            predicate as a last resort.
              //   • Raw native object   — common when a Flutter callback
              //                            passes its native argument
              //                            unwrapped (e.g. KeyEvent on
              //                            KeyboardListener.onKeyEvent).
              //                            Defer directly to the bridge's
              //                            `isAssignable` predicate.
              //   • InterpretedInstance — an interpreted class may extend or
              //                            implement a bridged one, so ask
              //                            its class (RC-7 walks the
              //                            `bridgedSuperclass` /
              //                            `bridgedInterfaces` chains).
              //   • null                — `is BridgedX` is false.
              //
              // Function typedefs (`VoidCallback`, `ValueChanged`, ...) are
              // registered as `BridgedClass(nativeType: Function)` without an
              // `isAssignable` predicate, so accept callables here just like
              // the `Function` bridge does.
              result =
                  targetType.nativeType == Function &&
                  (expressionValue is Function || expressionValue is Callable);
              Object? nativeValue;
              if (expressionValue is BridgedInstance) {
                if (expressionValue.bridgedClass.isSubtypeOf(targetType)) {
                  result = true;
                } else {
                  nativeValue = expressionValue.nativeObject;
                }
              } else if (expressionValue is InterpretedInstance) {
                // SC6: `class Doubler extends StreamTransformerBase` made
                // `Doubler() is StreamTransformer` — and even
                // `is StreamTransformerBase` — false, because this branch
                // short-circuited every interpreted operand to `false` and
                // never consulted `InterpretedClass.isSubtypeOf`. That method
                // exists precisely to answer this question (RC-7). Generic:
                // applies to every script class with a bridged super or a
                // bridged interface, not just the dart:async ones.
                result = expressionValue.klass.isSubtypeOf(
                  targetType,
                  value: expressionValue,
                );
              } else {
                nativeValue = expressionValue;
              }
              // `isAssignable` closes over the host's native `v is X`
              // operator — authoritative when the bridge-name supertype
              // walk misses (incomplete registry) or the operand was
              // never wrapped in the first place.
              if (!result &&
                  nativeValue != null &&
                  targetType.isAssignable != null) {
                result = targetType.isAssignable!(nativeValue);
              }
              // SC4: a bridge that declares no `isAssignable` used to make
              // `is` unconditionally false for an unwrapped native operand,
              // even when the value's own bridge and the registered supertype
              // chain both said yes. `StreamController.sink` hit exactly that:
              // it resolves to the `StreamSink` bridge for member dispatch, so
              // `sink.close()` worked while `sink is StreamSink` was false.
              //
              // Resolving the operand's bridge the same way dispatch does and
              // re-running the subtype walk closes the gap. Purely additive:
              // it runs only where the answer was already a hard `false`, and
              // it adds no `isAssignable` closure, so bridge *selection* in
              // `Environment.toBridgedInstance` is untouched.
              if (!result && nativeValue != null) {
                final nativeRuntimeType = environment.getRuntimeType(
                  nativeValue,
                );
                result =
                    nativeRuntimeType != null &&
                    nativeRuntimeType.isSubtypeOf(
                      targetType,
                      value: nativeValue,
                    );
              }
              }
            } else if (targetType is InterpretedClass) {
              if (expressionValue is InterpretedEnumValue) {
                result = expressionValue.parentEnum.isSubtypeOf(
                  targetType,
                  value: expressionValue,
                );
              } else if (expressionValue is InterpretedInstance) {
                // DFUB6: when the test carries applied type arguments
                // (`is Box<int>`), compare the value's applied runtime type
                // against an `AppliedRuntimeType(targetClass, resolvedArgs)`
                // so the arguments are checked element-wise. Without arguments
                // (`is Box`) the raw base-class subtype check is used.
                final typeArgNodes = typeNode.typeArguments?.arguments;
                if (typeArgNodes != null && typeArgNodes.isNotEmpty) {
                  final resolvedArgs = <RuntimeType>[
                    for (final argNode in typeArgNodes)
                      _resolveTypeAnnotationWithEnvironment(
                        argNode,
                        environment,
                        preserveTypeArguments: true,
                      ),
                  ];
                  final appliedTarget = AppliedRuntimeType(
                    targetType,
                    resolvedArgs,
                  );
                  result = expressionValue.valueType.isSubtypeOf(
                    appliedTarget,
                    value: expressionValue,
                  );
                } else {
                  result = expressionValue.klass.isSubtypeOf(targetType);
                }
              } else {
                // A non-instance value cannot be a subtype of a user-defined class
                result = false;
              }
            } else if (targetType is InterpretedEnum) {
              result =
                  expressionValue is InterpretedEnumValue &&
                  expressionValue.parentEnum.isSameEnumAs(targetType);
            } else if (targetType is BridgedEnum) {
              if (expressionValue is BridgedEnumValue) {
                result = expressionValue.enumType == targetType;
              } else {
                result = targetType.values.values.any(
                  (v) => v.nativeValue == expressionValue,
                );
              }
            } else if (targetType is InterpretedExtensionType ||
                (targetType is AppliedRuntimeType &&
                    targetType.baseType is InterpretedExtensionType)) {
              result = valueHasRuntimeType(expressionValue, targetType);
            } else if (targetType is TypeParameter) {
              // `value is T` / `value is! T` where `T` is a type parameter of
              // the enclosing class or function. Without this the operand fell
              // through to the "not found or is not a <host type>" throw, which
              // broke every generic body that guards with `key is! K` (e.g.
              // `package:collection`'s `CanonicalizedMap._isValidKey`, reached
              // from `http_parser`'s `MediaType`). The interpreter does not
              // recover the concrete type argument an instance was built with
              // in all cases, so fall back to the parameter's declared bound:
              // an unbounded `T` accepts anything, a bounded `T extends X`
              // accepts a value assignable to `X`.
              final bound = targetType.bound;
              if (bound == null) {
                result = true;
              } else {
                final valueType = environment.getRuntimeType(expressionValue);
                result =
                    valueType != null &&
                    valueType.isSubtypeOf(bound, value: expressionValue);
              }
            } else if (targetType is FunctionTypedefType) {
              final typeArgNodes = typeNode.typeArguments?.arguments;
              final resolvedArgs = <RuntimeType>[
                if (typeArgNodes != null)
                  for (final argNode in typeArgNodes)
                    _resolveTypeAnnotation(argNode),
              ];
              // An uninstantiated method/function type parameter (no explicit
              // type arguments at the call site) instantiates to its bound,
              // or `dynamic` when unbounded, when used as a type argument.
              for (var i = 0; i < resolvedArgs.length; i++) {
                var arg = resolvedArgs[i];
                var guard = 0;
                while (arg is TypeParameter && guard++ < 16) {
                  arg = arg.bound ?? const NamedRuntimeType('dynamic');
                }
                resolvedArgs[i] = arg;
              }
              final fnType = targetType.resolveWithArgs(
                resolvedArgs,
                resolver: (node, env) => _resolveTypeAnnotationWithEnvironment(
                  node,
                  env,
                  preserveTypeArguments: true,
                ),
              );
              final valueType = environment.getRuntimeType(expressionValue);
              result =
                  valueType != null &&
                  valueType.isSubtypeOf(fnType, value: expressionValue);
            } else if (targetType is RuntimeType) {
              // Typedefs / structural RuntimeTypes (FunctionRuntimeType,
              // RecordRuntimeType, AppliedRuntimeType, NamedRuntimeType).
              if (targetType.name == 'dynamic' ||
                  targetType.name == 'Object' ||
                  targetType.name == 'Object?') {
                result = true;
              } else if (targetType.name == 'Null' ||
                  targetType.name == 'Never') {
                result = false;
              } else {
                final valueType =
                    environment.appliedRuntimeTypeOf(expressionValue) ??
                    environment.getRuntimeType(expressionValue);
                result =
                    valueType != null &&
                    isDartSubtype(valueType, targetType);
              }
            } else if (targetType is Callable) {
              // SCC64: a callable is never a type, so this is a diagnosis
              // rather than an answer — and until SCC64 the interpreter
              // answered it by CALLING the function, twice, to see whether it
              // returned a `Type`. A type test therefore ran arbitrary host
              // code: `1 is print` surfaced a `RangeError` from inside
              // `print`'s own body, and `1 is identical` reported "identical
              // requires two arguments" as though the type test had arguments.
              //
              // That branch existed for exactly one registration in the whole
              // stdlib — `HttpClientCredentials`, defined as a zero-arity
              // native returning its own `Type` — which SCC64 replaced with a
              // real bridge. No consumer package registers a `Type`-valued
              // native either, so it was one workaround that every other
              // callable fell into rather than a mechanism with one user.
              //
              // `Callable`, not `NativeFunction`: an interpreted function
              // reached the `else` below and got "not found or is not a int",
              // which names the OPERAND's type and so reads as though the
              // operand were at fault. Both halves of the same mistake now
              // give the same sentence.
              throw RuntimeD4rtException(
                "'$typeName' is a function, not a type, so it cannot be used "
                "on the right-hand side of 'is'.",
              );
            } else {
              throw RuntimeD4rtException(
                "Type '$typeName' not found or is not a ${expressionValue.runtimeType}.",
              );
            }
          } on RuntimeD4rtException catch (e) {
            // Propagate type lookup error
            // Wrap in InternalInterpreterException to be caught correctly
            throw InternalInterpreterD4rtException(
              RuntimeD4rtException("Type check failed: ${e.message}"),
            );
          }
      }
    } else if (typeNode is SGenericFunctionType ||
        typeNode is SRecordTypeAnnotation) {
      // DFUB5: `is (int, {String label})` / `is int Function(int)` — resolve the
      // annotation to a structural Function/Record runtime type and compare it
      // against the value's runtime type (functions expose a
      // callableRuntimeType; records derive a RecordRuntimeType from their
      // fields). Upstream 848f03d.
      final targetType = _resolveTypeAnnotation(typeNode);
      final valueType = environment.getRuntimeType(expressionValue);
      result =
          valueType != null &&
          valueType.isSubtypeOf(targetType, value: expressionValue);
    } else {
      throw UnimplementedD4rtException(
        'Type check for ${typeNode.runtimeType} not implemented.',
      );
    }

    return result;
  }

  /// Recursively check if a CollectionElement represents a map entry.
  /// This handles SForElement, SIfElement, and SMapLiteralEntry directly.
  bool _isMapLiteralElement(SAstNode element) {
    if (element is SMapLiteralEntry) {
      return true;
    } else if (element is SForElement) {
      return _isMapLiteralElement(element.body!);
    } else if (element is SIfElement) {
      return _isMapLiteralElement(element.thenElement!);
    }
    return false;
  }

  @override
  Object? visitSetOrMapLiteral(SSetOrMapLiteral node) {
    // T3 (perf, F4): a const set/map literal is canonical — return the cached
    // instance instead of re-inferring the type, re-evaluating elements and
    // re-allocating an unmodifiable view on every visit.
    if (node.isConst) {
      final cached = _constCollectionCache[node];
      if (cached != null) return cached;
    }

    bool isMap;
    bool typeExplicit = false;

    // Check explicit type arguments first
    if (node.typeArguments != null &&
        node.typeArguments!.arguments.isNotEmpty) {
      isMap = node.typeArguments!.arguments.length == 2;
      typeExplicit = true;
      if (Logger.isDebug) {
        Logger.debug(
          "[SSetOrMapLiteral] Determined type via explicit args: isMap = $isMap",
        );
      }
    } else if (node.isSet && !node.isMap) {
      // DN-PATCH: honor the analyzer-resolved kind. An empty `{}` in a Set
      // context (e.g. `final Set<String> s = {};`) arrives with isSet=true;
      // inferring from (absent) content would misclassify it as a Map, and
      // every Set member access (contains/add/remove/...) would then fail at
      // runtime with "Bridged class 'Map' has no instance method".
      isMap = false;
      typeExplicit = true;
      if (Logger.isDebug) {
        Logger.debug(
          "[SSetOrMapLiteral] Determined type via node flags: isMap = false (isSet)",
        );
      }
    } else if (node.isMap && !node.isSet) {
      // DN-PATCH: same as above, mirrored for Map context.
      isMap = true;
      typeExplicit = true;
      if (Logger.isDebug) {
        Logger.debug(
          "[SSetOrMapLiteral] Determined type via node flags: isMap = true (isMap)",
        );
      }
    } else {
      // No explicit types, infer from content
      isMap = false; // Default to Set if unsure initially
      bool onlySpreads = true;
      SAstNode? firstEffectiveElement;

      for (final element in node.elements) {
        // Check if element (or its inner body) is a SMapLiteralEntry
        if (_isMapLiteralElement(element)) {
          isMap = true;
          onlySpreads = false;
          firstEffectiveElement = element;
          if (Logger.isDebug) {
            Logger.debug(
              "[SSetOrMapLiteral] Determined isMap = true (found SMapLiteralEntry or element containing one).",
            );
          }
          break; // Found a map entry, definitely a map
        }
        if (element is! SSpreadElement && firstEffectiveElement == null) {
          firstEffectiveElement = element;
          onlySpreads = false;
          // If it's an Expression, isMap remains false (it's a Set)
          if (Logger.isDebug) {
            Logger.debug(
              "[SSetOrMapLiteral] Determined isMap = false (found first non-spread Expression).",
            );
          }
        }
        if (element is! SSpreadElement) {
          onlySpreads = false;
        }
      }

      // Handle empty literal or spread-only literal
      if (!typeExplicit) {
        // Re-evaluate if type wasn't explicit
        if (node.elements.isEmpty) {
          isMap = true; // Empty literal defaults to Map
          if (Logger.isDebug) {
            Logger.debug(
              "[SSetOrMapLiteral] Determined isMap = true (empty literal).",
            );
          }
        } else if (onlySpreads) {
          // Only spread elements, no explicit type args. Infer from first spread.
          if (Logger.isDebug) {
            Logger.debug(
              "[SSetOrMapLiteral] Only spreads found. Inferring type from first spread element.",
            );
          }
          final firstSpread = node.elements.first as SSpreadElement;
          final spreadValue = firstSpread.expression!.accept<Object?>(this);
          // Check if the evaluated spread value is a Map or looks like one
          final bridgedInstance = toBridgedInstance(spreadValue);
          if (spreadValue is Map ||
              (bridgedInstance.$2 && bridgedInstance.$1?.nativeObject is Map)) {
            isMap = true;
            if (Logger.isDebug) {
              Logger.debug(
                "[SSetOrMapLiteral]   First spread evaluated to Map. Setting isMap = true.",
              );
            }
          } else {
            isMap = false; // Assume Set otherwise
            if (Logger.isDebug) {
              Logger.debug(
                "[SSetOrMapLiteral]   First spread did not evaluate to Map. Setting isMap = false.",
              );
            }
          }
        } else if (firstEffectiveElement != null &&
            _isMapLiteralElement(firstEffectiveElement)) {
          isMap = true; // Confirmation if first non-spread was entry (or contains one)
        } else {
          isMap = false; // If first non-spread was Expression, it's a Set
        }
      }
    }

    final inConst = node.isConst || _constContextDepth > 0;
    // Create and populate the collection
    final Object collection = isMap ? <Object?, Object?>{} : <Object?>{};

    if (inConst) _constContextDepth++;
    try {
      for (final element in node.elements) {
        try {
          final suspended = _processCollectionElement(
            element,
            collection,
            isMap: isMap,
          );
          if (suspended != null) return suspended;
        } on RuntimeD4rtException catch (e) {
          final literalType = isMap ? "Map" : "Set";
          // Check if error already contains context to avoid duplication
          if (!e.message.contains('in $literalType literal')) {
            // Preserve the original error object: re-wrapping a
            // LateInitializationError (or a bridged TypeError) into a plain
            // RuntimeD4rtException here made `on Error` / Expect.throws<Error>
            // miss it (`{lateFinal = 456}` in a set literal).
            throw RuntimeD4rtException(
              "${e.message} (in $literalType literal)",
              originalException: e,
              originalStackTrace: e.originalStackTrace,
            );
          } else {
            rethrow; // Rethrow original error with context
          }
        }
      }
    } finally {
      if (inConst) _constContextDepth--;
    }

    // If this is a const collection, return a structurally canonicalized
    // unmodifiable version and cache it.
    if (inConst) {
      final typeKey = _constListTypeKey(node.typeArguments);
      final Object canonical = isMap
          ? _canonicalizeConstMap(typeKey, collection as Map<Object?, Object?>)
          : _canonicalizeConstSet(typeKey, collection as Set<Object?>);
      if ((canonical is Map && canonical.isNotEmpty) ||
          (canonical is Set && canonical.isNotEmpty)) {
        _recordLiteralWrittenTypeArguments(canonical, node.typeArguments);
      }
      if (node.isConst) _constCollectionCache[node] = canonical;
      return canonical;
    }

    _recordLiteralWrittenTypeArguments(collection, node.typeArguments);
    return collection;
  }

  Map<Object?, Object?> _canonicalizeConstMap(
    String typeKey,
    Map<Object?, Object?> map,
  ) {
    final effectiveKey = map.isEmpty
        ? ''
        : (typeKey.isEmpty
              ? '${_inferConstElementTypeName(map.keys)},${_inferConstElementTypeName(map.values)}'
              : typeKey);
    final bucket = _canonicalConstMaps.putIfAbsent(
      effectiveKey,
      () => <Map<Object?, Object?>>[],
    );
    for (final existing in bucket) {
      if (existing.length == map.length) {
        var same = true;
        final ea = existing.entries.toList();
        final eb = map.entries.toList();
        for (var i = 0; i < ea.length; i++) {
          if (!identical(ea[i].key, eb[i].key) ||
              !identical(ea[i].value, eb[i].value)) {
            same = false;
            break;
          }
        }
        if (same) return existing;
      }
    }
    final canonical = Map<Object?, Object?>.unmodifiable(map);
    bucket.add(canonical);
    return canonical;
  }

  Set<Object?> _canonicalizeConstSet(String typeKey, Set<Object?> set) {
    final effectiveKey = set.isEmpty
        ? ''
        : (typeKey.isEmpty ? _inferConstElementTypeName(set) : typeKey);
    final bucket = _canonicalConstSets.putIfAbsent(
      effectiveKey,
      () => <Set<Object?>>[],
    );
    for (final existing in bucket) {
      if (existing.length == set.length) {
        var same = true;
        final ea = existing.toList();
        final eb = set.toList();
        for (var i = 0; i < ea.length; i++) {
          if (!identical(ea[i], eb[i])) {
            same = false;
            break;
          }
        }
        if (same) return existing;
      }
    }
    final canonical = Set<Object?>.unmodifiable(set);
    bucket.add(canonical);
    return canonical;
  }

  // Resolve TypeAnnotation AST node to RuntimeType
  RuntimeType _resolveTypeAnnotation(
    SAstNode? typeNode, {
    bool isAsync = false,
    bool preserveTypeArguments = false,
  }) {
    return _resolveTypeAnnotationWithEnvironment(
      typeNode,
      environment,
      isAsync: isAsync,
      preserveTypeArguments: preserveTypeArguments,
    );
  }

  /// Wraps [resolved] in a [NullableRuntimeType] when the annotation node
  /// that produced it was written with `?`.
  ///
  /// The resolvers historically returned the bare class a name stands for
  /// and left each caller to re-read the node's `?` — which works for a
  /// direct binding (`int? x`) but loses nullability the moment the type
  /// is stored as a VALUE: a type argument (`f<int?>(null)` bound `T` to
  /// plain `int` and refused null), an applied argument (`List<int?>`), a
  /// record field. Carrying the `?` on the type itself (as
  /// [NullableRuntimeType] was built for) makes those agree. Top types and
  /// `Null` itself are already nullable and stay unwrapped.
  RuntimeType _wrapNullableType(
    STypeAnnotation? typeNode,
    RuntimeType resolved,
  ) {
    if (typeNode == null || !typeNode.isNullable) {
      return normalizeRuntimeType(resolved);
    }
    if (resolved is NullableRuntimeType) return normalizeRuntimeType(resolved);
    final name = resolved.name;
    if (name == 'dynamic' ||
        name == 'void' ||
        name == 'Null' ||
        name.endsWith('?')) {
      return normalizeRuntimeType(resolved);
    }
    return normalizeRuntimeType(NullableRuntimeType(resolved));
  }

  /// Expands a named-type typedef alias (`typedef A<S extends num> = B<S, C>`)
  /// for a use-site annotation [useNode], substituting explicit type
  /// arguments or instantiate-to-bounds for omitted ones.
  RuntimeType? _resolveNamedTypedefAlias(
    STypedefDeclaration aliasDecl,
    SNamedType useNode,
    Environment env, {
    bool preserveTypeArguments = false,
  }) {
    final target = aliasDecl.type;
    if (target is! SNamedType) return null;
    final aliasName = aliasDecl.name?.name ?? '';
    if (aliasName.isNotEmpty && !_resolvingTypeAliases.add(aliasName)) {
      return null;
    }
    try {
      final params =
          aliasDecl.typeParameters?.typeParameters ?? const <STypeParameter>[];
      final useArgs =
          useNode.typeArguments?.arguments ?? const <STypeAnnotation>[];
      final aliasEnv = Environment(enclosing: env);
      // Placeholders first so bounds can reference sibling parameters.
      for (final tp in params) {
        final name = tp.name?.name;
        if (name != null && name.isNotEmpty) {
          aliasEnv.define(name, TypeParameter(name));
        }
      }
      for (var i = 0; i < params.length; i++) {
        final tp = params[i];
        final name = tp.name?.name;
        if (name == null || name.isEmpty) continue;
        RuntimeType? bound;
        if (tp.bound != null) {
          try {
            bound = _resolveTypeAnnotationWithEnvironment(
              tp.bound,
              aliasEnv,
              preserveTypeArguments: true,
            );
          } catch (_) {
            bound = null;
          }
          aliasEnv.define(name, TypeParameter(name, bound: bound));
        }
        RuntimeType arg;
        if (i < useArgs.length) {
          try {
            arg = _resolveTypeAnnotationWithEnvironment(
              useArgs[i],
              env,
              preserveTypeArguments: true,
            );
          } catch (_) {
            arg = bound ?? const NamedRuntimeType('dynamic');
          }
        } else {
          arg = bound ?? const NamedRuntimeType('dynamic');
        }
        aliasEnv.define(name, arg);
      }
      return _resolveTypeAnnotationWithEnvironment(
        target,
        aliasEnv,
        preserveTypeArguments: true,
      );
    } finally {
      if (aliasName.isNotEmpty) _resolvingTypeAliases.remove(aliasName);
    }
  }

  // Resolve TypeAnnotation AST node to RuntimeType using a specific environment
  RuntimeType _resolveTypeAnnotationWithEnvironment(
    SAstNode? typeNode,
    Environment env, {
    bool isAsync = false,
    bool preserveTypeArguments = false,
  }) {
    if (typeNode == null) {
      return const NamedRuntimeType('dynamic');
    }
    if (typeNode is SNamedType) {
      String typeName;
      if (isAsync &&
          typeNode.name?.name == 'Future' &&
          typeNode.typeArguments != null) {
        // For async functions with Future<T> return type, unwrap to T
        final typeArgs = typeNode.typeArguments!.arguments;
        if (typeArgs.isNotEmpty) {
          // Recursively resolve the inner type argument
          return _resolveTypeAnnotationWithEnvironment(typeArgs.first, env);
        }
        typeName = typeNode.name!.name;
      } else {
        typeName = typeNode.name?.name ?? 'dynamic';
      }
      if (typeName.contains('<') && typeName.contains('>')) {
        typeName = typeName.substring(0, typeName.indexOf('<'));
      }
      // GEN-100c: Handle import-prefixed type annotations (e.g., ui.StrutStyle, math.Point)
      if (typeNode.importPrefix != null) {
        typeName = '${typeNode.importPrefix!.name}.$typeName';
      }
      if (typeName == "void") {
        // void is not a valid type literal expression; use Null as runtime placeholder
        return canonicalVoidType;
      }
      if (Logger.isDebug) {
        Logger.debug("[ResolveType] Resolving SNamedType: $typeName");
      }
      if (typeName == 'FutureOr') {
        // `FutureOr<T>` is a union, not a nominal class: resolve the argument
        // and model the union explicitly (see [FutureOrRuntimeType]). A bare
        // `FutureOr` means `FutureOr<dynamic>`.
        final typeArgs = typeNode.typeArguments?.arguments;
        final inner = (typeArgs != null && typeArgs.isNotEmpty)
            ? _resolveTypeAnnotationWithEnvironment(
                typeArgs.first,
                env,
                preserveTypeArguments: preserveTypeArguments,
              )
            : const NamedRuntimeType('dynamic');
        return _wrapNullableType(
          typeNode,
          normalizeRuntimeType(FutureOrRuntimeType(inner)),
        );
      }
      final aliasDecl = env.lookupTypeAlias(typeName);
      if (aliasDecl != null && aliasDecl.type is SNamedType) {
        final expanded = _resolveNamedTypedefAlias(
          aliasDecl,
          typeNode,
          env,
          preserveTypeArguments: preserveTypeArguments,
        );
        if (expanded != null) {
          return _wrapNullableType(typeNode, expanded);
        }
      }
      try {
        final resolved = env.get(typeName);
        if (resolved is FunctionTypedefType) {
          final typeArgNodes = typeNode.typeArguments?.arguments;
          final resolvedArgs = <RuntimeType>[
            if (typeArgNodes != null)
              for (final argNode in typeArgNodes)
                _resolveTypeAnnotationWithEnvironment(
                  argNode,
                  env,
                  preserveTypeArguments: true,
                ),
          ];
          return _wrapNullableType(
            typeNode,
            resolved.resolveWithArgs(
              resolvedArgs,
              resolver: (node, e) => _resolveTypeAnnotationWithEnvironment(
                node,
                e,
                preserveTypeArguments: true,
              ),
            ),
          );
        }
        if (resolved is RuntimeType) {
          if (preserveTypeArguments &&
              (resolved is BridgedClass || resolved is InterpretedClass)) {
            final typeArgNodes = typeNode.typeArguments?.arguments;
            if (typeArgNodes != null && typeArgNodes.isNotEmpty) {
              final resolvedArgs = <RuntimeType>[];
              for (final argNode in typeArgNodes) {
                try {
                  resolvedArgs.add(
                    _resolveTypeAnnotationWithEnvironment(
                      argNode,
                      env,
                      preserveTypeArguments: true,
                    ),
                  );
                } catch (_) {
                  resolvedArgs.add(const NamedRuntimeType('dynamic'));
                }
              }
              return _wrapNullableType(
                typeNode,
                AppliedRuntimeType(resolved, resolvedArgs),
              );
            }
            // Dart raw type instantiation: a bare generic class reference
            // denotes its instantiate-to-bound type (`C` = `C<A>` for
            // `class C<T extends A>`, `List` = `List<dynamic>`).
            if (resolved is InterpretedClass &&
                resolved.typeParameterNames.isNotEmpty) {
              return _wrapNullableType(
                typeNode,
                AppliedRuntimeType(
                  resolved,
                  resolved.instantiateToBoundsTypeArguments(),
                ),
              );
            }
            if (resolved is BridgedClass && resolved.typeParameterCount > 0) {
              return _wrapNullableType(
                typeNode,
                AppliedRuntimeType(
                  resolved,
                  List<RuntimeType>.filled(
                    resolved.typeParameterCount,
                    const NamedRuntimeType('dynamic'),
                  ),
                ),
              );
            }
          }
          if (Logger.isDebug) {
            Logger.debug(
              "[ResolveType]   Resolved to RuntimeType: ${resolved.name}",
            );
          }
          return _wrapNullableType(typeNode, resolved);
        } else {
          throw RuntimeD4rtException(
            "Symbol '$typeName' resolved to non-type value: $resolved",
          );
        }
      } on RuntimeD4rtException {
        // Handle special case: 'dynamic' type doesn't exist in environment usually
        if (typeName == 'dynamic') {
          if (Logger.isDebug) {
            Logger.debug("[ResolveType]   Resolved to dynamic (special case)");
          }
          // Need a representation for dynamic. Using a placeholder for now.
          // Ideally, have a predefined DynamicRuntimeType() instance.
          return const NamedRuntimeType('dynamic');
        }
        if (typeName == 'Record') {
          return _wrapNullableType(
            typeNode,
            BridgedClass(nativeType: Record, name: 'Record'),
          );
        }
        if (typeName == 'Function') {
          return _wrapNullableType(
            typeNode,
            BridgedClass(nativeType: Function, name: 'Function'),
          );
        }
        throw RuntimeD4rtException("Type '$typeName' not found.");
      }
    } else if (typeNode is SRecordTypeAnnotation) {
      // DFUB5: resolve record type annotations like `(int, int)` or
      // `(int, {String name})` into a structural RecordRuntimeType so `is`/`as`
      // and return-type checks can compare shape + field types (upstream
      // 848f03d). Nested field types resolve recursively through this same
      // resolver (so import-prefixed field types keep working).
      if (Logger.isDebug) {
        Logger.debug(
          "[ResolveType] Resolving SRecordTypeAnnotation: ${typeNode.toString()}",
        );
      }
      final positional = <RuntimeType>[
        for (final field in typeNode.positionalFields)
          _resolveTypeAnnotationWithEnvironment(field.type, env),
      ];
      final named = <String, RuntimeType>{};
      for (final field in typeNode.namedFields) {
        named[field.name?.name ?? ''] = _resolveTypeAnnotationWithEnvironment(
          field.type,
          env,
        );
      }
      return _wrapNullableType(
        typeNode,
        RecordRuntimeType(
          positionalFieldTypes: positional,
          namedFieldTypes: named,
        ),
      );
    } else if (typeNode is SGenericFunctionType) {
      // DFUB5: resolve function type annotations like `int Function(int)` into a
      // structural FunctionRuntimeType (upstream 848f03d), replacing the coarse
      // `Function` placeholder so `is`/return checks compare parameter + return
      // types.
      if (Logger.isDebug) {
        Logger.debug(
          "[ResolveType] Resolving SGenericFunctionType: ${typeNode.toString()}",
        );
      }
      return _wrapNullableType(
        typeNode,
        _functionRuntimeTypeFromParts(
          typeNode.returnType,
          typeNode.parameters,
          env,
          typeParameters: typeNode.typeParameters,
        ),
      );
    } else {
      Logger.error(
        "[ResolveType] Unsupported TypeAnnotation type: ${typeNode.runtimeType}",
      );
      throw UnimplementedD4rtException(
        "Type resolution for ${typeNode.runtimeType} not implemented yet.",
      );
    }
  }

  /// DFUB5: build a [FunctionRuntimeType] from a return-type node and a formal
  /// parameter list, splitting required-positional / optional-positional /
  /// named parameters and resolving each parameter type through the shared
  /// resolver. Used for `SGenericFunctionType` annotations.
  FunctionRuntimeType _functionRuntimeTypeFromParts(
    SAstNode? returnTypeNode,
    SFormalParameterList? parameters,
    Environment env, {
    STypeParameterList? typeParameters,
  }) {
    final effectiveEnv =
        (typeParameters != null && typeParameters.typeParameters.isNotEmpty)
        ? Environment(enclosing: env)
        : env;
    final tpNames = <String>[];
    final tpBounds = <RuntimeType?>[];
    if (typeParameters != null) {
      for (final tp in typeParameters.typeParameters) {
        final tpName = tp.name?.name ?? '';
        tpNames.add(tpName);
        if (tpName.isNotEmpty) {
          effectiveEnv.define(tpName, TypeParameter(tpName));
        }
      }
      for (final tp in typeParameters.typeParameters) {
        final tpName = tp.name?.name ?? '';
        if (tpName.isEmpty) continue;
        RuntimeType? bound;
        if (tp.bound != null) {
          try {
            bound = _resolveTypeAnnotationWithEnvironment(
              tp.bound,
              effectiveEnv,
              preserveTypeArguments: true,
            );
          } catch (_) {
            bound = null;
          }
        }
        effectiveEnv.define(tpName, TypeParameter(tpName, bound: bound));
      }
      for (final tp in typeParameters.typeParameters) {
        final tpName = tp.name?.name ?? '';
        final binding = tpName.isEmpty
            ? null
            : effectiveEnv.readBinding(tpName);
        tpBounds.add(binding is TypeParameter ? binding.bound : null);
      }
    }
    final returnType = _resolveTypeAnnotationWithEnvironment(
      returnTypeNode,
      effectiveEnv,
      preserveTypeArguments: true,
    );
    final positional = <RuntimeType>[];
    final optionalPositional = <RuntimeType>[];
    final named = <String, RuntimeType>{};
    final requiredNamed = <String>{};
    if (parameters != null) {
      for (final param in parameters.parameters) {
        final paramType = _resolveFormalParameterRuntimeType(
          param,
          effectiveEnv,
        );
        if (param.isNamed) {
          final name = _formalParameterName(param) ?? '';
          named[name] = paramType;
          if (param.isRequired) requiredNamed.add(name);
        } else if (param.isOptional) {
          optionalPositional.add(paramType);
        } else {
          positional.add(paramType);
        }
      }
    }
    return FunctionRuntimeType(
      returnType: returnType,
      positionalParameterTypes: positional,
      optionalPositionalParameterTypes: optionalPositional,
      namedParameterTypes: named,
      requiredNamedParameters: requiredNamed,
      typeParameterNames: tpNames,
      typeParameterBounds: tpBounds,
      typeParameterCount: tpNames.length,
    );
  }

  /// DFUB5: the declared name of a formal parameter. The 0.3 model has one
  /// parameter node kind, so no unwrapping is needed.
  String? _formalParameterName(SFormalParameter param) => param.name?.name;

  /// DFUB5: resolve the declared type of a single formal parameter to a
  /// [RuntimeType], falling back to `dynamic` when the parameter has no
  /// annotation or the annotation cannot be resolved.
  RuntimeType _resolveFormalParameterRuntimeType(
    SFormalParameter param,
    Environment env,
  ) {
    if (param.functionTypedSuffix != null) {
      return functionTypedFormalParameterRuntimeType(
            param,
            env,
            (node, e) => _resolveTypeAnnotationWithEnvironment(
              node,
              e,
              preserveTypeArguments: true,
            ),
          ) ??
          const NamedRuntimeType('dynamic');
    }
    final STypeAnnotation? typeNode = param.type;
    if (typeNode == null) {
      return const NamedRuntimeType('dynamic');
    }
    try {
      return _resolveTypeAnnotationWithEnvironment(
        typeNode,
        env,
        preserveTypeArguments: true,
      );
    } catch (_) {
      return const NamedRuntimeType('dynamic');
    }
  }

  bool get inConstContext => _constContextDepth > 0;

  Object? canonicalizeConstInstance(Object? created) =>
      _canonicalizeConstInstance(created);

  static const Object _canonicalConstObject = Object();

  Object? _canonicalizeConstInstance(Object? created, {SAstNode? sourceNode}) {
    if (created != null && created.runtimeType == Object) {
      return _canonicalConstObject;
    }
    if (created is BridgedInstance &&
        created.nativeObject.runtimeType == Object) {
      return _canonicalConstObject;
    }
    if (created is! InterpretedInstance) return created;
    // Key by declaration identity + the generation of the code containing
    // the `const` literal. After a hot reload reshapes a const class, code
    // from the older generation (a suspended frame) still denotes the
    // pre-reload canonical instance, while new code denotes an instance of
    // the reshaped class — matching the VM's per-generation const pools.
    final nodeGeneration = sourceNode == null
        ? 0
        : (declarationRegistry?.astNodeGeneration(sourceNode) ?? 0);
    final bucketKey = '${created.klass.declarationIdentity}#$nodeGeneration';
    final bucket = _canonicalConstInstances.putIfAbsent(
      bucketKey,
      () => <InterpretedInstance>[],
    );
    final createdShape = created.fieldNamesSnapshot;

    // Detect if a hot reload reshaped this class's field count within the
    // same bucket; if so, fall back to the exact `onlyFields` linear scan.
    if (bucket.isNotEmpty &&
        !_canonicalConstShapeReshaped.contains(bucketKey)) {
      final firstShape = _constShapeByInstance[bucket.first];
      if (firstShape != null && firstShape.length != createdShape.length) {
        _canonicalConstShapeReshaped.add(bucketKey);
      }
    }

    if (!_canonicalConstShapeReshaped.contains(bucketKey)) {
      final byHash = _canonicalConstInstancesByHash.putIfAbsent(
        bucketKey,
        () => <int, List<InterpretedInstance>>{},
      );
      final h = created.constCanonicalHash;
      final hashBucket = byHash.putIfAbsent(h, () => <InterpretedInstance>[]);
      for (final existing in hashBucket) {
        if (existing.isConstIdenticalTo(
          created,
          onlyFields: _constShapeByInstance[existing],
        )) {
          return existing;
        }
      }
      hashBucket.add(created);
      bucket.add(created);
      _constShapeByInstance[created] = createdShape;
      return created;
    }

    for (final existing in bucket) {
      // Compare only the fields the existing instance was created with:
      // after a reload adds a field, slot flushing may have materialized
      // that field as null on the pre-reload instance, and it must not
      // defeat identity with a post-reload creation carrying the new
      // field's initializer value.
      if (existing.isConstIdenticalTo(
        created,
        onlyFields: _constShapeByInstance[existing],
      )) {
        return existing;
      }
    }
    bucket.add(created);
    _constShapeByInstance[created] = createdShape;
    return created;
  }

  @override
  Object? visitInstanceCreationExpression(SInstanceCreationExpression node) {
    final inConst = node.isConst || _constContextDepth > 0;
    if (node.isConst) {
      final cached = _constInstanceCache[node];
      if (cached != null) {
        if (!identical(cached, _kNotCacheable)) return cached;
      } else {
        final cacheable =
            !_hasTypeParameterInTypeArgs(
              node.constructorName?.type?.typeArguments,
            ) &&
            _areArgsPureConst(node.argumentList);
        if (cacheable) {
          _constContextDepth++;
          Object? created;
          try {
            created = _canonicalizeConstInstance(
              _evaluateInstanceCreationExpression(node),
              sourceNode: node,
            );
          } finally {
            _constContextDepth--;
          }
          if (created != null && created is! AsyncSuspensionRequest) {
            _constInstanceCache[node] = created;
          }
          return created;
        }
        _constInstanceCache[node] = _kNotCacheable;
      }
    }
    if (inConst) {
      _constContextDepth++;
      try {
        return _canonicalizeConstInstance(
          _evaluateInstanceCreationExpression(node),
          sourceNode: node,
        );
      } finally {
        _constContextDepth--;
      }
    }
    return _evaluateInstanceCreationExpression(node);
  }

  Object? _evaluateInstanceCreationExpression(
    SInstanceCreationExpression node,
  ) {
    final constructorNameNode = node.constructorName!.type;

    // Resolve class name and named constructor, handling unresolved AST
    // ambiguity where the parser can't distinguish ClassName.namedCtor(...)
    // from importPrefix.ClassName(...). In unresolved AST, ClassName goes
    // into SNamedType.importPrefix and namedCtor goes into SNamedType.name,
    // with SConstructorName.name being null.
    String constructorName;
    String? namedConstructorPart;
    String? resolvedImportPrefix; // Track real import prefix for resolution

    if (node.constructorName!.name != null) {
      // Resolved form: type.name = class, constructorName.name = named ctor
      // May also have importPrefix for prefix.ClassName.namedCtor() calls
      constructorName = constructorNameNode!.name!.name;
      namedConstructorPart = node.constructorName!.name!.name;
      if (constructorNameNode.importPrefix != null) {
        resolvedImportPrefix = constructorNameNode.importPrefix!.name;
      }
    } else if (constructorNameNode!.importPrefix != null) {
      // Unresolved ambiguity: check if importPrefix is actually a class name.
      // Use non-throwing lookup to avoid allocating a D4rtException + guest
      // stack trace on every import-prefixed constructor call.
      final possibleClassName = constructorNameNode.importPrefix!.name;
      final possibleType = environment.lookup(possibleClassName);
      if (possibleType is InterpretedClass ||
          possibleType is BridgedClass ||
          possibleType is InterpretedExtensionType) {
        // importPrefix was actually the class name, name is the named ctor
        constructorName = possibleClassName;
        namedConstructorPart = constructorNameNode.name!.name;
      } else {
        // It really is a prefix.ClassName() call
        constructorName = constructorNameNode.name!.name;
        resolvedImportPrefix = constructorNameNode.importPrefix!.name;
        namedConstructorPart = null;
      }
    } else {
      // Simple: ClassName() with no prefix, no named constructor
      constructorName = constructorNameNode.name!.name;
      namedConstructorPart = null;
    }

    if (Logger.isDebug) {
      Logger.debug(
        "[InstanceCreation] Creating instance of '$constructorName'${namedConstructorPart != null ? '.$namedConstructorPart' : ''}",
      );
    }

    // Resolve the type — use prefix if present so that e.g. ui.StrutStyle
    // resolves through the dart:ui prefixed environment, not the current scope.
    final lookupName = resolvedImportPrefix != null
        ? '$resolvedImportPrefix.$constructorName'
        : constructorName;
    Object? typeValue;
    try {
      typeValue = environment.get(lookupName);
    } on DeferredLibraryNotLoadedD4rtException {
      rethrow;
    } on RuntimeD4rtException {
      throw RuntimeD4rtException(
        "Type '$constructorName' not found for instantiation.",
      );
    }

    // Check the resolved type
    if (typeValue is InterpretedClass) {
      // CASE 1: InterpretedClass
      final klass = typeValue;
      if (Logger.isDebug) {
        Logger.debug(
          "[InstanceCreation]   Type resolved to InterpretedClass: '$constructorName'",
        );
      }

      // RC-3: If the interpreted class extends a bridged type that has a
      // registered interface proxy (e.g. StatefulWidget, StatelessWidget),
      // convert the InterpretedInstance to its native proxy so that runtime
      // type checks like `is Widget` pass naturally.
      Object applyInterfaceProxy(InterpretedInstance instance) {
        return D4.tryCreateInterfaceProxyWithVisitor<Object>(instance, this) ??
            instance;
      }

      // Find and call the constructor (interpreted)
      final constructorLookupName =
          (namedConstructorPart == null || namedConstructorPart == 'new')
          ? ''
          : namedConstructorPart; // Use '' for default
      final constructor = klass.findConstructor(constructorLookupName);

      if (constructor == null) {
        if (constructorLookupName.isEmpty && klass.constructors.isEmpty) {
          // Implicit default zero-argument generative constructor.
          if (klass.isAbstract) {
            throw RuntimeD4rtException(
              "Cannot instantiate abstract class '$constructorName'.",
            );
          }

          final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
          if (evaluationResult is AsyncSuspensionRequest) {
            return evaluationResult; // Propagate suspension
          }
          final (positionalArgs, namedArgs) =
              evaluationResult as (List<Object?>, Map<String, Object?>);
          if (positionalArgs.isNotEmpty || namedArgs.isNotEmpty) {
            throw RuntimeD4rtException(
              "Class '$constructorName' does not have an unnamed constructor that accepts arguments.",
            );
          }

          List<RuntimeType>? evaluatedTypeArguments;
          final typeArgsNode = node.constructorName!.type!.typeArguments;
          if (typeArgsNode != null) {
            evaluatedTypeArguments = typeArgsNode.arguments
                .map(
                  (typeNode) => _resolveTypeAnnotation(
                    typeNode,
                    preserveTypeArguments: true,
                  ),
                )
                .toList();
          }

          try {
            final instance = klass.createAndInitializeInstance(
              this,
              evaluatedTypeArguments,
            );
            // Invoke implicit super() along the superclass chain until an
            // explicit default generative constructor (which runs its own
            // super chain) or bridged superclass is reached.
            InterpretedClass? superCursor = klass.superclass;
            while (superCursor != null) {
              final defaultSuperConstructor = superCursor.findConstructor('');
              if (defaultSuperConstructor != null &&
                  !defaultSuperConstructor.isFactory) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[InstanceCreation] Calling implicit super() on '${superCursor.name}' for '$constructorName'",
                  );
                }
                defaultSuperConstructor
                    .bind(instance)
                    .call(this, const [], const {});
                break;
              }
              if (superCursor.constructors.isNotEmpty) {
                throw RuntimeD4rtException(
                  "Superclass '${superCursor.name}' does not have an unnamed generative constructor for implicit super() call from '${klass.name}'.",
                );
              }
              if (superCursor.bridgedSuperclass != null &&
                  instance.bridgedSuperObject == null) {
                final defaultBridgedCtor = superCursor.bridgedSuperclass!
                    .findConstructorAdapter('');
                if (defaultBridgedCtor != null) {
                  try {
                    instance.bridgedSuperObject = defaultBridgedCtor(
                      this,
                      const [],
                      const {},
                    );
                  } catch (e) {
                    Logger.error(
                      "[InstanceCreation] Error during implicit bridged super() for '$constructorName': $e",
                    );
                  }
                }
              }
              superCursor = superCursor.superclass;
            }
            if (klass.bridgedSuperclass != null &&
                instance.bridgedSuperObject == null) {
              final defaultBridgedCtor = klass.bridgedSuperclass!
                  .findConstructorAdapter('');
              if (defaultBridgedCtor != null) {
                try {
                  instance.bridgedSuperObject = defaultBridgedCtor(
                    this,
                    const [],
                    const {},
                  );
                } catch (e) {
                  Logger.error(
                    "[InstanceCreation] Error during implicit bridged super() for '$constructorName': $e",
                  );
                }
              }
            }
            return applyInterfaceProxy(instance);
          } on RuntimeD4rtException catch (e) {
            throw RuntimeD4rtException(
              "Constructor execution error for '$constructorName.': ${e.message}",
              originalStackTrace: e.originalStackTrace,
              originalException: e.originalException,
            );
          }
        }
        throw RuntimeD4rtException(
          "Class '$constructorName' does not have a constructor named '$constructorLookupName'.",
        );
      }

      // G-DOV2-3 FIX: Check if the class is abstract AFTER finding the constructor
      // Factory constructors are allowed on abstract classes
      if (klass.isAbstract && !constructor.isFactory) {
        throw RuntimeD4rtException(
          "Cannot instantiate abstract class '$constructorName'.",
        );
      }

      // Evaluate the arguments (preserving outer context type args for this ctor)
      final savedCtorArgsCtx = saveAndClearContextTypeArgs();
      final Object? evaluationResult;
      try {
        evaluationResult = _evaluateArgumentsAsync(node.argumentList);
      } finally {
        restoreContextTypeArgs(savedCtorArgsCtx);
      }
      if (evaluationResult is AsyncSuspensionRequest) {
        return evaluationResult; // Propagate suspension
      }
      final (positionalArgs, namedArgs) =
          evaluationResult as (List<Object?>, Map<String, Object?>);

      try {
        // Evaluate the type arguments
        List<RuntimeType>? evaluatedTypeArguments;
        final typeArgsNode = node.constructorName!.type!.typeArguments;
        final rawTypeArgs = typeArgsNode != null
            ? typeArgsNode.arguments
                  .map(
                    (typeNode) => _resolveTypeAnnotation(
                      typeNode,
                      preserveTypeArguments: true,
                    ),
                  )
                  .toList()
            : null;
        if (typeArgsNode != null) {
          _contextTypeArgs = null;
        }
        final aliasDecl = environment.lookupTypeAlias(constructorName);
        if (aliasDecl != null && aliasDecl.type is SNamedType) {
          final ctxName = _contextTypeName;
          final targetType = aliasDecl.type as SNamedType;
          final targetName = targetType.name?.name;
          final aliasParamNames =
              aliasDecl.typeParameters?.typeParameters
                  .map((tp) => tp.name?.name)
                  .whereType<String>()
                  .toSet() ??
              const <String>{};
          final isBareParamAlias =
              targetType.typeArguments?.arguments.every(
                (a) =>
                    a is SNamedType &&
                    (a.typeArguments?.arguments.isEmpty ?? true) &&
                    aliasParamNames.contains(a.name?.name),
              ) ??
              false;
          if (rawTypeArgs == null &&
              isBareParamAlias &&
              ctxName != null &&
              ctxName != constructorName &&
              ctxName == targetName) {
            evaluatedTypeArguments = consumeContextTypeArgs(
              klass.typeParameterNames.length,
            );
          } else {
            final ctxArgs = rawTypeArgs == null
                ? consumeContextTypeArgs(
                    aliasDecl.typeParameters?.typeParameters.length ?? 0,
                  )
                : null;
            final inferredArgs = rawTypeArgs == null
                ? _aliasArgsFromInferred(
                    aliasDecl,
                    _inferAliasArgsFromRuntimeArgs(
                      aliasDecl,
                      positionalArgs,
                      namedArgs,
                    ),
                  )
                : null;
            final aliasArgs = rawTypeArgs ?? inferredArgs ?? ctxArgs;
            if (aliasArgs != null || !isBareParamAlias) {
              evaluatedTypeArguments = _expandTypeAliasArgs(
                aliasDecl,
                aliasArgs,
                klass.typeParameterNames.length,
              );
            }
          }
        } else if (rawTypeArgs != null) {
          evaluatedTypeArguments = rawTypeArgs;
        } else {
          evaluatedTypeArguments = consumeContextTypeArgs(
            klass.typeParameterNames.length,
          );
        }

        // Handle factory constructors differently from regular constructors
        if (constructor.isFactory) {
          // Factory constructors don't need a pre-created instance
          // They are responsible for creating and returning their own instance
          if (Logger.isDebug) {
            Logger.debug(
              "[InstanceCreation] Calling factory constructor '$constructorLookupName'",
            );
          }

          // Call the factory constructor directly without creating an instance first
          // The factory will create its own instance and return it
          final result = constructor.call(
            this,
            positionalArgs,
            namedArgs,
            evaluatedTypeArguments,
          );

          // Factory constructors should return an instance of the expected type
          // (or any subtype — subclass, implementing class, mixin, or proxy).
          if (result == null) {
            return null;
          } else if (result is InterpretedInstance &&
              (result.klass.isSameClassAs(klass) ||
                  result.klass.isSubtypeOf(klass))) {
            return applyInterfaceProxy(result);
          } else if (result is D4InterpretedProxy) {
            final inner = result.d4rtInstance;
            if (inner is InterpretedInstance &&
                (inner.klass.isSameClassAs(klass) ||
                    inner.klass.isSubtypeOf(klass))) {
              return result;
            }
            throw RuntimeD4rtException(
              "Factory constructor '$constructorLookupName' returned an instance of '${result.runtimeType}' but expected '$constructorName'.",
            );
          } else if (result is BridgedInstance &&
              (result.bridgedClass.isSubtypeOf(klass) ||
                  klass.isSubtypeOf(result.bridgedClass))) {
            return result;
          } else if (result is InterpretedInstance) {
            throw RuntimeD4rtException(
              "Factory constructor '$constructorLookupName' returned an instance of '${result.klass.name}' but expected '$constructorName'.",
            );
          } else {
            // Native value returned by a factory constructor whose class
            // implements/extends a bridged type (e.g. redirecting factory to a
            // bridged class returning a native object).
            final bridged = toBridgedInstance(result);
            if (bridged.$2 &&
                (bridged.$1!.bridgedClass.isSubtypeOf(klass) ||
                    klass.isSubtypeOf(bridged.$1!.bridgedClass))) {
              return result;
            }
            throw RuntimeD4rtException(
              "Factory constructor '$constructorLookupName' must return an instance, but returned ${result.runtimeType}.",
            );
          }
        } else {
          // Regular constructors: create instance first, then call constructor
          if (Logger.isDebug) {
            Logger.debug(
              "[InstanceCreation] Calling regular constructor '$constructorLookupName'",
            );
          }

          // Create and initialize the fields, passing the type arguments
          final effectiveCtorTypeArgs =
              (evaluatedTypeArguments != null &&
                  evaluatedTypeArguments.isNotEmpty)
              ? evaluatedTypeArguments
              : (consumeContextTypeArgs(klass.typeParameterNames.length) ??
                    klass.inferConstructorTypeArguments(
                      this,
                      constructor,
                      positionalArgs,
                      namedArgs,
                    ));
          final instance = klass.createAndInitializeInstance(
            this,
            effectiveCtorTypeArgs,
          );
          // Bind 'this' and call the constructor logic
          final boundConstructor = constructor.bind(instance);
          boundConstructor.call(
            this,
            positionalArgs,
            namedArgs,
            effectiveCtorTypeArgs,
          );
          // The constructor call returns the instance
          return applyInterfaceProxy(instance);
        }
      } on ReturnException catch (e) {
        // Handle return exceptions (applies to both factory and regular constructors)
        if (constructor.isFactory) {
          // For factory constructors, the return value is the actual result
          final factoryResult = e.value;
          if (factoryResult is InterpretedInstance) {
            return applyInterfaceProxy(factoryResult);
          }
          return factoryResult;
        } else {
          // For regular constructors, check if returned value is valid
          if (e.value != null && e.value is InterpretedInstance) {
            final instance = e.value as InterpretedInstance; // Explicit cast
            if (instance.klass.isSameClassAs(klass)) {
              // Check on the casted instance
              return applyInterfaceProxy(instance);
            }
          }
          // If the condition fails (null, not InterpretedInstance, or wrong class)
          throw RuntimeD4rtException(
            "Constructor return value error for '$constructorName'.",
          );
        }
      } on RuntimeD4rtException catch (e) {
        // Simplified error message
        throw RuntimeD4rtException(
          "Constructor execution error for '$constructorName.': ${e.message}",
        );
      }
    } else if (typeValue is BridgedClass) {
      // CASE 2: BridgedClass
      final bridgedClass = typeValue;
      if (Logger.isDebug) {
        Logger.debug(
          "[InstanceCreation]   Type resolved to BridgedClass: '$constructorName'",
        );
      }

      final evaluationResult = _evaluateArgumentsAsync(node.argumentList);
      if (evaluationResult is AsyncSuspensionRequest) {
        return evaluationResult;
      }
      final (positionalArgs, namedArgs) =
          evaluationResult as (List<Object?>, Map<String, Object?>);

      // RC-2: Evaluate type arguments for BridgedClass constructors
      List<RuntimeType>? evaluatedTypeArguments;
      final typeArgsNode = node.constructorName!.type!.typeArguments;
      if (typeArgsNode != null) {
        evaluatedTypeArguments = typeArgsNode.arguments
            .map(
              (typeNode) =>
                  _resolveTypeAnnotation(typeNode, preserveTypeArguments: true),
            )
            .toList();
      }

      // Find the constructor adapter (bridged)
      final constructorLookupName =
          namedConstructorPart ?? ''; // Use '' if null

      // RC-2: Check for a registered generic constructor factory first.
      // Fires for both generic calls (GlobalKey<NavigatorState>()) and
      // non-generic constructor overrides (StrutStyle()).
      // Returns null to fall through to regular bridge constructor.
      {
        final genericCtor = D4.findGenericConstructor(
          constructorName,
          constructorLookupName,
        );
        if (genericCtor != null) {
          try {
            final nativeObject = genericCtor(
              this,
              positionalArgs,
              namedArgs,
              evaluatedTypeArguments,
            );
            // null means "fall through to regular constructor"
            if (nativeObject != null) {
              if (nativeObject is Future || nativeObject is Stream) {
                recordWrittenAsyncTypeArguments(
                  nativeObject,
                  evaluatedTypeArguments ?? const [],
                );
                return nativeObject;
              }
              if (D4.usageLogEnabled) {
                D4.recordUsageHit(
                  'ctor',
                  constructorName,
                  evaluatedTypeArguments?.map((t) => t.toString()).join(',') ??
                      '',
                );
              }
              recordWrittenCollectionTypeArguments(
                nativeObject,
                evaluatedTypeArguments ?? const [],
              );
              final bridgedInstance = BridgedInstance(
                bridgedClass,
                nativeObject,
                typeArguments: evaluatedTypeArguments ?? const [],
              );
              if (Logger.isDebug) {
                Logger.debug(
                  "[InstanceCreation]   Created via generic constructor factory: ${nativeObject.runtimeType}",
                );
              }
              return bridgedInstance;
            }
          } on RuntimeD4rtException {
            rethrow;
          } catch (e) {
            throw RuntimeD4rtException(
              "Error in generic constructor factory for '$constructorName': $e",
            );
          }
        }
      }

      final effectiveCtorLookupName =
          constructorLookupName == 'new' ? '' : constructorLookupName;
      final constructorAdapter = bridgedClass.findConstructorAdapter(
        effectiveCtorLookupName,
      );

      if (constructorAdapter == null) {
        // GEN-129 (generic factory-as-static fix): some stdlib/Flutter
        // bridges register factory constructors as `staticMethods` (e.g.
        // Stream.periodic, Stream.value, Future.value). When the source
        // adds type arguments — `Stream<int>.periodic(...)` — the
        // analyzer parses the call as an InstanceCreationExpression and
        // routes us here; without type args it would be a
        // MethodInvocation routed through static-method lookup. To make
        // both forms behave identically we fall back to staticMethods
        // before giving up. This is fully generic — no Stream- or
        // Flutter-specific special-casing.
        if (constructorLookupName.isNotEmpty) {
          final staticAdapter = bridgedClass.findStaticMethodAdapter(
            constructorLookupName,
          );
          if (staticAdapter != null) {
            try {
              final nativeObject = D4.withActiveVisitor(
                this,
                () => staticAdapter(
                  this,
                  positionalArgs,
                  namedArgs,
                  evaluatedTypeArguments,
                ),
              );
              if (nativeObject == null) {
                throw RuntimeD4rtException(
                  "Bridged static-as-constructor adapter for '$constructorName.$constructorLookupName' returned null unexpectedly.",
                );
              }
              if (nativeObject is Future || nativeObject is Stream) {
                recordWrittenAsyncTypeArguments(
                  nativeObject,
                  evaluatedTypeArguments ?? const [],
                );
                return nativeObject;
              }
              recordWrittenCollectionTypeArguments(
                nativeObject,
                evaluatedTypeArguments ?? const [],
              );
              return BridgedInstance(
                bridgedClass,
                nativeObject,
                typeArguments: evaluatedTypeArguments ?? const [],
              );
            } on RuntimeD4rtException {
              rethrow;
            } catch (e) {
              throw RuntimeD4rtException(
                "Error during bridged static-as-constructor '$constructorLookupName' for class '$constructorName': $e",
              );
            }
          }
        }
        throw RuntimeD4rtException(
          "Bridged class '$constructorName' does not have a registered constructor named '$constructorLookupName'. Check bridge definition.",
        );
      }

      // Call the constructor adapter
      final prevVisitor = D4.pushActiveVisitor(this);
      try {
        final nativeObject = constructorAdapter(
          this,
          positionalArgs,
          namedArgs,
        );

        // Check if the adapter returned a value (it should)
        if (nativeObject == null) {
          throw RuntimeD4rtException(
            "Bridged constructor adapter for '\$constructorName.$constructorLookupName' returned null unexpectedly.",
          );
        }

        // Don't wrap Futures in BridgedInstance - they need to be awaitable directly
        // Similarly, don't wrap Streams as they need direct subscription
        if (nativeObject is Future || nativeObject is Stream) {
          if (Logger.isDebug) {
            Logger.debug(
              "[InstanceCreation]   Returning native ${nativeObject.runtimeType} directly (not wrapping)",
            );
          }
          recordWrittenAsyncTypeArguments(
            nativeObject,
            evaluatedTypeArguments ?? const [],
          );
          return nativeObject;
        }

        // Wrap the native object in BridgedInstance. Record the written
        // type arguments on collections (List<B>.empty() and friends):
        // the host collection itself is erased, and without the record
        // nothing downstream — `runtimeType`, written element checks, a
        // reloaded field's declared-type check — can recover `List<B>`.
        recordWrittenCollectionTypeArguments(
          nativeObject,
          evaluatedTypeArguments ?? const [],
        );
        final bridgedInstance = BridgedInstance(
          bridgedClass,
          nativeObject,
          typeArguments: evaluatedTypeArguments ?? const [],
        );
        if (Logger.isDebug) {
          Logger.debug(
            "[InstanceCreation]   Successfully created BridgedInstance wrapping native object: \${nativeObject.runtimeType}",
          );
        }
        return bridgedInstance;
      } on RuntimeD4rtException catch (e) {
        // If the adapter itself raises a RuntimeError (e.g. conversion failure)
        throw RuntimeD4rtException(
          "Error during bridged constructor '$constructorLookupName' for class '$constructorName': ${e.message}",
        );
      } catch (e) {
        // Catch potential native exceptions raised by the adapter or the native constructor
        Logger.error(
          "[InstanceCreation] Native exception during bridged constructor '$constructorName.$constructorLookupName': \$e\\n\$s",
        );
        // Encapsulate the native error in a RuntimeError for propagation
        // SCB28: an unguarded adapter indexed past the end of the
        // argument list -- report the arity, not the RangeError.
        final arityError = D4.describeArityError(
          e,
          positionalArgs,
          '$constructorName.$constructorLookupName',
        );
        if (arityError != null) throw RuntimeD4rtException(arityError);
        throw RuntimeD4rtException(
          "Native error during bridged constructor '$constructorLookupName' for class '$constructorName': $e",
          originalException: e,
        );
      } finally {
        D4.popActiveVisitor(prevVisitor);
      }
    } else if (typeValue is InterpretedExtensionType) {
      final evalResult = _evaluateArgumentsAsync(node.argumentList);
      if (evalResult is AsyncSuspensionRequest) {
        return evalResult;
      }
      final (positionalArgs, namedArgs) =
          evalResult as (List<Object?>, Map<String, Object?>);
      List<RuntimeType>? evaluatedTypeArguments;
      final typeArgsNode = node.constructorName?.type?.typeArguments;
      if (typeArgsNode != null) {
        evaluatedTypeArguments = typeArgsNode.arguments
            .map((t) => _resolveTypeAnnotation(t, preserveTypeArguments: true))
            .toList();
      }
      return typeValue.instantiateWith(
        this,
        namedConstructorPart ?? '',
        positionalArgs,
        namedArgs,
        evaluatedTypeArguments,
      );
    } else {
      // CASE 3: The resolved type is neither InterpretedClass nor BridgedClass
      throw RuntimeD4rtException(
        "Identifier '$constructorName' resolved to ${typeValue?.runtimeType}, which is not a class type that can be instantiated.",
      );
    }
  }

  (List<Object?>, Map<String, Object?>) _evaluateArguments(
    SArgumentList? argumentList,
  ) {
    if (argumentList == null || argumentList.arguments.isEmpty) {
      return (const <Object?>[], const <String, Object?>{});
    }
    List<Object?>? positionalArgs;
    Map<String, Object?>? namedArgs;

    // Note: Dart allows named arguments to appear anywhere in the argument
    // list (Dart 3 relaxed the old "named must come last" rule). Positional
    // arguments are appended in source order; named arguments are keyed by
    // name, so interleaving them produces well-defined results.
    for (final arg in argumentList.arguments) {
      if (arg is SNamedArgument) {
        final name = arg.name.name;
        final value = arg.argumentExpression.accept<Object?>(this);

        // Check for async suspension in named arguments
        if (value is AsyncSuspensionRequest) {
          return value as dynamic; // Propagate suspension request
        }

        final named = namedArgs ??= <String, Object?>{};
        if (named.containsKey(name)) {
          throw RuntimeD4rtException(
            "Named argument '$name' provided more than once.",
          );
        }
        named[name] = _unwrapCallArg(value);
      } else {
        final a = arg.accept<Object?>(this);

        // Check for async suspension in positional arguments
        if (a is AsyncSuspensionRequest) {
          return a as dynamic; // Propagate suspension request
        }

        (positionalArgs ??= <Object?>[]).add(_unwrapCallArg(a));
      }
    }

    return (
      positionalArgs ?? const <Object?>[],
      namedArgs ?? const <String, Object?>{},
    );
  }

  Object? _bridgeInterpreterValueToNative(Object? interpreterValue) {
    // Step 4 of the d4rt consolidation plan: delegate the leaf-level
    // BridgedInstance/BridgedEnumValue/null/passthrough logic to the shared
    // [D4.unwrapAs] helper. With T == Object? the helper returns:
    //   * BridgedInstance.nativeObject
    //   * BridgedEnumValue.nativeValue
    //   * null when input is null
    //   * value as-is otherwise (the `value is T` branch matches Object? for
    //     every non-null value, including InterpretedInstance / Callable)
    // — exactly the original three-branch contract.
    return D4.unwrapAs<Object?>(interpreterValue, visitor: this);
  }

  /// Wraps a native return value from a bridged call in a [BridgedInstance]
  /// if a bridge exists, otherwise returns the value as-is.
  ///
  /// This is needed when bridged static getters or methods return instances
  /// of private subclasses (e.g., `Curves.linear` returns `_Linear` which
  /// extends `Curve`). The private class instance needs to be wrapped using
  /// the public superclass bridge.
  Object? wrapNativeReturnValue(Object? nativeValue) {
    if (nativeValue == null ||
        nativeValue is String ||
        nativeValue is num ||
        nativeValue is bool) {
      return nativeValue;
    }
    if (nativeValue is BridgedInstance) {
      return nativeValue;
    }
    if (nativeValue is List) {
      return nativeValue.map(wrapNativeReturnValue).toList();
    }
    if (nativeValue is Map) {
      return nativeValue.map(
        (key, value) =>
            MapEntry(wrapNativeReturnValue(key), wrapNativeReturnValue(value)),
      );
    }
    // RCC7: Re-wrap native enum values as their bridged counterparts before
    // falling back to [toBridgedInstance] (which would mint a generic
    // BridgedInstance for the enum). This makes native->script enum returns
    // wrap consistently regardless of indirection depth — an enum stored in
    // native static state and returned through a second native call still
    // compares equal to the script's enum literal.
    if (nativeValue is Enum) {
      final bridgedEnum =
          environment.getBridgedEnumValue(nativeValue) ??
          globalEnvironment.getBridgedEnumValue(nativeValue);
      if (bridgedEnum != null) return bridgedEnum;
    }
    // Try to find a bridge for this native value
    final result = toBridgedInstance(nativeValue);
    if (result.$2) {
      return result.$1;
    }
    // No bridge found, return the value as-is (will likely cause issues
    // if methods are called on it, but some values may be passed through)
    return nativeValue;
  }

  @pragma('vm:prefer-inline')
  Object? _unwrapCallArg(Object? value) {
    if (value == null || value is num || value is bool || value is String) {
      return value;
    }
    if (value is BridgedInstance) return value.nativeObject;
    if (value is BridgedEnumValue) return value.nativeValue;
    return _bridgeInterpreterValueToNative(value);
  }

  /// Evaluates arguments for async function calls, handling await expressions.
  /// Returns either (List&lt;Object?&gt;, Map&lt;String, Object?&gt;) or AsyncSuspensionRequest.
  Object? _evaluateArgumentsAsync(SArgumentList? argumentList) {
    if (argumentList == null || argumentList.arguments.isEmpty) {
      return (const <Object?>[], const <String, Object?>{});
    }
    List<Object?>? positionalArgs;
    Map<String, Object?>? namedArgs;

    // Note: Dart allows named arguments to appear anywhere in the argument
    // list (Dart 3 relaxed the old "named must come last" rule). Positional
    // arguments are appended in source order; named arguments are keyed by
    // name, so interleaving them produces well-defined results.
    for (final arg in argumentList.arguments) {
      if (arg is SNamedArgument) {
        final name = arg.name.name;
        final value = arg.argumentExpression.accept<Object?>(this);

        // Check for async suspension in named arguments
        if (value is AsyncSuspensionRequest) {
          if (Logger.isDebug) {
            Logger.debug(
              "[_evaluateArgumentsAsync] Async suspension in named argument '$name'",
            );
          }
          return value; // Propagate suspension request
        }

        final named = namedArgs ??= <String, Object?>{};
        if (named.containsKey(name)) {
          throw RuntimeD4rtException(
            "Named argument '$name' provided more than once.",
          );
        }
        named[name] = _unwrapCallArg(value);
      } else {
        final a = arg.accept<Object?>(this);

        // Check for async suspension in positional arguments
        if (a is AsyncSuspensionRequest) {
          if (Logger.isDebug) {
            Logger.debug(
              "[_evaluateArgumentsAsync] Async suspension in positional argument",
            );
          }
          return a; // Propagate suspension request
        }

        (positionalArgs ??= <Object?>[]).add(_unwrapCallArg(a));
      }
    }

    final pos = positionalArgs ?? const <Object?>[];
    final nam = namedArgs ?? const <String, Object?>{};
    if (Logger.isDebug) {
      Logger.debug(
        "[_evaluateArgumentsAsync] All arguments evaluated successfully: ${pos.length} positional, ${nam.length} named",
      );
    }
    return (pos, nam);
  }

  // Add SFunctionExpressionInvocation handler
  @override
  Object? visitFunctionExpressionInvocation(
    SFunctionExpressionInvocation node,
  ) {
    // 1. Evaluate the function expression itself.
    // This should result in a Callable (like InterpretedFunction or NativeFunction).
    final calleeValue = node.function!.accept<Object?>(this);

    // 2. Evaluate arguments (shared logic).
    final (positionalArgs, namedArgs) = _evaluateArguments(node.argumentList);

    // 3. Evaluate type arguments (shared logic).
    List<RuntimeType>? evaluatedTypeArguments;
    final typeArgsNode = node.typeArguments;
    if (typeArgsNode != null) {
      evaluatedTypeArguments = typeArgsNode.arguments
          .map(
            (typeNode) =>
                _resolveTypeAnnotation(typeNode, preserveTypeArguments: true),
          )
          .toList();
    }

    // 4. Check if it's actually callable (standard callable).
    if (calleeValue is Callable) {
      // 5. Perform the standard call.
      try {
        return calleeValue.call(
          this,
          positionalArgs,
          namedArgs,
          evaluatedTypeArguments,
        );
      } on ReturnException catch (e) {
        return e.value;
      }
    }

    // DFUB9: invoke a `call` method declared on an extension type instance,
    if (calleeValue is InterpretedInstance) {
      final callMethod = calleeValue.klass.findInstanceMethod('call');
      if (callMethod != null) {
        try {
          return callMethod
              .bind(calleeValue)
              .call(this, positionalArgs, namedArgs, evaluatedTypeArguments);
        } on ReturnException catch (e) {
          return e.value;
        }
      }
    }

    // e.g. `(calc)(5)` where calc's extension type declares `int call(int x)`.
    if (calleeValue is InterpretedExtensionTypeInstance) {
      final callMethod = calleeValue.extensionType.methods['call'];
      if (callMethod != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[FuncExprInvoke] Found 'call' method on extension type ${calleeValue.extensionType.name}. Invoking...",
          );
        }
        try {
          return callMethod
              .bind(calleeValue)
              .call(this, positionalArgs, namedArgs, evaluatedTypeArguments);
        } on ReturnException catch (e) {
          return e.value;
        }
      }
    }

    // INTER-001 FIX: Check if it's a BridgedInstance with a call() method
    final bridgedResult = toBridgedInstance(calleeValue);
    if (bridgedResult.$2) {
      final bridgedInstance = bridgedResult.$1!;
      final callMethodAdapter = bridgedInstance.bridgedClass
          .findInstanceMethodAdapter('call');
      if (callMethodAdapter != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[FuncExprInvoke] Found 'call' method on BridgedInstance (${bridgedInstance.bridgedClass.name}). Invoking...",
          );
        }
        try {
          return callMethodAdapter(
            this,
            bridgedInstance.nativeObject,
            positionalArgs,
            namedArgs,
            evaluatedTypeArguments,
          );
        } on ReturnException catch (e) {
          return e.value;
        }
      }
    }

    // Try Extension 'call' Method
    {
      const methodName = 'call';
      try {
        final extensionMethod = environment.findExtensionMember(
          calleeValue,
          methodName,
        );

        if (extensionMethod is ExtensionMemberCallable &&
            !extensionMethod
                .isOperator && // Ensure it's a regular method named 'call'
            !extensionMethod.isGetter &&
            !extensionMethod.isSetter) {
          if (Logger.isDebug) {
            Logger.debug(
              "[FuncExprInvoke] Found extension method 'call' for type ${calleeValue?.runtimeType}. Calling...",
            );
          }

          // Prepare arguments for extension method:
          // First arg is the receiver (the object being called)
          final extensionPositionalArgs = [calleeValue, ...positionalArgs];

          try {
            // Call the extension method
            return extensionMethod.call(
              this,
              extensionPositionalArgs,
              namedArgs,
              evaluatedTypeArguments,
            );
          } on ReturnException catch (e) {
            return e.value;
          } catch (e) {
            throw RuntimeD4rtException(
              "Error executing extension method 'call': $e",
            );
          }
        }
        if (Logger.isDebug) {
          Logger.debug(
            "[FuncExprInvoke] No suitable extension method 'call' found for type ${calleeValue?.runtimeType}.",
          );
        }
      } on RuntimeD4rtException catch (findError) {
        if (Logger.isDebug) {
          Logger.debug(
            "[FuncExprInvoke] No extension member 'call' found for type ${calleeValue?.runtimeType}. Error: ${findError.message}",
          );
        }
        // Fall through to the final standard error below.
      }

      // GEN-083: Allow invoking native Dart Function values (e.g. callbacks
      // that were stored on a bridged target via a typed-wrapper setter and
      // then read back through the getter).
      //
      // GEN-110 extension: Callable positional/named args (interpreted
      // closures) are wrapped via `D4.coerceCallableToFunction` so they
      // satisfy the native function's typed parameters.
      if (calleeValue is Function) {
        final wrappedPositional = positionalArgs
            .map((a) => D4.coerceCallableToFunction(this, a))
            .toList();
        final wrappedNamed = namedArgs.map(
          (k, v) => MapEntry(k, D4.coerceCallableToFunction(this, v)),
        );
        final symbolNamed = wrappedNamed.isEmpty
            ? const <Symbol, Object?>{}
            : wrappedNamed.map<Symbol, Object?>(
                (k, v) => MapEntry(Symbol(k), v),
              );
        try {
          return Function.apply(calleeValue, wrappedPositional, symbolNamed);
        } on ReturnException catch (e) {
          return e.value;
        }
      }

      // Original Error: The expression evaluated did not yield a callable function or an object with a callable 'call' extension.
      throw D4rtNoSuchMethodError(
        "Attempted to call something that is not a function and has no 'call' extension method. Got type: ${calleeValue?.runtimeType}",
      );
    }
  }

  @override
  Object? visitConstructorReference(SConstructorReference node) {
    final cName = node.constructorName;
    final typeNode = cName.type;
    final constructorId = cName.name; // Null for default
    final rawConstructorName = constructorId?.name ?? '';
    final constructorLookupName = rawConstructorName == 'new'
        ? ''
        : rawConstructorName;

    // Resolve the class type
    final className = typeNode!.name!.name;
    Object? classValue;
    try {
      classValue = environment.get(className);
    } on RuntimeD4rtException {
      throw RuntimeD4rtException(
        "Type '$className' not found for constructor reference.",
      );
    }

    if (classValue is InterpretedClass) {
      // Find the InterpretedFunction for the constructor
      final constructorFunction = classValue.findConstructor(
        constructorLookupName,
      );
      if (constructorFunction == null) {
        if (constructorLookupName.isEmpty && classValue.constructors.isEmpty) {
          return classValue;
        }
        throw RuntimeD4rtException(
          "Constructor '$constructorLookupName' not found for class '$className'.",
        );
      }
      // Return the constructor function itself as the tear-off value,
      // instantiated with the written type arguments when generic
      // (`Check<int>.new`).
      final typeArgNodes = typeNode.typeArguments?.arguments;
      if (typeArgNodes != null && typeArgNodes.isNotEmpty) {
        return InstantiatedCallable(constructorFunction, <RuntimeType>[
          for (final argNode in typeArgNodes)
            _resolveTypeAnnotationWithEnvironment(
              argNode,
              environment,
              preserveTypeArguments: true,
            ),
        ]);
      }
      return constructorFunction;
    } else if (classValue is BridgedClass) {
      // Find the adapter (just to check existence)
      final adapter = classValue.findConstructorAdapter(constructorLookupName);
      if (adapter == null) {
        throw RuntimeD4rtException(
          "Bridged constructor '$constructorLookupName' not found for class '$className'.",
        );
      }

      throw UnimplementedD4rtException(
        "Tear-off for bridged constructors ('$className.$constructorLookupName') is not yet supported.",
      );
    } else {
      throw RuntimeD4rtException(
        "Identifier '$className' did not resolve to a class type.",
      );
    }
  }

  @override
  Object? visitFunctionReference(SFunctionReference node) {
    // `FutureOr<T>` is a built-in union type, not a name in the environment.
    if (node.function is SSimpleIdentifier &&
        (node.function as SSimpleIdentifier).name == 'FutureOr') {
      final typeArgNodes = node.typeArguments?.arguments;
      final inner = (typeArgNodes != null && typeArgNodes.isNotEmpty)
          ? _resolveTypeAnnotationWithEnvironment(
              typeArgNodes.first,
              environment,
              preserveTypeArguments: true,
            )
          : const NamedRuntimeType('dynamic');
      return normalizeRuntimeType(FutureOrRuntimeType(inner));
    }
    final target = node.function.accept<Object?>(this);
    final typeArgNodes = node.typeArguments?.arguments;
    if (typeArgNodes != null && typeArgNodes.isNotEmpty) {
      final typeArgs = <RuntimeType>[
        for (final argNode in typeArgNodes)
          _resolveTypeAnnotationWithEnvironment(
            argNode,
            environment,
            preserveTypeArguments: true,
          ),
      ];
      if (target is InterpretedClass || target is BridgedClass) {
        return normalizeRuntimeType(
          AppliedRuntimeType(target as RuntimeType, typeArgs),
        );
      }
      if (target is InterpretedFunction) {
        return InstantiatedCallable(target, typeArgs);
      }
    }
    return target;
  }

  @override
  Object? visitEmptyStatement(SEmptyStatement node) {
    // An empty statement does nothing.
    return null;
  }

  @override
  Object? visitSwitchStatement(SSwitchStatement node) {
    final labels = _labelsOf(node);
    Object? switchValue = node.expression!.accept<Object?>(this);
    while (switchValue is InterpretedExtensionTypeInstance) {
      switchValue = switchValue.representationValue;
    }
    final switchEnvironment = Environment(enclosing: environment);
    final previousEnvironment = environment;
    environment = switchEnvironment;

    // Build a map of labels to member indices for 'continue <label>'
    final Map<String, int> labelToIndex = {};
    for (int i = 0; i < node.members.length; i++) {
      final member = node.members[i];
      List<dynamic> labels = [];
      if (member is SSwitchCase) {
        labels = member.labels;
      } else if (member is SSwitchDefault) {
        labels = member.labels;
      } else if (member is SSwitchPatternCase) {
        labels = member.labels;
      }
      for (final label in labels) {
        final labelName = (label is SLabel)
            ? label.name.name
            : (label as SAstNode).toString();
        labelToIndex[labelName] = i;
      }
    }

    // Consecutive pattern cases with empty bodies form a shared-body group:
    // `case A: case B: body;`. The last member of the group owns the body and
    // all group members share its pattern variables.
    final groupEndFor = List<int>.generate(node.members.length, (i) => i);
    final groupSizeFor = List<int>.filled(node.members.length, 1);
    for (var i = 0; i < node.members.length;) {
      if (node.members[i] is SSwitchPatternCase) {
        var end = i;
        while (end + 1 < node.members.length &&
            node.members[end] is SSwitchPatternCase &&
            (node.members[end] as SSwitchPatternCase).statements.isEmpty &&
            (node.members[end + 1] is SSwitchPatternCase ||
                node.members[end + 1] is SSwitchDefault)) {
          end++;
        }
        final size = end - i + 1;
        for (var j = i; j <= end; j++) {
          groupEndFor[j] = end;
          groupSizeFor[j] = size;
        }
        i = end + 1;
      } else {
        i++;
      }
    }

    bool matched = false; // Has any case matched the switchValue?
    bool execute =
        false; // Should we execute statements in the current/next section?
    int startIndex = 0; // Starting index for processing members

    exceptionControlFlowDepth++;
    try {
      while (true) {
        // outer loop for continue with label
        try {
          for (int i = startIndex; i < node.members.length; i++) {
            final member = node.members[i];
            List<SAstNode> statementsToExecute = [];
            // Cluster C2: Dart 3 pattern cases do not fall through. When a
            // SwitchPatternCase with a constant pattern matches and runs,
            // we must break out of the for loop after executing — otherwise
            // subsequent cases would run with `execute` still true,
            // re-evaluating their bodies (e.g. reassigning `late final`
            // locals → "already been assigned").
            bool patternCaseMatchedThisIteration = false;

            if (member is SSwitchCase) {
              if (!matched) {
                final caseValue = member.expression!.accept<Object?>(this);
                if (Logger.isDebug) {
                  Logger.debug(
                    "[Switch] Checking legacy case value: $caseValue against $switchValue",
                  );
                }
                // Cluster-26: see _matchAndBind SConstantPattern — the
                // native enum / BridgedEnumValue boundary is asymmetric.
                if (switchValue == caseValue ||
                    (caseValue != null && caseValue == switchValue)) {
                  matched = true;
                  execute = true;
                  if (Logger.isDebug) {
                    Logger.debug("[Switch] Matched legacy case: $caseValue");
                  }
                }
              }
              statementsToExecute = member.statements;
            } else if (member is SSwitchPatternCase) {
              final gp = member.guardedPattern;
              final pattern = gp.pattern;
              if (!matched) {
                // Create a temporary environment for pattern matching in switch
                final tempEnvironment = Environment(enclosing: environment);
                var patternMatched = false;
                try {
                  _matchAndBind(pattern, switchValue, tempEnvironment);
                  patternMatched = true;
                } on PatternMatchD4rtException catch (e) {
                  if (Logger.isDebug) {
                    Logger.debug(
                      "[Switch] Pattern ${pattern.runtimeType} did not match: ${e.message}",
                    );
                  }
                }
                if (patternMatched) {
                  if (Logger.isDebug) {
                    Logger.debug(
                      "[Switch] Matched pattern case: ${pattern.runtimeType}",
                    );
                  }
                  final gpWhenClause = gp.whenClause;
                  if (gpWhenClause != null) {
                    final prevEnv = environment;
                    environment = tempEnvironment;
                    try {
                      patternMatched =
                          gpWhenClause.expression.accept<Object?>(this) == true;
                    } finally {
                      environment = prevEnv;
                    }
                    if (!patternMatched && Logger.isDebug) {
                      Logger.debug(
                        "[Switch] Guard clause failed, skipping case",
                      );
                    }
                  }
                }
                if (patternMatched) {
                  matched = true;
                  final groupEnd = groupEndFor[i];
                  final groupSize = groupSizeFor[i];
                  final bodyMember = node.members[groupEnd];
                  final bodyStatements =
                      bodyMember is SSwitchPatternCase
                      ? bodyMember.statements
                      : bodyMember is SSwitchDefault
                      ? bodyMember.statements
                      : member.statements;
                  Environment bodyEnv = tempEnvironment;
                  if (groupSize > 1) {
                    // Shared case variables: the body gets its own binding
                    // cells, so closures captured by guards do not observe
                    // assignments made in the body.
                    bodyEnv = Environment(enclosing: environment);
                    for (final name in _patternVariableNames(pattern)) {
                      try {
                        bodyEnv.define(name, tempEnvironment.get(name));
                        final declared = tempEnvironment.getDeclaredType(name);
                        if (declared != null) {
                          bodyEnv.setDeclaredType(name, declared);
                        }
                      } catch (_) {
                        // Variable not present in this case's pattern.
                      }
                    }
                  }
                  final prevEnv = environment;
                  environment = bodyEnv;
                  try {
                    for (final statement in bodyStatements) {
                      statement.accept<Object?>(this);
                    }
                  } on BreakException catch (e) {
                    if (e.label == null || labels.contains(e.label)) {
                      // Exit the loop over members.
                    } else {
                      rethrow;
                    }
                  } on ContinueException catch (e) {
                    if (e.label != null && labelToIndex.containsKey(e.label)) {
                      startIndex = labelToIndex[e.label]!;
                      matched = true;
                      execute = true;
                      throw ContinueSwitchLabel();
                    } else {
                      rethrow;
                    }
                  } finally {
                    environment = prevEnv;
                  }
                  i = groupEnd;
                  // Pattern cases do not fall through - break out.
                  break;
                }
              } else {
                statementsToExecute = member.statements;
              }
            } else if (member is SSwitchDefault) {
              if (Logger.isDebug) {
                Logger.debug("[Switch] Reached default case.");
              }
              if (!matched || execute) {
                // Execute default if no match OR fallthrough
                execute = true;
              }
              statementsToExecute = member.statements;
            } else {
              throw StateD4rtException(
                'Unknown switch member type: ${member.runtimeType}',
              );
            }

            // Execute statements if needed (either matched this round or fell through)
            if (execute) {
              if (Logger.isDebug) {
                Logger.debug(
                  "[Switch] Executing statements for matched/fallthrough/default...",
                );
              }
              try {
                for (final statement in statementsToExecute) {
                  statement.accept<Object?>(this);
                }
                // Fall-through continues if no break
              } on BreakException catch (e) {
                if (Logger.isDebug) {
                  Logger.debug(
                    "[Switch] Caught BreakException (label: ${e.label}) with labels: $labels",
                  );
                }
                if (e.label == null || labels.contains(e.label)) {
                  // Unlabeled break OR labeled break targeting this switch.
                  if (Logger.isDebug) {
                    Logger.debug("[Switch] Breaking switch.");
                  }
                  execute = false; // Stop execution after this block
                  break; // Exit the loop over members
                } else {
                  // Labeled break targeting an outer construct.
                  if (Logger.isDebug) {
                    Logger.debug("[Switch] Rethrowing outer break...");
                  }
                  rethrow;
                }
              } on ContinueException catch (e) {
                if (e.label != null && labelToIndex.containsKey(e.label)) {
                  // Continue to a labeled case in this switch
                  if (Logger.isDebug) {
                    Logger.debug(
                      "[Switch] Continue to labeled case: ${e.label}",
                    );
                  }
                  startIndex = labelToIndex[e.label]!;
                  matched =
                      true; // Mark as matched so we execute the target case
                  execute = true;
                  throw ContinueSwitchLabel(); // Signal to restart from target index
                } else {
                  // Unlabeled 'continue' targets an enclosing loop, and an
                  // unknown label may target an enclosing switch or loop.
                  rethrow;
                }
              }
            }
            // Cluster C2: Dart 3 SwitchPatternCase with a constant pattern
            // does not fall through. After running its body, exit the
            // member loop so subsequent cases are not re-executed.
            //
            // Cluster C12: …but only break when the matching case actually
            // had statements. Dart 3 multi-case grouping —
            //   case A:
            //   case B:
            //     stmt;
            // — is parsed as two SSwitchPatternCase nodes: A with empty
            // statements and B with the body. The match fires on A, then
            // we must fall through to B so the body runs. Breaking out on
            // A would skip the body and silently return null from the
            // enclosing function (see foundation/targetplatform_test.dart's
            // switchFor helper).
            if (patternCaseMatchedThisIteration &&
                statementsToExecute.isNotEmpty) {
              execute = false;
              break;
            }
          }
          // Normal completion - exit the while(true) loop
          break;
        } on ContinueSwitchLabel {
          // Restart execution from startIndex (already set before throwing)
          continue;
        }
      }
    } finally {
      exceptionControlFlowDepth--;
      environment = previousEnvironment;
    }

    return null; // Switch statements don't produce a value.
  }

  // Await Expression (Partial Support)
  @override
  Object? visitAwaitExpression(SAwaitExpression node) {
    // Check for async state machine: do we have an async state?
    if (currentAsyncState == null) {
      // This shouldn't happen if the call is properly orchestrated
      throw StateD4rtException(
        "Internal error: 'await' encountered outside of a managed async execution state.",
      );
    }

    // Initial check: Are we in an async function?
    if (!currentAsyncState!.function.isAsync) {
      throw RuntimeD4rtException(
        "'await' can only be used inside an async function.",
      );
    }

    // Resuming a statement re-evaluates it from the top, so this await site may
    // already have been resolved on an earlier pass. Replay ITS OWN value.
    //
    // SCC40: this used to read `lastAwaitResult` whenever the frame was in
    // invocation-resumption mode, which is a single slot shared by every await
    // in the statement — so `(await a) + (await b)` produced `'AA'`. Falling
    // through when the site is absent from the map is the other half of the
    // fix: an await that has not been reached yet must still suspend, rather
    // than silently adopting a neighbour's value.
    final resolvedAwaits = currentAsyncState!.resolvedAwaitResults;
    if (resolvedAwaits.containsKey(node)) {
      if (Logger.isDebug) {
        Logger.debug(
          "[SAwaitExpression] Replaying already-resolved await site: ${resolvedAwaits[node]}",
        );
      }
      return resolvedAwaits[node];
    }

    if (Logger.isDebug) {
      Logger.debug("[SAwaitExpression] Evaluating expression for await...");
    }
    final expressionValue = node.expression!.accept<Object?>(this);

    // HANDLING NESTED SUSPENSIONS
    if (expressionValue is AsyncSuspensionRequest) {
      // If the awaited expression itself is an await, just propagate its suspension request.
      if (Logger.isDebug) {
        Logger.debug(
          "[SAwaitExpression] Awaited expression itself suspended. Propagating AsyncSuspensionRequest.",
        );
      }
      return expressionValue;
    }

    // Bug-92: Unwrap BridgedInstance containing a Future
    // When Future is created via bridged constructor, it gets wrapped in BridgedInstance
    // We need to unwrap it to get the actual Future for await
    Object? futureValue = expressionValue;
    if (expressionValue is BridgedInstance &&
        expressionValue.nativeObject is Future) {
      futureValue = expressionValue.nativeObject;
      if (Logger.isDebug) {
        Logger.debug(
          "[SAwaitExpression] Unwrapped BridgedInstance to get native Future.",
        );
      }
    }

    if (futureValue is Future) {
      if (Logger.isDebug) {
        Logger.debug(
          "[SAwaitExpression] Expression evaluated to a Future. Returning AsyncSuspensionRequest.",
        );
      }
      final future = futureValue as Future<Object?>;

      // CRUCIAL: Return the suspension request with the future and the current state.
      // The async state machine will use this information.
      // Note: currentAsyncState cannot be null here because of the previous check.
      return AsyncSuspensionRequest(
        future,
        currentAsyncState!,
        awaitNode: node,
      );
    } else {
      // SCE223: Dart allows `await` on any value — `await 5` is 5 and
      // `await null` is null — and still yields to the event loop.
      return AsyncSuspensionRequest(
        Future<Object?>.value(futureValue),
        currentAsyncState!,
        awaitNode: node,
      );
    }
  }

  // =======================================================================
  // Pattern Matching Helper
  // =======================================================================

  /// Attempts to match the [pattern] against the [value].
  /// If successful, binds any variables declared in the pattern within the [environment].
  /// Throws [PatternMatchD4rtException] on failure.
  ///
  /// Signals a non-match when [typeNode] is written and [value] does not have
  /// that type. A null [typeNode] is an untyped `var x` / `_`, which is
  /// irrefutable and must keep matching anything.
  ///
  /// SCC18: the two branches that call this — `SDeclaredVariablePattern` and
  /// `SWildcardPattern` — used to read only the pattern's *name*, so
  /// `case int _` accepted a String and the first arm of every switch won
  /// regardless of the scrutinee. Neither branch had any path that could
  /// throw, which is why a corpus of ~2270 green tests never noticed: every
  /// one of them exercised an arm that was meant to match.
  Object? _invokePatternGetter(Object? target, Object? member) {
    if (member is ExtensionMemberCallable) {
      if (member.isGetter) {
        return member.call(this, [target], const {});
      }
    }
    if (member is InterpretedFunction && member.isGetter) {
      return member.call(this, [], const {});
    }
    return member;
  }

  Object? _readPatternField(
    Object? originalValue,
    Object? value,
    String fieldName,
  ) {
    // A wrapper's own extension-type getters win over the representation.
    if (originalValue is InterpretedExtensionTypeInstance) {
      try {
        final member = originalValue.get(fieldName, this);
        return _invokePatternGetter(originalValue, member);
      } catch (_) {
        // Fall through to representation.
      }
    }
    if (value == null) {
      switch (fieldName) {
        case 'hashCode':
          return null.hashCode;
        case 'runtimeType':
          return Null;
        case 'toString':
          return NativeFunction(
            (_, pos, named, __) => 'null',
            arity: 0,
            name: 'toString',
          );
      }
      final ext = environment.findExtensionMember(
        null,
        fieldName,
        visitor: this,
      );
      if (ext != null) return _invokePatternGetter(null, ext);
      throw PatternMatchD4rtException(
        "Object pattern field '$fieldName' not found on 'null'",
      );
    }
    if (value is InterpretedInstance) {
      try {
        final member = value.get(fieldName, visitor: this);
        final result = _invokePatternGetter(value, member);
        return result;
      } catch (_) {
        final ext = environment.findExtensionMember(
          value,
          fieldName,
          visitor: this,
        );
        if (ext != null) return _invokePatternGetter(value, ext);
        throw PatternMatchD4rtException(
          "Object pattern field '$fieldName' not found on '${value.klass.name}'",
        );
      }
    }
    if (value is InterpretedEnumValue) {
      try {
        final member = value.get(fieldName, this);
        return _invokePatternGetter(value, member);
      } catch (_) {
        final ext = environment.findExtensionMember(
          value,
          fieldName,
          visitor: this,
        );
        if (ext != null) return _invokePatternGetter(value, ext);
      }
    }
    if (value is InterpretedRecord) {
      if (fieldName.startsWith(r'$') && fieldName.length > 1) {
        final index = int.tryParse(fieldName.substring(1));
        if (index != null &&
            index >= 1 &&
            index <= value.positionalFields.length) {
          return value.positionalFields[index - 1];
        }
      }
      if (value.namedFields.containsKey(fieldName)) {
        return value.namedFields[fieldName];
      }
      final ext = environment.findExtensionMember(
        value,
        fieldName,
        visitor: this,
      );
      if (ext != null) return _invokePatternGetter(value, ext);
    }
    if (value is Record) {
      try {
        return _accessNativeRecordField(value, fieldName);
      } catch (_) {
        // Fall through to extension/Object members.
      }
    }
    if (value is Map && value.containsKey(fieldName)) {
      return value[fieldName];
    }
    final bridged = toBridgedInstance(value);
    if (bridged.$2) {
      final bridgedInstance = bridged.$1!;
      final native = bridgedInstance.nativeObject;
      switch (fieldName) {
        case 'runtimeType':
          return native.runtimeType;
        case 'hashCode':
          return native.hashCode;
        case 'toString':
          return NativeFunction(
            (_, pos, named, __) => native.toString(),
            arity: 0,
            name: 'toString',
          );
      }
      final getterAdapter = bridgedInstance.bridgedClass
          .findInstanceGetterAdapter(fieldName);
      if (getterAdapter != null) {
        return getterAdapter(this, native);
      }
      final supertypeMatch = lookupOnBridgedSupertypes(
        bridgedInstance,
        fieldName,
      );
      if (supertypeMatch.$2) return supertypeMatch.$1;
      final ext = environment.findExtensionMember(
        bridgedInstance,
        fieldName,
        visitor: this,
      );
      if (ext != null) return _invokePatternGetter(bridgedInstance, ext);
    }
    // Any other value (functions, primitives, lists, enums, types, ...).
    final ext = environment.findExtensionMember(
      value,
      fieldName,
      visitor: this,
    );
    if (ext != null) return _invokePatternGetter(value, ext);
    switch (fieldName) {
      case 'hashCode':
        return value.hashCode;
      case 'runtimeType':
        if (value is Callable) {
          return environment.getRuntimeType(value) ?? value.runtimeType;
        }
        return value.runtimeType;
      case 'toString':
        return NativeFunction(
          (_, pos, named, __) => value.toString(),
          arity: 0,
          name: 'toString',
        );
    }
    throw PatternMatchD4rtException(
      "Object pattern field '$fieldName' not found on '${value.runtimeType}'",
    );
  }

  void _requireDeclaredType(STypeAnnotation? typeNode, Object? value) {
    if (typeNode == null) return;
    if (_valueHasType(typeNode, value)) return;
    throw PatternMatchD4rtException(
      "Pattern type '$typeNode' does not match value of type "
      "'${value?.runtimeType}'",
    );
  }

  /// Applies the context-type conversions that an irrefutable variable
  /// pattern declaration performs (int-to-double widening, implicit `.call`
  /// tear-off, and implicit generic function instantiation). Refutable
  /// patterns in `if-case`/`switch` must not coerce.
  Object? _coercePatternBoundValue(
    Object? value,
    STypeAnnotation? typeNode,
    RuntimeType? contextType,
    String name,
  ) {
    if (typeNode != null) {
      value = ResolvedBinding.fieldValue(typeNode, value);
      if (value is InterpretedFunction && value.typeParameterNames.isNotEmpty) {
        value = _maybeInstantiateGenericCallable(typeNode, value);
      }
      if (value is InterpretedInstance) {
        try {
          final declared = _resolveTypeAnnotationWithEnvironment(
            typeNode,
            environment,
            preserveTypeArguments: true,
          );
          value = ResolvedBinding.implicitCallTearOff(
            environment,
            declared,
            value,
          );
        } catch (_) {
          // Leave the value alone when the annotation cannot be resolved.
        }
      }
      return value;
    }
    if (contextType == null) return value;
    return _coerceValueForTargetType(value, contextType);
  }

  /// The context type of an object-pattern field, resolved from the object
  /// pattern's written type and the field's declared type (with class type
  /// parameters substituted by the pattern's type arguments).
  RuntimeType? _patternFieldContextType(
    SObjectPattern pattern,
    String fieldName,
  ) {
    try {
      final resolved = _resolveTypeAnnotation(
        pattern.type,
        preserveTypeArguments: true,
      );
      final base = resolved is AppliedRuntimeType
          ? resolved.baseType
          : resolved;
      final args = resolved is AppliedRuntimeType
          ? resolved.typeArguments
          : const <RuntimeType>[];
      if (base is InterpretedClass) {
        final fieldTypeNode = base.fieldDeclaredTypeOf(fieldName);
        if (fieldTypeNode != null) {
          final fieldEnv = Environment(enclosing: environment);
          for (var i = 0; i < base.typeParameterNames.length; i++) {
            fieldEnv.define(
              base.typeParameterNames[i],
              i < args.length ? args[i] : const NamedRuntimeType('dynamic'),
            );
          }
          return _resolveTypeAnnotationWithEnvironment(
            fieldTypeNode,
            fieldEnv,
            preserveTypeArguments: true,
          );
        }
      }
    } catch (_) {
      // Context type unavailable; leave untyped.
    }
    return null;
  }

  /// Names of variables bound by [pattern], used when a shared case body needs
  /// its own binding cells distinct from the guard's cells.
  List<String> _patternVariableNames(SAstNode pattern) {
    final names = <String>{};
    void collect(SAstNode node) {
      if (node is SDeclaredVariablePattern) {
        if (node.name != '_') names.add(node.name);
      } else if (node is SObjectPattern) {
        for (final field in node.fields) {
          collect(field.pattern);
        }
      } else if (node is SRecordPattern) {
        for (final field in node.fields) {
          collect(field.pattern);
        }
      } else if (node is SListPattern) {
        for (final element in node.elements) {
          collect(element);
        }
      } else if (node is SMapPattern) {
        for (final element in node.elements) {
          if (element is SMapPatternEntry) {
            collect(element.value);
          } else {
            collect(element);
          }
        }
      } else if (node is SRestPatternElement) {
        if (node.pattern != null) collect(node.pattern!);
      } else if (node is SLogicalOrPattern) {
        collect(node.leftOperand);
        collect(node.rightOperand);
      } else if (node is SLogicalAndPattern) {
        collect(node.leftOperand);
        collect(node.rightOperand);
      } else if (node is SCastPattern) {
        collect(node.pattern);
      } else if (node is SParenthesizedPattern) {
        collect(node.pattern);
      } else if (node is SNullCheckPattern) {
        collect(node.pattern);
      } else if (node is SNullAssertPattern) {
        collect(node.pattern);
      }
    }

    collect(pattern);
    return names.toList();
  }

  /// Bind an irrefutable pattern (for example a `for`-in loop pattern) into
  /// [environment]. Exposed for the async state machine in callable.dart, which
  /// drives `await for (var (x) in stream)` itself.
  void bindIrrefutablePattern(
    SDartPattern pattern,
    Object? value,
    Environment environment,
  ) {
    _matchAndBind(pattern, value, environment, irrefutable: true);
  }

  void _matchAndBind(
    SAstNode pattern,
    Object? value,
    Environment environment, {
    bool irrefutable = false,
    RuntimeType? contextType,
  }) {
    final Object? originalPatternValue = value;
    Object? unwrappedValue = value;
    while (unwrappedValue is InterpretedExtensionTypeInstance) {
      unwrappedValue = unwrappedValue.representationValue;
    }
    value = unwrappedValue;
    if (Logger.isDebug) {
      Logger.debug(
        "[_matchAndBind] Matching pattern ${pattern.runtimeType} against value ${value?.runtimeType}",
      );
    }

    if (pattern is SDeclaredVariablePattern) {
      // Handles: var x, final T x, int x
      if (irrefutable) {
        value = _coercePatternBoundValue(
          value,
          pattern.type,
          contextType,
          pattern.name,
        );
      }
      _requireDeclaredType(pattern.type, value);
      final name = pattern.name;
      if (name == '_') {
        // Wildcard name in declaration: match succeeds, no binding
        if (Logger.isDebug) {
          Logger.debug("[_matchAndBind] Wildcard (declared) match success.");
        }
        return;
      }
      if (irrefutable && pattern.type != null) {
        environment.setDeclaredType(name, pattern.type!);
      }
      environment.define(name, value);
      if (Logger.isDebug) {
        Logger.debug("[_matchAndBind] Bound variable '$name' = $value");
      }
    } else if (pattern is SWildcardPattern) {
      // Handles: `_` and `T _` when used as a standalone sub-pattern
      if (irrefutable) {
        value = _coercePatternBoundValue(
          value,
          pattern.type,
          contextType,
          pattern.name,
        );
      }
      _requireDeclaredType(pattern.type, value);
      if (Logger.isDebug) {
        Logger.debug("[_matchAndBind] Wildcard (sub-pattern) match success.");
      }
      return; // Match succeeds, no binding
    } else if (pattern is SAssignedVariablePattern) {
      // Handles assignment patterns like: (a, _) = record;
      final name = pattern.name;
      if (name == '_') {
        // Wildcard name in assignment: match succeeds, no binding
        if (Logger.isDebug) {
          Logger.debug("[_matchAndBind] Wildcard (assigned) match success.");
        }
        return;
      }
      try {
        if (irrefutable) {
          final defining = environment.findDefiningEnvironment(name);
          final declared = defining?.getDeclaredType(name);
          if (declared != null) {
            value = _coercePatternBoundValue(value, declared, null, name);
            value = checkAssignmentType(declared, value, name: name);
          }
        }
        environment.assign(name, value);
        if (Logger.isDebug) {
          Logger.debug("[_matchAndBind] Assigned variable '$name' = $value");
        }
      } on RuntimeD4rtException catch (e) {
        // Convert assignment errors (e.g., variable not defined) to PatternMatchException
        throw PatternMatchD4rtException(
          "Failed to assign pattern variable '$name': ${e.message}",
        );
      }
    } else if (pattern is SConstantPattern) {
      // Handles: case 1:, case "abc":, case MyClass.constant:
      // Evaluate the constant expression within the pattern
      _constContextDepth++;
      final Object? patternValue;
      try {
        patternValue = pattern.expression.accept<Object?>(this);
      } finally {
        _constContextDepth--;
      }
      // Compare the switch value against the evaluated pattern constant.
      // Cluster-26: cross-type-boundary equality is asymmetric — the native
      // Dart enum's operator== doesn't know about BridgedEnumValue, so
      // `nativeEnum == bridgedEnumValue` always returns false even when they
      // refer to the same value. BridgedEnumValue.operator== handles the
      // other direction. Try both sides before declaring no match.
      final matches =
          value == patternValue ||
          (patternValue != null && patternValue == value);
      if (!matches) {
        throw PatternMatchD4rtException(
          "Constant pattern value $patternValue does not match switch value $value",
        );
      }
      if (Logger.isDebug) {
        Logger.debug(
          "[_matchAndBind] Constant pattern matched: $value == $patternValue",
        );
      }
      // No binding needed for constant patterns
    } else if (pattern is SListPattern) {
      // Handles: [p1, p2, ...], including rest elements like [p1, ...rest]
      if (value is! List) {
        throw PatternMatchD4rtException(
          "Expected a List, but got ${value?.runtimeType}",
        );
      }

      // Check if there's a rest element and handle accordingly
      final restElementIndex = pattern.elements.indexWhere(
        (e) => e is SRestPatternElement,
      );

      if (restElementIndex == -1) {
        // No rest element: exact length match required
        if (pattern.elements.length != value.length) {
          throw PatternMatchD4rtException(
            "List pattern expected ${pattern.elements.length} elements, but List has ${value.length}.",
          );
        }

        // Match subpatterns recursively
        for (int i = 0; i < pattern.elements.length; i++) {
          final element = pattern.elements[i];
          final subValue = value[i];

          // Extract the actual pattern from the element wrapper
          if (Logger.isDebug) {
            Logger.debug(
              "[_matchAndBind]   Matching list element $i: ${element.runtimeType} against ${subValue?.runtimeType}",
            );
          }
          _matchAndBind(
            element,
            subValue,
            environment,
            irrefutable: irrefutable,
          );
        }
      } else {
        // Has rest element: more complex matching
        final SRestPatternElement restElement =
            pattern.elements[restElementIndex] as SRestPatternElement;
        final beforeRestCount = restElementIndex;
        final afterRestCount = pattern.elements.length - restElementIndex - 1;
        final minRequiredLength = beforeRestCount + afterRestCount;

        if (value.length < minRequiredLength) {
          throw PatternMatchD4rtException(
            "List pattern expected at least $minRequiredLength elements, but List has ${value.length}.",
          );
        }

        // Match elements before rest
        for (int i = 0; i < beforeRestCount; i++) {
          final element = pattern.elements[i];
          final subValue = value[i];

          if (Logger.isDebug) {
            Logger.debug(
              "[_matchAndBind]   Matching list element $i (before rest): ${element.runtimeType} against ${subValue?.runtimeType}",
            );
          }
          _matchAndBind(
            element,
            subValue,
            environment,
            irrefutable: irrefutable,
          );
        }

        // Handle rest element
        final restStartIndex = beforeRestCount;
        final restEndIndex = value.length - afterRestCount;
        final restValues = value.sublist(restStartIndex, restEndIndex);

        if (restElement.pattern != null) {
          // Rest element has a pattern (e.g., ...rest), bind the sublist
          if (Logger.isDebug) {
            Logger.debug(
              "[_matchAndBind]   Matching rest element: ${restElement.pattern!.runtimeType} against List of ${restValues.length} elements",
            );
          }
          _matchAndBind(
            restElement.pattern!,
            restValues,
            environment,
            irrefutable: irrefutable,
          );
        }
        // If restElement.pattern is null, it's just "..." (anonymous rest), no binding needed

        // Match elements after rest
        for (int i = 0; i < afterRestCount; i++) {
          final patternIndex = restElementIndex + 1 + i;
          final valueIndex = value.length - afterRestCount + i;
          final element = pattern.elements[patternIndex];
          final subValue = value[valueIndex];

          if (Logger.isDebug) {
            Logger.debug(
              "[_matchAndBind]   Matching list element $valueIndex (after rest): ${element.runtimeType} against ${subValue?.runtimeType}",
            );
          }
          _matchAndBind(
            element,
            subValue,
            environment,
            irrefutable: irrefutable,
          );
        }
      }
      if (Logger.isDebug) {
        Logger.debug("[_matchAndBind] List pattern matched successfully.");
      }
    } else if (pattern is SMapPattern) {
      // Handles: {'key': p1, 'key2': p2, ...}, including rest elements like
      // {'key': p1, ...rest}. Besides native Maps, a map-like object (e.g. a
      // script class extending MapBase) is matched through containsKey /
      // operator [] / keys — never length, which the class may not implement.
      final Object? mapValue = value is BridgedInstance &&
              value.nativeObject is Map
          ? value.nativeObject
          : value;
      final bool isNativeMap = mapValue is Map;
      final bool isMapLike = mapValue is InterpretedInstance;
      if (!isNativeMap && !isMapLike) {
        throw PatternMatchD4rtException(
          "Expected a Map, but got ${value?.runtimeType}",
        );
      }

      Object? invokeMapLikeMethod(
        InterpretedInstance receiver,
        String name,
        List<Object?> args,
      ) {
        Object? member;
        try {
          member = receiver.getForInvocation(name, visitor: this);
        } catch (_) {
          member = receiver.get(name, visitor: this);
        }
        if (member is ExtensionMemberCallable) {
          return member.call(this, [receiver, ...args], const {});
        }
        if (member is Callable) {
          return member.call(this, args, const {});
        }
        return member;
      }

      Object? lookupMapValue(Object? key) {
        if (mapValue is Map) return mapValue[key];
        final instance = mapValue as InterpretedInstance;
        final operatorMethod = instance.findOperator('[]');
        if (operatorMethod != null) {
          try {
            return operatorMethod.bind(instance).call(this, [key], const {});
          } on ReturnException catch (e) {
            return e.value;
          }
        }
        return invokeMapLikeMethod(instance, '[]', [key]);
      }

      Iterable<Object?> mapKeys() {
        if (mapValue is Map) return mapValue.keys;
        final instance = mapValue as InterpretedInstance;
        final keys = instance.get('keys', visitor: this);
        if (keys is Iterable) return keys;
        if (keys is BridgedInstance && keys.nativeObject is Iterable) {
          return keys.nativeObject as Iterable;
        }
        return const [];
      }

      bool mapContainsKey(Object? key) {
        if (mapValue is Map) return mapValue.containsKey(key);
        final instance = mapValue as InterpretedInstance;
        try {
          final result = invokeMapLikeMethod(instance, 'containsKey', [key]);
          if (result is bool) return result;
        } catch (_) {
          // Fall through to a key scan below.
        }
        return mapKeys().any((candidate) => candidate == key);
      }

      final Set<Object?> matchedKeys = {};

      // Match regular entries first
      for (int i = 0; i < pattern.elements.length; i++) {
        final element = pattern.elements[i];

        // ignore: unnecessary_type_check
        if (element is SMapPatternEntry) {
          final keyPatternExpr = element.key;
          final valuePattern = element.value;

          final keyToLookup = keyPatternExpr.accept<Object?>(this);

          if (!mapContainsKey(keyToLookup)) {
            throw PatternMatchD4rtException(
              "Map pattern key '$keyToLookup' not found in the map.",
            );
          }

          final subValue = lookupMapValue(keyToLookup);
          if (Logger.isDebug) {
            Logger.debug(
              "[_matchAndBind]   Matching map entry '$keyToLookup': ${valuePattern.runtimeType} against ${subValue?.runtimeType}",
            );
          }
          _matchAndBind(
            valuePattern,
            subValue,
            environment,
            irrefutable: irrefutable,
          );
          matchedKeys.add(keyToLookup);
        } else if (element is SRestPatternElement) {
          // Handle rest element
          final remainingEntries = <Object?, Object?>{};
          if (mapValue is Map) {
            for (final entry in mapValue.entries) {
              if (!matchedKeys.contains(entry.key)) {
                remainingEntries[entry.key] = entry.value;
              }
            }
          } else {
            for (final key in mapKeys()) {
              if (!matchedKeys.contains(key)) {
                remainingEntries[key] = lookupMapValue(key);
              }
            }
          }

          if (element.pattern != null) {
            // Rest element has a pattern (e.g., ...rest), bind the remaining map
            if (Logger.isDebug) {
              Logger.debug(
                "[_matchAndBind]   Matching rest element: ${element.pattern!.runtimeType} against Map of ${remainingEntries.length} entries",
              );
            }
            _matchAndBind(
              element.pattern!,
              remainingEntries,
              environment,
              irrefutable: irrefutable,
            );
          }
          // If element.pattern is null, it's just "..." (anonymous rest), no binding needed
        } else {
          throw StateD4rtException(
            "Unexpected MapPatternElement type: ${element.runtimeType}",
          );
        }
      }

      if (Logger.isDebug) {
        Logger.debug("[_matchAndBind] Map pattern matched successfully.");
      }
    } else if (pattern is SRecordPattern) {
      if (Logger.isDebug) {
        Logger.debug(
          '[_matchAndBind] Matching pattern ${pattern.runtimeType} against value ${value.runtimeType}',
        );
      }
      // Coerce native Dart positional records (e.g. `(int, T)` yielded by
      // `Iterable.indexed`) into an InterpretedRecord so record patterns match.
      if (value is! InterpretedRecord) {
        if (value is (Object?, Object?)) {
          value = InterpretedRecord([value.$1, value.$2], const {});
        } else if (value is (Object?, Object?, Object?)) {
          value = InterpretedRecord([value.$1, value.$2, value.$3], const {});
        } else if (value is (Object?, Object?, Object?, Object?)) {
          value = InterpretedRecord([
            value.$1,
            value.$2,
            value.$3,
            value.$4,
          ], const {});
        } else if (value is (Object?,)) {
          value = InterpretedRecord([value.$1], const {});
        }
      }
      if (value is! InterpretedRecord) {
        if (Logger.isDebug) {
          Logger.debug(
            'DEBUG [_matchAndBind] Mismatch: Value is not an InterpretedRecord.',
          );
        }
        // Failure case handled by throwing or returning normally if not exhaustive
        // Depending on context (declaration vs refutable)
        // For now, let's assume declaration context (must match or throw)
        throw PatternMatchD4rtException(
          'Expected a Record, but got ${value?.runtimeType}',
        ); // Corrected message
      }

      final positionalPatternFields = pattern.fields
          .cast<SPatternField>()
          .where((f) => f.name == null)
          .toList();
      final namedPatternFieldsNodes = pattern.fields
          .cast<SPatternField>()
          .where((f) => f.name != null)
          .toList();

      if (Logger.isDebug) {
        Logger.debug(
          '[_matchAndBind]   Pattern positional fields count: ${positionalPatternFields.length}',
        );
      }
      if (Logger.isDebug) {
        Logger.debug(
          '[_matchAndBind]   Value positional fields count: ${value.positionalFields.length}',
        );
      }
      if (Logger.isDebug) {
        Logger.debug(
          '[_matchAndBind]   Pattern named fields count: ${namedPatternFieldsNodes.length}',
        );
      }
      if (Logger.isDebug) {
        Logger.debug(
          '[_matchAndBind]   Value named fields count: ${value.namedFields.length}',
        );
      }

      // Check positional fields count FIRST
      if (positionalPatternFields.length > value.positionalFields.length) {
        // Adjusted error message to match test expectation
        throw RuntimeD4rtException(
          'Pattern match failed: Record pattern expected at least ${positionalPatternFields.length} positional fields, but Record only has ${value.positionalFields.length}.',
        );
      }

      // Match positional fields
      for (int i = 0; i < positionalPatternFields.length; i++) {
        final fieldPatternNode = positionalPatternFields[i];
        final fieldValue = value.positionalFields[i];
        if (Logger.isDebug) {
          Logger.debug(
            'DEBUG [_matchAndBind]   Matching record positional field $i: ${fieldPatternNode.runtimeType} against ${fieldValue?.runtimeType ?? 'null'}',
          );
        }

        // Assume fieldPatternNode IS a RecordPatternField because it came from pattern.fields
        // We need the actual pattern nested within the field.
        // Directly access .pattern assuming the node type is correct (dynamic access if needed)
        final fieldPattern = (fieldPatternNode as dynamic).pattern;

        // Recursive call, rely on exceptions for failure
        _matchAndBind(
          fieldPattern,
          fieldValue,
          environment,
          irrefutable: irrefutable,
        );
        if (Logger.isDebug) {
          Logger.debug(
            'DEBUG [_matchAndBind]     Positional field $i match success.',
          );
        }
      }

      // Match named fields
      for (final fieldNode in namedPatternFieldsNodes) {
        // We know fieldNode has name != null here
        // fieldNode is SPatternField from the cast above

        // Use the corrected access path
        // For shorthand syntax (:name), field name comes from the pattern itself
        String? fieldName = fieldNode.name?.name;
        if (fieldName == null) {
          // Shorthand syntax: (:name) - name comes from the pattern
          final fieldSubPattern = fieldNode.pattern;
          if (fieldSubPattern is SDeclaredVariablePattern) {
            fieldName = fieldSubPattern.name;
          }
        }
        if (fieldName == null) {
          // This case implies we couldn't determine the field name from either source
          throw StateD4rtException(
            'Internal error: Named field detected but name lexeme is null.',
          );
        }

        if (Logger.isDebug) {
          Logger.debug(
            'DEBUG [_matchAndBind]   Matching record named field \'$fieldName\': ${fieldNode.pattern.runtimeType} against value type ${value.namedFields[fieldName]?.runtimeType ?? 'null'}',
          );
        }

        if (!value.namedFields.containsKey(fieldName)) {
          throw PatternMatchD4rtException(
            'Record pattern named field \'$fieldName\' not found in the record.',
          );
        }
        final fieldValue = value.namedFields[fieldName];

        // Recursive match on the pattern inside the field
        _matchAndBind(
          fieldNode.pattern,
          fieldValue,
          environment,
          irrefutable: irrefutable,
        );
        if (Logger.isDebug) {
          Logger.debug(
            'DEBUG [_matchAndBind]     Named field \'$fieldName\' match success.',
          );
        }
      }

      if (Logger.isDebug) {
        Logger.debug('[_matchAndBind] Record pattern matched successfully.');
      }
      // Success: function completes normally
    } else if (pattern is SObjectPattern) {
      // Handles: ClassName(field1: pattern1, field2: pattern2)
      final objTypeName = pattern.type.name!.name;
      if (Logger.isDebug) {
        Logger.debug(
          '[_matchAndBind] Matching object pattern $objTypeName against value ${value?.runtimeType}',
        );
      }

      // Get the expected type name (for the diagnostic; the test itself is by
      // annotation, not by name)
      final expectedTypeName = objTypeName;

      // SCC18: this used to be a fourth private type test — a name-equality
      // walk for interpreted instances, a hardcoded ladder for seven builtins,
      // an `actualTypeName.endsWith(expectedTypeName)` heuristic, and finally
      // "the name resolves to *a* RuntimeType, so call it a match". That last
      // fallback is why `case int()` matched the String 's': `int` resolves, so
      // it said yes without ever looking at the value. Asking the `is`
      // predicate answers all four shapes at once and keeps object patterns
      // consistent with `x is T`.
      if (!_valueHasType(pattern.type, value)) {
        final actualTypeName = value is InterpretedInstance
            ? value.klass.name
            : value?.runtimeType.toString() ?? 'null';
        throw PatternMatchD4rtException(
          "Object pattern expected type '$expectedTypeName', but got '$actualTypeName'",
        );
      }

      // Match each field pattern
      for (final field in pattern.fields) {
        final pf = field;
        final fieldName = pf.name;
        final fieldPattern = pf.pattern;

        // Get the field name string - handle shorthand syntax (:fieldName)
        String fieldNameStr;
        if (fieldName != null && fieldName.name != null) {
          fieldNameStr = fieldName.name!;
        } else if (fieldPattern is SDeclaredVariablePattern) {
          // Shorthand syntax: (:fieldName) means field name is the variable name
          fieldNameStr = fieldPattern.name;
        } else {
          throw PatternMatchD4rtException(
            "Object pattern field name could not be determined",
          );
        }

        // Extract the field value from the object
        final fieldValue = _readPatternField(
          originalPatternValue,
          value,
          fieldNameStr,
        );

        if (Logger.isDebug) {
          Logger.debug(
            "[_matchAndBind]   Matching object field '$fieldNameStr': ${fieldPattern.runtimeType} against ${fieldValue?.runtimeType}",
          );
        }
        _matchAndBind(
          fieldPattern,
          fieldValue,
          environment,
          irrefutable: irrefutable,
          contextType: irrefutable
              ? _patternFieldContextType(pattern, fieldNameStr)
              : null,
        );
      }

      if (Logger.isDebug) {
        Logger.debug("[_matchAndBind] Object pattern matched successfully.");
      }
    } else if (pattern is SRelationalPattern) {
      // Handle relational patterns (>= x, <= x, > x, < x, == x, != x).
      // Dart resolves them through the matched value's operator methods; the
      // operand sits in the parameter's context type, which performs int to
      // double conversion and generic function instantiation.
      var operand = pattern.operand.accept<Object?>(this);
      final operator = pattern.operator;
      if (Logger.isDebug) {
        Logger.debug(
          "[_matchAndBind] SRelationalPattern: comparing $value $operator $operand",
        );
      }
      bool matches = false;
      var handledByOperator = false;
      if (operator != '==' && operator != '!=') {
        InterpretedFunction? operatorMethod;
        RuntimeValue? operatorReceiver;
        if (value is InterpretedInstance) {
          operatorMethod = value.findOperator(operator);
          operatorReceiver = value;
        } else if (value is InterpretedExtensionTypeInstance) {
          operatorMethod = value.extensionType.methods[operator];
          operatorReceiver = value;
        }
        if (operatorMethod != null && operatorReceiver != null) {
          final opType = operatorMethod.callableRuntimeType;
          if (opType is FunctionRuntimeType &&
              opType.positionalParameterTypes.isNotEmpty) {
            operand = _coerceValueForTargetType(
              operand,
              opType.positionalParameterTypes.first,
            );
          }
          try {
            final result = operatorMethod
                .bind(operatorReceiver)
                .call(this, [operand], const {});
            matches = result == true;
          } on ReturnException catch (e) {
            matches = e.value == true;
          }
          handledByOperator = true;
        }
      }
      if (!handledByOperator) {
        if (value is Comparable && operand is Comparable) {
          final cmp = value.compareTo(operand);
          switch (operator) {
            case '<':
              matches = cmp < 0;
            case '<=':
              matches = cmp <= 0;
            case '>':
              matches = cmp > 0;
            case '>=':
              matches = cmp >= 0;
            case '==':
              matches = value == operand;
            case '!=':
              matches = value != operand;
            default:
              throw UnimplementedD4rtException(
                "Relational pattern operator not supported: $operator",
              );
          }
        } else if (operator == '==') {
          matches = value == operand;
        } else if (operator == '!=') {
          matches = value != operand;
        } else {
          throw PatternMatchD4rtException(
            "Cannot compare $value ($operator) with $operand - not both Comparable",
          );
        }
      }
      if (!matches) {
        throw PatternMatchD4rtException(
          "Relational pattern $operator $operand did not match value $value",
        );
      }
    } else if (pattern is SLogicalOrPattern) {
      // Lim-8, Bug-13, Bug-68 FIX: Handle Logical OR patterns (pattern1 || pattern2)
      // Try matching the left operand first, if that fails, try the right operand
      if (Logger.isDebug) {
        Logger.debug(
          "[_matchAndBind] SLogicalOrPattern: trying left operand ${pattern.leftOperand.runtimeType}",
        );
      }
      try {
        _matchAndBind(
          pattern.leftOperand,
          value,
          environment,
          irrefutable: irrefutable,
          contextType: contextType,
        );
        if (Logger.isDebug) {
          Logger.debug(
            "[_matchAndBind] SLogicalOrPattern: left operand matched",
          );
        }
        return; // Left matched, done
      } on PatternMatchD4rtException {
        // Left didn't match, try right
        if (Logger.isDebug) {
          Logger.debug(
            "[_matchAndBind] SLogicalOrPattern: left failed, trying right operand ${pattern.rightOperand.runtimeType}",
          );
        }
        _matchAndBind(
          pattern.rightOperand,
          value,
          environment,
          irrefutable: irrefutable,
          contextType: contextType,
        );
        if (Logger.isDebug) {
          Logger.debug(
            "[_matchAndBind] SLogicalOrPattern: right operand matched",
          );
        }
        // If right also throws, the exception propagates up
      }
    } else if (pattern is SLogicalAndPattern) {
      // G-DOV-3/4 FIX: Handle Logical AND patterns (pattern1 && pattern2)
      // Both operands must match for the pattern to match
      if (Logger.isDebug) {
        Logger.debug(
          "[_matchAndBind] SLogicalAndPattern: trying left operand ${pattern.leftOperand.runtimeType}",
        );
      }
      _matchAndBind(
        pattern.leftOperand,
        value,
        environment,
        irrefutable: irrefutable,
        contextType: contextType,
      );
      if (Logger.isDebug) {
        Logger.debug(
          "[_matchAndBind] SLogicalAndPattern: left matched, trying right operand ${pattern.rightOperand.runtimeType}",
        );
      }
      _matchAndBind(
        pattern.rightOperand,
        value,
        environment,
        irrefutable: irrefutable,
        contextType: contextType,
      );
      if (Logger.isDebug) {
        Logger.debug(
          "[_matchAndBind] SLogicalAndPattern: both operands matched",
        );
      }
    } else if (pattern is SCastPattern) {
      // Cast patterns (e.g. `var x as Type`, `_ as Null`) assert the cast and
      // throw TypeError (not a pattern match failure) when the value does not
      // satisfy the target type.
      final targetType = pattern.type;
      if (Logger.isDebug) {
        Logger.debug(
          "[_matchAndBind] SCastPattern: casting value to ${targetType.toString()}",
        );
      }

      bool castSucceeds;
      if (targetType is SNamedType &&
          targetType.importPrefix == null &&
          (targetType.name?.name == 'dynamic' ||
              targetType.name?.name == 'void')) {
        castSucceeds = true;
      } else {
        try {
          castSucceeds = _valueHasType(targetType, value);
        } on InternalInterpreterD4rtException {
          castSucceeds = value != null || targetType.isNullable;
        }
      }

      if (!castSucceeds) {
        final typeDesc = targetType is SNamedType
            ? (targetType.importPrefix != null
                  ? '${targetType.importPrefix!.name}.${targetType.name?.name ?? '?'}'
                  : targetType.name?.name ?? '?')
            : targetType.runtimeType.toString();
        final valueDesc = value?.runtimeType.toString() ?? 'Null';
        throw D4rtTypeError(
          "Cast pattern failed: value of type $valueDesc cannot be cast to $typeDesc",
        );
      }

      // Cast succeeded, now match the sub-pattern
      _matchAndBind(
        pattern.pattern,
        value,
        environment,
        irrefutable: irrefutable,
        contextType: contextType,
      );
      if (Logger.isDebug) {
        Logger.debug("[_matchAndBind] SCastPattern: matched successfully");
      }
    } else if (pattern is SParenthesizedPattern) {
      _matchAndBind(
        pattern.pattern,
        value,
        environment,
        irrefutable: irrefutable,
        contextType: contextType,
      );
    } else if (pattern is SNullAssertPattern) {
      if (value == null) {
        throw D4rtTypeError('Null check operator used on a null value');
      }
      _matchAndBind(
        pattern.pattern,
        value,
        environment,
        irrefutable: irrefutable,
        contextType: contextType,
      );
    } else if (pattern is SNullCheckPattern) {
      if (value == null) {
        throw PatternMatchD4rtException(
          'Null check pattern did not match null',
        );
      }
      _matchAndBind(
        pattern.pattern,
        value,
        environment,
        irrefutable: irrefutable,
        contextType: contextType,
      );
    } else {
      throw UnimplementedD4rtException(
        "Pattern type not yet supported in _matchAndBind: ${pattern.runtimeType}",
      );
    }
  }

  final List<InterpretedRecord> _canonicalConstRecords = <InterpretedRecord>[];

  InterpretedRecord _canonicalizeConstRecord(InterpretedRecord record) {
    for (final existing in _canonicalConstRecords) {
      if (existing.positionalFields.length == record.positionalFields.length &&
          existing.namedFields.length == record.namedFields.length) {
        var same = true;
        for (var i = 0; i < existing.positionalFields.length; i++) {
          if (!identical(
            existing.positionalFields[i],
            record.positionalFields[i],
          )) {
            same = false;
            break;
          }
        }
        if (same) {
          for (final entry in existing.namedFields.entries) {
            if (!record.namedFields.containsKey(entry.key) ||
                !identical(entry.value, record.namedFields[entry.key])) {
              same = false;
              break;
            }
          }
        }
        if (same) return existing;
      }
    }
    _canonicalConstRecords.add(record);
    return record;
  }

  @override
  Object? visitRecordLiteral(SRecordLiteral node) {
    final inConst = node.isConst || _constContextDepth > 0;
    final positional = <Object?>[];
    final named = <String, Object?>{};

    if (inConst) _constContextDepth++;
    try {
      for (final field in node.fields) {
        if (field is SRecordLiteralNamedField) {
          final name = field.name.name;
          final value = field.fieldExpression.accept<Object?>(this);
          if (named.containsKey(name)) {
            throw RuntimeD4rtException(
              "Record literal field '$name' specified more than once.",
            );
          }
          named[name] = value;
        } else {
          // Positional field: expression (Dart 3 allows interleaving with named fields)
          positional.add(field.accept<Object?>(this));
        }
      }
    } finally {
      if (inConst) _constContextDepth--;
    }
    if (Logger.isDebug) {
      Logger.debug(
        "[visitRecordLiteral] Created record: ($positional, $named)",
      );
    }
    final record = InterpretedRecord(positional, named);
    return inConst ? _canonicalizeConstRecord(record) : record;
  }

  @override
  Object? visitPatternAssignment(SPatternAssignment node) {
    // 1. Evaluate the right-hand side expression
    final rhsValue = node.expression.accept<Object?>(this);

    // 2. Match the pattern against the value and bind variables
    try {
      _matchAndBind(node.pattern, rhsValue, environment, irrefutable: true);
    } on PatternMatchD4rtException catch (e) {
      // Convert pattern match failures into standard RuntimeErrors for assignment expressions
      throw RuntimeD4rtException("Pattern assignment failed: ${e.message}");
    } catch (e) {
      // Catch other potential errors during binding
      throw RuntimeD4rtException("Error during pattern assignment: $e");
    }

    // 3. Pattern assignment expression evaluates to the RHS value
    return rhsValue;
  }

  @override
  Object? visitSwitchExpression(SSwitchExpression node) {
    Object? switchValue = node.expression.accept<Object?>(this);
    while (switchValue is InterpretedExtensionTypeInstance) {
      switchValue = switchValue.representationValue;
    }
    final originalEnvironment = environment; // Backup current environment

    for (final caseExpr in node.cases) {
      final switchCase = caseExpr;
      final switchGp = switchCase.guardedPattern;
      final pattern = switchGp.pattern;
      final guard = switchGp.whenClause?.expression;
      final body = switchCase.expression;

      // Create a temporary environment for this case's pattern variables
      // Enclose the *original* environment where the switch expression is evaluated
      final caseEnvironment = Environment(enclosing: originalEnvironment);

      try {
        // Attempt to match and bind variables in the temporary environment
        _matchAndBind(pattern, switchValue, caseEnvironment);
        if (Logger.isDebug) {
          Logger.debug(
            "[SwitchExpr] Pattern ${pattern.runtimeType} matched value ${switchValue?.runtimeType}",
          );
        }

        // Pattern matched, now check the guard (if it exists)
        bool guardPassed = true;
        if (guard != null) {
          final previousVisitorEnv = environment; // Backup
          try {
            environment = caseEnvironment; // Evaluate guard in case scope
            final guardResult = guard.accept<Object?>(this);
            if (guardResult is! bool) {
              throw RuntimeD4rtException(
                "Switch expression 'when' clause must evaluate to a boolean.",
              );
            }
            guardPassed = guardResult;
            if (Logger.isDebug) {
              Logger.debug("[SwitchExpr] Guard evaluated to: $guardPassed");
            }
          } finally {
            environment = previousVisitorEnv; // Restore
          }
        }

        // If guard passed (or no guard), evaluate and return the body result
        if (guardPassed) {
          if (Logger.isDebug) {
            Logger.debug(
              "[SwitchExpr] Guard passed or absent. Evaluating body.",
            );
          }

          final previousVisitorEnv = environment; // Backup
          try {
            environment = caseEnvironment; // Evaluate body in case scope
            final result = body.accept<Object?>(this);
            if (Logger.isDebug) {
              Logger.debug(
                "[SwitchExpr] Body evaluated to: $result. Returning.",
              );
            }
            return result; // Return the result of the matching case's body
          } finally {
            environment = previousVisitorEnv; // Restore
          }
        }
      } on PatternMatchD4rtException catch (e) {
        // Pattern didn't match, try the next case
        if (Logger.isDebug) {
          Logger.debug(
            "[SwitchExpr] Pattern ${pattern.runtimeType} did not match: ${e.message}. Trying next case.",
          );
        }
        continue;
      }
      // If we reach here, it means the pattern matched but the guard failed.
      if (Logger.isDebug) {
        Logger.debug(
          "[SwitchExpr] Pattern matched but guard failed. Trying next case.",
        );
      }
    } // End of loop through cases

    // If no case matched and returned a value
    throw RuntimeD4rtException(
      "Switch expression was not exhaustive for value: $switchValue (${switchValue?.runtimeType})",
    );
  }

  @override
  Object? visitExtensionDeclaration(SExtensionDeclaration node) {
    final extensionName = node.name?.name;
    if (Logger.isDebug) {
      Logger.debug(
        "[visitExtensionDeclaration] Declaring extension: ${extensionName ?? '<unnamed>'}",
      );
    }

    // 1. Resolve the 'on' type
    final onTypeNode = node.extendedType;
    if (onTypeNode == null) {
      // This might happen for extension types, which are different.
      // For now, assume classic extensions always have an 'on' clause.
      Logger.warn(
        "[visitExtensionDeclaration] Extension '${extensionName ?? '<unnamed>'}' has no 'on' clause, skipping.",
      );
      return null;
    }

    // Create a temporary environment with the extension's own type parameters
    // so `on FutureOr<T>`, `on List<T>`, `on R Function(P)`, etc. resolve them.
    final Environment onTypeEnv;
    if (node.typeParameters != null &&
        node.typeParameters!.typeParameters.isNotEmpty) {
      onTypeEnv = Environment(enclosing: environment);
      for (final tp in node.typeParameters!.typeParameters) {
        final tpName = tp.name?.name;
        if (tpName != null) {
          onTypeEnv.define(tpName, const NamedRuntimeType('dynamic'));
        }
      }
      // Second pass: resolve type parameter bounds if any.
      for (final tp in node.typeParameters!.typeParameters) {
        final tpName = tp.name?.name;
        if (tpName != null && tp.bound != null) {
          try {
            final boundType = _resolveTypeAnnotationWithEnvironment(
              tp.bound,
              onTypeEnv,
              preserveTypeArguments: true,
            );
            onTypeEnv.define(tpName, boundType);
          } catch (_) {}
        }
      }
    } else {
      onTypeEnv = environment;
    }

    // Resolve the type name from the AST node
    String onTypeName;
    bool isOnNullableType = false; // G-DOV-10/11: Track nullable on-type
    RuntimeType? preResolvedOnType;
    if (onTypeNode is SNamedType) {
      onTypeName = onTypeNode.name!.name;
      isOnNullableType = onTypeNode.isNullable; // Check for 'T?' syntax
      if (onTypeNode.typeArguments != null &&
          onTypeNode.typeArguments!.arguments.isNotEmpty &&
          onTypeName != 'FutureOr') {
        try {
          var resolved = _resolveTypeAnnotationWithEnvironment(
            onTypeNode,
            onTypeEnv,
            preserveTypeArguments: true,
          );
          if (resolved is NullableRuntimeType) {
            resolved = resolved.inner;
          }
          preResolvedOnType = resolved;
        } catch (_) {
          // Fall through to base-name resolution below.
        }
      }
    } else {
      // A function type (`on String Function(int)`), a record type: the
      // general resolver handles them; the name path below cannot.
      onTypeName = '';
      isOnNullableType = onTypeNode.isNullable;
      try {
        preResolvedOnType = _resolveTypeAnnotationWithEnvironment(
          onTypeNode,
          onTypeEnv,
          preserveTypeArguments: true,
        );
      } catch (_) {
        preResolvedOnType = const NamedRuntimeType('dynamic');
      }
    }

    // Look up the RuntimeType in the environment (or match an extension type
    // parameter such as `extension E<T> on T` or `extension E<T extends num> on T`).
    RuntimeType onRuntimeType;
    final matchedTypeParam = node.typeParameters?.typeParameters
        .where((tp) => tp.name?.name == onTypeName)
        .firstOrNull;
    if (preResolvedOnType != null) {
      onRuntimeType = preResolvedOnType;
    } else if (matchedTypeParam != null) {
      if (matchedTypeParam.bound != null) {
        try {
          onRuntimeType = _resolveTypeAnnotationWithEnvironment(
            matchedTypeParam.bound,
            onTypeEnv,
          );
        } catch (_) {
          onRuntimeType = const NamedRuntimeType('dynamic');
        }
      } else {
        onRuntimeType = const NamedRuntimeType('dynamic');
      }
    } else if (onTypeName == 'dynamic') {
      onRuntimeType = const NamedRuntimeType('dynamic');
    } else if (onTypeName == 'void') {
      onRuntimeType = canonicalVoidType;
    } else if (onTypeName == 'FutureOr') {
      onRuntimeType = _resolveTypeAnnotationWithEnvironment(
        onTypeNode,
        onTypeEnv,
        preserveTypeArguments: true,
      );
    } else {
      try {
        final typeValue = environment.get(onTypeName);

        // Handle Resolution of Native/Bridged Types
        if (typeValue is RuntimeType) {
          // Standard case: Found an InterpretedClass/Mixin or existing BridgedClass
          onRuntimeType = typeValue;
          if (Logger.isDebug) {
            Logger.debug(
              "[visitExtensionDeclaration] Resolved 'on' type '$onTypeName' to RuntimeType: ${onRuntimeType.name}",
            );
          }
        } else if (typeValue is NativeFunction) {
          // Heuristic: If environment.get returns a NativeFunction for a common type name,
          // assume it represents the native type and find/create a corresponding BridgedClass.
          // This relies on the global environment being populated correctly with type bridges.
          BridgedClass? bridgedType = _getBridgedClassForNativeType(onTypeName);
          if (bridgedType != null) {
            onRuntimeType = bridgedType;
            if (Logger.isDebug) {
              Logger.debug(
                "[visitExtensionDeclaration] Resolved native 'on' type '$onTypeName' to BridgedClass: ${onRuntimeType.name}",
              );
            }
          } else {
            // We found something, but couldn't map it to a known bridged type
            throw RuntimeD4rtException(
              "Symbol '$onTypeName' resolved to NativeFunction but could not map to a known BridgedClass.",
            );
          }
        } else {
          // Resolved to something unexpected (e.g., an instance, null, etc.)
          throw RuntimeD4rtException(
            "Symbol '$onTypeName' resolved to non-type: ${typeValue?.runtimeType}",
          );
        }
      } on RuntimeD4rtException catch (e) {
        // SCC31: the type named in `on T` resolved to nothing at all, which is a
        // question here rather than an answer — a core type may still be reachable
        // as a bridge. Asked by type and by exact name: the old
        // `e.message.contains(...)` made a formatted diagnostic load-bearing, and
        // also took this branch when the name merely *appeared* in an unrelated
        // failure's message.
        if (e is UndefinedNameD4rtException && e.name == onTypeName) {
          // Special handling for core types that might not be explicitly defined if stdlib wasn't fully loaded?
          // Or maybe they are always NativeFunctions?
          BridgedClass? coreBridgedType = _getBridgedClassForNativeType(
            onTypeName,
          );
          if (coreBridgedType != null) {
            onRuntimeType = coreBridgedType;
            if (Logger.isDebug) {
              Logger.debug(
                "[visitExtensionDeclaration] Resolved unfound core 'on' type '$onTypeName' to BridgedClass: ${onRuntimeType.name}",
              );
            }
          } else {
            // `void`, `FutureOr<T>`, a prefixed type: names the bare
            // environment lookup cannot answer but the general type
            // resolver can.
            RuntimeType? resolved;
            try {
              resolved = _resolveTypeAnnotation(
                onTypeNode,
                preserveTypeArguments: true,
              );
            } catch (_) {
              resolved = null;
            }
            if (resolved != null) {
              onRuntimeType = resolved;
            } else {
              // Type genuinely not found or not a recognized core type
              throw RuntimeD4rtException(
                "Could not resolve 'on' type '$onTypeName' for extension '${extensionName ?? '<unnamed>'}': Type not found or not a recognized core type.",
              );
            }
          }
        } else {
          // Propagate other RuntimeErrors (like the non-type error from above)
          RuntimeType? resolved;
          try {
            resolved = _resolveTypeAnnotation(
              onTypeNode,
              preserveTypeArguments: true,
            );
          } catch (_) {
            resolved = null;
          }
          if (resolved != null) {
            onRuntimeType = resolved;
          } else {
            throw RuntimeD4rtException(
              "Could not resolve 'on' type '$onTypeName' for extension '${extensionName ?? '<unnamed>'}': ${e.message}",
            );
          }
        }
      }
    }

    // 2. Process members (methods, getters, setters, operators) - both instance and static
    final members = <String, Callable>{};
    // ghissues56: setters apart, so a getter and a setter of one name are
    // both kept (in one map the second replaced the first).
    final setters = <String, Callable>{};
    final staticMethods = <String, Callable>{};
    final staticGetters = <String, Callable>{};
    final staticSetters = <String, Callable>{};
    final staticFields = <String, Object?>{};

    for (final member in node.body.members) {
      if (member is SMethodDeclaration) {
        final methodName =
            member.name!.name; // Operator names like '+', '[]' are also lexemes

        if (member.isStatic) {
          // Handle static methods, getters, and setters
          final function = InterpretedFunction.method(
            member,
            environment,
            null,
          );

          if (member.isGetter) {
            staticGetters[methodName] = function;
            if (Logger.isDebug) {
              Logger.debug(
                "[visitExtensionDeclaration]   Added static getter: $methodName",
              );
            }
          } else if (member.isSetter) {
            staticSetters[methodName] = function;
            if (Logger.isDebug) {
              Logger.debug(
                "[visitExtensionDeclaration]   Added static setter: $methodName",
              );
            }
          } else {
            staticMethods[methodName] = function;
            if (Logger.isDebug) {
              Logger.debug(
                "[visitExtensionDeclaration]   Added static method: $methodName",
              );
            }
          }
        } else {
          // Create InterpretedExtensionMethod for instance method-like declarations
          final function = InterpretedExtensionMethod(
            member,
            environment,
            onRuntimeType,
            extensionTypeParameters: [
              for (final typeParameter
                  in node.typeParameters?.typeParameters ?? const [])
                ?typeParameter.name?.name,
            ],
            onTypeAnnotation: onTypeNode,
          );
          if (member.isSetter) {
            setters[methodName] = function;
          } else if (member.isOperator &&
              methodName == '-' &&
              members[methodName] is ExtensionMemberCallable) {
            // Unary and binary `-` coexist under one name; keep both and
            // dispatch on the argument count at call time.
            final existing = members[methodName]! as ExtensionMemberCallable;
            final existingArity = existing.arity;
            members[methodName] = existingArity == 0
                ? ExtensionOperatorOverloadCallable(existing, function)
                : ExtensionOperatorOverloadCallable(function, existing);
          } else {
            members[methodName] = function;
          }
          String memberType = "method";
          if (member.isGetter) memberType = "getter";
          if (member.isSetter) memberType = "setter";
          if (member.isOperator) memberType = "operator";
          if (Logger.isDebug) {
            Logger.debug(
              "[visitExtensionDeclaration]   Added extension $memberType: $methodName",
            );
          }
        }
      } else if (member is SFieldDeclaration) {
        // Only static fields are allowed in extensions.
        if (!member.isStatic) {
          Logger.warn(
            "[visitExtensionDeclaration] Instance fields are not allowed in extensions. Skipping field '$member'.",
          );
          continue; // Skip instance fields
        }
        // Handle static fields - store in the InterpretedExtension object
        for (final variable in member.fields!.variables) {
          final fieldName = variable.name!.name;
          Object? value;
          if (variable.initializer != null) {
            // Evaluate static initializer immediately in the current environment
            try {
              value = variable.initializer!.accept<Object?>(this);
            } catch (e) {
              throw RuntimeD4rtException(
                "Error evaluating static initializer for extension field '$fieldName': $e",
              );
            }
          }
          // Store in staticFields map instead of environment
          staticFields[fieldName] = value;
          if (Logger.isDebug) {
            Logger.debug(
              "[visitExtensionDeclaration]   Stored static field: $fieldName",
            );
          }
        }
      } else {
        Logger.warn(
          "[visitExtensionDeclaration] Unsupported extension member type: ${member.runtimeType}. Skipping.",
        );
      }
    }

    // 3. Create and store the InterpretedExtension
    final interpretedExtension = InterpretedExtension(
      name: extensionName,
      onType: onRuntimeType,
      isOnNullableType: isOnNullableType, // G-DOV-10/11: Pass nullable flag
      members: members,
      setters: setters,
      staticMethods: staticMethods,
      staticGetters: staticGetters,
      staticSetters: staticSetters,
      staticFields: staticFields,
    );
    // Tag the extension with its library (a static fact names it by
    // library + name), and point its members back at it so a bare
    // identifier in a member body finds the extension's own members first.
    interpretedExtension.libraryUri =
        moduleContext.currentLibrary?.toString();
    for (final member in [...members.values, ...setters.values]) {
      if (member is InterpretedExtensionMethod) {
        member.extensionDef = interpretedExtension;
      } else if (member is ExtensionOperatorOverloadCallable) {
        if (member.unary is InterpretedExtensionMethod) {
          (member.unary as InterpretedExtensionMethod).extensionDef =
              interpretedExtension;
        }
        if (member.binary is InterpretedExtensionMethod) {
          (member.binary as InterpretedExtensionMethod).extensionDef =
              interpretedExtension;
        }
      }
    }

    // How to store it? In the environment associated with its name?
    // Or in a separate list in the environment?
    // Let's try defining it by name if it has one, otherwise maybe a special list.
    if (extensionName != null) {
      environment.define(extensionName, interpretedExtension);
      if (Logger.isDebug) {
        Logger.debug(
          "[visitExtensionDeclaration] Defined named extension '$extensionName' in environment.",
        );
      }
    } else {
      // Store unnamed extensions in a special list in the environment
      environment.addUnnamedExtension(interpretedExtension);
      if (Logger.isDebug) {
        Logger.debug(
          "[visitExtensionDeclaration] Added unnamed extension to environment list.",
        );
      }
    }

    return null; // Declarations typically return null
  }

  /// Lim-1 FIX: Handle extension type declarations (Dart 3.3+)
  @override
  Object? visitExtensionTypeDeclaration(SExtensionTypeDeclaration node) {
    final typeName = node.namePart.typeName.name;
    if (Logger.isDebug) {
      Logger.debug(
        "[visitExtensionTypeDeclaration] Declaring extension type: $typeName",
      );
    }

    // Get the representation field name and type. In the 0.3 model the
    // representation is the primary constructor's single formal parameter.
    final representation = node.primaryConstructor;
    final representationParameter =
        representation.formalParameters.parameters.firstOrNull;
    final representationFieldName =
        representationParameter?.name?.name ?? 'value';
    final representationTypeNode = representationParameter?.type;

    if (Logger.isDebug) {
      Logger.debug(
        "[visitExtensionTypeDeclaration] Representation field: $representationFieldName, type: ${representationTypeNode.toString()}",
      );
    }

    // Resolve the representation type (preserving nullability and type args).
    RuntimeType? representationType;
    if (representationTypeNode != null) {
      try {
        representationType = _resolveTypeAnnotation(
          representationTypeNode,
          preserveTypeArguments: true,
        );
      } catch (e) {
        // Type not found, leave as null
        if (Logger.isDebug) {
          Logger.debug(
            "[visitExtensionTypeDeclaration] Could not resolve representation type: $e",
          );
        }
      }
    }

    // Collect getters, methods and setters from members
    final getters = <String, InterpretedFunction>{};
    final methods = <String, InterpretedFunction>{};
    final setters = <String, InterpretedFunction>{};

    // G-DOV3-1 FIX: Create the extension type first so we can pass it as owner
    // to the methods/getters (needed for bind() to work)
    final extensionType = InterpretedExtensionType(
      typeName,
      representationFieldName,
      representationType,
      environment,
      getters, // Will be populated below
      methods, // Will be populated below
      setters, // Will be populated below
    );

    extensionType.declaringVisitor = this;
    extensionType.primaryConstructorName =
        node.primaryConstructor.constructorName?.name ?? '';
    extensionType.primaryParameter = representationParameter;

    // Define it in the environment early so methods can reference the type
    environment.define(typeName, extensionType);

    for (final member in node.body.members) {
      if (member is SMethodDeclaration) {
        final methodName = member.name!.name;
        final isGetter = member.isGetter;
        final isSetter = member.isSetter;
        final isStatic = member.isStatic;

        final interpretedMethod = InterpretedFunction.method(
          member,
          environment,
          extensionType,
        );

        if (isStatic) {
          if (isGetter) {
            extensionType.staticGetters[methodName] = interpretedMethod;
          } else if (isSetter) {
            extensionType.staticSetters[methodName] = interpretedMethod;
          } else {
            extensionType.staticMethods[methodName] = interpretedMethod;
          }
          continue;
        }

        if (isGetter) {
          getters[methodName] = interpretedMethod;
          if (Logger.isDebug) {
            Logger.debug(
              "[visitExtensionTypeDeclaration]   Added getter: $methodName",
            );
          }
        } else if (isSetter) {
          // DFUB4: setters were previously dropped. Store them so
          // InterpretedExtensionTypeInstance.set() can dispatch.
          setters[methodName] = interpretedMethod;
          if (Logger.isDebug) {
            Logger.debug(
              "[visitExtensionTypeDeclaration]   Added setter: $methodName",
            );
          }
        } else {
          methods[methodName] = interpretedMethod;
          if (Logger.isDebug) {
            Logger.debug(
              "[visitExtensionTypeDeclaration]   Added method: $methodName",
            );
          }
        }
      } else if (member is SFieldDeclaration && member.isStatic) {
        final fieldEnv = environment;
        for (final variable in member.fields!.variables) {
          final fieldName = variable.name!.name;
          final initializer = variable.initializer;
          if (initializer != null) {
            extensionType.staticFields[fieldName] = LateVariable(fieldName, () {
              final savedEnv = environment;
              environment = fieldEnv;
              try {
                return initializer.accept<Object?>(this);
              } finally {
                environment = savedEnv;
              }
            }, isFinal: member.fields!.isFinal || member.fields!.isConst);
          } else {
            extensionType.staticFields[fieldName] = null;
          }
        }
      } else if (member is SConstructorDeclaration) {
        final ctorName = member.name?.name ?? '';
        final ctorFn = InterpretedFunction.constructor(
          member,
          environment,
          extensionType,
        );
        extensionType.constructors[ctorName] = ctorFn;
      }
    }

    if (Logger.isDebug) {
      Logger.debug(
        "[visitExtensionTypeDeclaration] Defined extension type '$typeName' in environment.",
      );
    }

    return null;
  }

  BridgedClass? _getBridgedClassForNativeType(String typeName) {
    // This function maps core Dart type names (as strings) to their
    // corresponding BridgedClass representations used by the interpreter.
    // This relies on these BridgedClass instances being available (e.g., created during stdlib setup).
    // We get them from the global environment.
    Object? typeValue;
    try {
      // Use globalEnvironment which should have stdlib types defined.
      typeValue = globalEnvironment.get(typeName);
    } on RuntimeD4rtException {
      // Type not found in global environment
      Logger.warn(
        "[_getBridgedClassForNativeType] Type '$typeName' not found in global environment.",
      );
      return null;
    }

    if (typeValue is BridgedClass) {
      // Successfully found the corresponding BridgedClass
      return typeValue;
    } else {
      // Found the name, but it wasn't a BridgedClass (e.g., maybe the NativeFunction constructor)
      Logger.warn(
        "[_getBridgedClassForNativeType] Symbol '$typeName' found in global env but is not a BridgedClass (type: ${typeValue?.runtimeType}).",
      );
      // Special case: Maybe it maps to a fundamental type like Object?
      if (typeName == 'dynamic') {
        try {
          final objectType = globalEnvironment.get('Object');
          if (objectType is BridgedClass) return objectType;
          // ignore: empty_catches
        } on RuntimeD4rtException {}
      }
      return null;
    }
  }

  @override
  Object? visitSuperConstructorInvocation(SSuperConstructorInvocation node) {
    // 1. Retrieve the 'this' instance currently being created.
    InterpretedInstance? thisInstance;
    try {
      final thisValue = environment.get('this');
      if (thisValue is InterpretedInstance) {
        thisInstance = thisValue;
      } else {
        throw RuntimeD4rtException(
          "Internal error: 'this' is not an InterpretedInstance during super constructor call.",
        );
      }
    } on RuntimeD4rtException {
      throw RuntimeD4rtException(
        "Internal error: Could not find 'this' during super constructor call.",
      );
    }

    // 2. Check that the class has a bridged superclass.
    final currentClass = thisInstance.klass;
    final bridgedSuper = currentClass.bridgedSuperclass;
    if (bridgedSuper == null) {
      // If the superclass is interpreted, this call should be handled differently
      // (standard inherited constructor call).
      // For now, assume that if we get here, it's because of a bridged superclass.
      throw RuntimeD4rtException(
        "Cannot call super() constructor: Class '${currentClass.name}' does not have a registered bridged superclass.",
      );
    }

    // 3. Determine the name of the super constructor to call.
    final constructorName =
        node.constructorName?.name ?? ''; // '' for the default

    // 4. Find the constructor adapter for the bridged superclass.
    final constructorAdapter = bridgedSuper.findConstructorAdapter(
      constructorName,
    );
    if (constructorAdapter == null) {
      throw RuntimeD4rtException(
        "Bridged superclass '${bridgedSuper.name}' has no constructor named '$constructorName'.",
      );
    }

    // 5. Evaluate the arguments passed to super(...).
    final (positionalArgs, namedArgs) = _evaluateArguments(node.argumentList);

    // 6. Call the constructor adapter.
    Object? nativeSuperObject;
    try {
      nativeSuperObject = constructorAdapter(this, positionalArgs, namedArgs);
      if (nativeSuperObject == null) {
        throw RuntimeD4rtException(
          "Bridged super constructor adapter for '${bridgedSuper.name}.$constructorName' returned null.",
        );
      }
    } catch (e, s) {
      Logger.error(
        "Native exception during super constructor call to '${bridgedSuper.name}.$constructorName': $e\n$s",
      );
      // SCB28: an unguarded adapter indexed past the end of the
      // argument list -- report the arity, not the RangeError.
      final arityError = D4.describeArityError(
        e,
        positionalArgs,
        '${bridgedSuper.name}.$constructorName',
      );
      if (arityError != null) throw RuntimeD4rtException(arityError);
      throw RuntimeD4rtException(
        "Native error during super constructor call '$constructorName': $e",
        originalException: e,
        originalStackTrace: s,
      );
    }

    // 7. Store the returned native object on the 'this' instance.
    thisInstance.bridgedSuperObject = nativeSuperObject;
    if (Logger.isDebug) {
      Logger.debug(
        "[SSuperConstructorInvocation] Stored native super object (${nativeSuperObject.runtimeType}) on instance of ${currentClass.name}.",
      );
    }

    return null; // The super() call itself doesn't return a value.
  }

  @override
  Object? visitImportDirective(SImportDirective node) {
    final importUriString = (node.uri as SSimpleStringLiteral?)?.value;
    if (importUriString == null) {
      Logger.warn(
        "[visitImportDirective] Import directive with null URI string.",
      );
      return null; // Return null if the URI is null
    }

    if (Logger.isDebug) {
      Logger.debug(
        "[InterpreterVisitor.visitImportDirective] START processing import: $importUriString",
      );
    }

    Uri resolvedUri;
    final importUri = Uri.parse(importUriString);

    if (importUri.hasScheme) {
      // DFUB2 — any already-absolute URI (dart:, package:, file:, …) is
      // self-resolving and needs no base. Resolving an absolute URI against a
      // base returns the absolute URI unchanged, so this only widens the set of
      // imports that succeed WITHOUT a base (notably absolute `file:` imports),
      // matching upstream. The downstream module loader decides whether such a
      // URI is actually loadable.
      resolvedUri = importUri;
      if (Logger.isDebug) {
        Logger.debug(
          "[visitImportDirective] Using absolute/unresolvable URI: $resolvedUri",
        );
      }
    } else {
      final baseUri = moduleContext.currentLibrary;

      if (baseUri != null) {
        if (Logger.isDebug) {
          Logger.debug(
            "[visitImportDirective] Attempting to resolve relative URI '$importUriString' relative to '$baseUri'",
          );
        }
        resolvedUri = baseUri.resolveUri(importUri);
        if (Logger.isDebug) {
          Logger.debug(
            "[visitImportDirective] Resolved relative URI: $resolvedUri",
          );
        }
      } else {
        throw RuntimeD4rtException(
          "Unable to resolve relative import '$importUriString': Base URI not defined in ModuleLoader. "
          "Either provide a basePath parameter or use absolute URIs.",
        );
      }
    }

    final prefixIdentifier = node.prefix; // Get the prefix identifier
    final prefixName = prefixIdentifier?.name;

    // Extract the show/hide combinators from the import directive BEFORE loading
    Set<String>? showNames;
    Set<String>? hideNames;

    for (final combinator in node.combinators) {
      if (combinator is SShowCombinator) {
        showNames ??= {};
        showNames.addAll(combinator.shownNames.map((id) => id.name));
        if (Logger.isDebug) {
          Logger.debug(
            "[visitImportDirective] Combinator: show ${combinator.shownNames.map((id) => id.name).join(', ')}",
          );
        }
      } else if (combinator is SHideCombinator) {
        hideNames ??= {};
        hideNames.addAll(combinator.hiddenNames.map((id) => id.name));
        if (Logger.isDebug) {
          Logger.debug(
            "[visitImportDirective] Combinator: hide ${combinator.hiddenNames.map((id) => id.name).join(', ')}",
          );
        }
      }
    }

    if (Logger.isDebug) {
      Logger.debug(
        "[visitImportDirective] Loading module for resolved URI: $resolvedUri (prefix: $prefixName, show: $showNames, hide: $hideNames)",
      );
    }

    // DFUB13 — this is the TOP-LEVEL directive: the script the user ran, which
    // has no enclosing module to supply owner context, so it is attached here.
    // The owner MUST be read before the call: loadModule advances
    // `currentLibrary` to the module it is loading, so reading it in the catch
    // would report owner == target.
    //
    // It is null for a bare `source:` string, and there the wrap is SKIPPED
    // rather than filled with a placeholder. Owner context earns its keep by
    // distinguishing the file holding the directive from the file that could
    // not be found; with a single anonymous script those coincide, so naming a
    // synthetic owner would restate the target and leak an internal URI.
    final ownerUri = moduleContext.currentLibrary;
    // Pass show/hide to loadModule so bridged content respects the filters
    LoadedModule loadedModule;
    try {
      loadedModule = moduleContext.loadModule(
        resolvedUri,
        showNames: showNames,
        hideNames: hideNames,
      );
    } on D4rtException catch (e) {
      if (ownerUri == null) rethrow;
      throw wrapDirectiveError('import', ownerUri, resolvedUri, e);
    }

    if (prefixName != null) {
      if (Logger.isDebug) {
        Logger.debug(
          "[visitImportDirective] Importation du module '${resolvedUri.toString()}' avec le préfixe '$prefixName'. Show: $showNames, Hide: $hideNames",
        );
      }

      Environment envForPrefix;
      if (showNames != null || hideNames != null || node.isDeferred) {
        // Apply show/hide (or isolate deferred state) on the exported
        // environment of the loaded module BEFORE defining it for the prefix
        envForPrefix = loadedModule.exportedEnvironment.shallowCopyFiltered(
          showNames: showNames,
          hideNames: hideNames,
        );
      } else {
        envForPrefix = loadedModule.exportedEnvironment;
      }
      if (node.isDeferred) {
        envForPrefix.markDeferred(prefixName);
      }
      environment.definePrefixedImport(prefixName, envForPrefix);
    } else {
      if (Logger.isDebug) {
        Logger.debug(
          "[visitImportDirective] Direct import of module '${resolvedUri.toString()}' into the current environment. Show: $showNames, Hide: $hideNames",
        );
      }
      // Apply show/hide directly during import into the current environment
      environment.importEnvironment(
        loadedModule.exportedEnvironment,
        show: showNames,
        hide: hideNames,
      );
      // SCD4 (scd4_aicv): a name ambiguous further up the chain is judged
      // against what this script imports.
      environment.recordUnprefixedImport(
        resolvedUri.toString(),
        loadedModule.exportedEnvironment,
        show: showNames,
        hide: hideNames,
      );
    }
    return null; // Import directives do not produce a value.
  }

  /// Helper method to create the appropriate operand for ++ and -- operators.
  /// For numeric types, returns 1 or -1 directly.
  /// For custom classes, attempts to create an instance with value 1 or -1.
  Object? _createIncrementOperand(Object? targetValue, bool isIncrement) {
    return isIncrement ? 1 : -1;
  }

  /// E6 — Access a field of a native Dart `Record` value by name.
  ///
  /// Native Dart records (the `(int, String)` syntax) are produced by
  /// stdlib APIs such as `Iterable.indexed` and survive across the
  /// interpreter ↔ native boundary. They expose positional fields via
  /// the synthetic getters `$1`, `$2`, … but do not implement
  /// reflection without `dart:mirrors` (forbidden in Flutter), so we
  /// dispatch positional access through `dynamic` calls and clamp the
  /// supported arity at 9 (covers all common record literals).
  ///
  /// Named-field access on native records is not supported because
  /// the field name is only known at the call site and there is no
  /// reflective lookup; callers should use `InterpretedRecord` for
  /// records authored inside d4rt source if they need named fields.
  Object? _accessNativeRecordField(Record record, String fieldName) {
    switch (fieldName) {
      case 'hashCode':
        return record.hashCode;
      case 'runtimeType':
        return record.runtimeType;
      case 'toString':
        return NativeFunction(
          (_, args, _, _) => record.toString(),
          arity: 0,
          name: 'toString',
        );
    }
    if (fieldName.startsWith(r'$') && fieldName.length > 1) {
      final indexStr = fieldName.substring(1);
      final index = int.tryParse(indexStr);
      if (index == null || index < 1) {
        throw RuntimeD4rtException(
          "Invalid positional record field accessor '$fieldName'.",
        );
      }
      // ignore: avoid_dynamic_calls
      final dyn = record as dynamic;
      try {
        switch (index) {
          case 1:
            return dyn.$1;
          case 2:
            return dyn.$2;
          case 3:
            return dyn.$3;
          case 4:
            return dyn.$4;
          case 5:
            return dyn.$5;
          case 6:
            return dyn.$6;
          case 7:
            return dyn.$7;
          case 8:
            return dyn.$8;
          case 9:
            return dyn.$9;
        }
      } on NoSuchMethodError {
        throw RuntimeD4rtException(
          "Native record has no positional field \$$index. Record: $record",
        );
      }
      throw RuntimeD4rtException(
        "Native record positional field \$$index exceeds the supported arity (max 9).",
      );
    }
    throw RuntimeD4rtException(
      "Cannot access named field '$fieldName' on a native Dart record. "
      "Native records expose positional fields ('\$1', '\$2', …) but their "
      "named fields are not reflectively accessible without `dart:mirrors`.",
    );
  }
} // End of InterpreterVisitor class

/// G-DOV2-2 FIX: A callable tear-off for named/factory constructors.
///
/// When a named constructor is accessed as a tear-off (e.g., `Settings.fromMap`
/// passed to `map()`), this class wraps the constructor to make it callable
/// with positional/named arguments as if it were a regular function.
class _NamedConstructorTearOff implements Callable {
  final InterpretedClass _klass;
  final InterpretedFunction _constructor;
  final String _constructorName;

  _NamedConstructorTearOff(
    this._klass,
    this._constructor,
    this._constructorName,
  );

  @override
  int get arity => _constructor.arity;

  @override
  Object? call(
    InterpreterVisitor visitor,
    List<Object?> positionalArguments, [
    Map<String, Object?>? namedArguments,
    List<RuntimeType>? explicitTypeArguments,
  ]) {
    if (Logger.isDebug) {
      Logger.debug(
        "[_NamedConstructorTearOff] Invoking constructor '$_constructorName' on class '${_klass.name}'",
      );
    }

    final namedArgs = namedArguments ?? {};

    try {
      // Handle factory constructors differently from regular constructors
      if (_constructor.isFactory) {
        // Factory constructors create and return their own instance
        if (Logger.isDebug) {
          Logger.debug(
            "[_NamedConstructorTearOff] Calling factory constructor '$_constructorName'",
          );
        }
        final result = _constructor.call(
          visitor,
          positionalArguments,
          namedArgs,
          explicitTypeArguments,
        );
        // Handle return from factory constructor
        if (result is InterpretedInstance) {
          return result;
        }
        return result;
      } else {
        // Regular constructors: create instance first, then call constructor
        if (Logger.isDebug) {
          Logger.debug(
            "[_NamedConstructorTearOff] Calling regular constructor '$_constructorName'",
          );
        }

        // Create and initialize the fields
        final instance = _klass.createAndInitializeInstance(
          visitor,
          explicitTypeArguments,
        );
        // Bind 'this' and call the constructor logic
        final boundConstructor = _constructor.bind(instance);
        boundConstructor.call(
          visitor,
          positionalArguments,
          namedArgs,
          explicitTypeArguments,
        );
        return instance;
      }
    } on ReturnException catch (e) {
      // Handle return exceptions (applies to both factory and regular constructors)
      return e.value;
    } on RuntimeD4rtException {
      rethrow;
    } catch (e) {
      throw RuntimeD4rtException(
        "Error during named constructor '$_constructorName' for class '${_klass.name}': $e",
      );
    }
  }

  @override
  String toString() => '${_klass.name}.$_constructorName';
}

/// Callable wrapper for a bridged-class constructor tear-off.
///
/// Produced when a script writes `BridgedClass.new` (Dart 2.15+ unnamed
/// constructor tear-off) or `BridgedClass.namedCtor`. Invoking the
/// wrapper calls the underlying [BridgedConstructorCallable] adapter
/// with the supplied arguments and returns the resulting native object.
///
/// Mirrors [_NamedConstructorTearOff] but for bridged classes — both
/// support the same tear-off semantics on either side of the bridge.
class _BridgedConstructorTearOff implements Callable {
  final BridgedClass _bridgedClass;
  final BridgedConstructorCallable _adapter;
  final String _constructorName; // '' for unnamed (`.new`)

  _BridgedConstructorTearOff(
    this._bridgedClass,
    this._adapter,
    this._constructorName,
  );

  @override
  int get arity => 0; // Adapter accepts variadic positional args.

  @override
  Object? call(
    InterpreterVisitor visitor,
    List<Object?> positionalArguments, [
    Map<String, Object?>? namedArguments,
    List<RuntimeType>? explicitTypeArguments,
  ]) {
    if (Logger.isDebug) {
      Logger.debug(
        "[_BridgedConstructorTearOff] Invoking '${_bridgedClass.name}"
        "${_constructorName.isEmpty ? '' : '.$_constructorName'}'",
      );
    }
    return _adapter(visitor, positionalArguments, namedArguments ?? const {});
  }

  @override
  String toString() => _constructorName.isEmpty
      ? '${_bridgedClass.name}.new'
      : '${_bridgedClass.name}.$_constructorName';
}

class _ExtensionTypeCtorCallable implements Callable {
  final InterpretedExtensionType _extType;
  final String _ctorName;

  _ExtensionTypeCtorCallable(this._extType, this._ctorName);

  @override
  int get arity => _extType.constructors[_ctorName]?.arity ?? 1;

  @override
  Object? call(
    InterpreterVisitor visitor,
    List<Object?> positionalArguments, [
    Map<String, Object?>? namedArguments,
    List<RuntimeType>? explicitTypeArguments,
  ]) => _extType.instantiateWith(
    visitor,
    _ctorName,
    positionalArguments,
    namedArguments ?? const {},
    explicitTypeArguments,
  );

  @override
  String toString() => _ctorName.isEmpty
      ? '${_extType.name}.new'
      : '${_extType.name}.$_ctorName';
}

class _StatementAssertionError extends AssertionError {
  _StatementAssertionError(super.message);

  @override
  String toString() =>
      message == null ? 'Assertion failed: is not true' : super.toString();
}
