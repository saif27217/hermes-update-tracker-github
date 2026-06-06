#!/bin/bash
# ═══════════════════════════════════════════════════════════
# Hermes Updater — Smoke test suite
# ═══════════════════════════════════════════════════════════
# Usage: bash tests/test_all.sh [--send-test]
#   --send-test   Actually sends a test Telegram message
# ═══════════════════════════════════════════════════════════

set -o pipefail
# shellcheck disable=SC2312
cd "$(dirname "$0")/.." || exit 1
UPDATER_HOME="$PWD"
export UPDATER_HOME

source config.cfg
source lib/utils.sh
load_env
source lib/github.sh
source lib/telegram.sh
source lib/summary.sh

PASS=0
FAIL=0

check() {
  local name="$1"
  local result="$2"
  if [[ "$result" == "PASS" ]]; then
    echo "  ✅ $name"
    PASS=$((PASS + 1))
  else
    echo "  ❌ $name: $result"
    FAIL=$((FAIL + 1))
  fi
}

echo "═══════════════════════════════════════"
echo " Hermes Updater — Smoke Tests"
echo "═══════════════════════════════════════"
echo ""

# ── 1. Config validation ──
echo "── Config & Environment ──"

check "HERMES_REPO is set" "$([[ -n "$HERMES_REPO" ]] && echo PASS || echo 'FAIL: unset')"
check "HERMES_REPO exists" "$([[ -d "$HERMES_REPO/.git" ]] && echo PASS || echo "FAIL: $HERMES_REPO not a git repo")"
check "jq available" "$(command -v jq >/dev/null 2>&1 && echo PASS || echo 'FAIL: jq not found')"
check "curl available" "$(command -v curl >/dev/null 2>&1 && echo PASS || echo 'FAIL: curl not found')"
check "flock available" "$(command -v flock >/dev/null 2>&1 && echo PASS || echo 'FAIL: flock not found (install util-linux)')"
check "TELEGRAM_BOT_TOKEN set" "$([[ -n "$TELEGRAM_BOT_TOKEN" ]] && echo PASS || echo 'FAIL: unset')"
check "TELEGRAM_CHAT_ID set" "$([[ -n "$TELEGRAM_CHAT_ID" ]] && echo PASS || echo 'FAIL: unset')"

echo ""

# ── 2. Git functionality ──
echo "── Git / Repo ──"

GIT_FETCH_DEPTH=100
if git_fetch_upstream 2>/dev/null; then
  check "git fetch origin/main" "PASS"
else
  check "git fetch origin/main" "FAIL: see logs"
fi

local_sha=$(get_local_sha)
remote_sha=$(get_latest_sha)
check "local HEAD SHA readable" "$([[ -n "$local_sha" ]] && echo PASS || echo 'FAIL')"
check "origin/main SHA readable" "$([[ -n "$remote_sha" ]] && echo PASS || echo 'FAIL')"

behind=$(count_commits_behind)
check "behind count is numeric" "$([[ "$behind" =~ ^[0-9]+$ ]] && echo PASS || echo "FAIL: got '$behind'")"
echo "  → Hermes is $behind commits behind origin/main"

echo ""

# ── 3. GitHub API ──
echo "── GitHub API ──"

since_test=$(date -u -d '2 hours ago' '+%Y-%m-%dT%H:%M:%SZ')
err=0
commits_test=$(fetch_commits_since "$since_test" 2>/dev/null) || err=$?
[[ -z "$commits_test" ]] && commits_test="[]"
count_test=$(echo "$commits_test" | jq 'length' 2>/dev/null || echo 0)
check "GitHub API (last 2h, exit=$err)" "$([[ $err -eq 0 ]] && echo PASS || echo "FAIL: exit=$err")"
check "GitHub API returned valid JSON" "$(echo "$commits_test" | jq -e 'type == "array"' >/dev/null 2>&1 && echo PASS || echo 'FAIL: not array')"
check "GitHub API has commits" "$([[ $count_test -gt 0 ]] && echo PASS || echo 'FAIL: 0 commits (maybe rate limited)')"
echo "  → ${count_test} commits in last 2h"

# Verify pagination handling
link_header=$(curl -sI "https://api.github.com/repos/${GITHUB_REPO}/commits?per_page=1" 2>/dev/null | grep -i '^link:' | head -1)
if [[ -n "$link_header" ]]; then
  has_next=$(echo "$link_header" | grep -c 'rel="next"' || true)
  check "Link header pagination detected" "$([[ $has_next -ge 1 ]] && echo PASS || echo 'FAIL: no rel="next"')"
else
  check "Link header pagination detected" "PASS (no Link header — single page)"
fi

echo ""

# ── 4. Commit analysis ──
echo "── Commit Analysis ──"

analysis_test=$(analyze_commits "$commits_test" 2>/dev/null || echo '{"total":0,"important":0,"categories":{},"important_commits":[],"trivial_count":0}')
ana_total=$(echo "$analysis_test" | jq '.total' 2>/dev/null || echo 0)
ana_important=$(echo "$analysis_test" | jq '.important' 2>/dev/null || echo 0)
is_obj=
is_obj=$(echo "$analysis_test" | jq 'type=="object"' 2>/dev/null || echo "false")
check "Analysis produced valid JSON" "$([[ "$is_obj" == "true" ]] && echo PASS || echo 'FAIL')"
check "Analysis total matches" "$([[ "$ana_total" -eq "$count_test" ]] && echo PASS || echo "FAIL: $ana_total != $count_test")"
echo "  → ${ana_important} important out of ${ana_total}"

# Test categorization
cat_test1=$(_categorize_commit "fix(telegram): resolve message threading")
cat_test2=$(_categorize_commit "BREAKING: migrate provider config format")
cat_test3=$(_categorize_commit "chore: update dependencies")
check "Categorize Telegram commit" "$([[ "$cat_test1" == *"Telegram"* ]] && echo PASS || echo "FAIL: got '$cat_test1'")"
check "Categorize Breaking commit" "$([[ "$cat_test2" == *"BREAKING"* ]] && echo PASS || echo "FAIL: got '$cat_test2'")"
check "Categorize Chore commit" "$([[ "$cat_test3" == *"Chore"* ]] && echo PASS || echo "FAIL: got '$cat_test3'")"

# Test trivial detection
check "Trivial: chore commit" "$(_is_trivial "chore: bump deps" && echo PASS || echo 'FAIL: should be trivial')"
if _is_trivial "fix(telegram): threading"; then
  check "Non-trivial: telegram commit" "FAIL"
else
  check "Non-trivial: telegram commit" "PASS"
fi

# Test is_significant
sig_test1=$(is_significant "$(analyze_commits "$commits_test")" "$behind" 2>/dev/null && echo "yes" || echo "no")
echo "  → is_significant: $sig_test1 (behind=$behind)"

echo ""

# ── 5. Telegram connectivity ──
echo "── Telegram Test ──"
tg_result=$(telegram_test 2>&1)
tg_exit=$?
check "Telegram API reachable" "$([[ $tg_exit -eq 0 ]] && echo PASS || echo "FAIL: $tg_result")"
echo "  → $tg_result"

echo ""

# ── 6. Dry-run: format summary ──
echo "── Summary Formatting ──"
date_dry=$(date '+%B %d, %Y')
dry_msg=$(format_summary "$analysis_test" "$behind" "$date_dry" "$commits_test" 2>/dev/null)
check "Summary formatted without errors" "$([[ -n "$dry_msg" ]] && echo PASS || echo 'FAIL: empty')"
msg_lines=$(echo "$dry_msg" | wc -l)
echo "  → ${msg_lines} lines generated"

echo ""

# ── 7. Optional: Send test Telegram ──
if [[ "${1:-}" == "--send-test" ]]; then
  echo "── Sending Test Telegram ──"
  tg_send_result=$(telegram_send "🧪 <b>Hermes Updater Test</b>\n\nAll smoke tests passed.\n• Commits in last 2h: ${count_test}\n• Important: ${ana_important}\n• Behind: ${behind}\n\nRun at $(date '+%H:%M UTC')" 2>&1)
  tg_send_exit=$?
  check "Test message sent to Telegram" "$([[ $tg_send_exit -eq 0 ]] && echo PASS || echo "FAIL: $tg_send_result")"
  echo ""
fi

# ── Results ──
echo "═══════════════════════════════════════"
echo " Results: $PASS passed, $FAIL failed"
echo "═══════════════════════════════════════"
exit $FAIL
