import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;

import 'compatibility.dart';
import 'config_io.dart';
import 'native_modules/native_modules.dart';
import 'plists.dart';
import 'profiles.dart';

String digest(Object? value) =>
    sha256.convert(utf8.encode(jsonEncode(_ordered(value)))).toString();
Object? _ordered(Object? value) {
  if (value is Values) {
    return {
      for (final key in value.keys.toList()..sort()) key: _ordered(value[key]),
    };
  }
  if (value is List<Object?>) return value.map(_ordered).toList();
  return value;
}

String fileHash(File file) => sha256.convert(file.readAsBytesSync()).toString();

const localFiles = {
  '.dart_tool',
  '.gradle',
  'build',
  'Pods',
  'ephemeral',
  'local.properties',
  'Generated.xcconfig',
  'flutter_export_environment.sh',
  '.symlinks',
  '.cxx',
  'DerivedData',
  'xcuserdata',
  '.DS_Store',
  'GeneratedPluginRegistrant.java',
  'GeneratedPluginRegistrant.h',
  'GeneratedPluginRegistrant.m',
  'GeneratedPluginRegistrant.swift',
  'flutter_build_config.sh',
};

Map<String, String> fileInventory(Directory dir, {bool portable = false}) {
  final files = <String, String>{};
  void visit(Directory current) {
    if (!current.existsSync()) return;
    for (final entry in current.listSync(followLinks: false)) {
      final name = p.basename(entry.path);
      final path = p.split(p.relative(entry.path, from: dir.path)).join('/');
      if (localFiles.contains(name)) {
        if (portable) {
          throw const FormatException('Local file inside native cache.');
        }
        continue;
      }
      if (entry is Link) {
        throw FormatException('Unexpected symbolic link: $path.');
      }
      if (entry is Directory) {
        visit(entry);
        continue;
      }
      if (entry is File) files[path] = fileHash(entry);
    }
  }

  visit(dir);
  return files;
}

void validateFirebase(Directory root, String platform, FuseConfig config) {
  final ios = platform == 'ios';
  final reference =
      ios ? config.ios.googleServicesFile : config.android.googleServicesFile;
  if (reference == null) return;
  final file = File(p.join(root.path, reference));
  final id = ios ? config.ios.bundleIdentifier : config.android.package;
  final text = file.readAsStringSync();
  final valid =
      ios
          ? decodePlist(text)['BUNDLE_ID'] == id
          : listValue(
            objectMap(jsonDecode(text), 'Firebase')['client'],
            'client',
          ).any((client) {
            final info = objectMap(
              objectMap(client, 'client')['client_info'],
              'client_info',
            );
            return objectMap(
                  info['android_client_info'],
                  'android_client_info',
                )['package_name'] ==
                id;
          });
  if (!valid || id == null) {
    throw FormatException(
      'Firebase does not contain $platform identifier $id.',
    );
  }
}

/// Only digests and stable labels leave the local build. The resolved config
/// itself is passed privately between the app's Dart processes.
Values nativeInputs(
  Directory root,
  String platform,
  FuseConfig config,
  ModRegistry mods,
  PackageConfig packages,
  NativeModuleSet modules,
  Values request,
  List<String> plugins,
) {
  final ios = platform == 'ios';
  final map =
      configJson(config)
        ..remove(ios ? 'android' : 'ios')
        ..remove('extra');
  if (map['buildProperties'] case final Values props) {
    props.remove(ios ? 'android' : 'ios');
  }
  final fields = objectMap(map[platform], platform);
  final spec = readPubspec(root);
  final inputs = <String, String>{
    'generator': digest([
      fuseVersion,
      request['sdk'],
      Platform.version.split(' ').first,
      spec['name'],
      spec['version'],
      if (!ios) request['namespace'],
    ]),
    for (final key in map.keys.where((key) => key != platform))
      key: digest(map[key]),
    for (final entry in fields.entries)
      '$platform.${entry.key}': digest(entry.value),
    if (mods.fingerprintEnvironment.isNotEmpty)
      'plugin.environment': digest({
        for (final key in mods.fingerprintEnvironment)
          key: Platform.environment[key],
      }),
    'registrations': digest(
      mods.registrations.where((m) => m['mod']!.startsWith(platform)).toList(),
    ),
  };
  var opaque = plugins.any((name) => !mods.fingerprintInputs.containsKey(name));
  var portable = plugins.every(mods.portablePlugins.contains);
  void track(String label, FileSystemEntity entity) {
    if (entity is Directory && entity.existsSync()) {
      inputs[label] = digest(fileInventory(entity));
    } else if (entity is File && entity.existsSync()) {
      inputs[label] = fileHash(entity);
    } else {
      opaque = true;
    }
  }

  void resource(Object? value) {
    if (value is String &&
        value.isNotEmpty &&
        !value.contains('\n') &&
        value.length < 512) {
      final path = p.normalize(p.join(root.path, value));
      if (p.isWithin(root.path, path)) {
        if (File(path).existsSync()) {
          track('resource.${p.relative(path, from: root.path)}', File(path));
        }
        if (Directory(path).existsSync() &&
            !p.isWithin(path, root.path) &&
            path != root.path) {
          track(
            'resources.${p.relative(path, from: root.path)}',
            Directory(path),
          );
        }
      }
    } else if (value is List<Object?>) {
      value.forEach(resource);
    } else if (value is Values) {
      value.values.forEach(resource);
    }
  }

  for (final key in ['icon', 'splash', 'locales']) {
    resource(map[key]);
  }
  for (final key in [
    'icon',
    'iconSet',
    'iconResources',
    'adaptiveIcon',
    'splash',
    'googleServicesFile',
  ]) {
    resource(fields[key]);
  }
  final native = ios ? FusePlatform.ios : FusePlatform.android;
  for (final paths in mods.fingerprintInputs.values) {
    for (final path in paths[native]!) {
      final absolute = p.normalize(p.join(root.path, path));
      if (!p.isWithin(root.path, absolute)) {
        throw const FormatException('Plugin input outside the project.');
      }
      track(
        'plugin.$path',
        Directory(absolute).existsSync() ? Directory(absolute) : File(absolute),
      );
    }
  }
  final template = request['template'] as String?;
  if (template != null) {
    track('template', File(template));
    portable = false;
  }
  if (plugins.any((name) => name.startsWith('inline['))) {
    track('inline plugin', File(p.join(root.path, 'fuse.config.dart')));
  }
  final pluginPackages = {
    for (final name in plugins)
      if (name.startsWith('package:'))
        Uri.parse(name).pathSegments.first
      else if (packages[name] != null)
        name,
  };
  final pending = <String>[
    ...pluginPackages,
    ...objectMap(spec['dependencies'], 'dependencies').keys,
    ...objectMap(spec['dev_dependencies'], 'dev_dependencies').keys,
  ];
  final seen = <String>{};
  while (pending.isNotEmpty) {
    final name = pending.removeLast();
    if (!seen.add(name)) continue;
    final package = packages[name];
    if (package == null || package.root.scheme != 'file') continue;
    final dir = Directory.fromUri(package.root);
    if (!File(p.join(dir.path, 'pubspec.yaml')).existsSync()) continue;
    final pub = readPubspec(dir);
    pending.addAll(objectMap(pub['dependencies'], 'dependencies').keys);
    final plugin = objectMap(
      objectMap(pub['flutter'], 'flutter')['plugin'],
      'plugin',
    );
    if (pluginPackages.contains(name) ||
        objectMap(plugin['platforms'], 'platforms').containsKey(platform) ||
        plugin.containsKey(ios ? 'iosPrefix' : 'androidPackage') ||
        fuseModules.contains(name) && name != 'fuse_test') {
      inputs['package.$name'] = digest([pub['version'], plugin]);
      final source = Directory(p.join(dir.path, platform));
      if (source.existsSync()) track('native.$name', source);
      if (pluginPackages.contains(name) ||
          fuseModules.contains(name) ||
          File(p.join(dir.path, 'lib', 'fuse_plugin.dart')).existsSync()) {
        track('plugin.$name', Directory(p.join(dir.path, 'lib')));
      }
    }
  }
  for (final plugin in plugins.where(
    (n) => n.endsWith('.dart') && !n.startsWith('package:'),
  )) {
    track('plugin.${digest(plugin)}', File(p.join(root.path, plugin)));
  }
  for (final entity in <FileSystemEntity>[
    for (final unit in modules.on(native)) unit.file,
    if (ios)
      ...modules.iosEntries
    else ...[
      ...modules.androidFiles.values,
      ...modules.androidFolders,
      ...modules.androidResources,
    ],
  ]) {
    track('module.${p.relative(entity.path, from: root.path)}', entity);
  }
  final app = Directory(p.join(root.path, 'lib', 'app'));
  if (app.existsSync()) {
    for (final file
        in app
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()) {
      if (file.path.endsWith(ios ? '.swift' : '.kt')) {
        track(p.relative(file.path, from: root.path), file);
      }
    }
  }
  if (request['profile'] != null) validateFirebase(root, platform, config);
  return {'inputs': inputs, 'opaque': opaque, 'portable': portable && !opaque};
}

File managedMarker(Directory root, String platform) =>
    File(p.join(root.path, platform, '.fuse-managed'));

File referenceFile(Directory root, String platform) =>
    File(p.join(root.path, '.dart_tool', 'fuse', '$platform.json'));

Values readReference(File file) {
  if (!file.existsSync()) return {};
  try {
    return objectMap(jsonDecode(file.readAsStringSync()), 'fingerprint');
  } on FormatException {
    return {};
  }
}

void atomicJson(File file, Values value) {
  file.parent.createSync(recursive: true);
  final work = file.parent.createTempSync('.fuse-write-');
  try {
    File(p.join(work.path, 'value'))
      ..writeAsStringSync(jsonEncode(value), flush: true)
      ..renameSync(file.path);
  } finally {
    work.deleteSync(recursive: true);
  }
}

final class NativeState {
  NativeState(
    this.root,
    this.platform,
    this.strategy,
    this.inputs, {
    required this.opaque,
    required this.portable,
  });
  final Directory root;
  final String platform, strategy;
  final Values inputs;
  final bool opaque, portable;
  late final Directory dir = Directory(p.join(root.path, platform));
  late final File reference = referenceFile(root, platform);
  late final Values prior = readReference(reference);
  late final String key = digest([1, platform, strategy, inputs]);
  bool get intact =>
      dir.existsSync() &&
      !FileSystemEntity.isLinkSync(dir.path) &&
      prior['version'] == 1 &&
      prior['outputs'] != null &&
      digest(fileInventory(dir)) == prior['outputs'];
  bool get unchanged =>
      !opaque && prior['opaque'] != true && prior['key'] == key && intact;
  Values get snapshot => {
    'version': 1,
    if (opaque) 'opaque': true,
    'key': key,
    'inputs': inputs,
    'strategy': strategy,
    if (portable && strategy != 'existing') 'cacheKey': key,
  };
  void protect({required bool explicit}) {
    if (FileSystemEntity.isLinkSync(dir.path)) {
      throw FormatException('Refusing symbolic link $platform/.');
    }
    if (dir.existsSync() && !explicit && !intact) {
      throw FormatException(
        '$platform/ has manual edits or no trusted generation record. Back it up and run fuse prebuild --clean -p $platform to replace it, or use existing.',
      );
    }
  }

  void promote() => atomicJson(reference, {
    ...snapshot,
    'outputs': digest(fileInventory(dir)),
  });
  Values compare(Values? against) {
    final previous = against ?? prior;
    final old = objectMap(previous['inputs'], 'fingerprint inputs');
    final changes = <String>[
      for (final name in {...old.keys, ...inputs.keys}.toList()..sort())
        if (old[name] != inputs[name])
          '${!inputs.containsKey(name)
              ? '-'
              : !old.containsKey(name)
              ? '+'
              : '~'} $name',
      if (against == null && strategy != 'existing' && !intact)
        '~ $platform/ outputs',
    ];
    final same =
        previous['version'] == 1 &&
        previous['opaque'] != true &&
        previous['key'] == key &&
        changes.isEmpty;
    return {
      ...snapshot,
      'status':
          opaque
              ? 'indeterminate'
              : same
              ? 'unchanged'
              : 'changed',
      'action':
          strategy == 'existing'
              ? 'inspect'
              : same && !opaque
              ? 'skip'
              : 'prebuild',
      'changes': changes,
      if (opaque) 'reason': 'Untracked plugin or template inputs',
    };
  }
}

Map<String, NativeState> collectStates(
  Directory root,
  Values request,
  Values current,
) {
  final states = <String, NativeState>{};
  final variants = <String, List<Values>>{};
  for (final platform in current.keys) {
    final active = objectMap(current[platform], platform);
    final mode = active['strategy'] as String;
    final group = [
      active,
      if (mode == 'generated')
        for (final sibling in listValue(request['siblings'], 'siblings'))
          objectMap(objectMap(sibling, 'sibling')[platform], platform),
    ];
    group.sort(
      (a, b) => (a['profile'] as String? ?? '').compareTo(
        b['profile'] as String? ?? '',
      ),
    );
    final byFlavor = <String, Values>{};
    final inputs = <String, String>{};
    for (final item in group) {
      final name = item['profile'] as String? ?? '';
      final flavor = item['flavor'] as String? ?? '';
      final fields = objectMap(item['inputs'], 'native inputs');
      final other = byFlavor[flavor];
      if (other != null &&
          (other['opaque'] == true ||
              item['opaque'] == true ||
              digest(other['inputs']) != digest(fields) ||
              digest(other['flavors']) != digest(item['flavors']))) {
        throw FormatException(
          'Profiles $name and ${other['profile']} cannot share $platform $flavor. Native inputs differ or cannot be verified.',
        );
      }
      if (mode == 'generated' && group.length > 1) {
        final baseline = objectMap(group.first['inputs'], 'inputs');
        for (final field in ['registrations', 'buildProperties']) {
          if (fields[field] != baseline[field]) {
            throw FormatException(
              'Incompatible shared $field in $name and ${group.first['profile']}. Use single.',
            );
          }
        }
      }
      byFlavor[flavor] = item;
      final prefix = mode == 'generated' ? '$name.' : '';
      inputs['${prefix}selection'] = digest([
        mode,
        name,
        flavor,
        item['flavors'],
      ]);
      for (final entry in fields.entries) {
        inputs['$prefix${entry.key}'] = entry.value as String;
      }
    }
    if (mode == 'generated') variants[platform] = byFlavor.values.toList();
    states[platform] = NativeState(
      root,
      platform,
      mode,
      inputs,
      opaque: group.any((e) => e['opaque'] == true),
      portable: group.every((e) => e['portable'] == true),
    );
  }
  request['variants'] = variants;
  return states;
}

void reportFingerprints(Map<String, NativeState> states, Values request) {
  final path = request['against'] as String?;
  final previous =
      path == null
          ? null
          : objectMap(jsonDecode(File(path).readAsStringSync()), 'reference');
  final report = {
    for (final entry in states.entries)
      entry.key: entry.value.compare(
        previous == null ? null : objectMap(previous[entry.key], entry.key),
      ),
  };
  if (request['output'] case final String out) {
    final file = File(out);
    final saved = readReference(file);
    if (FileSystemEntity.isLinkSync(file.path) ||
        file.existsSync() &&
            (saved.isEmpty ||
                saved.entries.any(
                  (e) =>
                      !const {'ios', 'android'}.contains(e.key) ||
                      e.value is! Values ||
                      (e.value as Values)['version'] != 1 ||
                      (e.value as Values)['key'] is! String,
                ))) {
      throw const FormatException(
        'Refusing to replace a non-Fuse output file.',
      );
    }
    atomicJson(file, report);
  }
  if (request['json'] == true) {
    stdout.writeln(jsonEncode(report));
  } else {
    for (final item in report.entries) {
      stdout.writeln(
        '${item.key}  ${item.value['status']}  ${item.value['action']}',
      );
      if (item.value['reason'] != null) stdout.writeln(item.value['reason']);
      if (request['diff'] == true) {
        listValue(item.value['changes'], 'changes').forEach(stdout.writeln);
      }
    }
  }
  if (request['check'] == true &&
      report.values.any((v) => v['status'] != 'unchanged')) {
    exitCode = 1;
  }
}

void validateExisting(
  NativeState state,
  String flavor, [
  Iterable<String> components = const [],
]) {
  final dir = state.dir;
  final found =
      dir.existsSync() &&
      (state.platform == 'ios'
          ? dir
              .listSync(recursive: true, followLinks: false)
              .whereType<File>()
              .any((f) => p.basename(f.path) == '$flavor.xcscheme')
          : ['build.gradle.kts', 'build.gradle']
              .map((name) => File(p.join(dir.path, 'app', name)))
              .any(
                (file) =>
                    file.existsSync() &&
                    (components.isEmpty ? [flavor] : components).every(
                      (name) => RegExp(
                        '\\b${RegExp.escape(name)}\\b',
                      ).hasMatch(file.readAsStringSync()),
                    ),
              ));
  if (!found) {
    throw FormatException(
      'Could not find existing ${state.platform} variant $flavor.',
    );
  }
}
