import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;

import 'autolinking.dart';
import 'compatibility.dart';
import 'config_io.dart';
import 'native_modules/native_modules.dart';
import 'prebuild.dart';
import 'prebuild_setup.dart';
import 'project_env.dart';
import 'template.dart';

const _maxDiscoveryPasses = 16;

String get projectDart {
  final flutter = Platform.environment['FUSE_FLUTTER'];
  if (flutter != null && p.isAbsolute(flutter)) {
    final dart = p.join(
      p.dirname(flutter),
      Platform.isWindows ? 'dart.bat' : 'dart',
    );
    if (File(dart).existsSync()) return dart;
  }
  final resolved = Platform.resolvedExecutable;
  return ['dart', 'dart.exe'].contains(p.basename(resolved))
      ? resolved
      : 'dart';
}

Uri? projectPackageUri(Directory root) {
  var current = root;
  while (true) {
    final file = File(
      p.join(current.path, '.dart_tool', 'package_config.json'),
    );
    if (file.existsSync()) return file.absolute.uri;
    final parent = current.parent;
    if (parent.path == current.path) return null;
    current = parent;
  }
}

/// Runs the app's pinned implementation when invoked by a global launcher.
Future<int?> delegateToApp(
  Directory root,
  List<String> arguments, {
  required String dart,
}) async {
  final uri = projectPackageUri(root);
  if (uri == null) {
    throw const FormatException(
      'Run flutter pub get in the app before invoking Fuse.',
    );
  }
  final packages = await loadPackageConfigUri(uri);
  final entry = packages['fuse_cli'];
  if (entry == null) {
    throw const FormatException(
      'Add fuse_cli to the app dev_dependencies and run flutter pub get.',
    );
  }
  final current = await Isolate.resolvePackageUri(
    Uri.parse('package:fuse_cli/src/runner.dart'),
  );
  final wanted = packages.resolve(
    Uri.parse('package:fuse_cli/src/runner.dart'),
  );
  if (current != null &&
      wanted != null &&
      File.fromUri(current).resolveSymbolicLinksSync() ==
          File.fromUri(wanted).resolveSymbolicLinksSync()) {
    return null;
  }
  final child = await Process.start(dart, [
    '--packages=${uri.toFilePath()}',
    entry.root.resolve('bin/fuse_cli.dart').toFilePath(),
    ...arguments,
  ], mode: ProcessStartMode.inheritStdio);
  return child.exitCode;
}

bool _evaluatesPlugins(Map<String, Object?> request) =>
    request['command'] != 'config' ||
    request['type'] == 'prebuild' ||
    request['type'] == 'introspect';

/// Compiles and runs the entry point until every selected import is available.
Future<int> runProject(
  Directory root,
  Map<String, Object?> request, {
  required String dart,
  required String flutter,
}) async {
  final dynamicConfig = File(p.join(root.path, 'fuse.config.dart'));
  final cache = Directory(p.join(root.path, '.dart_tool', 'fuse'));
  cache.createSync(recursive: true);
  final work = cache.createTempSync('run-');
  final generated = File(p.join(work.path, 'entrypoint.dart'));
  final requestFile = File(p.join(work.path, 'request.json'));
  final response = File(p.join(work.path, 'discover.json'));
  final imports = <String, Uri>{};
  List<String>? priorSelection;
  final nativeChanges = File(p.join(work.path, 'native-changes'));
  _TemplatePubState? pubState;
  try {
    final requestData = {...request};
    final environment = {
      ...projectEnvironment(root, mode: request['envMode'] as String?),
      'FUSE_FLUTTER': flutter,
    };
    if (request['command'] == 'prebuild') {
      if (request['clean'] != false &&
          [
            'android',
            'ios',
          ].any((name) => Directory(p.join(root.path, name)).existsSync())) {
        requestData['initialGitClean'] = await gitWorktreeIsClean(root);
      }
      if (request['template'] case final String template) {
        stderr.writeln('Preparing native template…');
        final base = await prepareTemplate(root, work, [], template, '');
        requestData['preparedTemplate'] = base.path;
        requestData['nativeChanges'] = nativeChanges.path;
        pubState = _TemplatePubState(root);
        final additions = mergeTemplateDependencies(
          root,
          base,
          listValue(
            request['skipDependencyUpdate'],
            'skipDependencyUpdate',
          ).cast<String>().toSet(),
        );
        if (additions.isEmpty) pubState = null;
        if (additions.isNotEmpty) {
          stderr.writeln(
            'Template dependencies added: ${additions.join(', ')}.',
          );
        }
      }
      if (request['install'] != false) {
        stderr.writeln('Resolving Flutter dependencies…');
        try {
          await runTool(
            flutter,
            ['pub', 'get'],
            root,
            environment: environment,
          );
          requestData['pubPrepared'] = true;
        } finally {
          pubState?.recordPrepared();
        }
      } else {
        pubState?.recordPrepared();
      }
    }
    final packageUri = projectPackageUri(root);
    if (packageUri == null) {
      throw const FormatException(
        'Run flutter pub get before loading Fuse plugins.',
      );
    }
    final packages = await loadPackageConfigUri(packageUri);
    if (_evaluatesPlugins(request)) {
      final automatic = discoverNativePlugins(root, packages);
      requestData['autoPlugins'] = {
        for (final entry in automatic.entries)
          entry.key: {
            'platforms': entry.value,
            'entrypoint':
                File.fromUri(
                  packages[entry.key]!.packageUriRoot.resolve(
                    'fuse_plugin.dart',
                  ),
                ).resolveSymbolicLinksSync(),
          },
      };
    }
    final staticConfig = readStaticConfig(root, warn: stderr.writeln);
    if (!dynamicConfig.existsSync() && _evaluatesPlugins(request)) {
      for (final plugin in staticConfig.plugins) {
        final reference = plugin.reference!;
        imports[reference] = resolvePlugin(root, packages, reference);
      }
    }
    for (var pass = 0; pass < _maxDiscoveryPasses; pass++) {
      requestFile.writeAsStringSync(
        jsonEncode({...requestData, 'priorSelection': priorSelection}),
      );
      if (response.existsSync()) response.deleteSync();
      generated.writeAsStringSync(
        generateEntrypoint(
          imports,
          dynamicConfig.existsSync() ? dynamicConfig.uri : null,
        ),
      );
      final child = await Process.start(
        dart,
        [
          '--packages=${packageUri.toFilePath()}',
          generated.path,
          requestFile.path,
          response.path,
        ],
        mode: ProcessStartMode.inheritStdio,
        workingDirectory: root.path,
        environment: environment,
      );
      final status = await child.exitCode;
      if (status != 0 || !response.existsSync()) return status;
      final selected =
          listValue(
            jsonDecode(response.readAsStringSync()),
            'plugin discovery',
          ).cast<String>();
      if (priorSelection != null && !_sameSelection(priorSelection, selected)) {
        throw FormatException(
          'Plugin selection changed during discovery: $priorSelection → $selected.',
        );
      }
      priorSelection = selected;
      for (final reference in selected) {
        imports.putIfAbsent(
          reference,
          () => resolvePlugin(root, packages, reference),
        );
      }
    }
    throw const FormatException('Plugin discovery exceeded its retry limit.');
  } finally {
    try {
      if (!nativeChanges.existsSync()) pubState?.restore();
    } finally {
      work.deleteSync(recursive: true);
    }
  }
}

final class _TemplatePubState {
  _TemplatePubState(Directory root) {
    final pubRoot =
        File.fromUri(
          projectPackageUri(root) ??
              File(
                p.join(root.path, '.dart_tool', 'package_config.json'),
              ).absolute.uri,
        ).parent.parent;
    for (final file in [
      File(p.join(root.path, 'pubspec.yaml')),
      File(p.join(root.path, '.flutter-plugins-dependencies')),
      File(p.join(pubRoot.path, 'pubspec.lock')),
      File(p.join(pubRoot.path, '.dart_tool', 'package_config.json')),
      File(p.join(pubRoot.path, '.dart_tool', 'package_graph.json')),
    ]) {
      _before[file] = _read(file);
    }
  }

  final _before = <File, String?>{};
  final _prepared = <File, String?>{};

  static String? _read(File file) =>
      file.existsSync() ? file.readAsStringSync() : null;

  void recordPrepared() {
    for (final file in _before.keys) {
      _prepared[file] = _read(file);
    }
  }

  void restore() {
    for (final entry in _prepared.entries) {
      final file = entry.key;
      final original = _before[file];
      if (entry.value == original || _read(file) != entry.value) continue;
      if (original == null) {
        file.deleteSync();
      } else {
        file.writeAsStringSync(original);
      }
    }
  }
}

bool _sameSelection(List<String> a, List<String> b) =>
    a.length == b.length &&
    Iterable<int>.generate(a.length).every((i) => a[i] == b[i]);

Uri resolvePlugin(Directory root, PackageConfig packages, String reference) {
  final Uri? uri;
  if (reference.startsWith('package:')) {
    uri = Uri.parse(reference);
  } else if (_localPluginFile(root, reference) case final file?) {
    uri = file.existsSync() ? file.absolute.uri : null;
  } else if (RegExp(r'^[a-z][a-z0-9_]*$').hasMatch(reference)) {
    final dedicated = Uri.parse('package:$reference/fuse_plugin.dart');
    final entry = packages.resolve(dedicated);
    uri =
        entry != null && File.fromUri(entry).existsSync()
            ? dedicated
            : Uri.parse('package:$reference/$reference.dart');
  } else {
    uri = null;
  }
  final resolved = uri?.scheme == 'package' ? packages.resolve(uri!) : uri;
  if (resolved == null ||
      resolved.scheme != 'file' ||
      !File.fromUri(resolved).existsSync()) {
    throw FormatException(
      'Cannot resolve Fuse plugin "$reference". Check its path or run flutter pub get.',
    );
  }
  return uri!;
}

File? _localPluginFile(Directory root, String reference) {
  if (reference.startsWith('package:') ||
      !(reference.startsWith('.') ||
          p.isAbsolute(reference) ||
          reference.endsWith('.dart'))) {
    return null;
  }
  return File(
    p.normalize(
      p.isAbsolute(reference) ? reference : p.join(root.path, reference),
    ),
  );
}

bool _isAutomaticPluginOverridden(
  Directory root,
  Set<String> explicit,
  String package,
  String entrypoint,
) => explicit.any((value) {
  if (value == package || value.startsWith('package:$package/')) return true;
  final file = _localPluginFile(root, value);
  return file != null &&
      file.existsSync() &&
      file.resolveSymbolicLinksSync() == entrypoint;
});

String _literal(String value) => jsonEncode(value).replaceAll(r'$', r'\$');

String generateEntrypoint(Map<String, Uri> imports, Uri? config) {
  final source = StringBuffer("import 'package:fuse_cli/src/runner.dart';\n");
  if (config != null) {
    source.writeln('import ${_literal(config.toString())} as app;');
  }
  final references = imports.entries.toList();
  for (var i = 0; i < references.length; i++) {
    source.writeln(
      'import ${_literal(references[i].value.toString())} as p$i;',
    );
  }
  source.writeln(
    'Future<void> main(List<String> args) => executeGenerated(args, {',
  );
  for (var i = 0; i < references.length; i++) {
    source.writeln('${_literal(references[i].key)}: p$i.createPlugin,');
  }
  source.writeln('}, ${config != null ? 'app.configure' : 'null'});');
  return source.toString();
}

/// Executes configuration, plugin registration and the requested command.
Future<void> executeGenerated(
  List<String> args,
  Map<String, ConfigPlugin Function()> imports,
  FuseConfig Function(FuseConfigContext)? configure,
) async {
  try {
    final root = Directory.current;
    final request = objectMap(
      jsonDecode(File(args[0]).readAsStringSync()),
      'runner request',
    );
    await runZoned(
      () async {
        var config = readStaticConfig(root);
        if (configure != null) {
          config = configure(
            FuseConfigContext(config: config, projectRoot: root.path),
          );
        }

        if (!_evaluatesPlugins(request)) {
          await executeCommand(root, config, ModRegistry(), request);
          return;
        }
        final selectedPlatforms = selectPlatforms(
          config.platforms,
          requested: request['platform'] as String? ?? 'all',
          windows: Platform.isWindows && request['command'] == 'prebuild',
          warn: (_) {},
        );
        final explicit =
            config.plugins
                .map((plugin) => plugin.reference)
                .whereType<String>()
                .toSet();
        final automatic = objectMap(
          request['autoPlugins'],
          'automatic plugins',
        );
        final registrations = [...config.plugins];
        for (final entry in automatic.entries) {
          if (config.autolinkingExclude.contains(entry.key)) continue;
          final plugin = objectMap(entry.value, 'automatic plugin');
          final supported = listValue(plugin['platforms'], 'plugin platforms');
          if (!supported.any(
            (name) =>
                selectedPlatforms.any((platform) => platform.name == name),
          )) {
            continue;
          }
          if (_isAutomaticPluginOverridden(
            root,
            explicit,
            entry.key,
            plugin['entrypoint'] as String,
          )) {
            continue;
          }
          registrations.add(
            PluginRegistration('package:${entry.key}/fuse_plugin.dart'),
          );
        }
        final selected =
            registrations
                .map((plugin) => plugin.reference)
                .whereType<String>()
                .toList();
        final prior = request['priorSelection'];
        if (prior is List<Object?> &&
            !_sameSelection(prior.cast<String>(), selected)) {
          throw FormatException(
            'Plugin selection changed during discovery: $prior → $selected.',
          );
        }
        if (selected.any((reference) => !imports.containsKey(reference))) {
          File(args[1]).writeAsStringSync(jsonEncode(selected));
          return;
        }

        final mods = ModRegistry();
        for (final (index, plugin) in registrations.indexed) {
          final transform = plugin.callback ?? imports[plugin.reference]!();
          final label = plugin.reference ?? 'inline[$index]';
          config = mods.registerFrom(
            label,
            () => transform(config, mods, plugin.options),
          );
        }
        if (request['command'] == 'prebuild') {
          final packages = await loadPackageConfigUri(projectPackageUri(root)!);
          incompatibleModules(packages).forEach(stderr.writeln);
          // Finds mistakes in the contracts before any native file changes.
          final modules = discoverNativeModules(
            root,
            packages,
            platforms: selectedPlatforms,
          );
          modules.warnings.forEach(stderr.writeln);
          writeDartModules(modules);
          if (hasNativeDependency(root)) {
            NativeBuild(
              modules,
              packages,
              projectPackageUri(root)!,
            ).prebuild(mods);
          } else {
            final app = Directory(p.join(root.path, 'lib', 'app'));
            if (packages['fuse_router'] != null &&
                app.existsSync() &&
                app
                    .listSync(recursive: true, followLinks: false)
                    .whereType<File>()
                    .any(
                      (file) =>
                          ['.swift', '.kt'].contains(p.extension(file.path)) &&
                          !p.split(file.path).contains('_components'),
                    )) {
              throw const FormatException(
                'Native routes require flutter pub add fuse_native and fuse prebuild or fuse native setup --apply.',
              );
            }
            addNativeModuleMods(mods, modules);
          }
          if (modules.units.isNotEmpty) {
            stderr.writeln('Native modules: ${describeNativeModules(modules)}');
          }
        }
        await executeCommand(root, config, mods, request);
      },
      zoneSpecification:
          request['json'] == true
              ? ZoneSpecification(print: (_, _, _, _) {})
              : null,
    );
  } on Object catch (error, trace) {
    stderr.writeln('Fuse: ${error is FormatException ? error.message : error}');
    if (Platform.environment['FUSE_DEBUG'] == '1') stderr.writeln(trace);
    exitCode = 1;
  }
}
