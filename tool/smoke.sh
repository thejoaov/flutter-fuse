#!/bin/sh
set -eu
export CI=1

project=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
flutter=${FUSE_FLUTTER:-flutter}
dart=${FUSE_DART:-dart}
if [ -n "${FUSE_SMOKE_DIR:-}" ]; then
  work=$(mktemp -d "$FUSE_SMOKE_DIR/fuse-smoke.XXXXXX")
else
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
fi
app="$work/fuse_demo"
"$flutter" create --no-pub --platforms=android,ios --project-name=fuse_demo "$app" >&2
rm -rf "$app/android" "$app/ios"
cat >> "$app/pubspec.yaml" <<YAML

dependency_overrides:
  fuse_plugin_sdk:
    path: $project/packages/fuse_plugin_sdk
YAML
cd "$app"
"$flutter" pub add --dev --path="$project/packages/fuse_cli" fuse_cli >&2
cp "$project/examples/camera/fuse.yaml" .
mkdir plugins
cp "$project/examples/camera/plugins/camera.dart" plugins/
"$dart" run fuse_cli config --type introspect --json > "$work/sample-config.json"
grep -q 'Take a profile photo.' "$work/sample-config.json"
printf 'PASS the distributed camera example resolves and applies its plist mod\n'
cat > fuse.config.dart <<'DART'
import 'dart:io';
import 'package:fuse_cli/config.dart';

FuseConfig configure(FuseConfigContext context) {
  print('Evaluating camera demo configuration');
  return context.config.copyWith(
  plugins: [
    PluginRegistration(
      Platform.environment['FUSE_SMOKE_PLUGIN'] ?? './plugins/camera.dart',
      options: {'message': 'Take a demo photo.'},
    ),
    PluginRegistration.direct((config, mods, options) {
      mods.withDangerousMod(FusePlatform.android, (context) {
        File('${context.projectRoot.path}/android/fuse-mod.txt').writeAsStringSync('plugin ran\n');
        if (Platform.environment['FUSE_SMOKE_THROW'] == '1') {
          throw StateError('smoke mod failure');
        }
        final android = '${context.projectRoot.path}/android/app';
        final gradle = File('$android/build.gradle.kts').readAsStringSync();
        if (gradle.contains('namespace = "com.example.fuse_demo"')) {
          final sources = Directory('$android/src/main/java/com/example/fuse_demo')
            ..createSync(recursive: true);
          File('${sources.path}/Constants.java').writeAsStringSync(
            'package com.example.fuse_demo;\n'
            'public final class Constants { public static final int VALUE = 1; }\n',
          );
          File('${sources.path}/UsesConstants.java').writeAsStringSync(
            'package com.example.fuse_demo;\n'
            'import static com.example.fuse_demo.Constants.VALUE;\n'
            'final class UsesConstants {\n'
            '  int value = VALUE + com.example.fuse_demo.Constants.VALUE;\n'
            '  String message = "Keep com.example.fuse_demo.Constants in this string";\n'
            '}\n',
          );
          final kotlin = Directory('$android/src/main/kotlin/com/example/fuse_demo')
            ..createSync(recursive: true);
          File('${kotlin.path}/UsesTemplate.kt').writeAsStringSync(
            'package com.example.fuse_demo\n'
            'object UsesTemplate {\n'
            r'  val message = "Value: ${com.example.fuse_demo.Constants.VALUE}"' '\n'
            r'  val nested = """${run { "${com.example.fuse_demo.Constants.VALUE}" }}"""' '\n'
            r'  val literal = "\${com.example.fuse_demo.Constants.VALUE}"' '\n'
            '}\n',
          );
        }
      });
      return config;
    }),
  ],
);
}
DART
"$dart" run fuse_cli config --type introspect --json > "$work/config.json"
grep -q 'Take a demo photo.' "$work/config.json"
if grep -q 'Evaluating camera demo' "$work/config.json"; then
  printf 'FAIL config logs mixed with JSON output\n' >&2
  exit 1
fi
test ! -d android
test ! -d ios
printf 'PASS introspection produced plist results without generating projects\n'
"$dart" run fuse_cli prebuild
grep -q 'android.permission.CAMERA' android/app/src/main/AndroidManifest.xml
grep -q 'android:scheme="fusecamera"' android/app/src/main/AndroidManifest.xml
grep -q 'android:screenOrientation="portrait"' android/app/src/main/AndroidManifest.xml
grep -q '<string>fusecamera</string>' ios/Runner/Info.plist
if grep -q 'UIInterfaceOrientationLandscapeLeft' ios/Runner/Info.plist; then
  printf 'FAIL iOS plist includes a landscape orientation for the portrait fixture\n' >&2
  exit 1
fi
grep -q 'Take a demo photo.' ios/Runner/Info.plist
grep -q 'dev.fuse.camera' android/app/build.gradle.kts
grep -q 'dev.fuse.camera;' ios/Runner.xcodeproj/project.pbxproj
test -f android/fuse-mod.txt
activity=android/app/src/main/kotlin/dev/fuse/camera/MainActivity.kt
grep -q '^package dev.fuse.camera$' "$activity"
test ! -e android/app/src/main/kotlin/com/example/fuse_demo/MainActivity.kt
java=android/app/src/main/java/dev/fuse/camera/UsesConstants.java
grep -q 'import static dev.fuse.camera.Constants.VALUE;' "$java"
grep -q 'VALUE + dev.fuse.camera.Constants.VALUE;' "$java"
grep -q 'Keep com.example.fuse_demo.Constants in this string' "$java"
test ! -e android/app/src/main/java/com/example/fuse_demo/UsesConstants.java
kotlin=android/app/src/main/kotlin/dev/fuse/camera/UsesTemplate.kt
grep -Fq '${dev.fuse.camera.Constants.VALUE}' "$kotlin"
grep -Fq '${run { "${dev.fuse.camera.Constants.VALUE}" }}' "$kotlin"
grep -Fq '\${com.example.fuse_demo.Constants.VALUE}' "$kotlin"
if grep -q DEVELOPMENT_TEAM ios/Runner.xcodeproj/project.pbxproj; then
  printf "FAIL generated project leaked the host signing team\n" >&2
  exit 1
fi
printf 'PASS dynamic discovery regenerated Android and iOS and ran both plugin forms\n'
printf 'keep iOS\n' > ios/smoke-marker
printf 'keep Android\n' > android/smoke-marker
"$dart" run fuse_cli prebuild --platform android --no-clean --no-install
test -f android/smoke-marker
test "$(grep -c 'android:scheme="fusecamera"' android/app/src/main/AndroidManifest.xml)" -eq 1
"$dart" run fuse_cli prebuild --clean --platform android --no-install
test ! -f android/smoke-marker
test -f ios/smoke-marker
printf 'PASS clean and incremental paths respect platform selection\n'
printf 'keep Android\n' > android/smoke-marker
FUSE_SMOKE_PLUGIN=./plugins/missing.dart "$dart" run fuse_cli config --type public --json > "$work/public-config.json"
grep -q 'dev.fuse.camera' "$work/public-config.json"
! grep -q '"plugins"' "$work/public-config.json"
if FUSE_SMOKE_PLUGIN=./plugins/missing.dart "$dart" run fuse_cli prebuild --no-install; then
  printf 'FAIL missing plugin succeeded\n' >&2
  exit 1
fi
test -f android/smoke-marker
test -f ios/smoke-marker
printf 'PASS missing plugin left both platform directories intact\n'
test -z "$(find .dart_tool/fuse -maxdepth 1 -name 'recovery-*' -print)"
if FUSE_SMOKE_THROW=1 "$dart" run fuse_cli prebuild --clean --no-install 2>"$work/failure.txt"; then
  printf 'FAIL a throwing mod unexpectedly succeeded\n' >&2
  exit 1
fi
grep -q 'smoke mod failure' "$work/failure.txt"
recovery=$(sed -n 's/^Previous native folders are available at //p' "$work/failure.txt")
test -n "$recovery"
test "$(cat "$recovery/android/smoke-marker")" = 'keep Android'
test "$(cat "$recovery/ios/smoke-marker")" = 'keep iOS'
test ! -e android/smoke-marker
test ! -e ios/smoke-marker
test -f android/fuse-mod.txt
printf 'PASS a failed clean leaves partial output and retains previous native files\n'
"$dart" run fuse_cli prebuild --clean --no-install

printf 'App directory %s\n' "$app"
mv fuse.yaml "$work/fuse-original.yaml"
mv fuse.config.dart "$work/fuse-original.config.dart"
"$dart" run fuse_cli init --import
android_icon=android/app/src/main/res/mipmap-mdpi/ic_launcher.png
ios_icon=ios/Runner/Assets.xcassets/AppIcon.appiconset/Contents.json
cp "$android_icon" "$work/android-icon.before"
cp "$ios_icon" "$work/ios-icon.before"
"$dart" run fuse_cli prebuild --no-install
cmp "$android_icon" "$work/android-icon.before"
cmp "$ios_icon" "$work/ios-icon.before"
grep -q 'dev.fuse.camera' android/app/build.gradle.kts
grep -q 'dev.fuse.camera;' ios/Runner.xcodeproj/project.pbxproj
mv "$work/fuse-original.yaml" fuse.yaml
mv "$work/fuse-original.config.dart" fuse.config.dart
"$dart" run fuse_cli prebuild --no-install
printf 'PASS launcher assets and app identifiers survive import and clean generation\n'

# Reuse real image fixtures from the Flutter template.
mkdir -p assets
cp ios/Runner/Assets.xcassets/AppIcon.appiconset/Icon-App-1024x1024@1x.png assets/fuse.png
cat >> fuse.yaml <<'YAML'
icon: assets/fuse.png
primaryColor: '#283459'
splash:
  image: assets/fuse.png
  imageWidth: 120
  resizeMode: cover
  backgroundColor: '#f9f9ff'
  dark:
    image: assets/fuse.png
    backgroundColor: '#141423'
buildProperties:
  android:
    minSdkVersion: 24
    enableMinifyInReleaseBuilds: false
    enableShrinkResourcesInReleaseBuilds: false
    extraMavenRepos: ['https://repo.maven.apache.org/maven2']
    extraProguardRules: '-keep class dev.fuse.camera.MainActivity { *; }'
  ios:
    deploymentTarget: '15.0'
locales:
  pt-BR:
    android:
      app_name: Câmera Fuse
      camera_hint: Sorria!
    ios:
      CFBundleDisplayName: Câmera Fuse
      Localizable.strings:
        camera_hint: Sorria!
YAML
python3 - <<'PY'
from pathlib import Path
path = Path('fuse.yaml')
config = path.read_text()
updates = {
    'android:': '''
  blockedPermissions: [RECORD_AUDIO]
  allowBackup: false
  softwareKeyboardLayoutMode: pan
  adaptiveIcon:
    foregroundImage: assets/fuse.png
    monochromeImage: assets/fuse.png
    backgroundColor: '#283459'
  intentFilters:
    - action: VIEW
      autoVerify: true
      category: [DEFAULT, BROWSABLE]
      data:
        scheme: https
        host: fuse.example.test
        pathPrefix: /camera
''',
    'ios:': '''
  associatedDomains: ['applinks:fuse.example.test']
  supportsTablet: true
  icon:
    light: assets/fuse.png
    dark: assets/fuse.png
    tinted: assets/fuse.png
  usesNonExemptEncryption: false
  privacyManifests:
    NSPrivacyTracking: false
    NSPrivacyCollectedDataTypes: []
    NSPrivacyAccessedAPITypes: []
''',
}
for key, value in updates.items():
    config = config.replace(f'{key}\n', f'{key}\n{value.lstrip(chr(10))}', 1)
path.write_text(config)
PY
python3 - <<'PY'
from pathlib import Path
path = Path('fuse.config.dart')
config = path.read_text()
path.write_text(config.replace(
    '      mods.withDangerousMod(',
    '''      mods.withXcodeProject((project, context) {
        final objects = project.find<MapPbx>('objects')!;
        final records = [
          ...objects.childrenList.whereType<MapPbx>(),
          ...objects.childrenList.whereType<SectionPbx>()
              .expand((section) => section.childrenList.whereType<MapPbx>()),
        ];
        for (final record in records) {
          if (record.find<MapPbx>('buildSettings') case final settings?
              when settings['FUSE_MOD_DISK_VISIBILITY'] == null) {
            settings.replaceOrAdd(
              MapEntryPbx('FUSE_MOD_DISK_VISIBILITY', VarPbx('YES')),
            );
          }
        }
        return project;
      });
      mods.withBaseMod(NativeMods.infoPlist, (plist, context, next) async {
        if (!context.introspect &&
            !File('${context.platformRoot.path}/Runner.xcodeproj/project.pbxproj').readAsStringSync()
                .contains('FUSE_MOD_DISK_VISIBILITY = YES;')) {
          throw StateError('Xcode projects must be written before plist mods');
        }
        final previous = await next(plist);
        previous['FuseComposedCamera'] = previous['NSCameraUsageDescription'];
        return previous;
      });
      mods.withMod(NativeMods.gradleProperties, (properties, context) {
        if (context.results['manifest'].toString().contains('fuse.example.test')) {
          properties['fuse.hasAppLink'] = 'true';
        }
        return properties;
      });
      mods.withAppDelegate((swift, context) {
        const marker = '// Fuse named provider';
        return swift.contains(marker) ? swift : '$swift\\n$marker\\n';
      });
      mods.withDangerousMod(''',
    1,
))
PY
"$dart" run fuse_cli config --type introspect --json > "$work/introspected-config.json"
python3 - "$work/introspected-config.json" <<'PY'
import json
import sys
with open(sys.argv[1]) as f:
    mods = json.load(f)['modResults']
assert mods['ios']['infoPlist']['FuseComposedCamera'] == 'Take a demo photo.'
assert mods['ios']['entitlements']['com.apple.developer.associated-domains'] == ['applinks:fuse.example.test']
assert 'android:label="@string/app_name"' in mods['android']['manifest']
assert mods['android']['gradleProperties']['fuse.hasAppLink'] == 'true'
assert 'colorPrimary' in mods['android']['colors']
assert 'colorAccent' in mods['android']['styles']
PY
! grep -q 'Fuse named provider' ios/Runner/AppDelegate.swift
"$dart" run fuse_cli prebuild
grep -q 'fuse.hasAppLink=true' android/gradle.properties
grep -q '@string/app_name' android/app/src/main/AndroidManifest.xml
grep -q 'tools:node="remove"' android/app/src/main/AndroidManifest.xml
grep -q 'android:autoVerify="true"' android/app/src/main/AndroidManifest.xml
grep -q 'Câmera Fuse' android/app/src/main/res/values-b+pt+BR/strings.xml
grep -q 'camera_hint.*Sorria!' android/app/src/main/res/values-b+pt+BR/strings.xml
grep -q 'minSdk = 24' android/app/build.gradle.kts
grep -q 'isMinifyEnabled = false' android/app/build.gradle.kts
grep -q 'dev.fuse.camera.MainActivity' android/app/fuse-proguard-rules.pro
test -f android/app/src/main/res/mipmap-anydpi-v33/ic_launcher.xml
test -f android/app/src/main/res/values-night-v31/styles.xml
grep -q 'android:colorAccent' android/app/src/main/res/values/styles.xml
grep -q 'android:windowSplashScreenAnimatedIcon' android/app/src/main/res/values-v31/styles.xml
! grep -q 'NormalTheme' android/app/src/main/res/values-v31/styles.xml
! grep -q 'NormalTheme' android/app/src/main/res/values-night-v31/styles.xml
grep -q 'Fuse named provider' ios/Runner/AppDelegate.swift
grep -q 'applinks:fuse.example.test' ios/Runner/Runner.entitlements
grep -q 'Câmera Fuse' ios/Fuse/pt-BR.lproj/InfoPlist.strings
grep -q 'camera_hint.*Sorria!' ios/Fuse/pt-BR.lproj/Localizable.strings
grep -q 'scaleAspectFill' ios/Runner/Base.lproj/LaunchScreen.storyboard
grep -q 'IPHONEOS_DEPLOYMENT_TARGET = 15.0;' ios/Runner.xcodeproj/project.pbxproj
test -f ios/Fuse/PrivacyInfo.xcprivacy
test -f ios/Runner/Assets.xcassets/AppIcon.appiconset/FuseIcon-dark.png
test -f ios/Runner/Assets.xcassets/AppIcon.appiconset/FuseIcon-tinted.png
grep -q 'PrivacyInfo.xcprivacy in Resources' ios/Runner.xcodeproj/project.pbxproj
grep -q 'InfoPlist.strings in Resources' ios/Runner.xcodeproj/project.pbxproj
grep -q 'FuseComposedCamera' ios/Runner/Info.plist
test "$(grep -c 'CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;' ios/Runner.xcodeproj/project.pbxproj)" -eq 3
# Simulate a custom project where Debug alone already has entitlements.
python3 - <<'PYTHON'
from pathlib import Path
path = Path('ios/Runner.xcodeproj/project.pbxproj')
contents = path.read_text()
line = '\t\t\t\tCODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;\n'
before, marker, after = contents.partition(line)
assert marker and line in after
path.write_text(before + marker + after.replace(line, ''))
PYTHON
grep -q 'versionCode = flutter.versionCode$' android/app/build.gradle.kts
grep -q 'versionName = flutter.versionName$' android/app/build.gradle.kts
grep -q '<string>\$(FLUTTER_BUILD_NAME)</string>' ios/Runner/Info.plist
grep -q '<string>\$(FLUTTER_BUILD_NUMBER)</string>' ios/Runner/Info.plist
"$dart" run fuse_cli prebuild --no-clean --no-install
test "$(grep -c 'CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements;' ios/Runner.xcodeproj/project.pbxproj)" -eq 3
test "$(grep -c 'PrivacyInfo.xcprivacy in Resources \*/ =' ios/Runner.xcodeproj/project.pbxproj)" -eq 1
test "$(grep -c 'android:autoVerify=' android/app/src/main/AndroidManifest.xml)" -eq 1
grep -q 'versionCode = flutter.versionCode$' android/app/build.gradle.kts
grep -q 'versionName = flutter.versionName$' android/app/build.gradle.kts
grep -q '<string>\$(FLUTTER_BUILD_NAME)</string>' ios/Runner/Info.plist
grep -q '<string>\$(FLUTTER_BUILD_NUMBER)</string>' ios/Runner/Info.plist
printf 'PASS named mods, artwork, links, localization and entitlements survive a repeated prebuild\n'

if [ "${FUSE_SMOKE_BUILD:-0}" = 1 ]; then
  "$flutter" build apk --debug --no-pub
  test -f build/app/outputs/flutter-apk/app-debug.apk
  printf 'PASS Android debug APK compiles with the generated native configuration\n'
  "$flutter" build ios --simulator --debug --no-codesign --no-pub
  test -d build/ios/iphonesimulator/Runner.app
  printf 'PASS iOS simulator app compiles with the generated native configuration\n'
fi
