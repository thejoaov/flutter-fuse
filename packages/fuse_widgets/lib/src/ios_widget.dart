import 'dart:convert';
import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;

import 'ios_template.dart';
import 'widget_options.dart';

/// Marks every Xcode object this plugin owns, so a repeated run replaces them.
const _owner = 'F05EF05E';

const _embedPhase = '13';

/// Adds one WidgetKit extension target per widget with iOS sources.
void attachIosWidgets(
  Pbxproj project,
  List<WidgetSource> widgets,
  FuseConfig config,
) => _WidgetProject(project, config).attach(_iosSources(widgets));

/// Tells the app which Flutter widgets it draws and where to store them.
void describeIosWidgets(
  Map<String, Object?> infoPlist,
  WidgetsOptions options,
) {
  const key = 'FuseWidgets';
  final sizes = {
    for (final widget in options.widgets)
      if (widget.ios?.isFlutter ?? false)
        widget.name: [for (final size in widget.sizes) size.name],
  };
  if (sizes.isEmpty) {
    infoPlist.remove(key);
  } else {
    infoPlist[key] = {'appGroup': options.appGroup!, 'sizes': sizes};
  }
}

/// Writes the files the extension targets refer to.
void writeIosSupportFiles(
  Directory native,
  List<WidgetSource> widgets,
  String? appGroup,
) {
  for (final sources in _iosSources(widgets)) {
    void write(String path, String content) =>
        File(p.join(native.path, path))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(content);
    if (sources.infoPlist == null) {
      write(
        sources.generatedInfoPlist,
        _plist('''
	<key>NSExtension</key>
	<dict>
		<key>NSExtensionPointIdentifier</key>
		<string>com.apple.widgetkit-extension</string>
	</dict>'''),
      );
    }
    if (sources.entitlements == null) {
      write(
        sources.generatedEntitlements,
        _plist(
          appGroup == null
              ? ''
              : '''
	<key>com.apple.security.application-groups</key>
	<array>
		<string>${const HtmlEscape(HtmlEscapeMode.element).convert(appGroup)}</string>
	</array>''',
        ),
      );
    }
    if (sources.isFlutter) {
      write(
        sources.generatedSwift,
        flutterWidgetSwift(sources.widget.options, appGroup: appGroup!),
      );
      for (final MapEntry(:key, :value) in sources.previews.entries) {
        value.copySync(p.join(native.path, key));
      }
    }
  }
}

String _plist(String body) => '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
$body
</dict>
</plist>
''';

List<_IosSources> _iosSources(List<WidgetSource> widgets) => [
  for (final widget in widgets)
    if (widget.ios.isNotEmpty) _IosSources(widget),
];

/// The iOS part of a widget, sorted by how Xcode builds each file.
final class _IosSources {
  _IosSources(this.widget) {
    if (isFlutter) {
      compiled.add(generatedSwift);
      resources.addAll(previews.keys);
      return;
    }
    widget.ios.forEach(_collect);
    if (!compiled.any((file) => file.endsWith('.swift'))) {
      throw FormatException(
        'fuse_widgets: ${widget.name}.ios has no Swift files.',
      );
    }
  }

  final WidgetSource widget;
  final compiled = <String>[];
  final resources = <String>[];
  String? infoPlist;
  String? entitlements;

  bool get isFlutter => widget.options.ios!.isFlutter;
  String get name => widget.target;
  String get generatedInfoPlist => '$name/Info.plist';
  String get generatedEntitlements => '$name/$name.entitlements';
  String get generatedSwift => '$name/$name.swift';

  /// The sample images by the path the extension target has them at.
  late final previews = {
    for (final MapEntry(key: size, value: (:light, :dark))
        in widget.previews.entries) ...{
      '$name/preview_${size.name}_light.png': light,
      if (dark != null) '$name/preview_${size.name}_dark.png': dark,
    },
  };

  void _collect(FileSystemEntity entry) {
    final name = p.basename(entry.path);
    final extension = p.extension(name);
    if (name.startsWith('.') || _ignored.contains(extension)) return;
    final path = widget.relative(entry);
    if (extension == '.lproj') {
      throw FormatException(
        'fuse_widgets: ${widget.name} uses $name. Localize the widget with an .xcstrings catalog.',
      );
    }
    if (entry is Directory && !_bundles.contains(extension)) {
      final children = entry.listSync(followLinks: false)
        ..sort((a, b) => a.path.compareTo(b.path));
      children.forEach(_collect);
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

  /// Files of a feature folder that never belong to a widget extension.
  static const _ignored = {'.dart', '.kt', '.java', '.xml', '.md'};
}

final class _WidgetProject {
  _WidgetProject(this.project, this.config)
    : _objects =
          project.find<MapPbx>('objects') ??
          (throw const FormatException(
            'fuse_widgets: the Xcode project has no objects.',
          ));

  final Pbxproj project;
  final FuseConfig config;
  final MapPbx _objects;

  late final MapPbx _root = _object(_text(project['rootObject'])!);
  late final MapPbx _app = _findApp();

  void attach(List<_IosSources> widgets) {
    _removeOwned();
    for (final widget in widgets) {
      _attach(widget);
    }
  }

  void _attach(_IosSources widget) {
    final name = widget.name;
    if (_targets.any((target) => _value(target, 'name') == name)) {
      throw FormatException(
        'fuse_widgets: the Xcode project already has a target named $name.',
      );
    }
    final id = _ids(name);

    final group = _add('PBXGroup', id('group'), name, [
      _list('children', []),
      _entry('name', name),
      _entry('sourceTree', '<group>'),
    ]);
    _listOf(_object(_value(_root, 'mainGroup')!), 'children').add(_ref(group));

    MapPbx phase(String type, String label, List<String> files) {
      final phase = _add(type, id(type), label, [
        _entry('buildActionMask', '2147483647'),
        _list('files', []),
        _entry('runOnlyForDeploymentPostprocessing', '0'),
      ]);
      for (final path in files) {
        final file = _file(id('file:$path'), path);
        _listOf(group, 'children').add(_ref(file));
        _listOf(
          phase,
          'files',
        ).add(_ref(_buildFile(id('build:$path'), file, label)));
      }
      return phase;
    }

    final phases = [
      phase('PBXSourcesBuildPhase', 'Sources', widget.compiled),
      phase('PBXFrameworksBuildPhase', 'Frameworks', const []),
      phase('PBXResourcesBuildPhase', 'Resources', widget.resources),
    ];
    for (final path in [widget.infoPlist, widget.entitlements].nonNulls) {
      _listOf(group, 'children').add(_ref(_file(id('file:$path'), path)));
    }

    final product = _add('PBXFileReference', id('product'), '$name.appex', [
      _entry('explicitFileType', 'wrapper.app-extension'),
      _entry('includeInIndex', '0'),
      _entry('path', '$name.appex'),
      _entry('sourceTree', 'BUILT_PRODUCTS_DIR'),
    ]);
    _listOf(
      _object(_value(_root, 'productRefGroup')!),
      'children',
    ).add(_ref(product));

    final target = _add('PBXNativeTarget', id('target'), name, [
      _link('buildConfigurationList', _configurations(widget, id)),
      _list('buildPhases', phases),
      _list('buildRules', []),
      _list('dependencies', []),
      _entry('name', name),
      _entry('productName', name),
      _link('productReference', product),
      _entry('productType', 'com.apple.product-type.app-extension'),
    ]);
    _listOf(_root, 'targets').add(_ref(target));

    final proxy =
        _add('PBXContainerItemProxy', id('proxy'), 'PBXContainerItemProxy', [
          _entry('containerPortal', _root.uuid),
          _entry('proxyType', '1'),
          _entry('remoteGlobalIDString', target.uuid),
          _entry('remoteInfo', name),
        ]);
    final dependency = _add(
      'PBXTargetDependency',
      id('dependency'),
      'PBXTargetDependency',
      [_link('target', target), _link('targetProxy', proxy)],
    );
    _listOf(_app, 'dependencies').add(_ref(dependency));

    final embed = _embedExtensions();
    final embedded = _buildFile(
      id('embed'),
      product,
      _value(embed, 'name') ?? 'Embed Foundation Extensions',
      settings: true,
    );
    _listOf(embed, 'files').add(_ref(embedded));
  }

  /// Mirrors every app configuration, so flavors keep matching names.
  MapPbx _configurations(_IosSources widget, String Function(String) id) {
    final options = widget.widget.options;
    final ios = options.ios!;
    final generated = _all.where(
      (object) =>
          _value(object, 'isa') == 'PBXFileReference' &&
          (_value(object, 'path') ?? '').endsWith('Generated.xcconfig'),
    );
    final target = ios.deploymentTarget ?? config.iosDeploymentTarget;
    final configurations = [
      for (final app in _configurationsOf(_app))
        if (app.find<MapPbx>('buildSettings') case final settings?)
          _add(
            'XCBuildConfiguration',
            id('configuration:${_value(app, 'name')}'),
            _value(app, 'name')!,
            [
              if (generated.firstOrNull case final base?)
                _link('baseConfigurationReference', base),
              MapPbx(
                uuid: 'buildSettings',
                children: [
                  for (final entry
                      in {
                        'APPLICATION_EXTENSION_API_ONLY': 'YES',
                        'CODE_SIGN_ENTITLEMENTS':
                            widget.entitlements ?? widget.generatedEntitlements,
                        'CODE_SIGN_STYLE': 'Automatic',
                        'CURRENT_PROJECT_VERSION':
                            config.ios.buildNumber ??
                            r'$(FLUTTER_BUILD_NUMBER)',
                        if (config.ios.appleTeamId ??
                                _value(settings, 'DEVELOPMENT_TEAM')
                            case final team?)
                          'DEVELOPMENT_TEAM': team,
                        'GENERATE_INFOPLIST_FILE': 'YES',
                        'INFOPLIST_FILE':
                            widget.infoPlist ?? widget.generatedInfoPlist,
                        'INFOPLIST_KEY_CFBundleDisplayName': options.title,
                        if (target != null)
                          'IPHONEOS_DEPLOYMENT_TARGET': target,
                        'LD_RUNPATH_SEARCH_PATHS':
                            r'$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks',
                        'MARKETING_VERSION':
                            config.ios.version ??
                            config.version ??
                            r'$(FLUTTER_BUILD_NAME)',
                        'PRODUCT_BUNDLE_IDENTIFIER':
                            '${_value(settings, 'PRODUCT_BUNDLE_IDENTIFIER') ?? config.ios.bundleIdentifier}.${widget.name}',
                        'PRODUCT_NAME': r'$(TARGET_NAME)',
                        'SKIP_INSTALL': 'YES',
                        'SWIFT_VERSION':
                            _value(settings, 'SWIFT_VERSION') ?? '5.0',
                        if (_value(settings, 'TARGETED_DEVICE_FAMILY')
                            case final family?)
                          'TARGETED_DEVICE_FAMILY': family,
                        ...ios.buildSettings,
                      }.entries)
                    _entry(entry.key, entry.value),
                ],
              ),
              _entry('name', _value(app, 'name')!),
            ],
          ),
    ];
    return _add(
      'XCConfigurationList',
      id('configurations'),
      'Build configuration list for PBXNativeTarget "${widget.name}"',
      [
        _list('buildConfigurations', configurations),
        _entry('defaultConfigurationIsVisible', '0'),
        _entry('defaultConfigurationName', 'Release'),
      ],
    );
  }

  /// The phase that copies extensions into the app. It has to run before
  /// Flutter's Thin Binary script, or Xcode reports a dependency cycle.
  MapPbx _embedExtensions() {
    final phases = _listOf(_app, 'buildPhases');
    final existing =
        _linked(_app, 'buildPhases')
            .where(
              (phase) =>
                  _value(phase, 'isa') == 'PBXCopyFilesBuildPhase' &&
                  _value(phase, 'dstSubfolderSpec') == _embedPhase,
            )
            .firstOrNull;
    if (existing != null) return existing;
    const label = 'Embed Foundation Extensions';
    final phase = _add('PBXCopyFilesBuildPhase', _ids('app')('embed'), label, [
      _entry('buildActionMask', '2147483647'),
      _entry('dstPath', ''),
      _entry('dstSubfolderSpec', _embedPhase),
      _list('files', []),
      _entry('name', label),
      _entry('runOnlyForDeploymentPostprocessing', '0'),
    ]);
    final thin = _linked(
      _app,
      'buildPhases',
    ).toList().indexWhere((phase) => _value(phase, 'name') == 'Thin Binary');
    phases.insert(thin < 0 ? phases.length : thin, _ref(phase));
    return phase;
  }

  void _removeOwned() {
    for (final object in _all.toList()) {
      for (final list in object.childrenList.whereType<ListPbx>()) {
        for (final element in list.map((element) => element).toList()) {
          if (element.value.startsWith(_owner)) list.remove(element);
        }
      }
    }
    for (final container in [
      _objects,
      ..._objects.childrenList.whereType<SectionPbx>(),
    ]) {
      for (final object in container.childrenList.toList()) {
        if (object.uuid.startsWith(_owner)) container.remove(object.uuid);
      }
    }
  }

  Iterable<MapPbx> get _all sync* {
    for (final child in _objects.childrenList) {
      if (child is MapPbx) yield child;
      if (child is SectionPbx) yield* child.childrenList.whereType<MapPbx>();
    }
  }

  MapPbx _object(String id) => _all.firstWhere(
    (object) => object.uuid == id,
    orElse:
        () => throw FormatException('fuse_widgets: missing Xcode object $id.'),
  );

  Iterable<MapPbx> get _targets => _linked(_root, 'targets');

  MapPbx _findApp() {
    final apps =
        _targets
            .where(
              (target) =>
                  _value(target, 'productType') ==
                  'com.apple.product-type.application',
            )
            .toList();
    final name = config.ios.target ?? 'Runner';
    return apps.where((app) => _value(app, 'name') == name).firstOrNull ??
        (apps.length == 1
            ? apps.single
            : throw FormatException(
              'fuse_widgets: no application target named $name. Set ios.target.',
            ));
  }

  Iterable<MapPbx> _configurationsOf(MapPbx target) => _linked(
    _object(_value(target, 'buildConfigurationList')!),
    'buildConfigurations',
  );

  Iterable<MapPbx> _linked(MapPbx object, String key) =>
      _listOf(object, key).map((element) => _object(element.value));

  ListPbx _listOf(MapPbx object, String key) {
    final list = object.find<ListPbx>(key);
    if (list != null) return list;
    final created = ListPbx(key, []);
    object.add(created);
    return created;
  }

  MapPbx _add(
    String type,
    String id,
    String comment,
    List<NamedComponent> fields,
  ) {
    final object = MapPbx(
      uuid: id,
      comment: comment,
      children: [_entry('isa', type), ...fields],
    );
    (_objects.find<SectionPbx>(type) ?? _objects).add(object);
    return object;
  }

  MapPbx _file(String id, String path) =>
      _add('PBXFileReference', id, p.posix.basename(path), [
        _entry(
          'lastKnownFileType',
          _fileTypes[p.posix.extension(path)] ?? 'file',
        ),
        _entry('name', p.posix.basename(path)),
        _entry('path', path),
        _entry('sourceTree', 'SOURCE_ROOT'),
      ]);

  MapPbx _buildFile(
    String id,
    MapPbx file,
    String phase, {
    bool settings = false,
  }) => _add('PBXBuildFile', id, '${file.comment} in $phase', [
    _link('fileRef', file),
    if (settings)
      MapPbx(
        uuid: 'settings',
        children: [
          ListPbx('ATTRIBUTES', [ElementOfListPbx('RemoveHeadersOnCopy')]),
        ],
      ),
  ]);

  static const _fileTypes = {
    '.swift': 'sourcecode.swift',
    '.m': 'sourcecode.c.objc',
    '.mm': 'sourcecode.cpp.objcpp',
    '.c': 'sourcecode.c.c',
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

ElementOfListPbx _ref(MapPbx object) =>
    ElementOfListPbx(object.uuid, comment: object.comment);

MapEntryPbx<VarPbx> _link(String key, MapPbx object) =>
    MapEntryPbx(key, VarPbx(object.uuid), comment: object.comment);

ListPbx _list(String key, List<MapPbx> objects) =>
    ListPbx(key, [for (final object in objects) _ref(object)]);

MapEntryPbx<VarPbx> _entry(String key, String value) => MapEntryPbx(
  RegExp(r'^[A-Za-z0-9_./]+$').hasMatch(key) ? key : jsonEncode(key),
  VarPbx(
    RegExp(r'^[A-Za-z0-9_./]+$').hasMatch(value) ? value : jsonEncode(value),
  ),
);

String? _value(MapPbx object, String key) => _text(object[key]);

String? _text(NamedComponent? component) {
  if (component is! MapEntryPbx || component.value is! VarPbx) return null;
  final value = (component.value as VarPbx).value;
  if (value.length < 2 || !value.startsWith('"') || !value.endsWith('"')) {
    return value;
  }
  return value
      .substring(1, value.length - 1)
      .replaceAllMapped(RegExp(r'\\(.)'), (match) => match.group(1)!);
}

/// Stable 24-digit object IDs, so regenerating a project gives the same file.
String Function(String) _ids(String scope) => (role) {
  String hash(String text, int seed) {
    var value = 0x811c9dc5 ^ seed;
    for (final byte in utf8.encode(text)) {
      value = ((value ^ byte) * 0x01000193) & 0xffffffff;
    }
    return value.toRadixString(16).padLeft(8, '0').toUpperCase();
  }

  final text = '$scope/$role';
  return '$_owner${hash(text, 0)}${hash(text, 1)}';
};
