#!/bin/sh
# Reads a release tag such as fuse_cli-v0.1.1 and prints what to do with it:
#   package, version and state (first_release, publish or published).
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
tag=${1:?usage: release_plan.sh <package>-v<version>}

fail() {
  printf '::error::%s\n' "$1" >&2
  exit 1
}

printf '%s\n' "$tag" |
  grep -Eq '^[a-z][a-z0-9_]*-v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$' ||
  fail "Expected a tag such as fuse_cli-v0.1.1, found $tag."
package=${tag%-v*}
version=${tag##*-v}

manifest="$root/packages/$package/pubspec.yaml"
[ -f "$manifest" ] || fail "There is no package named $package."
declared=$(sed -n 's/^version: //p' "$manifest")
[ "$declared" = "$version" ] ||
  fail "$package declares version $declared, but the tag is for $version."
"$root/tool/release_notes.sh" "$package" "$version" >/dev/null

status() {
  curl -sS --retry 3 --max-time 20 -o /dev/null -w '%{http_code}' "$1"
}

api="https://pub.dev/api/packages/$package"
case "$(status "$api")" in
  404) state=first_release ;;
  200)
    case "$(status "$api/versions/$version")" in
      404) state=publish ;;
      200) state=published ;;
      *) fail "Could not check $package $version on pub.dev." ;;
    esac
    ;;
  *) fail "Could not check $package on pub.dev." ;;
esac

printf 'package=%s\nversion=%s\nstate=%s\n' "$package" "$version" "$state"
