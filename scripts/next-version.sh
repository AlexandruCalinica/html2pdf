#!/usr/bin/env bash
# Print the next semantic version tag for a bump level.
#
# Usage: next-version.sh <major|minor|patch>
#
# The current version is the highest tag matching vMAJOR.MINOR.PATCH exactly.
# Prerelease tags such as v0.1.0-rc.1 are ignored so they never seed the
# sequence. When no stable tag exists, the first version is v0.1.0 for patch and
# minor bumps and v1.0.0 for a major bump.
#
# Set NEXT_VERSION_TAGS to a newline-separated tag list to bypass `git tag`,
# which is how the test harness drives this script.
set -euo pipefail

bump="${1:-}"
case "$bump" in
  major | minor | patch) ;;
  *)
    echo "usage: next-version.sh <major|minor|patch>" >&2
    exit 2
    ;;
esac

if [ -n "${NEXT_VERSION_TAGS+x}" ]; then
  tags="$NEXT_VERSION_TAGS"
else
  tags="$(git tag --list 'v*')"
fi

# Keep only strict stable versions; drop prereleases and build metadata.
stable="$(printf '%s\n' "$tags" | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' || true)"

if [ -z "$stable" ]; then
  case "$bump" in
    major) echo "v1.0.0" ;;
    *) echo "v0.1.0" ;;
  esac
  exit 0
fi

current="$(printf '%s\n' "$stable" | sort -V | tail -n 1)"

if ! printf '%s' "$current" | grep -qE '^v[0-9]+\.[0-9]+\.[0-9]+$'; then
  echo "next-version: cannot parse current version: $current" >&2
  exit 1
fi

core="${current#v}"
major="${core%%.*}"
rest="${core#*.}"
minor="${rest%%.*}"
patch="${rest#*.}"

case "$bump" in
  major)
    major=$((major + 1))
    minor=0
    patch=0
    ;;
  minor)
    minor=$((minor + 1))
    patch=0
    ;;
  patch)
    patch=$((patch + 1))
    ;;
esac

echo "v${major}.${minor}.${patch}"
