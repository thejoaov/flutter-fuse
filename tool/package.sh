#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
output=${1:-"$root/build/release"}
mkdir -p "$output"
output=$(CDPATH='' cd -- "$output" && pwd)

for package in fuse_plugin_sdk fuse_cli fuse_widgets; do
  cd "$root/packages/$package"
  version=$(sed -n 's/^version: //p' pubspec.yaml)
  set -- CHANGELOG.md LICENSE README.md lib pubspec.yaml
  if [ -d bin ]; then set -- "$@" bin; fi
  if [ -d test ]; then set -- "$@" test; fi
  tar -czf "$output/$package-$version.tar.gz" "$@"
  printf '%s\n' "$output/$package-$version.tar.gz"
done
