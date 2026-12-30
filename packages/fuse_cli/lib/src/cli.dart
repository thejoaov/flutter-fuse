import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'compatibility.dart';
import 'config_io.dart';
import 'launcher_assets.dart';
import 'local_build.dart';
import 'native_modules/generate.dart';
import 'native_modules/native_modules.dart';
import 'plists.dart';
import 'prebuild.dart';
import 'runner.dart';
import 'template.dart';

Future<int> runCli(List<String> args) async {
  final parser =
      ArgParser()
        ..addFlag(
          'help',
          abbr: 'h',
          negatable: false,
          help: 'Show command help.',
        )
        ..addFlag('version', negatable: false, help: 'Show the Fuse version.');
  parser.addCommand('native')
    ..addFlag('help', abbr: 'h', negatable: false)
    ..addFlag(
      'apply',
      negatable: false,
      help: 'Apply the displayed setup to existing native projects.',
    )
    ..addOption(
      'platform',
      defaultsTo: 'all',
      allowed: ['ios', 'android', 'all'],
    );
  parser.addCommand('prebuild')
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show command help.')
    ..addFlag(
      'no-clean',
      negatable: false,
      help:
          'Apply changes to existing native folders. Fuse recreates them by default.',
    )
    ..addFlag('clean', negatable: false, hide: true)
    ..addFlag(
      'install',
      defaultsTo: true,
      help: 'Resolve Pub and native iOS dependencies during generation.',
    )
    ..addOption(
      'platform',
      abbr: 'p',
      defaultsTo: 'all',
      allowed: ['all', 'android', 'ios'],
      help: 'Select the native platforms to generate.',
    )
    ..addMultiOption(
      'skip-dependency-update',
      help:
          'Leave these dependencies unchanged when applying a custom template.',
    )
    ..addOption(
      'template',
      help: 'Use a local tar.gz archive, GitHub repository or pub.dev package.',
    );
  parser
      .addCommand('generate')
      .addFlag('help', abbr: 'h', negatable: false, help: 'Show command help.');
  parser.addCommand('routes')
    ..addFlag('help', abbr: 'h', negatable: false)
    ..addFlag(
      'watch',
      negatable: false,
      help: 'Regenerate lib/routes.g.dart when lib/app changes.',
    );
  parser.addCommand('config')
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show command help.')
    ..addFlag(
      'full',
      negatable: false,
      help: 'Include configuration file paths and project metadata.',
    )
    ..addFlag('json', negatable: false, help: 'Print configuration as JSON.')
    ..addOption(
      'type',
      abbr: 't',
      allowed: ['public', 'prebuild', 'introspect'],
      help: 'Select the configuration view.',
    );
  parser.addCommand('init')
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show command help.')
    ..addFlag(
      'import',
      negatable: false,
      help: 'Import settings from existing native projects.',
    );
  parser.addCommand('doctor').addFlag('help', abbr: 'h', negatable: false);
  for (final platform in ['android', 'ios']) {
    parser.addCommand('run:$platform')
      ..addFlag('help', abbr: 'h', negatable: false)
      ..addOption('device', abbr: 'd', help: 'Select a Flutter device by ID.');
  }
  parser.addCommand('build').addFlag('help', abbr: 'h', negatable: false);
  parser.addCommand('test')
    ..addFlag('help', abbr: 'h', negatable: false, help: 'Show command help.')
    ..addMultiOption(
      'name',
      splitCommas: false,
      help: 'Run only tests whose name matches this regular expression.',
    )
    ..addMultiOption(
      'plain-name',
      splitCommas: false,
      help: 'Run only tests whose name has this text.',
    )
    ..addMultiOption(
      'tags',
      abbr: 't',
      splitCommas: false,
      help: 'Run only tests with these tags.',
    )
    ..addMultiOption(
      'exclude-tags',
      abbr: 'x',
      splitCommas: false,
      help: 'Leave out tests with these tags.',
    )
    ..addFlag('run-skipped', negatable: false, help: 'Run skipped tests too.');
  final separator = args.indexOf('--');
  final forwards =
      args.firstOrNull == 'build' ||
      args.firstOrNull?.startsWith('run:') == true;
  final fuseArgs =
      forwards && separator >= 0 ? args.take(separator).toList() : args;
  final flutterArgs =
      forwards && separator >= 0
          ? args.skip(separator + 1).toList()
          : <String>[];

  ArgResults parsed;
  try {
    parsed = parser.parse(fuseArgs);
  } on FormatException catch (error) {
    final subcommand =
        args.isNotEmpty && parser.commands.containsKey(args.first)
            ? args.first
            : null;
    final help =
        subcommand == null ? _usage(parser) : _commandUsage(parser, subcommand);
    stderr.writeln('Fuse: ${error.message}\n\n$help');
    return 1;
  }

  final command = parsed.command;
  if (parsed.flag('version')) {
    stdout.writeln(fuseVersion);
    return 0;
  }
  if (command == null || parsed.flag('help')) {
    if (parsed.rest.isNotEmpty) {
      stderr.writeln(
        'Fuse: Unknown command ${parsed.rest.first}.\n${_usage(parser)}',
      );
      return 1;
    }
    stdout.writeln(_usage(parser));
    return 0;
  }
  if (command.flag('help')) {
    stdout.writeln(_commandUsage(parser, command.name!));
    return 0;
  }
  final build = command.name == 'build';
  final run = command.name!.startsWith('run:');
  final target = build ? command.rest.firstOrNull : null;
  if (build && !localBuildTargets.containsKey(target)) {
    stderr.writeln(
      'Fuse: Select a build target from ${localBuildTargets.keys.join(', ')}.',
    );
    return 1;
  }
  final native = command.name == 'native';
  final directories =
      native || build ? command.rest.skip(1).toList() : command.rest;
  if (directories.length > 1 && command.name != 'test') {
    stderr.writeln('Fuse: Unexpected argument ${directories[1]}.');
    return 1;
  }
  try {
    // Only `fuse test` also takes files and folders of the package.
    final hasRoot =
        directories.isNotEmpty &&
        (command.name != 'test' ||
            File(p.join(directories.first, 'pubspec.yaml')).existsSync());
    final root = appRoot(
      hasRoot ? Directory(directories.first) : Directory.current,
    );
    if (native) {
      final op = command.rest.firstOrNull;
      if (op != 'setup' && op != 'sync') {
        throw const FormatException(
          'Use fuse native setup [--apply] or fuse native sync.',
        );
      }
      final uri = projectPackageUri(root);
      if (uri == null) {
        throw const FormatException('Run flutter pub get first.');
      }
      configureNative(
        root,
        await loadPackageConfigUri(uri),
        uri,
        command.option('platform')!,
        setup: op == 'setup',
        apply: command.flag('apply'),
      );
      return 0;
    }
    final needsApp =
        build ||
        run ||
        const {'prebuild', 'generate', 'routes'}.contains(command.name);
    if (needsApp) requireFlutterApp(root);
    if (command.name == 'doctor') return await _doctor(root);
    if (command.name == 'init') {
      await _init(root, importNative: command.flag('import'));
      return 0;
    }
    // Checking Flutter and loading the app's Fuse take longer than small suites.
    if (command.name == 'test') {
      for (final name in command.multiOption('name')) {
        try {
          RegExp(name);
        } on FormatException catch (error) {
          throw FormatException('Invalid --name "$name": ${error.message}.');
        }
      }
      return await runTests(root, [
        for (final name in ['name', 'plain-name', 'tags', 'exclude-tags'])
          for (final value in command.multiOption(name)) '--$name=$value',
        if (command.flag('run-skipped')) '--run-skipped',
        ...directories.skip(hasRoot ? 1 : 0),
      ]);
    }
    final toolchain = await _checkFlutter(root);
    final delegated = await delegateToApp(root, args, dart: toolchain.dart);
    if (delegated != null) return delegated;
    final routes = command.name == 'routes';
    final autoRoutes =
        (build || run || command.name == 'generate') &&
        Directory(p.join(root.path, 'lib', 'app')).existsSync();
    Future<Process> Function(bool)? generateRoutes;
    if (routes || autoRoutes) {
      final uri = projectPackageUri(root)!;
      final packages = await loadPackageConfigUri(uri);
      final generator = packages['fuse_router_generator'];
      if (generator == null && routes) {
        throw const FormatException(
          'Add fuse_router_generator to dev_dependencies and run flutter pub get.',
        );
      }
      // build_runner owns this output when its adapter is installed.
      if (generator != null &&
          (routes || packages['fuse_router_builder'] == null)) {
        generateRoutes =
            (watch) => Process.start(
              toolchain.dart,
              [
                '--packages=${uri.toFilePath()}',
                generator.root
                    .resolve('bin/fuse_router_generator.dart')
                    .toFilePath(),
                if (watch) '--watch',
              ],
              workingDirectory: root.path,
              mode: ProcessStartMode.inheritStdio,
            );
        final generatorProcess = await generateRoutes(
          routes && command.flag('watch'),
        );
        final status = await generatorProcess.exitCode;
        if (routes || status != 0) return status;
      }
    }
    if (command.name == 'generate') {
      final uri = projectPackageUri(root)!;
      final packages = await loadPackageConfigUri(uri);
      if (nativeBuildConfigured(root)) {
        configureNative(root, packages, uri, 'all', setup: false);
      } else {
        generateNativeModules(root, packages);
      }
      return 0;
    }
    if (build || run) {
      final platform =
          build ? localBuildTargets[target]! : command.name!.split(':').last;
      final envMode =
          Platform.environment['FUSE_ENV'] ??
          (build ? 'production' : 'development');
      if (!nativeProjectExists(root, platform)) {
        final status = await runProject(
          root,
          {
            'command': 'prebuild',
            'platform': platform,
            'clean': false,
            'envMode': envMode,
            'flutterRoot': toolchain.flutterRoot,
          },
          dart: toolchain.dart,
          flutter: toolchain.flutter,
        );
        if (status != 0 || !nativeProjectExists(root, platform)) return status;
      }
      final watcher = run ? await generateRoutes?.call(true) : null;
      try {
        return await runLocalFlutter(
          root,
          toolchain.flutter,
          platform: platform,
          buildTarget: target,
          device: run ? command.option('device') : null,
          envMode: envMode,
          arguments: flutterArgs,
        );
      } finally {
        watcher?.kill();
      }
    }
    return await runProject(
      root,
      {
        'command': command.name,
        'flutterRoot': toolchain.flutterRoot,
        if (command.name == 'prebuild') ...{
          'clean': !command.flag('no-clean'),
          'install': command.flag('install'),
          'platform': command.option('platform'),
          'skipDependencyUpdate': command.multiOption('skip-dependency-update'),
          'template': templateReference(
            command.option('template'),
            Directory.current,
          ),
        },
        if (command.name == 'config') ...{
          'type': command.option('type'),
          'json': command.flag('json'),
          'full': command.flag('full'),
        },
      },
      dart: toolchain.dart,
      flutter: toolchain.flutter,
    );
  } on Object catch (error, trace) {
    stderr.writeln('Fuse: ${error is FormatException ? error.message : error}');
    if (Platform.environment['FUSE_DEBUG'] == '1') stderr.writeln(trace);
    return 1;
  }
}

String _usage(ArgParser parser) => '''
Fuse $fuseVersion
Generate native projects for a Flutter app.

Usage: fuse <command> [options]

  init       Create fuse.yaml for an existing Flutter app.
  prebuild   Generate android/ and ios/ from configuration.
  native     Configure existing native projects with native setup [--apply].
  generate   Update the Dart code of native modules and file-based routes.
  routes     Generate file-based routes without running prebuild.
  config     Inspect resolved configuration and native mods.
  doctor     Check the local Flutter toolchain and app setup.
  run:android  Run Android with Flutter after generating a missing project.
  run:ios      Run iOS with Flutter after generating a missing project.
  build        Build an APK, app bundle, iOS app or IPA with Flutter.
  test         Run the tests of a Flutter package.

Run fuse <command> --help for command options.

${parser.usage}''';

String _commandUsage(ArgParser parser, String name) {
  final summary = switch (name) {
    'prebuild' => 'Generate the requested native Flutter projects.',
    'native' => 'Use native setup [--apply] or native sync.',
    'generate' => 'Update code generated from native contracts and routes.',
    'routes' => 'Generate lib/routes.g.dart from lib/app.',
    'config' => 'Inspect the resolved app configuration.',
    'init' => 'Create the initial Fuse configuration.',
    'build' => 'Build a Flutter app, generating a missing native project.',
    'test' => 'Run the tests of a Flutter package.',
    'run:android' || 'run:ios' => 'Run the Flutter app on a platform device.',
    _ => 'Check the app and Flutter toolchain.',
  };
  final target = name == 'build' ? ' <apk|appbundle|ios|ipa>' : '';
  final paths = name == 'test' ? ' [files or folders]' : '';
  final forwarding =
      name == 'build' || name.startsWith('run:') ? ' [-- Flutter options]' : '';
  return '$summary\n\nUsage: fuse $name$target [directory]$paths [options]$forwarding\n\n${parser.commands[name]!.usage}';
}

Future<({String dart, String flutter, String? flutterRoot})> _checkFlutter(
  Directory root, {
  bool report = false,
}) async {
  final selected = await selectFlutterExecutable(root);
  final ProcessResult result;
  try {
    result = await Process.run(
      selected,
      ['--version', '--machine'],
      workingDirectory: root.path,
      runInShell: Platform.isWindows,
    );
  } on ProcessException {
    throw FormatException(
      'Could not start Flutter ($selected). Add Flutter to PATH or set '
      'FUSE_FLUTTER to the path to its executable.',
    );
  }
  if (result.exitCode != 0) {
    final details = result.stderr.toString().trim();
    final diagnostic = details.isEmpty ? '' : '\n$details';
    throw FormatException(
      'Flutter ($selected) could not report its version (exit ${result.exitCode}).'
      '$diagnostic',
    );
  }
  final version = objectMap(
    jsonDecode(result.stdout.toString()),
    'Flutter version',
  );
  final label = version['frameworkVersion'] as String?;
  final series = label?.split('.').take(2).join('.');
  if (!testedFlutterSeries.contains(series) || label!.contains('-')) {
    stderr.writeln(
      'Flutter ${label ?? 'version unknown'} is outside the targeted stable series (${testedFlutterSeries.join(', ')}).',
    );
  }
  final installation = version['flutterRoot'];
  final bin = installation is String ? p.join(installation, 'bin') : null;
  final candidateDart =
      bin == null
          ? null
          : p.join(
            bin,
            Platform.isWindows
                ? 'cache/dart-sdk/bin/dart.exe'
                : 'cache/dart-sdk/bin/dart',
          );
  final candidateFlutter =
      bin == null
          ? null
          : p.join(bin, Platform.isWindows ? 'flutter.bat' : 'flutter');
  final dart =
      candidateDart != null && File(candidateDart).existsSync()
          ? candidateDart
          : projectDart;
  final flutter =
      Platform.environment['FUSE_FLUTTER'] ??
      (candidateFlutter != null && File(candidateFlutter).existsSync()
          ? candidateFlutter
          : selected);
  if (report) {
    final dartVersion = version['dartSdkVersion'] ?? 'version unknown';
    stdout.writeln('Flutter ${label ?? 'version unknown'} · Dart $dartVersion');
    stdout.writeln('Flutter executable $flutter');
    stdout.writeln('Dart executable $dart');
  }
  return (dart: dart, flutter: flutter, flutterRoot: installation as String?);
}

Future<int> _doctor(Directory root) async {
  var status = 0;
  try {
    await _checkFlutter(root, report: true);
  } on FormatException catch (error) {
    stderr.writeln('Fuse: ${error.message}');
    status = 1;
  }
  stdout.writeln('Project ${root.path}');
  final static = staticConfigFile(root);
  final dynamic = File(p.join(root.path, 'fuse.config.dart'));
  stdout.writeln(
    'Configuration ${dynamic.existsSync()
        ? p.basename(dynamic.path)
        : static == null
        ? 'pubspec defaults'
        : p.basename(static.path)}',
  );
  final config = readStaticConfig(root, warn: stderr.writeln);
  stdout.writeln(
    'Static platforms ${config.platforms.map((platform) => platform.name).join(', ')}',
  );
  final packageUri = projectPackageUri(root);
  if (packageUri == null) {
    stderr.writeln('Pub resolution missing. Run flutter pub get in the app.');
    return 1;
  }
  final packages = await loadPackageConfigUri(packageUri);
  if (packages['fuse_cli'] == null) {
    stderr.writeln('Add fuse_cli to dev_dependencies and run flutter pub get.');
    return 1;
  }
  stdout.writeln('Pub resolution ${packageUri.toFilePath()}');
  final incompatible = incompatibleModules(packages);
  incompatible.forEach(stderr.writeln);
  if (incompatible.isEmpty) {
    stdout.writeln('Fuse packages match fuse_cli $fuseVersion');
  }
  return status;
}

Future<void> _init(Directory root, {required bool importNative}) async {
  final existing =
      staticConfigFile(root) ?? File(p.join(root.path, 'fuse.config.dart'));
  if (existing.existsSync()) {
    throw FormatException('Configuration already exists at ${existing.path}.');
  }
  final name =
      stringValue(readPubspec(root)['name'], 'pubspec name') ?? 'flutter_app';
  final manifest = File(
    p.join(root.path, 'android/app/src/main/AndroidManifest.xml'),
  );
  final plist = File(p.join(root.path, 'ios/Runner/Info.plist'));
  final kotlin = File(p.join(root.path, 'android/app/build.gradle.kts'));
  final gradle =
      kotlin.existsSync()
          ? kotlin
          : File(p.join(root.path, 'android/app/build.gradle'));
  final project = File(
    p.join(root.path, 'ios/Runner.xcodeproj/project.pbxproj'),
  );
  String androidPackage = 'com.example.$name';
  String iosBundle = 'com.example.${name.replaceAll('_', '')}';
  String? androidName;
  String? iosName;
  String? androidIcon;
  String? androidRoundIcon;
  String? androidIconResources;
  String? iosIconSet;
  if (importNative) {
    if (gradle.existsSync()) {
      androidPackage =
          RegExp(
            r'''\bapplicationId\s*(?:=\s*)?["']([^"']+)["']''',
          ).firstMatch(gradle.readAsStringSync())?[1] ??
          androidPackage;
    }
    if (project.existsSync()) {
      iosBundle = RegExp(r'PRODUCT_BUNDLE_IDENTIFIER\s*=\s*([^;]+);')
          .allMatches(project.readAsStringSync())
          .map((match) => match[1]!.trim().replaceAll('"', ''))
          .firstWhere(
            (name) => !name.endsWith('.RunnerTests'),
            orElse: () => iosBundle,
          );
    }
    if (manifest.existsSync()) {
      final application = XmlDocument.parse(
        manifest.readAsStringSync(),
      ).rootElement.getElement('application');
      final label = application?.getAttribute('android:label');
      if (label != null && !label.startsWith('@')) androidName = label;
      final icon = application?.getAttribute('android:icon');
      final round = application?.getAttribute('android:roundIcon');
      const destination = 'fuse-assets/android-launcher';
      if (importAndroidIcons(
            Directory(p.join(root.path, 'android/app/src/main/res')),
            Directory(p.join(root.path, destination)),
            [if (icon != null) icon, if (round != null) round],
          ) >
          0) {
        androidIconResources = destination;
        androidIcon = icon;
        androidRoundIcon = round;
      }
    }
    if (plist.existsSync()) {
      final label =
          decodePlist(plist.readAsStringSync())['CFBundleDisplayName'];
      if (label is String && !label.contains(r'$(')) iosName = label;
    }
    final iconSet = Directory(
      p.join(root.path, 'ios/Runner/Assets.xcassets/AppIcon.appiconset'),
    );
    if (iconSet.existsSync()) {
      iosIconSet = 'fuse-assets/ios-launcher';
      await copyNativeTree(
        iconSet,
        Directory(p.join(root.path, iosIconSet)),
        overwrite: true,
      );
    }
    if (androidName != null && iosName != null && androidName != iosName) {
      stderr.writeln(
        'The platform display names differ. The iOS name is preserved in ios.infoPlist.',
      );
    }
  }
  File(p.join(root.path, 'fuse.yaml')).writeAsStringSync(
    'name: ${jsonEncode(androidName ?? iosName ?? name)}\n'
    'android:\n  package: ${jsonEncode(androidPackage)}\n'
    '${androidIconResources == null ? '' : '  iconResources: ${jsonEncode(androidIconResources)}\n'}'
    '${androidIcon == null ? '' : '  iconResource: ${jsonEncode(androidIcon)}\n'}'
    '${androidRoundIcon == null ? '' : '  roundIconResource: ${jsonEncode(androidRoundIcon)}\n'}'
    'ios:\n  bundleIdentifier: ${jsonEncode(iosBundle)}\n'
    '${iosIconSet == null ? '' : '  iconSet: ${jsonEncode(iosIconSet)}\n'}'
    '${iosName == null ? '' : '  infoPlist:\n    CFBundleDisplayName: ${jsonEncode(iosName)}\n'}'
    'plugins: []\n',
  );
  stdout.writeln(
    'Created fuse.yaml. Run fuse prebuild to generate native projects.',
  );
}
