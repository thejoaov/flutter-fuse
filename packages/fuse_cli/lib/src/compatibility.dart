import 'dart:io';

import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;

import 'config_io.dart';

/// The version of this package. Keep it equal to the one in pubspec.yaml.
const fuseVersion = '0.2.4';

/// The packages released with Fuse.
const fuseModules = [
  'fuse_cli',
  'fuse_test',
  'fuse_live_activities',
  'fuse_plugin_sdk',
  'fuse_native',
  'fuse_widgets',
  'fuse_router',
  'fuse_router_generator',
  'fuse_router_builder',
];

/// Describes the Fuse packages of an app that were not made for this version.
///
/// A minor release of Fuse defines the set of packages that work together.
/// Patches of the same minor can be mixed. Other minors may work, so this only
/// reports them.
List<String> incompatibleModules(
  PackageConfig packages, {
  String cli = fuseVersion,
}) {
  final series = _series(cli);
  final problems = <String>[];
  for (final name in fuseModules) {
    final package = packages[name];
    if (package == null || package.root.scheme != 'file') continue;
    final directory = Directory.fromUri(package.root);
    if (!File(p.join(directory.path, 'pubspec.yaml')).existsSync()) continue;
    final version = readPubspec(directory)['version'];
    if (version is! String || _series(version) == series) continue;
    problems.add(
      '$name $version is not from Fuse $series, so it may not work with '
      'fuse_cli $cli. Expected $name ^$series.0.',
    );
  }
  return problems;
}

/// Checks that the app has a `fuse_native` that can run modules on the web.
void checkWebRuntime(PackageConfig packages) {
  final package = packages['fuse_native'];
  if (package == null || package.root.scheme != 'file') return;
  final version = readPubspec(Directory.fromUri(package.root))['version'];
  if (!RegExp(r'^0\.([01]\.|2\.0(?!\d))').hasMatch('$version')) return;
  throw FormatException(
    'Native modules on the web need fuse_native 0.2.1. The app has $version. '
    'Set fuse_native: ^0.2.1 in pubspec.yaml and run flutter pub get.',
  );
}

String _series(String version) => version.split('.').take(2).join('.');

bool supportsSdk(String? version, int major, int minor) {
  final match = RegExp(r'^(\d+)\.(\d+)').firstMatch(version ?? '');
  return match != null &&
      (int.parse(match[1]!) > major ||
          int.parse(match[1]!) == major && int.parse(match[2]!) >= minor);
}

List<String> sdkIssues(Iterable<String> names, Map<String, Object?> report) {
  final modern =
      names
          .where(
            (name) =>
                name == 'fuse_test' ||
                name == 'fuse_router' ||
                name == 'fuse_router_builder' ||
                name == 'fuse_router_generator',
          )
          .toSet();
  final minor = modern.isEmpty ? 29 : 47;
  final dart = modern.isEmpty ? 7 : 13;
  if (report['flutter'] == null ||
      supportsSdk(report['flutter'] as String?, 3, minor) &&
          supportsSdk(report['dart'] as String?, 3, dart)) {
    return [];
  }
  final packages = modern.isEmpty ? 'Fuse' : modern.join(', ');
  return ['$packages requires Flutter 3.$minor and Dart 3.$dart or newer.'];
}
