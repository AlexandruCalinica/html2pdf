#!/usr/bin/env bash
# Resolve the release bump level for a commit.
#
# Usage: release-bump.sh <sha>
# Prints exactly one of: major, minor, patch, skip
#
# Resolution order:
#   1. `[skip release]` or `[release skip]` in the commit message  -> skip
#   2. release:major / release:minor / release:patch / release:skip
#      label on a pull request associated with the commit
#   3. patch, because every merge to main is expected to release
#
# Requires gh with repository access. Set RELEASE_BUMP_LABELS to a
# newline-separated label list to bypass the API, which is how the test
# harness drives this script.
set -uo pipefail

sha="${1:-}"
if [ -z "$sha" ]; then
  echo "usage: release-bump.sh <sha>" >&2
  exit 2
fi

message=""
if [ -n "${RELEASE_BUMP_MESSAGE+x}" ]; then
  message="$RELEASE_BUMP_MESSAGE"
elif git cat-file -e "${sha}^{commit}" 2>/dev/null; then
  message="$(git log -1 --pretty=%B "$sha" 2>/dev/null || true)"
fi

# Escape hatch that works for direct pushes with no pull request.
if printf '%s' "$message" | grep -qiE '\[(skip release|release skip)\]'; then
  echo skip
  exit 0
fi

if [ -n "${RELEASE_BUMP_LABELS+x}" ]; then
  labels="$RELEASE_BUMP_LABELS"
else
  repo="${GITHUB_REPOSITORY:-}"
  if [ -z "$repo" ]; then
    repo="$(gh repo view --json nameWithOwner --jq '.nameWithOwner' 2>/dev/null || true)"
  fi

  labels=""
  if [ -n "$repo" ]; then
    # Pull requests associated with this commit; empty when there is none.
    labels="$(gh api "repos/${repo}/commits/${sha}/pulls" \
      --jq '.[].labels[].name' 2>/dev/null || true)"
  fi
fi

has_label() {
  printf '%s\n' "$labels" | grep -qxF "$1"
}

# Most significant wins, so a mislabeled pair never under-bumps.
if has_label "release:skip"; then
  echo skip
elif has_label "release:major"; then
  echo major
elif has_label "release:minor"; then
  echo minor
elif has_label "release:patch"; then
  echo patch
else
  echo patch
fi
