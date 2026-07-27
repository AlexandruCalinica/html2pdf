#!/usr/bin/env bash
# Print the fixed download-contract preamble for a release.
# Usage: scripts/release-notes.sh <tag>
set -euo pipefail

TAG="${1:?usage: release-notes.sh <tag>}"
REPO="${GITHUB_REPOSITORY:-AlexandruCalinica/html2pdf}"
BASE="https://github.com/${REPO}/releases/download/${TAG}"

cat <<EOF
## Assets

| Asset | Platform |
| --- | --- |
| \`html2pdf-linux-x86_64\` | Linux x86_64, glibc 2.36+ (Debian bookworm baseline) |
| \`html2pdf-linux-arm64\` | Linux arm64, glibc 2.36+ (Debian bookworm baseline) |
| \`html2pdf-macos-arm64\` | macOS 13+ Apple silicon |
| \`html2pdf-macos-x86_64\` | macOS 13+ Intel |
| \`html2pdf-macos-universal\` | macOS 13+ universal |

Each asset ships a \`.sha256\` sidecar, and \`SHA256SUMS\` covers all of them.

## Install

\`\`\`sh
curl -fsSL -o html2pdf "${BASE}/html2pdf-linux-x86_64"
curl -fsSL -o html2pdf.sha256 "${BASE}/html2pdf-linux-x86_64.sha256"
sha256sum -c <(sed "s|  .*|  html2pdf|" html2pdf.sha256)
chmod +x html2pdf
\`\`\`

## Linux runtime packages

\`\`\`sh
apt-get install -y --no-install-recommends \\
  libwebkit2gtk-4.1-0 libgtk-3-0 fonts-noto-core fonts-noto-cjk xvfb dbus-x11 ca-certificates
\`\`\`

Linux binaries are built inside \`debian:bookworm-slim\` against WebKitGTK 2.50.6
and glib 2.74, so they also run on newer Debian and Ubuntu releases.
EOF
