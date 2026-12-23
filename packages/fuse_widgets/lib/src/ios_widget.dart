import 'dart:convert';
import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;

import 'ios_template.dart';
import 'widget_options.dart';

/// Marks every Xcode object this plugin owns. Changing it would leave the
/// widgets of an existing project behind.
const _idPrefix = 'F05EF05E';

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
    final sources = IosSources.collect(
      widget.root,
      widget.ios,
      owner: 'fuse_widgets: ${widget.name}',
    );
    compiled.addAll(sources.compiled);
    resources.addAll(sources.resources);
    infoPlist = sources.infoPlist;
    entitlements = sources.entitlements;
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
}

final class _WidgetProject {
  _WidgetProject(Pbxproj project, this.config)
    : _xcode = XcodeEditor(
        project,
        owner: 'fuse_widgets',
        target: config.ios.target,
        idPrefix: _idPrefix,
      );

  final XcodeEditor _xcode;
  final FuseConfig config;

  MapPbx get _root => _xcode.root;
  MapPbx get _app => _xcode.app;

  void attach(List<_IosSources> widgets) {
    _xcode.removeOwned();
    for (final widget in widgets) {
      _attach(widget);
    }
  }

  void _attach(_IosSources widget) {
    final name = widget.name;
    if (_xcode.targets.any(
      (target) => XcodeEditor.value(target, 'name') == name,
    )) {
      throw FormatException(
        'fuse_widgets: the Xcode project already has a target named $name.',
      );
    }
    final id = _xcode.ids(name);

    final group = _xcode.addGroup(id('group'), name);

    MapPbx phase(String type, String label, List<String> files) {
      final phase = _xcode.add(type, id(type), label, [
        XcodeEditor.entry('buildActionMask', '2147483647'),
        XcodeEditor.list('files', []),
        XcodeEditor.entry('runOnlyForDeploymentPostprocessing', '0'),
      ]);
      for (final path in files) {
        _xcode.addFile(group, phase, path, label: label, id: id);
      }
      return phase;
    }

    final phases = [
      phase('PBXSourcesBuildPhase', 'Sources', widget.compiled),
      phase('PBXFrameworksBuildPhase', 'Frameworks', const []),
      phase('PBXResourcesBuildPhase', 'Resources', widget.resources),
    ];
    for (final path in [widget.infoPlist, widget.entitlements].nonNulls) {
      _xcode
          .listOf(group, 'children')
          .add(XcodeEditor.ref(_xcode.addReference(id('file:$path'), path)));
    }

    final product = _xcode
        .add('PBXFileReference', id('product'), '$name.appex', [
          XcodeEditor.entry('explicitFileType', 'wrapper.app-extension'),
          XcodeEditor.entry('includeInIndex', '0'),
          XcodeEditor.entry('path', '$name.appex'),
          XcodeEditor.entry('sourceTree', 'BUILT_PRODUCTS_DIR'),
        ]);
    _xcode
        .listOf(
          _xcode.object(XcodeEditor.value(_root, 'productRefGroup')!),
          'children',
        )
        .add(XcodeEditor.ref(product));

    final target = _xcode.add('PBXNativeTarget', id('target'), name, [
      XcodeEditor.link('buildConfigurationList', _configurations(widget, id)),
      XcodeEditor.list('buildPhases', phases),
      XcodeEditor.list('buildRules', []),
      XcodeEditor.list('dependencies', []),
      XcodeEditor.entry('name', name),
      XcodeEditor.entry('productName', name),
      XcodeEditor.link('productReference', product),
      XcodeEditor.entry('productType', 'com.apple.product-type.app-extension'),
    ]);
    _xcode.listOf(_root, 'targets').add(XcodeEditor.ref(target));

    final proxy = _xcode
        .add('PBXContainerItemProxy', id('proxy'), 'PBXContainerItemProxy', [
          XcodeEditor.entry('containerPortal', _root.uuid),
          XcodeEditor.entry('proxyType', '1'),
          XcodeEditor.entry('remoteGlobalIDString', target.uuid),
          XcodeEditor.entry('remoteInfo', name),
        ]);
    final dependency = _xcode.add(
      'PBXTargetDependency',
      id('dependency'),
      'PBXTargetDependency',
      [
        XcodeEditor.link('target', target),
        XcodeEditor.link('targetProxy', proxy),
      ],
    );
    _xcode.listOf(_app, 'dependencies').add(XcodeEditor.ref(dependency));

    final embed = _embedExtensions();
    final embedded = _xcode.addBuildFile(
      id('embed'),
      product,
      XcodeEditor.value(embed, 'name') ?? 'Embed Foundation Extensions',
      attributes: const ['RemoveHeadersOnCopy'],
    );
    _xcode.listOf(embed, 'files').add(XcodeEditor.ref(embedded));
  }

  /// Mirrors every app configuration, so flavors keep matching names.
  MapPbx _configurations(_IosSources widget, String Function(String) id) {
    final options = widget.widget.options;
    final ios = options.ios!;
    final generated = _xcode.objects.where(
      (object) =>
          XcodeEditor.value(object, 'isa') == 'PBXFileReference' &&
          (XcodeEditor.value(object, 'path') ?? '').endsWith(
            'Generated.xcconfig',
          ),
    );
    final target = ios.deploymentTarget ?? config.iosDeploymentTarget;
    final configurations = [
      for (final app in _configurationsOf(_app))
        if (app.find<MapPbx>('buildSettings') case final settings?)
          _xcode.add(
            'XCBuildConfiguration',
            id('configuration:${XcodeEditor.value(app, 'name')}'),
            XcodeEditor.value(app, 'name')!,
            [
              if (generated.firstOrNull case final base?)
                XcodeEditor.link('baseConfigurationReference', base),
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
                                XcodeEditor.value(settings, 'DEVELOPMENT_TEAM')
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
                            '${XcodeEditor.value(settings, 'PRODUCT_BUNDLE_IDENTIFIER') ?? config.ios.bundleIdentifier}.${widget.name}',
                        'PRODUCT_NAME': r'$(TARGET_NAME)',
                        'SKIP_INSTALL': 'YES',
                        'SWIFT_VERSION':
                            XcodeEditor.value(settings, 'SWIFT_VERSION') ??
                            '5.0',
                        if (XcodeEditor.value(
                              settings,
                              'TARGETED_DEVICE_FAMILY',
                            )
                            case final family?)
                          'TARGETED_DEVICE_FAMILY': family,
                        ...ios.buildSettings,
                      }.entries)
                    XcodeEditor.entry(entry.key, entry.value),
                ],
              ),
              XcodeEditor.entry('name', XcodeEditor.value(app, 'name')!),
            ],
          ),
    ];
    return _xcode.add(
      'XCConfigurationList',
      id('configurations'),
      'Build configuration list for PBXNativeTarget "${widget.name}"',
      [
        XcodeEditor.list('buildConfigurations', configurations),
        XcodeEditor.entry('defaultConfigurationIsVisible', '0'),
        XcodeEditor.entry('defaultConfigurationName', 'Release'),
      ],
    );
  }

  /// The phase that copies extensions into the app. It has to run before
  /// Flutter's Thin Binary script, or Xcode reports a dependency cycle.
  MapPbx _embedExtensions() {
    final phases = _xcode.listOf(_app, 'buildPhases');
    final existing =
        _xcode
            .linked(_app, 'buildPhases')
            .where(
              (phase) =>
                  XcodeEditor.value(phase, 'isa') == 'PBXCopyFilesBuildPhase' &&
                  XcodeEditor.value(phase, 'dstSubfolderSpec') == _embedPhase,
            )
            .firstOrNull;
    if (existing != null) return existing;
    const label = 'Embed Foundation Extensions';
    final phase = _xcode
        .add('PBXCopyFilesBuildPhase', _xcode.ids('app')('embed'), label, [
          XcodeEditor.entry('buildActionMask', '2147483647'),
          XcodeEditor.entry('dstPath', ''),
          XcodeEditor.entry('dstSubfolderSpec', _embedPhase),
          XcodeEditor.list('files', []),
          XcodeEditor.entry('name', label),
          XcodeEditor.entry('runOnlyForDeploymentPostprocessing', '0'),
        ]);
    final thin = _xcode
        .linked(_app, 'buildPhases')
        .toList()
        .indexWhere(
          (phase) => XcodeEditor.value(phase, 'name') == 'Thin Binary',
        );
    phases.insert(thin < 0 ? phases.length : thin, XcodeEditor.ref(phase));
    return phase;
  }

  Iterable<MapPbx> _configurationsOf(MapPbx target) => _xcode.linked(
    _xcode.object(XcodeEditor.value(target, 'buildConfigurationList')!),
    'buildConfigurations',
  );
}
