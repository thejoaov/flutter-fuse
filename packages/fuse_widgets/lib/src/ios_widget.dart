import 'dart:convert';
import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;

import 'ios_data.dart';
import 'ios_template.dart';
import 'widget_options.dart';

/// Marks every Xcode object this plugin owns. Changing it would leave the
/// widgets of an existing project behind.
const _idPrefix = 'F05EF05E';

const _embedPhase = '13';

/// Adds the WidgetKit extension targets: one per widget with iOS sources, or
/// one for all of them with [WidgetsOptions.iosBundle].
void attachIosWidgets(
  Pbxproj project,
  List<WidgetSource> widgets,
  FuseConfig config, {
  BundleOptions? bundle,
}) => _WidgetProject(
  project,
  config,
).attach(_IosExtension.of(widgets, bundle: bundle));

/// Tells the app which Flutter widgets it draws, which native ones read its
/// data, and where to store both.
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
  final readers = <String, List<String>>{};
  for (final widget in options.widgets) {
    if (widget.ios?.isFlutter ?? true) continue;
    for (final name in widget.data) {
      (readers[name] ??= []).add(widget.name);
    }
  }
  if (sizes.isEmpty && readers.isEmpty) {
    infoPlist.remove(key);
  } else {
    infoPlist[key] = {
      'appGroup': options.appGroup!,
      'sizes': sizes,
      if (readers.isNotEmpty) 'data': readers,
    };
  }
}

/// Writes the files the extension targets refer to.
void writeIosSupportFiles(
  Directory native,
  List<WidgetSource> widgets,
  String? appGroup, {
  bool groupFromPlist = false,
  BundleOptions? bundle,
}) {
  for (final extension in _IosExtension.of(widgets, bundle: bundle)) {
    void write(String path, String content) =>
        File(p.join(native.path, path))
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(content);
    final variantGroup =
        groupFromPlist && extension.infoPlist == null && appGroup != null;
    if (extension.infoPlist == null) {
      write(
        extension.generatedInfoPlist,
        _plist('''
${variantGroup ? '<key>FuseWidgetGroup</key><string>${const HtmlEscape(HtmlEscapeMode.element).convert(appGroup)}</string>' : ''}
	<key>NSExtension</key>
	<dict>
		<key>NSExtensionPointIdentifier</key>
		<string>com.apple.widgetkit-extension</string>
	</dict>'''),
      );
    }
    if (extension.entitlements == null) {
      write(
        extension.generatedEntitlements,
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
    for (final MapEntry(:key, :value) in extension.swift(appGroup).entries) {
      write(
        key,
        variantGroup
            ? value.replaceAll(
              swiftString(appGroup),
              '(Bundle.main.object(forInfoDictionaryKey: "FuseWidgetGroup") as! String)',
            )
            : value,
      );
    }
    for (final MapEntry(:key, :value) in extension.previews.entries) {
      value.copySync(p.join(native.path, key));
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

/// One extension target, with its files sorted by how Xcode builds them.
final class _IosExtension {
  _IosExtension(
    this.widgets, {
    required this.all,
    required this.name,
    required this.title,
    required this.deploymentTarget,
    required this.buildSettings,
    required this.isBundle,
  }) {
    for (final widget in widgets) {
      if (widget.options.ios!.isFlutter) {
        compiled.add(_flutterSwift(widget));
        continue;
      }
      final sources = IosSources.collect(
        widget.root,
        widget.ios,
        owner: 'fuse_widgets: ${widget.name}',
      );
      if (!sources.compiled.any((file) => file.endsWith('.swift'))) {
        throw FormatException(
          'fuse_widgets: ${widget.name}.ios has no Swift files.',
        );
      }
      if (widget.options.data.isNotEmpty &&
          !_swift(widget).any((file) => file.contains('"${widget.name}"'))) {
        throw FormatException(
          'fuse_widgets: ${widget.name}.ios must use kind: "${widget.name}", '
          'so an update of its data can reload it.',
        );
      }
      // Widgets of one extension can list the same shared code.
      compiled.addAll(sources.compiled);
      resources.addAll(sources.resources);
      infoPlist ??= sources.infoPlist;
      entitlements ??= sources.entitlements;
    }
    resources.addAll(previews.keys);
    if (_readsData) compiled.add(_dataSwift);
    if (isBundle && !_hasOwnBundle) compiled.add(_bundleSwift);
  }

  static List<_IosExtension> of(
    List<WidgetSource> widgets, {
    BundleOptions? bundle,
  }) {
    final found = [
      for (final widget in widgets)
        if (widget.ios.isNotEmpty) widget,
    ];
    if (bundle != null) {
      if (found.isEmpty) return const [];
      return [
        _IosExtension(
          found,
          all: found,
          name: bundle.name,
          title: bundle.name,
          deploymentTarget: bundle.deploymentTarget,
          buildSettings: bundle.buildSettings,
          isBundle: true,
        ),
      ];
    }
    return [
      for (final widget in found)
        _IosExtension(
          [widget],
          all: found,
          name: widget.target,
          title: widget.options.title,
          deploymentTarget: widget.options.ios!.deploymentTarget,
          buildSettings: widget.options.ios!.buildSettings,
          isBundle: false,
        ),
    ];
  }

  final List<WidgetSource> widgets;

  /// The iOS widgets of the app, in this extension or in another.
  final List<WidgetSource> all;

  /// The Xcode target name and the suffix of its bundle identifier.
  final String name;
  final String title;
  final String? deploymentTarget;
  final Map<String, String> buildSettings;
  final bool isBundle;

  final compiled = <String>{};
  final resources = <String>{};
  String? infoPlist;
  String? entitlements;

  String get generatedInfoPlist => '$name/Info.plist';
  String get generatedEntitlements => '$name/$name.entitlements';
  String get _dataSwift => '$name/FuseWidgetData.swift';
  String get _bundleSwift => '$name/$name.swift';
  String _flutterSwift(WidgetSource widget) => '$name/${widget.target}.swift';

  bool get _readsData => widgets.any(
    (widget) =>
        !widget.options.ios!.isFlutter && widget.options.data.isNotEmpty,
  );

  /// The generated Swift files, by path in the native project.
  Map<String, String> swift(String? appGroup) => {
    for (final widget in widgets)
      if (widget.options.ios!.isFlutter)
        _flutterSwift(widget): flutterWidgetSwift(
          widget.options,
          appGroup: appGroup!,
          previews: _previewPrefix(widget),
          main: !isBundle,
        ),
    // Every extension reloads the widgets of the others too.
    if (_readsData)
      _dataSwift: widgetDataSwift(
        all.map((widget) => widget.options),
        appGroup: appGroup!,
      ),
    if (isBundle && !_hasOwnBundle)
      _bundleSwift: widgetBundleSwift(name, _structs()),
  };

  /// The sample images by the path the extension target has them at.
  late final previews = {
    for (final widget in widgets)
      if (widget.options.ios!.isFlutter)
        for (final MapEntry(key: size, value: (:light, :dark))
            in widget.previews.entries) ...{
          '$name/${_previewPrefix(widget)}_${size.name}_light.png': light,
          if (dark != null)
            '$name/${_previewPrefix(widget)}_${size.name}_dark.png': dark,
        },
  };

  String _previewPrefix(WidgetSource widget) =>
      isBundle ? 'preview_${widget.name}' : 'preview';

  /// Whether the app has its own `@main` bundle, to choose the order or add
  /// something else to it.
  late final _hasOwnBundle = () {
    final files = {
      for (final widget in widgets)
        if (!widget.options.ios!.isFlutter) ..._swift(widget),
    };
    final entries = [
      for (final file in files)
        for (final match in RegExp(
          r'^[ \t]*@main\b[^{]*',
          multiLine: true,
        ).allMatches(file))
          match[0]!,
    ];
    if (entries.isEmpty) return false;
    if (entries.length == 1 && entries.single.contains('WidgetBundle')) {
      return true;
    }
    throw FormatException(
      'fuse_widgets: remove @main from the widgets of $name. An extension with '
      'several widgets has one entry point, and Fuse writes it.',
    );
  }();

  /// The struct of every widget, in the order of the config.
  Iterable<({String type, String? available})> _structs() sync* {
    final seen = <String>{};
    for (final widget in widgets) {
      if (widget.options.ios!.isFlutter) {
        yield (type: widget.target, available: null);
        continue;
      }
      final found = [
        for (final file in _swift(widget))
          for (final match in RegExp(
            r'^[ \t]*(?:@available\(iOS\s+([\d.]+)[^)]*\)\s*)?(?:(?:public|internal)\s+)?struct\s+(\w+)\s*:([^{]*)\{',
            multiLine: true,
          ).allMatches(file))
            if (RegExp(r'\bWidget\b').hasMatch(match[3]!))
              (type: match[2]!, available: match[1]),
      ];
      if (found.isEmpty) {
        throw FormatException(
          'fuse_widgets: ${widget.name}.ios declares no Widget.',
        );
      }
      yield* found.where((struct) => seen.add(struct.type));
    }
  }

  static List<String> _swift(WidgetSource widget) => [
    for (final entry in widget.ios)
      for (final file in [
        if (entry is File) entry,
        if (entry is Directory)
          ...entry
              .listSync(recursive: true, followLinks: false)
              .whereType<File>(),
      ])
        if (p.extension(file.path) == '.swift') file.readAsStringSync(),
  ];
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

  void attach(List<_IosExtension> extensions) {
    _xcode.removeOwned();
    for (final extension in extensions) {
      _attach(extension);
    }
  }

  void _attach(_IosExtension extension) {
    final name = extension.name;
    if (_xcode.targets.any(
      (target) => XcodeEditor.value(target, 'name') == name,
    )) {
      throw FormatException(
        'fuse_widgets: the Xcode project already has a target named $name.',
      );
    }
    final id = _xcode.ids(name);

    final group = _xcode.addGroup(id('group'), name);

    MapPbx phase(String type, String label, Iterable<String> files) {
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
      phase('PBXSourcesBuildPhase', 'Sources', extension.compiled),
      phase('PBXFrameworksBuildPhase', 'Frameworks', const []),
      phase('PBXResourcesBuildPhase', 'Resources', extension.resources),
    ];
    for (final path in [extension.infoPlist, extension.entitlements].nonNulls) {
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
      XcodeEditor.link(
        'buildConfigurationList',
        _configurations(extension, id),
      ),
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
  MapPbx _configurations(_IosExtension extension, String Function(String) id) {
    final generated = _xcode.objects.where(
      (object) =>
          XcodeEditor.value(object, 'isa') == 'PBXFileReference' &&
          (XcodeEditor.value(object, 'path') ?? '').endsWith(
            'Generated.xcconfig',
          ),
    );
    final target = extension.deploymentTarget ?? config.iosDeploymentTarget;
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
                            extension.entitlements ??
                            extension.generatedEntitlements,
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
                            extension.infoPlist ?? extension.generatedInfoPlist,
                        'INFOPLIST_KEY_CFBundleDisplayName': extension.title,
                        if (target != null)
                          'IPHONEOS_DEPLOYMENT_TARGET': target,
                        'LD_RUNPATH_SEARCH_PATHS':
                            r'$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks',
                        'MARKETING_VERSION':
                            config.ios.version ??
                            config.version ??
                            r'$(FLUTTER_BUILD_NAME)',
                        'PRODUCT_BUNDLE_IDENTIFIER':
                            '${XcodeEditor.value(settings, 'PRODUCT_BUNDLE_IDENTIFIER') ?? config.ios.bundleIdentifier}.${extension.name}',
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
                        ...extension.buildSettings,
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
      'Build configuration list for PBXNativeTarget "${extension.name}"',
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
