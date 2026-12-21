import 'dart:io';

import 'package:archive/archive.dart';
import 'package:fuse_cli/src/config_io.dart';
import 'package:fuse_cli/src/launcher_assets.dart';
import 'package:fuse_cli/src/plists.dart';
import 'package:fuse_cli/src/prebuild.dart';
import 'package:fuse_cli/src/runner.dart';
import 'package:fuse_cli/src/template.dart';
import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

void main() {
  late Directory root;
  setUp(() {
    root = Directory.systemTemp.createTempSync('fuse-test-');
    File(
      '${root.path}/pubspec.yaml',
    ).writeAsStringSync('name: camera\nversion: 2.1.0+5\n');
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('failed clean keeps prior native files and partial output', () async {
    File('${root.path}/pubspec.yaml').writeAsStringSync(
      'name: camera\ndependencies:\n  flutter:\n    sdk: flutter\n',
    );
    final original = File('${root.path}/android/original.txt');
    original.parent.createSync();
    original.writeAsStringSync('native edit');
    final archive =
        Archive()
          ..addFile(ArchiveFile.string('android/scaffold.txt', 'template'));
    final template = File('${root.path}/template.tar.gz')
      ..writeAsBytesSync(GZipEncoder().encode(TarEncoder().encode(archive)));
    final registry =
        ModRegistry()..withDangerousMod(FusePlatform.android, (context) {
          File(
            '${context.projectRoot.path}/android/plugin.txt',
          ).writeAsStringSync('partial output');
          throw StateError('mod failed');
        });
    await expectLater(
      executeCommand(
        root,
        const FuseConfig(android: AndroidConfig(package: 'dev.fuse.camera')),
        registry,
        {
          'command': 'prebuild',
          'platform': 'android',
          'template': template.path,
          'install': false,
          'initialGitClean': true,
        },
      ),
      throwsStateError,
    );
    final saved =
        Directory(
          '${root.path}/.dart_tool/fuse',
        ).listSync().whereType<Directory>().single;
    expect(
      File('${saved.path}/android/original.txt').readAsStringSync(),
      'native edit',
    );
    expect(
      File('${root.path}/android/plugin.txt').readAsStringSync(),
      'partial output',
    );
    expect(original.existsSync(), isFalse);
  });

  test('static config reports unknown keys but permits open mappings', () {
    final file = File('${root.path}/fuse.yaml');
    file.writeAsStringSync('''
icons: brand.png
android:
  permissons: [android.permission.CAMERA]
ios:
  bundleIdentifer: dev.fuse.camera
  infoPlist:
    CustomKey: value
plugins:
  - name: camera
    optons: {}
    options:
      message: Take a photo.
extra:
  pluginData: value
''');
    final warnings = <String>[];
    final config = readStaticConfig(root, warn: warnings.add);
    expect(warnings, [
      for (final key in [
        'icons',
        'android.permissons',
        'ios.bundleIdentifer',
        'plugins[0].optons',
      ])
        '${file.path}: Unknown configuration key "$key".',
    ]);
    expect(config.android.permissions, isEmpty);
    expect(config.plugins.single.options, {'message': 'Take a photo.'});
    expect(config.ios.infoPlist, {'CustomKey': 'value'});
  });

  test('normalizes URL scheme scopes and the default orientation', () {
    File('${root.path}/fuse.yaml').writeAsStringSync('''
scheme: fusecamera
orientation: default
android:
  scheme: [fuseandroid]
ios:
  scheme: fuseios
''');
    final config = readStaticConfig(root);
    expect(config.schemes, ['fusecamera']);
    expect(config.android.schemes, ['fuseandroid']);
    expect(config.ios.schemes, ['fuseios']);
    expect(config.orientation, FuseOrientation.system);
    expect(config.copyWith(name: 'renamed').schemes, ['fusecamera']);
  });

  test('native schemes and orientation preserve the Android launcher', () {
    final manifest = XmlDocument.parse('''
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
  <application>
    <activity android:name=".MainActivity" android:launchMode="singleTop">
      <intent-filter>
        <action android:name="android.intent.action.MAIN"/>
        <category android:name="android.intent.category.LAUNCHER"/>
      </intent-filter>
      <intent-filter>
        <action android:name="android.intent.action.VIEW"/>
        <category android:name="android.intent.category.DEFAULT"/>
        <category android:name="android.intent.category.BROWSABLE"/>
        <data android:scheme="fusecamera"/>
        <data android:host="example.test"/>
      </intent-filter>
    </activity>
  </application>
</manifest>
''');
    final app = manifest.rootElement.getElement('application')!;
    const config = FuseConfig(
      schemes: ['fusecamera'],
      android: AndroidConfig(schemes: ['fusecamera', 'fuseandroid']),
      ios: IosConfig(schemes: ['fuseios'], bundleIdentifier: 'dev.fuse.camera'),
      orientation: FuseOrientation.landscape,
    );
    applyAndroidLinksAndOrientation(app, config);
    applyAndroidLinksAndOrientation(app, config);
    final activity = app.getElement('activity')!;
    expect(activity.getAttribute('android:launchMode'), 'singleTop');
    expect(activity.getAttribute('android:screenOrientation'), 'landscape');
    final filters = activity.findElements('intent-filter').toList();
    expect(filters, hasLength(3));
    expect(
      filters[1].findElements('data').last.getAttribute('android:host'),
      'example.test',
    );
    expect(
      filters.last
          .findElements('data')
          .map((x) => x.getAttribute('android:scheme')),
      ['fusecamera', 'fuseandroid'],
    );
    final plist = <String, Object?>{
      'UISupportedInterfaceOrientations~ipad': [],
    };
    applyIosLinksAndOrientation(plist, config);
    expect(plist['CFBundleURLTypes'], [
      {
        'CFBundleURLSchemes': ['fusecamera', 'fuseios', 'dev.fuse.camera'],
      },
    ]);
    expect(plist['UISupportedInterfaceOrientations'], [
      'UIInterfaceOrientationLandscapeLeft',
      'UIInterfaceOrientationLandscapeRight',
    ]);
    expect(
      plist['UISupportedInterfaceOrientations~ipad'],
      plist['UISupportedInterfaceOrientations'],
    );
  });

  test('a subdirectory never selects a parent app implicitly', () {
    final child = Directory('${root.path}/lib')..createSync();
    expect(() => appRoot(child), throwsFormatException);
    expect(appRoot(root).path, root.path);
  });

  test('prebuild refuses a Flutter plugin package', () {
    File('${root.path}/pubspec.yaml').writeAsStringSync(
      'name: camera\ndependencies:\n  flutter:\n    sdk: flutter\nflutter:\n  plugin: {}\n',
    );
    expect(() => requireFlutterApp(root), throwsFormatException);
  });

  test('prebuild refuses a Flutter add-to-app module', () {
    File('${root.path}/pubspec.yaml').writeAsStringSync(
      'name: module\ndependencies:\n  flutter:\n    sdk: flutter\nflutter:\n  module: {}\n',
    );
    expect(() => requireFlutterApp(root), throwsFormatException);
  });

  test('local template paths are resolved from the caller', () {
    final archive = File('${root.path}/example.tgz')
      ..writeAsStringSync('fixture');
    expect(templateReference('./example.tgz', root), archive.path);
    expect(templateReference('file:./example.tgz', root), archive.path);
    expect(templateReference('owner/repo', root), 'owner/repo');
    expect(
      () => templateReference('./missing.tgz', root),
      throwsFormatException,
    );
  });

  test('selects requested targets and skips unsupported Windows iOS', () {
    expect(
      selectPlatforms(FusePlatform.values, requested: 'all', windows: true),
      [FusePlatform.android],
    );
    expect(
      selectPlatforms([FusePlatform.ios], requested: 'android', windows: false),
      [FusePlatform.android],
    );
    expect(
      selectPlatforms([FusePlatform.ios], requested: 'all', windows: false),
      [FusePlatform.ios],
    );
  });

  test(
    'icon import preserves referenced assets and omits unrelated resources',
    () {
      final source = Directory('${root.path}/android/res');
      void create(String path, String contents) {
        final file = File('${source.path}/$path');
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(contents);
      }

      create(
        'mipmap-anydpi-v26/ic_launcher.xml',
        '<adaptive-icon><foreground android:drawable="@drawable/foreground"/>'
            '<background android:drawable="@color/icon_background"/></adaptive-icon>',
      );
      create('drawable/foreground.png', 'fixture bytes');
      create('drawable/unrelated.png', 'unrelated');
      create(
        'values/colors.xml',
        '<resources><color name="icon_background">#FFFFFF</color>'
            '<color name="unrelated">#000000</color></resources>',
      );
      final output = Directory('${root.path}/fuse-assets/android-launcher');
      expect(importAndroidIcons(source, output, ['@mipmap/ic_launcher']), 3);
      expect(
        File('${output.path}/drawable/foreground.png').existsSync(),
        isTrue,
      );
      expect(
        File('${output.path}/drawable/unrelated.png').existsSync(),
        isFalse,
      );
      expect(
        File(
          '${output.path}/values/fuse_launcher_color_icon_background.xml',
        ).readAsStringSync(),
        isNot(contains('unrelated')),
      );
    },
  );

  test('static formats normalize equivalent values', () {
    final sources = {
      'fuse.yaml':
          'name: Demo\nandroid:\n  package: dev.fuse.camera\nplugins:\n  - [camera, {enabled: true}]',
      'fuse.yml':
          'name: Demo\nandroid:\n  package: dev.fuse.camera\nplugins:\n  - [camera, {enabled: true}]',
      'fuse.toml':
          'name = "Demo"\n[android]\npackage = "dev.fuse.camera"\n[[plugins]]\nname = "camera"\n[plugins.options]\nenabled = true',
      'fuse.json':
          '{"name":"Demo","android":{"package":"dev.fuse.camera"},"plugins":[["camera",{"enabled":true}]]}',
    };
    for (final entry in sources.entries) {
      final file = File('${root.path}/${entry.key}')
        ..writeAsStringSync(entry.value);
      final config = readStaticConfig(root);
      expect(config.name, 'Demo');
      expect(config.android.package, 'dev.fuse.camera');
      expect(config.android.versionCode, 5);
      expect(config.ios.buildNumber, '5');
      expect(config.version, '2.1.0');
      expect(config.plugins.single.reference, 'camera');
      expect(config.plugins.single.options, {'enabled': true});
      file.deleteSync();
    }
  });

  test('static precedence and dynamic copy retain settings', () {
    File('${root.path}/fuse.yaml').writeAsStringSync('name: YAML');
    File('${root.path}/fuse.json').writeAsStringSync('{"name":"JSON"}');
    final config = readStaticConfig(root);
    expect(config.name, 'YAML');
    expect(config.copyWith(name: 'Dart').version, config.version);
  });

  test('run-once uses the first options within each evaluation', () {
    var config = const FuseConfig();
    final mods = ModRegistry();
    final plugin = createRunOncePlugin(
      (config, mods, options) =>
          config.copyWith(name: options['name'] as String),
      'camera',
    );
    config = plugin(config, mods, {'name': 'first'});
    config = plugin(config, mods, {'name': 'second'});
    expect(config.name, 'first');
    expect(plugin(config, ModRegistry(), {'name': 'third'}).name, 'third');
  });

  test('manifest permission insertion is idempotent', () {
    final manifest = XmlDocument.parse(
      '<manifest xmlns:android="http://schemas.android.com/apk/res/android"><application /></manifest>',
    );
    ensureAndroidPermission(manifest, 'android.permission.CAMERA');
    ensureAndroidPermission(manifest, 'android.permission.CAMERA');
    expect(manifest.rootElement.findElements('uses-permission'), hasLength(1));
  });

  test('invalid Android application ID is refused only when selected', () {
    final config = FuseConfig(android: AndroidConfig(package: '../oops'));
    expect(
      () => validateIdentifiers(config, [FusePlatform.android]),
      throwsFormatException,
    );
    expect(
      () => validateIdentifiers(config, [FusePlatform.ios]),
      returnsNormally,
    );
  });

  test(
    'plist dictionary retains nested scalar types and nonstring XML nodes',
    () {
      final values = <String, Object?>{
        'nested': {
          'key': [true, 12, 3.5, 'a&b'],
        },
        'date': const PlistLiteral('date', '2026-12-19T00:00:00Z'),
      };
      final source = encodePlist(values);
      final parsed = decodePlist(source);
      expect(parsed['nested'], values['nested']);
      expect((parsed['date'] as PlistLiteral).type, 'date');
      expect(source, contains('a&amp;b'));
    },
  );

  test(
    'generated import references are escaped and keep their registered keys',
    () {
      final source = generateEntrypoint({
        r'./a$b.dart': Uri.file(r'/tmp/a$b.dart'),
      }, null);
      expect(source, contains(r'"./a\$b.dart": p0.createPlugin'));
      expect(source, contains(r'import "file:///tmp/a\$b.dart" as p0;'));
    },
  );
}
