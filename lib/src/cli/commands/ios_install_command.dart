/// `dngo install:ios` — download the DartNative Go IPA (or any IPA), re-sign
/// it for a connected iPhone with a free or paid Apple developer account, and
/// install it.
///
/// Signing backends:
///  * `--apple-id` (free *or* paid Apple ID): drives `ipa-resign` — the
///    library behind Expo Orbit's re-signing (expo/orbit#372) — through a
///    small Node helper. Mints a development cert, registers the device,
///    creates an App ID and downloads a profile. Works on macOS/Linux/Windows.
///  * `--identity` + `--profile` (paid account, macOS): signs locally with
///    `codesign` using a certificate already in your keychain and a
///    `.mobileprovision` that lists the device.
///  * `--no-resign`: install as-is (the IPA must already include the device).
library;

import 'dart:convert';
import 'dart:io';

import 'ios_install/resign_helper_script.dart';

/// Repository whose latest GitHub release carries the DartNative Go `.ipa`.
const String kDngoReleaseRepo = 'crazidev/dartnative_go';

enum IosSignMode { appleId, codesign, none }

/// Parsed `install:ios` flags. Pure so it can be unit-tested.
class IosInstallOptions {
  final String? ipa;
  final String? appleId;
  final String? teamId;
  final String? udid;
  final String? identity;
  final String? profile;
  final String? output;
  final bool noResign;
  final bool stripExtensions;
  final bool preferSms;
  final bool forceLogin;
  final bool signOut;
  final bool keep;
  final bool dryRun;

  const IosInstallOptions({
    this.ipa,
    this.appleId,
    this.teamId,
    this.udid,
    this.identity,
    this.profile,
    this.output,
    this.noResign = false,
    this.stripExtensions = false,
    this.preferSms = false,
    this.forceLogin = false,
    this.signOut = false,
    this.keep = false,
    this.dryRun = false,
  });

  factory IosInstallOptions.parse(
    List<String> args, {
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;
    String? value(String name) {
      for (var i = 0; i < args.length; i++) {
        final a = args[i];
        if (a.startsWith('--$name=')) return a.substring(name.length + 3);
        if (a == '--$name' &&
            i + 1 < args.length &&
            !args[i + 1].startsWith('--')) {
          return args[i + 1];
        }
      }
      return null;
    }

    String? positional;
    for (var i = 0; i < args.length; i++) {
      final a = args[i];
      if (a.startsWith('--')) {
        if (!a.contains('=') &&
            _valueFlags.contains(a.substring(2)) &&
            i + 1 < args.length) {
          i++;
        }
        continue;
      }
      positional = a;
      break;
    }

    return IosInstallOptions(
      ipa: value('ipa') ?? positional ?? env['DNGO_IPA_URL'],
      appleId: value('apple-id') ?? env['DNGO_APPLE_ID'],
      teamId: value('team-id') ?? env['DNGO_APPLE_TEAM_ID'],
      udid: value('udid') ?? value('device'),
      identity: value('identity'),
      profile: value('profile'),
      output: value('output'),
      noResign: args.contains('--no-resign'),
      stripExtensions: args.contains('--strip-extensions'),
      preferSms: args.contains('--sms'),
      forceLogin: args.contains('--force-login'),
      signOut: args.contains('--sign-out'),
      keep: args.contains('--keep'),
      dryRun: args.contains('--dry-run'),
    );
  }

  static const _valueFlags = {
    'ipa',
    'apple-id',
    'team-id',
    'udid',
    'device',
    'identity',
    'profile',
    'output',
  };

  IosSignMode get signMode {
    if (noResign) return IosSignMode.none;
    if (identity != null || profile != null) return IosSignMode.codesign;
    return IosSignMode.appleId;
  }

  /// Returns a human-readable problem, or null when the flags are usable.
  String? validate() {
    if (signOut) return appleId == null ? '--sign-out needs --apple-id' : null;
    switch (signMode) {
      case IosSignMode.codesign:
        if (identity == null || profile == null) {
          return '--identity and --profile must be used together';
        }
        if (!Platform.isMacOS) {
          return '--identity/--profile signing needs macOS (codesign); '
              'use --apple-id on this platform';
        }
      case IosSignMode.appleId:
        if (appleId == null) {
          return 'Pass --apple-id <email> (free or paid account), '
              '--identity/--profile, or --no-resign';
        }
      case IosSignMode.none:
        break;
    }
    return null;
  }
}

const String iosInstallUsage =
    '''
Usage: dngo install:ios [ipa] [options]

Downloads the DartNative Go IPA (latest GitHub release of $kDngoReleaseRepo,
or the given path/URL), re-signs it for your iPhone and installs it.

Source:
  [ipa], --ipa <path|url>   IPA to install (default: latest release; env DNGO_IPA_URL)

Signing (pick one):
  --apple-id <email>        Free or paid Apple ID (env DNGO_APPLE_ID). Password is
                            prompted, or read from DNGO_APPLE_PASSWORD.
    --team-id <id>          Team to sign with when the Apple ID has several
    --sms                   Receive the 2FA code by SMS
    --force-login           Ignore the saved session and sign in again
    --strip-extensions      Remove app extensions (free accounts can't sign them)
  --identity <name> --profile <file.mobileprovision>
                            Paid account, macOS: sign with a keychain identity
  --no-resign               Install as-is

Device:
  --udid <udid>             Target device (default: the only connected iPhone)

Other:
  --output <file.ipa>       Keep the re-signed IPA at this path
  --keep                    Keep the temporary working directory
  --sign-out                Forget the saved Apple ID session and exit
  --dry-run                 Resolve device and IPA, but don't sign or install

Requirements: a USB/Wi-Fi paired iPhone and either Xcode 15+ (devicectl) or
libimobiledevice (idevice_id, ideviceinfo, ideviceinstaller). --apple-id needs
Node.js 18+ and npm. Free-account signatures expire after 7 days; re-run to renew.
''';

Future<void> runIosInstallCommand(List<String> args) async {
  if (args.contains('--help') || args.contains('-h')) {
    print(iosInstallUsage);
    return;
  }
  final options = IosInstallOptions.parse(args);
  final problem = options.validate();
  if (problem != null) {
    stderr.writeln('error: $problem\n');
    stderr.writeln(iosInstallUsage);
    exitCode = 64;
    return;
  }

  try {
    await IosInstaller(options).run();
  } on IosInstallException catch (e) {
    stderr.writeln('\n✗ ${e.message}');
    exitCode = 1;
  }
}

class _AuthRequired implements Exception {
  const _AuthRequired();
}

class IosInstallException implements Exception {
  final String message;
  IosInstallException(this.message);
  @override
  String toString() => message;
}

/// A connected iOS device.
class IosDevice {
  final String udid;
  final String name;
  const IosDevice(this.udid, this.name);
  @override
  String toString() => '$name ($udid)';
}

class IosInstaller {
  final IosInstallOptions options;
  late final Directory _work;

  IosInstaller(this.options);

  static Directory get cacheDir {
    final home =
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        Directory.systemTemp.path;
    return Directory('$home/.dngo/ios-install');
  }

  Future<void> run() async {
    if (options.signOut) {
      await _runHelper(['--mode=sign-out', '--apple-id=${options.appleId}']);
      print('✓ Signed out ${options.appleId}');
      return;
    }

    _work = await Directory.systemTemp.createTemp('dngo_ios_');
    try {
      final device = await _resolveDevice();
      _step('Device: $device');

      final ipa = await _resolveIpa();
      _step('IPA: ${ipa.path}');

      if (options.dryRun) {
        _step('Dry run — stopping before signing/install.');
        return;
      }

      final signed = switch (options.signMode) {
        IosSignMode.appleId => await _resignWithAppleId(ipa, device),
        IosSignMode.codesign => await _resignWithCodesign(ipa),
        IosSignMode.none => ipa,
      };

      if (options.output != null && signed.path != options.output) {
        await signed.copy(options.output!);
        _step('Saved re-signed IPA to ${options.output}');
      }

      await _install(signed, device);
      print('\n✓ Installed on ${device.name}.');
      if (options.signMode == IosSignMode.appleId) {
        print(
          '  First launch: on the iPhone open Settings › General › VPN & '
          'Device Management and trust your developer certificate. '
          'Developer Mode must be enabled (Settings › Privacy & Security).',
        );
      }
    } finally {
      if (options.keep) {
        _step('Working directory kept at ${_work.path}');
      } else {
        await _work.delete(recursive: true).catchError((_) => _work);
      }
    }
  }

  // ---------------------------------------------------------------- device

  Future<IosDevice> _resolveDevice() async {
    final devices = await listDevices();
    if (devices.isEmpty) {
      throw IosInstallException(
        'No iPhone found. Connect it over USB, unlock it and tap "Trust", '
        'then make sure Xcode 15+ (devicectl) or libimobiledevice is installed.',
      );
    }
    if (options.udid != null) {
      return devices.firstWhere(
        (d) => d.udid == options.udid,
        orElse: () => IosDevice(options.udid!, 'iPhone'),
      );
    }
    if (devices.length > 1) {
      throw IosInstallException(
        'Several devices connected; pick one with --udid:\n'
        '${devices.map((d) => '  $d').join('\n')}',
      );
    }
    return devices.single;
  }

  static Future<List<IosDevice>> listDevices() async {
    if (Platform.isMacOS && await _has('xcrun')) {
      final json = File(
        '${Directory.systemTemp.path}/dngo_devices_${pid}.json',
      );
      final r = await Process.run('xcrun', [
        'devicectl',
        'list',
        'devices',
        '--json-output',
        json.path,
      ]);
      if (r.exitCode == 0 && json.existsSync()) {
        final devices = parseDevicectlDevices(json.readAsStringSync());
        json.deleteSync();
        if (devices.isNotEmpty) return devices;
      }
    }
    if (await _has('idevice_id')) {
      final r = await Process.run('idevice_id', ['-l']);
      if (r.exitCode == 0) {
        final udids = LineSplitter.split('${r.stdout}')
            .map((l) => l.trim().split(' ').first)
            .where((l) => l.isNotEmpty);
        final devices = <IosDevice>[];
        for (final udid in udids.toSet()) {
          final info = await Process.run('ideviceinfo', [
            '-u',
            udid,
            '-k',
            'DeviceName',
          ]);
          final name = '${info.stdout}'.trim();
          devices.add(IosDevice(udid, name.isEmpty ? 'iPhone' : name));
        }
        return devices;
      }
    }
    return const [];
  }

  /// Parses `xcrun devicectl list devices --json-output` (physical, paired,
  /// iOS/iPadOS devices only).
  static List<IosDevice> parseDevicectlDevices(String raw) {
    final decoded = jsonDecode(raw);
    final result = decoded is Map ? decoded['result'] : null;
    final list = result is Map ? result['devices'] : null;
    if (list is! List) return const [];
    final out = <IosDevice>[];
    for (final d in list.whereType<Map>()) {
      final hw = d['hardwareProperties'];
      if (hw is! Map) continue;
      final platform = '${hw['platform'] ?? ''}'.toLowerCase();
      if (!platform.startsWith('ios') && !platform.startsWith('ipados')) {
        continue;
      }
      if (hw['reality'] == 'virtual') continue;
      final udid = hw['udid'];
      if (udid is! String || udid.isEmpty) continue;
      final props = d['deviceProperties'];
      final name = props is Map ? props['name'] : null;
      out.add(IosDevice(udid, name is String ? name : 'iPhone'));
    }
    return out;
  }

  // ------------------------------------------------------------------- ipa

  Future<File> _resolveIpa() async {
    var source = options.ipa;
    if (source == null) {
      _step('Looking up the latest DartNative Go release…');
      source = await latestReleaseIpaUrl();
    }
    if (source.startsWith('http://') || source.startsWith('https://')) {
      final target = File('${_work.path}/download.ipa');
      await _download(Uri.parse(source), target);
      return target;
    }
    final file = File(source);
    if (!file.existsSync()) throw IosInstallException('IPA not found: $source');
    return file;
  }

  static Future<String> latestReleaseIpaUrl({
    String repo = kDngoReleaseRepo,
  }) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(
        Uri.parse('https://api.github.com/repos/$repo/releases/latest'),
      );
      req.headers.set('Accept', 'application/vnd.github+json');
      req.headers.set('User-Agent', 'dngo-cli');
      final token = Platform.environment['GITHUB_TOKEN'];
      if (token != null) req.headers.set('Authorization', 'Bearer $token');
      final res = await req.close();
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode != 200) {
        throw IosInstallException(
          'Could not read the latest release of $repo (HTTP ${res.statusCode}). '
          'Pass an IPA path or URL with --ipa.',
        );
      }
      final url = pickIpaAsset(jsonDecode(body));
      if (url == null) {
        throw IosInstallException(
          'The latest release of $repo has no .ipa asset. Pass --ipa.',
        );
      }
      return url;
    } finally {
      client.close();
    }
  }

  /// Picks the `.ipa` download URL from a GitHub release JSON object.
  static String? pickIpaAsset(Object? release) {
    if (release is! Map || release['assets'] is! List) return null;
    for (final asset in (release['assets'] as List).whereType<Map>()) {
      final name = '${asset['name'] ?? ''}'.toLowerCase();
      if (name.endsWith('.ipa')) {
        return asset['browser_download_url'] as String?;
      }
    }
    return null;
  }

  Future<void> _download(Uri uri, File target) async {
    _step('Downloading $uri');
    final client = HttpClient();
    try {
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', 'dngo-cli');
      final res = await req.close();
      if (res.statusCode != 200) {
        throw IosInstallException('Download failed: HTTP ${res.statusCode}');
      }
      final total = res.contentLength;
      var received = 0;
      var lastPct = -1;
      final sink = target.openWrite();
      await for (final chunk in res) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0 && stdout.hasTerminal) {
          final pct = received * 100 ~/ total;
          if (pct != lastPct) {
            lastPct = pct;
            stdout.write('\r  $pct% (${received >> 20} / ${total >> 20} MB)');
          }
        }
      }
      await sink.close();
      if (stdout.hasTerminal && total > 0) stdout.writeln();
    } finally {
      client.close();
    }
  }

  // ------------------------------------------------- Apple ID (ipa-resign)

  Future<File> _resignWithAppleId(File ipa, IosDevice device) async {
    final out = File(options.output ?? '${_work.path}/resigned.ipa');
    final result = await _runHelper([
      '--mode=resign',
      '--apple-id=${options.appleId}',
      if (options.teamId != null) '--team-id=${options.teamId}',
      '--ipa=${ipa.absolute.path}',
      '--udid=${device.udid}',
      '--device-name=${device.name}',
      '--output=${out.absolute.path}',
      if (options.stripExtensions) '--strip-extensions',
      if (options.preferSms) '--prefer-sms',
      if (options.forceLogin) '--force-login',
    ]);
    final stripped = (result['strippedEntitlements'] as List?) ?? const [];
    _step(
      'Signed ${result['bundleId']} — profile expires ${result['profileExpiresAt']}',
    );
    if (stripped.isNotEmpty) {
      _step(
        'Removed entitlements a free account cannot use: ${stripped.join(', ')}',
      );
    }
    return File('${result['resignedIpaPath'] ?? out.path}');
  }

  /// Installs `ipa-resign` into the cache dir (once) and runs the helper.
  ///
  /// The first attempt reuses a saved session (or `DNGO_APPLE_PASSWORD`);
  /// only if Apple asks for credentials is the password prompted, and it is
  /// handed to the child via its environment, never argv.
  Future<Map<String, dynamic>> _runHelper(
    List<String> helperArgs, {
    String? password,
  }) async {
    final dir = await _ensureHelperInstalled();
    final process = await Process.start(
      'node',
      ['${dir.path}/resign.mjs', ...helperArgs],
      workingDirectory: dir.path,
      environment: {
        ...Platform.environment,
        if (password != null) 'DNGO_APPLE_PASSWORD': password,
      },
    );
    try {
      return await _pump(process);
    } on _AuthRequired {
      if (password != null ||
          Platform.environment.containsKey('DNGO_APPLE_PASSWORD')) {
        throw IosInstallException(
          'Apple did not accept the saved credentials. Re-run with --force-login.',
        );
      }
      final entered = _prompt(
        'Apple ID password for ${options.appleId}: ',
        secret: true,
      );
      if (entered.isEmpty) throw IosInstallException('No password entered.');
      return _runHelper(helperArgs, password: entered);
    }
  }

  Future<Map<String, dynamic>> _pump(Process process) async {
    Map<String, dynamic>? result;
    String? error;
    var authRequired = false;
    process.stderr.transform(utf8.decoder).listen(stderr.write);
    await for (final line
        in process.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      final sep = line.indexOf(': ');
      final kind = sep < 0 ? '' : line.substring(0, sep);
      final payload = sep < 0 ? line : line.substring(sep + 2);
      switch (kind) {
        case 'progress':
          _step('  › $payload');
        case 'retry':
          final info = jsonDecode(payload) as Map;
          _step(
            '  Apple is busy (HTTP ${info['status'] ?? '?'}), retrying in '
            '${(info['delayMs'] as num) ~/ 1000}s…',
          );
        case 'need-2fa':
          final mode = (jsonDecode(payload) as Map)['authMode'];
          final code = _prompt(
            mode == 'sms'
                ? 'Enter the 6-digit code sent by SMS: '
                : 'Enter the 6-digit code shown on your trusted Apple device: ',
          );
          process.stdin.writeln(code);
          await process.stdin.flush();
        case 'result':
          result = (jsonDecode(payload) as Map).cast<String, dynamic>();
        case 'error':
          final e = jsonDecode(payload) as Map;
          if (e['code'] == 'APPLE_AUTH_REQUIRED') authRequired = true;
          error = _explainAppleError('${e['code']}', '${e['message']}');
        default:
          if (line.isNotEmpty) _step('  $line');
      }
    }
    final code = await process.exitCode;
    if (code != 0 || result == null) {
      if (authRequired) throw const _AuthRequired();
      throw IosInstallException(error ?? 'Re-signing failed (exit $code).');
    }
    return result;
  }

  static String _explainAppleError(String code, String message) {
    switch (code) {
      case 'APPLE_AUTH_REQUIRED':
        return 'Apple ID password required: $message';
      case 'APPLE_BAD_CREDENTIALS':
        return 'Apple rejected the Apple ID or password. '
            'Use your Apple ID password (not an app-specific password).';
      case 'APPLE_RESIGN_QUOTA_EXCEEDED':
        return 'Free Apple IDs can register at most 10 App IDs per 7 days '
            '(and 3 apps installed at once). Wait, or use a paid account. ($message)';
      case 'APPLE_RESIGN_UNSUPPORTED_IPA':
        return 'This IPA contains app extensions a free account cannot sign. '
            'Re-run with --strip-extensions. ($message)';
      case 'APPLE_DEV_CERT_CONFLICT':
        return 'Your account already has the maximum number of development '
            'certificates. Revoke one at developer.apple.com and retry. ($message)';
      default:
        return message;
    }
  }

  Future<Directory> _ensureHelperInstalled() async {
    if (!await _has('node') || !await _has('npm')) {
      throw IosInstallException(
        'Apple ID signing needs Node.js 18+ and npm on PATH (https://nodejs.org).',
      );
    }
    final dir = Directory('${cacheDir.path}/resign-helper');
    await dir.create(recursive: true);
    await File('${dir.path}/resign.mjs').writeAsString(kResignHelperScript);
    final marker = File('${dir.path}/.installed-$kIpaResignVersion');
    if (!marker.existsSync()) {
      await File('${dir.path}/package.json').writeAsString(
        jsonEncode({
          'name': 'dngo-resign-helper',
          'private': true,
          'type': 'module',
          'dependencies': {'ipa-resign': kIpaResignVersion},
        }),
      );
      _step('Installing ipa-resign@$kIpaResignVersion (one-time)…');
      final r = await Process.run(
        'npm',
        ['install', '--no-audit', '--no-fund', '--omit=dev'],
        workingDirectory: dir.path,
        runInShell: Platform.isWindows,
      );
      if (r.exitCode != 0) {
        throw IosInstallException('npm install failed:\n${r.stderr}');
      }
      await marker.create();
    }
    return dir;
  }

  // ------------------------------------------- local codesign (paid, macOS)

  Future<File> _resignWithCodesign(File ipa) async {
    final root = Directory('${_work.path}/unpacked');
    await _exec('ditto', ['-x', '-k', ipa.path, root.path]);
    final payload = Directory('${root.path}/Payload');
    final app = payload.listSync().whereType<Directory>().firstWhere(
      (d) => d.path.endsWith('.app'),
      orElse: () => throw IosInstallException('No .app inside the IPA.'),
    );

    // Embed the profile and derive entitlements from it.
    await File(options.profile!).copy('${app.path}/embedded.mobileprovision');
    final profilePlist = '${_work.path}/profile.plist';
    final decoded = await _exec('security', [
      'cms',
      '-D',
      '-i',
      options.profile!,
    ]);
    await File(profilePlist).writeAsString(decoded);
    final entitlements = '${_work.path}/entitlements.plist';
    await _exec('plutil', [
      '-extract',
      'Entitlements',
      'xml1',
      '-o',
      entitlements,
      profilePlist,
    ]);

    // Match the bundle id to an explicit App ID profile.
    final appIdentifier = (await _exec('/usr/libexec/PlistBuddy', [
      '-c',
      'Print :application-identifier',
      entitlements,
    ])).trim();
    final bundleId = appIdentifier.substring(appIdentifier.indexOf('.') + 1);
    if (!bundleId.contains('*')) {
      await _exec('/usr/libexec/PlistBuddy', [
        '-c',
        'Set :CFBundleIdentifier $bundleId',
        '${app.path}/Info.plist',
      ]);
    }

    _step('  › codesigning with "${options.identity}"');
    // Inside-out: frameworks/dylibs, extensions, then the app itself.
    final nested = <FileSystemEntity>[
      ...Directory('${app.path}/Frameworks').existsSync()
          ? Directory('${app.path}/Frameworks').listSync()
          : <FileSystemEntity>[],
    ];
    for (final item in nested) {
      if (item.path.endsWith('.framework') || item.path.endsWith('.dylib')) {
        await _exec('codesign', [
          '-f',
          '-s',
          options.identity!,
          '--generate-entitlement-der',
          item.path,
        ]);
      }
    }
    final plugins = Directory('${app.path}/PlugIns');
    if (plugins.existsSync()) {
      if (options.stripExtensions) {
        await plugins.delete(recursive: true);
      } else {
        for (final ext in plugins.listSync().whereType<Directory>()) {
          await _exec('codesign', ['-f', '-s', options.identity!, ext.path]);
        }
      }
    }
    await _exec('codesign', [
      '-f',
      '-s',
      options.identity!,
      '--entitlements',
      entitlements,
      '--generate-entitlement-der',
      app.path,
    ]);

    final out = File('${_work.path}/resigned.ipa');
    await _exec('zip', ['-qry', out.path, 'Payload'], cwd: root.path);
    return out;
  }

  // --------------------------------------------------------------- install

  Future<void> _install(File ipa, IosDevice device) async {
    _step('Installing on ${device.name}…');
    if (Platform.isMacOS && await _has('xcrun')) {
      final r = await Process.run('xcrun', [
        'devicectl',
        'device',
        'install',
        'app',
        '--device',
        device.udid,
        ipa.path,
      ]);
      if (r.exitCode == 0) return;
      if (!await _has('ideviceinstaller')) {
        throw IosInstallException('devicectl install failed:\n${r.stderr}');
      }
    }
    if (await _has('ideviceinstaller')) {
      final r = await Process.run('ideviceinstaller', [
        '-u',
        device.udid,
        '-i',
        ipa.path,
      ]);
      if (r.exitCode == 0) return;
      throw IosInstallException(
        'ideviceinstaller failed:\n${r.stdout}${r.stderr}',
      );
    }
    throw IosInstallException(
      'No installer found. Install Xcode 15+ (macOS) or libimobiledevice '
      '(`brew install libimobiledevice ideviceinstaller`, '
      '`apt install ideviceinstaller`). The signed IPA is at ${ipa.path} '
      '(use --output/--keep to keep it).',
    );
  }

  // --------------------------------------------------------------- helpers

  static Future<bool> _has(String tool) async {
    try {
      final r = await Process.run(Platform.isWindows ? 'where' : 'which', [
        tool,
      ]);
      return r.exitCode == 0;
    } on ProcessException {
      return false;
    }
  }

  Future<String> _exec(String cmd, List<String> args, {String? cwd}) async {
    final r = await Process.run(cmd, args, workingDirectory: cwd);
    if (r.exitCode != 0) {
      throw IosInstallException('$cmd ${args.join(' ')} failed:\n${r.stderr}');
    }
    return '${r.stdout}';
  }

  static String _prompt(String message, {bool secret = false}) {
    stdout.write(message);
    final hide = secret && stdin.hasTerminal;
    if (hide) stdin.echoMode = false;
    try {
      return (stdin.readLineSync() ?? '').trim();
    } finally {
      if (hide) {
        stdin.echoMode = true;
        stdout.writeln();
      }
    }
  }

  static void _step(String message) => print(message);
}
