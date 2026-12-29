#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
flutter create --no-pub --platforms=web --project-name=router_web .
sed "s|../../packages/|$root/packages/|g" "$root/examples/router/pubspec.yaml" >pubspec.yaml
cp "$root/examples/router/tool/history.dart" lib/main.dart
cp "$root/examples/router/tool/history.cjs" .
flutter pub get
flutter build web --no-pub --no-wasm-dry-run
npm install --ignore-scripts --no-audit --no-fund playwright-core@1.66.1
node history.cjs
