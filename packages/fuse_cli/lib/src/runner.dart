import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;

import 'autolinking.dart';
import 'compatibility.dart';
import 'config_io.dart';
import 'fingerprint.dart';
import 'native_modules/native_modules.dart';
import 'prebuild.dart';
import 'prebuild_setup.dart';
import 'project_env.dart';
import 'profiles.dart';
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

bool _evaluatesPlugins(Map<String, Object?> request) =>
    request['command'] != 'config' ||
    request['type'] == 'prebuild' ||
    request['type'] == 'introspect';

/// Compiles and runs the entry point until every selected import is available.
Future<int> runProject(
  Directory root,
  Map<String, Object?> request, {
  ProfileCatalog? catalog,
  Map<String, String>? inherited,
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
    final dotenv = projectEnvironment(
      root,
      mode: request['envMode'] as String?,
      inherited: inherited,
    );
    requestData['dotenvKeys'] = dotenv.keys.toList();
    final environment = {
      ...?inherited,
      ...dotenv,
      if (request['profile'] case final String name) ...{
        'FUSE_PROFILE': name,
        'FUSE_ENV': request['envMode'] as String,
      },
      'FUSE_FLUTTER': flutter,
    };
    final manual = ['android', 'ios']
        .where(
          (os) => request['platform'] == 'all' || request['platform'] == os,
        )
        .every((os) => objectMap(request[os], os)['strategy'] == 'existing');
    if (request['command'] == 'prebuild' && !manual) {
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
      if (request['install'] != false && request['automatic'] != true) {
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
    if (catalog != null &&
        request['command'] != 'config' &&
        ['android', 'ios'].any(
          (os) =>
              (request['platform'] == 'all' || request['platform'] == os) &&
              objectMap(request[os], os)['strategy'] == 'generated',
        )) {
      final siblings = <Values>[];
      final resultFile = File(p.join(work.path, 'variant.json'));
      for (final name in catalog.names.where(
        (name) => name != request['profile'],
      )) {
        final sibling = catalog.select(name, inherited: const {});
        final status = await runProject(
          root,
          {
            ...sibling.request,
            'command': 'snapshot',
            'snapshot': resultFile.path,
            'sdk': request['sdk'],
            'platform': request['platform'],
            'json': true,
            'template': request['template'],
          },
          dart: dart,
          flutter: flutter,
        );
        if (status != 0) return status;
        siblings.add(
          objectMap(jsonDecode(resultFile.readAsStringSync()), 'variant'),
        );
      }
      requestData['siblings'] = siblings;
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
    if (!dynamicConfig.existsSync() &&
        request['profile'] == null &&
        _evaluatesPlugins(request)) {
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
        includeParentEnvironment: inherited == null,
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
  Function? configure,
) async {
  try {
    final root = Directory.current;
    final request = objectMap(
      jsonDecode(File(args[0]).readAsStringSync()),
      'runner request',
    );
    await runZoned(
      () async {
        var config = resolveConfig(root, request, configure);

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

        final mods = ModRegistry(
          profile: request['profile'] as String?,
          generatedPlatforms: {
            for (final os in FusePlatform.values)
              if (objectMap(request[os.name], os.name)['strategy'] ==
                  'generated')
                os,
          },
        );
        for (final (index, plugin) in registrations.indexed) {
          final transform = plugin.callback ?? imports[plugin.reference]!();
          final label = plugin.reference ?? 'inline[$index]';
          config = mods.registerFrom(
            label,
            () => transform(config, mods, plugin.options),
          );
        }
        if (request['command'] != 'config') {
          final packages = await loadPackageConfigUri(projectPackageUri(root)!);
          incompatibleModules(packages).forEach(stderr.writeln);
          // Finds mistakes in the contracts before any native file changes.
          final modules = discoverNativeModules(
            root,
            packages,
            platforms: selectedPlatforms,
          );
          modules.warnings.forEach(stderr.writeln);
          final current = <String, Values>{};
          for (final target in selectedPlatforms) {
            final platform = target.name;
            final options = objectMap(request[platform], platform);
            current[platform] = {
              ...options,
              'profile': request['profile'],
              'config': configJson(config),
              if (request['command'] == 'snapshot' && registrations.isNotEmpty)
                'selection': {
                  for (final key in [
                    'base',
                    'layers',
                    'profile',
                    'envMode',
                    'android',
                    'ios',
                    'sdk',
                    'template',
                  ])
                    key: request[key],
                },
              ...nativeInputs(
                root,
                platform,
                config,
                mods,
                packages,
                modules,
                request,
                [
                  for (final (i, plugin) in registrations.indexed)
                    plugin.reference ?? 'inline[$i]',
                ],
              ),
            };
          }
          if (request['snapshot'] case final String path) {
            File(path).writeAsStringSync(jsonEncode(current));
            return;
          }
          final render = request['command'] == 'render';
          if (render &&
              digest(current.values.single['inputs']) != request['expected']) {
            throw const FormatException(
              'Variant inputs changed while rendering.',
            );
          }
          final states = collectStates(root, request, current);
          if (request['command'] == 'fingerprint') {
            reportFingerprints(states, request);
            return;
          }
          final pending = <String, NativeState>{};
          for (final state in states.values) {
            if (state.strategy == 'existing') {
              validateExisting(
                state,
                objectMap(request[state.platform], state.platform)['flavor']
                    as String,
                stringMap(
                  objectMap(request[state.platform], state.platform)['flavors'],
                  'flavors',
                ).values,
              );
              continue;
            }
            if (!render && request['clean'] != false) {
              state.protect(explicit: request['explicitClean'] == true);
            }
            if (request['automatic'] == true && state.unchanged) {
              stderr.writeln('${state.platform} unchanged. Skipping prebuild.');
              continue;
            }
            pending[state.platform] = state;
          }
          if (!render) writeDartModules(modules);
          if (pending.isEmpty) return;
          request['states'] = pending;
          if (pending.length == 1) request['platform'] = pending.keys.single;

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
        await executeCommand(
          root,
          config,
          mods,
          request,
          renderSibling: (item, platform, dir) async {
            // Start each variant from the original shell, never another profile's dotenv.
            final inherited = {...Platform.environment}..removeWhere(
              (key, _) =>
                  listValue(request['dotenvKeys'], 'dotenvKeys').contains(key),
            );
            final status = await runProject(
              root,
              {
                ...objectMap(item['selection'], 'selection'),
                'command': 'render',
                'destination': dir.path,
                'platform': platform.name,
                'expected': digest(item['inputs']),
                'flutterRoot': request['flutterRoot'],
                'json': true,
              },
              inherited: inherited,
              dart: Platform.resolvedExecutable,
              flutter: flutterExecutable,
            );
            if (status != 0) {
              throw FormatException('Could not render ${item['profile']}.');
            }
          },
        );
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
