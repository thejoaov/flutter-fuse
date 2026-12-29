#!/bin/sh
# Exercise both toolchains outside the workspace so the CLI cannot see build_runner.
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for mode in cli builder; do
  mkdir "$tmp/$mode"
  cd "$tmp/$mode"
  cp -R "$root/examples/router/lib" .
  rm -f lib/routes.g.dart
  sed "s|../../packages/|$root/packages/|g" "$root/examples/router/pubspec.yaml" >pubspec.yaml
  cat >>pubspec.yaml <<YAML
dependency_overrides:
  fuse_router_generator:
    path: "$root/packages/fuse_router_generator"
  fuse_plugin_sdk:
    path: "$root/packages/fuse_plugin_sdk"
YAML
  if [ "$mode" = cli ]; then
    flutter pub add "dev:fuse_cli:{path: '$root/packages/fuse_cli'}"
    if grep -q 'name": "build_runner"' .dart_tool/package_config.json; then exit 1; fi
  else
    flutter pub add "dev:fuse_router_builder:{path: '$root/packages/fuse_router_builder'}" dev:build_runner
  fi
  for change in initial add rename remove; do
    case "$change" in
      add) cp 'lib/app/(home)/index.dart' lib/app/new.dart ;;
      rename) mv lib/app/new.dart lib/app/renamed.dart ;;
      remove) rm lib/app/renamed.dart ;;
    esac
    if [ "$mode" = cli ]; then
      dart run fuse_cli routes
    else
      dart run build_runner build
    fi
    case "$change" in
      add) grep -Fq 'fuse.Screen("new"' lib/routes.g.dart ;;
      rename) grep -Fq 'fuse.Screen("renamed"' lib/routes.g.dart ;;
      remove) cmp initial.dart lib/routes.g.dart ;;
    esac
    cp lib/routes.g.dart "$change.dart"
    if [ "$mode" = builder ]; then cmp "$tmp/cli/$change.dart" "$change.dart"; fi
  done
  dart analyze lib
  echo "import 'routes.g.dart'; String invalid() => Routes.profile();" >lib/invalid.dart
  dart analyze lib/invalid.dart >analysis.log || grep -q missing_required_argument analysis.log
  grep -q missing_required_argument analysis.log
  test ! -d ios && test ! -d android
  rm lib/invalid.dart
  mkdir -p lib/app/_components
  echo 'class Helper: View {}' >lib/app/_components/Helper.swift
  echo 'struct Lookup: View { @FuseQuery var term: String? }' >lib/app/lookup.swift
  echo '@Composable fun Lookup(@FuseQuery term: String? = null) {}' >lib/app/lookup.kt
  if [ "$mode" = cli ]; then
    if dart run fuse_cli routes >missing.log 2>&1; then exit 1; fi
    grep -q 'flutter pub add fuse_native' missing.log
  fi
  flutter pub add "fuse_native:{path: '$root/packages/fuse_native'}"
  if [ "$mode" = cli ]; then
    dart run fuse_cli routes
  else
    dart run build_runner build
    cmp "$tmp/cli/lib/routes.g.dart" lib/routes.g.dart
  fi
  grep -Fq 'String lookup({String? term})' lib/routes.g.dart
  dart analyze lib
done
