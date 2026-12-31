import 'dart:io';

import 'package:path/path.dart' as p;

/// Applies the app's dotenv files in increasing priority. The inherited
/// environment wins and the result is suitable for a child process.
Map<String, String> projectEnvironment(
  Directory root, {
  String? mode,
  Map<String, String>? inherited,
}) {
  final process = inherited ?? Platform.environment;
  if (process['FUSE_NO_DOTENV'] == '1') return const {};
  final selected = mode ?? process['FUSE_ENV'] ?? 'development';
  if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]*$').hasMatch(selected)) {
    throw const FormatException('Invalid environment name.');
  }

  final values = <String, String>{};
  for (final filename in [
    '.env',
    '.env.$selected',
    if (selected != 'test') '.env.local',
    '.env.$selected.local',
  ]) {
    final file = File(p.join(root.path, filename));
    if (!file.existsSync()) continue;
    final source = file.readAsStringSync().replaceAll('\r\n', '\n');
    for (final entry in _assignment.allMatches(source)) {
      final key = entry[1]!;
      if (process.containsKey(key)) continue;
      if (_isProcessSetting(key)) {
        throw FormatException(
          '$filename cannot set process startup variable $key.',
        );
      }
      final quoted = entry[2];
      final value =
          quoted == null
              ? entry[3] ?? (entry[4] ?? '').trimRight()
              : quoted.replaceAllMapped(
                RegExp(r'\\([nr"\\])'),
                (match) => switch (match[1]!) {
                  'n' => '\n',
                  'r' => '\r',
                  final escaped => escaped,
                },
              );
      values[key] = value;
    }
  }

  final expanded = <String, String>{};
  final resolving = <String>{};
  String expand(String key) {
    if (process[key] case final value?) return value;
    if (expanded[key] case final value?) return value;
    if (!values.containsKey(key)) return '';
    if (!resolving.add(key)) {
      throw FormatException('Circular .env reference to $key.');
    }
    final value = values[key]!.replaceAllMapped(_variable, (match) {
      if (match[0]!.startsWith(r'\$')) return match[0]!.substring(1);
      final target = match[1] ?? match[3]!;
      final result = expand(target);
      return result.isEmpty ? match[2] ?? '' : result;
    });
    resolving.remove(key);
    return expanded[key] = value;
  }

  return {for (final key in values.keys) key: expand(key)};
}

final _assignment = RegExp(
  r'''^[ \t]*(?:export[ \t]+)?([A-Za-z_][A-Za-z0-9_.-]*)[ \t]*=[ \t]*(?:"((?:\\.|[^"\\])*)"|'([^']*)'|([^#\n]*?))[ \t]*(?:#[^\n]*)?$''',
  multiLine: true,
);
final _variable = RegExp(
  r'\\\$|\$\{([A-Za-z_]\w*)(?::-([^}]*))?\}|\$([A-Za-z_]\w*)',
);

bool _isProcessSetting(String key) {
  final name = key.toUpperCase();
  return name.startsWith('DYLD_') ||
      name.startsWith('LD_') ||
      const {
        'PATH',
        'HOME',
        'BASH_ENV',
        'ENV',
        'NODE_OPTIONS',
        'DART_VM_OPTIONS',
        'JAVA_TOOL_OPTIONS',
        'JDK_JAVA_OPTIONS',
        '_JAVA_OPTIONS',
        'FUSE_FLUTTER',
        'FUSE_NO_DOTENV',
        'FUSE_DEBUG',
        'FUSE_ENV',
        'FUSE_PROFILE',
        'FUSE_CACHE_DIR',
      }.contains(name);
}
