import 'dart:convert';
import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;
import 'package:toml/toml.dart';
import 'package:yaml_edit/yaml_edit.dart';

import 'config_io.dart';
import 'native_providers.dart' show nativeFile;
import 'template.dart';

final androidIdPattern = RegExp(
  r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$',
);
final iosIdPattern = RegExp(r'^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$');

/// Prompts for missing app IDs, or diagnoses the missing keys in CI.
FuseConfig? ensureApplicationIds(
  Directory root,
  FuseConfig config,
  List<FusePlatform> platforms,
  String name, {
  required bool interactive,
}) {
  final chosen = <String, Map<String, String>>{};
  var android = config.android;
  var ios = config.ios;
  if (!interactive) {
    final missing = [
      if (platforms.contains(FusePlatform.android) && android.package == null)
        'android.package',
      if (platforms.contains(FusePlatform.ios) && ios.bundleIdentifier == null)
        'ios.bundleIdentifier',
    ];
    if (missing.isNotEmpty) {
      throw FormatException(
        'Set ${missing.join(' and ')} in the Fuse config before running prebuild non-interactively.',
      );
    }
    return config;
  }
  String? choose(String label, String suggested, RegExp format) {
    while (true) {
      stderr.write('$label [$suggested]: ');
      final answer = stdin.readLineSync()?.trim();
      if (answer == null) return null;
      final candidate = answer.isEmpty ? suggested : answer;
      if (format.hasMatch(candidate)) return candidate;
      stderr.writeln('Invalid $label: $candidate.');
    }
  }

  if (platforms.contains(FusePlatform.android) && android.package == null) {
    final other = ios.bundleIdentifier?.replaceAll('-', '_');
    final suggested =
        other != null && androidIdPattern.hasMatch(other)
            ? other
            : 'com.example.$name';
    final selected = choose('Android package', suggested, androidIdPattern);
    if (selected == null) return null;
    android = android.withIdentifier(selected);
    chosen['android'] = {'package': selected};
  }
  if (platforms.contains(FusePlatform.ios) && ios.bundleIdentifier == null) {
    final stem = (android.package ?? 'com.example.$name').replaceAll('_', '');
    final selected = choose('iOS bundle identifier', stem, iosIdPattern);
    if (selected == null) return null;
    ios = ios.withIdentifier(selected);
    chosen['ios'] = {'bundleIdentifier': selected};
  }
  if (chosen.isNotEmpty) _saveIdentifiers(root, chosen);
  return config.copyWith(android: android, ios: ios);
}

void _saveIdentifiers(Directory root, Map<String, Map<String, String>> chosen) {
  final dynamic = File(p.join(root.path, 'fuse.config.dart'));
  final file = staticConfigFile(root) ?? File(p.join(root.path, 'fuse.yaml'));
  if (dynamic.existsSync()) {
    stderr.writeln(
      'Add the selected identifiers to ${dynamic.path} to reuse them on later runs.',
    );
    return;
  }
  final source = file.existsSync() ? file.readAsStringSync() : '{}\n';
  final extension = p.extension(file.path);
  if (extension == '.json' || extension == '.toml') {
    final data = objectMap(
      extension == '.json'
          ? jsonDecode(source)
          : TomlDocument.parse(source).toMap(),
      file.path,
    );
    for (final entry in chosen.entries) {
      data[entry.key] = {
        ...objectMap(data[entry.key], entry.key),
        ...entry.value,
      };
    }
    final updated =
        extension == '.json'
            ? const JsonEncoder.withIndent('  ').convert(data)
            : TomlDocument.fromMap(data).toString();
    file.writeAsStringSync('${updated.trimRight()}\n');
  } else {
    final editor = YamlEditor(source.trim().isEmpty ? '{}\n' : source);
    for (final entry in chosen.entries) {
      if (editor.parseAt([
            entry.key,
          ], orElse: () => wrapAsYamlNode(null)).value ==
          null) {
        editor.update([entry.key], entry.value);
      } else {
        for (final property in entry.value.entries) {
          editor.update([entry.key, property.key], property.value);
        }
      }
    }
    file.writeAsStringSync(editor.toString());
  }
}

/// Adds only missing runtime dependencies declared by a custom template.
List<String> mergeTemplateDependencies(
  Directory root,
  Directory template,
  Set<String> skipped,
) {
  final templatePubspec = File(p.join(template.path, 'pubspec.yaml'));
  if (!templatePubspec.existsSync()) return const [];
  final requirements = objectMap(
    readPubspec(template)['dependencies'],
    'template dependencies',
  );
  final manifest = readPubspec(root);
  final existing = objectMap(manifest['dependencies'], 'app dependencies');
  final overrides = objectMap(
    manifest['dependency_overrides'],
    'app overrides',
  );
  final dev = objectMap(manifest['dev_dependencies'], 'app dev_dependencies');
  final additions = <String, Object?>{};
  for (final requirement in requirements.entries) {
    final name = requirement.key;
    if (existing.containsKey(name) || skipped.contains(name)) continue;
    final value = dev[name] ?? requirement.value;
    if (value is Map<String, Object?> &&
        value['path'] is String &&
        !p.isAbsolute(value['path'] as String) &&
        !dev.containsKey(name) &&
        !overrides.containsKey(name)) {
      throw FormatException(
        'Template dependency $name uses a relative path. Add it to the app pubspec or use --skip-dependency-update.',
      );
    }
    additions[name] = value;
  }
  if (additions.isEmpty) return const [];
  final file = File(p.join(root.path, 'pubspec.yaml'));
  final editor = YamlEditor(file.readAsStringSync());
  for (final entry in additions.entries) {
    editor.update(['dependencies', entry.key], entry.value);
    if (dev.containsKey(entry.key)) {
      editor.remove(['dev_dependencies', entry.key]);
    }
  }
  file.writeAsStringSync(editor.toString());
  return additions.keys.toList();
}

/// Supplies the Flutter Podfile template when a clean project has a Podfile mod.
void ensurePodfile(Directory native, String? flutterRoot) {
  final file = nativeFile(native, 'Podfile', create: true);
  if (!file.existsSync()) {
    if (flutterRoot == null ||
        !Directory(p.join(native.path, 'Runner.xcodeproj')).existsSync()) {
      throw const FormatException(
        'The Podfile mod requires a Podfile from the iOS template or the selected Flutter SDK.',
      );
    }
    final template = File(
      p.join(
        flutterRoot,
        'packages',
        'flutter_tools',
        'templates',
        'cocoapods',
        'Podfile-ios',
      ),
    );
    if (!template.existsSync()) {
      throw FormatException(
        'The selected Flutter SDK has no iOS Podfile template at ${template.path}.',
      );
    }
    template.copySync(file.path);
  }

  if (Directory(p.join(native.path, 'Runner.xcodeproj')).existsSync()) {
    for (final mode in ['Debug', 'Release']) {
      final xcconfig = nativeFile(
        native,
        'Flutter/$mode.xcconfig',
        create: true,
      );
      if (!xcconfig.existsSync()) continue;
      final contents = xcconfig.readAsStringSync();
      if (contents.contains('Pods/Target Support Files/Pods-')) continue;
      final support =
          'Pods/Target Support Files/Pods-Runner/Pods-Runner.${mode.toLowerCase()}.xcconfig';
      xcconfig.writeAsStringSync('#include? "$support"\n$contents');
    }
  }
}

/// Lets Flutter configure native plugin dependencies, including SwiftPM
/// resolution and CocoaPods fallback, without compiling an application.
Future<void> prepareIosDependencies(
  Directory root, {
  required bool installExplicitPods,
  String? flavor,
}) async {
  if (!Platform.isMacOS) return;
  stderr.writeln('Preparing iOS native dependencies…');
  await runTool(flutterExecutable, [
    'build',
    'ios',
    '--config-only',
    if (flavor != null) '--flavor=$flavor',
    '--debug',
    '--no-codesign',
    // Pub also generates the Swift package once ios/ exists.
  ], root);
  // Flutter can skip CocoaPods when the app has no native Pub plugins. A
  // Podfile mod can add pods independently of those Flutter plugins.
  if (installExplicitPods) {
    final native = Directory(p.join(root.path, 'ios'));
    await runTool('pod', ['install'], native);
  }
}
