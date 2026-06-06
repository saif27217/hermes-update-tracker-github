#!/bin/bash
# ───────────────────────────────────────────────────────────
# Hermes Updater — Quick connectivity tests
# ───────────────────────────────────────────────────────────

echo "═══ GitHub API ═══"
curl -sI "https://api.github.com/repos/NousResearch/hermes-agent/commits?per_page=1" \
  | grep -E '^(HTTP|Link|x-ratelimit)' || echo "FAILED"

echo ""
echo "═══ Telegram ═══"
curl -s "https://api.tenor.com/v1/search?q=test&key=0&limit=1" >/dev/null 2>&1 \
  && echo "Internet OK" || echo "No internet"

echo ""
echo "═══ Telegram Bot ═══"
source /home/sak/.hermes/updater/config.cfg
source /home/sak/.hermes/updater/lib/utils.sh
load_env
curl -sS --max-time 10 \
  "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/getMe" \
  | jq '.result.username // "FAILED"' 2>/dev/null || echo "Telegram unreachable"
