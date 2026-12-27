#!/bin/sh
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
demo=$(mktemp -d)/live_demo
flutter create --platforms android,ios --project-name live_demo "$demo"
cd "$demo"
flutter pub add --path="$root" fuse_live_activities
flutter pub add dev:fuse_cli
cp "$root/example/main.dart" lib/main.dart
cp "$root/example/fuse.yaml" .
dart run fuse_cli prebuild
echo "Demo project: $demo"
flutter run "$@"
