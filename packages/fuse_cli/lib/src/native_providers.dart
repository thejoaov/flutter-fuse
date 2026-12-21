import 'dart:convert';
import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'build_properties.dart' show applyIosBuildProperties;
import 'config_io.dart';

File nativeFile(Directory native, String relative, {bool create = false}) {
  final target = p.normalize(p.join(native.path, relative));
  if (!p.isWithin(native.path, target)) {
    throw FormatException(
      'Mod path must stay inside the native project: $relative.',
    );
  }
  final file = File(target);
  FileSystemEntity existing = file;
  while (FileSystemEntity.typeSync(existing.path, followLinks: false) ==
      FileSystemEntityType.notFound) {
    existing = existing.parent;
  }
  final resolved = existing.resolveSymbolicLinksSync();
  final root = native.resolveSymbolicLinksSync();
  if (resolved != root && !p.isWithin(root, resolved)) {
    throw FormatException(
      'Mod path resolves outside the native project: $relative.',
    );
  }
  if (!create && !file.existsSync()) {
    throw FormatException('Native file not found: $relative.');
  }
  return file;
}

File gradleFile(Directory native, String name) {
  final kotlin = File(p.join(native.path, '$name.kts'));
  return kotlin.existsSync() ? kotlin : File(p.join(native.path, name));
}

File _firstSource(
  Directory native,
  Iterable<String> roots,
  Set<String> basenames,
) {
  for (final relative in roots) {
    final directory = Directory(p.join(native.path, relative));
    if (!directory.existsSync()) continue;
    final files =
        directory
            .listSync(recursive: true, followLinks: false)
            .whereType<File>()
            .where((file) => basenames.contains(p.basename(file.path)))
            .toList();
    if (files.length == 1) return files.single;
    if (files.length > 1) {
      throw FormatException(
        'More than one native entry point under $relative. Use withTextFile to select a file.',
      );
    }
  }
  throw FormatException(
    'Native entry point not found: ${basenames.join(', ')}.',
  );
}

Future<void> _text(
  ModRegistry registry,
  ModContext context,
  ModKey<String> key,
  File Function() locate,
) async {
  if (context.introspect || !registry.hasMod(key)) return;
  final file = nativeFile(
    context.platformRoot,
    p.relative(locate().path, from: context.platformRoot.path),
  );
  final original = file.readAsStringSync();
  final current = await registry.apply(key, original, context.withFile(file));
  if (original != current) file.writeAsStringSync(current);
}

Future<void> applyAndroidProviders(
  ModRegistry registry,
  ModContext context,
  Map<String, Object?> results, {
  String? label,
}) async {
  final root = context.platformRoot;
  for (final (key, name) in [
    (NativeMods.projectBuildGradle, 'build.gradle'),
    (NativeMods.settingsGradle, 'settings.gradle'),
    (NativeMods.appBuildGradle, 'app/build.gradle'),
  ]) {
    await _text(registry, context, key, () => gradleFile(root, name));
  }
  for (final (key, name) in [
    (NativeMods.mainActivity, 'MainActivity'),
    (NativeMods.mainApplication, 'MainApplication'),
  ]) {
    await _text(
      registry,
      context,
      key,
      () => _firstSource(
        root,
        ['app/src/main/kotlin', 'app/src/main/java'],
        {'$name.kt', '$name.java'},
      ),
    );
  }
  if (context.introspect || registry.hasMod(NativeMods.gradleProperties)) {
    final file = nativeFile(root, 'gradle.properties', create: true);
    final original = file.existsSync() ? file.readAsStringSync() : '';
    final pairs = RegExp(r'^[ \t]*([^#!\s=:][^\s=:]*)[ \t]*[=:][ \t]*(.*)$');
    final lines = const LineSplitter().convert(original);
    final values = <String, String>{
      for (final line in lines)
        if (pairs.firstMatch(line) case final match?) match[1]!: match[2]!,
    };
    final updated = await registry.apply(NativeMods.gradleProperties, {
      ...values,
    }, context.withFile(file));
    results[NativeMods.gradleProperties.name] = updated;
    if (!context.introspect) {
      final pending = {...updated};
      final output = <String>[];
      final last = <String, int>{
        for (final (index, line) in lines.indexed)
          if (pairs.firstMatch(line)?[1] case final key?) key: index,
      };
      for (final (index, line) in lines.indexed) {
        final key = pairs.firstMatch(line)?[1];
        if (key == null) {
          output.add(line);
        } else if (updated.containsKey(key)) {
          final value = updated[key]!;
          if (index == last[key]) pending.remove(key);
          output.add(
            index == last[key] && values[key] != value ? '$key=$value' : line,
          );
        }
      }
      for (final entry in pending.entries) {
        output.add('${entry.key}=${entry.value}');
      }
      final text = output.isEmpty ? '' : '${output.join('\n')}\n';
      if (text != original) file.writeAsStringSync(text);
    }
  }
  for (final (key, relative) in [
    (NativeMods.strings, 'values/strings.xml'),
    (NativeMods.colors, 'values/colors.xml'),
    (NativeMods.colorsNight, 'values-night/colors.xml'),
    (NativeMods.styles, 'values/styles.xml'),
  ]) {
    final primary = context.config.primaryColor;
    final applyColor =
        primary != null &&
        (key == NativeMods.colors || key == NativeMods.styles);
    if (!context.introspect && !registry.hasMod(key) && !applyColor) continue;
    final file = nativeFile(root, 'app/src/main/res/$relative', create: true);
    final existed = file.existsSync();
    final source = existed ? file.readAsStringSync() : '<resources/>';
    final document = XmlDocument.parse(source);
    if (context.introspect && key == NativeMods.strings && label != null) {
      setAndroidString(document, 'app_name', label);
    }
    if (applyColor) {
      if (!RegExp(r'^#[a-fA-F0-9]{6}$').hasMatch(primary)) {
        throw const FormatException(
          'primaryColor must be a 6-digit hex color.',
        );
      }
      if (key == NativeMods.colors) {
        _setResource(document.rootElement, 'color', 'colorPrimary', primary);
      } else {
        final theme =
            document.rootElement
                .findElements('style')
                .where((style) => style.getAttribute('name') == 'NormalTheme')
                .firstOrNull;
        if (theme != null) {
          _setResource(
            theme,
            'item',
            'android:colorAccent',
            '@color/colorPrimary',
          );
        }
      }
    }
    final value = await registry.apply(key, document, context.withFile(file));
    final xml = value.toXmlString(pretty: true);
    results[key.name] = xml;
    if (!context.introspect &&
        (existed || value.rootElement.children.isNotEmpty)) {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('$xml\n');
    }
  }
}

Future<void> applyIosProviders(
  ModRegistry registry,
  ModContext context,
  Map<String, Object?> results,
) async {
  final root = context.platformRoot;
  await _text(
    registry,
    context,
    NativeMods.appDelegate,
    () => _firstSource(
      root,
      ['Runner', '.'],
      {'AppDelegate.swift', 'AppDelegate.m', 'AppDelegate.mm'},
    ),
  );
  final properties = NativeMods.podfileProperties;
  final deployment = context.config.iosDeploymentTarget;
  final build = context.config.buildProperties.ios;
  if (context.introspect ||
      registry.hasMod(properties) ||
      deployment != null ||
      build.needsPodfile) {
    final file = nativeFile(root, 'Podfile.properties.json', create: true);
    final value =
        file.existsSync()
            ? objectMap(
              jsonDecode(file.readAsStringSync()),
              'Podfile.properties.json',
            )
            : <String, Object?>{};
    if (deployment != null) value['ios.deploymentTarget'] = deployment;
    if (build.useFrameworks != null) {
      value['ios.useFrameworks'] = build.useFrameworks;
    }
    final updated = await registry.apply(
      properties,
      value,
      context.withFile(file),
    );
    results[properties.name] = updated;
    if (!context.introspect) {
      file.writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert(updated)}\n',
      );
    }
  }
  if (context.introspect) return;
  final podfile = nativeFile(root, 'Podfile', create: true);
  if (!podfile.existsSync()) return;
  final original = podfile.readAsStringSync();
  var source = original;
  if (deployment != null) {
    if (!RegExp(r'^\d+(?:\.\d+){0,2}$').hasMatch(deployment)) {
      throw const FormatException(
        'ios.deploymentTarget must be an iOS version.',
      );
    }
    final setting = RegExp(
      r'^\s*#?\s*platform\s+:ios\s*,[^\r\n]*',
      multiLine: true,
    );
    final line = "platform :ios, '$deployment'";
    source =
        setting.hasMatch(source)
            ? source.replaceFirst(setting, line)
            : '$line\n$source';
  }
  source = applyIosBuildProperties(
    source,
    build,
    context.config.ios.target ?? 'Runner',
  );
  final updated = await registry.apply(
    NativeMods.podfile,
    source,
    context.withFile(podfile),
  );
  results[NativeMods.podfile.name] = updated;
  if (updated != original) podfile.writeAsStringSync(updated);
}

void setAndroidString(XmlDocument document, String name, String text) {
  final root = document.rootElement;
  root.children.removeWhere(
    (node) =>
        node is XmlElement &&
        node.name.local == 'string' &&
        node.getAttribute('name') == name,
  );
  final escaped = text
      .replaceAll(r'\', r'\\')
      .replaceAll('"', r'\"')
      .replaceAll('\n', r'\n');
  root.children.add(_namedElement('string', name, '"$escaped"'));
}

XmlElement _namedElement(String type, String name, String value) {
  final builder = XmlBuilder();
  builder.element(type, attributes: {'name': name}, nest: value);
  return builder.buildFragment().childElements.single.copy();
}

void _setResource(XmlElement parent, String type, String name, String value) {
  final existing =
      parent
          .findElements(type)
          .where((node) => node.getAttribute('name') == name)
          .firstOrNull;
  if (existing != null) {
    existing.innerText = value;
  } else {
    parent.children.add(_namedElement(type, name, value));
  }
}
