import 'dart:io';

import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;

import 'config_io.dart';

/// The version of this package. Keep it equal to the one in pubspec.yaml.
const fuseVersion = '0.1.1';

/// The packages released with Fuse.
const _modules = ['fuse_plugin_sdk', 'fuse_native', 'fuse_widgets'];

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
  for (final name in _modules) {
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

String _series(String version) => version.split('.').take(2).join('.');
