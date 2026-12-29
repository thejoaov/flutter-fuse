import 'package:build/build.dart';
import 'package:fuse_router_generator/fuse_router_generator.dart';
import 'package:glob/glob.dart';
import 'package:yaml/yaml.dart';

Builder routesBuilder(BuilderOptions options) => _RoutesBuilder();

class _RoutesBuilder implements Builder {
  @override
  Map<String, List<String>> get buildExtensions => const {
    r'$lib$': ['routes.g.dart'],
  };
  @override
  Future<void> build(BuildStep step) async {
    final sources = <String, String>{};
    await for (final id in step.findAssets(Glob('lib/app/**'))) {
      if (isRouteSource(id.path) || isNativeSupportSource(id.path)) {
        sources[id.path] = await step.readAsString(id);
      }
    }
    final spec = loadYaml(
      await step.readAsString(AssetId(step.inputId.package, 'pubspec.yaml')),
    ) as YamlMap;
    await step.writeAsString(
      step.allowedOutputs.single,
      generateRoutes(
        sources,
        warning: log.warning,
        hasNativeDependency:
            (spec['dependencies'] as YamlMap?)?.containsKey('fuse_native') ??
            false,
      ),
    );
  }
}
