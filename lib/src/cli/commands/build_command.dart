import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../client/deep_link.dart';
import '../packaging/ast_builder.dart' show formatByteSize;
import '../packaging/preview_bundle_builder.dart';
import '../server/broadcaster.dart' show NetworkHelper;
import '../server/preview_bundle_server.dart';
import 'command_line.dart';

/// Runs `dngo build <target>`.
///
/// Currently only `preview` is supported: it compiles the guest AST bundle,
/// copies assets/fonts, writes `manifest.json`, and emits a self-contained
/// static directory plus a zero-dependency Node server.
Future<void> runBuildCommand(DartGoCommandLine cli) async {
  final args = cli.commandArgs;
  final target = _subcommand(args);
  if (target != 'preview') {
    _printBuildHelp();
    if (target.isNotEmpty) {
      stderr.writeln('Unknown build target: $target');
    }
    exitCode = 1;
    return;
  }

  final outputArg = _flag(args, 'output') ?? kPreviewBundleOutputDir;
  final entryArg = _flag(args, 'entry');
  final baseUrl = _flag(args, 'base-url');
  final clean = !args.contains('--no-clean');
  final serve = args.contains('--serve');
  final port = int.tryParse(_flag(args, 'port') ?? '') ?? 4173;
  final host = _flag(args, 'host');

  if (serve && baseUrl != null && baseUrl.trim().isNotEmpty) {
    stdout.writeln(
      '[INFO] --serve uses the local request origin; --base-url is ignored '
      'for this run.',
    );
  }

  final result = await buildPreviewBundle(
    cli.projectDir,
    entryArg: entryArg,
    outputArg: outputArg,
    // A served preview must stay origin-agnostic so localhost, a LAN IP, and
    // a tunnel all work; absolute URLs are only for a fixed static deploy.
    baseUrl: serve ? null : baseUrl,
    clean: clean,
  );

  stdout.writeln('[OK] Web preview bundle ready');
  stdout.writeln('     Output:   ${result.outputDir.path}');
  stdout.writeln(
    '     App:      ${result.appName}'
    '${result.appVersion == null ? '' : ' (${result.appVersion})'}',
  );
  stdout.writeln(
    '     AST:      ${result.moduleCount} modules, '
    '${formatByteSize(result.byteSize)}',
  );
  stdout.writeln('     Assets:   ${result.assetCount}');
  stdout.writeln('     Fonts:    ${result.fontCount}');
  stdout.writeln('     Manifest: ${result.manifestFile.path}');
  stdout.writeln(
    '     Serve:    node ${p.join(result.outputDir.path, 'server.mjs')}',
  );
  if (!serve) {
    stdout.writeln(
      '     Deploy:   upload the output directory to Vercel/Netlify '
      '(static, no build step)',
    );
  }

  if (!serve) return;

  final server = PreviewBundleServer(
    root: result.outputDir,
    port: port,
    host: host,
  );
  final boundPort = await server.start();
  final localIp = await NetworkHelper.getLocalIp();
  final displayHost = (host == null || host.isEmpty || host == '0.0.0.0')
      ? localIp
      : host;
  final serverUrl = 'http://$displayHost:$boundPort';
  final deepLink = DartGoDeepLink.build(serverUrl, appName: result.appName);

  stdout.writeln('');
  stdout.writeln('[OK] Preview server listening');
  stdout.writeln('     URL:       $serverUrl');
  stdout.writeln('     Deep link: $deepLink');
  stdout.writeln('     Press Ctrl+C to stop.');

  final stopped = Completer<void>();
  Future<void> shutdown() async {
    if (stopped.isCompleted) return;
    await server.stop();
    stopped.complete();
  }

  ProcessSignal.sigint.watch().listen((_) => shutdown());
  try {
    ProcessSignal.sigterm.watch().listen((_) => shutdown());
  } catch (_) {
    // SIGTERM is not available on every platform.
  }
  await stopped.future;
  exit(0);
}

/// First positional argument, skipping values consumed by `--flag value`.
String _subcommand(List<String> args) {
  const valueFlags = {
    '--project',
    '--entry',
    '--output',
    '--base-url',
    '--port',
    '--host',
  };
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg.startsWith('-')) {
      if (!arg.contains('=') && valueFlags.contains(arg)) i++;
      continue;
    }
    return arg;
  }
  return '';
}

String? _flag(List<String> args, String name) {
  final prefix = '--$name=';
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg.startsWith(prefix)) return arg.substring(prefix.length);
    if (arg == '--$name' && i + 1 < args.length) return args[i + 1];
  }
  return null;
}

void _printBuildHelp() {
  stdout.writeln('''
[DART] dngo build — package a DartNative Go project

USAGE:
  dngo build preview [options]

TARGETS:
  preview        Compile the AST bundle, copy assets/fonts, and emit a static
                 preview directory plus a zero-dependency Node server.

OPTIONS:
      --project=<path>   Path to the DartNative project (default: current directory)
      --entry=<path>     Guest entrypoint (default: lib/main.dart)
      --output=<dir>     Output directory (default: build/preview)
      --base-url=<url>   Public address for a fixed deployment (manifest URLs)
      --no-clean         Merge into an existing output directory
      --serve            Start a local preview server after building
      --port=<int>       Preview server port (default: 4173)
      --host=<addr>      Preview server bind address (default: 0.0.0.0)

EXAMPLES:
  dngo build preview
  dngo build preview --serve
  dngo build preview --base-url=https://preview.example.com
  dngo build preview --output=dist/preview --no-clean
''');
}
