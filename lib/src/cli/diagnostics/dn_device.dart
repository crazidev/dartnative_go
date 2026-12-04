/// Device listing and selection for `dngo run` (JIT development builds).
///
/// Prefer simulators/emulators: native JIT is faster there, and plugins run
/// without interpreter bridges. Physical devices stay on the Go interpreter
/// path (`dngo start`) where the AST engine wins.
library;

import 'dart:convert';

/// A device row from `dn devices` (or a test fixture).
class DnDevice {
  final String id;
  final String name;
  final String platform;

  /// True for iOS Simulator / Android Emulator targets.
  final bool isSimulator;

  /// True when the device is currently connected / booted.
  final bool isAvailable;

  const DnDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.isSimulator,
    this.isAvailable = true,
  });

  @override
  String toString() =>
      'DnDevice($id, $name, $platform, sim=$isSimulator, avail=$isAvailable)';
}

/// Parses `dn devices` human or `--machine` JSON output into [DnDevice]s.
///
/// Tolerates both shapes because `dn` versions differ; unknown lines are
/// skipped rather than failing the whole launch.
List<DnDevice> parseDnDevicesOutput(String stdout) {
  final trimmed = stdout.trim();
  if (trimmed.isEmpty) return const [];

  // Machine JSON: either a top-level list or `{ "devices": [ ... ] }`.
  if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
    try {
      return _parseJsonDevices(trimmed);
    } on Object {
      // Fall through to the text parser.
    }
  }

  return _parseTextDevices(trimmed);
}

List<DnDevice> _parseJsonDevices(String raw) {
  final decoded = jsonDecode(raw);
  final list = switch (decoded) {
    final List items => items,
    final Map map when map['devices'] is List => map['devices'] as List,
    _ => const <Object?>[],
  };

  final devices = <DnDevice>[];
  for (final item in list) {
    if (item is! Map) continue;
    final id = '${item['id'] ?? item['deviceId'] ?? ''}'.trim();
    if (id.isEmpty) continue;
    final name = '${item['name'] ?? item['deviceName'] ?? id}'.trim();
    final platform = '${item['platform'] ?? item['targetPlatform'] ?? ''}'
        .trim()
        .toLowerCase();
    final category = '${item['category'] ?? item['emulator'] ?? ''}'
        .toString()
        .toLowerCase();
    final ephemerals =
        item['emulator'] == true ||
        item['isEmulator'] == true ||
        item['simulator'] == true ||
        item['isSimulator'] == true ||
        category.contains('simulator') ||
        category.contains('emulator') ||
        name.toLowerCase().contains('simulator') ||
        name.toLowerCase().contains('emulator');
    final available =
        item['isAvailable'] != false &&
        item['unavailable'] != true &&
        '${item['connectivity'] ?? 'connected'}'.toLowerCase() !=
            'disconnected';
    devices.add(
      DnDevice(
        id: id,
        name: name,
        platform: platform.isEmpty ? _guessPlatform(name, id) : platform,
        isSimulator: ephemerals || _looksLikeSimulator(name, id, platform),
        isAvailable: available,
      ),
    );
  }
  return devices;
}

List<DnDevice> _parseTextDevices(String stdout) {
  final devices = <DnDevice>[];
  // Typical line:
  //   iPhone 17 Pro (mobile) • AAAAA-BBBB • ios • com.apple.CoreSimulator...
  //   sdk gphone64 arm64 (mobile) • emulator-5554 • android • android-arm64
  final lineRe = RegExp(
    r'^(.+?)\s+[•·]\s+(\S+)\s+[•·]\s+(\S+)(?:\s+[•·]\s+(\S+))?',
    multiLine: true,
  );
  for (final match in lineRe.allMatches(stdout)) {
    final name = match.group(1)!.trim();
    final id = match.group(2)!.trim();
    final platform = match.group(3)!.trim().toLowerCase();
    final detail = (match.group(4) ?? '').trim().toLowerCase();
    if (name.toLowerCase().startsWith('no devices') ||
        name.toLowerCase().contains('found no')) {
      continue;
    }
    // Skip desktop/chrome targets — this command is for mobile JIT.
    final hay = '$name $id $platform $detail'.toLowerCase();
    if (hay.contains('macos') ||
        hay.contains('darwin') ||
        hay.contains('windows') ||
        hay.contains('(desktop)') ||
        hay.contains('linux') ||
        hay.contains('web') ||
        hay.contains('chrome')) {
      continue;
    }
    devices.add(
      DnDevice(
        id: id,
        name: name,
        platform: platform,
        isSimulator: _looksLikeSimulator(name, id, '$platform $detail'),
      ),
    );
  }
  return devices;
}

bool _looksLikeSimulator(String name, String id, String platform) {
  final hay = '$name $id $platform'.toLowerCase();
  if (hay.contains('simulator') || hay.contains('coresimulator')) return true;
  if (hay.contains('emulator')) return true;
  if (id.startsWith('emulator-')) return true;
  // Android AVDs often show as `sdk gphone…` without the word emulator.
  if (hay.contains('android') &&
      (hay.contains('sdk gphone') || hay.contains('google_apis'))) {
    return true;
  }
  return false;
}

String _guessPlatform(String name, String id) {
  final hay = '$name $id'.toLowerCase();
  if (hay.contains('iphone') ||
      hay.contains('ipad') ||
      hay.contains('ios') ||
      hay.contains('simulator')) {
    return 'ios';
  }
  if (hay.contains('android') || hay.contains('emulator-')) return 'android';
  return 'unknown';
}

/// Picks the best target for a JIT development build.
///
/// Order: requested id → available simulator/emulator → any available mobile
/// device. Returns `null` when nothing matches.
DnDevice? selectJitDevice(
  List<DnDevice> devices, {
  String? preferredId,
  bool simulatorsOnly = true,
}) {
  final available = devices.where((d) => d.isAvailable).toList();
  if (preferredId != null && preferredId.isNotEmpty) {
    for (final d in available) {
      if (d.id == preferredId) return d;
    }
    for (final d in devices) {
      if (d.id == preferredId) return d;
    }
    return null;
  }

  final sims = available.where((d) => d.isSimulator).toList();
  if (sims.isNotEmpty) return sims.first;
  if (simulatorsOnly) return null;
  return available.isEmpty ? null : available.first;
}

/// Builds the `dn run` argv for a JIT development-build launch.
///
/// Always forces a debug/JIT session (never `--release` / `--profile`) so the
/// VM service stays attached for network hot reload.
List<String> buildDnRunArgs({
  required String deviceId,
  String? target,
  String? host,
  String? useApplicationBinary,
  List<String> extraArgs = const [],
}) {
  final args = <String>['run', '-d', deviceId];
  if (target != null && target.isNotEmpty) {
    args.addAll(['-t', target]);
  }
  if (useApplicationBinary != null && useApplicationBinary.isNotEmpty) {
    args.addAll(['--use-application-binary', useApplicationBinary]);
  }
  // Advertise a reachable host when the caller knows the LAN / NAT address.
  // `dn` forwards dart-defines; tooling can print connection hints beside the
  // VM service URI.
  if (host != null && host.isNotEmpty) {
    args.add('--dart-define=DARTNATIVE_DEV_HOST=$host');
  }
  // Reject release/profile sneaking in via extras — JIT attach needs debug.
  for (final arg in extraArgs) {
    final lower = arg.toLowerCase();
    if (lower == '--release' ||
        lower == '--profile' ||
        lower.startsWith('--release=') ||
        lower.startsWith('--profile=')) {
      continue;
    }
    args.add(arg);
  }
  return args;
}
