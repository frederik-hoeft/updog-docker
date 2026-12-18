#!/usr/bin/env bash
# Runs updog.sh against a fake docker binary and checks the command it would exec.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/bin" "$TMP/work/sub" "$TMP/certs"
printf 'cert\n' > "$TMP/certs/cert.pem"
printf 'key\n' > "$TMP/certs/key.pem"
printf 'x\n' > "$TMP/work/file.txt"

cat > "$TMP/bin/docker" << 'EOF'
#!/usr/bin/env bash
{
  for a in "$@"; do
    printf '%q ' "$a"
  done
  printf '\n'
} >> "${DOCKER_LOG:?}"
if [[ "${1:-}" == "image" && "${2:-}" == "inspect" ]]; then
  if [[ "${DOCKER_INSPECT_FAIL:-}" == "1" ]]; then
    exit 1
  fi
  exit 0
fi
exit 0
EOF
chmod +x "$TMP/bin/docker"

export PATH="$TMP/bin:$PATH"
export DOCKER_LOG="$TMP/docker.log"
: > "$DOCKER_LOG"

fail() {
    echo "FAIL: $*" >&2
    echo "---- docker log ----" >&2
    cat "$DOCKER_LOG" >&2 || true
    exit 1
}

reset_log() {
    : > "$DOCKER_LOG"
}

compose_line() {
    { grep 'compose ' "$DOCKER_LOG" || true; } | tail -n 1
}

assert_compose_has() {
    local line
    line="$(compose_line)"
    [[ -n "$line" ]] || fail "no compose invocation; expected to find: $*"
    local needle
    for needle in "$@"; do
        if [[ "$line" != *"$needle"* ]]; then
            fail "compose line missing [$needle]: $line"
        fi
    done
}

assert_no_compose() {
    if grep -q 'compose ' "$DOCKER_LOG"; then
        fail "compose was invoked unexpectedly"
    fi
}

# --help: no publish, no volume, updog's own flag reaches the image.
reset_log
bash "$ROOT/updog.sh" --help >/dev/null
assert_compose_has "run --rm -T updog updog --help"
line="$(compose_line)"
[[ "$line" != *"-v "* ]] || fail "help published a volume: $line"
[[ "$line" != *"-p "* ]] || fail "help published a port: $line"

# --version is the same shape.
reset_log
bash "$ROOT/updog.sh" --version >/dev/null
assert_compose_has "updog --version"

# Default directory is the caller cwd, default port 9090, dropped to this user.
reset_log
( cd "$TMP/work" && bash "$ROOT/updog.sh" )
assert_compose_has \
    "-p 9090:9090" \
    "-v ${TMP}/work:${TMP}/work" \
    "--user $(id -u):$(id -g)" \
    "-d ${TMP}/work" \
    "-b 0.0.0.0" \
    "-p 9090"

# Relative -d, attached short port, localhost bind, password with a space.
reset_log
( cd "$TMP/work" && bash "$ROOT/updog.sh" -d sub -p1234 -b 127.0.0.1 --password 'secret words' --cors --hide-base-path )
assert_compose_has \
    "-p 127.0.0.1:1234:1234" \
    "-v ${TMP}/work/sub:${TMP}/work/sub" \
    "-d ${TMP}/work/sub" \
    "-p 1234" \
    "--password secret\\ words" \
    "--cors" \
    "--hide-base-path"

# Long options with equals, plus SSL files mounted read-only at the same path.
reset_log
bash "$ROOT/updog.sh" \
    --directory="$TMP/work" \
    --port=9091 \
    --bind=0.0.0.0 \
    --ssl \
    --ssl-cert="$TMP/certs/cert.pem" \
    --ssl-key="$TMP/certs/key.pem"
assert_compose_has \
    "-p 9091:9091" \
    "-v ${TMP}/work:${TMP}/work" \
    "-v ${TMP}/certs/cert.pem:${TMP}/certs/cert.pem:ro" \
    "-v ${TMP}/certs/key.pem:${TMP}/certs/key.pem:ro" \
    "--ssl-cert ${TMP}/certs/cert.pem" \
    "--ssl-key ${TMP}/certs/key.pem" \
    "--ssl"

# A path that would hide the image runtime falls back to /serve.
reset_log
bash "$ROOT/updog.sh" -d /usr -p 9090 >/dev/null
assert_compose_has "-v /usr:/serve" "-d /serve"

# Missing directory must fail before compose run (docker would otherwise create it).
reset_log
if bash "$ROOT/updog.sh" -d "$TMP/does-not-exist" >/dev/null 2>"$TMP/err"; then
    fail "missing directory exited 0"
fi
assert_no_compose
grep -q 'does not exist' "$TMP/err"

# Missing cert must fail before compose run.
reset_log
if bash "$ROOT/updog.sh" -d "$TMP/work" --ssl-cert "$TMP/certs/missing.pem" --ssl-key "$TMP/certs/key.pem" >/dev/null 2>"$TMP/err"; then
    fail "missing cert exited 0"
fi
assert_no_compose
grep -q 'SSL certificate does not exist' "$TMP/err"

# A file is not a directory.
reset_log
if bash "$ROOT/updog.sh" -d "$TMP/work/file.txt" >/dev/null 2>"$TMP/err"; then
    fail "file directory exited 0"
fi
assert_no_compose

# Invalid port.
reset_log
if bash "$ROOT/updog.sh" -d "$TMP/work" -p 99999 >/dev/null 2>"$TMP/err"; then
    fail "invalid port exited 0"
fi
assert_no_compose
grep -q 'invalid port' "$TMP/err"

# First run builds when the image is missing. Inspect fails, then compose build, no run.
reset_log
export DOCKER_INSPECT_FAIL=1
if bash "$ROOT/updog.sh" --help >/dev/null 2>"$TMP/err"; then
    # fake docker exits 0 even for build; inspect failure triggers build.
    :
fi
unset DOCKER_INSPECT_FAIL
grep -q 'compose --project-directory .* build' "$DOCKER_LOG" || fail "did not build a missing image"
grep -q 'building updog-docker:latest' "$TMP/err" || fail "did not announce the build"
# help still proceeds to run after build (fake inspect fails every time, so it
# builds, and the fake build succeeds, then run happens). Both should be present.
grep -q 'updog --help' "$DOCKER_LOG" || fail "help did not run after build"

# A PATH symlink still uses the repo that contains docker-compose.yml.
ln -s "$ROOT/updog.sh" "$TMP/bin/updog-link"
reset_log
( cd "$TMP/work" && bash "$TMP/bin/updog-link" )
assert_compose_has "--project-directory ${ROOT}" "-v ${TMP}/work:${TMP}/work"

echo "wrapper contract ok"
