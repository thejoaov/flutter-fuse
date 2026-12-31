import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;

import 'config_io.dart';
import 'prebuild.dart' show interactive;
import 'project_env.dart';
import 'runner.dart';
import 'template.dart';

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
  Map<String, String>? resolvedEnvironment,
  required List<String> arguments,
}) async {
  final environment =
      resolvedEnvironment ?? projectEnvironment(root, mode: envMode);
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

/// The systems that fuse_test has programs for.
const _testSystems = {
  'linux_arm64',
  'linux_x64',
  'macos_arm64',
  'macos_x64',
  'windows_x64',
};

/// Runs the tests with the app's fuse_test, or with Flutter without it.
Future<int> runTests(
  Directory root,
  List<String> options, {
  Future<bool> Function()? confirm,
}) async {
  final flutter = await selectFlutterExecutable(root);
  final runner = await _testRunner(root, flutter, confirm);
  final config = readTestConfig(root);
  if (runner == null &&
      (config != null ||
          File(p.join(root.path, 'fuse_test.yaml')).existsSync())) {
    stderr.writeln(
      'Fuse: flutter test ignores fuse_test.yaml and the tests key of the '
      'Fuse config.',
    );
  }
  final child = await Process.start(
    runner ?? flutter,
    [
      'test',
      if (runner != null && config != null) '--config=${jsonEncode(config)}',
      ...options,
    ],
    mode: ProcessStartMode.inheritStdio,
    environment: {
      ...projectEnvironment(
        root,
        mode:
            confirm != null
                ? 'test'
                : Platform.environment['FUSE_ENV'] ?? 'test',
      ),
      if (confirm != null) 'FUSE_ENV': 'test',
      // The runner calls the first flutter in PATH to resolve dependencies.
      if (p.isAbsolute(flutter))
        'PATH': [
          p.dirname(flutter),
          Platform.environment['PATH'] ?? '',
        ].join(Platform.isWindows ? ';' : ':'),
    },
    workingDirectory: root.path,
    runInShell: Platform.isWindows && runner == null,
  );
  return child.exitCode;
}

/// The program of the app's fuse_test. Downloads the package, or offers to add it.
Future<String?> _testRunner(
  Directory root,
  String flutter,
  Future<bool> Function()? confirm,
) async {
  final system = '${Abi.current()}';
  if (!_testSystems.contains(system)) {
    stderr.writeln('Fuse: No fuse_test for $system. Using flutter test.');
    return null;
  }
  Future<Directory?> find() async {
    final uri = projectPackageUri(root);
    if (uri == null) return null;
    final package = (await loadPackageConfigUri(uri))['fuse_test'];
    if (package == null || package.root.scheme != 'file') return null;
    final directory = Directory.fromUri(package.root);
    return directory.existsSync() ? directory : null;
  }

  Future<Directory?> pub(List<String> arguments) async {
    final child = await Process.start(
      flutter,
      ['pub', ...arguments],
      mode: ProcessStartMode.inheritStdio,
      workingDirectory: root.path,
      runInShell: Platform.isWindows,
    );
    return await child.exitCode == 0 ? find() : null;
  }

  final pubspec = readPubspec(root);
  final declared = ['dependencies', 'dev_dependencies'].any(
    (section) => objectMap(pubspec[section], section).containsKey('fuse_test'),
  );
  var package = await find();
  if (package == null && (declared || projectPackageUri(root) == null)) {
    package = await pub(['get']);
  }
  if (package == null && !declared) {
    if (!interactive) {
      stderr.writeln(
        'Fuse: Using flutter test. For faster tests, add the experimental '
        'runner with flutter pub add dev:fuse_test.',
      );
      return null;
    }
    if (confirm != null) {
      if (!await confirm()) return null;
    } else {
      stderr.write(
        'fuse_test runs tests faster than flutter test. It is experimental. '
        'Add it to dev_dependencies and download it? [Y/n] ',
      );
      final answer = stdin.readLineSync()?.trim().toLowerCase();
      if (!const {'', 'y', 'yes'}.contains(answer)) return null;
    }
    package = await pub(['add', 'dev:fuse_test']);
  }
  if (package == null) {
    stderr.writeln('Fuse: Could not get fuse_test. Using flutter test.');
    return null;
  }
  final file = File(
    p.join(
      package.path,
      'native',
      system,
      Platform.isWindows ? 'fuse-test.exe' : 'fuse-test',
    ),
  );
  if (!file.existsSync()) {
    stderr.writeln(
      'Fuse: This fuse_test has no program for $system. Using flutter test.',
    );
    return null;
  }
  stderr.writeln('Fuse: Using fuse_test, which is experimental.');
  return file.path;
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
