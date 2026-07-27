# html2pdf

`html2pdf` is a small native command-line HTML-to-PDF converter intended to be
called as a pinned subprocess from server applications such as Phoenix. The
Linux implementation uses WebKitGTK/GTK. The macOS implementation uses Apple's
WebKit framework through `WKWebView`.

## Install A Released Binary

Tagged releases publish prebuilt binaries with stable asset names, so a
Containerfile can pin a version by tag. The repository is public, so downloads
need no authentication.

| Asset | Platform |
| --- | --- |
| `html2pdf-linux-x86_64` | Linux x86_64, glibc 2.36+ |
| `html2pdf-linux-arm64` | Linux arm64, glibc 2.36+ |
| `html2pdf-macos-arm64` | macOS 13+ Apple silicon |
| `html2pdf-macos-x86_64` | macOS 13+ Intel |
| `html2pdf-macos-universal` | macOS 13+ universal |

Every asset ships a `<asset>.sha256` sidecar, and each release also carries a
combined `SHA256SUMS`.

```sh
VERSION=v0.1.0
BASE=https://github.com/AlexandruCalinica/html2pdf/releases/download/$VERSION
curl -fsSL -o html2pdf "$BASE/html2pdf-linux-x86_64"
curl -fsSL -o html2pdf.sha256 "$BASE/html2pdf-linux-x86_64.sha256"
sha256sum -c <(sed 's|  .*|  html2pdf|' html2pdf.sha256)
chmod +x html2pdf
./html2pdf --version
```

### Linux Runtime Baseline

Linux assets are compiled inside `debian:bookworm-slim` against glibc 2.36,
glib 2.74, and WebKitGTK 2.50.6. Because glibc and glib symbol versioning is
forward-compatible, the same binary also runs on newer Debian and Ubuntu
releases, including trixie and Ubuntu 24.04. A binary built on a newer base
would *not* run on bookworm, which is why bookworm is the build base.

The runtime image must provide the shared libraries and fonts:

```sh
apt-get install -y --no-install-recommends \
  libwebkit2gtk-4.1-0 libgtk-3-0 fonts-noto-core fonts-noto-cjk \
  xvfb dbus-x11 ca-certificates
```

WebKitGTK needs a display and a session bus, so run the binary under
`xvfb-run -a dbus-run-session --` in headless containers. If
`libwebkit2gtk-4.1-0` is missing, the process fails at dynamic link time before
it can emit a JSON diagnostic.

## CLI Contract

Preferred named form:

```sh
html2pdf --input-html invoice.html --output invoice.pdf \
  --base-uri file:///path/to/assets/ \
  --page-size A4 \
  --margin-top 10 --margin-right 10 --margin-bottom 10 --margin-left 10 \
  --timeout-ms 30000 \
  --ready-expression 'window.__INVOICE_PRINT_READY__ === true'
```

URL input is also supported:

```sh
html2pdf --input-url https://example.test/print/invoice/123 --output invoice.pdf
```

The legacy positional form remains supported:

```sh
html2pdf input.html output.pdf [base_uri]
```

## Options

| Option | Description |
| --- | --- |
| `--input-html <path>` | Local HTML file to render. Mutually exclusive with `--input-url`. |
| `--input-url <url>` | URL to render. Mutually exclusive with `--input-html`. |
| `--output <path>` | PDF output path. |
| `--base-uri <uri>` | Base URI for resolving relative assets in HTML input mode. |
| `--page-size <A4|Letter>` | Page size. Defaults to `A4`. |
| `--margin-top <mm>` | Top margin in millimeters. Defaults to `10`. |
| `--margin-right <mm>` | Right margin in millimeters. Defaults to `10`. |
| `--margin-bottom <mm>` | Bottom margin in millimeters. Defaults to `10`. |
| `--margin-left <mm>` | Left margin in millimeters. Defaults to `10`. |
| `--timeout-ms <n>` | Total conversion timeout in milliseconds. Defaults to `30000`. |
| `--ready-expression <js>` | JavaScript expression polled after load; printing starts when `Boolean(expression)` is true. |
| `--version`, `-V` | Print `html2pdf <version>` on stdout and exit `0`. Ignores all other arguments. |

The version string comes from the release tag at build time. Local builds fall
back to `git describe --tags --always --dirty`, and builds without Git metadata
report `dev`. Override it explicitly with `make linux VERSION=v1.2.3`.

## Readiness

Use `--ready-expression` when the printable page needs to wait for client-side
rendering, fonts, images, or data loading:

```sh
html2pdf \
  --input-html tests/fixtures/readiness-delayed.html \
  --output out.pdf \
  --ready-expression 'window.__INVOICE_PRINT_READY__ === true'
```

Without a readiness expression, conversion starts after WebKit reports that the
page load finished.

## Diagnostics And Exit Codes

The process writes failures to stderr as one-line JSON diagnostics:

```json
{"level":"error","code":"ready_timeout","message":"conversion timed out"}
```

Exit codes:

| Code | Meaning |
| --- | --- |
| `0` | Conversion succeeded and output passed basic PDF validation. |
| `1` | Runtime failure such as load, readiness, print, timeout, or output validation failure. |
| `2` | Usage error. |

Stable diagnostic codes include:

- `usage`
- `input_read_failed`
- `load_failed`
- `tls_failed`
- `web_process_terminated`
- `ready_failed`
- `load_timeout`
- `ready_timeout`
- `print_timeout`
- `print_failed`
- `output_invalid`

## Build Dependencies

Linux builds require WebKitGTK 2.40 or newer for JavaScript readiness polling.

Debian/Ubuntu:

```sh
sudo apt-get update
sudo apt-get install -y build-essential pkg-config libwebkit2gtk-4.1-dev
make linux
```

Fedora:

```sh
sudo dnf install -y gcc make pkgconf-pkg-config webkit2gtk4.1-devel gtk3-devel
make linux
```

macOS:

```sh
xcode-select --install
make macos
```

Universal macOS artifact:

```sh
make macos-universal
```

To reproduce the published Linux binaries locally, build in the same container
the release workflow uses:

```sh
docker run --rm -v "$PWD":/src -w /src debian:bookworm-slim bash -c '
  apt-get update && apt-get install -y --no-install-recommends \
    build-essential pkg-config libwebkit2gtk-4.1-dev &&
  make linux VERSION=v0.1.0'
```

## Validation

Host-safe checks:

```sh
make -n linux
make -n macos
make -n macos-universal
```

Full macOS PDF smoke test:

```sh
make smoke-macos
```

Binary contract tests:

```sh
make test-binary
```

Version arithmetic tests:

```sh
make test-version
```

`make test-binary` expects an executable `./html2pdf` by default. Override the
binary or fixture directory with `HTML2PDF_BIN=/path/to/html2pdf` and
`HTML2PDF_FIXTURE_DIR=/path/to/fixtures`.

`.github/workflows/ci.yml` builds Linux inside a `debian:bookworm-slim` container
on `ubuntu-24.04` (x86_64) and `ubuntu-24.04-arm` (arm64), checks the WebKitGTK
baseline, runs the binary contract tests under `xvfb-run` and
`dbus-run-session`, and uploads per-architecture binaries with SHA-256
checksums. The same workflow validates macOS native compilation, `--version`
output, CLI usage behavior, per-architecture artifacts, and universal artifact
creation. The full macOS PDF render smoke remains a local macOS validation
target because `WKWebView` rendering can hang in non-interactive CI
environments.

## Releasing

Every merge into `main` publishes a release automatically.
`.github/workflows/auto-release.yml` resolves the bump level, computes the next
semantic version, and calls `.github/workflows/release.yml` directly. The release
workflow rebuilds every platform from the merge commit, stamps the version into
`--version`, re-runs the binary contract tests, generates checksums with
`scripts/release-assets.sh`, and publishes the release with generated notes
prefixed by `scripts/release-notes.sh`.

The tag is created by the release itself, from the built commit. No workflow
pushes a tag, because a tag pushed with `GITHUB_TOKEN` would not trigger the
tag-based workflow.

### Choosing The Bump

Label the pull request before merging:

| Label | Effect |
| --- | --- |
| `release:major` | `v1.2.3` becomes `v2.0.0` |
| `release:minor` | `v1.2.3` becomes `v1.3.0` |
| `release:patch` | `v1.2.3` becomes `v1.2.4` |
| `release:skip` | No release for this merge |
| *(no label)* | Patch, because every merge is expected to ship |

`[skip release]` in a commit message also skips, which covers direct pushes that
have no pull request. Prerelease tags such as `v0.1.0-rc.1` are ignored when
computing the next version.

Inspect the decision without publishing:

```sh
make next-version BUMP=minor
scripts/release-bump.sh <sha>
```

`workflow_dispatch` on Auto release defaults to a dry run that reports the bump
and next version without publishing.

### Manual Releases

Pushing a `v*` tag still works and takes precedence over the computed version:

```sh
git tag -a v0.2.0 -m "html2pdf v0.2.0"
git push origin v0.2.0
```

A tag containing a hyphen is published as a prerelease; stable tags are marked
latest explicitly. If a release already exists for the tag with no assets, for
example one created from the GitHub UI, the workflow attaches assets to it and
leaves a hand-written description alone. If the release already has assets, the
workflow fails rather than replacing published downloads.

## Phoenix Integration Notes

Run this project as a subprocess from Phoenix. Do not load WebKitGTK/GTK into
the BEAM VM. A downstream job should pass explicit paths/URLs, set a bounded
timeout, provide a readiness expression when client rendering is asynchronous,
and treat non-zero exit plus the structured diagnostic code as the integration
failure contract.

## License

No open-source license has been selected yet. See `LICENSE`.
