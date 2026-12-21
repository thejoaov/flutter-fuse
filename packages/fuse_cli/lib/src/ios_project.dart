import 'dart:convert';
import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;

/// Resolves Xcode objects by reference and scopes edits to an app target.
final class IosProject {
  IosProject(this.project, {String? targetName}) {
    objects =
        project.find<MapPbx>('objects') ??
        (throw const FormatException('Xcode project has no objects.'));
    root = object(_value(project['rootObject']));
    final targets =
        _ids(root['targets'])
            .map(object)
            .where(
              (target) =>
                  value(target, 'productType') ==
                  'com.apple.product-type.application',
            )
            .toList();
    final app = targets.where(
      (target) => value(target, 'name') == (targetName ?? 'Runner'),
    );
    if (app.isEmpty && (targetName != null || targets.length != 1)) {
      throw FormatException(
        'Choose an iOS application target with ios.target. Found: ${targets.map((target) => value(target, 'name')).join(', ')}.',
      );
    }
    target = app.firstOrNull ?? targets.single;
  }

  final Pbxproj project;
  late final MapPbx objects;
  late final MapPbx root;
  late final MapPbx target;

  static File? findProject(Directory native) {
    if (!native.existsSync()) return null;
    final runner = File(
      p.join(native.path, 'Runner.xcodeproj', 'project.pbxproj'),
    );
    if (runner.existsSync()) return runner;
    final projects =
        native
            .listSync(followLinks: false)
            .whereType<Directory>()
            .where((directory) => p.extension(directory.path) == '.xcodeproj')
            .map((directory) => File(p.join(directory.path, 'project.pbxproj')))
            .where((file) => file.existsSync())
            .toList();
    if (projects.length > 1) {
      throw const FormatException(
        'Multiple iOS .xcodeproj files found. Use a template with one application project.',
      );
    }
    return projects.firstOrNull;
  }

  static String? _value(NamedComponent? component) {
    if (component is! MapEntryPbx || component.value is! VarPbx) return null;
    final value = (component.value as VarPbx).value;
    if (value.startsWith('"') && value.endsWith('"')) {
      try {
        return jsonDecode(value) as String;
      } on FormatException {
        return value.substring(1, value.length - 1);
      }
    }
    return value;
  }

  static String? value(MapPbx object, String key) => _value(object[key]);

  static Iterable<String> _ids(NamedComponent? list) =>
      list is ListPbx ? list.map((element) => element.value) : const [];

  Iterable<MapPbx> get allObjects sync* {
    for (final child in objects.childrenList) {
      if (child is MapPbx) yield child;
      if (child is SectionPbx) yield* child.childrenList.whereType<MapPbx>();
    }
  }

  MapPbx object(String? id) => allObjects.firstWhere(
    (object) => object.uuid == id,
    orElse: () => throw FormatException('Missing Xcode project object: $id.'),
  );

  Iterable<MapPbx> settingsFor(MapPbx target) => _ids(
        object(value(target, 'buildConfigurationList'))['buildConfigurations'],
      )
      .map(object)
      .map((configuration) => configuration.find<MapPbx>('buildSettings')!);

  Iterable<MapPbx> get settings => settingsFor(target);

  static void set(MapPbx object, String key, String value) {
    final encoded =
        RegExp(r'^[A-Za-z0-9_./-]+$').hasMatch(value)
            ? value
            : jsonEncode(value);
    if (IosProject.value(object, key) != value) {
      object.replaceOrAdd(MapEntryPbx(key, VarPbx(encoded)));
    }
  }

  File path(Directory native, String reference) {
    var relative = reference;
    for (final variable in [
      r'$(SRCROOT)/',
      r'${SRCROOT}/',
      r'$(PROJECT_DIR)/',
      r'${PROJECT_DIR}/',
    ]) {
      if (relative.startsWith(variable)) {
        relative = relative.substring(variable.length);
        break;
      }
    }
    final target = p.normalize(p.join(native.path, relative));
    if (relative.contains(r'$') || !p.isWithin(native.path, target)) {
      throw FormatException('Unsupported path in Xcode project: $reference.');
    }
    return File(target);
  }

  void applySettings(IosConfig config, {String? deploymentTarget}) {
    final ids =
        settings
            .map((settings) => value(settings, 'PRODUCT_BUNDLE_IDENTIFIER'))
            .whereType<String>();
    final counts = <String, int>{};
    for (final id in ids) {
      counts.update(id, (count) => count + 1, ifAbsent: () => 1);
    }
    final original = counts.keys.fold<String?>(
      null,
      (mostCommon, id) =>
          (counts[mostCommon] ?? 0) >= counts[id]! ? mostCommon : id,
    );

    for (final settings in this.settings) {
      if (config.bundleIdentifier case final bundle?) {
        final current = value(settings, 'PRODUCT_BUNDLE_IDENTIFIER');
        // Keep explicitly different flavor identifiers from a custom Xcode project.
        if (current == null || current == original) {
          set(settings, 'PRODUCT_BUNDLE_IDENTIFIER', bundle);
        }
      }
      if (config.appleTeamId case final team?) {
        set(settings, 'DEVELOPMENT_TEAM', team);
      }
      if ((deploymentTarget ?? config.deploymentTarget) case final version?) {
        set(settings, 'IPHONEOS_DEPLOYMENT_TARGET', version);
      }
      if (config.isTabletOnly == true) {
        set(settings, 'TARGETED_DEVICE_FAMILY', '2');
      } else if (config.supportsTablet case final tablet?) {
        set(settings, 'TARGETED_DEVICE_FAMILY', tablet ? '1,2' : '1');
      }
    }
    if (original != null && config.bundleIdentifier != null) {
      for (final testTarget in _ids(root['targets']).map(object)) {
        if (value(testTarget, 'productType') !=
            'com.apple.product-type.bundle.unit-test') {
          continue;
        }
        for (final settings in settingsFor(testTarget)) {
          if (value(settings, 'PRODUCT_BUNDLE_IDENTIFIER') ==
              '$original.RunnerTests') {
            set(
              settings,
              'PRODUCT_BUNDLE_IDENTIFIER',
              '${config.bundleIdentifier}.RunnerTests',
            );
          }
        }
      }
    }
  }

  MapPbx _addObject(String type, String comment, Map<String, String> fields) {
    final object = MapPbx(uuid: project.generateUuid(), comment: comment);
    set(object, 'isa', type);
    for (final entry in fields.entries) {
      set(object, entry.key, entry.value);
    }
    final section = objects.find<SectionPbx>(type);
    (section ?? objects).add(object);
    return object;
  }

  ListPbx get _resources {
    final phase = _ids(target['buildPhases'])
        .map(object)
        .firstWhere(
          (phase) => value(phase, 'isa') == 'PBXResourcesBuildPhase',
          orElse:
              () =>
                  throw const FormatException(
                    'The iOS application target has no Resources phase.',
                  ),
        );
    return phase.find<ListPbx>('files')!;
  }

  void _addToResources(MapPbx ref, String name) {
    final files = _resources;
    if (!_ids(
      files,
    ).map(object).any((entry) => value(entry, 'fileRef') == ref.uuid)) {
      final file = _addObject('PBXBuildFile', '$name in Resources', {
        'fileRef': ref.uuid,
      });
      files.add(ElementOfListPbx(file.uuid, comment: file.comment));
    }
  }

  /// Adds a file to the app's Resources phase exactly once.
  void addResource(String relativePath, String fileType) {
    final name = p.posix.basename(relativePath);
    final main = object(value(root, 'mainGroup')).find<ListPbx>('children')!;
    final existing = _resourceReference(
      object(value(root, 'mainGroup')),
      '',
      relativePath,
    );
    final ref =
        existing ??
        _addObject('PBXFileReference', name, {
          'lastKnownFileType': fileType,
          'name': name,
          'path': relativePath,
          'sourceTree': 'SOURCE_ROOT',
        });
    if (existing == null) {
      main.add(ElementOfListPbx(ref.uuid, comment: name));
    }
    _addToResources(ref, name);
  }

  MapPbx? _resourceReference(MapPbx group, String parent, String relative) {
    final path = value(group, 'path');
    final base = path == null ? parent : p.posix.join(parent, path);
    for (final child in _ids(group['children']).map(object)) {
      switch (value(child, 'isa')) {
        case 'PBXGroup':
          final nested = _resourceReference(child, base, relative);
          if (nested != null) return nested;
        case 'PBXFileReference':
          final file = value(child, 'path');
          final tree = value(child, 'sourceTree');
          if (file != null &&
              (tree == 'SOURCE_ROOT'
                  ? file == relative
                  : tree == '<group>' &&
                      p.posix.normalize(p.posix.join(base, file)) ==
                          relative)) {
            return child;
          }
      }
    }
    return null;
  }

  MapPbx? _findVariantGroup(MapPbx group, String name, Set<String> visited) {
    if (!visited.add(group.uuid)) return null;
    for (final child in _ids(group['children']).map(object)) {
      if (_isVariantGroup(child, name)) return child;
      if (value(child, 'isa') == 'PBXGroup') {
        final nested = _findVariantGroup(child, name, visited);
        if (nested != null) return nested;
      }
    }
    return null;
  }

  bool _isVariantGroup(MapPbx item, String name) =>
      value(item, 'isa') == 'PBXVariantGroup' &&
      (value(item, 'name') ?? value(item, 'path')) == name;

  /// Adds localized resources through a named Xcode variant group.
  void addLocalizations(
    Map<String, String> files, {
    String name = 'InfoPlist.strings',
  }) {
    final group = object(value(root, 'mainGroup'));
    final main = group.find<ListPbx>('children')!;
    final existing =
        _ids(_resources)
            .map(object)
            .map((entry) => value(entry, 'fileRef'))
            .whereType<String>()
            .map(object)
            .where((item) => _isVariantGroup(item, name))
            .firstOrNull ??
        _findVariantGroup(group, name, {});
    final variant =
        existing ??
        _addObject('PBXVariantGroup', name, {
          'name': name,
          'sourceTree': '<group>',
        });
    if (existing == null) {
      variant.add(ListPbx('children', []));
      main.add(ElementOfListPbx(variant.uuid, comment: name));
    }
    final children = variant.find<ListPbx>('children')!;
    final knownRegions =
        root.find<ListPbx>('knownRegions') ?? ListPbx('knownRegions', []);
    if (root['knownRegions'] == null) root.add(knownRegions);
    for (final entry in files.entries) {
      if (!knownRegions.any((child) => child.value == entry.key)) {
        knownRegions.add(ElementOfListPbx(entry.key));
      }
      final localized =
          _ids(children)
              .map(object)
              .where((child) => value(child, 'name') == entry.key)
              .firstOrNull;
      if (localized != null) {
        set(localized, 'path', entry.value);
        set(localized, 'sourceTree', 'SOURCE_ROOT');
        continue;
      }
      final ref = _addObject('PBXFileReference', entry.key, {
        'lastKnownFileType': 'text.plist.strings',
        'name': entry.key,
        'path': entry.value,
        'sourceTree': 'SOURCE_ROOT',
      });
      children.add(ElementOfListPbx(ref.uuid, comment: entry.key));
    }
    _addToResources(variant, name);
  }
}
