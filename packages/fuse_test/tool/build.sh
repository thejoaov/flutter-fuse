#!/bin/bash
# Builds the runner of this computer into native/<system>, named like Abi.current() in Dart.
set -euo pipefail

package=$(cd "$(dirname "$0")/.." && pwd)
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$package/rust/target}
flags=() static=() runner=fuse-test
case $(uname -s) in
Darwin) system=macos library=libfuse_ui.dylib ;;
Linux)
  system=linux library=libfuse_ui.so
  # Report a missing symbol now. LLD also drops fontconfig, which slim images do not have.
  flags=(-C link-arg=-Wl,--no-undefined -C link-arg=-fuse-ld=lld)
  ;;
*)
  system=windows library=fuse_ui.dll runner=fuse-test.exe
  # The runner carries the C runtime.
  static=(-C target-feature=+crt-static)
  ;;
esac
case $(uname -m) in
arm64 | aarch64) system+=_arm64 ;;
*) system+=_x64 ;;
esac
out=$package/native/$system

(cd "$package/rust/dart_ui" && RUSTFLAGS="${flags[*]-}" cargo build --release --locked)
(cd "$package/rust/runner" && RUSTFLAGS="${static[*]-}" \
  cargo build --release --locked --target-dir "$CARGO_TARGET_DIR/runner")

rm -rf "$out"
mkdir -p "$out"
cp "$CARGO_TARGET_DIR/release/$library" "$CARGO_TARGET_DIR/runner/release/$runner" "$out/"
case $system in
windows_*)
  # The published Skia needs the C++ runtime in DLLs, which a new Windows does not have.
  redist=$(ls -d "/c/Program Files/Microsoft Visual Studio"/*/*/VC/Redist/MSVC/14*/x64/Microsoft.VC*.CRT | tail -1)
  cp "$redist"/{msvcp140,vcruntime140,vcruntime140_1}.dll "$out/"
  ;;
linux_*)
  if readelf -d "$out"/* | grep -E 'NEEDED.*(fontconfig|freetype)'; then exit 1; fi
  ;;
esac
ls -l "$out"
