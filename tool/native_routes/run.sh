#!/bin/sh
# Run from any directory. The fixture routes only exist in the temporary app.
set -eu
tests=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
root=$(cd "$tests/../.." && pwd)
app=$(mktemp -d)
trap 'rm -rf "$app"' EXIT
flutter create --platforms=android,ios,web --project-name fuse_integration --no-pub "$app"
cd "$app"
cp -R "$root/examples/native_routes/lib" .
cp "$tests"/*.swift "$tests"/*.kt lib/app/
mkdir -p lib/app/_components lib/app/reply integration_test
cat >lib/app/_components/Title.kt <<'KOTLIN'
private data class UiState(val title: String)
private object Defaults { const val title = "unused" }
internal fun sharedTitle(value: String) = UiState(value).title
KOTLIN
mv lib/app/reply.kt 'lib/app/reply/[...slug].kt'
mv lib/app/reply.swift 'lib/app/reply/[...slug].swift'
cp "$tests/native_test.dart.in" integration_test/native_test.dart
cp "$root"/examples/native_modules/lib/player/* lib/app/_components/
battery="$root/examples/native_modules/modules/battery"
cp "$battery"/lib/src/*.dart "$battery"/ios/Battery.swift "$battery"/android/Battery.kt lib/app/_components/
sed "s|../../packages/|$root/packages/|g" "$root/examples/native_routes/pubspec.yaml" > pubspec.yaml
flutter pub add 'dev:integration_test:{sdk: flutter}'
manifest=ios/Runner.xcodeproj/project.pbxproj
gradle=android/app/build.gradle.kts
echo '// Preserve this customization' >> "$gradle"
shasum "$manifest" "$gradle" > originals
dart run fuse_cli native setup
shasum -c originals
dart run fuse_cli native setup --apply
shasum "$manifest" "$gradle" > configured
dart run fuse_cli native setup --apply
shasum -c configured
grep -Fq '// Preserve this customization' "$gradle"
dart analyze lib integration_test
flutter test integration_test/native_test.dart "$@"
