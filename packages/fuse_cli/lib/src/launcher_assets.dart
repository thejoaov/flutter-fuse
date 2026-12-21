import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'template.dart';

final _resource = RegExp(r'^@(\w+)/([a-zA-Z0-9_]+)$');
final _resourceReference = RegExp(r'@(?!android:)(\w+)/([a-zA-Z0-9_]+)');

/// Copies Android launcher resources and their local XML dependencies.
int importAndroidIcons(
  Directory resources,
  Directory output,
  Iterable<String> references,
) {
  if (!resources.existsSync()) return 0;
  final folders =
      resources.listSync(followLinks: false).whereType<Directory>().toList();
  final pending = references.toList();
  final visited = <String>{};
  var copied = 0;
  while (pending.isNotEmpty) {
    final reference = pending.removeLast();
    if (!visited.add(reference)) continue;
    final match = _resource.firstMatch(reference);
    if (match == null) continue;
    final type = match[1]!;
    final name = match[2]!;
    for (final folder in folders) {
      final qualifier = p.basename(folder.path);
      if (qualifier == type || qualifier.startsWith('$type-')) {
        for (final file
            in folder.listSync(followLinks: false).whereType<File>()) {
          final filename = p.basename(file.path);
          if (filename.split('.').first != name) continue;
          final target = File(p.join(output.path, qualifier, filename));
          target.parent.createSync(recursive: true);
          file.copySync(target.path);
          copied++;
          if (p.extension(filename) == '.xml') {
            pending.addAll(
              _resourceReference
                  .allMatches(file.readAsStringSync())
                  .map((match) => match[0]!),
            );
          }
        }
      } else if (qualifier == 'values' || qualifier.startsWith('values-')) {
        for (final file
            in folder.listSync(followLinks: false).whereType<File>()) {
          if (p.extension(file.path) != '.xml') continue;
          final document = XmlDocument.parse(file.readAsStringSync());
          final nodes = document.rootElement.childElements.where(
            (node) =>
                (node.getAttribute('type') ?? node.name.local) == type &&
                node.getAttribute('name') == name,
          );
          for (final node in nodes) {
            final values = XmlDocument([
              XmlElement.tag('resources', children: [node.copy()]),
            ]);
            final target = File(
              p.join(output.path, qualifier, 'fuse_launcher_${type}_$name.xml'),
            );
            target.parent.createSync(recursive: true);
            target.writeAsStringSync(values.toXmlString(pretty: true));
            copied++;
            pending.addAll(
              _resourceReference
                  .allMatches(node.toXmlString())
                  .map((match) => match[0]!),
            );
          }
        }
      }
    }
  }
  return copied;
}

/// Restores previously imported launcher assets from outside native directories.
Future<void> restoreLauncherAssets(
  Directory root,
  String? input,
  Directory destination,
) async {
  if (input == null) return;
  final source = Directory(p.normalize(p.join(root.path, input)));
  if (!p.isWithin(root.path, source.path) || !source.existsSync()) {
    throw FormatException(
      'Imported launcher assets directory is missing or outside the app: $input.',
    );
  }
  await copyNativeTree(source, destination, overwrite: true);
}
