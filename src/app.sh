#!/usr/bin/env bash
# Simple OpenShift-ready Bash application for testing GitHub Dependabot and CI/CD pipelines.

set -Eeuo pipefail
IFS=$'\n\t'

readonly APP_VERSION="1.0.0"
readonly APP_NAME="${APP_NAME:-dependabot-bash-demo}"
readonly LOG_LEVEL="${LOG_LEVEL:-INFO}"
readonly INTERVAL_SECONDS="${INTERVAL_SECONDS:-30}"
readonly HEALTH_FILE="${HEALTH_FILE:-/tmp/app.healthy}"
readonly HEALTH_MAX_AGE_SECONDS="${HEALTH_MAX_AGE_SECONDS:-90}"

RUNNING=true
SLEEP_PID=""

log_level_to_num() {
  case "${1^^}" in
    DEBUG) printf '10\n' ;;
    INFO)  printf '20\n' ;;
    WARN)  printf '30\n' ;;
    ERROR) printf '40\n' ;;
    *)     printf '20\n' ;;
  esac
}

json_escape() {
  local str="$1"
  str="${str//\\/\\\\}"
  str="${str//\"/\\\"}"
  str="${str//$'\n'/\\n}"
  str="${str//$'\r'/\\r}"
  str="${str//$'\t'/\\t}"
  printf '%s' "$str"
}

log() {
  local level="${1^^}"
  local message="$2"
  local current_num msg_num timestamp

  current_num="$(log_level_to_num "$LOG_LEVEL")"
  msg_num="$(log_level_to_num "$level")"

  if (( msg_num < current_num )); then
    return 0
  fi

  timestamp="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

  local payload
  payload="$(printf '{"timestamp":"%s","level":"%s","app":"%s","version":"%s","uid":%s,"gid":%s,"message":"%s"}' \
    "$timestamp" \
    "$level" \
    "$(json_escape "$APP_NAME")" \
    "$APP_VERSION" \
    "$(id -u)" \
    "$(id -g)" \
    "$(json_escape "$message")")"

  if [[ "$level" == "ERROR" || "$level" == "WARN" ]]; then
    printf '%s\n' "$payload" >&2
  else
    printf '%s\n' "$payload"
  fi
}

cleanup() {
  rm -f "$HEALTH_FILE"
}

handle_signal() {
  local signal_name="$1"
  log "INFO" "Received ${signal_name}, initiating graceful shutdown"
  RUNNING=false
  if [[ -n "$SLEEP_PID" ]]; then
    kill "$SLEEP_PID" 2>/dev/null || true
  fi
}

update_health() {
  date +%s > "$HEALTH_FILE"
}

check_health() {
  if [[ ! -f "$HEALTH_FILE" ]]; then
    log "ERROR" "Healthcheck failed: missing health file ${HEALTH_FILE}"
    return 1
  fi

  local last_beat now age
  last_beat="$(cat "$HEALTH_FILE" 2>/dev/null || printf '0')"
  if ! [[ "$last_beat" =~ ^[0-9]+$ ]]; then
    log "ERROR" "Healthcheck failed: invalid timestamp in ${HEALTH_FILE}"
    return 1
  fi

  now="$(date +%s)"
  age=$(( now - last_beat ))

  if (( age > HEALTH_MAX_AGE_SECONDS )); then
    log "ERROR" "Healthcheck failed: stale heartbeat (${age}s > ${HEALTH_MAX_AGE_SECONDS}s)"
    return 1
  fi

  log "DEBUG" "Healthcheck passed (heartbeat age: ${age}s)"
  return 0
}

validate_config() {
  if ! [[ "$INTERVAL_SECONDS" =~ ^[1-9][0-9]*$ ]]; then
    log "ERROR" "INTERVAL_SECONDS must be a positive integer, got: ${INTERVAL_SECONDS}"
    return 1
  fi

  if ! [[ "$HEALTH_MAX_AGE_SECONDS" =~ ^[1-9][0-9]*$ ]]; then
    log "ERROR" "HEALTH_MAX_AGE_SECONDS must be a positive integer, got: ${HEALTH_MAX_AGE_SECONDS}"
    return 1
  fi

  case "${LOG_LEVEL^^}" in
    DEBUG|INFO|WARN|ERROR) ;;
    *)
      log "ERROR" "Invalid LOG_LEVEL '${LOG_LEVEL}'. Expected: DEBUG, INFO, WARN, or ERROR"
      return 1
      ;;
  esac
}

run_iteration() {
  local iteration="$1"
  local host_name="${HOSTNAME:-unknown}"

  update_health
  log "INFO" "Heartbeat #${iteration} on host=${host_name} bash=${BASH_VERSION}"
}

usage() {
  cat <<EOF
Usage: $(basename "$0") [OPTION]

Simple OpenShift-compatible Bash service for Dependabot and CI/CD testing.

Options:
  --once          Run a single iteration and exit
  --healthcheck   Verify application health status
  -v, --version   Print application version
  -h, --help      Show this help message

Environment variables:
  APP_NAME                Application identifier (default: dependabot-bash-demo)
  LOG_LEVEL               DEBUG | INFO | WARN | ERROR (default: INFO)
  INTERVAL_SECONDS        Seconds between heartbeats (default: 30)
  HEALTH_FILE             Path to heartbeat file (default: /tmp/app.healthy)
  HEALTH_MAX_AGE_SECONDS  Max heartbeat age before unhealthy (default: 90)
EOF
}

run_daemon() {
  trap 'handle_signal SIGTERM' TERM
  trap 'handle_signal SIGINT' INT
  trap cleanup EXIT

  validate_config
  log "INFO" "Starting ${APP_NAME} v${APP_VERSION} (interval=${INTERVAL_SECONDS}s, log_level=${LOG_LEVEL^^})"

  local iteration=0
  while [[ "$RUNNING" == true ]]; do
    iteration=$(( iteration + 1 ))
    run_iteration "$iteration"

    if [[ "$RUNNING" == true ]]; then
      sleep "$INTERVAL_SECONDS" &
      SLEEP_PID="$!"
      wait "$SLEEP_PID" 2>/dev/null || true
      SLEEP_PID=""
    fi
  done

  log "INFO" "Shutdown completed cleanly"
}

main() {
  if (( $# > 1 )); then
    log "ERROR" "Too many arguments. Use --help for usage."
    return 2
  fi

  local arg="${1:-}"
  case "$arg" in
    "")
      run_daemon
      ;;
    --once)
      validate_config
      trap cleanup EXIT
      run_iteration 1
      ;;
    --healthcheck)
      check_health
      ;;
    -v|--version)
      printf '%s\n' "$APP_VERSION"
      ;;
    -h|--help)
      usage
      ;;
    *)
      log "ERROR" "Unknown option: ${arg}"
      usage >&2
      return 2
      ;;
  esac
}

main "$@"
