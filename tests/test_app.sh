#!/usr/bin/env bash
# Automated test suite for src/app.sh

set -Eeuo pipefail
IFS=$'\n\t'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_BIN="${SCRIPT_DIR}/../src/app.sh"
TEST_TMP_DIR="$(mktemp -d)"

PASSED=0
FAILED=0

cleanup() {
  rm -rf "$TEST_TMP_DIR"
}
trap cleanup EXIT

pass() {
  PASSED=$(( PASSED + 1 ))
  printf '[PASS] %s\n' "$1"
}

fail() {
  FAILED=$(( FAILED + 1 ))
  printf '[FAIL] %s\n' "$1" >&2
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local label="$3"

  if [[ "$haystack" == *"$needle"* ]]; then
    pass "$label"
  else
    fail "${label} (expected to contain '${needle}', got '${haystack}')"
  fi
}

echo "Running test suite against ${APP_BIN}..."

# 1. Syntax check
if bash -n "$APP_BIN"; then
  pass "Bash syntax check passes"
else
  fail "Bash syntax check failed"
fi

# 2. --version
version_out="$("$APP_BIN" --version)"
assert_contains "$version_out" "1.0.0" "--version prints expected version"

# 3. --help
help_out="$("$APP_BIN" --help)"
assert_contains "$help_out" "Usage:" "--help prints usage instructions"

# 4. --once mode emits valid JSON-like structured heartbeat and cleans up health file
health_once="${TEST_TMP_DIR}/once.healthy"
once_out="$(HEALTH_FILE="$health_once" "$APP_BIN" --once)"
assert_contains "$once_out" '"level":"INFO"' "--once outputs INFO log"
assert_contains "$once_out" "Heartbeat #1" "--once outputs heartbeat message"
if [[ ! -f "$health_once" ]]; then
  pass "--once cleans up temporary health file on exit"
else
  fail "--once left health file behind"
fi

# 5. LOG_LEVEL filtering
filtered_out="$(LOG_LEVEL=ERROR HEALTH_FILE="${TEST_TMP_DIR}/filter.healthy" "$APP_BIN" --once)"
if [[ -z "$filtered_out" ]]; then
  pass "LOG_LEVEL=ERROR suppresses INFO logs"
else
  fail "LOG_LEVEL=ERROR did not suppress INFO logs (got: ${filtered_out})"
fi

# 6. Unknown flag exits non-zero
if "$APP_BIN" --unknown-flag >/dev/null 2>&1; then
  fail "Unknown flag should exit non-zero"
else
  pass "Unknown flag exits with non-zero status"
fi

# 7. Invalid INTERVAL_SECONDS exits non-zero
if INTERVAL_SECONDS=abc "$APP_BIN" --once >/dev/null 2>&1; then
  fail "Invalid INTERVAL_SECONDS should exit non-zero"
else
  pass "Invalid INTERVAL_SECONDS rejected"
fi

# 8. --healthcheck fails when missing and passes when fresh
missing_health="${TEST_TMP_DIR}/missing.healthy"
if HEALTH_FILE="$missing_health" "$APP_BIN" --healthcheck >/dev/null 2>&1; then
  fail "--healthcheck should fail when health file is missing"
else
  pass "--healthcheck fails when health file is missing"
fi

fresh_health="${TEST_TMP_DIR}/fresh.healthy"
date +%s > "$fresh_health"
if HEALTH_FILE="$fresh_health" "$APP_BIN" --healthcheck >/dev/null 2>&1; then
  pass "--healthcheck passes when heartbeat is fresh"
else
  fail "--healthcheck failed with fresh heartbeat"
fi

stale_health="${TEST_TMP_DIR}/stale.healthy"
printf '1000\n' > "$stale_health"
if HEALTH_FILE="$stale_health" "$APP_BIN" --healthcheck >/dev/null 2>&1; then
  fail "--healthcheck should fail on stale heartbeat"
else
  pass "--healthcheck fails on stale heartbeat"
fi

# 9. Daemon mode + healthcheck + SIGTERM graceful shutdown
daemon_health="${TEST_TMP_DIR}/daemon.healthy"
daemon_log="${TEST_TMP_DIR}/daemon.log"

HEALTH_FILE="$daemon_health" INTERVAL_SECONDS=10 "$APP_BIN" >"$daemon_log" 2>&1 &
daemon_pid="$!"

# Wait up to 5 seconds for health file to appear
ready=false
for _ in $(seq 1 50); do
  if [[ -f "$daemon_health" ]]; then
    ready=true
    break
  fi
  sleep 0.1
done

if [[ "$ready" == true ]] && HEALTH_FILE="$daemon_health" "$APP_BIN" --healthcheck >/dev/null 2>&1; then
  pass "Daemon starts and passes healthcheck"
else
  fail "Daemon did not become healthy in time"
fi

kill -TERM "$daemon_pid"
if wait "$daemon_pid"; then
  pass "Daemon exits with status 0 on SIGTERM"
else
  fail "Daemon exited non-zero on SIGTERM"
fi

if [[ ! -f "$daemon_health" ]]; then
  pass "Daemon removes health file on graceful shutdown"
else
  fail "Daemon left health file behind after SIGTERM"
fi

daemon_output="$(cat "$daemon_log")"
assert_contains "$daemon_output" "Shutdown completed cleanly" "Daemon logs clean shutdown"

echo "---"
echo "Tests passed: ${PASSED}, failed: ${FAILED}"

if (( FAILED > 0 )); then
  exit 1
fi
