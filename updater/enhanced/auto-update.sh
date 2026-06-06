#!/bin/bash
# ───────────────────────────────────────────────────────────
# Hermes Updater — Auto-Update Safety Check
# ───────────────────────────────────────────────────────────
# Companion script: safely pulls upstream changes with
# automatic rollback on failure.
#
# Usage: bash enhanced/auto-update.sh [--apply]
#   Without --apply: dry-run (checks safety)
#   With --apply:    performs the update with rollback safety
# ───────────────────────────────────────────────────────────

set -o pipefail
cd "$(dirname "$0")/.." || exit 1
source config.cfg
source lib/utils.sh

DRY_RUN=true
[[ "${1:-}" == "--apply" ]] && DRY_RUN=false

cd "$HERMES_REPO" || exit 1

echo "═══ Auto-Update Safety Check ═══"
echo "Repo: $HERMES_REPO"
echo "Mode: $($DRY_RUN && echo 'DRY-RUN (use --apply to update)' || echo 'LIVE')"
echo ""

# 1. Check if there are local modifications
if ! git diff --quiet; then
  echo "❌ Local modifications detected!"
  echo "   $(git diff --stat | tail -1)"
  echo "   Stash or commit before updating."
  exit 1
fi
echo "✅ Working tree is clean"

# 2. Save rollback snapshot tag
SNAPSHOT="pre-update-$(date +%Y%m%d-%H%M%S)"
git tag -f "$SNAPSHOT" HEAD 2>/dev/null
echo "✅ Rollback tag created: $SNAPSHOT"
echo "   To rollback: git checkout $SNAPSHOT"

# 3. Check behind count before update
BEFORE=$(git rev-list --count HEAD..origin/main 2>/dev/null || echo 0)
echo "✅ Currently $BEFORE commits behind main"

if [[ "$BEFORE" -eq 0 ]]; then
  echo "✅ Already up to date — nothing to do"
  exit 0
fi

if $DRY_RUN; then
  echo ""
  echo "═══ Dry-run complete — run with --apply to update ═══"
  echo "  $BEFORE commits would be pulled"
  exit 0
fi

# 4. Pull with --ff-only (safe fast-forward)
echo ""
echo "═══ Applying update ═══"
if git pull --ff-only origin main 2>&1; then
  AFTER=$(git rev-list --count HEAD..origin/main 2>/dev/null || echo 0)
  echo "✅ Update successful! ($BEFORE → $AFTER commits behind)"
  echo "   New HEAD: $(git rev-parse --short HEAD)"
else
  echo "❌ Pull failed — rolling back to $SNAPSHOT"
  git reset --hard "$SNAPSHOT" 2>/dev/null
  echo "✅ Rollback complete"
  exit 1
fi

# 5. Quick smoke test
echo ""
echo "═══ Running smoke tests ═══"
if timeout 30 bash tests/test_all.sh &>/dev/null; then
  echo "✅ Smoke tests passed"
else
  echo "❌ Smoke tests failed — rolling back to $SNAPSHOT"
  git reset --hard "$SNAPSHOT" 2>/dev/null
  echo "✅ Rollback complete"
  exit 1
fi

echo "═══════════════════════════════════════"
echo " All checks passed — update is live"
echo "═══════════════════════════════════════"
