#!/usr/bin/env bash
# Normalize release assets in DIST_DIR and generate checksums.
#
# Produces one `<asset>.sha256` sidecar per binary plus a combined SHA256SUMS
# file. Safe to run repeatedly: existing checksum files are regenerated.
set -euo pipefail

DIST_DIR="${DIST_DIR:-dist}"

if [[ ! -d "$DIST_DIR" ]]; then
  echo "release-assets: $DIST_DIR does not exist" >&2
  exit 1
fi

cd "$DIST_DIR"

# Drop stale checksum files so SHA256SUMS is always regenerated from binaries.
rm -f ./*.sha256 SHA256SUMS

shopt -s nullglob
assets=(html2pdf-*)
shopt -u nullglob

if [[ "${#assets[@]}" -eq 0 ]]; then
  echo "release-assets: no html2pdf-* assets found in $DIST_DIR" >&2
  exit 1
fi

if command -v sha256sum >/dev/null 2>&1; then
  checksum() { sha256sum "$1"; }
elif command -v shasum >/dev/null 2>&1; then
  checksum() { shasum -a 256 "$1"; }
else
  echo "release-assets: neither sha256sum nor shasum is available" >&2
  exit 1
fi

for asset in "${assets[@]}"; do
  [[ -f "$asset" ]] || continue
  chmod +x "$asset"
  checksum "$asset" > "${asset}.sha256"
  cat "${asset}.sha256" >> SHA256SUMS
done

echo "release-assets: staged ${#assets[@]} asset(s) in $DIST_DIR"
cat SHA256SUMS
