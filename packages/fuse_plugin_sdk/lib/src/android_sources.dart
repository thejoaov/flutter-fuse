import 'dart:io';

import 'package:path/path.dart' as p;

import 'xcode.dart' show nativeRelativePath;

/// Kotlin and Java code of the app to compile into the Android application.
final class AndroidSources {
  const AndroidSources({
    this.scope = '',
    this.files = const [],
    this.folders = const [],
    this.resources,
    this.compose = false,
    this.platforms = const [],
    this.dependencies = const [],
  });

  /// Keeps files with the same name apart. Usually the name of a feature.
  final String scope;

  /// Single `.kt` and `.java` files, linked into the Android project.
  final List<File> files;

  /// Folders to compile in place, with everything inside them.
  final List<Directory> folders;

  /// An Android `res` folder.
  final Directory? resources;

  /// Whether the code has composables and needs the Compose compiler.
  final bool compose;

  /// Gradle platforms (BOMs), as `group:name:version`.
  final List<String> platforms;

  /// Gradle dependencies, as `group:name:version` or `group:name`.
  final List<String> dependencies;
}

/// Compiles [sources] into the app by editing `app/build.gradle(.kts)`.
///
/// Replaces the block that the same [owner] added before. [root] is the app
/// and [native] its Android project.
String attachAndroidSources(
  String gradle,
  Iterable<AndroidSources> sources, {
  required String owner,
  required Directory root,
  required Directory native,
}) {
  final begin = '// $owner begin';
  final end = '// $owner end';
  var source =
      gradle
          .replaceAll(
            RegExp(
              '\\n*${RegExp.escape(begin)}[\\s\\S]*?${RegExp.escape(end)}',
            ),
            '',
          )
          .trimRight();
  if (sources.isEmpty) return '$source\n';

  final compose = sources.any((entry) => entry.compose);
  if (compose) source = _applyComposeCompiler(source, native, owner);

  // Leaves out what the app declares itself, so its version wins.
  Set<String> missing(Iterable<String> coordinates) => {
    for (final coordinate in coordinates)
      if (!source.contains(coordinate.split(':').take(2).join(':'))) coordinate,
  };
  final platforms = missing(sources.expand((entry) => entry.platforms));
  final dependencies = missing(sources.expand((entry) => entry.dependencies));
  String path(Directory directory) =>
      nativeRelativePath(root, directory, depth: 2);

  final lines = [
    '',
    begin,
    'android {',
    '    sourceSets {',
    '        getByName("main") {',
    for (final entry in sources) ...[
      for (final folder in entry.folders)
        '            java.srcDir("${path(folder)}")',
      if (entry.resources case final folder?)
        '            res.srcDir("${path(folder)}")',
    ],
    '        }',
    '    }',
    if (compose) ...['    buildFeatures {', '        compose = true', '    }'],
    '}',
    if (platforms.isNotEmpty || dependencies.isNotEmpty) ...[
      'dependencies {',
      for (final platform in platforms)
        '    implementation(platform("$platform"))',
      for (final dependency in dependencies)
        '    implementation("$dependency")',
      '}',
    ],
    end,
  ];
  return '$source\n${lines.join('\n')}\n';
}

/// Links the single files of [sources] into the Android project.
///
/// Removes what the same [owner] linked before. A link keeps the file editable
/// from Android Studio, in the place where the app has it.
void linkAndroidSources(
  Iterable<AndroidSources> sources, {
  required String owner,
  required Directory root,
  required Directory native,
}) {
  final main = p.join(native.path, 'app', 'src', 'main');
  for (final language in ['java', 'kotlin']) {
    final directory = Directory(p.join(main, language, owner));
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  }
  for (final entry in sources) {
    for (final file in entry.files) {
      final language = p.extension(file.path) == '.java' ? 'java' : 'kotlin';
      final link = Link(
        p.join(main, language, owner, entry.scope, p.basename(file.path)),
      );
      final depth =
          p.split(p.relative(link.parent.path, from: native.path)).length + 1;
      try {
        link.createSync(
          nativeRelativePath(root, file, depth: depth),
          recursive: true,
        );
      } on FileSystemException catch (error) {
        throw FormatException(
          '$owner: could not link ${file.path} into the Android project. '
          'On Windows, turn on Developer Mode. ${error.message}',
        );
      }
    }
  }
}

/// Composables need the Compose compiler that matches the app's Kotlin.
String _applyComposeCompiler(String gradle, Directory native, String owner) {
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
    throw FormatException(
      '$owner: could not find the Kotlin version in settings.gradle. '
      'Apply $id in app/build.gradle.',
    );
  }
  if (version.startsWith('1.')) {
    throw FormatException(
      '$owner: Compose needs Kotlin 2.0 or later, and the app has $version.',
    );
  }
  final isKotlin =
      File(p.join(native.path, 'app', 'build.gradle.kts')).existsSync();
  final line =
      isKotlin ? 'id("$id") version "$version"' : "id '$id' version '$version'";
  return gradle.replaceRange(plugins.end, plugins.end, '\n    $line');
}
