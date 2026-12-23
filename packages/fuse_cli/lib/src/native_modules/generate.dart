import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;

import '../config_io.dart';
import 'native_modules.dart';

/// Updates the generated code after a contract changes, without recreating the
/// native projects.
void generateNativeModules(Directory root, PackageConfig packages) {
  final config = readStaticConfig(root);
  final modules = discoverNativeModules(
    root,
    packages,
    platforms: config.platforms,
  );
  modules.warnings.forEach(stderr.writeln);
  for (final file in writeDartModules(modules)) {
    stdout.writeln('Generated ${p.relative(file.path, from: root.path)}');
  }
  for (final platform in FusePlatform.values) {
    final native = Directory(p.join(root.path, platform.name));
    if (!native.existsSync()) continue;
    final outdated = outdatedNativeFiles(native, platform, modules);
    if (outdated.isNotEmpty) {
      stdout.writeln(
        'Run fuse prebuild --platform ${platform.name}. '
        '${platform.name}/ is out of date with ${outdated.join(', ')}.',
      );
    } else if (platform == FusePlatform.ios) {
      writeIosModules(native, modules);
    } else {
      writeAndroidModules(native, modules);
    }
  }
  stdout.writeln(
    modules.units.isEmpty
        ? 'Found no *.native.dart contracts.'
        : 'Native modules: ${describeNativeModules(modules)}.',
  );
}
