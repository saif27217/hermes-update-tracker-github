#!/bin/bash
# ═══════════════════════════════════════════════════════════
# Hermes Updater — Automated Hermes upstream monitoring
# ═══════════════════════════════════════════════════════════
# Fetches commits from NousResearch/hermes-agent (last 24h),
# compares local repo against origin/main, and sends a
# structured summary to Telegram daily.
#
# Intended to run via cron (e.g. 8:30 AM IST = 03:00 UTC).
# ═══════════════════════════════════════════════════════════

set -o pipefail

# ── Bootstrap: find root ──
UPDATER_HOME="$(cd "$(dirname "$0")" && pwd)"
export UPDATER_HOME

# ── Load all modules ──
source "${UPDATER_HOME}/config.cfg"

# Source .env first so env vars override config defaults
source "${UPDATER_HOME}/lib/utils.sh"
load_env

source "${UPDATER_HOME}/lib/github.sh"
source "${UPDATER_HOME}/lib/telegram.sh"
source "${UPDATER_HOME}/lib/summary.sh"

# ── Ensure directories exist ──
mkdir -p "$LOG_DIR" "$STATE_DIR"

# ── Global ──
EXIT_CODE=0

# ── Cleanup handler ──
cleanup() {
  release_lock
  exit "$EXIT_CODE"
}
trap cleanup EXIT INT TERM

# ── Main ──
main() {
  local start_ts
  start_ts=$(date +%s)

  # ── Lock ──
  acquire_lock

  # ── Validate ──
  if ! validate_config; then
    log_error "Configuration validation failed — aborting"
    EXIT_CODE=1
    return
  fi

  log_info "═══════════════════════════════════════════════"
  log_info "Hermes Updater — starting run"
  log_info "Repo: ${HERMES_REPO}"
  log_info "Config validation passed"

  # ── Step 1: Git fetch upstream ──
  if ! git_fetch_upstream; then
    log_error "Git fetch failed — aborting"
    EXIT_CODE=1
    return
  fi

  # ── Step 2: Compute behind count ──
  local behind
  behind=$(count_commits_behind)
  log_info "Local is ${behind} commits behind origin/main"

  local latest_sha
  latest_sha=$(get_latest_sha)
  log_info "Latest upstream SHA: ${latest_sha:0:12}"

  # ── Step 3: Load previous state ──
  read_state

  # ── Step 4: Fetch commits from last 24h ──
  local since_iso
  since_iso=$(date -u -d "@$(( $(date -u +%s) - LOOKBACK_SECONDS ))" '+%Y-%m-%dT%H:%M:%SZ')
  log_info "Fetching commits since ${since_iso}..."

  local commits_json="[]"
  commits_json=$(fetch_commits_since "$since_iso")
  local fetch_exit=$?

  if [[ $fetch_exit -ne 0 ]]; then
    log_error "GitHub API commit fetch failed — falling back to git log"
    commits_json=$(fetch_commits_git "$since_iso" 2>/dev/null || echo "[]")
  fi

  local commit_count
  commit_count=$(echo "$commits_json" | jq 'length' 2>/dev/null || echo 0)
  log_info "Fetched ${commit_count} commits from last 24h"

  # ── Step 5: Analyze commits ──
  local analysis
  analysis=$(analyze_commits "$commits_json")

  local important
  important=$(echo "$analysis" | jq '.important' 2>/dev/null || echo 0)
  log_info "Analysis: ${important} important / ${commit_count} total commits"

  # ── Step 6: Decide if we should send an alert ──
  if is_significant "$analysis" "$behind"; then
    local date_str
    date_str=$(date '+%B %d, %Y')

    local msg
    msg=$(format_summary "$analysis" "$behind" "$date_str" "$commits_json")

    log_info "Sending Telegram alert (important=${important}, behind=${behind})"

    # Retry Telegram send
    local tg_ok=false
    for attempt in $(seq 1 "$MAX_RETRIES"); do
      if telegram_send "$msg"; then
        tg_ok=true
        break
      fi
      if [[ $attempt -lt "$MAX_RETRIES" ]]; then
        log_warn "Telegram send failed (attempt $attempt/$MAX_RETRIES) — retrying in ${RETRY_DELAY}s"
        sleep "$RETRY_DELAY"
      fi
    done

    if $tg_ok; then
      log_info "Telegram alert sent successfully"
    else
      log_error "Telegram send failed after $MAX_RETRIES attempts"
      EXIT_CODE=1
    fi

    # Update state
    write_state "$behind" "$latest_sha"

  else
    log_info "[SILENT] Nothing significant — no alert sent"
    log_info "  important=${important}, behind=${behind}, prev_behind=${LAST_SENT_BEHIND:-none}"

    # Still update behind count in state if it changed (silent mode tracks drift)
    if [[ "$behind" != "${LAST_SENT_BEHIND:-}" ]]; then
      write_state "$behind" "$latest_sha"
      log_info "  Updated state: behind ${behind}"
    fi
  fi

  # ── Summary ──
  local elapsed=$(( $(date +%s) - start_ts ))
  log_info "Run completed in ${elapsed}s"
  log_info "═══════════════════════════════════════════════"
  echo ""
}

# ── Execute ──
main "$@"
