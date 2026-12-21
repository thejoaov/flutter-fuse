import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'config_io.dart';
import 'project_env.dart';

const localBuildTargets = {
  'apk': 'android',
  'appbundle': 'android',
  'ios': 'ios',
  'ipa': 'ios',
};

/// Runs Flutter with a platform-specific device and the app's environment.
Future<int> runLocalFlutter(
  Directory root,
  String flutter, {
  required String platform,
  String? buildTarget,
  String? device,
  String? envMode,
  required List<String> arguments,
}) async {
  final environment = projectEnvironment(root, mode: envMode);
  final List<String> command;
  if (buildTarget != null) {
    command = ['build', buildTarget, ...arguments];
  } else {
    if (arguments.any(
      (argument) =>
          argument == '-d' ||
          argument.startsWith('-d=') ||
          argument == '--device-id' ||
          argument.startsWith('--device-id='),
    )) {
      throw const FormatException('Pass the Flutter device as -d before --.');
    }
    final selected = await _selectDevice(
      root,
      flutter,
      platform,
      device,
      environment,
    );
    command = ['run', '-d', selected, ...arguments];
  }
  final child = await Process.start(
    flutter,
    command,
    mode: ProcessStartMode.inheritStdio,
    environment: environment,
    workingDirectory: root.path,
    runInShell: Platform.isWindows,
  );
  return child.exitCode;
}

Future<String> _selectDevice(
  Directory root,
  String flutter,
  String platform,
  String? requested,
  Map<String, String> environment,
) async {
  final result = await Process.run(
    flutter,
    ['devices', '--machine'],
    workingDirectory: root.path,
    environment: environment,
    runInShell: Platform.isWindows,
  );
  if (result.exitCode != 0) {
    throw FormatException(
      'Flutter could not list devices (exit ${result.exitCode}).',
    );
  }
  final devices =
      listValue(
        jsonDecode(result.stdout as String),
        'Flutter devices',
      ).map((device) => objectMap(device, 'Flutter device')).where((device) {
        final target = device['targetPlatform'];
        return target is String &&
            (target == platform || target.startsWith('$platform-')) &&
            device['isSupported'] != false &&
            device['id'] is String;
      }).toList();
  if (requested != null && devices.any((device) => device['id'] == requested)) {
    return requested;
  }
  if (requested == null && devices.length == 1) {
    return devices.single['id'] as String;
  }
  final ids = devices.map((device) => device['id']).join(', ');
  if (devices.isEmpty) {
    throw FormatException('No Flutter $platform device is available.');
  }
  if (requested != null) {
    throw FormatException(
      'No $platform device matches "$requested". Available devices: $ids.',
    );
  }
  throw FormatException(
    'Select a $platform device with -d. Available devices: $ids.',
  );
}

bool nativeProjectExists(Directory root, String platform) =>
    Directory(p.join(root.path, platform)).existsSync();
