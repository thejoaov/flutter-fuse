#!/bin/sh
# Exercise the installed package boundary, including two unrelated app roots.
set -eu
export CI=1
project=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export FUSE_CACHE_DIR="$work/cache"
flutter=${FUSE_FLUTTER:-flutter}
dart=${FUSE_DART:-dart}
fuse_cli() { "$dart" run fuse_cli "$@"; }
# Compile the generated starter and exercise its tabs with both navigators.
test_starter() (
  cd "$work"
  "$dart" --packages="$project/.dart_tool/package_config.json" \
    "$project/packages/fuse_cli/bin/fuse_cli.dart" create "$@"
  cd "$1"
  "$flutter" analyze --no-pub
  "$flutter" test --no-pub
)
test_starter routed
test_starter local_tabs --no-router

mkdir -p "$work/a/lib" "$work/b"
cd "$work/a"
echo 'void main() {}' > lib/main.dart
cat > pubspec.yaml <<YAML
name: profile_demo
environment:
  sdk: ^3.7.0
dependencies:
  flutter:
    sdk: flutter
dev_dependencies:
  fuse_cli:
    path: $project/packages/fuse_cli
dependency_overrides:
  fuse_plugin_sdk:
    path: $project/packages/fuse_plugin_sdk
YAML
cat > fuse.yaml <<'YAML'
name: Demo
android:
  package: dev.fuse.demo
ios:
  bundleIdentifier: dev.fuse.demo
profiles:
  development:
    identifierSuffix: .dev
    scheme: demo-dev
    android:
      permissions: [android.permission.CAMERA]
  production:
    name: Release
YAML
"$flutter" pub get >/dev/null
cp -R lib pubspec.yaml pubspec.lock fuse.yaml "$work/b"
fuse_cli prebuild --clean --no-install
fuse_cli fingerprint --output "$work/ref.json" --check
if grep -q "$work" "$work/ref.json"; then exit 1; fi
cd "$work/b"
"$flutter" pub get >/dev/null
fuse_cli fingerprint --diff --against "$work/ref.json" --check
fuse_cli prebuild --no-install 2>"$work/restore"
grep -q 'Restored android' "$work/restore"
grep -q 'Restored ios' "$work/restore"
diff -r "$work/a/android" android
diff -r "$work/a/ios" ios
echo 'PASS native projects restored and verified in a second checkout'
fuse_cli prebuild --profile production --no-install
if grep -E 'demo-dev|CAMERA' android/app/src/main/AndroidManifest.xml ios/Runner/Info.plist; then exit 1; fi
fuse_cli prebuild --profile development --no-install
diff -r "$work/a/android" android
diff -r "$work/a/ios" ios
echo 'PASS A to B to A restores only matching resources'
echo manual > android/keep
if fuse_cli prebuild --no-install -p android 2>"$work/error"; then exit 1; fi
grep -q 'prebuild --clean' "$work/error"
grep -q manual android/keep
rm android/keep
rm .dart_tool/fuse/android.json
if fuse_cli prebuild -p android --no-install 2>"$work/error"; then exit 1; fi
grep -q 'prebuild --clean' "$work/error"
mv android "$work/before"
for tree in "$FUSE_CACHE_DIR"/android-*/tree; do
  echo invalid >> "$tree/app/src/main/AndroidManifest.xml"
done
fuse_cli prebuild -p android --no-install 2>"$work/miss"
grep -q 'Preparing native template' "$work/miss"
diff -r "$work/before" android
echo 'PASS local edits, lost records and corrupted CI entries are protected'
cp -R "$project/examples/camera/plugins" .
cp "$project/examples/camera/fuse.yaml" .
fuse_cli prebuild --no-install
grep -q 'NSCameraUsageDescription' ios/Runner/Info.plist
if fuse_cli fingerprint --check > "$work/status"; then exit 1; fi
grep -q indeterminate "$work/status"
cp "$work/a/fuse.yaml" .
fuse_cli prebuild --profile production --no-install
if grep -E 'CAMERA|fusecamera|NSCameraUsageDescription' android/app/src/main/AndroidManifest.xml ios/Runner/Info.plist; then exit 1; fi
echo 'PASS removing the camera plugin clears permission, scheme and plist'


cat > fuse.yaml <<'YAML'
name: Store
android:
  package: dev.fuse.store
  strategy: generated
  flavorDimensions: [brand, env]
ios:
  bundleIdentifier: dev.fuse.store
  strategy: generated
plugins: [./plugins/branding.dart]
profiles:
  preview:
    identifierSuffix: .preview
    ios: {googleServicesFile: preview.plist, splash: {backgroundColor: "#123456"}}
    android:
      flavors: {brand: acme, env: preview}
  production:
    ios: {googleServicesFile: production.plist, splash: {backgroundColor: "#654321"}}
    android:
      flavors: {brand: beta, env: prod}
YAML
for profile in preview production; do
  bundle=dev.fuse.store
  if [ "$profile" = preview ]; then bundle=$bundle.preview; fi
  cat > "$profile.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>BUNDLE_ID</key><string>$bundle</string>
<key>API_KEY</key><string>fixture-private-value</string></dict></plist>
PLIST
done
echo 'BRAND=Acme' > .env.preview
echo 'BRAND=Beta' > .env.production
cat > plugins/branding.dart <<'DART'
import 'dart:io';
import 'package:fuse_cli/config.dart';

ConfigPlugin createPlugin() => (config, mods, options) {
  mods.fingerprint(environment: ['BRAND', 'CONFLICT'], cacheSafe: true);
  final brand = Platform.environment['BRAND']!;
  mods.withInfoPlist((info, context) => info..['Brand'] = brand);
  if (Platform.environment['CONFLICT'] == '1') {
    mods.withFinalizedMod(FusePlatform.ios, (context) {
      File('${context.platformRoot.path}/shared.txt').writeAsStringSync(brand);
    });
  }
  return config;
};
DART
fuse_cli prebuild --no-install --profile preview
grep -q 'acmePreview' android/app/build.gradle.kts
grep -q 'betaProd' android/app/build.gradle.kts
if grep -q 'betaPreview' android/app/build.gradle.kts; then exit 1; fi
grep -q 'Acme' ios/Fuse/Variants/preview/Runner/Info.plist
grep -q 'Beta' ios/Fuse/Variants/production/Runner/Info.plist
fuse_cli fingerprint --profile production --check
test -f ios/Runner/Assets.xcassets/FuseSplashBackground-preview.colorset/Contents.json
test -f ios/Runner/Assets.xcassets/FuseSplashBackground-production.colorset/Contents.json
if grep -r -q 'fixture-private-value' "$FUSE_CACHE_DIR"; then exit 1; fi
mv ios "$work/unmodified"
fuse_cli prebuild --profile production --no-install -p ios 2>"$work/firebase"
grep -q 'Restored ios' "$work/firebase"
diff -r "$work/unmodified" ios
echo 'PASS generated splash colors and private Firebase files stay separate'
if CONFLICT=1 fuse_cli prebuild -p ios --profile production --no-install 2>"$work/error"; then exit 1; fi
grep -q 'shared.txt' "$work/error"
diff -r "$work/unmodified" ios
echo 'PASS per-profile plugin environments and conflicts before replacement'
cat > fuse.yaml <<'YAML'
android:
  strategy: existing
  flavorDimensions: [brand, env]
ios:
  strategy: existing
profiles:
  preview:
    android:
      flavors: {brand: acme, env: preview}
    ios:
      buildScheme: preview
YAML
fuse_cli prebuild --profile preview --clean
diff -r "$work/unmodified" ios
echo 'PASS existing projects survive even an explicit clean'
