#!/usr/bin/env sh
set -eu

if [ "$(uname -s)" != "Darwin" ]; then
  echo "macOS smoke test requires Darwin" >&2
  exit 77
fi

make macos

tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT

./html2pdf tests/fixtures/basic.html "$tmpdir/basic.pdf"
./html2pdf tests/fixtures/with-assets.html "$tmpdir/with-assets.pdf"

for pdf in "$tmpdir/basic.pdf" "$tmpdir/with-assets.pdf"; do
  test -s "$pdf"
  head -c 4 "$pdf" | grep -q '%PDF'
done

echo "macOS smoke tests passed"
