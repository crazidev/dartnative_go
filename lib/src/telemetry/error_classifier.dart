import 'dart:async';
import 'dart:io';

import '../runner/guest_error_format.dart';

/// High-level ownership domain for a reported error.
enum ErrorDomain {
  interpreter('interpreter'),
  host('host'),
  network('network'),
  firebase('firebase');

  const ErrorDomain(this.wireName);

  final String wireName;
}

/// Fine-grained error category used to separate interpreter / guest issues
/// from host preview-app, network, and Firebase failures in Telling and
/// Crashlytics dashboards.
enum ErrorCategory {
  interpreterBridge('interpreter.bridge', ErrorDomain.interpreter),
  interpreterAst('interpreter.ast', ErrorDomain.interpreter),
  interpreterLoad('interpreter.load', ErrorDomain.interpreter),
  interpreterBlankBuild('interpreter.blank_build', ErrorDomain.interpreter),
  interpreterRuntime('interpreter.runtime', ErrorDomain.interpreter),
  interpreterReload('interpreter.reload', ErrorDomain.interpreter),
  hostNetwork('host.network', ErrorDomain.network),
  hostFirebase('host.firebase', ErrorDomain.firebase),
  hostApp('host.app', ErrorDomain.host);

  const ErrorCategory(this.wireName, this.domain);

  /// Stable dot-delimited identifier sent as `error_category` and `context`.
  final String wireName;

  /// Top-level ownership domain (`interpreter`, `host`, `network`, `firebase`).
  final ErrorDomain domain;

  /// True for every error originating inside the guest interpreter, AST loader,
  /// or bridge layer.
  bool get isInterpreterError => domain == ErrorDomain.interpreter;
}

/// Where in the preview app an error was captured.
enum ErrorOrigin {
  guestBanner('guest_banner'),
  guestBlankBuild('guest_blank_build'),
  guestLoad('guest_load'),
  guestReload('guest_reload'),
  hostZone('host_zone'),
  hostIsolate('host_isolate'),
  hostNetwork('host_network'),
  hostFirebase('host_firebase'),
  hostCaught('host_caught');

  const ErrorOrigin(this.wireName);

  final String wireName;

  bool get isGuestOrigin =>
      this == guestBanner ||
      this == guestBlankBuild ||
      this == guestLoad ||
      this == guestReload;
}

/// Structured classification result attached to Telling and Crashlytics
/// error reports.
class ClassifiedError {
  const ClassifiedError({
    required this.category,
    required this.origin,
    required this.cleanMessage,
    required this.rawMessage,
    this.errorType,
    this.appName,
    this.runtimeMode,
    this.serverHost,
    this.reason,
  });

  final ErrorCategory category;
  final ErrorOrigin origin;
  final String? errorType;
  final String cleanMessage;
  final String rawMessage;
  final String? appName;
  final String? runtimeMode;
  final String? serverHost;
  final String? reason;

  bool get isInterpreterError => category.isInterpreterError;

  String get defaultReason => reason ?? category.wireName;

  /// Structured metadata map sent to Telling (`captureException` / `reportCrash`).
  Map<String, dynamic> toMetadata({Map<String, dynamic>? extra}) {
    return <String, dynamic>{
      'error_category': category.wireName,
      'error_domain': category.domain.wireName,
      'is_interpreter_error': isInterpreterError,
      'capture_origin': origin.wireName,
      if (errorType != null && errorType!.isNotEmpty) 'error_type': errorType,
      if (cleanMessage.isNotEmpty) 'clean_message': cleanMessage,
      if (appName != null && appName!.isNotEmpty) 'guest_app_name': appName,
      if (runtimeMode != null && runtimeMode!.isNotEmpty)
        'runtime_mode': runtimeMode,
      if (serverHost != null && serverHost!.isNotEmpty)
        'server_host': serverHost,
      if (reason != null && reason!.isNotEmpty) 'reason': reason,
      ...?extra,
    };
  }

  /// Key/value lines attached to Firebase Crashlytics `information`.
  List<Object> toCrashlyticsInformation() {
    return <Object>[
      'error_category: ${category.wireName}',
      'error_domain: ${category.domain.wireName}',
      'is_interpreter_error: $isInterpreterError',
      'capture_origin: ${origin.wireName}',
      if (errorType != null && errorType!.isNotEmpty) 'error_type: $errorType',
      if (appName != null && appName!.isNotEmpty) 'guest_app_name: $appName',
      if (runtimeMode != null && runtimeMode!.isNotEmpty)
        'runtime_mode: $runtimeMode',
      if (serverHost != null && serverHost!.isNotEmpty)
        'server_host: $serverHost',
    ];
  }
}

/// Classifies raw runtime/guest/host errors into [ErrorCategory] values before
/// interpreter and bridge framing is stripped.
class ErrorClassifier {
  ErrorClassifier._();

  static final List<RegExp> _bridgeMarkers = <RegExp>[
    RegExp(r'Native error (?:during|in) bridged\b', caseSensitive: false),
    RegExp(r'BridgedClass\b'),
    RegExp(r'Undefined property\b', caseSensitive: false),
    RegExp(r'Undefined variable\b', caseSensitive: false),
    RegExp(r'Missing concrete implementation for interface method\b',
        caseSensitive: false),
    RegExp(r'host_api_bridge\.dart'),
    RegExp(r'_bridges\.b\.dart'),
    RegExp(r'D4\.validateTarget'),
  ];

  static final List<RegExp> _astMarkers = <RegExp>[
    RegExp(r'links only the AST runtime', caseSensitive: false),
    RegExp(r'/guest\.ast\b'),
    RegExp(r'AstGuestRunner\b'),
    RegExp(r'AstInterpreterRunner\b'),
    RegExp(r'AstBundle\b'),
    RegExp(r'Failed to load (?:export|import)\b', caseSensitive: false),
    RegExp(r'package:tom_d4rt_ast/'),
    RegExp(r'package:tom_ast_model/'),
  ];

  static final List<RegExp> _networkMarkers = <RegExp>[
    RegExp(r'SocketException\b'),
    RegExp(r'HandshakeException\b'),
    RegExp(r'HttpException\b'),
    RegExp(r'WebSocketException\b'),
    RegExp(r'Connection refused', caseSensitive: false),
    RegExp(r'Failed host lookup', caseSensitive: false),
    RegExp(r'Connection timed out', caseSensitive: false),
    RegExp(r'Software caused connection abort', caseSensitive: false),
  ];

  static ClassifiedError classify(
    Object error,
    StackTrace? stack, {
    required ErrorOrigin origin,
    String? appName,
    String? serverUrl,
    String? runtimeMode,
    String? reason,
  }) {
    final rawMessage = error.toString();
    final rawStack = stack?.toString() ?? '';
    final combined = '$rawMessage\n$rawStack';

    final formatted = formatGuestError(error, stack);
    final summary = summarizeGuestError(formatted.message);

    final category = _resolveCategory(
      error: error,
      combined: combined,
      origin: origin,
    );

    return ClassifiedError(
      category: category,
      origin: origin,
      errorType: summary.type ?? error.runtimeType.toString(),
      cleanMessage: summary.displayMessage,
      rawMessage: rawMessage,
      appName: appName,
      runtimeMode: runtimeMode,
      serverHost: sanitizeServerHost(serverUrl),
      reason: reason,
    );
  }

  static ErrorCategory _resolveCategory({
    required Object error,
    required String combined,
    required ErrorOrigin origin,
  }) {
    if (origin == ErrorOrigin.hostFirebase) {
      return ErrorCategory.hostFirebase;
    }

    if (origin == ErrorOrigin.hostNetwork) {
      return ErrorCategory.hostNetwork;
    }

    // Network transport failures during launch/reload/host calls.
    final isNetworkError = error is SocketException ||
        error is TimeoutException ||
        error is HandshakeException ||
        error is HttpException ||
        _networkMarkers.any((p) => p.hasMatch(combined));

    if (isNetworkError &&
        (origin == ErrorOrigin.guestLoad ||
            origin == ErrorOrigin.guestReload ||
            !origin.isGuestOrigin)) {
      return ErrorCategory.hostNetwork;
    }

    // Bridge-layer failures take precedence over generic AST/guest categories
    // so missing bindings and signature mismatches stand out immediately.
    if (_bridgeMarkers.any((p) => p.hasMatch(combined))) {
      return ErrorCategory.interpreterBridge;
    }

    // AST bundle / directive / interpreter-engine errors.
    if (_astMarkers.any((p) => p.hasMatch(combined))) {
      return ErrorCategory.interpreterAst;
    }

    // Remaining guest-originated errors map by lifecycle phase.
    switch (origin) {
      case ErrorOrigin.guestBlankBuild:
        return ErrorCategory.interpreterBlankBuild;
      case ErrorOrigin.guestLoad:
        return ErrorCategory.interpreterLoad;
      case ErrorOrigin.guestReload:
        return ErrorCategory.interpreterReload;
      case ErrorOrigin.guestBanner:
        return ErrorCategory.interpreterRuntime;
      case ErrorOrigin.hostZone:
      case ErrorOrigin.hostIsolate:
      case ErrorOrigin.hostCaught:
      case ErrorOrigin.hostNetwork:
      case ErrorOrigin.hostFirebase:
        return ErrorCategory.hostApp;
    }
  }

  /// Strips paths, query parameters, and credentials from a dev server URL so
  /// only `scheme://host[:port]` is recorded in telemetry.
  static String? sanitizeServerHost(String? rawUrl) {
    if (rawUrl == null) return null;
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) return null;
    final scheme = uri.scheme.isNotEmpty ? uri.scheme : 'http';
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '$scheme://${uri.host}$port';
  }
}
