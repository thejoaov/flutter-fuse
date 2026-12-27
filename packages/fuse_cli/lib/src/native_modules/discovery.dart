import 'dart:collection';
import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;

import '../compatibility.dart';
import '../config_io.dart';
import 'contract.dart';

/// A contract with the native files that implement it.
final class NativeUnit {
  const NativeUnit({
    required this.contract,
    required this.file,
    this.ios,
    this.android,
    this.web,
  });

  final NativeContract contract;

  /// The `*.native.dart` file.
  final File file;

  /// The Swift file named after the contract.
  final File? ios;

  /// The Kotlin file named after the contract.
  final File? android;

  /// The Dart file with the web implementation, `battery.web.dart` for
  /// `battery.native.dart`. Contracts of one file share it.
  final File? web;

  String get name => contract.name;

  /// `battery.g.dart` for `battery.native.dart`.
  File get generated => File('${_stem(file)}.g.dart');

  File? source(FusePlatform platform) =>
      platform == FusePlatform.ios ? ios : android;
}

String _stem(File file) => file.path.substring(
  0,
  file.path.length - NativeModuleSet.contractSuffix.length,
);

/// Every native module and view of an app.
final class NativeModuleSet {
  const NativeModuleSet._(
    this.root,
    this.units,
    this.iosEntries,
    this.androidFiles,
    this.androidFolders,
    this.androidResources,
    this.warnings,
  );

  static const contractSuffix = '.native.dart';

  final Directory root;
  final List<NativeUnit> units;

  /// The files and folders to compile into the iOS application.
  final List<FileSystemEntity> iosEntries;

  /// Kotlin files that live next to their contract.
  final Map<String, File> androidFiles;

  /// The `android` folders of local modules.
  final List<Directory> androidFolders;
  final List<Directory> androidResources;

  /// Problems that do not stop the app from building.
  final List<String> warnings;

  Iterable<NativeUnit> on(FusePlatform platform) =>
      units.where((unit) => unit.source(platform) != null);
}

/// Finds the contracts of the app and of its local packages.
///
/// A contract in the app has its Swift and Kotlin files next to it. A package
/// can have them in its `ios` and `android` folders instead. The web
/// implementation is Dart code, so it is always next to the contract.
NativeModuleSet discoverNativeModules(
  Directory root,
  PackageConfig packages, {
  Iterable<FusePlatform> platforms = FusePlatform.values,
}) {
  final units = <NativeUnit>[];
  final ios = <FileSystemEntity>[];
  final androidFiles = <String, File>{};
  final androidFolders = <Directory>[];
  final androidResources = <Directory>[];
  final warnings = <String>[];
  final found = <String, String>{};

  void add(Directory package, {required bool isApp}) {
    final contracts = _contracts(Directory(p.join(package.path, 'lib')));
    if (contracts.isEmpty) return;
    if (isApp) _checkDependency(package);
    final iosFolder = Directory(p.join(package.path, 'ios'));
    final androidFolder = Directory(p.join(package.path, 'android'));
    var usesIos = false;
    var usesAndroid = false;

    for (final file in contracts) {
      final label = p.relative(file.path, from: root.path);
      final parsed = parseContracts(file.readAsStringSync(), path: label);
      final web = File('${_stem(file)}.web.dart');
      final libDir = p.join(package.path, 'lib');
      final packageName = readPubspec(package)['name'];
      final contractUri = Uri.file(p.normalize(file.path));
      final webUri = Uri.file(p.normalize(web.path));

      File? resolveDartUri(String raw, Uri base) {
        final uri = Uri.tryParse(raw);
        if (uri == null) return null;
        final Uri? resolved;
        if (uri.scheme == 'package') {
          if (packages.resolve(uri) case final target?) {
            resolved = target;
          } else if (packageName is String &&
              uri.pathSegments.isNotEmpty &&
              uri.pathSegments.first == packageName) {
            resolved = Uri.file(
              p.normalize(p.joinAll([libDir, ...uri.pathSegments.skip(1)])),
            );
          } else {
            return null;
          }
        } else {
          resolved = base.resolveUri(uri);
        }
        if (resolved.scheme != 'file') return null;
        return File(p.normalize(resolved.toFilePath()));
      }

      bool isContractImport(String uri) {
        final target = resolveDartUri(uri, webUri);
        if (target == null) return false;
        return p.equals(target.path, p.normalize(contractUri.toFilePath()));
      }

      ({String content, Uri uri})? readPart(String uri, Uri base) {
        final part = resolveDartUri(uri, base);
        if (part == null || !part.existsSync()) return null;
        return (content: part.readAsStringSync(), uri: Uri.file(part.path));
      }

      final webClasses =
          web.existsSync()
              ? webImplementations(
                web.readAsStringSync(),
                parsed,
                isContractImport: isContractImport,
                readPart: readPart,
                sourceUri: webUri,
                contractUri: contractUri,
              )
              : null;
      for (final contract in parsed) {
        final name = contract.name;
        if (found[name] case final other?) {
          throw FormatException(
            '$label: ${contract.spec} is also in $other. Rename one of them.',
          );
        }
        found[name] = label;

        File? locate(String extension, Directory folder) {
          final inline = File(p.join(file.parent.path, '$name$extension'));
          if (inline.existsSync()) return inline;
          if (isApp || !folder.existsSync()) return null;
          final matches = [
            for (final entry in folder.listSync(recursive: true))
              if (entry is File && p.basename(entry.path) == '$name$extension')
                entry,
          ];
          if (matches.length > 1) {
            throw FormatException(
              '$label: Found more than one $name$extension in '
              '${p.relative(folder.path, from: root.path)}.',
            );
          }
          return matches.firstOrNull;
        }

        final swift = locate('.swift', iosFolder);
        final kotlin = locate('.kt', androidFolder);
        final onWeb = webClasses?.contains(name) ?? false;
        if (swift == null && kotlin == null && !onWeb) {
          if (webClasses != null) {
            final expected =
                contract.isView
                    ? 'extends StatelessWidget" (or StatefulWidget) with a '
                        'matching unnamed constructor'
                    : 'implements ${contract.spec}" with an unnamed '
                        'constructor callable without arguments';
            throw FormatException(
              '${p.relative(web.path, from: root.path)} must declare "class '
              '$name $expected.',
            );
          }
          throw FormatException(
            '$label: ${contract.spec} has no native code. Add $name.swift '
            'and $name.kt '
            '${isApp ? 'next to it' : 'to ios/ and android/ of its package'}, '
            'or ${p.basename(web.path)} next to it for the web.',
          );
        }
        // Never an error: the file can be older than the web support of Fuse.
        if (!onWeb && webClasses != null) {
          final expected =
              contract.isView
                  ? 'extending StatelessWidget or StatefulWidget with a matching unnamed constructor'
                  : 'implementing ${contract.spec} with an unnamed zero-argument constructor';
          warnings.add(
            '${p.basename(web.path)} has no class $name $expected, so $name '
            'throws an UnsupportedError on the web.',
          );
        }
        for (final (platform, source, extension) in [
          (FusePlatform.ios, swift, 'swift'),
          (FusePlatform.android, kotlin, 'kt'),
        ]) {
          if (source == null) {
            if (platforms.contains(platform)) {
              warnings.add(
                '$name.$extension is missing, so $name throws an '
                'UnsupportedError on ${platform.name}.',
              );
            }
            continue;
          }
          _checkDeclaration(
            source,
            contract,
            p.relative(source.path, from: root.path),
          );
        }
        units.add(
          NativeUnit(
            contract: contract,
            file: file,
            ios: swift,
            android: kotlin,
            web: onWeb ? web : null,
          ),
        );
        if (swift != null) {
          if (p.isWithin(iosFolder.path, swift.path)) {
            usesIos = true;
          } else {
            ios.add(swift);
          }
        }
        if (kotlin != null) {
          if (p.isWithin(androidFolder.path, kotlin.path)) {
            usesAndroid = true;
          } else {
            androidFiles[name] = kotlin;
          }
        }
      }
    }
    if (usesIos) ios.add(iosFolder);
    if (usesAndroid) {
      androidFolders.add(androidFolder);
      final resources = Directory(p.join(androidFolder.path, 'res'));
      if (resources.existsSync()) androidResources.add(resources);
    }
  }

  add(root, isApp: true);
  final local = _localPackages(root, packages);
  for (final package in local) {
    add(package, isApp: false);
  }
  warnings.addAll(_unlinkedModules(root, local));
  if (units.any((unit) => unit.web != null)) checkWebRuntime(packages);
  units.sort((a, b) => a.name.compareTo(b.name));
  return NativeModuleSet._(
    root,
    units,
    ios,
    androidFiles,
    androidFolders,
    androidResources,
    warnings,
  );
}

List<File> _contracts(Directory lib) {
  if (!lib.existsSync()) return const [];
  return [
    for (final entry in lib.listSync(recursive: true, followLinks: false))
      if (entry is File &&
          entry.path.endsWith(NativeModuleSet.contractSuffix) &&
          entry.readAsStringSync().contains('package:fuse_native/'))
        entry,
  ]..sort((a, b) => a.path.compareTo(b.path));
}

/// Packages the app depends on by path that use fuse_native. Flutter builds the
/// native code of plugins itself, so they are left out.
List<Directory> _localPackages(Directory root, PackageConfig packages) {
  final queue = Queue.of(
    objectMap(readPubspec(root)['dependencies'], 'dependencies').keys,
  );
  final seen = <String>{};
  final local = <Directory>[];
  while (queue.isNotEmpty) {
    final package = packages[queue.removeFirst()];
    if (package == null ||
        !seen.add(package.name) ||
        package.root.scheme != 'file' ||
        _isCached(package.root.toFilePath())) {
      continue;
    }
    final directory = Directory(p.normalize(package.root.toFilePath()));
    if (!File(p.join(directory.path, 'pubspec.yaml')).existsSync()) continue;
    final spec = readPubspec(directory);
    final dependencies =
        objectMap(spec['dependencies'], 'dependencies').keys.toSet();
    queue.addAll(dependencies);
    final flutter = objectMap(spec['flutter'], 'flutter');
    if (dependencies.contains('fuse_native') &&
        !flutter.containsKey('plugin')) {
      local.add(directory);
    }
  }
  return local..sort((a, b) => a.path.compareTo(b.path));
}

/// Whether Pub downloaded the package, so Fuse must not write to it.
bool _isCached(String path) {
  final environment = Platform.environment;
  final home = environment['HOME'];
  final appData = environment['LOCALAPPDATA'];
  return [
    environment['PUB_CACHE'],
    if (home != null) p.join(home, '.pub-cache'),
    if (appData != null) p.join(appData, 'Pub', 'Cache'),
  ].nonNulls.any((cache) => p.isWithin(cache, path));
}

/// Folders of `modules/` that the app cannot import yet.
Iterable<String> _unlinkedModules(Directory root, List<Directory> local) sync* {
  final folder = Directory(p.join(root.path, 'modules'));
  if (!folder.existsSync()) return;
  final linked = {for (final package in local) _resolved(package)};
  for (final module in folder.listSync().whereType<Directory>()) {
    if (!File(p.join(module.path, 'pubspec.yaml')).existsSync() ||
        linked.contains(_resolved(module)) ||
        _contracts(Directory(p.join(module.path, 'lib'))).isEmpty) {
      continue;
    }
    final name = readPubspec(module)['name'];
    yield 'modules/${p.basename(module.path)} is not in the app. Run '
        'flutter pub add "$name:{path: modules/${p.basename(module.path)}}", '
        'and add fuse_native to its dependencies.';
  }
}

String _resolved(Directory directory) => directory.resolveSymbolicLinksSync();

/// Flutter leaves the native code of dev dependencies out of release builds.
void _checkDependency(Directory root) {
  final dependencies = objectMap(
    readPubspec(root)['dependencies'],
    'dependencies',
  );
  if (!dependencies.containsKey('fuse_native')) {
    throw const FormatException(
      'Native modules need fuse_native at run time. Run flutter pub add fuse_native.',
    );
  }
}

/// Explains a missing class before Xcode or Gradle point at generated code.
void _checkDeclaration(File source, NativeContract contract, String label) {
  final swift = p.extension(source.path) == '.swift';
  final name = contract.name;
  final (pattern, expected) = switch ((swift, contract.isView)) {
    (true, true) => ('struct\\s+$name\\b', 'struct $name: View'),
    (true, false) => (
      '(class|struct|actor)\\s+$name\\b',
      'class $name: ${contract.spec}',
    ),
    (false, true) => (
      'fun\\s+$name\\s*\\(',
      '@Composable fun $name(props: ${name}Props)',
    ),
    (false, false) => ('class\\s+$name\\b', 'class $name : ${contract.spec}'),
  };
  if (!RegExp(pattern).hasMatch(source.readAsStringSync())) {
    throw FormatException('$label must declare "$expected".');
  }
}
