#!/bin/sh
# Waits until the Fuse packages that a package depends on are on pub.dev.
# Packages tagged together publish in separate runs, so one may wait for another.
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
package=${1:?usage: wait_for_dependencies.sh <package>}
attempts=${FUSE_WAIT_ATTEMPTS:-60}

sed -n 's/^  \(fuse_[a-z0-9_]*\): *\^\{0,1\}\([0-9][0-9.]*\)$/\1 \2/p' \
  "$root/packages/$package/pubspec.yaml" |
  while read -r name version; do
    url="https://pub.dev/api/packages/$name/versions/$version"
    attempt=1
    until curl -fsS --max-time 10 -o /dev/null "$url" 2>/dev/null; do
      if [ "$attempt" -ge "$attempts" ]; then
        printf '::error::%s needs %s %s, which is not on pub.dev.\n' \
          "$package" "$name" "$version" >&2
        exit 1
      fi
      attempt=$((attempt + 1))
      sleep 30
    done
    printf '%s %s is on pub.dev.\n' "$name" "$version"
  done
