import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;

import 'config_io.dart';

String get flutterExecutable =>
    Platform.environment['FUSE_FLUTTER'] ?? 'flutter';

/// Chooses Flutter using the application's SDK selection, when present.
Future<String> selectFlutterExecutable(Directory root) async {
  final configured = Platform.environment['FUSE_FLUTTER'];
  if (configured != null) return configured;
  final command = Platform.isWindows ? 'flutter.bat' : 'flutter';
  final fvm = File(p.join(root.path, '.fvm', 'flutter_sdk', 'bin', command));
  if (fvm.existsSync()) return fvm.absolute.path;

  final versions = File(p.join(root.path, '.tool-versions'));
  if (versions.existsSync() &&
      versions.readAsLinesSync().any(
        (line) => RegExp(r'^\s*flutter\s+').hasMatch(line),
      )) {
    try {
      final result = await Process.run(
        'asdf',
        ['which', 'flutter'],
        workingDirectory: root.path,
        runInShell: Platform.isWindows,
      );
      final selected = result.stdout.toString().trim();
      if (result.exitCode == 0 && File(selected).existsSync()) return selected;
    } on ProcessException {
      // Projects can also use the Flutter executable on PATH.
    }
  }
  return command;
}

Future<void> runTool(
  String executable,
  List<String> arguments,
  Directory root, {
  Map<String, String>? environment,
}) async {
  final result = await Process.run(
    executable,
    arguments,
    workingDirectory: root.path,
    environment: environment,
    runInShell: Platform.isWindows,
  );
  if (result.exitCode != 0) {
    throw ProcessException(
      executable,
      arguments,
      '${result.stdout}\n${result.stderr}'.trim(),
      result.exitCode,
    );
  }
  if (Platform.environment['FUSE_DEBUG'] == '1') {
    final output = result.stdout.toString().trim();
    final errors = result.stderr.toString().trim();
    if (output.isNotEmpty) stderr.writeln(output);
    if (errors.isNotEmpty) stderr.writeln(errors);
  }
}

/// Resolves local template references from the command's working directory.
String? templateReference(String? reference, Directory current) {
  if (reference == null) return null;
  final isFile = reference.startsWith('file:');
  final local = isFile ? reference.substring(5) : reference;
  final path = p.normalize(
    p.isAbsolute(local) ? local : p.join(current.path, local),
  );
  if (File(path).existsSync()) return path;
  if (isFile ||
      local.startsWith('.') ||
      p.isAbsolute(local) ||
      local.endsWith('.tgz') ||
      local.endsWith('.tar.gz')) {
    if (!local.startsWith('https://')) {
      throw FormatException('Template archive not found: $path.');
    }
  }
  return reference;
}

Future<Directory> prepareTemplate(
  Directory root,
  Directory scratch,
  List<FusePlatform> platforms,
  String? reference,
  String projectName,
) async {
  final base = Directory(p.join(scratch.path, 'base'));
  if (reference == null) {
    await runTool(flutterExecutable, [
      'create',
      '--no-pub',
      '--platforms=${platforms.map((value) => value.name).join(',')}',
      '--project-name=$projectName',
      '--org=com.example',
      base.path,
    ], root);
    final iosProject = File(
      p.join(base.path, 'ios/Runner.xcodeproj/project.pbxproj'),
    );
    if (iosProject.existsSync()) {
      // flutter create may detect a developer team from the host keychain.
      // The app's team is supplied separately by Fuse configuration.
      final contents = iosProject.readAsStringSync();
      iosProject.writeAsStringSync(
        contents.replaceAll(
          RegExp(
            r'^[ \t]*DEVELOPMENT_TEAM[ \t]*=[^;]*;[ \t]*\r?\n',
            multiLine: true,
          ),
          '',
        ),
      );
    }
    return base;
  }

  final localPath =
      reference.startsWith('file:') ? reference.substring(5) : reference;
  final local = File(
    p.isAbsolute(localPath) ? localPath : p.join(root.path, localPath),
  );
  if (local.existsSync()) {
    return _extractTemplate(local.readAsBytesSync(), base);
  }
  final pub = RegExp(
    r'^(?:pub:)?([a-z][a-z0-9_]*)(?:@([0-9A-Za-z.+-]+))?$',
  ).firstMatch(reference);
  if (pub != null) {
    final suffix = pub[2] == null ? '' : '/versions/${pub[2]}';
    final metadata = Uri.https('pub.dev', '/api/packages/${pub[1]}$suffix');
    final client =
        HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final json = objectMap(
        jsonDecode(utf8.decode(await _download(client, metadata))),
        'Pub response',
      );
      final version =
          pub[2] == null
              ? objectMap(json['latest'], 'latest package version')
              : json;
      final url = version['archive_url'];
      if (url is! String || !url.startsWith('https://')) {
        throw FormatException('No archive found for template "$reference".');
      }
      return _extractTemplate(await _download(client, Uri.parse(url)), base);
    } finally {
      client.close(force: true);
    }
  }
  final shorthand = RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(reference);
  final remote = Uri.tryParse(
    shorthand ? 'https://github.com/$reference' : reference,
  );
  if (remote == null ||
      remote.scheme != 'https' ||
      remote.host != 'github.com') {
    throw const FormatException(
      'Use a local .tar.gz archive, GitHub repository or pub.dev package for --template.',
    );
  }
  final segments =
      remote.pathSegments.where((segment) => segment.isNotEmpty).toList();
  if (segments.length < 2 || (segments.length > 2 && segments[2] != 'tree')) {
    throw const FormatException(
      'Expected a GitHub repository or repository tree URL.',
    );
  }
  final repository = Uri.https('github.com', '/${segments[0]}/${segments[1]}');
  final ref = <String>[
    if (segments.length > 3) ...['--branch', segments[3]],
  ];
  await runTool('git', [
    'clone',
    '--depth=1',
    ...ref,
    '$repository',
    base.path,
  ], root);
  final path = p.normalize(p.joinAll([base.path, ...segments.skip(4)]));
  if (path != base.path && !p.isWithin(base.path, path)) {
    throw const FormatException(
      'Template subdirectory must be inside the repository.',
    );
  }
  return Directory(path);
}

Future<List<int>> _download(HttpClient client, Uri uri) async {
  const maxBytes = 100 * 1024 * 1024;
  final request = await client.getUrl(uri);
  final response = await request.close().timeout(const Duration(seconds: 30));
  if (response.statusCode != 200) {
    throw FormatException(
      'Template request returned HTTP ${response.statusCode} for ${uri.host}${uri.path}.',
    );
  }
  final bytes = <int>[];
  await for (final chunk in response.timeout(const Duration(seconds: 30))) {
    if (bytes.length + chunk.length > maxBytes) {
      throw const FormatException('Template download exceeds 100 MiB.');
    }
    bytes.addAll(chunk);
  }
  return bytes;
}

Directory _extractTemplate(List<int> bytes, Directory output) {
  final archive = TarDecoder().decodeBytes(GZipDecoder().decodeBytes(bytes));
  output.createSync();
  for (final item in archive) {
    final name = item.name.replaceAll(r'\', '/');
    final path = p.normalize(p.join(output.path, name));
    if (path == output.path && !item.isFile && !item.isSymbolicLink) continue;
    if (item.isSymbolicLink || !p.isWithin(output.path, path)) {
      throw FormatException('Invalid template archive entry: ${item.name}.');
    }
    if (item.isFile) {
      final file = File(path);
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(item.content);
    } else {
      Directory(path).createSync(recursive: true);
    }
  }
  if (Directory(p.join(output.path, 'android')).existsSync() ||
      Directory(p.join(output.path, 'ios')).existsSync()) {
    return output;
  }
  final folders = output.listSync().whereType<Directory>().toList();
  return folders.length == 1 ? folders.single : output;
}

Future<void> copyNativeTree(
  Directory source,
  Directory destination, {
  bool overwrite = false,
}) async {
  if (!source.existsSync()) {
    throw FormatException('Template is missing ${p.basename(source.path)}/.');
  }
  destination.createSync(recursive: true);
  for (final entity in source.listSync(followLinks: false)) {
    final name = p.basename(entity.path);
    if (const {
      '.dart_tool',
      '.gradle',
      'build',
      'Pods',
      'ephemeral',
      'local.properties',
      'Generated.xcconfig',
      'flutter_export_environment.sh',
    }.contains(name)) {
      continue;
    }
    final target = p.join(destination.path, name);
    if (entity is Directory) {
      if (FileSystemEntity.typeSync(target, followLinks: false) !=
              FileSystemEntityType.notFound &&
          FileSystemEntity.typeSync(target, followLinks: false) !=
              FileSystemEntityType.directory) {
        throw FormatException('Expected a directory at $target.');
      }
      await copyNativeTree(entity, Directory(target), overwrite: overwrite);
    } else if (entity is File) {
      final type = FileSystemEntity.typeSync(target, followLinks: false);
      if (type == FileSystemEntityType.notFound ||
          (overwrite && type == FileSystemEntityType.file)) {
        entity.copySync(target);
      } else if (type != FileSystemEntityType.file) {
        throw FormatException('Expected a regular file at $target.');
      }
    } else {
      throw FormatException(
        'Template contains a symbolic link: ${entity.path}.',
      );
    }
  }
}
