#!/bin/sh
# Prints the changelog entry of a version: release_notes.sh <package> <version>
set -eu

root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
package=${1:?usage: release_notes.sh <package> <version>}
version=${2:?usage: release_notes.sh <package> <version>}

notes=$(awk -v heading="## $version" '
  /^## / { found = ($0 == heading); next }
  found
' "$root/packages/$package/CHANGELOG.md")
if [ -z "$notes" ]; then
  printf '::error::%s has no changelog entry for %s.\n' "$package" "$version" >&2
  exit 1
fi
printf '%s\n' "$notes" | sed '/./,$!d'
