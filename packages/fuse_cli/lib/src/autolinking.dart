import 'dart:collection';
import 'dart:io';

import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;

import 'config_io.dart';

/// Discovers native Pub dependencies that explicitly publish the Fuse entry
/// point. Walks the app graph so sibling workspace packages stay out.
Map<String, List<String>> discoverNativePlugins(
  Directory root,
  PackageConfig packages,
) {
  final app = readPubspec(root);
  Iterable<String> dependencies(Map<String, Object?> spec) =>
      objectMap(spec['dependencies'], 'dependencies').keys;
  final queue = Queue<String>.of([
    ...dependencies(app),
    ...objectMap(app['dev_dependencies'], 'dev_dependencies').keys,
  ]);
  final seen = <String>{};
  final discovered = <String, List<String>>{};
  while (queue.isNotEmpty) {
    final name = queue.removeFirst();
    if (!seen.add(name)) continue;
    final package = packages[name];
    if (package == null || package.root.scheme != 'file') continue;
    final specFile = File.fromUri(package.root.resolve('pubspec.yaml'));
    if (!specFile.existsSync()) continue;
    final spec = readPubspec(specFile.parent);
    queue.addAll(dependencies(spec));
    final flutter = objectMap(spec['flutter'], 'flutter');
    final plugin = objectMap(flutter['plugin'], 'flutter.plugin');
    final platforms = objectMap(
      plugin['platforms'],
      'flutter.plugin.platforms',
    );
    final supported = [
      for (final platform in ['android', 'ios'])
        if (platforms.containsKey(platform) ||
            plugin.containsKey(
              platform == 'android' ? 'androidPackage' : 'iosPrefix',
            ))
          platform,
    ];
    if (supported.isNotEmpty &&
        File(
          p.join(package.packageUriRoot.toFilePath(), 'fuse_plugin.dart'),
        ).existsSync()) {
      discovered[name] = supported;
    }
  }
  return Map.fromEntries(
    discovered.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
  );
}
