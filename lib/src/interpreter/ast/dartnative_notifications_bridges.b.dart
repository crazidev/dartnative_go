// D4rt Bridge - Generated file, do not edit
// Sources: 2 files
// Generated: 2026-12-22T00:36:10.541147 by tom_d4rt_generator 1.67.0

// ignore_for_file: unused_import, deprecated_member_use, prefer_function_declarations_over_variables, implementation_imports, sort_child_properties_last, non_constant_identifier_names, avoid_function_literals_in_foreach_calls, invalid_use_of_protected_member, unnecessary_non_null_assertion, invalid_use_of_visible_for_testing_member, unnecessary_cast, unused_local_variable, no_leading_underscores_for_local_identifiers, prefer_is_empty, unnecessary_question_mark, unreachable_switch_case, unintended_html_in_doc_comment, empty_constructor_bodies, prefer_const_constructors_in_immutables, prefer_final_fields, unused_field, must_call_super, no_logic_in_create_state, use_key_in_widget_constructors, annotate_overrides, non_const_argument_for_const_parameter, unnecessary_import

import 'package:tom_d4rt_ast/d4rt.dart';
import 'package:tom_d4rt_ast/runtime.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:dartnative/dartnative.dart' as $dartnative_1;
import 'package:dartnative_notifications/dartnative_notifications.dart'
    as $dartnative_notifications_1;
import 'package:dartnative_notifications/src/notifications_ffi_bindings.dart'
    as $dartnative_notifications_2;

/// Bridge class for dartnative_notifications module.
class DartnativeNotificationsBridge {
  /// Returns all bridge class definitions.
  ///
  /// Eager — building every class. Prefer [bridgeClassThunks] +
  /// [bridgeClassTypes] for lazy registration (Step #17); this remains
  /// for diagnostics and callers that need the full list.
  static List<BridgedClass> bridgeClasses() {
    return [
      _createDartNativeNotificationsBridge(),
      _createPendingNotificationBridge(),
      _createAndroidNotificationChannelBridge(),
      _createAndroidNotificationDetailsBridge(),
      _createIOSNotificationDetailsBridge(),
      _createNotificationMessageBridge(),
      _createActiveNotificationBridge(),
      _createNotificationsFFIBindingsBridge(),
    ];
  }

  /// Returns deferred factory thunks keyed by class name.
  ///
  /// Each thunk builds one class's [BridgedClass] on demand. Plugs into
  /// the interpreter's lazy registry via [registerBridges] (Step #17).
  static Map<String, BridgedClass Function()> bridgeClassThunks() {
    return {
      'DartNativeNotifications': _createDartNativeNotificationsBridge,
      'PendingNotification': _createPendingNotificationBridge,
      'AndroidNotificationChannel': _createAndroidNotificationChannelBridge,
      'AndroidNotificationDetails': _createAndroidNotificationDetailsBridge,
      'IOSNotificationDetails': _createIOSNotificationDetailsBridge,
      'NotificationMessage': _createNotificationMessageBridge,
      'ActiveNotification': _createActiveNotificationBridge,
      'NotificationsFFIBindings': _createNotificationsFFIBindingsBridge,
    };
  }

  /// Returns native [Type]s keyed by class name, parallel to
  /// [bridgeClassThunks] (Step #17). Used to register the native-type
  /// lookup thunk without building the BridgedClass.
  static Map<String, Type> bridgeClassTypes() {
    return {
      'DartNativeNotifications':
          $dartnative_notifications_1.DartNativeNotifications,
      'PendingNotification': $dartnative_notifications_1.PendingNotification,
      'AndroidNotificationChannel':
          $dartnative_notifications_1.AndroidNotificationChannel,
      'AndroidNotificationDetails':
          $dartnative_notifications_1.AndroidNotificationDetails,
      'IOSNotificationDetails':
          $dartnative_notifications_1.IOSNotificationDetails,
      'NotificationMessage': $dartnative_notifications_1.NotificationMessage,
      'ActiveNotification': $dartnative_notifications_1.ActiveNotification,
      'NotificationsFFIBindings':
          $dartnative_notifications_2.NotificationsFFIBindings,
    };
  }

  /// Returns a map of class names to their canonical source URIs.
  ///
  /// Used for deduplication when the same class is exported through
  /// multiple barrels (e.g., tom_core_kernel and tom_core_server).
  static Map<String, String> classSourceUris() {
    return {
      'DartNativeNotifications':
          'package:dartnative_notifications/src/dartnative_notifications.dart',
      'PendingNotification':
          'package:dartnative_notifications/src/dartnative_notifications.dart',
      'AndroidNotificationChannel':
          'package:dartnative_notifications/src/dartnative_notifications.dart',
      'AndroidNotificationDetails':
          'package:dartnative_notifications/src/dartnative_notifications.dart',
      'IOSNotificationDetails':
          'package:dartnative_notifications/src/dartnative_notifications.dart',
      'NotificationMessage':
          'package:dartnative_notifications/src/dartnative_notifications.dart',
      'ActiveNotification':
          'package:dartnative_notifications/src/dartnative_notifications.dart',
      'NotificationsFFIBindings':
          'package:dartnative_notifications/src/notifications_ffi_bindings.dart',
    };
  }

  /// Returns a map of class names to their flattened (transitive)
  /// native supertype names (superclasses, interfaces and mixins).
  ///
  /// Fed to `BridgedClass.registerSupertypes` so interpreted subclasses
  /// of bridged classes pass `is`/subtype checks against bridged
  /// ancestors and the interface-proxy supertype walk resolves up the
  /// chain.
  static Map<String, List<String>> classSupertypes() {
    return {};
  }

  /// Returns a map of type alias names to their target class names.
  ///
  /// Type aliases like `typedef MaterialStateProperty<T> = WidgetStateProperty<T>`
  /// are registered so that code using the alias name can resolve to the
  /// bridged class under its canonical name.
  static Map<String, String> classAliases() {
    return {};
  }

  /// Returns the list of function typedef names declared in this library.
  ///
  /// Function typedefs like `typedef VoidCallback = void Function()` are
  /// registered so that they can be used as type arguments in D4rt scripts.
  static List<String> functionTypedefs() {
    return [];
  }

  /// Returns all bridged enum definitions.
  static List<BridgedEnumDefinition> bridgedEnums() {
    return [
      BridgedEnumDefinition<$dartnative_notifications_1.NotificationPermission>(
        name: 'NotificationPermission',
        values: $dartnative_notifications_1.NotificationPermission.values,
      ),
      BridgedEnumDefinition<$dartnative_notifications_1.NotificationImportance>(
        name: 'NotificationImportance',
        values: $dartnative_notifications_1.NotificationImportance.values,
      ),
      BridgedEnumDefinition<$dartnative_notifications_1.NotificationVisibility>(
        name: 'NotificationVisibility',
        values: $dartnative_notifications_1.NotificationVisibility.values,
      ),
    ];
  }

  /// Returns a map of enum names to their canonical source URIs.
  ///
  /// Used for deduplication when the same enum is exported through
  /// multiple barrels (e.g., tom_core_kernel and tom_core_server).
  static Map<String, String> enumSourceUris() {
    return {
      'NotificationPermission':
          'package:dartnative_notifications/src/dartnative_notifications.dart',
      'NotificationImportance':
          'package:dartnative_notifications/src/dartnative_notifications.dart',
      'NotificationVisibility':
          'package:dartnative_notifications/src/dartnative_notifications.dart',
    };
  }

  /// Returns all bridged extension definitions.
  static List<BridgedExtensionDefinition> bridgedExtensions() {
    return [];
  }

  /// Returns a map of extension identifiers to their canonical source URIs.
  static Map<String, String> extensionSourceUris() {
    return {};
  }

  /// GEN-107: Library re-exports declared by the bridged source
  /// libraries. Each tuple mirrors a Dart `export '…'` directive.
  /// Consumed by `registerBridges` via `D4rt.registerLibraryReExport`
  /// (mirrored on `D4rtRunner` in tom_d4rt_ast).
  static List<
    ({String source, String target, Set<String>? show, Set<String>? hide})
  >
  bridgeReExports() {
    return [
      (
        source:
            'package:dartnative_notifications/dartnative_notifications.dart',
        target:
            'package:dartnative_notifications/src/dartnative_notifications.dart',
        show: null,
        hide: null,
      ),
      (
        source:
            'package:dartnative_notifications/dartnative_notifications.dart',
        target:
            'package:dartnative_notifications/src/notifications_ffi_bindings.dart',
        show: {'NotificationsFFIBindings'},
        hide: null,
      ),
    ];
  }

  /// Registers all bridges with an interpreter.
  ///
  /// [importPath] is the package import path that D4rt scripts will use
  /// to access these classes (e.g., 'package:my_package/my_package.dart').
  ///
  /// With [onlyOwnPackage] (a sub-package barrel, [subPackageBarrels]),
  /// only the declarations whose source is in [importPath]'s package are
  /// registered: a script importing that barrel sees what the package
  /// declares, not the whole module. (Without it, a module bridging one
  /// `package:characters` extension would put all of its classes under
  /// `package:characters/characters.dart`, which `widgets.dart` re-exports.)
  static void registerBridges(
    D4rt interpreter,
    String importPath, {
    bool onlyOwnPackage = false,
  }) {
    final String? ownPrefix = onlyOwnPackage
        ? 'package:${importPath.substring('package:'.length).split('/').first}/'
        : null;
    bool include(String? sourceUri) =>
        ownPrefix == null ||
        (sourceUri != null && sourceUri.startsWith(ownPrefix));
    // Step #17 — register deferred factory thunks (not pre-built
    // BridgedClass objects): a script touching N of the M classes
    // materializes ≈N (each thunk builds its class on first resolve).
    final classThunks = bridgeClassThunks();
    final classTypes = bridgeClassTypes();
    final classSources = classSourceUris();
    for (final entry in classThunks.entries) {
      if (!include(classSources[entry.key])) continue;
      interpreter.registerBridgedClassLazy(
        entry.key,
        classTypes[entry.key]!,
        entry.value,
        importPath,
        sourceUri: classSources[entry.key],
      );
    }

    // Register the flattened native supertype table so
    // interpreted subclasses pass subtype checks against bridged
    // ancestors. Idempotent — safe to call per barrel.
    BridgedClass.registerSupertypes(classSupertypes());

    // Register bridged enums with source URIs for deduplication
    final enums = bridgedEnums();
    final enumSources = enumSourceUris();
    for (final enumDef in enums) {
      if (!include(enumSources[enumDef.name])) continue;
      interpreter.registerBridgedEnum(
        enumDef,
        importPath,
        sourceUri: enumSources[enumDef.name],
      );
    }

    // GEN-107: Register library re-exports
    for (final r in bridgeReExports()) {
      interpreter.registerLibraryReExport(
        r.source,
        r.target,
        show: r.show,
        hide: r.hide,
      );
    }
  }

  /// Returns a map of global function names to their native implementations.
  static Map<String, NativeFunctionImpl> globalFunctions() {
    return {};
  }

  /// Returns a map of global function names to their canonical source URIs.
  static Map<String, String> globalFunctionSourceUris() {
    return {};
  }

  /// Returns a map of global function names to their display signatures.
  static Map<String, String> globalFunctionSignatures() {
    return {};
  }

  /// Returns the list of canonical source library URIs.
  ///
  /// These are the actual source locations of all elements in this bridge,
  /// used for deduplication when the same libraries are exported through
  /// multiple barrels.
  static List<String> sourceLibraries() {
    return [
      'package:dartnative_notifications/src/dartnative_notifications.dart',
      'package:dartnative_notifications/src/notifications_ffi_bindings.dart',
    ];
  }

  /// Returns the import statement needed for D4rt scripts.
  ///
  /// Use this in your D4rt initialization script to make all
  /// bridged classes available to scripts.
  static String getImportBlock() {
    return "import 'package:dartnative_notifications/dartnative_notifications.dart';";
  }

  /// Returns barrel import URIs for sub-packages discovered through re-exports.
  ///
  /// When a module follows re-exports into sub-packages (e.g., dcli re-exports
  /// dcli_core), D4rt scripts may import those sub-packages directly.
  /// These barrels need to be registered with the interpreter separately
  /// so that module resolution finds content for those URIs.
  static List<String> subPackageBarrels() {
    return [];
  }

  /// Returns a list of bridged enum names.
  static List<String> get enumNames => [
    'NotificationPermission',
    'NotificationImportance',
    'NotificationVisibility',
  ];
}

// =============================================================================
// DartNativeNotifications Bridge
// =============================================================================

BridgedClass _createDartNativeNotificationsBridge() {
  return BridgedClass(
    nativeType: $dartnative_notifications_1.DartNativeNotifications,
    name: 'DartNativeNotifications',
    isAssignable: (v) =>
        v is $dartnative_notifications_1.DartNativeNotifications,
    constructors: {},
    staticGetters: {
      'onTap': (visitor) =>
          $dartnative_notifications_1.DartNativeNotifications.onTap,
    },
    staticMethods: {
      'setup': (visitor, positional, named, typeArgs) {
        final onTapRaw = named['onTap'];
        final onTap = onTapRaw == null
            ? null
            : (String p0) {
                D4.callInterpreterCallback(visitor!, onTapRaw, [p0]);
              };
        return $dartnative_notifications_1.DartNativeNotifications.setup(
          onTap: onTap,
        );
      },
      'getInitialTapPayload': (visitor, positional, named, typeArgs) {
        return $dartnative_notifications_1
            .DartNativeNotifications.getInitialTapPayload();
      },
      'requestPermission': (visitor, positional, named, typeArgs) {
        return $dartnative_notifications_1
            .DartNativeNotifications.requestPermission();
      },
      'permissionStatus': (visitor, positional, named, typeArgs) {
        return $dartnative_notifications_1
            .DartNativeNotifications.permissionStatus();
      },
      'show': (visitor, positional, named, typeArgs) {
        final id = D4.getRequiredNamedArg<String>(named, 'id', 'show');
        final title = D4.getRequiredNamedArg<String>(named, 'title', 'show');
        final body = D4.getRequiredNamedArg<String>(named, 'body', 'show');
        final payload = D4.getNamedArgWithDefault<String>(named, 'payload', '');
        final delaySeconds = D4.getNamedArgWithDefault<int>(
          named,
          'delaySeconds',
          0,
        );
        final at = D4.getOptionalNamedArg<DateTime?>(named, 'at');
        final android = D4
            .getOptionalNamedArg<
              $dartnative_notifications_1.AndroidNotificationDetails?
            >(named, 'android');
        final ios = D4
            .getOptionalNamedArg<
              $dartnative_notifications_1.IOSNotificationDetails?
            >(named, 'ios');
        return $dartnative_notifications_1.DartNativeNotifications.show(
          id: id,
          title: title,
          body: body,
          payload: payload,
          delaySeconds: delaySeconds,
          at: at,
          android: android,
          ios: ios,
        );
      },
      'showChat': (visitor, positional, named, typeArgs) {
        final id = D4.getRequiredNamedArg<String>(named, 'id', 'showChat');
        final senderName = D4.getRequiredNamedArg<String>(
          named,
          'senderName',
          'showChat',
        );
        final body = D4.getRequiredNamedArg<String>(named, 'body', 'showChat');
        final avatar = D4.getRequiredNamedArg<Uint8List>(
          named,
          'avatar',
          'showChat',
        );
        final payload = D4.getNamedArgWithDefault<String>(named, 'payload', '');
        final delaySeconds = D4.getNamedArgWithDefault<int>(
          named,
          'delaySeconds',
          0,
        );
        final at = D4.getOptionalNamedArg<DateTime?>(named, 'at');
        final messages =
            named.containsKey('messages') && named['messages'] != null
            ? D4.coerceList<$dartnative_notifications_1.NotificationMessage>(
                named['messages'],
                'messages',
              )
            : const <$dartnative_notifications_1.NotificationMessage>[];
        final android = D4
            .getOptionalNamedArg<
              $dartnative_notifications_1.AndroidNotificationDetails?
            >(named, 'android');
        final ios = D4
            .getOptionalNamedArg<
              $dartnative_notifications_1.IOSNotificationDetails?
            >(named, 'ios');
        return $dartnative_notifications_1.DartNativeNotifications.showChat(
          id: id,
          senderName: senderName,
          body: body,
          avatar: avatar,
          payload: payload,
          delaySeconds: delaySeconds,
          at: at,
          messages: messages,
          android: android,
          ios: ios,
        );
      },
      'createChannel': (visitor, positional, named, typeArgs) {
        D4.requireMinArgs(positional, 1, 'createChannel');
        final channel = D4
            .getRequiredArg<
              $dartnative_notifications_1.AndroidNotificationChannel
            >(positional, 0, 'channel', 'createChannel');
        return $dartnative_notifications_1
            .DartNativeNotifications.createChannel(channel);
      },
      'deleteChannel': (visitor, positional, named, typeArgs) {
        final channelId = D4.getRequiredNamedArg<String>(
          named,
          'channelId',
          'deleteChannel',
        );
        return $dartnative_notifications_1
            .DartNativeNotifications.deleteChannel(channelId: channelId);
      },
      'channels': (visitor, positional, named, typeArgs) {
        return $dartnative_notifications_1.DartNativeNotifications.channels();
      },
      'pending': (visitor, positional, named, typeArgs) {
        return $dartnative_notifications_1.DartNativeNotifications.pending();
      },
      'active': (visitor, positional, named, typeArgs) {
        return $dartnative_notifications_1.DartNativeNotifications.active();
      },
      'cancel': (visitor, positional, named, typeArgs) {
        D4.requireMinArgs(positional, 1, 'cancel');
        final id = D4.getRequiredArg<String>(positional, 0, 'id', 'cancel');
        return $dartnative_notifications_1.DartNativeNotifications.cancel(id);
      },
      'cancelAll': (visitor, positional, named, typeArgs) {
        return $dartnative_notifications_1.DartNativeNotifications.cancelAll();
      },
      'donateMessageInteraction': (visitor, positional, named, typeArgs) {
        final conversationId = D4.getRequiredNamedArg<String>(
          named,
          'conversationId',
          'donateMessageInteraction',
        );
        final recipientId = D4.getRequiredNamedArg<String>(
          named,
          'recipientId',
          'donateMessageInteraction',
        );
        final recipientName = D4.getRequiredNamedArg<String>(
          named,
          'recipientName',
          'donateMessageInteraction',
        );
        final recipientImage = D4.getOptionalNamedArg<Uint8List?>(
          named,
          'recipientImage',
        );
        final serviceName = D4.getOptionalNamedArg<String?>(
          named,
          'serviceName',
        );
        return $dartnative_notifications_1
            .DartNativeNotifications.donateMessageInteraction(
          conversationId: conversationId,
          recipientId: recipientId,
          recipientName: recipientName,
          recipientImage: recipientImage,
          serviceName: serviceName,
        );
      },
    },
    staticMethodSignatures: {
      'setup': 'void setup({void Function(String payload)? onTap})',
      'getInitialTapPayload': 'String? getInitialTapPayload()',
      'requestPermission': 'Future<bool> requestPermission()',
      'permissionStatus': 'Future<NotificationPermission> permissionStatus()',
      'show':
          'void show({required String id, required String title, required String body, String payload = \'\', int delaySeconds = 0, DateTime? at, AndroidNotificationDetails? android, IOSNotificationDetails? ios})',
      'showChat':
          'void showChat({required String id, required String senderName, required String body, required Uint8List avatar, String payload = \'\', int delaySeconds = 0, DateTime? at, List<NotificationMessage> messages = const [], AndroidNotificationDetails? android, IOSNotificationDetails? ios})',
      'createChannel': 'void createChannel(AndroidNotificationChannel channel)',
      'deleteChannel': 'void deleteChannel({required String channelId})',
      'channels': 'Future<List<AndroidNotificationChannel>> channels()',
      'pending': 'Future<List<PendingNotification>> pending()',
      'active': 'Future<List<ActiveNotification>> active()',
      'cancel': 'void cancel(String id)',
      'cancelAll': 'void cancelAll()',
      'donateMessageInteraction':
          'Future<bool> donateMessageInteraction({required String conversationId, required String recipientId, required String recipientName, Uint8List? recipientImage, String? serviceName})',
    },
    staticGetterSignatures: {'onTap': 'Stream<String> get onTap'},
  );
}

// =============================================================================
// PendingNotification Bridge
// =============================================================================

BridgedClass _createPendingNotificationBridge() {
  return BridgedClass(
    nativeType: $dartnative_notifications_1.PendingNotification,
    name: 'PendingNotification',
    isAssignable: (v) => v is $dartnative_notifications_1.PendingNotification,
    constructors: {
      '': (visitor, positional, named) {
        final id = D4.getRequiredNamedArg<String>(
          named,
          'id',
          'PendingNotification',
        );
        final title = D4.getRequiredNamedArg<String>(
          named,
          'title',
          'PendingNotification',
        );
        final body = D4.getRequiredNamedArg<String>(
          named,
          'body',
          'PendingNotification',
        );
        final payload = D4.getRequiredNamedArg<String>(
          named,
          'payload',
          'PendingNotification',
        );
        final fireAt = D4.getOptionalNamedArg<DateTime?>(named, 'fireAt');
        return $dartnative_notifications_1.PendingNotification(
          id: id,
          title: title,
          body: body,
          payload: payload,
          fireAt: fireAt,
        );
      },
    },
    getters: {
      'id': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.PendingNotification>(
            target,
            'PendingNotification',
          )
          .id,
      'title': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.PendingNotification>(
            target,
            'PendingNotification',
          )
          .title,
      'body': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.PendingNotification>(
            target,
            'PendingNotification',
          )
          .body,
      'payload': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.PendingNotification>(
            target,
            'PendingNotification',
          )
          .payload,
      'fireAt': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.PendingNotification>(
            target,
            'PendingNotification',
          )
          .fireAt,
    },
    methods: {
      'toString': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<$dartnative_notifications_1.PendingNotification>(
              target,
              'PendingNotification',
            );
        return t.toString();
      },
    },
    constructorSignatures: {
      '': 'const PendingNotification({required String id, required String title, required String body, required String payload, DateTime? fireAt})',
    },
    methodSignatures: {'toString': 'String toString()'},
    getterSignatures: {
      'id': 'String get id',
      'title': 'String get title',
      'body': 'String get body',
      'payload': 'String get payload',
      'fireAt': 'DateTime? get fireAt',
    },
  );
}

// =============================================================================
// AndroidNotificationChannel Bridge
// =============================================================================

BridgedClass _createAndroidNotificationChannelBridge() {
  return BridgedClass(
    nativeType: $dartnative_notifications_1.AndroidNotificationChannel,
    name: 'AndroidNotificationChannel',
    isAssignable: (v) =>
        v is $dartnative_notifications_1.AndroidNotificationChannel,
    constructors: {
      '': (visitor, positional, named) {
        D4.requireMinArgs(positional, 2, 'AndroidNotificationChannel');
        final id = D4.getRequiredArg<String>(
          positional,
          0,
          'id',
          'AndroidNotificationChannel',
        );
        final name = D4.getRequiredArg<String>(
          positional,
          1,
          'name',
          'AndroidNotificationChannel',
        );
        final description = D4.getOptionalNamedArg<String?>(
          named,
          'description',
        );
        final importance = D4
            .getNamedArgWithDefault<
              $dartnative_notifications_1.NotificationImportance
            >(
              named,
              'importance',
              $dartnative_notifications_1
                  .NotificationImportance
                  .defaultImportance,
            );
        final playSound = D4.getNamedArgWithDefault<bool>(
          named,
          'playSound',
          true,
        );
        final sound = D4.getOptionalNamedArg<String?>(named, 'sound');
        final enableVibration = D4.getNamedArgWithDefault<bool>(
          named,
          'enableVibration',
          true,
        );
        final showBadge = D4.getNamedArgWithDefault<bool>(
          named,
          'showBadge',
          true,
        );
        return $dartnative_notifications_1.AndroidNotificationChannel(
          id,
          name,
          description: description,
          importance: importance,
          playSound: playSound,
          sound: sound,
          enableVibration: enableVibration,
          showBadge: showBadge,
        );
      },
    },
    getters: {
      'id': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationChannel
          >(target, 'AndroidNotificationChannel')
          .id,
      'name': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationChannel
          >(target, 'AndroidNotificationChannel')
          .name,
      'description': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationChannel
          >(target, 'AndroidNotificationChannel')
          .description,
      'importance': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationChannel
          >(target, 'AndroidNotificationChannel')
          .importance,
      'playSound': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationChannel
          >(target, 'AndroidNotificationChannel')
          .playSound,
      'sound': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationChannel
          >(target, 'AndroidNotificationChannel')
          .sound,
      'enableVibration': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationChannel
          >(target, 'AndroidNotificationChannel')
          .enableVibration,
      'showBadge': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationChannel
          >(target, 'AndroidNotificationChannel')
          .showBadge,
      'hashCode': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationChannel
          >(target, 'AndroidNotificationChannel')
          .hashCode,
    },
    methods: {
      'toString': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<
              $dartnative_notifications_1.AndroidNotificationChannel
            >(target, 'AndroidNotificationChannel');
        return t.toString();
      },
      '==': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<
              $dartnative_notifications_1.AndroidNotificationChannel
            >(target, 'AndroidNotificationChannel');
        // GEN-103: Dart spec — non-null == null is always false.
        if (positional.isEmpty || positional[0] == null) return false;
        final other = D4.getRequiredArg<Object>(
          positional,
          0,
          'other',
          'operator==',
        );
        return t == other;
      },
    },
    constructorSignatures: {
      '': 'const AndroidNotificationChannel(String id, String name, {String? description, NotificationImportance importance = NotificationImportance.defaultImportance, bool playSound = true, String? sound, bool enableVibration = true, bool showBadge = true})',
    },
    methodSignatures: {'toString': 'String toString()'},
    getterSignatures: {
      'id': 'String get id',
      'name': 'String get name',
      'description': 'String? get description',
      'importance': 'NotificationImportance get importance',
      'playSound': 'bool get playSound',
      'sound': 'String? get sound',
      'enableVibration': 'bool get enableVibration',
      'showBadge': 'bool get showBadge',
      'hashCode': 'int get hashCode',
    },
  );
}

// =============================================================================
// AndroidNotificationDetails Bridge
// =============================================================================

BridgedClass _createAndroidNotificationDetailsBridge() {
  return BridgedClass(
    nativeType: $dartnative_notifications_1.AndroidNotificationDetails,
    name: 'AndroidNotificationDetails',
    isAssignable: (v) =>
        v is $dartnative_notifications_1.AndroidNotificationDetails,
    constructors: {
      '': (visitor, positional, named) {
        final channel = D4
            .getOptionalNamedArg<
              $dartnative_notifications_1.AndroidNotificationChannel?
            >(named, 'channel');
        final groupKey = D4.getOptionalNamedArg<String?>(named, 'groupKey');
        final number = D4.getOptionalNamedArg<int?>(named, 'number');
        final color = D4.getOptionalNamedArg<$dartnative_1.Color?>(
          named,
          'color',
        );
        final visibility = D4
            .getOptionalNamedArg<
              $dartnative_notifications_1.NotificationVisibility?
            >(named, 'visibility');
        final groupConversation = D4.getNamedArgWithDefault<bool>(
          named,
          'groupConversation',
          false,
        );
        final importantSender = D4.getNamedArgWithDefault<bool>(
          named,
          'importantSender',
          false,
        );
        return $dartnative_notifications_1.AndroidNotificationDetails(
          channel: channel,
          groupKey: groupKey,
          number: number,
          color: color,
          visibility: visibility,
          groupConversation: groupConversation,
          importantSender: importantSender,
        );
      },
    },
    getters: {
      'channel': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationDetails
          >(target, 'AndroidNotificationDetails')
          .channel,
      'groupKey': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationDetails
          >(target, 'AndroidNotificationDetails')
          .groupKey,
      'number': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationDetails
          >(target, 'AndroidNotificationDetails')
          .number,
      'color': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationDetails
          >(target, 'AndroidNotificationDetails')
          .color,
      'visibility': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationDetails
          >(target, 'AndroidNotificationDetails')
          .visibility,
      'groupConversation': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationDetails
          >(target, 'AndroidNotificationDetails')
          .groupConversation,
      'importantSender': (visitor, target) => D4
          .validateTarget<
            $dartnative_notifications_1.AndroidNotificationDetails
          >(target, 'AndroidNotificationDetails')
          .importantSender,
    },
    constructorSignatures: {
      '': 'const AndroidNotificationDetails({AndroidNotificationChannel? channel, String? groupKey, int? number, Color? color, NotificationVisibility? visibility, bool groupConversation = false, bool importantSender = false})',
    },
    getterSignatures: {
      'channel': 'AndroidNotificationChannel? get channel',
      'groupKey': 'String? get groupKey',
      'number': 'int? get number',
      'color': 'Color? get color',
      'visibility': 'NotificationVisibility? get visibility',
      'groupConversation': 'bool get groupConversation',
      'importantSender': 'bool get importantSender',
    },
  );
}

// =============================================================================
// IOSNotificationDetails Bridge
// =============================================================================

BridgedClass _createIOSNotificationDetailsBridge() {
  return BridgedClass(
    nativeType: $dartnative_notifications_1.IOSNotificationDetails,
    name: 'IOSNotificationDetails',
    isAssignable: (v) =>
        v is $dartnative_notifications_1.IOSNotificationDetails,
    constructors: {
      '': (visitor, positional, named) {
        final categoryIdentifier = D4.getOptionalNamedArg<String?>(
          named,
          'categoryIdentifier',
        );
        final threadIdentifier = D4.getOptionalNamedArg<String?>(
          named,
          'threadIdentifier',
        );
        final badgeNumber = D4.getOptionalNamedArg<int?>(named, 'badgeNumber');
        final sound = D4.getOptionalNamedArg<String?>(named, 'sound');
        final presentBanner = D4.getOptionalNamedArg<bool?>(
          named,
          'presentBanner',
        );
        final presentList = D4.getOptionalNamedArg<bool?>(named, 'presentList');
        final presentSound = D4.getOptionalNamedArg<bool?>(
          named,
          'presentSound',
        );
        final presentBadge = D4.getOptionalNamedArg<bool?>(
          named,
          'presentBadge',
        );
        return $dartnative_notifications_1.IOSNotificationDetails(
          categoryIdentifier: categoryIdentifier,
          threadIdentifier: threadIdentifier,
          badgeNumber: badgeNumber,
          sound: sound,
          presentBanner: presentBanner,
          presentList: presentList,
          presentSound: presentSound,
          presentBadge: presentBadge,
        );
      },
    },
    getters: {
      'categoryIdentifier': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.IOSNotificationDetails>(
            target,
            'IOSNotificationDetails',
          )
          .categoryIdentifier,
      'threadIdentifier': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.IOSNotificationDetails>(
            target,
            'IOSNotificationDetails',
          )
          .threadIdentifier,
      'badgeNumber': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.IOSNotificationDetails>(
            target,
            'IOSNotificationDetails',
          )
          .badgeNumber,
      'sound': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.IOSNotificationDetails>(
            target,
            'IOSNotificationDetails',
          )
          .sound,
      'presentBanner': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.IOSNotificationDetails>(
            target,
            'IOSNotificationDetails',
          )
          .presentBanner,
      'presentList': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.IOSNotificationDetails>(
            target,
            'IOSNotificationDetails',
          )
          .presentList,
      'presentSound': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.IOSNotificationDetails>(
            target,
            'IOSNotificationDetails',
          )
          .presentSound,
      'presentBadge': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.IOSNotificationDetails>(
            target,
            'IOSNotificationDetails',
          )
          .presentBadge,
    },
    constructorSignatures: {
      '': 'const IOSNotificationDetails({String? categoryIdentifier, String? threadIdentifier, int? badgeNumber, String? sound, bool? presentBanner, bool? presentList, bool? presentSound, bool? presentBadge})',
    },
    getterSignatures: {
      'categoryIdentifier': 'String? get categoryIdentifier',
      'threadIdentifier': 'String? get threadIdentifier',
      'badgeNumber': 'int? get badgeNumber',
      'sound': 'String? get sound',
      'presentBanner': 'bool? get presentBanner',
      'presentList': 'bool? get presentList',
      'presentSound': 'bool? get presentSound',
      'presentBadge': 'bool? get presentBadge',
    },
  );
}

// =============================================================================
// NotificationMessage Bridge
// =============================================================================

BridgedClass _createNotificationMessageBridge() {
  return BridgedClass(
    nativeType: $dartnative_notifications_1.NotificationMessage,
    name: 'NotificationMessage',
    isAssignable: (v) => v is $dartnative_notifications_1.NotificationMessage,
    constructors: {
      '': (visitor, positional, named) {
        D4.requireMinArgs(positional, 2, 'NotificationMessage');
        final text = D4.getRequiredArg<String>(
          positional,
          0,
          'text',
          'NotificationMessage',
        );
        final time = D4.getRequiredArg<DateTime>(
          positional,
          1,
          'time',
          'NotificationMessage',
        );
        return $dartnative_notifications_1.NotificationMessage(text, time);
      },
    },
    getters: {
      'text': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.NotificationMessage>(
            target,
            'NotificationMessage',
          )
          .text,
      'time': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.NotificationMessage>(
            target,
            'NotificationMessage',
          )
          .time,
    },
    constructorSignatures: {
      '': 'const NotificationMessage(String text, DateTime time)',
    },
    getterSignatures: {'text': 'String get text', 'time': 'DateTime get time'},
  );
}

// =============================================================================
// ActiveNotification Bridge
// =============================================================================

BridgedClass _createActiveNotificationBridge() {
  return BridgedClass(
    nativeType: $dartnative_notifications_1.ActiveNotification,
    name: 'ActiveNotification',
    isAssignable: (v) => v is $dartnative_notifications_1.ActiveNotification,
    constructors: {
      '': (visitor, positional, named) {
        final id = D4.getRequiredNamedArg<String>(
          named,
          'id',
          'ActiveNotification',
        );
        final title = D4.getRequiredNamedArg<String>(
          named,
          'title',
          'ActiveNotification',
        );
        final body = D4.getRequiredNamedArg<String>(
          named,
          'body',
          'ActiveNotification',
        );
        final payload = D4.getRequiredNamedArg<String>(
          named,
          'payload',
          'ActiveNotification',
        );
        final channelId = D4.getOptionalNamedArg<String?>(named, 'channelId');
        final groupKey = D4.getOptionalNamedArg<String?>(named, 'groupKey');
        final threadIdentifier = D4.getOptionalNamedArg<String?>(
          named,
          'threadIdentifier',
        );
        final categoryIdentifier = D4.getOptionalNamedArg<String?>(
          named,
          'categoryIdentifier',
        );
        final number = D4.getOptionalNamedArg<int?>(named, 'number');
        final messages =
            named.containsKey('messages') && named['messages'] != null
            ? D4.coerceList<String>(named['messages'], 'messages')
            : const <String>[];
        return $dartnative_notifications_1.ActiveNotification(
          id: id,
          title: title,
          body: body,
          payload: payload,
          channelId: channelId,
          groupKey: groupKey,
          threadIdentifier: threadIdentifier,
          categoryIdentifier: categoryIdentifier,
          number: number,
          messages: messages,
        );
      },
    },
    getters: {
      'id': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.ActiveNotification>(
            target,
            'ActiveNotification',
          )
          .id,
      'title': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.ActiveNotification>(
            target,
            'ActiveNotification',
          )
          .title,
      'body': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.ActiveNotification>(
            target,
            'ActiveNotification',
          )
          .body,
      'payload': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.ActiveNotification>(
            target,
            'ActiveNotification',
          )
          .payload,
      'channelId': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.ActiveNotification>(
            target,
            'ActiveNotification',
          )
          .channelId,
      'groupKey': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.ActiveNotification>(
            target,
            'ActiveNotification',
          )
          .groupKey,
      'threadIdentifier': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.ActiveNotification>(
            target,
            'ActiveNotification',
          )
          .threadIdentifier,
      'categoryIdentifier': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.ActiveNotification>(
            target,
            'ActiveNotification',
          )
          .categoryIdentifier,
      'number': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.ActiveNotification>(
            target,
            'ActiveNotification',
          )
          .number,
      'messages': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_1.ActiveNotification>(
            target,
            'ActiveNotification',
          )
          .messages,
    },
    methods: {
      'toString': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<$dartnative_notifications_1.ActiveNotification>(
              target,
              'ActiveNotification',
            );
        return t.toString();
      },
    },
    constructorSignatures: {
      '': 'const ActiveNotification({required String id, required String title, required String body, required String payload, String? channelId, String? groupKey, String? threadIdentifier, String? categoryIdentifier, int? number, List<String> messages = const []})',
    },
    methodSignatures: {'toString': 'String toString()'},
    getterSignatures: {
      'id': 'String get id',
      'title': 'String get title',
      'body': 'String get body',
      'payload': 'String get payload',
      'channelId': 'String? get channelId',
      'groupKey': 'String? get groupKey',
      'threadIdentifier': 'String? get threadIdentifier',
      'categoryIdentifier': 'String? get categoryIdentifier',
      'number': 'int? get number',
      'messages': 'List<String> get messages',
    },
  );
}

// =============================================================================
// NotificationsFFIBindings Bridge
// =============================================================================

BridgedClass _createNotificationsFFIBindingsBridge() {
  return BridgedClass(
    nativeType: $dartnative_notifications_2.NotificationsFFIBindings,
    name: 'NotificationsFFIBindings',
    isAssignable: (v) =>
        v is $dartnative_notifications_2.NotificationsFFIBindings,
    constructors: {},
    getters: {
      'onNotificationTap': (visitor, target) => D4
          .validateTarget<$dartnative_notifications_2.NotificationsFFIBindings>(
            target,
            'NotificationsFFIBindings',
          )
          .onNotificationTap,
    },
    methods: {
      'getInitialTapPayload': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<
              $dartnative_notifications_2.NotificationsFFIBindings
            >(target, 'NotificationsFFIBindings');
        return t.getInitialTapPayload();
      },
      'requestPermission': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<
              $dartnative_notifications_2.NotificationsFFIBindings
            >(target, 'NotificationsFFIBindings');
        return t.requestPermission();
      },
      'permissionStatus': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<
              $dartnative_notifications_2.NotificationsFFIBindings
            >(target, 'NotificationsFFIBindings');
        return t.permissionStatus();
      },
      'pending': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<
              $dartnative_notifications_2.NotificationsFFIBindings
            >(target, 'NotificationsFFIBindings');
        return t.pending();
      },
      'active': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<
              $dartnative_notifications_2.NotificationsFFIBindings
            >(target, 'NotificationsFFIBindings');
        return t.active();
      },
      'channels': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<
              $dartnative_notifications_2.NotificationsFFIBindings
            >(target, 'NotificationsFFIBindings');
        return t.channels();
      },
      'createChannel': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<
              $dartnative_notifications_2.NotificationsFFIBindings
            >(target, 'NotificationsFFIBindings');
        D4.requireMinArgs(positional, 1, 'createChannel');
        final channel = D4
            .getRequiredArg<
              $dartnative_notifications_1.AndroidNotificationChannel
            >(positional, 0, 'channel', 'createChannel');
        t.createChannel(channel);
        return null;
      },
      'deleteChannel': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<
              $dartnative_notifications_2.NotificationsFFIBindings
            >(target, 'NotificationsFFIBindings');
        D4.requireMinArgs(positional, 1, 'deleteChannel');
        final channelId = D4.getRequiredArg<String>(
          positional,
          0,
          'channelId',
          'deleteChannel',
        );
        t.deleteChannel(channelId);
        return null;
      },
      'donateMessageInteraction':
          (visitor, target, positional, named, typeArgs) {
            final t = D4
                .validateTarget<
                  $dartnative_notifications_2.NotificationsFFIBindings
                >(target, 'NotificationsFFIBindings');
            final conversationId = D4.getRequiredNamedArg<String>(
              named,
              'conversationId',
              'donateMessageInteraction',
            );
            final recipientId = D4.getRequiredNamedArg<String>(
              named,
              'recipientId',
              'donateMessageInteraction',
            );
            final recipientName = D4.getRequiredNamedArg<String>(
              named,
              'recipientName',
              'donateMessageInteraction',
            );
            final recipientImage = D4.getOptionalNamedArg<Uint8List?>(
              named,
              'recipientImage',
            );
            final serviceName = D4.getOptionalNamedArg<String?>(
              named,
              'serviceName',
            );
            return t.donateMessageInteraction(
              conversationId: conversationId,
              recipientId: recipientId,
              recipientName: recipientName,
              recipientImage: recipientImage,
              serviceName: serviceName,
            );
          },
      'show': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<
              $dartnative_notifications_2.NotificationsFFIBindings
            >(target, 'NotificationsFFIBindings');
        final id = D4.getRequiredNamedArg<String>(named, 'id', 'show');
        final title = D4.getRequiredNamedArg<String>(named, 'title', 'show');
        final body = D4.getRequiredNamedArg<String>(named, 'body', 'show');
        final payload = D4.getNamedArgWithDefault<String>(named, 'payload', '');
        final delaySeconds = D4.getNamedArgWithDefault<int>(
          named,
          'delaySeconds',
          0,
        );
        final at = D4.getOptionalNamedArg<DateTime?>(named, 'at');
        final android = D4
            .getOptionalNamedArg<
              $dartnative_notifications_1.AndroidNotificationDetails?
            >(named, 'android');
        final ios = D4
            .getOptionalNamedArg<
              $dartnative_notifications_1.IOSNotificationDetails?
            >(named, 'ios');
        t.show(
          id: id,
          title: title,
          body: body,
          payload: payload,
          delaySeconds: delaySeconds,
          at: at,
          android: android,
          ios: ios,
        );
        return null;
      },
      'showChat': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<
              $dartnative_notifications_2.NotificationsFFIBindings
            >(target, 'NotificationsFFIBindings');
        final id = D4.getRequiredNamedArg<String>(named, 'id', 'showChat');
        final senderName = D4.getRequiredNamedArg<String>(
          named,
          'senderName',
          'showChat',
        );
        final body = D4.getRequiredNamedArg<String>(named, 'body', 'showChat');
        final avatar = D4.getRequiredNamedArg<Uint8List>(
          named,
          'avatar',
          'showChat',
        );
        final payload = D4.getNamedArgWithDefault<String>(named, 'payload', '');
        final delaySeconds = D4.getNamedArgWithDefault<int>(
          named,
          'delaySeconds',
          0,
        );
        final at = D4.getOptionalNamedArg<DateTime?>(named, 'at');
        final messages =
            named.containsKey('messages') && named['messages'] != null
            ? D4.coerceList<$dartnative_notifications_1.NotificationMessage>(
                named['messages'],
                'messages',
              )
            : const <$dartnative_notifications_1.NotificationMessage>[];
        final android = D4
            .getOptionalNamedArg<
              $dartnative_notifications_1.AndroidNotificationDetails?
            >(named, 'android');
        final ios = D4
            .getOptionalNamedArg<
              $dartnative_notifications_1.IOSNotificationDetails?
            >(named, 'ios');
        t.showChat(
          id: id,
          senderName: senderName,
          body: body,
          avatar: avatar,
          payload: payload,
          delaySeconds: delaySeconds,
          at: at,
          messages: messages,
          android: android,
          ios: ios,
        );
        return null;
      },
      'cancel': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<
              $dartnative_notifications_2.NotificationsFFIBindings
            >(target, 'NotificationsFFIBindings');
        D4.requireMinArgs(positional, 1, 'cancel');
        final id = D4.getRequiredArg<String>(positional, 0, 'id', 'cancel');
        t.cancel(id);
        return null;
      },
      'cancelAll': (visitor, target, positional, named, typeArgs) {
        final t = D4
            .validateTarget<
              $dartnative_notifications_2.NotificationsFFIBindings
            >(target, 'NotificationsFFIBindings');
        t.cancelAll();
        return null;
      },
    },
    staticGetters: {
      'instance': (visitor) =>
          $dartnative_notifications_2.NotificationsFFIBindings.instance,
    },
    staticMethods: {
      'loadSymbols': (visitor, positional, named, typeArgs) {
        final registerTapHandler = D4.getNamedArgWithDefault<bool>(
          named,
          'registerTapHandler',
          true,
        );
        return $dartnative_notifications_2.NotificationsFFIBindings.loadSymbols(
          registerTapHandler: registerTapHandler,
        );
      },
    },
    methodSignatures: {
      'getInitialTapPayload': 'String? getInitialTapPayload()',
      'requestPermission': 'Future<bool> requestPermission()',
      'permissionStatus': 'Future<NotificationPermission> permissionStatus()',
      'pending': 'Future<List<PendingNotification>> pending()',
      'active': 'Future<List<ActiveNotification>> active()',
      'channels': 'Future<List<AndroidNotificationChannel>> channels()',
      'createChannel': 'void createChannel(AndroidNotificationChannel channel)',
      'deleteChannel': 'void deleteChannel(String channelId)',
      'donateMessageInteraction':
          'Future<bool> donateMessageInteraction({required String conversationId, required String recipientId, required String recipientName, Uint8List? recipientImage, String? serviceName})',
      'show':
          'void show({required String id, required String title, required String body, String payload = \'\', int delaySeconds = 0, DateTime? at, AndroidNotificationDetails? android, IOSNotificationDetails? ios})',
      'showChat':
          'void showChat({required String id, required String senderName, required String body, required Uint8List avatar, String payload = \'\', int delaySeconds = 0, DateTime? at, List<NotificationMessage> messages = const [], AndroidNotificationDetails? android, IOSNotificationDetails? ios})',
      'cancel': 'void cancel(String id)',
      'cancelAll': 'void cancelAll()',
    },
    getterSignatures: {
      'onNotificationTap': 'Stream<String> get onNotificationTap',
    },
    staticMethodSignatures: {
      'loadSymbols': 'void loadSymbols({bool registerTapHandler = true})',
    },
    staticGetterSignatures: {
      'instance': 'NotificationsFFIBindings get instance',
    },
  );
}
