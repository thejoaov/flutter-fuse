import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// The options accepted by the plugin registration.
final class WidgetsOptions {
  const WidgetsOptions({
    this.appGroup,
    this.schema,
    this.iosBundle,
    this.widgets = const [],
  });

  factory WidgetsOptions.parse(Map<String, Object?> options) {
    _knownKeys(options, 'options', {
      'appGroup',
      'schema',
      'iosBundle',
      'widgets',
    });
    final appGroup = _string(options, 'appGroup', 'options');
    if (appGroup != null && !appGroup.startsWith('group.')) {
      throw FormatException(
        'fuse_widgets: appGroup must start with "group.", found "$appGroup".',
      );
    }
    final entries = options['widgets'];
    if (entries != null && entries is! List<Object?>) {
      throw const FormatException('fuse_widgets: widgets must be a list.');
    }
    final widgets = [
      for (final entry in entries as List<Object?>? ?? const [])
        WidgetOptions._parse(entry),
    ];
    final targets = <String>{};
    for (final widget in widgets) {
      if (!targets.add(widget.target.toLowerCase())) {
        throw FormatException(
          'fuse_widgets: two widgets are named ${widget.name}.',
        );
      }
      if (appGroup == null && (widget.ios?.isFlutter ?? false)) {
        throw FormatException(
          'fuse_widgets: ${widget.name} is drawn in Flutter on iOS. '
          'Set appGroup so the app can share it with the widget.',
        );
      }
      if (appGroup == null && widget.ios != null && widget.data.isNotEmpty) {
        throw FormatException(
          'fuse_widgets: ${widget.name} reads data on iOS. '
          'Set appGroup so the app can share it with the widget.',
        );
      }
    }
    final iosBundle = _bundle(options['iosBundle'], widgets);
    return WidgetsOptions(
      appGroup: appGroup,
      iosBundle: iosBundle,
      schema: _string(options, 'schema', 'options'),
      widgets: widgets,
    );
  }

  /// The App Group shared by the app and its widget extensions.
  final String? appGroup;

  /// A `home_widget_generator` schema file or folder.
  final String? schema;

  /// The one extension that holds every iOS widget. Null when each has its own.
  final BundleOptions? iosBundle;

  final List<WidgetOptions> widgets;

  /// Locates and checks the sources of every widget.
  List<WidgetSource> resolve(Directory root) {
    if (widgets.any((widget) => widget.usesFlutter || widget.data.isNotEmpty)) {
      _checkDependency(root);
    }
    return [for (final widget in widgets) WidgetSource(root, widget)];
  }
}

/// The iOS extension that holds several widgets.
typedef BundleOptions =
    ({
      String name,
      String? deploymentTarget,
      Map<String, String> buildSettings,
    });

/// A home screen size, with its iOS family and Android grid cells.
enum WidgetSize {
  small('systemSmall', columns: 2, rows: 2),
  medium('systemMedium', columns: 4, rows: 2),
  large('systemLarge', columns: 4, rows: 4);

  const WidgetSize(this.family, {required this.columns, required this.rows});

  final String family;
  final int columns;
  final int rows;

  int get minWidth => 70 * columns - 30;
  int get minHeight => 70 * rows - 30;
}

/// One entry of the `widgets` list.
final class WidgetOptions {
  const WidgetOptions._({
    required this.name,
    required this.sizes,
    this.displayName,
    this.description,
    this.placeholder,
    this.previews = const {},
    this.data = const [],
    this.ios,
    this.android,
  });

  factory WidgetOptions._parse(Object? entry) {
    if (entry is! Map<Object?, Object?>) {
      throw const FormatException(
        'fuse_widgets: each widget must be a map with name and ios or android.',
      );
    }
    final map = entry.cast<String, Object?>();
    _knownKeys(map, 'widgets', {
      'name',
      'displayName',
      'description',
      'placeholder',
      'preview',
      'data',
      'sizes',
      'ios',
      'android',
    });
    final name = _string(map, 'name', 'widgets');
    if (name == null || !RegExp(r'^[A-Za-z][A-Za-z0-9]*$').hasMatch(name)) {
      throw FormatException(
        'fuse_widgets: a widget needs a name with letters and digits, found "$name".',
      );
    }
    final ios = _platform(map, 'ios', {'deploymentTarget', 'buildSettings'});
    final android = _platform(map, 'android', {
      'resources',
      'receiver',
      'info',
    });
    if (ios == null && android == null) {
      throw FormatException(
        'fuse_widgets: $name needs an ios or an android source.',
      );
    }
    if (map['preview'] != null &&
        android == null &&
        p.extension('${ios?['source']}') != '.dart') {
      throw FormatException(
        'fuse_widgets: preview in $name has no use. A Swift widget draws its '
        'own sample in getSnapshot.',
      );
    }
    final sizes = _sizes(map['sizes'], name);
    final data = _data(map['data'], name);
    if (data.isNotEmpty &&
        [ios, android].nonNulls.every(
          (platform) => p.extension('${platform['source']}') == '.dart',
        )) {
      throw FormatException(
        'fuse_widgets: data in $name has no use. A widget drawn in Flutter gets '
        'its data from FuseWidget.update.',
      );
    }
    return WidgetOptions._(
      name: name,
      data: data,
      sizes: sizes,
      previews: _previews(map['preview'], sizes, name),
      displayName: _string(map, 'displayName', name),
      description: _string(map, 'description', name),
      placeholder: _string(map, 'placeholder', name),
      ios:
          ios == null
              ? null
              : IosOptions._(
                _sources(ios, '$name.ios', native: '.swift', other: _android),
                deploymentTarget: ios['deploymentTarget']?.toString(),
                buildSettings: _buildSettings(ios, '$name.ios'),
              ),
      android:
          android == null
              ? null
              : AndroidOptions._(
                _sources(android, '$name.android', native: '.kt', other: _ios),
                resources: _string(android, 'resources', '$name.android'),
                receiver: _string(android, 'receiver', '$name.android'),
                info: _string(android, 'info', '$name.android'),
              ),
    );
  }

  final String name;
  final String? displayName;

  /// The text of the widget gallery.
  final String? description;

  /// What a Flutter widget shows before the app draws it.
  final String? placeholder;

  /// The sample images of the widget gallery, by size.
  final Map<WidgetSize, PreviewOptions> previews;

  /// The names of the `FuseWidgetData` that the native code reads.
  final List<String> data;

  /// The sizes to offer. Android adds the widget in the first one.
  final List<WidgetSize> sizes;

  /// Null when the widget does not exist on iOS.
  final IosOptions? ios;

  /// Null when the widget does not exist on Android.
  final AndroidOptions? android;

  /// Whether the app draws the widget on any platform.
  bool get usesFlutter =>
      (ios?.isFlutter ?? false) || (android?.isFlutter ?? false);

  /// The name the system shows for the widget.
  String get title => displayName ?? name;

  /// The Xcode target name and the suffix of its bundle identifier.
  String get target => name.endsWith('Widget') ? name : '${name}Widget';
}

/// App-relative PNG files with a sample of the widget.
typedef PreviewOptions = ({String light, String? dark});

/// Where a widget is written for one platform.
sealed class PlatformOptions {
  const PlatformOptions(this.sources);

  /// App-relative files and folders.
  final List<String> sources;

  /// Whether the widget is a Dart file instead of native code.
  bool get isFlutter => p.extension(sources.first) == '.dart';
}

final class IosOptions extends PlatformOptions {
  const IosOptions._(
    super.sources, {
    this.deploymentTarget,
    this.buildSettings = const {},
  });

  /// Minimum iOS version of the extension.
  final String? deploymentTarget;

  /// Extra Xcode build settings for the extension target.
  final Map<String, String> buildSettings;
}

final class AndroidOptions extends PlatformOptions {
  const AndroidOptions._(
    super.sources, {
    this.resources,
    this.receiver,
    this.info,
  });

  /// An Android `res` folder for native sources.
  final String? resources;

  /// The qualified receiver class.
  final String? receiver;

  /// The name of the `appwidget-provider` XML resource.
  final String? info;
}

/// A widget whose files were found in the app.
final class WidgetSource {
  WidgetSource(this.root, this.options)
    : ios = _locate(root, options.ios?.sources),
      android = _locate(root, options.android?.sources),
      resources =
          _locate(root, [
            if (options.android?.resources case final path?) path,
          ]).map((entity) => Directory(entity.path)).firstOrNull,
      previews = {
        for (final MapEntry(key: size, value: (:light, :dark))
            in options.previews.entries)
          size: (
            light: _image(root, light),
            dark: dark == null ? null : _image(root, dark),
          ),
      } {
    for (final (platform, files) in [
      (options.ios, ios),
      (options.android, android),
    ]) {
      if (platform == null || !platform.isFlutter) continue;
      final source = (files.single as File).readAsStringSync();
      if (!RegExp(
        '\\bFuseWidget\\b[^;]*?\\bname:\\s*[\'"]${options.name}[\'"]',
      ).hasMatch(source)) {
        throw FormatException(
          "fuse_widgets: ${platform.sources.single} has no FuseWidget with name: '${options.name}'.",
        );
      }
    }
  }

  final Directory root;
  final WidgetOptions options;

  /// The iOS sources, or an empty list when iOS has no widget.
  final List<FileSystemEntity> ios;

  /// The Android sources, or an empty list when Android has no widget.
  final List<FileSystemEntity> android;

  final Directory? resources;

  /// The sample images of the widget gallery, by size.
  final Map<WidgetSize, ({File light, File? dark})> previews;

  String get name => options.name;
  String get target => options.target;

  /// The path of [entity] as seen from a native project folder nested [depth]
  /// levels below the app.
  String relative(FileSystemEntity entity, {int depth = 1}) => p.posix.joinAll([
    for (var i = 0; i < depth; i++) '..',
    ...p.split(p.relative(entity.path, from: root.path)),
  ]);
}

/// Flutter leaves the native code of dev dependencies out of release builds.
void _checkDependency(Directory root) {
  final file = File(p.join(root.path, 'pubspec.yaml'));
  if (!file.existsSync()) return;
  if (loadYaml(file.readAsStringSync()) case {
    'dev_dependencies': {'fuse_widgets': _},
  }) {
    throw const FormatException(
      'fuse_widgets: widgets drawn in Flutter, or with data, need the package at '
      'run time. '
      'Move fuse_widgets from dev_dependencies to dependencies.',
    );
  }
}

List<FileSystemEntity> _locate(Directory root, List<String>? paths) => [
  for (final path in paths ?? const <String>[])
    if (p.normalize(p.join(root.path, path)) case final absolute)
      if (!p.isWithin(root.path, absolute))
        throw FormatException('fuse_widgets: $path must be inside the app.')
      else
        switch (FileSystemEntity.typeSync(absolute)) {
          FileSystemEntityType.file => File(absolute),
          FileSystemEntityType.directory => Directory(absolute),
          _ => throw FormatException('fuse_widgets: $path does not exist.'),
        },
];

File _image(Directory root, String path) => switch (_locate(root, [path])) {
  [final File file] => file,
  _ => throw FormatException('fuse_widgets: preview $path must be a file.'),
};

const _ios = {'.swift', '.m', '.mm'};
const _android = {'.kt', '.java'};

/// Reads `ios` or `android`: a path, a list of paths, or a map with `source`.
Map<String, Object?>? _platform(
  Map<String, Object?> map,
  String key,
  Set<String> known,
) {
  final value = map[key];
  if (value == null) return null;
  if (value is! Map<Object?, Object?>) return {'source': value};
  final section = value.cast<String, Object?>();
  _knownKeys(section, key, {'source', ...known});
  return section;
}

List<String> _sources(
  Map<String, Object?> section,
  String owner, {
  required String native,
  required Set<String> other,
}) {
  final value = section['source'];
  final paths = value is List<Object?> ? value : [value];
  if (paths.isEmpty ||
      paths.any((path) => path is! String || path.trim().isEmpty)) {
    throw FormatException(
      'fuse_widgets: $owner needs the path of a .dart or $native file.',
    );
  }
  final sources = paths.cast<String>();
  for (final source in sources) {
    final extension = p.extension(source);
    if (other.contains(extension)) {
      throw FormatException(
        'fuse_widgets: $owner cannot use $source. Use a .dart or $native file.',
      );
    }
    if (extension == '.dart' && sources.length > 1) {
      throw FormatException(
        'fuse_widgets: $owner must be one .dart file or native files, not both.',
      );
    }
  }
  return sources;
}

/// Reads `data`: one name or a list of them.
List<String> _data(Object? value, String owner) {
  if (value == null) return const [];
  final names = value is List<Object?> ? value : [value];
  if (names.isEmpty ||
      names.any(
        (name) =>
            name is! String ||
            !RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(name),
      )) {
    throw FormatException(
      'fuse_widgets: data in $owner must be a name, or a list of names, with '
      'letters, digits and underscores.',
    );
  }
  return {...names.cast<String>()}.toList();
}

Map<String, String> _buildSettings(Map<String, Object?> map, String owner) {
  final value = map['buildSettings'] ?? const <String, Object?>{};
  if (value is! Map<Object?, Object?>) {
    throw FormatException(
      'fuse_widgets: buildSettings in $owner must be a map.',
    );
  }
  return {for (final entry in value.entries) '${entry.key}': '${entry.value}'};
}

/// Reads `iosBundle`: a name, or a map with `name`.
BundleOptions? _bundle(Object? value, List<WidgetOptions> widgets) {
  if (value == null) return null;
  final map =
      value is Map<Object?, Object?>
          ? value.cast<String, Object?>()
          : {'name': value};
  _knownKeys(map, 'iosBundle', {'name', 'deploymentTarget', 'buildSettings'});
  final name = _string(map, 'name', 'iosBundle');
  if (name == null || !RegExp(r'^[A-Za-z][A-Za-z0-9]*$').hasMatch(name)) {
    throw FormatException(
      'fuse_widgets: iosBundle needs a name with letters and digits, found "$name".',
    );
  }
  for (final widget in widgets) {
    if (widget.ios case IosOptions(
      :final deploymentTarget,
      :final buildSettings,
    ) when deploymentTarget != null || buildSettings.isNotEmpty) {
      throw FormatException(
        'fuse_widgets: ${widget.name} shares its extension. Set '
        'deploymentTarget and buildSettings in iosBundle.',
      );
    }
    if (widget.ios != null && widget.target == name) {
      throw FormatException(
        'fuse_widgets: iosBundle and a widget are both named $name.',
      );
    }
  }
  return (
    name: name,
    deploymentTarget: map['deploymentTarget']?.toString(),
    buildSettings: _buildSettings(map, 'iosBundle'),
  );
}

List<WidgetSize> _sizes(Object? value, String owner) {
  if (value == null) return const [WidgetSize.small, WidgetSize.medium];
  final names = WidgetSize.values.asNameMap();
  if (value is! List<Object?> ||
      value.isEmpty ||
      value.any((size) => !names.containsKey(size))) {
    throw FormatException(
      'fuse_widgets: sizes in $owner must list ${names.keys.join(', ')}.',
    );
  }
  return [for (final size in value.toSet()) names[size]!];
}

/// Reads `preview`: one image for the first size, or a map with one per size.
Map<WidgetSize, PreviewOptions> _previews(
  Object? value,
  List<WidgetSize> sizes,
  String owner,
) {
  if (value == null) return const {};
  if (value is! Map<Object?, Object?> || value.containsKey('light')) {
    return {sizes.first: _preview(value, '$owner.preview')};
  }
  final map = value.cast<String, Object?>();
  _knownKeys(map, '$owner.preview', {for (final size in sizes) size.name});
  return {
    for (final size in sizes)
      if (map.containsKey(size.name))
        size: _preview(map[size.name], '$owner.preview.${size.name}'),
  };
}

/// Reads a path, or a map with `light` and an optional `dark` path.
PreviewOptions _preview(Object? value, String owner) {
  final map =
      value is Map<Object?, Object?>
          ? value.cast<String, Object?>()
          : {'light': value};
  _knownKeys(map, owner, {'light', 'dark'});
  final light = _string(map, 'light', owner);
  final dark = _string(map, 'dark', owner);
  if (light == null ||
      [
        light,
        dark,
      ].nonNulls.any((path) => p.extension(path).toLowerCase() != '.png')) {
    throw FormatException('fuse_widgets: $owner needs the path of a PNG file.');
  }
  return (light: light, dark: dark);
}

String? _string(Map<String, Object?> map, String key, String owner) {
  final value = map[key];
  if (value == null) return null;
  if (value is String && value.trim().isNotEmpty) return value;
  throw FormatException('fuse_widgets: $key in $owner must be a string.');
}

void _knownKeys(Map<String, Object?> map, String owner, Set<String> known) {
  final unknown = map.keys.where((key) => !known.contains(key));
  if (unknown.isNotEmpty) {
    throw FormatException(
      'fuse_widgets: unknown ${unknown.join(', ')} in $owner. Supported: ${known.join(', ')}.',
    );
  }
}
