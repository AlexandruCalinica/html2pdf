#!/usr/bin/env bash
# Table-driven tests for scripts/next-version.sh. No network, no git state.
set -uo pipefail

SCRIPT="${NEXT_VERSION_SCRIPT:-scripts/next-version.sh}"
failures=0

check() {
  local name="$1" tags="$2" bump="$3" expected="$4"
  local actual
  actual="$(NEXT_VERSION_TAGS="$tags" "$SCRIPT" "$bump" 2>/dev/null)"
  if [ "$actual" = "$expected" ]; then
    echo "ok - $name"
  else
    echo "not ok - $name: expected $expected, got ${actual:-<empty>}" >&2
    failures=$((failures + 1))
  fi
}

check_fails() {
  local name="$1" bump="$2" expected_status="$3"
  NEXT_VERSION_TAGS="" "$SCRIPT" $bump >/dev/null 2>&1
  local status=$?
  if [ "$status" -eq "$expected_status" ]; then
    echo "ok - $name"
  else
    echo "not ok - $name: expected exit $expected_status, got $status" >&2
    failures=$((failures + 1))
  fi
}

# No stable tags at all.
check "empty-history-patch"      ""                      patch v0.1.0
check "empty-history-minor"      ""                      minor v0.1.0
check "empty-history-major"      ""                      major v1.0.0

# Prereleases must never seed the sequence.
check "prerelease-only-patch"    "v0.1.0-rc.1"           patch v0.1.0
check "prerelease-only-minor"    "v0.1.0-rc.1"           minor v0.1.0
check "prerelease-ignored"       "v0.1.0
v0.2.0-rc.1"                                             patch v0.1.1

# Ordinary bumps.
check "patch-bump"               "v0.1.0"                patch v0.1.1
check "minor-bump"               "v0.1.0"                minor v0.2.0
check "major-bump"               "v1.2.3"                major v2.0.0
check "minor-resets-patch"       "v1.2.3"                minor v1.3.0
check "major-resets-both"        "v0.9.7"                major v1.0.0

# Numeric, not lexicographic, ordering.
check "double-digit-patch"       "v0.1.9"                patch v0.1.10
check "double-digit-minor"       "v0.9.0"                minor v0.10.0
check "sorts-numerically"        "v0.1.0
v0.10.0
v0.9.0"                                                  patch v0.10.1
check "unsorted-input"           "v1.0.0
v0.2.0
v0.11.0"                                                 patch v1.0.1

# Junk tags are filtered rather than parsed.
check "ignores-non-version-tags" "release-2024
v0.1.0
nightly"                                                 patch v0.1.1
check "ignores-partial-versions" "v1.2
v0.3.0"                                                  patch v0.3.1

# Usage errors.
check_fails "rejects-missing-bump" ""        2
check_fails "rejects-unknown-bump" "rewrite" 2

if [ "$failures" -ne 0 ]; then
  echo "$failures next-version test(s) failed" >&2
  exit 1
fi

echo "next-version tests passed"
