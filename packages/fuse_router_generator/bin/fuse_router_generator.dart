import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fuse_router_generator/fuse_router_generator.dart';
import 'package:path/path.dart' as p;
import 'package:watcher/watcher.dart';
import 'package:yaml/yaml.dart';

void main(List<String> args) async {
  final watch = args.contains('--watch');
  final app = Directory('lib/app');
  if (!app.existsSync()) {
    throw StateError('Run from a Flutter package containing lib/app');
  }
  void generate() {
    try {
      final sources = <String, String>{
        for (final file
            in app
                .listSync(recursive: true, followLinks: false)
                .whereType<File>())
          if (isRouteSource(p.split(file.path).join('/')) ||
              isNativeSupportSource(p.split(file.path).join('/')))
            p.split(file.path).join('/'): file.readAsStringSync(),
      };
      final routes = NativeRoutes();
      final spec = loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
      final code = generateRoutes(
        sources,
        warning: stderr.writeln,
        native: routes,
        hasNativeDependency:
            (spec['dependencies'] as YamlMap?)?.containsKey('fuse_native') ??
            false,
      );
      final metadata = args
          .where((arg) => arg.startsWith('--native-output='))
          .firstOrNull;
      if (metadata != null) {
        File(metadata.substring('--native-output='.length))
            .writeAsStringSync(jsonEncode(routes));
      }
      final output = File('lib/routes.g.dart');
      if (!output.existsSync() || output.readAsStringSync() != code) {
        output.writeAsStringSync(code);
        stdout.writeln('Fuse Router: generated ${output.path}');
      }
    } on FormatException catch (e) {
      stderr.writeln(e.message);
      if (!watch) exitCode = 1;
    }
  }

  if (!watch) {
    generate();
    return;
  }
  final watcher = DirectoryWatcher(app.absolute.path);
  Timer? debounce;
  watcher.events.listen((_) {
    debounce?.cancel();
    debounce = Timer(const Duration(milliseconds: 120), generate);
  });
  await watcher.ready;
  generate();
}
