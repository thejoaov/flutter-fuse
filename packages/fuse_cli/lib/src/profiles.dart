import 'dart:convert';
import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;

import 'config_io.dart';
import 'project_env.dart';

typedef Values = Map<String, Object?>;

// The launcher needs only the catalog. Never call the legacy callback before dotenv.
void writeCatalog(Function configure, String path) {
  final project = configure is FuseProject Function() ? configure() : null;
  File(path).writeAsStringSync(
    jsonEncode({
      if (project != null) ...{
        'profiles': project.profiles,
        if (project.androidStrategy != null ||
            project.flavorDimensions.isNotEmpty)
          'android': {
            if (project.androidStrategy != null)
              'strategy': project.androidStrategy,
            if (project.flavorDimensions.isNotEmpty)
              'flavorDimensions': project.flavorDimensions,
          },
        if (project.iosStrategy != null)
          'ios': {'strategy': project.iosStrategy},
      },
    }),
  );
}

Values mergeValues(Values base, Values overrides) {
  final merged = {...base};
  for (final entry in overrides.entries) {
    final value = entry.value;
    if (value == null ||
        value is Values && value.length == 1 && value[r'$remove'] == true) {
      merged.remove(entry.key);
    } else if (value is Values) {
      final old = merged[entry.key];
      merged[entry.key] = mergeValues(old is Values ? old : {}, value);
    } else {
      merged[entry.key] = value;
    }
  }
  return merged;
}

final _safeName = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]*$');

final class ProfileCatalog {
  ProfileCatalog(Values source, [Values dart = const {}]) {
    final profiles = objectMap(source['profiles'], 'profiles');
    for (final entry in objectMap(dart['profiles'], 'profiles').entries) {
      if (profiles.containsKey(entry.key)) {
        throw FormatException('Duplicate profile ${entry.key}.');
      }
      profiles[entry.key] = entry.value;
    }
    base = mergeValues(
      {...source}..remove('profiles'),
      {...dart}..remove('profiles'),
    );
    final resolving = <String>{};
    List<Values> chain(String name) {
      if (chains.containsKey(name)) return chains[name]!;
      if (!profiles.containsKey(name)) {
        throw FormatException('Unknown parent profile $name.');
      }
      if (!_safeName.hasMatch(name) || !resolving.add(name)) {
        throw FormatException('Invalid name or cyclic profile: $name.');
      }
      final values = objectMap(profiles[name], 'profiles.$name');
      for (final platform in ['android', 'ios']) {
        final settings = objectMap(values[platform], platform);
        if (settings.containsKey('strategy') ||
            settings.containsKey('flavorDimensions')) {
          throw FormatException(
            'Set $platform.strategy and flavorDimensions on the project, not $name.',
          );
        }
      }
      final parent = stringValue(values.remove('extends'), 'extends');
      if (boolValue(values.remove('abstract'), 'abstract') != true) {
        names.add(name);
      }
      final result = [if (parent != null) ...chain(parent), values];
      resolving.remove(name);
      return chains[name] = result;
    }

    for (final name in profiles.keys) {
      chain(name);
    }
    if (profiles.isNotEmpty && names.isEmpty) {
      throw const FormatException('At least one concrete profile is required.');
    }
    for (final platform in ['android', 'ios']) {
      final strategy =
          objectMap(base[platform], platform)['strategy'] ?? 'single';
      if (!const {'single', 'existing', 'generated'}.contains(strategy)) {
        throw FormatException('Invalid $platform.strategy.');
      }
      if (strategy != 'single' && names.isEmpty) {
        throw FormatException('$strategy requires concrete profiles.');
      }
    }
  }
  late final Values base;
  final names = <String>{};
  final chains = <String, List<Values>>{};

  static Future<ProfileCatalog> load(
    Directory root,
    String dart,
    Uri uri,
  ) async {
    final file = File(p.join(root.path, 'fuse.config.dart'));
    final source = staticMap(root);
    if (!file.existsSync()) return ProfileCatalog(source);
    final tmp = Directory.systemTemp.createTempSync('fuse-catalog-');
    try {
      final result = File(p.join(tmp.path, 'profiles.json'));
      final script = File(p.join(tmp.path, 'catalog.dart'))..writeAsStringSync(
        "import 'package:fuse_cli/src/profiles.dart';\n"
        "import '${file.absolute.uri.toString().replaceAll(r'$', '%24').replaceAll("'", "%27")}' as app;\n"
        "void main(List<String> args) => writeCatalog(app.configure, args.single);",
      );
      final child = await Process.run(dart, [
        '--packages=${uri.toFilePath()}',
        script.path,
        result.path,
      ], workingDirectory: root.path);
      if (child.exitCode != 0) {
        throw FormatException('Cannot read fuse.config.dart: ${child.stderr}');
      }
      return ProfileCatalog(
        source,
        objectMap(jsonDecode(result.readAsStringSync()), 'catalog'),
      );
    } finally {
      tmp.deleteSync(recursive: true);
    }
  }

  Selection select(
    String? requested, {
    bool build = false,
    Map<String, String>? inherited,
  }) {
    final process = inherited ?? Platform.environment;
    final defaultName = build ? 'production' : 'development';
    final name =
        requested ??
        process['FUSE_PROFILE'] ??
        (chains.isEmpty ? null : defaultName);
    if (name != null && !names.contains(name)) {
      throw FormatException(
        'Select a concrete profile (${names.join(', ')}). Invalid selection: $name.',
      );
    }
    final layers = chains[name] ?? const <Values>[];
    final profile = layers.fold<Values>({}, mergeValues);
    final environment =
        stringValue(profile['environment'], 'environment') ??
        name ??
        process['FUSE_ENV'] ??
        defaultName;
    if (!_safeName.hasMatch(environment)) {
      throw const FormatException('Invalid environment name.');
    }
    if (name != null &&
        process['FUSE_ENV'] != null &&
        process['FUSE_ENV'] != environment) {
      throw FormatException('FUSE_ENV conflicts with profile $name.');
    }
    return Selection(name, environment, base, layers);
  }
}

final class Selection {
  Selection(this.name, this.environment, this.base, this.layers);
  final String? name;
  final String environment;
  final Values base;
  final List<Values> layers;
  late final Values values = layers.fold<Values>(base, mergeValues);
  Values get request => {
    for (final platform in ['android', 'ios'])
      platform: {
        'strategy': strategy(platform),
        'flavor': flavor(platform),
        if (platform == 'android') 'flavors': _androidFlavors(),
      },
    'profile': name,
    'envMode': environment,
    'layers': layers,
    'base': base,
  };
  Values _androidFlavors() {
    final fields = objectMap(values['android'], 'android');
    final dimensions = stringList(
      fields['flavorDimensions'],
      'android.flavorDimensions',
    );
    if (dimensions.length == 1 &&
        fields['flavor'] != null &&
        !fields.containsKey('flavors')) {
      return {dimensions.single: fields['flavor']};
    }
    return objectMap(fields['flavors'], 'android.flavors');
  }

  String strategy(String platform) =>
      objectMap(base[platform], platform)['strategy'] as String? ?? 'single';
  String? flavor(String platform) {
    final mode = strategy(platform);
    if (mode == 'single' || platform == 'web') return null;
    final fields = objectMap(values[platform], platform);
    final key = platform == 'ios' ? 'buildScheme' : 'flavor';
    final dimensions = stringList(
      fields['flavorDimensions'],
      'flavorDimensions',
    );
    String? selected = stringValue(fields[key], key);
    if (platform == 'android' &&
        dimensions.isEmpty &&
        fields.containsKey('flavors')) {
      throw const FormatException(
        'Set android.flavorDimensions before android.flavors.',
      );
    }
    if (platform == 'android' && dimensions.isNotEmpty) {
      final flavors = _androidFlavors();
      if (dimensions.toSet().length != dimensions.length ||
          !dimensions.toSet().containsAll(flavors.keys) ||
          !flavors.keys.toSet().containsAll(dimensions) ||
          (selected != null &&
              (dimensions.length > 1 || fields.containsKey('flavors')))) {
        throw FormatException(
          'Expected one flavor for each of $dimensions in $name.',
        );
      }
      selected =
          dimensions.indexed.map((d) {
            final value = stringValue(flavors[d.$2], 'flavors.${d.$2}') ?? '';
            if (!RegExp(r'^[a-z][a-zA-Z0-9_]*$').hasMatch(value) ||
                !RegExp(r'^[a-z][a-zA-Z0-9_]*$').hasMatch(d.$2)) {
              throw const FormatException(
                'Invalid Android flavor or dimension.',
              );
            }
            return d.$1 == 0
                ? value
                : value[0].toUpperCase() + value.substring(1);
          }).join();
    }
    if (selected == null && mode == 'generated') {
      selected = name?.replaceAll(RegExp('[-_]'), '').toLowerCase();
    }
    if (selected == null ||
        !RegExp(r'^[A-Za-z][A-Za-z0-9_-]*$').hasMatch(selected)) {
      throw FormatException('Set $platform.$key for $name.');
    }
    return selected;
  }

  Map<String, String> env(Directory root) => {
    ...projectEnvironment(root, mode: environment),
    if (name != null) ...{'FUSE_PROFILE': name!, 'FUSE_ENV': environment},
  };

  List<String> flutterArgs(
    Directory root,
    String platform,
    List<String> forwarded,
  ) {
    if (name == null) return forwarded;
    final args = <String>[];
    final selected = flavor(platform);
    final target = stringValue(values['target'], 'target');
    final defines = objectMap(values['dartDefines'], 'dartDefines');
    final environment = {...Platform.environment, ...env(root)};
    final expected = <String, String>{
      if (selected != null) '--flavor': selected,
      if (target != null) '--target': target,
    };
    for (final item in defines.entries) {
      if (!RegExp(r'^[A-Za-z_][A-Za-z_0-9]*$').hasMatch(item.key) ||
          item.value is Map ||
          item.value is List) {
        throw FormatException('Invalid dartDefines.${item.key}.');
      }
      final value = item.value.toString().replaceAllMapped(
        RegExp(r'\$\{([A-Za-z_][A-Za-z_0-9]*)\}'),
        (m) =>
            environment[m[1]] ??
            (throw FormatException('Missing environment variable ${m[1]}.')),
      );
      expected['--dart-define=${item.key}'] = value;
    }
    for (var i = 0; i < forwarded.length; i++) {
      var arg = forwarded[i];
      // Flutter accepts short options both with and without a space.
      if (arg.startsWith('-t') || arg.startsWith('-D')) {
        final long = arg[1] == 't' ? '--target' : '--dart-define';
        final rest = arg.substring(2);
        arg =
            rest.isEmpty || rest.startsWith('=') ? '$long$rest' : '$long=$rest';
      }
      var key = arg.split('=').first;
      if (key == '--dart-defines' || key == '--DartDefines') {
        key = '--dart-define';
      }
      if (key == '--dart-define-from-file' && defines.isNotEmpty) {
        throw const FormatException(
          'Cannot verify --dart-define-from-file against profile defines.',
        );
      }
      if (!const {'--target', '--flavor', '--dart-define'}.contains(key)) {
        args.add(arg);
        continue;
      }
      final value =
          arg.contains('=')
              ? arg.substring(arg.indexOf('=') + 1)
              : ++i < forwarded.length
              ? forwarded[i]
              : throw FormatException('Missing $key value.');
      var actual = value;
      if (key == '--dart-define') {
        key = '$key=${value.split('=').first}';
        actual = value.substring(value.indexOf('=') + 1);
      }
      if (expected.containsKey(key)) {
        if (expected[key] != actual) {
          throw FormatException('$key conflicts with profile $name.');
        }
      } else if (key == '--flavor') {
        throw FormatException('$key conflicts with profile $name.');
      } else {
        args.add('${arg.split('=').first}=$value');
      }
    }
    return [
      for (final item in expected.entries) '${item.key}=${item.value}',
      ...args,
    ];
  }
}

FuseConfig resolveConfig(Directory root, Values request, Function? configure) {
  final project = configure is FuseProject Function() ? configure() : null;
  final callback =
      project?.resolve ??
      (configure is FuseConfig Function(FuseConfigContext) ? configure : null);
  if (configure != null && project == null && callback == null) {
    throw const FormatException(
      'Expected FuseProject configure() or FuseConfig configure(FuseConfigContext).',
    );
  }
  var values = objectMap(request['base'] ?? staticMap(root), 'config');
  final typed = project?.config;
  final basePackage =
      typed?.android.package ??
      objectMap(values['android'], 'android')['package'];
  if (request['profile'] != null && basePackage != null) {
    request['namespace'] = basePackage;
  }
  if (typed != null) values = mergeValues(values, configJson(typed));
  final layers = listValue(
    request['layers'],
    'layers',
  ).map((v) => objectMap(v, 'profile'));
  final overrides = layers.fold<Values>({}, mergeValues);
  values = layers.fold<Values>(values, mergeValues);
  final suffix = stringValue(values['identifierSuffix'], 'identifierSuffix');
  for (final (platform, key) in [
    ('android', 'package'),
    ('ios', 'bundleIdentifier'),
  ]) {
    final fields = objectMap(values[platform], platform);
    final id = stringValue(fields[key], '$platform.$key');
    if (suffix != null &&
        id != null &&
        !objectMap(overrides[platform], platform).containsKey(key)) {
      if (!suffix.startsWith('.')) {
        throw const FormatException('identifierSuffix must begin with a dot.');
      }
      values[platform] = {...fields, key: '$id$suffix'};
    }
  }
  var config = readStaticConfig(root, values: values);
  if (typed != null && !layers.any((v) => v.containsKey('plugins'))) {
    config = config.copyWith(plugins: typed.plugins);
  }
  return callback?.call(
        FuseConfigContext(
          config: config,
          projectRoot: root.path,
          profile: request['profile'] as String?,
          environment: request['envMode'] as String?,
        ),
      ) ??
      config;
}
