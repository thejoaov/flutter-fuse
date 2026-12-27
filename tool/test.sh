#!/bin/sh
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
flutter=${FUSE_FLUTTER:-flutter}
dart=${FUSE_DART:-dart}

for tests in "$root"/packages/*/test; do
  cd "$(dirname "$tests")"
  # Packages that use Flutter cannot run on the Dart VM alone.
  if grep -q '^  flutter_test:' pubspec.yaml; then
    "$flutter" test
    if [ -d test/web ]; then
      "$flutter" test --platform chrome test/web
      # Flutter 3.29's Wasm test runner looks for package_config.json inside
      # each package instead of at the workspace root.
      created_config=0
      wasm_flags=""
      if [ ! -e .dart_tool/package_config.json ] && \
        [ -f "$root/.dart_tool/package_config.json" ] && \
        "$flutter" --version 2>&1 | grep -q '^Flutter 3\.29\.'; then
        mkdir -p .dart_tool
        sed 's|"rootUri": "\.\./|"rootUri": "../../../|g' \
          "$root/.dart_tool/package_config.json" > .dart_tool/package_config.json
        created_config=1
        wasm_flags="--no-pub"
      fi
      # shellcheck disable=SC2086
      if "$flutter" test --platform chrome --wasm $wasm_flags test/web; then
        status=0
      else
        status=$?
      fi
      if [ "$created_config" -eq 1 ]; then
        rm -f .dart_tool/package_config.json
        rmdir .dart_tool 2>/dev/null || true
      fi
      if [ "$status" -ne 0 ]; then exit "$status"; fi
    fi
  else
    "$dart" test
  fi
done
