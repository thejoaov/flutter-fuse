import 'dart:io';
import 'dart:convert';

import 'package:package_config/package_config.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'compatibility.dart';
import 'config_io.dart';
import 'runner.dart';
import 'template.dart';

const _tools = {
  'fuse_cli',
  'fuse_test',
  'fuse_router_generator',
  'fuse_router_builder',
  'build_runner',
};

Map<String, Object?> dependencies(Map<String, Object?> spec) => {
  ...objectMap(spec['dependencies'], 'dependencies'),
  ...objectMap(spec['dev_dependencies'], 'dev_dependencies'),
};

Set<String> _companions(Set<String> names) {
  if (!names.contains('fuse_router')) return {};
  return names.contains('build_runner') || names.contains('fuse_router_builder')
      ? {'build_runner', 'fuse_router_builder'}
      : {'fuse_router_generator'};
}

List<String> dependencyIssues(
  Map<String, Object?> spec,
  PackageConfig? packages,
) {
  final names = dependencies(spec).keys.toSet();
  final missing = {..._companions(names), 'fuse_cli'}.difference(names);
  return [
    for (final name in missing) 'Missing dev dependency $name.',
    if (packages == null)
      'Pub resolution missing. Run flutter pub get in the app.'
    else ...[
      for (final name in names.where(fuseModules.contains))
        if (packages[name] == null) 'Unresolved $name. Run flutter pub get.',
      ...incompatibleModules(
        packages,
      ).where((issue) => names.contains(issue.split(' ').first)),
    ],
  ];
}

Future<int> installPackages(
  Directory root,
  List<String> requested, {
  required bool check,
  required bool fix,
  required bool dev,
}) async {
  if ((check && fix) ||
      ((check || fix) && (requested.isNotEmpty || dev)) ||
      (!check && !fix && requested.isEmpty)) {
    throw const FormatException(
      'Use fuse install [--dev] <packages>, --check or --fix.',
    );
  }
  final spec = readPubspec(root);
  final deps = dependencies(spec);
  final uri = projectPackageUri(root);
  final packages = uri == null ? null : await loadPackageConfigUri(uri);
  final issues = dependencyIssues(spec, packages);
  final flutter = await selectFlutterExecutable(root);
  final sdk = await Process.run(
    flutter,
    ['--version', '--machine'],
    workingDirectory: root.path,
    runInShell: Platform.isWindows,
  );
  if (sdk.exitCode != 0) {
    throw const FormatException('Cannot determine Flutter version.');
  }
  final version = objectMap(
    jsonDecode(sdk.stdout.toString()),
    'Flutter version',
  );
  final requirements = sdkIssues(
    [...deps.keys, for (final item in requested) item.split(':').first],
    {'flutter': version['frameworkVersion'], 'dart': version['dartSdkVersion']},
  );
  if (requirements.isNotEmpty) {
    requirements.forEach(stderr.writeln);
    return 1;
  }
  if (check) {
    issues.forEach(stderr.writeln);
    if (issues.isEmpty) stdout.writeln('Fuse dependencies are compatible.');
    return issues.isEmpty ? 0 : 1;
  }
  final overrides = objectMap(
    spec['dependency_overrides'],
    'dependency_overrides',
  );
  final local = File(p.join(root.path, 'pubspec_overrides.yaml'));
  if (local.existsSync()) {
    final yaml = objectMap(
      loadYaml(local.readAsStringSync()),
      'pubspec_overrides',
    );
    overrides.addAll(
      objectMap(yaml['dependency_overrides'], 'dependency_overrides'),
    );
  }
  final additions = <String>[];
  final names = deps.keys.toSet();
  final devDeps = objectMap(spec['dev_dependencies'], 'dev_dependencies');
  for (final item in requested) {
    final name = item.split(':').first;
    if (!RegExp(r'^[a-zA-Z_][a-zA-Z_0-9]*$').hasMatch(name)) {
      throw FormatException('Invalid package name: $name');
    }
    names.add(name);
  }
  final series = fuseVersion.split('.').take(2).join('.');
  for (final item in {
    ...requested,
    ..._companions(names),
    if (fix) ...['fuse_cli', ...names.where(fuseModules.contains)],
  }) {
    final name = item.split(':').first;
    final constraint = deps[name];
    if (deps.containsKey(name) && overrides.containsKey(name)) {
      stderr.writeln('Keeping override for $name.');
      continue;
    }
    if (deps.containsKey(name)) {
      if (!fix ||
          constraint is! String ||
          !constraint.startsWith('^') ||
          !issues.any((issue) => issue.startsWith('$name '))) {
        continue;
      }
    }
    final development =
        devDeps.containsKey(name) ||
        (!deps.containsKey(name) && (_tools.contains(name) || dev));
    final version =
        item.contains(':') || !fuseModules.contains(name)
            ? ''
            : name == 'fuse_cli'
            ? ':^$fuseVersion'
            : ':^$series.0';
    additions.add('${development ? 'dev:' : ''}$item$version');
  }
  if (additions.isNotEmpty || fix && issues.isNotEmpty) {
    final child = await Process.start(
      flutter,
      [
        'pub',
        if (additions.isNotEmpty) ...['add', ...additions] else 'get',
      ],
      workingDirectory: root.path,
      mode: ProcessStartMode.inheritStdio,
      runInShell: Platform.isWindows,
    );
    final status = await child.exitCode;
    if (status != 0) return status;
  }
  if (names.contains('fuse_widgets') ||
      names.contains('fuse_live_activities')) {
    stderr.writeln(
      'Fuse discovers native plugins automatically. Configure widget sources and a shared App Group when needed.',
    );
  }
  if (fix) {
    return installPackages(root, [], check: true, fix: false, dev: false);
  }
  return 0;
}
