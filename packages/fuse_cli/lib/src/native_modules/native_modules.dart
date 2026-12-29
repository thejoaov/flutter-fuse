import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:package_config/package_config.dart';
import '../config_io.dart';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;

import '../ios_project.dart';
import 'dart_writer.dart';
import 'discovery.dart';
import 'kotlin_writer.dart';
import 'swift_writer.dart';

export 'discovery.dart' show NativeModuleSet, discoverNativeModules;

part 'sync.dart';
part 'swift_sources.dart';

const _owner = 'fuse_native';
const _swiftFile = 'FuseModules/FuseModules.swift';

/// Compose as the generated host and most views need it. The app can declare
/// other versions in its own build.gradle.
const _composeBom = 'androidx.compose:compose-bom:2025.12.00';
const _composeLibraries = [
  'androidx.compose.ui:ui',
  'androidx.compose.foundation:foundation',
  'androidx.compose.material3:material3',
];

/// Writes the `*.g.dart` file of every contract. Returns the ones that changed.
List<File> writeDartModules(NativeModuleSet modules) {
  final byFile = <String, List<NativeUnit>>{};
  for (final unit in modules.units) {
    (byFile[unit.file.path] ??= []).add(unit);
  }
  return [
    for (final units in byFile.values)
      if (_write(units.first.generated, dartLibrary(units)))
        units.first.generated,
  ];
}

/// Registers the mods that compile the modules into the native projects.
///
/// Runs even without modules, to remove what an earlier prebuild added.
void addNativeModuleMods(ModRegistry mods, NativeModuleSet modules) {
  mods.withIosSources(_owner, (_) => _iosSources(modules), group: 'Modules');
  mods.withFinalizedMod(
    FusePlatform.ios,
    (context) => writeIosModules(context.platformRoot, modules),
  );
  mods.withAppBuildGradle(
    (gradle, context) => attachAndroidSources(
      gradle,
      _androidSources(modules),
      owner: _owner,
      root: modules.root,
      native: context.platformRoot,
    ),
  );
  mods.withFinalizedMod(
    FusePlatform.android,
    (context) => writeAndroidModules(context.platformRoot, modules),
  );
}

IosSources _iosSources(NativeModuleSet modules) {
  if (modules.on(FusePlatform.ios).isEmpty) return IosSources();
  final sources = IosSources.collect(
    modules.root,
    modules.iosEntries,
    owner: _owner,
  );
  return IosSources(
    compiled: [_swiftFile, ...sources.compiled],
    resources: sources.resources,
  );
}

List<AndroidSources> _androidSources(NativeModuleSet modules) {
  final units = modules.on(FusePlatform.android);
  if (units.isEmpty) return const [];
  final compose = units.any((unit) => unit.contract.isView);
  return [
    AndroidSources(
      folders: modules.androidFolders,
      compose: compose,
      platforms: [if (compose) _composeBom],
      dependencies: [if (compose) ..._composeLibraries],
    ),
    for (final MapEntry(key: scope, value: file)
        in modules.androidFiles.entries)
      AndroidSources(scope: scope, files: [file]),
    for (final resources in modules.androidResources)
      AndroidSources(resources: resources),
  ];
}

/// Writes the generated Swift code. Returns whether it changed.
bool writeIosModules(Directory native, NativeModuleSet modules) {
  final file = File(p.join(native.path, _swiftFile));
  final units = modules.on(FusePlatform.ios);
  if (units.isNotEmpty) return _write(file, swiftModules(units));
  if (!file.parent.existsSync()) return false;
  file.parent.deleteSync(recursive: true);
  return true;
}

/// Writes the generated Kotlin code and links the Kotlin files of the app.
void writeAndroidModules(Directory native, NativeModuleSet modules) {
  linkAndroidSources(
    _androidSources(modules),
    owner: _owner,
    root: modules.root,
    native: native,
  );
  final units = modules.on(FusePlatform.android);
  if (units.isEmpty) return;
  final folder = p.join(
    native.path,
    'app',
    'src',
    'main',
    'kotlin',
    _owner,
    'generated',
  );
  void write(String name, String content) =>
      _write(File(p.join(folder, '$name.kt')), content);
  for (final unit in units) {
    write('${unit.contract.spec}.g', kotlinContract(unit));
  }
  write('FuseModules', kotlinModules(units));
  if (units.any((unit) => unit.contract.isView)) {
    write('ComposePlatformView', composeHost);
  }
}

/// The files that differ between [modules] and the native project at [native].
///
/// The code Fuse generates can change on its own, but Xcode and Gradle have to
/// know about Swift and Kotlin files that come and go.
List<String> outdatedNativeFiles(
  Directory native,
  FusePlatform platform,
  NativeModuleSet modules,
) {
  if (platform == FusePlatform.ios) {
    final file = IosProject.findProject(native);
    if (file == null) return const [];
    final xcode = XcodeEditor(
      Pbxproj.parse(file.readAsStringSync(), path: file.path),
      owner: _owner,
    );
    final current = {
      for (final object in xcode.objects)
        if (object.uuid.startsWith(xcode.idPrefix))
          if (XcodeEditor.value(object, 'path') case final path?) path,
    };
    final sources = _iosSources(modules);
    final expected = {...sources.compiled, ...sources.resources};
    return [
      for (final path in expected.union(current))
        if (!expected.contains(path) || !current.contains(path))
          p.posix.basename(path),
    ];
  }
  final gradle =
      [
        for (final name in ['build.gradle.kts', 'build.gradle'])
          File(p.join(native.path, 'app', name)),
      ].where((file) => file.existsSync()).firstOrNull;
  if (gradle == null) return const [];
  final source = gradle.readAsStringSync();
  final updated = attachAndroidSources(
    source,
    _androidSources(modules),
    owner: _owner,
    root: modules.root,
    native: native,
  );
  return [
    if (updated.trimRight() != source.trimRight()) p.basename(gradle.path),
  ];
}

/// Leaves files with the same content alone, so builds stay incremental.
bool _write(File file, String content) {
  if (file.existsSync() && file.readAsStringSync() == content) return false;
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
  return true;
}

/// Describes [modules] for the console, such as `Battery (iOS, Android)`.
String describeNativeModules(NativeModuleSet modules) => modules.units
    .map(
      (NativeUnit unit) =>
          '${unit.name} (${[if (unit.ios != null) 'iOS', if (unit.android != null) 'Android', if (unit.web != null) 'web'].join(', ')})',
    )
    .join(', ');
