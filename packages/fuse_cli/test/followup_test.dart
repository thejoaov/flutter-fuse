import 'dart:io';

import 'package:fuse_cli/src/build_properties.dart';
import 'package:fuse_cli/src/config_io.dart';
import 'package:fuse_cli/src/ios_project.dart';
import 'package:fuse_cli/src/local_build.dart';
import 'package:fuse_cli/src/prebuild.dart';
import 'package:fuse_cli/src/native_settings.dart';
import 'package:fuse_cli/src/project_env.dart';
import 'package:fuse_plugin_sdk/fuse_plugin_sdk.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:xml/xml.dart';

void main() {
  late Directory project;

  File fixture(String path, String content) {
    final file = File(p.join(project.path, path));
    file.parent.createSync(recursive: true);
    return file..writeAsStringSync(content);
  }

  setUp(() => project = Directory.systemTemp.createTempSync('fuse-followup-'));
  tearDown(() => project.deleteSync(recursive: true));

  test('dotenv precedence, inherited values and test isolation', () {
    fixture('.env', 'BASE=base\nPUBLIC_HOST=common\nSERVER=from-file\n');
    fixture('.env.development', '''
PUBLIC_HOST=development
DEV=only-dev
''');
    fixture('.env.local', 'PUBLIC_HOST=local\nLOCAL=only-local\n');
    fixture('.env.development.local', r'''
export PUBLIC_HOST="dev-local" # comment
PUBLIC_URL=https://${PUBLIC_HOST}/api
FROM_SERVER="$SERVER"
DEFAULT=${MISSING:-default-value}
CURRENCY='\$100'
DOUBLE_NL="first\nsecond"
DOUBLE_Q="say \"hi\""
DOUBLE_BACKSLASH="literal\\n"
SINGLE_NL='first\nsecond'
''');
    fixture('.env.test.local', 'PUBLIC_HOST=test-local\n');
    const inherited = {'SERVER': 'from-shell'};
    final dev = projectEnvironment(project, inherited: inherited);
    expect(dev, containsPair('PUBLIC_HOST', 'dev-local'));
    expect(dev, containsPair('PUBLIC_URL', 'https://dev-local/api'));
    expect(dev, containsPair('FROM_SERVER', 'from-shell'));
    expect(dev, containsPair('DEFAULT', 'default-value'));
    expect(dev, containsPair('CURRENCY', r'$100'));
    expect(dev, containsPair('DOUBLE_NL', 'first\nsecond'));
    expect(dev, containsPair('DOUBLE_Q', 'say "hi"'));
    expect(dev, containsPair('DOUBLE_BACKSLASH', r'literal\n'));
    expect(dev, containsPair('SINGLE_NL', r'first\nsecond'));
    expect(dev, isNot(contains('SERVER')));
    final testMode = projectEnvironment(
      project,
      mode: 'test',
      inherited: inherited,
    );
    expect(testMode, {'BASE': 'base', 'PUBLIC_HOST': 'test-local'});
    expect(
      projectEnvironment(project, inherited: {'FUSE_NO_DOTENV': '1'}),
      isEmpty,
    );
  });

  test(
    'short Android permissions and resource keys merge without duplicates',
    () {
      final manifest = XmlDocument.parse('''
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.CAMERA"/>
    <application/>
</manifest>''');
      ensureAndroidPermission(manifest, 'CAMERA');
      ensureAndroidPermission(manifest, 'INTERNET');
      ensureAndroidPermission(manifest, 'vendor.permission.CUSTOM');
      const config = AndroidConfig(blockedPermissions: ['INTERNET']);
      for (var pass = 0; pass < 2; pass++) {
        applyAndroidSettings(manifest, config);
      }
      final output = manifest.toXmlString();
      expect(
        RegExp('android.permission.CAMERA').allMatches(output),
        hasLength(1),
      );
      expect(
        RegExp('android.permission.INTERNET').allMatches(output),
        hasLength(1),
      );
      expect(output, contains('android:name="vendor.permission.CUSTOM"'));
      expect(output, contains('tools:node="remove"'));

      final strings = fixture(
        'app/src/main/res/values-b+iw/strings.xml',
        '<resources><string name="manual">Template</string></resources>',
      );
      final locales = androidLocalizedStrings({
        'he': {
          'camera_hint': 'Fallback',
          'android': {'camera_hint': 'Smile!', 'public_label': 'Camera'},
        },
      });
      writeAndroidLocales(project, locales);
      writeAndroidLocales(project, locales);
      final values = strings.readAsStringSync();
      expect(values, contains('Template'));
      expect(values, contains('Smile!'));
      expect(RegExp('name="camera_hint"').allMatches(values), hasLength(1));
    },
  );

  test(
    'Android localized-only keys have a default without duplicating native strings',
    () {
      fixture(
        'app/src/main/res/values/custom.xml',
        '<resources><item type="string" name="manual">Keep</item></resources>',
      );
      final locales = androidLocalizedStrings({
        'pt-BR': {
          'camera_hint': 'Sorria!',
          'manual': 'Preserve',
          'only_pt': 'Olá',
        },
        'en': {'camera_hint': 'Smile!'},
      });
      writeAndroidLocales(project, locales);
      writeAndroidLocaleFallbacks(project, locales);
      final fallback = File(
        p.join(
          project.path,
          'app/src/main/res/values/fuse_locale_fallbacks.xml',
        ),
      );
      final expected = fallback.readAsStringSync();
      expect(expected, contains('Smile!'));
      expect(expected, contains('Olá'));
      expect(expected, isNot(contains('name="manual"')));
      writeAndroidLocaleFallbacks(project, locales);
      expect(fallback.readAsStringSync(), expected);
      writeAndroidLocaleFallbacks(project, const {});
      expect(fallback.readAsStringSync(), expected);
    },
  );

  test('normalizes Android resources and merges iOS privacy declarations', () {
    const type = 'NSPrivacyCollectedDataType';
    const purposes = 'NSPrivacyCollectedDataTypePurposes';
    const types = 'NSPrivacyCollectedDataTypes';
    const linked = 'NSPrivacyCollectedDataTypeLinked';
    const domains = 'NSPrivacyTrackingDomains';
    const tracking = 'NSPrivacyTracking';
    final existing = {
      tracking: true,
      domains: ['old.example.test'],
      types: [
        {
          type: 'NSPrivacyCollectedDataTypeEmailAddress',
          purposes: ['NSPrivacyCollectedDataTypePurposeAppFunctionality'],
          linked: false,
        },
      ],
    };
    final declared = {
      tracking: false,
      domains: ['old.example.test', 'new.example.test'],
      types: [
        {
          type: 'NSPrivacyCollectedDataTypeEmailAddress',
          purposes: ['NSPrivacyCollectedDataTypePurposeAnalytics'],
          linked: true,
        },
      ],
    };
    const permissions = ['CAMERA', 'INTERNET', 'vendor.permission.CUSTOM'];
    const blocked = ['INTERNET'];
    const locales = {
      'pt-BR': {
        'camera_hint': 'Shared',
        'count_label': 1,
        'android': {'camera_hint': 'Sorria!'},
        'ios': {'CFBundleDisplayName': 'Câmera'},
      },
    };
    final privacy = mergePrivacyManifests(existing, declared);
    final manifest = XmlDocument.parse(
      '<manifest xmlns:android="$androidNamespace"><application/></manifest>',
    );
    for (final permission in permissions) {
      ensureAndroidPermission(manifest, permission);
    }
    applyAndroidSettings(
      manifest,
      const AndroidConfig(blockedPermissions: blocked),
    );
    final androidPermissions = [
      for (final entry in manifest.rootElement.findElements('uses-permission'))
        {
          'name': entry.getAttribute('android:name'),
          'blocked': entry.getAttribute('tools:node') == 'remove',
        },
    ];
    final strings = androidLocalizedStrings(locales)['values-b+pt+BR'];
    expect(privacy[tracking], false);
    expect(privacy[domains], ['old.example.test', 'new.example.test']);
    expect(privacy[types], [
      {
        type: 'NSPrivacyCollectedDataTypeEmailAddress',
        purposes: [
          'NSPrivacyCollectedDataTypePurposeAppFunctionality',
          'NSPrivacyCollectedDataTypePurposeAnalytics',
        ],
        linked: false,
      },
    ]);
    expect(strings, {'camera_hint': 'Sorria!', 'count_label': '1'});

    expect(
      androidPermissions,
      unorderedEquals([
        {'name': 'android.permission.CAMERA', 'blocked': false},
        {'name': 'android.permission.INTERNET', 'blocked': true},
        {'name': 'vendor.permission.CUSTOM', 'blocked': false},
      ]),
    );
  });

  test('typed and static build properties preserve Gradle flavors', () {
    fixture('pubspec.yaml', 'name: sample\n');
    final definitions = {
      'fuse.yaml': '''
buildProperties:
  android:
    compileSdkVersion: 36
    minSdkVersion: 24
    targetSdkVersion: 35
    enableMinifyInReleaseBuilds: false
    extraProguardRules: '-keep class sample.Main { *; }'
    extraMavenRepos: ['https://example.test/maven']
''',
      'fuse.toml': '''
[buildProperties.android]
compileSdkVersion = 36
minSdkVersion = 24
targetSdkVersion = 35
enableMinifyInReleaseBuilds = false
extraProguardRules = "-keep class sample.Main { *; }"
extraMavenRepos = ["https://example.test/maven"]
''',
      'fuse.json': '''
{"buildProperties":{"android":{"compileSdkVersion":36,"minSdkVersion":24,
"targetSdkVersion":35,"enableMinifyInReleaseBuilds":false,
"extraProguardRules":"-keep class sample.Main { *; }",
"extraMavenRepos":["https://example.test/maven"]}}}
''',
    };
    for (final entry in definitions.entries) {
      final file = fixture(entry.key, entry.value);
      final config = readStaticConfig(project);
      final app = fixture('app/build.gradle.kts', '''
android {
    compileSdkVersion(35)
    defaultConfig {
        minSdkVersion(21)
        targetSdk = flutter.targetSdkVersion
    }
    productFlavors {
        create("staging") {
            applicationIdSuffix = ".staging"
            minSdk = 27
        }
    }
    buildTypes {
        getByName("release") {
            isMinifyEnabled = true // preserve this comment
        }
    }
}
''');
      final settings = fixture('settings.gradle.kts', '''
dependencyResolutionManagement {
    repositories {
        google()
    }
}
''');
      applyAndroidBuildProperties(project, config.buildProperties.android);
      final updated = app.readAsStringSync();
      expect(updated, contains('compileSdk = 36'));
      expect(updated, contains('minSdk = 24'));
      expect(updated, contains('targetSdk = 35'));
      expect(updated, contains('minSdk = 27'));
      expect(
        updated,
        contains('isMinifyEnabled = false // preserve this comment'),
      );
      expect(updated, contains('proguardFile("fuse-proguard-rules.pro")'));
      expect(
        settings.readAsStringSync(),
        contains('https://example.test/maven'),
      );
      applyAndroidBuildProperties(project, config.buildProperties.android);
      expect(app.readAsStringSync(), updated);
      expect(
        RegExp('example.test/maven').allMatches(settings.readAsStringSync()),
        hasLength(1),
      );
      file.deleteSync();
    }
  });

  test('a named iOS app target leaves an unrelated target unchanged', () {
    MapEntryPbx<VarPbx> value(String key, String value) =>
        MapEntryPbx(key, VarPbx(value));
    MapPbx target(String name) => MapPbx(
      uuid: name,
      children: [
        value('name', name),
        value('productType', '"com.apple.product-type.application"'),
        value('buildConfigurationList', '$name-configurations'),
        ListPbx('buildPhases', [ElementOfListPbx('$name-resources')]),
      ],
    );
    final xcode = Pbxproj(
      path: 'project.pbxproj',
      children: [
        value('rootObject', 'root'),
        MapPbx(
          uuid: 'objects',
          children: [
            MapPbx(
              uuid: 'root',
              children: [
                value('mainGroup', 'main'),
                ListPbx('targets', [
                  ElementOfListPbx('Runner'),
                  ElementOfListPbx('Alternate'),
                ]),
              ],
            ),
            MapPbx(
              uuid: 'main',
              children: [
                ListPbx('children', [ElementOfListPbx('support')]),
              ],
            ),
            MapPbx(
              uuid: 'support',
              children: [
                value('isa', 'PBXGroup'),
                ListPbx('children', [ElementOfListPbx('translations')]),
              ],
            ),
            MapPbx(
              uuid: 'translations',
              children: [
                value('isa', 'PBXVariantGroup'),
                value('name', 'InfoPlist.strings'),
                ListPbx('children', [ElementOfListPbx('pt-BR')]),
              ],
            ),
            MapPbx(
              uuid: 'pt-BR',
              children: [
                value('isa', 'PBXFileReference'),
                value('name', 'pt-BR'),
                value('path', 'pt-BR.lproj/InfoPlist.strings'),
                value('sourceTree', '"<group>"'),
              ],
            ),
            for (final name in ['Runner', 'Alternate']) ...[
              target(name),
              MapPbx(
                uuid: '$name-resources',
                children: [
                  value('isa', 'PBXResourcesBuildPhase'),
                  ListPbx('files', []),
                ],
              ),
              MapPbx(
                uuid: '$name-configurations',
                children: [
                  ListPbx('buildConfigurations', [
                    ElementOfListPbx('$name-debug'),
                  ]),
                ],
              ),
              MapPbx(
                uuid: '$name-debug',
                children: [
                  MapPbx(
                    uuid: 'buildSettings',
                    children: [value('IPHONEOS_DEPLOYMENT_TARGET', '13.0')],
                  ),
                ],
              ),
            ],
          ],
        ),
      ],
    );
    final alternate = IosProject(xcode, targetName: 'Alternate');
    final runner = IosProject(xcode);
    const property = 'IPHONEOS_DEPLOYMENT_TARGET';
    IosProject.set(alternate.settings.single, property, '15.0');
    expect(IosProject.value(alternate.settings.single, property), '15.0');
    expect(IosProject.value(runner.settings.single, property), '13.0');
    for (var run = 0; run < 2; run++) {
      alternate.addLocalizations({
        'pt-BR': 'Fuse/pt-BR.lproj/InfoPlist.strings',
      });
    }
    final variants = alternate.allObjects.where(
      (object) => IosProject.value(object, 'isa') == 'PBXVariantGroup',
    );
    expect(variants.single.uuid, 'translations');
    expect(
      IosProject.value(alternate.object('pt-BR'), 'path'),
      'Fuse/pt-BR.lproj/InfoPlist.strings',
    );
    expect(
      IosProject.value(alternate.object('pt-BR'), 'sourceTree'),
      'SOURCE_ROOT',
    );
    expect(
      alternate.object('Alternate-resources').find<ListPbx>('files')!.length,
      1,
    );
    expect(runner.object('Runner-resources').find<ListPbx>('files')!.length, 0);
  });

  test('local run selects a platform device and forwards options', () async {
    fixture('.env', 'FUSE_TEST_RUN_VALUE=dotenv\n');
    final flutter = fixture('flutter', r"""#!/bin/sh
if [ "$1" = devices ]; then
  printf '%s\n' '[{"id":"android-fake","targetPlatform":"android-arm64"},{"id":"ios-fake","targetPlatform":"ios"}]'
  exit 0
fi
printf '%s\n' "$@" "$FUSE_TEST_RUN_VALUE" > run-arguments.txt
""");
    final chmod = await Process.run('chmod', ['+x', flutter.path]);
    expect(chmod.exitCode, 0);
    final status = await runLocalFlutter(
      project,
      flutter.path,
      platform: 'ios',
      arguments: ['--debug', '--dart-define=MODE=test'],
    );
    expect(status, 0);
    expect(File(p.join(project.path, 'run-arguments.txt')).readAsLinesSync(), [
      'run',
      '-d',
      'ios-fake',
      '--debug',
      '--dart-define=MODE=test',
      'dotenv',
    ]);
    await expectLater(
      runLocalFlutter(
        project,
        flutter.path,
        platform: 'ios',
        device: 'android-fake',
        arguments: [],
      ),
      throwsFormatException,
    );
  }, skip: Platform.isWindows);

  test('iOS Podfile properties keep sibling targets and remain stable', () {
    const original = '''
target 'Runner' do
    use_frameworks! :linkage => :dynamic
    pod 'Existing', '1.0'
end

target 'Alternate' do
  use_frameworks! :linkage => :dynamic
  pod 'Unchanged'
end
''';
    const config = IosBuildProperties(
      useFrameworks: 'static',
      extraPods: [
        IosPodDependency('Existing', version: '2.0'),
        IosPodDependency('Example', path: '../example', modularHeaders: true),
      ],
    );
    final updated = applyIosBuildProperties(original, config, 'Runner');
    expect(updated, contains('    use_frameworks! :linkage => :static'));
    expect(RegExp('use_frameworks!').allMatches(updated), hasLength(2));
    expect(updated, contains("pod 'Existing', '1.0'"));
    expect(
      updated,
      contains(
        "pod 'Example', :path => '../example', :modular_headers => true",
      ),
    );
    expect(
      updated,
      contains(original.substring(original.indexOf("target 'Alternate'"))),
    );
    expect(applyIosBuildProperties(updated, config, 'Runner'), updated);
  });
}
