#!/bin/bash
# ───────────────────────────────────────────────────────────
# Hermes Updater — Utility functions
# ───────────────────────────────────────────────────────────

# ── ISO8601 timestamp ──
now_iso()    { date -u '+%Y-%m-%dT%H:%M:%SZ'; }
today_date() { date -u '+%Y-%m-%d'; }

# ── Logging ──
log_info() {
  local msg="$1"
  echo "$(now_iso) [INFO]  $msg" >>"$LOG_FILE"
}

log_warn() {
  local msg="$1"
  echo "$(now_iso) [WARN]  $msg" >>"$LOG_FILE"
  echo "$(now_iso) [WARN]  $msg" >>"$ERROR_LOG"
}

log_error() {
  local msg="$1"
  echo "$(now_iso) [ERROR] $msg" >>"$LOG_FILE"
  echo "$(now_iso) [ERROR] $msg" >>"$ERROR_LOG"
}

log_debug() {
  local msg="$1"
  echo "$(now_iso) [DEBUG] $msg" >>"$LOG_FILE"
}

# ── Safe environment loader ──
# Sources ~/.hermes/.env if it exists, so config.cfg picks up TELEGRAM_* etc.
load_env() {
  local env_file="/home/sak/.hermes/.env"
  if [[ -f "$env_file" ]]; then
    set -a
    source "$env_file"
    set +a
    log_debug "Loaded environment from $env_file"
  else
    log_warn "No .env file at $env_file — Telegram tokens may be missing"
  fi
}

# ── Retry wrapper ──
# Usage: retry <max_attempts> <delay_seconds> <command> [args...]
# Returns exit code of the command.
retry() {
  local max="$1"
  local delay="$2"
  shift 2
  local attempt=1

  while [[ $attempt -le "$max" ]]; do
    if "$@" 2>&1; then
      return 0
    fi
    if [[ $attempt -lt "$max" ]]; then
      log_warn "Command failed (attempt $attempt/$max): $* — retrying in ${delay}s"
      sleep "$delay"
    else
      log_error "Command failed after $max attempts: $*"
      return 1
    fi
    ((attempt++))
  done
  return 1
}

# ── Read state file ──
# Sets LAST_SENT_BEHIND, LAST_SENT_DATE
read_state() {
  if [[ -f "$STATE_FILE" ]]; then
    source "$STATE_FILE"
    log_debug "State loaded: behind=$LAST_SENT_BEHIND date=$LAST_SENT_DATE sha=$LAST_SENT_SHA"
  else
    LAST_SENT_BEHIND=""
    LAST_SENT_DATE=""
    LAST_SENT_SHA=""
    log_debug "No state file yet — first run"
  fi
}

# ── Write state file ──
write_state() {
  local behind="$1"
  local sha="$2"
  cat >"$STATE_FILE" <<EOF
# Hermes Updater — last run state
LAST_SENT_BEHIND="$behind"
LAST_SENT_DATE="$(today_date)"
LAST_SENT_SHA="$sha"
EOF
  log_debug "State written: behind=$behind sha=$sha"
}

# ── Validate required config ──
validate_config() {
  local missing=0

  if [[ -z "$TELEGRAM_BOT_TOKEN" ]]; then
    log_error "TELEGRAM_BOT_TOKEN is not set"
    missing=1
  fi
  if [[ -z "$TELEGRAM_CHAT_ID" ]]; then
    log_error "TELEGRAM_CHAT_ID is not set"
    missing=1
  fi
  if [[ ! -d "$HERMES_REPO/.git" ]]; then
    log_error "HERMES_REPO is not a git repository: $HERMES_REPO"
    missing=1
  fi
  if ! command -v jq &>/dev/null; then
    log_error "jq is not installed. apt install jq -y"
    missing=1
  fi
  if ! command -v curl &>/dev/null; then
    log_error "curl is not installed. apt install curl -y"
    missing=1
  fi

  return "$missing"
}

# ── File lock (prevent concurrent runs) ──
acquire_lock() {
  local lockfile="${STATE_DIR}/updater.lock"
  exec 200>"$lockfile"
  if ! flock -n 200; then
    log_warn "Another updater instance is already running — exiting"
    exit 0
  fi
  log_debug "Lock acquired"
}

release_lock() {
  flock -u 200 2>/dev/null || true
}
