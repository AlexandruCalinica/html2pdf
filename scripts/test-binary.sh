#!/usr/bin/env bash
set -uo pipefail

BIN="${HTML2PDF_BIN:-./html2pdf}"
FIXTURE_DIR="${HTML2PDF_FIXTURE_DIR:-tests/fixtures}"
TMP_ROOT="${TMPDIR:-/tmp}"

failures=0
workdir="$(mktemp -d "${TMP_ROOT%/}/html2pdf-test.XXXXXX")"
fixture_server_pid=""
fixture_server_url=""

cleanup() {
  if [[ -n "$fixture_server_pid" ]] && kill -0 "$fixture_server_pid" 2>/dev/null; then
    kill "$fixture_server_pid" 2>/dev/null || true
    wait "$fixture_server_pid" 2>/dev/null || true
  fi
  rm -rf "$workdir"
}
trap cleanup EXIT

record_failure() {
  echo "not ok - $1" >&2
  failures=$((failures + 1))
}

assert_pdf() {
  local name="$1"
  local output="$2"

  if [[ ! -s "$output" ]]; then
    record_failure "$name: output missing or empty"
    return
  fi

  local header
  header="$(dd if="$output" bs=4 count=1 2>/dev/null)"
  if [[ "$header" != "%PDF" ]]; then
    record_failure "$name: output does not start with %PDF"
    return
  fi

  echo "ok - $name"
}

expect_success() {
  local name="$1"
  shift
  local output="$workdir/${name}.pdf"
  local stdout="$workdir/${name}.out"
  local stderr="$workdir/${name}.err"

  "$BIN" "$@" --output "$output" >"$stdout" 2>"$stderr"
  local status=$?
  if [[ "$status" -ne 0 ]]; then
    record_failure "$name: expected exit 0, got $status"
    sed 's/^/  stderr: /' "$stderr" >&2
    return
  fi

  assert_pdf "$name" "$output"
}

expect_legacy_success() {
  local name="$1"
  local output="$workdir/${name}.pdf"
  local stdout="$workdir/${name}.out"
  local stderr="$workdir/${name}.err"

  "$BIN" "$FIXTURE_DIR/basic.html" "$output" >"$stdout" 2>"$stderr"
  local status=$?
  if [[ "$status" -ne 0 ]]; then
    record_failure "$name: expected exit 0, got $status"
    sed 's/^/  stderr: /' "$stderr" >&2
    return
  fi

  assert_pdf "$name" "$output"
}

expect_failure() {
  local name="$1"
  local expected_status="$2"
  local expected_code="$3"
  shift 3
  local stdout="$workdir/${name}.out"
  local stderr="$workdir/${name}.err"

  "$BIN" "$@" >"$stdout" 2>"$stderr"
  local status=$?

  if [[ "$status" -ne "$expected_status" ]]; then
    record_failure "$name: expected exit $expected_status, got $status"
    sed 's/^/  stderr: /' "$stderr" >&2
    return
  fi

  if ! grep -q "\"code\":\"$expected_code\"" "$stderr"; then
    record_failure "$name: expected diagnostic code $expected_code"
    sed 's/^/  stderr: /' "$stderr" >&2
    return
  fi

  echo "ok - $name"
}

expect_version() {
  local name="$1"
  local flag="$2"
  local stdout="$workdir/${name}.out"
  local stderr="$workdir/${name}.err"

  "$BIN" "$flag" >"$stdout" 2>"$stderr"
  local status=$?

  if [[ "$status" -ne 0 ]]; then
    record_failure "$name: expected exit 0, got $status"
    sed 's/^/  stderr: /' "$stderr" >&2
    return
  fi

  if ! grep -Eq '^html2pdf [^[:space:]]+$' "$stdout"; then
    record_failure "$name: stdout did not match 'html2pdf <version>'"
    sed 's/^/  stdout: /' "$stdout" >&2
    return
  fi

  if [[ -s "$stderr" ]]; then
    record_failure "$name: expected empty stderr"
    sed 's/^/  stderr: /' "$stderr" >&2
    return
  fi

  echo "ok - $name"
}

start_fixture_server() {
  if ! command -v python3 >/dev/null 2>&1; then
    record_failure "url-input: python3 is required to serve URL fixtures"
    return 1
  fi

  for _ in 1 2 3 4 5; do
    local port=$((20000 + RANDOM % 20000))
    python3 -m http.server "$port" --bind 127.0.0.1 --directory "$FIXTURE_DIR" >"$workdir/http-server.log" 2>&1 &
    fixture_server_pid=$!
    sleep 0.5

    if kill -0 "$fixture_server_pid" 2>/dev/null; then
      fixture_server_url="http://127.0.0.1:$port"
      return 0
    fi

    wait "$fixture_server_pid" 2>/dev/null || true
    fixture_server_pid=""
  done

  record_failure "url-input: failed to start local fixture server"
  sed 's/^/  http-server: /' "$workdir/http-server.log" >&2
  return 1
}

if [[ ! -x "$BIN" ]]; then
  echo "html2pdf binary is not executable: $BIN" >&2
  exit 2
fi

expect_version "version-long" "--version"
expect_version "version-short" "-V"

expect_failure "usage-conflicting-inputs" 2 "usage" \
  --input-html "$FIXTURE_DIR/basic.html" \
  --input-url "https://example.invalid/invoice" \
  --output "$workdir/conflict.pdf"

expect_success "basic-html" \
  --input-html "$FIXTURE_DIR/basic.html"

expect_legacy_success "legacy-positional"

if start_fixture_server; then
  expect_success "url-input" \
    --input-url "$fixture_server_url/basic.html"
fi

expect_success "relative-assets" \
  --input-html "$FIXTURE_DIR/with-assets.html"

expect_success "readiness-delayed" \
  --input-html "$FIXTURE_DIR/readiness-delayed.html" \
  --ready-expression "window.__INVOICE_PRINT_READY__ === true" \
  --timeout-ms 5000

expect_success "page-breaks" \
  --input-html "$FIXTURE_DIR/page-breaks.html"

expect_success "long-multipage" \
  --input-html "$FIXTURE_DIR/long-multipage.html"

expect_success "non-latin" \
  --input-html "$FIXTURE_DIR/non-latin.html"

expect_failure "missing-input-file" 1 "input_read_failed" \
  --input-html "$workdir/does-not-exist.html" \
  --output "$workdir/missing.pdf"

expect_failure "readiness-timeout" 1 "ready_timeout" \
  --input-html "$FIXTURE_DIR/basic.html" \
  --output "$workdir/ready-timeout.pdf" \
  --ready-expression "false" \
  --timeout-ms 750

expect_failure "readiness-syntax-error" 1 "ready_failed" \
  --input-html "$FIXTURE_DIR/basic.html" \
  --output "$workdir/ready-syntax.pdf" \
  --ready-expression "(()" \
  --timeout-ms 2000

expect_failure "load-failed" 1 "load_failed" \
  --input-url "file://$workdir/no-such-page.html" \
  --output "$workdir/load-failed.pdf" \
  --timeout-ms 2000

if [[ "$failures" -ne 0 ]]; then
  echo "$failures html2pdf binary contract test(s) failed" >&2
  exit 1
fi

echo "html2pdf binary contract tests passed"
