#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
output=${1:-"$root/build/release"}
mkdir -p "$output"
output=$(CDPATH='' cd -- "$output" && pwd)

for manifest in "$root"/packages/*/pubspec.yaml; do
  cd "$(dirname "$manifest")"
  package=$(basename "$PWD")
  version=$(sed -n 's/^version: //p' pubspec.yaml)
  set -- CHANGELOG.md LICENSE README.md lib pubspec.yaml
  for folder in android bin ios test; do
    if [ -d "$folder" ]; then set -- "$@" "$folder"; fi
  done
  tar -czf "$output/$package-$version.tar.gz" "$@"
  printf '%s\n' "$output/$package-$version.tar.gz"
done
