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
      "$flutter" test --platform chrome --wasm test/web
    fi
  else
    "$dart" test
  fi
done

# Exercise the same reducer used by LiveActivityIntent without an iOS runtime.
if command -v swiftc >/dev/null 2>&1; then
  cd "$root/packages/fuse_live_activities"
  mkdir -p build
  swiftc ios/fuse_live_activities/Sources/fuse_live_activities/Model.swift \
    test/main.swift -o build/live_state_test
  ./build/live_state_test
fi
