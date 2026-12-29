part of 'native_modules.dart';

bool _depends(Directory root, String name) =>
    (readPubspec(root)['dependencies'] as Map?)?.containsKey(name) ?? false;

bool hasNativeDependency(Directory root) => _depends(root, 'fuse_native');

bool nativeBuildConfigured(Directory root) {
  if (!hasNativeDependency(root)) return false;
  final ios = IosProject.findProject(Directory(p.join(root.path, 'ios')));
  return [
    if (ios != null) ios,
    for (final name in ['build.gradle.kts', 'build.gradle'])
      File(p.join(root.path, 'android', 'app', name)),
  ].any((file) {
    if (!file.existsSync()) return false;
    final text = file.readAsStringSync();
    return text.contains('fuseNativeSync') ||
        text.contains('fuse_cli native sync --platform ios');
  });
}

/// Prepare all project edits before writing either platform. Sync itself only
/// updates generated files, so an ordinary build never rewrites project files.
void configureNative(
  Directory root,
  PackageConfig packages,
  Uri config,
  String platform, {
  required bool setup,
  bool apply = false,
}) {
  if (!hasNativeDependency(root)) {
    throw const FormatException(
      'Run flutter pub add fuse_native, then fuse native setup --apply.',
    );
  }
  if (packages['fuse_cli'] == null) {
    throw const FormatException(
      'Add fuse_cli to dev_dependencies for build-time synchronization.',
    );
  }
  final targets = {
    for (final t in FusePlatform.values)
      if ((platform == 'all' &&
              Directory(p.join(root.path, t.name)).existsSync()) ||
          platform == t.name)
        t,
  };
  if (targets.isEmpty) {
    throw const FormatException(
      'No native project. Create ios/ or android/ or use fuse prebuild.',
    );
  }
  final modules = discoverNativeModules(root, packages, platforms: targets);
  modules.warnings.forEach(stderr.writeln);
  final build = NativeBuild(modules, packages, config);
  final changes = <File, String>{};
  if (setup) {
    for (final target in targets) {
      final dir = Directory(p.join(root.path, target.name));
      if (target == FusePlatform.ios) {
        final file = IosProject.findProject(dir);
        if (file == null) throw const FormatException(_iosHelp);
        final project = Pbxproj.parse(file.readAsStringSync(), path: file.path);
        build.xcode(project);
        changes[file] = project.toString();
        stdout.writeln(
          '${file.path} — compile $_swiftFile and sync before the Flutter build phase.',
        );
      } else {
        final file =
            ['build.gradle.kts', 'build.gradle']
                .map((f) => File(p.join(dir.path, 'app', f)))
                .where((f) => f.existsSync())
                .firstOrNull;
        if (file == null) throw const FormatException(_androidHelp);
        changes[file] = build.gradle(file.readAsStringSync(), dir);
        stdout.writeln(
          '${file.path} — configure Compose, native sources and the fuseNativeSync build task.',
        );
      }
    }
    if (!apply) {
      stdout.writeln(
        'Preview only. Repeat with --apply to write these changes.',
      );
      return;
    }
  }
  build.prepare();
  for (final t in targets) {
    build.write(t, Directory(p.join(root.path, t.name)));
  }
  changes.forEach(_write);
}

const _iosHelp =
    'Add FuseModules/FuseModules.swift to Compile Sources and run dart run fuse_cli native sync --platform ios from the app root before xcode_backend.sh build.';
const _androidHelp =
    'Apply the Compose compiler and run dart run fuse_cli native sync --platform android before compileFlutterBuild and compileKotlin in the app Gradle project.';

class NativeBuild {
  NativeBuild(this.modules, this.packages, this.config);
  final NativeModuleSet modules;
  final PackageConfig packages;
  final Uri config;
  Directory get root => modules.root;
  bool get router =>
      _depends(root, 'fuse_router') &&
      Directory(p.join(root.path, 'lib', 'app')).existsSync();
  Map<String, dynamic> routes = const {};
  List<File> sources = [];
  void prepare() {
    writeDartModules(modules);
    if (!router) return;
    final generator = packages['fuse_router_generator'];
    if (generator == null) {
      throw const FormatException(
        'Add fuse_router_generator to dev_dependencies and run flutter pub get.',
      );
    }
    final tmp = Directory.systemTemp.createTempSync('fuse_routes');
    try {
      final metadata = File(p.join(tmp.path, 'routes.json'));
      final executable = Platform.resolvedExecutable;
      final result = Process.runSync(
        p.basenameWithoutExtension(executable) == 'dart' ? executable : 'dart',
        [
          '--packages=${config.toFilePath()}',
          generator.root.resolve('bin/fuse_router_generator.dart').toFilePath(),
          '--native-output=${metadata.path}',
        ],
        workingDirectory: root.path,
      );
      if (result.exitCode != 0) throw FormatException(result.stderr.toString());
      if (result.stderr.toString().isNotEmpty) stderr.write(result.stderr);
      routes = jsonDecode(metadata.readAsStringSync()) as Map<String, dynamic>;
      sources =
          Directory(p.join(root.path, 'lib', 'app'))
              .listSync(recursive: true, followLinks: false)
              .whereType<File>()
              .where((f) => ['.swift', '.kt'].contains(p.extension(f.path)))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
    } finally {
      tmp.deleteSync(recursive: true);
    }
  }

  String lines(String kind, String lang) =>
      ((routes[kind] as Map?)?[lang] as List?)?.join('\n') ?? '';
  String runtime(String lang) => File.fromUri(
    packages['fuse_router']!.root.resolve('native/FuseRoutes.$lang'),
  ).readAsStringSync().replaceFirst('// ROUTES', lines('helpers', lang));

  IosSources get iosSources {
    final other = IosSources.collect(root, modules.iosEntries, owner: _owner);
    return IosSources(
      compiled: [
        _swiftFile,
        ...other.compiled.where((s) => !s.endsWith('.swift')),
      ],
      resources: other.resources,
    );
  }

  void xcode(Pbxproj project, {String? target}) {
    final editor = XcodeEditor(project, owner: _owner, target: target);
    final phase =
        editor.linked(editor.app, 'buildPhases').where((s) {
          final script = XcodeEditor.value(s, 'shellScript') ?? '';
          return script.contains('xcode_backend.sh') &&
              RegExp(r'\sbuild\b').hasMatch(script);
        }).firstOrNull;
    if (phase == null) throw const FormatException(_iosHelp);
    final script = XcodeEditor.value(phase, 'shellScript')!;
    if (!script.contains('fuse_cli native sync --platform ios')) {
      const hook =
          r'''(cd "$SRCROOT/.." && "$FLUTTER_ROOT/bin/cache/dart-sdk/bin/dart" run fuse_cli native sync --platform ios) || exit $?
''';
      phase
        ..remove('shellScript')
        ..add(XcodeEditor.entry('shellScript', hook + script));
    }
    // Xcode can regenerate any of these inputs independently on an
    // incremental build. Declare them so regeneration precedes sync.
    final inputs = editor.listOf(phase, 'inputPaths');
    for (final path in _swiftBuildInputs()) {
      final value = jsonEncode(path);
      if (!inputs.any((e) => e.value == value)) {
        inputs.add(ElementOfListPbx(value));
      }
    }
    editor.replaceAppSources(iosSources, group: 'Modules');
  }

  String gradle(String text, Directory dir) {
    final kts = File(p.join(dir.path, 'app', 'build.gradle.kts')).existsSync();
    if (!text.contains('dev.flutter.flutter-gradle-plugin') ||
        !RegExp(r'android\s*\{').hasMatch(text)) {
      throw const FormatException(_androidHelp);
    }
    final original = text.replaceAll(
      RegExp(r'\n*// Fuse sync begin[\s\S]*?// Fuse sync end'),
      '',
    );
    final patched = attachAndroidSources(
      original,
      [
        ..._androidSources(modules),
        AndroidSources(
          compose: true,
          platforms: [_composeBom],
          dependencies: _composeLibraries,
        ),
      ],
      owner: _owner,
      root: root,
      native: dir,
    );
    const task = r'''// Fuse sync begin
tasks.register("fuseNativeSync", Exec::class) {
    val properties = java.util.Properties()
    rootProject.file("local.properties").inputStream().use { properties.load(it) }
    val flutterSdk = properties.getProperty("flutter.sdk")
    workingDir(rootProject.projectDir.parentFile)
    commandLine("$flutterSdk/bin/cache/dart-sdk/bin/dart", "run", "fuse_cli", "native", "sync", "--platform", "android")
}
tasks.configureEach {
    if (name == "preBuild" || name.startsWith("compileFlutterBuild") ||
        (name.startsWith("compile") && name.endsWith("Kotlin"))) {
        dependsOn("fuseNativeSync")
    }
}
// Fuse sync end
''';
    const dep = 'import java.util.Properties as FuseProperties';
    if (kts) {
      return (patched.contains(dep) ? patched : '$dep\n$patched') +
          task.replaceFirst('java.util.Properties()', 'FuseProperties()');
    }
    return patched +
        (task
            .replaceAll('Exec::class', 'Exec')
            .replaceAll('val ', 'def ')
            .replaceFirst(
              'java.util.Properties()',
              'new java.util.Properties()',
            )
            .replaceAll('.use {', '.withCloseable {'));
  }

  void prebuild(ModRegistry mods) {
    prepare();
    mods.withXcodeProject((project, context) {
      xcode(project, target: context.config.ios.target);
      return project;
    });
    mods.withAppBuildGradle(
      (text, context) => gradle(text, context.platformRoot),
    );
    for (final t in FusePlatform.values) {
      mods.withFinalizedMod(t, (context) => write(t, context.platformRoot));
    }
  }

  void write(FusePlatform platform, Directory dir) {
    if (platform == FusePlatform.ios) {
      final entries = lines('entries', 'swift');
      final buffer = StringBuffer(
        swiftModules(
          modules.on(platform),
          registrations: entries.isEmpty ? '' : '$entries\n',
        ),
      );
      if (entries.isNotEmpty) buffer.writeln(runtime('swift'));
      // Module and route discovery can both find the same component.
      final files = <String>{
        ...IosSources.collect(root, modules.iosEntries, owner: _owner).compiled
            .where((f) => f.endsWith('.swift'))
            .map((f) => p.normalize(p.join(root.path, 'ios', f))),
        ...sources.where((f) => f.path.endsWith('.swift')).map((f) => f.path),
      };
      final swift = <String, String>{};
      final basenames = <String>{}, repeated = <String>{};
      for (final file in files) {
        if (!basenames.add(p.basename(file))) repeated.add(p.basename(file));
      }
      for (final file in files) {
        final path = p.split(p.relative(file, from: root.path)).join('/');
        final adapter = (routes['swiftAdapters'] as Map?)?[path] ?? '';
        // Swift requires #fileID to be unique even for #sourceLocation.
        final original = File(file).readAsStringSync();
        final body =
            repeated.contains(p.basename(file))
                ? '// Source: ${jsonEncode(path)}\n$original'
                : '#sourceLocation(file: ${jsonEncode(path)}, line: 1)\n$original\n#sourceLocation()';
        swift[path] = '''
// Generated by Fuse. Do not edit.
import Flutter
import SwiftUI
import fuse_native
$body
$adapter''';
      }
      writeSwiftSources(dir, buffer.toString(), swift);
      return;
    }
    final folder = Directory(
      p.join(dir.path, 'app', 'src', 'main', 'kotlin', _owner, 'generated'),
    );
    final entries = lines('entries', 'kt');
    final implicit =
        (routes['kotlinPackages'] as Map?)?.cast<String, String>() ??
        const <String, String>{};
    String relative(String path) =>
        p.split(p.relative(path, from: root.path)).join('/');
    String packageOf(NativeUnit unit) =>
        implicit[relative(unit.android!.path)] ?? kotlinPackage(unit);
    final components = [
      for (final e in implicit.entries)
        if (e.key.split('/').contains('_components')) e.value,
    ];
    final units = modules.on(platform);
    final files = <String, String>{
      'FuseModules.kt': kotlinModules(
        units,
        packageOf: packageOf,
        registrations: entries.isEmpty ? '' : '$entries\n',
      ),
      for (final u in units)
        '${u.contract.spec}.g.kt': kotlinContract(u, packageOf: packageOf),
      if (entries.isNotEmpty || units.any((u) => u.contract.isView))
        'ComposePlatformView.kt': composeHost,
      if (entries.isNotEmpty) 'FuseRoutes.kt': runtime('kt'),
    };
    final paths = <String>{
      ...modules.androidFiles.values.map((f) => f.path),
      ...sources.where((f) => f.path.endsWith('.kt')).map((f) => f.path),
    };
    for (final (i, path) in paths.indexed) {
      final code = File(path).readAsStringSync();
      final source = relative(path);
      final adapter = (routes['kotlinAdapters'] as Map?)?[source] ?? '';
      final package = implicit[source];
      final body =
          package == null ? code : kotlinSource(code, package, components);
      files['FuseSource$i.kt'] =
          '// Generated by Fuse. Source: $source\n$body\n$adapter';
    }
    if (folder.existsSync()) {
      for (final file
          in folder.listSync(followLinks: false).whereType<File>()) {
        if (!file.path.endsWith('.kt')) continue;
        if (!file.readAsStringSync().startsWith('// Generated by Fuse.')) {
          if (files.containsKey(p.basename(file.path))) {
            throw FormatException(
              'Move the custom source ${file.path} before setup.',
            );
          }
          continue;
        }
        if (!files.containsKey(p.basename(file.path))) file.deleteSync();
      }
    }
    files.forEach(
      (name, code) => _write(File(p.join(folder.path, name)), code),
    );
  }
}
