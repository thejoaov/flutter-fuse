import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'widget_options.dart';

const _begin = '// fuse_widgets begin';
const _end = '// fuse_widgets end';
const _library = 'com.thejoaov.fuse_widgets';
const _previewSuffix = '_preview';
const _glance = 'androidx.glance:glance-appwidget:1.2.0';

/// Declares the receiver of every widget with an Android source.
void attachAndroidReceivers(XmlDocument manifest, List<WidgetSource> widgets) {
  final application =
      manifest.rootElement.getElement('application') ??
      (throw const FormatException(
        'fuse_widgets: AndroidManifest.xml has no application.',
      ));
  for (final widget in widgets) {
    if (widget.android.isEmpty) continue;
    final flutter = widget.options.android!.isFlutter;
    final sources = flutter ? null : _AndroidSources(widget);
    final receiver =
        sources?.receiver ?? '$_library.generated.${widget.target}';
    final info = sources?.info ?? _generatedInfo(widget);
    application.children.removeWhere(
      (node) =>
          node is XmlElement &&
          node.name.local == 'receiver' &&
          node.getAttribute('android:name') == receiver,
    );
    final builder = XmlBuilder();
    builder.element(
      'receiver',
      attributes: {
        'android:name': receiver,
        'android:exported': 'true',
        'android:label': _escape(widget.options.title),
      },
      nest: () {
        builder.element(
          'intent-filter',
          nest:
              () => builder.element(
                'action',
                attributes: {
                  'android:name': 'android.appwidget.action.APPWIDGET_UPDATE',
                },
              ),
        );
        builder.element(
          'meta-data',
          attributes: {
            'android:name': 'android.appwidget.provider',
            'android:resource': '@xml/$info',
          },
        );
        if (!flutter) return;
        for (final (key, value) in [
          ('name', widget.name),
          ('sizes', widget.options.sizes.map((size) => size.name).join(',')),
          if (widget.options.placeholder case final text?)
            ('placeholder', text),
          if (widget.previews.isNotEmpty) ('preview', 'true'),
        ]) {
          builder.element(
            'meta-data',
            attributes: {
              'android:name': 'fuse_widgets.$key',
              'android:value': key == 'placeholder' ? _escape(value) : value,
            },
          );
        }
      },
    );
    final fragment = builder.buildFragment();
    final element = fragment.children.first;
    fragment.children.clear();
    application.children.add(element);
  }
}

/// Sets up Gradle for the native widgets. Folders are compiled in place.
String attachAndroidSources(
  String gradle,
  List<WidgetSource> widgets,
  Directory native,
) {
  var source =
      gradle
          .replaceAll(
            RegExp(
              '\\n*${RegExp.escape(_begin)}[\\s\\S]*?${RegExp.escape(_end)}',
            ),
            '',
          )
          .trimRight();
  final android = _nativeSources(widgets);
  if (android.isEmpty) return '$source\n';

  final kotlin = native.uri.resolve('app/build.gradle.kts');
  final isKotlin = File.fromUri(kotlin).existsSync();
  final usesGlance = android.any((widget) => widget.usesGlance);
  if (usesGlance) source = _applyCompose(source, native, isKotlin: isKotlin);

  final lines = [
    '',
    _begin,
    'android {',
    '    sourceSets {',
    '        getByName("main") {',
    for (final widget in android) ...[
      for (final directory in widget.code)
        '            java.srcDir("${widget.source.relative(directory, depth: 2)}")',
      if (widget.source.resources case final directory?)
        '            res.srcDir("${widget.source.relative(directory, depth: 2)}")',
    ],
    '        }',
    '    }',
    if (usesGlance) ...[
      '    buildFeatures {',
      '        compose = true',
      '    }',
    ],
    '}',
    if (usesGlance && !source.contains('glance-appwidget')) ...[
      'dependencies {',
      '    implementation("$_glance")',
      '}',
    ],
    _end,
  ];
  return '$source\n${lines.join('\n')}\n';
}

/// Glance composables need the Compose compiler that matches the app's Kotlin.
String _applyCompose(
  String gradle,
  Directory native, {
  required bool isKotlin,
}) {
  const id = 'org.jetbrains.kotlin.plugin.compose';
  if (gradle.contains(id)) return gradle;
  final settings = ['settings.gradle.kts', 'settings.gradle']
      .map((name) => File(p.join(native.path, name)))
      .where((file) => file.existsSync())
      .map((file) => file.readAsStringSync())
      .join('\n');
  final version = RegExp(
    '''org\\.jetbrains\\.kotlin\\.android["')\\s]+version\\s*\\(?["']([^"']+)''',
  ).firstMatch(settings)?.group(1);
  final plugins = RegExp(r'^plugins\s*\{', multiLine: true).firstMatch(gradle);
  if (version == null || plugins == null) {
    throw const FormatException(
      'fuse_widgets: could not find the Kotlin version in settings.gradle. '
      'Apply org.jetbrains.kotlin.plugin.compose in app/build.gradle.',
    );
  }
  final line =
      isKotlin ? 'id("$id") version "$version"' : "id '$id' version '$version'";
  return gradle.replaceRange(plugins.end, plugins.end, '\n    $line');
}

/// Writes the receivers, provider resources and links the native project needs.
void writeAndroidSupportFiles(Directory native, List<WidgetSource> widgets) {
  final main = p.join(native.path, 'app', 'src', 'main');
  File write(String path, String content) =>
      File(p.join(main, path))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(content);

  final owned = [
    for (final language in ['java', 'kotlin'])
      Directory(p.join(main, language, 'fuse_widgets')),
  ];
  for (final directory in owned) {
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  }

  _deletePreviews(Directory(p.join(main, 'res')));

  final descriptions = <String, String>{};
  for (final widget in widgets) {
    if (widget.android.isEmpty) continue;
    final flutter = widget.options.android!.isFlutter;
    final sources = flutter ? null : _AndroidSources(widget);
    if (flutter) {
      write('java/fuse_widgets/${widget.target}.java', '''
// Generated by fuse_widgets. Edit ${widget.options.android!.sources.single} instead.
package $_library.generated;

public final class ${widget.target} extends $_library.FuseWidgetProvider {}
''');
    }
    for (final file in sources?.files ?? const <File>[]) {
      final language = p.extension(file.path) == '.java' ? 'java' : 'kotlin';
      final link = Link(
        p.join(
          main,
          language,
          'fuse_widgets',
          widget.target,
          p.basename(file.path),
        ),
      );
      try {
        link.createSync(widget.relative(file, depth: 7), recursive: true);
      } on FileSystemException catch (error) {
        throw FormatException(
          'fuse_widgets: could not link ${file.path} into the Android project. '
          'On Windows, turn on Developer Mode. ${error.message}',
        );
      }
    }
    if (sources?.info != null) continue;

    final info = _generatedInfo(widget);
    if (widget.options.description case final text?) descriptions[info] = text;
    final sizes = widget.options.sizes;
    final first = sizes.first;
    final smallest = sizes.reduce((a, b) => a.index < b.index ? a : b);
    final glance = sources?.usesGlance ?? false;
    if (!flutter && !glance) {
      write('res/layout/fuse_widgets_loading.xml', '''
<FrameLayout xmlns:android="http://schemas.android.com/apk/res/android"
    android:layout_width="match_parent"
    android:layout_height="match_parent" />
''');
    }
    final layout =
        flutter
            ? 'fuse_widget'
            : glance
            ? 'glance_default_loading_layout'
            : 'fuse_widgets_loading';
    // Android has one gallery entry per widget, whatever its sizes.
    final sample = sizes.map((size) => widget.previews[size]).nonNulls;
    if (sample.firstOrNull case (:final light, :final dark)?) {
      final preview = '$info$_previewSuffix';
      for (final (folder, file) in [
        ('drawable-nodpi', light),
        if (dark != null) ('drawable-night-nodpi', dark),
      ]) {
        final copy = File(p.join(main, 'res', folder, '$preview.png'));
        copy.parent.createSync(recursive: true);
        file.copySync(copy.path);
      }
      write('res/layout/$preview.xml', '''
<?xml version="1.0" encoding="utf-8"?>
<ImageView xmlns:android="http://schemas.android.com/apk/res/android"
    android:id="@android:id/background"
    android:layout_width="match_parent"
    android:layout_height="match_parent"
    android:importantForAccessibility="no"
    android:scaleType="centerCrop"
    android:src="@drawable/$preview" />
''');
    }
    write(
      'res/xml/$info.xml',
      '''
<?xml version="1.0" encoding="utf-8"?>
<appwidget-provider xmlns:android="http://schemas.android.com/apk/res/android"
    android:initialLayout="@layout/$layout"
    android:minWidth="${first.minWidth}dp"
    android:minHeight="${first.minHeight}dp"
    android:minResizeWidth="${smallest.minWidth}dp"
    android:minResizeHeight="${smallest.minHeight}dp"
    android:targetCellWidth="${first.columns}"
    android:targetCellHeight="${first.rows}"
    android:resizeMode="${sizes.length == 1 ? 'none' : 'horizontal|vertical'}"
    android:updatePeriodMillis="0"
'''
          '${widget.options.description == null ? '' : '    android:description="@string/$info"\n'}'
          '${sample.isEmpty ? '' : '    android:previewImage="@drawable/$info$_previewSuffix"\n    android:previewLayout="@layout/$info$_previewSuffix"\n'}'
          '    android:widgetCategory="home_screen" />\n',
    );
  }
  final strings = File(p.join(main, 'res/values/fuse_widgets.xml'));
  if (descriptions.isNotEmpty) {
    final entries = [
      for (final MapEntry(:key, :value) in descriptions.entries)
        '    <string name="$key">${const HtmlEscape(HtmlEscapeMode.element).convert(_escape(value))}</string>',
    ];
    write(
      'res/values/fuse_widgets.xml',
      '<resources>\n${entries.join('\n')}\n</resources>\n',
    );
  } else if (strings.existsSync()) {
    strings.deleteSync();
  }
}

/// Removes the samples of the last prebuild, in case the config dropped them.
void _deletePreviews(Directory resources) {
  if (!resources.existsSync()) return;
  for (final folder in ['drawable-nodpi', 'drawable-night-nodpi', 'layout']) {
    final directory = Directory(p.join(resources.path, folder));
    if (!directory.existsSync()) continue;
    for (final file in directory.listSync().whereType<File>()) {
      final name = p.basenameWithoutExtension(file.path);
      if (name.startsWith('fuse_widgets_') && name.endsWith(_previewSuffix)) {
        file.deleteSync();
      }
    }
  }
}

/// Escapes text the way Android resources read it back.
String _escape(String text) => text
    .replaceAll(r'\', r'\\')
    .replaceAll("'", r"\'")
    .replaceAll('"', r'\"')
    .replaceAll('\n', r'\n')
    .replaceFirstMapped(RegExp('^[@?]'), (match) => '\\${match[0]}');

String _generatedInfo(WidgetSource widget) {
  final snake = widget.name.replaceAllMapped(
    RegExp('(?<=[a-z0-9])[A-Z]'),
    (match) => '_${match[0]}',
  );
  return 'fuse_widgets_${snake.toLowerCase()}';
}

List<_AndroidSources> _nativeSources(List<WidgetSource> widgets) => [
  for (final widget in widgets)
    if (widget.android.isNotEmpty && !widget.options.android!.isFlutter)
      _AndroidSources(widget),
];

/// The native Android part of a widget.
final class _AndroidSources {
  _AndroidSources(this.source) {
    if (_contents.isEmpty) {
      throw FormatException(
        'fuse_widgets: ${source.name}.android has no Kotlin or Java files.',
      );
    }
  }

  final WidgetSource source;

  late final code = source.android.whereType<Directory>().toList();
  late final files = source.android.whereType<File>().toList();
  late final _contents = [
    for (final file in [
      ...files,
      for (final directory in code)
        ...directory.listSync(recursive: true).whereType<File>(),
    ])
      if (const {'.kt', '.java'}.contains(p.extension(file.path)))
        file.readAsStringSync(),
  ];

  bool get usesGlance =>
      _contents.any((file) => file.contains('import androidx.glance.'));

  /// The configured receiver, or the only one declared in the sources.
  String get receiver {
    if (source.options.android!.receiver case final name?) return name;
    final declaration = RegExp(
      r'^(?!\s*(?:abstract|//|\*)).*\bclass\s+(\w+)(?:\s*\([^)]*\))?\s*(?::|extends)\s*[\w.]*(?:WidgetReceiver|WidgetProvider)\b',
      multiLine: true,
    );
    final found = {
      for (final file in _contents)
        for (final match in declaration.allMatches(file))
          [
            RegExp(
              r'^\s*package\s+([\w.]+)',
              multiLine: true,
            ).firstMatch(file)?.group(1),
            match.group(1)!,
          ].nonNulls.join('.'),
    };
    return _single(found, 'widget receiver', 'receiver');
  }

  /// The configured provider resource, the only one in `res/xml*`, or null
  /// when Fuse has to write it.
  String? get info {
    if (source.options.android!.info case final name?) return name;
    final found = {
      for (final file
          in source.resources?.listSync(recursive: true).whereType<File>() ??
              const <File>[])
        if (p.basename(p.dirname(file.path)).startsWith('xml') &&
            p.extension(file.path) == '.xml' &&
            file.readAsStringSync().contains('<appwidget-provider'))
          p.basenameWithoutExtension(file.path),
    };
    return found.isEmpty
        ? null
        : _single(found, 'appwidget-provider XML', 'info');
  }

  String _single(Set<String> found, String what, String option) {
    if (found.length == 1) return found.single;
    throw FormatException(
      'fuse_widgets: ${source.name}.android must have exactly one $what, '
      'found ${found.isEmpty ? 'none' : found.join(', ')}. '
      'Set android.$option for this widget.',
    );
  }
}
