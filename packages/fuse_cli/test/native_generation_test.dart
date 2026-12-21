import 'dart:collection';
import 'dart:io';

import 'package:fuse_cli/src/config_io.dart';
import 'package:fuse_cli/src/gradle.dart';
import 'package:fuse_cli/src/native_settings.dart';
import 'package:fuse_cli/src/prebuild_setup.dart';
import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

void main() {
  test(
    'a base mod can wrap previous handlers and expose provider results',
    () async {
      const first = ModKey<String>(FusePlatform.android, 'first');
      const second = ModKey<String>(FusePlatform.android, 'second');
      final registry = ModRegistry();
      final events = <String>[];
      registry.registerFrom('first plugin', () {
        registry.withBaseMod(first, (value, context, next) {
          fail('A skipEmptyMod registration must not create a chain.');
        }, skipEmptyMod: true);
        registry.withMod(first, (value, context) => '$value-A');
      });
      registry.registerFrom('second plugin', () {
        registry.withBaseMod(first, (value, context, next) async {
          final previous = await next('$value-B');
          return '$previous-C';
        });
      });
      registry.withProvider(
        first,
        ModProvider(
          read: (context) => 'template',
          write: (value, context) => events.add(value),
          introspect: (value) => value,
        ),
      );
      registry.withMod(
        second,
        (value, context) => context.results['first'] as String,
      );
      registry.withProvider(
        second,
        ModProvider(
          read: (_) => '',
          write: (value, _) => events.add(value),
          introspect: (value) => value,
        ),
      );
      registry.validateProviders();
      expect(
        () => registry.withProvider(
          first,
          ModProvider(read: (_) => '', write: (_, _) {}),
        ),
        throwsStateError,
      );
      expect(registry.registrations.take(2), [
        {'mod': 'android.first', 'plugin': 'first plugin'},
        {'mod': 'android.first', 'plugin': 'second plugin'},
      ]);
      for (final introspect in [true, false]) {
        final results = <String, Object?>{};
        final context = ModContext(
          projectRoot: Directory.current,
          platform: FusePlatform.android,
          config: const FuseConfig(),
          introspect: introspect,
          results: UnmodifiableMapView(results),
        );
        await registry.applyProviders(context, results);
        expect(results, {
          'first': 'template-B-A-C',
          'second': 'template-B-A-C',
        });
        expect(
          events,
          introspect ? isEmpty : ['template-B-A-C', 'template-B-A-C'],
        );
      }
    },
  );

  test('custom provider accepts actions from a later plugin', () async {
    const key = ModKey<String>(FusePlatform.ios, 'shared');
    final registry = ModRegistry();
    final writes = <String>[];
    registry.registerFrom('provider author', () {
      registry.withProvider(
        key,
        ModProvider(
          read: (_) => 'template',
          write: (value, _) => writes.add(value),
        ),
      );
    });
    registry.registerFrom('dependent plugin', () {
      registry.withMod(key, (value, _) => '$value edit');
    });
    await registry.applyProviders(
      ModContext(
        projectRoot: Directory.current,
        platform: FusePlatform.ios,
        config: const FuseConfig(),
        introspect: false,
      ),
      {},
    );
    expect(writes, ['template edit']);
  });

  test('Gradle property calls are replaced as complete expressions', () {
    const gradle = """
android {
  defaultConfig {
    versionCode = flutter.versionCode.toInt() // keep comment
    versionName = providers.gradleProperty(
      "app.version"
    ).get()
    minSdk = flutter.minSdkVersion
  }
}
""";
    final android = gradleBlock(gradle, 'android')!;
    final defaults =
        gradleBlock(
          gradle,
          'defaultConfig',
          start: android.start,
          end: android.end,
        )!;
    final result = rewriteGradleProperties(gradle, defaults, {
      'versionCode': '42',
      'versionName': '"1.2"',
    });
    expect(result, contains('versionCode = 42 // keep comment'));
    expect(
      result,
      contains('versionName = "1.2"\n    minSdk = flutter.minSdkVersion'),
    );
  });

  test('CI requires identifiers only for the selected platforms', () {
    expect(
      () => ensureApplicationIds(
        Directory.current,
        const FuseConfig(),
        [FusePlatform.android],
        'app',
        interactive: false,
      ),
      throwsA(
        isA<FormatException>()
            .having(
              (error) => error.message,
              'message',
              contains('android.package'),
            )
            .having(
              (error) => error.message,
              'message',
              isNot(contains('ios.bundleIdentifier')),
            ),
      ),
    );
    const config = FuseConfig(android: AndroidConfig(package: 'dev.fuse.app'));
    expect(
      ensureApplicationIds(
        Directory.current,
        config,
        [FusePlatform.android],
        'app',
        interactive: false,
      ),
      same(config),
    );
  });

  test('Google Services applies once to legacy Gradle scripts', () {
    final root = Directory.systemTemp.createTempSync('fuse-google-services-');
    addTearDown(() => root.deleteSync(recursive: true));
    final module = Directory('${root.path}/android/app')
      ..createSync(recursive: true);
    final projectBuild = File('${module.parent.path}/build.gradle')
      ..writeAsStringSync(
        'buildscript { dependencies { classpath "some:library:1" } }',
      );
    final appBuild = File('${module.path}/build.gradle')
      ..writeAsStringSync("apply plugin: 'com.android.application'\n");
    File(
      '${root.path}/google-services.json',
    ).writeAsStringSync('{"project_info": {}}');
    applyAndroidGoogleServices(root, module.parent, 'google-services.json');
    final project = projectBuild.readAsStringSync();
    final app = appBuild.readAsStringSync();
    expect(project, contains("classpath 'com.google.gms:google-services:"));
    expect(app, contains("apply plugin: 'com.google.gms.google-services'"));
    applyAndroidGoogleServices(root, module.parent, 'google-services.json');
    expect(projectBuild.readAsStringSync(), project);
    expect(appBuild.readAsStringSync(), app);
    expect(
      File('${module.path}/google-services.json').readAsStringSync(),
      '{"project_info": {}}',
    );
  });

  test('app link changes are idempotent and keep manual filters', () {
    final manifest = XmlDocument.parse('''
<manifest xmlns:android="$androidNamespace">
  <uses-permission android:name="android.permission.CAMERA"/>
  <application>
    <activity android:name=".MainActivity">
      <intent-filter>
        <action android:name="android.intent.action.MAIN"/>
        <category android:name="android.intent.category.LAUNCHER"/>
      </intent-filter>
      <intent-filter><action android:name="custom.action"/></intent-filter>
    </activity>
  </application>
</manifest>
''');
    const config = AndroidConfig(
      blockedPermissions: ['android.permission.CAMERA'],
      softwareKeyboardLayoutMode: 'pan',
      intentFilters: [
        {
          'action': 'VIEW',
          'autoVerify': true,
          'category': ['DEFAULT', 'BROWSABLE'],
          'data': {
            'scheme': 'https',
            'host': 'example.test',
            'pathPrefix': '/product',
          },
        },
      ],
    );
    applyAndroidSettings(manifest, config);
    final first = manifest.toXmlString();
    applyAndroidSettings(manifest, config);
    expect(manifest.toXmlString(), first);
    expect(first, contains('android:autoVerify="true"'));
    expect(first, contains('tools:node="remove"'));
    expect(first, contains('android:windowSoftInputMode="adjustPan"'));
    applyAndroidSettings(manifest, const AndroidConfig());
    final removed = manifest.toXmlString();
    expect(removed, isNot(contains('android:autoVerify')));
    expect(removed, contains('custom.action'));
  });

  test(
    'Gradle defaults update while flavor identity and versions stay intact',
    () {
      const source = '''
android {
    namespace = "dev.example.old"
    // } fake closing bracket
    defaultConfig {
        applicationId = "dev.example.old"
        versionName = flutter.versionName
        versionCode = flutter.versionCode
    }
    productFlavors {
        create("qa") {
            applicationId = "dev.example.qa"
            versionName = "9.0"
            versionCode = 90
        }
    }
}
''';
      final android = gradleBlock(source, 'android')!;
      final defaults =
          gradleBlock(
            source,
            'defaultConfig',
            start: android.start,
            end: android.end,
          )!;
      final result = rewriteGradleProperties(source, defaults, {
        'applicationId': '"dev.example.app"',
        'versionName': '"1.2"',
        'versionCode': '12',
      });
      expect(result, contains('applicationId = "dev.example.app"'));
      expect(result, contains('versionName = "1.2"'));
      expect(result, contains('versionCode = 12'));
      expect(
        result,
        contains(source.substring(source.indexOf('    productFlavors'))),
      );
    },
  );

  test(
    'template dependencies preserve direct app declarations and comments',
    () {
      final root = Directory.systemTemp.createTempSync(
        'fuse-template-pubspec-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final app = Directory('${root.path}/app')..createSync();
      final template = Directory('${root.path}/template')..createSync();
      final pubspec = File('${app.path}/pubspec.yaml')..writeAsStringSync('''
name: app
dependencies:
  flutter:
    sdk: flutter
  collection: ^1.19.0 # app choice
dev_dependencies:
  path: ^1.9.1
''');
      File('${template.path}/pubspec.yaml').writeAsStringSync('''
name: template
dependencies:
  collection: ^1.18.0
  path: ^1.8.0
  plugin: ^2.1.0
  skip_me: ^1.0.0
''');
      expect(mergeTemplateDependencies(app, template, {'skip_me'}), [
        'path',
        'plugin',
      ]);
      expect(mergeTemplateDependencies(app, template, {'skip_me'}), isEmpty);
      expect(pubspec.readAsStringSync(), contains('# app choice'));
      final manifest = readPubspec(app);
      expect(manifest['dependencies'], containsPair('collection', '^1.19.0'));
      expect(manifest['dependencies'], containsPair('path', '^1.9.1'));
      expect(manifest['dependencies'], containsPair('plugin', '^2.1.0'));
      expect(manifest['dependencies'], isNot(contains('skip_me')));
      expect(manifest['dev_dependencies'], isNot(contains('path')));
    },
  );
}
