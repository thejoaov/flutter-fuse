import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:xcode_parser/xcode_parser.dart';

/// The path of [entity] as seen from a folder [depth] levels below [root].
///
/// Native projects are one level below the app, so files of the app are
/// `../lib/…` for Xcode. Always uses forward slashes.
String nativeRelativePath(
  Directory root,
  FileSystemEntity entity, {
  int depth = 1,
}) => p.posix.joinAll([
  for (var i = 0; i < depth; i++) '..',
  ...p.split(p.relative(entity.path, from: root.path)),
]);

/// Files for an Xcode target, sorted by how Xcode builds each one.
///
/// Paths are relative to the folder that holds the `.xcodeproj`.
final class IosSources {
  IosSources({List<String>? compiled, List<String>? resources})
    : compiled = compiled ?? [],
      resources = resources ?? [];

  /// Walks [entries], which are files and folders inside the app at [root].
  factory IosSources.collect(
    Directory root,
    Iterable<FileSystemEntity> entries, {
    required String owner,
  }) {
    final sources = IosSources();
    for (final entry in entries) {
      sources._collect(root, entry, owner);
    }
    return sources;
  }

  /// Swift, Objective-C and C files.
  final List<String> compiled;

  /// Files to copy into the bundle, such as asset catalogs.
  final List<String> resources;

  /// The last `Info.plist` found.
  String? infoPlist;

  /// The last `.entitlements` file found.
  String? entitlements;

  void _collect(Directory root, FileSystemEntity entry, String owner) {
    final name = p.basename(entry.path);
    final extension = p.extension(name);
    if (name.startsWith('.') || _ignored.contains(extension)) return;
    final path = nativeRelativePath(root, entry);
    if (extension == '.lproj') {
      throw FormatException(
        '$owner uses $name. Localize it with an .xcstrings catalog.',
      );
    }
    if (entry is Directory && !_bundles.contains(extension)) {
      final children = entry.listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));
      for (final child in children) {
        _collect(root, child, owner);
      }
    } else if (name == 'Info.plist') {
      infoPlist = path;
    } else if (extension == '.entitlements') {
      entitlements = path;
    } else if (_code.contains(extension)) {
      compiled.add(path);
    } else {
      resources.add(path);
    }
  }

  static const _bundles = {'.xcassets', '.bundle'};
  static const _code = {'.swift', '.m', '.mm', '.c', '.intentdefinition'};

  /// Files of a feature folder that never belong to an Xcode target.
  static const _ignored = {'.dart', '.kt', '.java', '.xml', '.md'};
}

/// Adds objects to an Xcode project and replaces them on the next run.
///
/// Every object gets an ID that starts with [idPrefix], so [removeOwned] can
/// tell the objects of one plugin from everything else in the project.
final class XcodeEditor {
  /// Edits [project] on behalf of [owner], usually the name of a plugin.
  ///
  /// [target] names the application target. The default is `Runner`, or the
  /// only application in the project.
  XcodeEditor(
    this.project, {
    required this.owner,
    String? target,
    String? idPrefix,
  }) : _target = target ?? 'Runner',
       idPrefix = idPrefix ?? 'F05E${_hash(owner, 0).substring(0, 4)}',
       _objects =
           project.find<MapPbx>('objects') ??
           (throw FormatException('$owner: the Xcode project has no objects.'));

  final Pbxproj project;
  final String owner;
  final String idPrefix;
  final String _target;
  final MapPbx _objects;

  /// The `PBXProject` object.
  late final MapPbx root = object(_text(project['rootObject'])!);

  /// The application target.
  late final MapPbx app = _findApp();

  /// Every object of the project.
  Iterable<MapPbx> get objects sync* {
    for (final child in _objects.childrenList) {
      if (child is MapPbx) yield child;
      if (child is SectionPbx) yield* child.childrenList.whereType<MapPbx>();
    }
  }

  /// The targets of the project.
  Iterable<MapPbx> get targets => linked(root, 'targets');

  /// Finds an object by ID.
  MapPbx object(String id) => objects.firstWhere(
    (object) => object.uuid == id,
    orElse: () => throw FormatException('$owner: missing Xcode object $id.'),
  );

  /// The objects that the list [key] of [object] refers to.
  Iterable<MapPbx> linked(MapPbx object, String key) =>
      listOf(object, key).map((element) => this.object(element.value));

  /// The list [key] of [object], created when missing.
  ListPbx listOf(MapPbx object, String key) {
    final list = object.find<ListPbx>(key);
    if (list != null) return list;
    final created = ListPbx(key, []);
    object.add(created);
    return created;
  }

  /// Compiles [sources] into the application target, under a group in the
  /// project navigator. Replaces what the same owner added before.
  void replaceAppSources(IosSources sources, {required String group}) {
    removeOwned();
    if (sources.compiled.isEmpty && sources.resources.isEmpty) return;
    final id = ids('app');
    final folder = addGroup(id('group'), group);
    void addTo(String type, String label, List<String> files) {
      if (files.isEmpty) return;
      final phase =
          linked(
            app,
            'buildPhases',
          ).where((phase) => value(phase, 'isa') == type).firstOrNull ??
          (throw FormatException(
            '$owner: the application target has no $label phase.',
          ));
      for (final path in files) {
        addFile(folder, phase, path, label: label, id: id);
      }
    }

    addTo('PBXSourcesBuildPhase', 'Sources', sources.compiled);
    addTo('PBXResourcesBuildPhase', 'Resources', sources.resources);
  }

  /// Adds a group to the project navigator.
  MapPbx addGroup(String id, String name) {
    final group = add('PBXGroup', id, name, [
      list('children', []),
      entry('name', name),
      entry('sourceTree', '<group>'),
    ]);
    listOf(object(value(root, 'mainGroup')!), 'children').add(ref(group));
    return group;
  }

  /// Adds the file at [path] to [group] and to a build [phase].
  void addFile(
    MapPbx group,
    MapPbx phase,
    String path, {
    required String label,
    required String Function(String role) id,
  }) {
    final file = addReference(id('file:$path'), path);
    listOf(group, 'children').add(ref(file));
    listOf(
      phase,
      'files',
    ).add(ref(addBuildFile(id('build:$path'), file, label)));
  }

  /// Adds an object to the section of its [type].
  MapPbx add(
    String type,
    String id,
    String comment,
    List<NamedComponent> fields,
  ) {
    final object = MapPbx(
      uuid: id,
      comment: comment,
      children: [entry('isa', type), ...fields],
    );
    (_objects.find<SectionPbx>(type) ?? _objects).add(object);
    return object;
  }

  /// Adds a reference to a file, by its path from the `.xcodeproj` folder.
  MapPbx addReference(String id, String path) =>
      add('PBXFileReference', id, p.posix.basename(path), [
        entry(
          'lastKnownFileType',
          _fileTypes[p.posix.extension(path)] ?? 'file',
        ),
        entry('name', p.posix.basename(path)),
        entry('path', path),
        entry('sourceTree', 'SOURCE_ROOT'),
      ]);

  /// Adds the build file that puts [file] in the phase labeled [phase].
  MapPbx addBuildFile(
    String id,
    MapPbx file,
    String phase, {
    List<String> attributes = const [],
  }) => add('PBXBuildFile', id, '${file.comment} in $phase', [
    link('fileRef', file),
    if (attributes.isNotEmpty)
      MapPbx(
        uuid: 'settings',
        children: [
          ListPbx('ATTRIBUTES', [
            for (final attribute in attributes) ElementOfListPbx(attribute),
          ]),
        ],
      ),
  ]);

  /// Removes every object this owner added, and the references to them.
  void removeOwned() {
    for (final object in objects.toList()) {
      for (final list in object.childrenList.whereType<ListPbx>()) {
        for (final element in list.map((element) => element).toList()) {
          if (element.value.startsWith(idPrefix)) list.remove(element);
        }
      }
    }
    for (final container in [
      _objects,
      ..._objects.childrenList.whereType<SectionPbx>(),
    ]) {
      for (final object in container.childrenList.toList()) {
        if (object.uuid.startsWith(idPrefix)) container.remove(object.uuid);
      }
    }
  }

  /// Stable 24-digit object IDs, so regenerating a project gives the same file.
  String Function(String role) ids(String scope) => (role) {
    final text = '$scope/$role';
    return '$idPrefix${_hash(text, 0)}${_hash(text, 1)}';
  };

  MapPbx _findApp() {
    final apps =
        targets
            .where(
              (target) =>
                  value(target, 'productType') ==
                  'com.apple.product-type.application',
            )
            .toList();
    return apps.where((app) => value(app, 'name') == _target).firstOrNull ??
        (apps.length == 1
            ? apps.single
            : throw FormatException(
              '$owner: no application target named $_target. Set ios.target.',
            ));
  }

  /// The text of the field [key], without quotes.
  static String? value(MapPbx object, String key) => _text(object[key]);

  /// A list element that refers to [object].
  static ElementOfListPbx ref(MapPbx object) =>
      ElementOfListPbx(object.uuid, comment: object.comment);

  /// A field that refers to [object].
  static MapEntryPbx<VarPbx> link(String key, MapPbx object) =>
      MapEntryPbx(key, VarPbx(object.uuid), comment: object.comment);

  /// A field that lists references to [objects].
  static ListPbx list(String key, List<MapPbx> objects) =>
      ListPbx(key, [for (final object in objects) ref(object)]);

  /// A text field, quoted when needed.
  static MapEntryPbx<VarPbx> entry(String key, String value) => MapEntryPbx(
    _bare.hasMatch(key) ? key : jsonEncode(key),
    VarPbx(_bare.hasMatch(value) ? value : jsonEncode(value)),
  );

  static final _bare = RegExp(r'^[A-Za-z0-9_./]+$');

  static String? _text(NamedComponent? component) {
    if (component is! MapEntryPbx || component.value is! VarPbx) return null;
    final value = (component.value as VarPbx).value;
    if (value.length < 2 || !value.startsWith('"') || !value.endsWith('"')) {
      return value;
    }
    return value
        .substring(1, value.length - 1)
        .replaceAllMapped(RegExp(r'\\(.)'), (match) => match.group(1)!);
  }

  static String _hash(String text, int seed) {
    var value = 0x811c9dc5 ^ seed;
    for (final byte in utf8.encode(text)) {
      value = ((value ^ byte) * 0x01000193) & 0xffffffff;
    }
    return value.toRadixString(16).padLeft(8, '0').toUpperCase();
  }

  static const _fileTypes = {
    '.swift': 'sourcecode.swift',
    '.m': 'sourcecode.c.objc',
    '.mm': 'sourcecode.cpp.objcpp',
    '.c': 'sourcecode.c.c',
    '.h': 'sourcecode.c.h',
    '.intentdefinition': 'file.intentdefinition',
    '.xcassets': 'folder.assetcatalog',
    '.xcstrings': 'text.json.xcstrings',
    '.plist': 'text.plist.xml',
    '.entitlements': 'text.plist.entitlements',
    '.json': 'text.json',
    '.png': 'image.png',
    '.ttf': 'file',
    '.xcprivacy': 'text.xml',
  };
}
