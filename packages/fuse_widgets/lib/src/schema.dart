import 'dart:io';

import 'package:path/path.dart' as p;

/// Runs the app's `home_widget_cli` on [schema].
///
/// The generator is idempotent and skips a platform whose folder is missing.
Future<void> generateFromSchema(Directory root, String schema) async {
  final result = await Process.run(Platform.resolvedExecutable, [
    'run',
    'home_widget_cli',
    'generate',
    '--input',
    // The generator only accepts normalized paths.
    p.normalize(schema),
  ], workingDirectory: root.path);
  if (result.exitCode != 0) {
    throw FormatException(
      'fuse_widgets: home_widget_cli could not generate $schema. '
      'Add home_widget_cli and home_widget_generator to dev_dependencies.\n'
      '${result.stdout}${result.stderr}',
    );
  }
}
