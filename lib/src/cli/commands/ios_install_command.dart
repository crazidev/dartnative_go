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

  /// `login`, `logout` or `devices`; null for the install flow.
  final String? action;

  /// `--device <name|udid>`: match a device by name (case-insensitive
  /// substring) or exact UDID.
  final String? deviceQuery;

  /// Limit discovery to one transport (`--network` / `--usb`).
  final bool networkOnly;
  final bool usbOnly;

  const IosInstallOptions({
    this.action,
    this.deviceQuery,
    this.networkOnly = false,
    this.usbOnly = false,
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
    String? action;
    if (positional != null && _actions.contains(positional)) {
      action = positional;
      positional = null;
    }

    return IosInstallOptions(
      ipa: value('ipa') ?? positional ?? env['DNGO_IPA_URL'],
      appleId: value('apple-id') ?? env['DNGO_APPLE_ID'],
      teamId: value('team-id') ?? env['DNGO_APPLE_TEAM_ID'],
      action: action,
      udid: value('udid'),
      deviceQuery: value('device'),
      networkOnly: args.contains('--network'),
      usbOnly: args.contains('--usb'),
      identity: value('identity'),
      profile: value('profile'),
      output: value('output'),
      noResign: args.contains('--no-resign'),
      stripExtensions: args.contains('--strip-extensions'),
      preferSms: args.contains('--sms'),
      forceLogin: args.contains('--force-login'),
      signOut: args.contains('--sign-out') || action == 'logout',
      keep: args.contains('--keep'),
      dryRun: args.contains('--dry-run'),
    );
  }

  static const _actions = {'login', 'logout', 'devices'};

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
    if (signOut || action != null) return null;
    if (networkOnly && usbOnly) return '--network and --usb are exclusive';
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
      // The Apple ID is prompted interactively when not given.
      case IosSignMode.none:
        break;
    }
    return null;
  }
}

const String iosInstallUsage =
    '''
Usage: dngo install:ios [ipa] [options]
       dngo install:ios login     Sign in (iCloud email, password, 2FA code)
       dngo install:ios logout    Forget the saved Apple ID session
       dngo install:ios devices   List USB and Wi-Fi devices

Downloads the DartNative Go IPA (latest GitHub release of $kDngoReleaseRepo,
or the given path/URL), re-signs it for your iPhone and installs it.

Source:
  [ipa], --ipa <path|url>   IPA to install (default: latest release; env DNGO_IPA_URL)

Signing (pick one):
  (default)                 Free or paid Apple ID. You're asked for your iCloud
                            email, password and 2FA code when not signed in or
                            when the session expired; the session is reused.
  --apple-id <email>        Skip the email prompt (env DNGO_APPLE_ID); password
                            may come from DNGO_APPLE_PASSWORD.
    --team-id <id>          Team to sign with when the Apple ID has several
    --sms                   Receive the 2FA code by SMS
    --force-login           Ignore the saved session and sign in again
    --strip-extensions      Remove app extensions (free accounts can't sign them)
  --identity <name> --profile <file.mobileprovision>
                            Paid account, macOS: sign with a keychain identity
  --no-resign               Install as-is

Device:
  --device <name|udid>      Target device by name or UDID
  --udid <udid>             Target device by exact UDID
  --network | --usb         Only consider Wi-Fi (network) or USB devices
                            Without these you pick from a list when several
                            devices are found. Network devices must be paired
                            once over USB (like Xcode's "Connect via network").

Other:
  --output <file.ipa>       Keep the re-signed IPA at this path
  --keep                    Keep the temporary working directory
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

/// Loose email check for the interactive Apple ID prompt.
bool isLikelyEmail(String value) =>
    RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value.trim());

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

  /// Reached over Wi-Fi / local network instead of USB.
  final bool network;
  final String? model;
  final String? osVersion;

  const IosDevice(
    this.udid,
    this.name, {
    this.network = false,
    this.model,
    this.osVersion,
  });

  String get transport => network ? 'Wi-Fi' : 'USB';

  @override
  String toString() {
    final extra = [?model, if (osVersion != null) 'iOS $osVersion', transport];
    return '$name (${extra.join(', ')}) — $udid';
  }
}

/// Picks the device for `--udid` / `--device`; null if nothing matches.
IosDevice? matchDevice(List<IosDevice> devices, {String? udid, String? query}) {
  if (udid != null) {
    for (final d in devices) {
      if (d.udid.toLowerCase() == udid.toLowerCase()) return d;
    }
    return null;
  }
  if (query != null) {
    final q = query.toLowerCase();
    for (final d in devices) {
      if (d.udid.toLowerCase() == q) return d;
    }
    final hits = devices.where((d) => d.name.toLowerCase().contains(q));
    if (hits.length == 1) return hits.single;
    // Prefer USB when the same name shows up on both transports.
    final usb = hits.where((d) => !d.network);
    if (usb.length == 1) return usb.single;
  }
  return null;
}

/// Merges devices seen on several transports: one entry per UDID, USB wins.
List<IosDevice> mergeDevices(Iterable<IosDevice> devices) {
  final byUdid = <String, IosDevice>{};
  for (final d in devices) {
    final existing = byUdid[d.udid];
    if (existing == null || (existing.network && !d.network)) {
      byUdid[d.udid] = d;
    }
  }
  return byUdid.values.toList();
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

  /// Apple ID in use — from `--apple-id`, the saved session, or the prompt.
  String? _appleId;

  Future<void> run() async {
    if (options.action == 'devices') {
      final devices = _filter(await listDevices());
      if (devices.isEmpty) {
        print('No devices found.');
      } else {
        for (final d in devices) {
          print('  $d');
        }
      }
      return;
    }
    if (options.signOut) {
      final appleId = options.appleId ?? await _savedAppleId();
      if (appleId == null) {
        print('Not signed in.');
        return;
      }
      await _runHelper(['--mode=sign-out', '--apple-id=$appleId']);
      print('✓ Signed out $appleId');
      return;
    }
    if (options.action == 'login') {
      await _login(force: true);
      return;
    }

    _work = await Directory.systemTemp.createTemp('dngo_ios_');
    try {
      // Sign in first so every prompt happens before the long-running work.
      if (options.signMode == IosSignMode.appleId && !options.dryRun) {
        await _login(force: options.forceLogin);
      }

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

  List<IosDevice> _filter(List<IosDevice> devices) => devices
      .where((d) => options.networkOnly ? d.network : true)
      .where((d) => options.usbOnly ? !d.network : true)
      .toList();

  Future<IosDevice> _resolveDevice() async {
    _step('Looking for devices (USB and Wi-Fi)…');
    final devices = _filter(await listDevices());
    if (options.udid != null || options.deviceQuery != null) {
      final match = matchDevice(
        devices,
        udid: options.udid,
        query: options.deviceQuery,
      );
      if (match != null) return match;
      if (options.udid != null && devices.isEmpty) {
        // Not discoverable (e.g. tooling missing) — trust the given UDID.
        return IosDevice(options.udid!, 'iPhone');
      }
      throw IosInstallException(
        'No device matches "${options.udid ?? options.deviceQuery}".'
        '${devices.isEmpty ? '' : ' Found:\n${devices.map((d) => '  $d').join('\n')}'}',
      );
    }
    if (devices.isEmpty) {
      throw IosInstallException(
        'No iPhone found. Connect it over USB, unlock it and tap "Trust". '
        'For Wi-Fi, pair it once over USB and enable "Connect via network" '
        '(Xcode › Devices) or "Show this iPhone when on Wi-Fi" (Finder/iTunes); it must be '
        'on the same network. Requires Xcode 15+ (devicectl) or libimobiledevice.',
      );
    }
    if (devices.length == 1) return devices.single;
    if (!stdin.hasTerminal) {
      throw IosInstallException(
        'Several devices found; pick one with --device or --udid:\n'
        '${devices.map((d) => '  $d').join('\n')}',
      );
    }
    print('Select a device:');
    for (var i = 0; i < devices.length; i++) {
      print('  ${i + 1}) ${devices[i]}');
    }
    while (true) {
      final answer = _prompt('Device [1-${devices.length}]: ');
      final index = int.tryParse(answer);
      if (index != null && index >= 1 && index <= devices.length) {
        return devices[index - 1];
      }
      final match = matchDevice(devices, query: answer);
      if (answer.isNotEmpty && match != null) return match;
      print('  Enter a number between 1 and ${devices.length}.');
    }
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
      // `-l` = USB, `-n` = network (Wi-Fi sync / usbmuxd network devices).
      final found = <IosDevice>[];
      for (final network in [false, true]) {
        final r = await Process.run('idevice_id', [network ? '-n' : '-l']);
        if (r.exitCode != 0) continue;
        for (final udid in parseIdeviceIdOutput('${r.stdout}')) {
          found.add(await _describeIdevice(udid, network: network));
        }
      }
      return mergeDevices(found);
    }
    return const [];
  }

  static Future<IosDevice> _describeIdevice(
    String udid, {
    required bool network,
  }) async {
    Future<String?> key(String k) async {
      final r = await Process.run('ideviceinfo', [
        '-u',
        udid,
        if (network) '-n',
        '-k',
        k,
      ]);
      final v = '${r.stdout}'.trim();
      return r.exitCode == 0 && v.isNotEmpty ? v : null;
    }

    return IosDevice(
      udid,
      await key('DeviceName') ?? 'iPhone',
      network: network,
      model: await key('ProductType'),
      osVersion: await key('ProductVersion'),
    );
  }

  /// Parses `idevice_id -l/-n` output (`<udid>` or `<udid> (USB|Network)`).
  static List<String> parseIdeviceIdOutput(String out) =>
      LineSplitter.split(out)
          .map((l) => l.trim().split(' ').first)
          .where((l) => l.isNotEmpty)
          .toSet()
          .toList();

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
      final conn = d['connectionProperties'];
      final transport = conn is Map ? '${conn['transportType'] ?? ''}' : '';
      final pairing = conn is Map ? conn['pairingState'] : null;
      if (pairing != null && pairing != 'paired') continue;
      // devicectl lists every paired device, even out of reach; skip those.
      final tunnel = conn is Map ? conn['tunnelState'] : null;
      if (transport.isEmpty && tunnel == 'unavailable') continue;
      out.add(
        IosDevice(
          udid,
          name is String ? name : 'iPhone',
          network: transport == 'localNetwork',
          model: hw['marketingName'] as String? ?? hw['productType'] as String?,
          osVersion: props is Map ? props['osVersionNumber'] as String? : null,
        ),
      );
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
      '--apple-id=$_appleId',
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
      if (password != null) {
        throw IosInstallException('Apple did not accept the sign-in.');
      }
      if (!stdin.hasTerminal) {
        throw IosInstallException(
          'Not signed in or the Apple session expired. Run '
          '`dngo install:ios login` or set DNGO_APPLE_PASSWORD.',
        );
      }
      print('\nYour Apple session for $_appleId has expired or is missing.');
      return _runHelper([
        ...helperArgs.where((a) => a != '--force-login'),
        '--force-login',
      ], password: _askPassword());
    }
  }

  String _askPassword() {
    final entered = _prompt('Password for $_appleId: ', secret: true);
    if (entered.isEmpty) throw IosInstallException('No password entered.');
    return entered;
  }

  Future<String?> _savedAppleId() async {
    final r = await _runHelper(['--mode=status']);
    return r['appleId'] as String?;
  }

  /// Interactive sign-in: iCloud email → password → 2FA code. A saved,
  /// still-valid session is reused unless [force] is set.
  Future<void> _login({required bool force}) async {
    var appleId = options.appleId;
    final saved = await _savedAppleId();
    if (appleId == null && saved != null && !force) {
      _appleId = saved;
      _step('Signed in as $saved (run `dngo install:ios login` to switch).');
      return;
    }
    if (appleId == null) {
      if (!stdin.hasTerminal) {
        throw IosInstallException(
          'Not signed in. Run `dngo install:ios login` or pass --apple-id.',
        );
      }
      print('Sign in with your Apple ID (free or paid developer account).');
      while (appleId == null || !isLikelyEmail(appleId)) {
        if (appleId != null) print('  That does not look like an email.');
        final hint = saved != null ? ' [$saved]' : '';
        final entered = _prompt('iCloud email$hint: ');
        appleId = entered.isEmpty ? saved ?? '' : entered;
      }
    }
    _appleId = appleId;

    if (saved == appleId && !force) {
      _step('Signed in as $appleId.');
      return;
    }
    // Fresh login: ask for the password now (unless provided by env).
    final password =
        Platform.environment['DNGO_APPLE_PASSWORD'] ??
        (stdin.hasTerminal ? _askPassword() : null);
    await _runHelper([
      '--mode=sign-in',
      '--apple-id=$appleId',
      '--force-login',
      if (options.preferSms) '--prefer-sms',
    ], password: password);
    _step('✓ Signed in as $appleId');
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
          var code = '';
          while (!RegExp(r'^\d{6}$').hasMatch(code)) {
            code = _prompt(
              mode == 'sms'
                  ? 'Two-factor code (sent by SMS): '
                  : 'Two-factor code (shown on your trusted Apple device): ',
            ).replaceAll(' ', '');
          }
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
        if (device.network) '-n',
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
