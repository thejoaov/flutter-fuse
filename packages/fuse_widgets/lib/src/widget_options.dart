import 'dart:io';

import 'package:path/path.dart' as p;

/// The options accepted by the plugin registration.
final class WidgetsOptions {
  const WidgetsOptions({this.appGroup, this.schema, this.widgets = const []});

  factory WidgetsOptions.parse(Map<String, Object?> options) {
    _knownKeys(options, 'options', {'appGroup', 'schema', 'widgets'});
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
    final schema = _string(options, 'schema', 'options');
    if (widgets.isEmpty && schema == null) {
      throw const FormatException(
        'fuse_widgets: list at least one folder under widgets, or set schema.',
      );
    }
    final names = <String>{};
    for (final widget in widgets) {
      if (!names.add(widget.name.toLowerCase())) {
        throw FormatException(
          'fuse_widgets: two widgets are named ${widget.name}. Set name on one of them.',
        );
      }
    }
    return WidgetsOptions(appGroup: appGroup, schema: schema, widgets: widgets);
  }

  /// The App Group shared by the app and its widget extensions.
  final String? appGroup;

  /// A `home_widget_generator` schema file or folder.
  final String? schema;

  final List<WidgetOptions> widgets;

  /// Locates the native sources of every widget.
  List<WidgetSource> resolve(Directory root) => [
    for (final widget in widgets) WidgetSource(root, widget),
  ];
}

/// One entry of the `widgets` list.
final class WidgetOptions {
  const WidgetOptions._({
    required this.path,
    required this.name,
    this.displayName,
    this.deploymentTarget,
    this.buildSettings = const {},
    this.receiver,
    this.info,
  });

  factory WidgetOptions._parse(Object? entry) {
    final map = switch (entry) {
      final String path => <String, Object?>{'path': path},
      final Map<Object?, Object?> map => map.cast<String, Object?>(),
      _ =>
        throw const FormatException(
          'fuse_widgets: each widget must be a folder path or a map with path.',
        ),
    };
    _knownKeys(map, 'widgets', {
      'path',
      'name',
      'displayName',
      'ios',
      'android',
    });
    final path = _string(map, 'path', 'widgets');
    if (path == null) {
      throw const FormatException('fuse_widgets: a widget has no path.');
    }
    final name = _string(map, 'name', path) ?? _defaultName(path);
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9]*$').hasMatch(name)) {
      throw FormatException(
        'fuse_widgets: "$name" is not a valid widget name. Use letters and digits.',
      );
    }
    final ios = _section(map, 'ios', {'deploymentTarget', 'buildSettings'});
    final android = _section(map, 'android', {'receiver', 'info'});
    final buildSettings = ios['buildSettings'] ?? const <String, Object?>{};
    if (buildSettings is! Map<Object?, Object?>) {
      throw const FormatException(
        'fuse_widgets: ios.buildSettings must be a map.',
      );
    }
    return WidgetOptions._(
      path: path,
      name: name,
      displayName: _string(map, 'displayName', path),
      deploymentTarget: ios['deploymentTarget']?.toString(),
      buildSettings: {
        for (final entry in buildSettings.entries)
          '${entry.key}': '${entry.value}',
      },
      receiver: _string(android, 'receiver', 'android'),
      info: _string(android, 'info', 'android'),
    );
  }

  /// The app-relative widget folder.
  final String path;

  /// The Xcode target name and the suffix of its bundle identifier.
  final String name;

  /// The name iOS shows for the extension.
  final String? displayName;

  /// Minimum iOS version of the extension.
  final String? deploymentTarget;

  /// Extra Xcode build settings for the extension target.
  final Map<String, String> buildSettings;

  /// The qualified Android receiver class.
  final String? receiver;

  /// The name of the `appwidget-provider` XML resource.
  final String? info;
}

/// The native sources found in a widget folder.
final class WidgetSource {
  WidgetSource(this.root, this.options)
    : directory = Directory(p.normalize(p.join(root.path, options.path))) {
    if (!p.isWithin(root.path, directory.path)) {
      throw FormatException(
        'fuse_widgets: ${options.path} must be a folder inside the app.',
      );
    }
    if (!directory.existsSync()) {
      throw FormatException(
        'fuse_widgets: widget folder ${options.path} does not exist.',
      );
    }
    if (ios == null && android == null) {
      throw FormatException(
        'fuse_widgets: ${options.path} needs an ios/ or an android/ folder.',
      );
    }
  }

  final Directory root;
  final WidgetOptions options;
  final Directory directory;

  String get name => options.name;

  Directory? get ios => _child(directory, 'ios');
  Directory? get android => _child(directory, 'android');

  /// The path of [entity] as seen from a native project folder nested [depth]
  /// levels below the app.
  String relative(FileSystemEntity entity, {int depth = 1}) => p.posix.joinAll([
    for (var i = 0; i < depth; i++) '..',
    ...p.split(p.relative(entity.path, from: root.path)),
  ]);
}

Directory? _child(Directory parent, String name) {
  final child = Directory(p.join(parent.path, name));
  return child.existsSync() ? child : null;
}

String _defaultName(String path) {
  final words = p.basename(p.normalize(path)).split(RegExp('[^A-Za-z0-9]+'));
  final name =
      words
          .where((word) => word.isNotEmpty)
          .map((word) => word[0].toUpperCase() + word.substring(1))
          .join();
  return name.endsWith('Widget') ? name : '${name}Widget';
}

Map<String, Object?> _section(
  Map<String, Object?> map,
  String key,
  Set<String> known,
) {
  final value = map[key];
  if (value == null) return const {};
  if (value is! Map<Object?, Object?>) {
    throw FormatException('fuse_widgets: $key must be a map.');
  }
  final section = value.cast<String, Object?>();
  _knownKeys(section, key, known);
  return section;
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
