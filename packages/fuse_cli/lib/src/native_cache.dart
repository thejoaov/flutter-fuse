import 'dart:io';

import 'package:path/path.dart' as p;

import 'config_io.dart';
import 'fingerprint.dart';

const _firebase = {'GoogleService-Info.plist', 'google-services.json'};
bool _private(String relative) {
  final name = p.basename(relative).toLowerCase();
  return name.startsWith('.env') ||
      name == 'key.properties' ||
      name == 'gradle-local.properties' ||
      name.endsWith('.xcuserstate') ||
      name.contains('secret') ||
      name.contains('credential') ||
      const {
            '.p8',
            '.p12',
            '.cer',
            '.jks',
            '.keystore',
            '.pem',
            '.key',
            '.mobileprovision',
            '.apk',
            '.ipa',
            '.aab',
            '.dylib',
            '.so',
            '.a',
            '.jar',
          }.contains(p.extension(name)) &&
          name != 'gradle-wrapper.jar';
}

/// Transport is owned by CI. Only use a cache directory from a trusted producer.
Directory? _location(NativeState state) {
  final base = Platform.environment['FUSE_CACHE_DIR'];
  if (base == null ||
      base.isEmpty ||
      !state.portable ||
      state.strategy == 'existing') {
    return null;
  }
  final path = p.normalize(p.absolute(base));
  if (p.isWithin(state.dir.path, path) ||
      path == state.dir.path ||
      FileSystemEntity.isLinkSync(path)) {
    throw const FormatException('Unsafe FUSE_CACHE_DIR.');
  }
  return Directory(p.join(path, '${state.platform}-${state.key}'));
}

void _copy(Directory source, Directory destination, String relative) {
  final file = File(p.join(destination.path, relative));
  file.parent.createSync(recursive: true);
  File(p.join(source.path, relative)).copySync(file.path);
}

void saveNative(NativeState state) {
  final dest = _location(state);
  if (dest == null || dest.existsSync()) return;
  Directory? work;
  try {
    dest.parent.createSync(recursive: true);
    work = dest.parent.createTempSync('.save-');
    final tree = Directory(p.join(work.path, 'tree'));
    final inputs = fileInventory(state.dir);
    final firebase = <String, String>{};
    for (final entry in inputs.entries) {
      final path = entry.key;
      if (path == 'Podfile.lock') continue;
      if (_private(path)) return;
      if (_firebase.contains(p.basename(path))) {
        firebase[path] = entry.value;
        continue;
      }
      _copy(state.dir, tree, path);
    }
    atomicJson(File(p.join(work.path, 'manifest.json')), {
      'version': 1,
      'key': state.key,
      'files': fileInventory(tree, portable: true),
      'firebase': firebase,
    });
    work.renameSync(dest.path);
  } on FileSystemException {
    stderr.writeln('Native cache unavailable. Continuing without saving.');
  } finally {
    if (work != null && work.existsSync()) work.deleteSync(recursive: true);
  }
}

Directory? restoreNative(
  NativeState state,
  Directory scratch,
  Iterable<String> references,
) {
  final cache = _location(state);
  if (cache == null ||
      !cache.existsSync() ||
      FileSystemEntity.isLinkSync(cache.path)) {
    return null;
  }
  try {
    final manifest = File(p.join(cache.path, 'manifest.json'));
    final source = Directory(p.join(cache.path, 'tree'));
    if (FileSystemEntity.isLinkSync(manifest.path) ||
        FileSystemEntity.isLinkSync(source.path)) {
      return null;
    }
    final record = readReference(manifest);
    if (record['version'] != 1 ||
        record['key'] != state.key ||
        !source.existsSync()) {
      return null;
    }
    final files = fileInventory(source, portable: true);
    if (files.isEmpty || digest(files) != digest(record['files'])) return null;
    final out = scratch.createTempSync('restore-');
    for (final path in files.keys) {
      if (path == 'Podfile.lock' ||
          _private(path) ||
          _firebase.contains(p.basename(path)) ||
          path.contains('\\')) {
        return null;
      }
      _copy(source, out, path);
    }
    if (digest(fileInventory(out, portable: true)) != digest(files)) {
      return null;
    }
    final firebase = {
      for (final ref in references)
        fileHash(File(p.join(state.root.path, ref))): File(
          p.join(state.root.path, ref),
        ),
    };
    final destinations = objectMap(record['firebase'], 'firebase');
    if (!destinations.values.toSet().containsAll(firebase.keys)) return null;
    for (final entry in destinations.entries) {
      final relative = entry.key;
      final file = firebase[entry.value];
      final path = p.normalize(p.join(out.path, relative));
      if (file == null ||
          !p.isRelative(relative) ||
          p.split(relative).contains('..') ||
          relative.contains('\\') ||
          !p.isWithin(out.path, path) ||
          !_firebase.contains(p.basename(path))) {
        return null;
      }
      File(path).parent.createSync(recursive: true);
      file.copySync(path);
    }
    return out;
  } on FileSystemException {
    return null;
  } on FormatException {
    return null;
  }
}
