import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'widget_options.dart';

const _begin = '// fuse_widgets begin';
const _end = '// fuse_widgets end';
const _glance = 'androidx.glance:glance-appwidget:1.2.0';

/// Declares the receiver of every widget with Android sources.
void attachAndroidReceivers(XmlDocument manifest, List<WidgetSource> widgets) {
  final application =
      manifest.rootElement.getElement('application') ??
      (throw const FormatException(
        'fuse_widgets: AndroidManifest.xml has no application.',
      ));
  for (final widget in widgets) {
    final sources = _AndroidSources.of(widget);
    if (sources == null) continue;
    final receiver = sources.receiver;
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
        if (widget.options.displayName case final label?)
          'android:label': label,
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
            'android:resource': '@xml/${sources.info}',
          },
        );
      },
    );
    final fragment = builder.buildFragment();
    final element = fragment.children.first;
    fragment.children.clear();
    application.children.add(element);
  }
}

/// Compiles the widget folders in place through Gradle source sets.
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
  final android = widgets.map(_AndroidSources.of).nonNulls.toList();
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
      if (widget.resources case final directory?)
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

final class _AndroidSources {
  _AndroidSources._(this.source, this.code, this.resources, this._files);

  static _AndroidSources? of(WidgetSource widget) {
    final android = widget.android;
    if (android == null) return null;
    Directory? child(String name) {
      final directory = Directory(p.join(android.path, name));
      return directory.existsSync() ? directory : null;
    }

    final code = [child('kotlin'), child('java')].nonNulls.toList();
    final files = [
      for (final directory in code)
        for (final file
            in directory.listSync(recursive: true).whereType<File>())
          if (const {'.kt', '.java'}.contains(p.extension(file.path)))
            file.readAsStringSync(),
    ];
    if (files.isEmpty) {
      throw FormatException(
        'fuse_widgets: ${widget.options.path}/android needs sources under kotlin/ or java/.',
      );
    }
    return _AndroidSources._(widget, code, child('res'), files);
  }

  final WidgetSource source;
  final List<Directory> code;
  final Directory? resources;
  final List<String> _files;

  bool get usesGlance =>
      _files.any((file) => file.contains('import androidx.glance.'));

  /// The configured receiver, or the only one declared in the sources.
  String get receiver {
    if (source.options.receiver case final name?) return name;
    final declaration = RegExp(
      r'^(?!\s*(?:abstract|//|\*)).*\bclass\s+(\w+)(?:\s*\([^)]*\))?\s*(?::|extends)\s*[\w.]*(?:WidgetReceiver|WidgetProvider)\b',
      multiLine: true,
    );
    final found = {
      for (final file in _files)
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

  /// The configured provider resource, or the only one in `res/xml*`.
  String get info {
    if (source.options.info case final name?) return name;
    return _single(
      {
        for (final file
            in resources?.listSync(recursive: true).whereType<File>() ??
                const <File>[])
          if (p.basename(p.dirname(file.path)).startsWith('xml') &&
              p.extension(file.path) == '.xml' &&
              file.readAsStringSync().contains('<appwidget-provider'))
            p.basenameWithoutExtension(file.path),
      },
      'appwidget-provider XML',
      'info',
    );
  }

  String _single(Set<String> found, String what, String option) {
    if (found.length == 1) return found.single;
    throw FormatException(
      'fuse_widgets: ${source.options.path}/android must have exactly one $what, '
      'found ${found.isEmpty ? 'none' : found.join(', ')}. '
      'Set android.$option for this widget.',
    );
  }
}
