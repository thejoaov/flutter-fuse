import 'dart:convert';
import 'dart:io';

import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'widget_options.dart';

const _owner = 'fuse_widgets';
const _library = 'com.fuse.fuse_widgets';
const _previewSuffix = '_preview';
const _glance = [
  'androidx.glance:glance-appwidget:1.2.0',
  // Glance asks for 2.7.1, whose database loses its constructor to R8 in
  // release builds with Android Gradle Plugin 9.
  'androidx.work:work-runtime:2.11.2',
];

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
        if (!flutter) {
          if (widget.options.data case final names when names.isNotEmpty) {
            builder.element(
              'meta-data',
              attributes: {
                'android:name': 'fuse_widgets.data',
                'android:value': names.join(','),
              },
            );
          }
          return;
        }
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

/// The native widgets, as the SDK compiles them into the app.
List<AndroidSources> androidWidgetSources(List<WidgetSource> widgets) => [
  for (final widget in widgets)
    if (widget.android.isNotEmpty && !widget.options.android!.isFlutter)
      if (_AndroidSources(widget) case final sources)
        AndroidSources(
          scope: widget.target,
          files: sources.files,
          folders: sources.code,
          resources: widget.resources,
          compose: sources.usesGlance,
          dependencies: [if (sources.usesGlance) ..._glance],
        ),
];

/// Writes the receivers, provider resources and links the native project needs.
void writeAndroidSupportFiles(Directory native, List<WidgetSource> widgets) {
  final main = p.join(native.path, 'app', 'src', 'main');
  File write(String path, String content) =>
      File(p.join(main, path))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(content);

  linkAndroidSources(
    androidWidgetSources(widgets),
    owner: _owner,
    root: widgets.firstOrNull?.root ?? native.parent,
    native: native,
  );
  _deletePreviews(Directory(p.join(main, 'res')));
  if (widgets.any(
    (widget) =>
        widget.options.data.isNotEmpty &&
        widget.android.isNotEmpty &&
        !widget.options.android!.isFlutter &&
        _AndroidSources(widget).usesGlance,
  )) {
    write('kotlin/$_owner/FuseWidgetGlance.kt', _glanceData);
  }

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

/// Reads the data in a composition. Glance keeps one running for a while, and
/// does not start over on each update, so it has to follow the changes.
const _glanceData = '''
// Generated by fuse_widgets.
package $_library

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.neverEqualPolicy
import androidx.compose.runtime.remember
import androidx.glance.LocalContext
import org.json.JSONObject

/**
 * The current data that the app saved with FuseWidgetData in Dart. Null before the first update and
 * after a clear. The composition follows its changes.
 */
@Composable
fun fuseWidgetData(name: String): JSONObject? {
  val context = LocalContext.current
  val data = remember(name) { FuseWidgetData(context, name) }
  val state = remember(name) { mutableStateOf(data.read(), neverEqualPolicy()) }
  DisposableEffect(name) {
    val stop = data.observe { state.value = data.read() }
    // It may have changed before this effect.
    state.value = data.read()
    onDispose { stop.run() }
  }
  return state.value
}
''';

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
