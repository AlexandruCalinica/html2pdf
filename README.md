# html2pdf

`html2pdf` is a small native command-line HTML-to-PDF converter intended to be
called as a pinned subprocess from server applications such as Phoenix. The
Linux implementation uses WebKitGTK/GTK. The macOS implementation uses Apple's
WebKit framework through `WKWebView`.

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

`make test-binary` expects an executable `./html2pdf` by default. Override the
binary or fixture directory with `HTML2PDF_BIN=/path/to/html2pdf` and
`HTML2PDF_FIXTURE_DIR=/path/to/fixtures`.

The GitHub CI workflow builds on Ubuntu 24.04, checks the WebKitGTK baseline,
runs the binary contract tests under `xvfb-run` and `dbus-run-session`, and
uploads a Linux x86_64 binary plus SHA-256 checksum. The same workflow validates
macOS native compilation, CLI usage behavior, per-architecture artifacts, and
universal artifact creation. The full macOS PDF render smoke remains a local
macOS validation target because `WKWebView` rendering can hang in
non-interactive CI environments.

## Phoenix Integration Notes

Run this project as a subprocess from Phoenix. Do not load WebKitGTK/GTK into
the BEAM VM. A downstream job should pass explicit paths/URLs, set a bounded
timeout, provide a readiness expression when client rendering is asynchronous,
and treat non-zero exit plus the structured diagnostic code as the integration
failure contract.

## License

No open-source license has been selected yet. See `LICENSE`.
