import 'dart:io';

import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;

import 'compatibility.dart';
import 'config_io.dart';
import 'prebuild.dart' show interactive;
import 'runner.dart';
import 'template.dart';

Directory? nearestPackage(Directory from) {
  for (var dir = from.absolute; ; dir = dir.parent) {
    if (File(p.join(dir.path, 'pubspec.yaml')).existsSync()) return dir;
    if (dir.path == dir.parent.path) return null;
  }
}

// Only inspect the legacy directory slot. Unknown options belong to the local CLI.
String? _directory(List<String> args) {
  if (args.isEmpty ||
      !const {
        'config',
        'build',
        'run:ios',
        'run:android',
        'prebuild',
        'native',
        'test',
        'doctor',
        'init',
        'generate',
        'routes',
        'start',
        'fingerprint',
      }.contains(args.first)) {
    return null;
  }
  var skip = const {'build', 'native'}.contains(args.first) ? 1 : 0;
  for (var i = 1; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--') break;
    if (const {
      '--profile',
      '--platform',
      '-p',
      '--device',
      '-d',
      '--template',
      '--type',
      '-t',
      '--skip-dependency-update',
      '--name',
      '--plain-name',
      '--tags',
      '--exclude-tags',
      '-x',
      '--output',
      '--against',
    }.contains(arg)) {
      i++;
      continue;
    }
    if (arg.startsWith('-') || skip-- > 0) continue;
    return File(p.join(arg, 'pubspec.yaml')).existsSync() ? arg : null;
  }
  return null;
}

Future<int> launch(
  List<String> args,
  Future<int> Function(List<String>) local,
) async {
  try {
    final from = Directory.current;
    if (args.firstOrNull == '--project' ||
        args.firstOrNull?.startsWith('--project=') == true) {
      final separate = args.first == '--project';
      if (separate && args.length < 2) {
        throw const FormatException('Expected --project <directory>.');
      }
      final path = separate ? args[1] : args.first.substring(10);
      args = args.skip(separate ? 2 : 1).toList();
      if (path.isEmpty || _directory(args) != null) {
        throw const FormatException('Select the project once.');
      }
      Directory.current = appRoot(Directory(path));
    }
    // create's argument is a destination, never a package to inspect.
    final creating = args.firstOrNull == 'create';
    final path = _directory(args);
    final root =
        path == null
            ? nearestPackage(Directory.current)
            : Directory(path).absolute;
    if (root == null) return await local(args);
    final spec = readPubspec(root);
    if (path == null &&
        !creating &&
        (args.isNotEmpty || interactive) &&
        spec.containsKey('workspace') &&
        !spec.containsKey('flutter') &&
        !const {
          '--help',
          '--version',
          '-h',
          'test',
        }.contains(args.firstOrNull)) {
      throw const FormatException(
        'Select an app with fuse --project <directory> <command>.',
      );
    }
    if (path == null && !creating) Directory.current = root;
    for (var attempt = 0; attempt < 2; attempt++) {
      final uri = projectPackageUri(root);
      final packages = uri == null ? null : await loadPackageConfigUri(uri);
      final entry = packages?['fuse_cli'];
      if (entry != null &&
          uri != null &&
          File.fromUri(entry.root.resolve('bin/fuse_cli.dart')).existsSync()) {
        final bin = File.fromUri(entry.root.resolve('bin/fuse_cli.dart'));
        if (Platform.script.scheme == 'file' &&
            File.fromUri(Platform.script).existsSync() &&
            File.fromUri(Platform.script).resolveSymbolicLinksSync() ==
                bin.resolveSymbolicLinksSync()) {
          return await local(args);
        }
        final flutter = await selectFlutterExecutable(root);
        final dart =
            p.isAbsolute(flutter)
                ? p.join(
                  p.dirname(flutter),
                  'cache',
                  'dart-sdk',
                  'bin',
                  Platform.isWindows ? 'dart.exe' : 'dart',
                )
                : '';
        final child = await Process.start(
          File(dart).existsSync() ? dart : projectDart,
          ['--packages=${uri.toFilePath()}', bin.path, ...args],
          environment: {
            'FUSE_LAUNCHER_VERSION': fuseVersion,
            'FUSE_LAUNCHER_CWD': from.path,
          },
          mode: ProcessStartMode.inheritStdio,
        );
        final signals = [
          for (final signal in [
            ProcessSignal.sigint,
            if (!Platform.isWindows) ProcessSignal.sigterm,
          ])
            signal.watch().listen((_) => child.kill(signal)),
        ];
        try {
          return await child.exitCode;
        } finally {
          for (final subscription in signals) {
            await subscription.cancel();
          }
        }
      }
      if (const {
            'test',
            'create',
            'doctor',
            'install',
            'init',
            '--version',
          }.contains(args.firstOrNull) ||
          args.any((s) => s == '--help' || s == '-h') ||
          args.isEmpty && !interactive) {
        return await local(args);
      }
      final declared = [
        'dependencies',
        'dev_dependencies',
      ].any((s) => objectMap(spec[s], s).containsKey('fuse_cli'));
      final pub = declared ? ['get'] : ['add', 'dev:fuse_cli'];
      final hint = 'Run flutter pub ${pub.join(' ')} in ${root.path}.';
      if (!interactive || attempt != 0) throw FormatException(hint);
      stderr.write('$hint Continue? [y/N] ');
      if (!const {
        'y',
        'yes',
      }.contains(stdin.readLineSync()?.trim().toLowerCase())) {
        return 1;
      }
      await runTool(await selectFlutterExecutable(root), ['pub', ...pub], root);
    }
    return 1;
  } on Object catch (error, trace) {
    stderr.writeln('Fuse: ${error is FormatException ? error.message : error}');
    if (Platform.environment['FUSE_DEBUG'] == '1') stderr.writeln(trace);
    return 1;
  }
}
