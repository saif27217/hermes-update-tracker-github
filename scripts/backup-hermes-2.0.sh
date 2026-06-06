#!/usr/bin/env bash
# Hermes-2.0 Backup Script — pushes only custom/user-created Hermes files
# Skips: default installation (hermes-agent/), sensitive data, runtime caches
# Scheduled daily at 8:30 AM IST

set -euo pipefail

HERMES_HOME="${HOME}/.hermes"
BACKUP_DIR="${HOME}/.hermes-2.0-backup"
REMOTE_URL="https://github.com/saif27217/hermes-2.0.git"
BRANCH="main"
TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S IST')

# Colors
GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
NC='\033[0m'

echo -e "${BLUE}╔══════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║   Hermes-2.0 Backup — ${TIMESTAMP}   ║${NC}"
echo -e "${BLUE}╚══════════════════════════════════════════╝${NC}"

# === Step 1: Init / clone backup repo ===
if [ ! -d "${BACKUP_DIR}/.git" ]; then
    echo -e "${YELLOW}→ Initializing backup repo...${NC}"
    mkdir -p "${BACKUP_DIR}"
    cd "${BACKUP_DIR}"
    git init -b "${BRANCH}"
    git remote add origin "${REMOTE_URL}"
    # Make an initial skeleton commit so the branch exists
    echo "# Hermes-2.0 — Custom Hermes Agent Backup" > README.md
    echo "" >> README.md
    echo "Private backup of custom Hermes Agent configuration, skills, memories, and user-added files." >> README.md
    echo "" >> README.md
    echo "## What's backed up" >> README.md
    echo "- config.yaml — User configuration" >> README.md  
    echo "- SOUL.md — Agent personality" >> README.md
    echo "- skills/ — Skills (bundled + custom)" >> README.md
    echo "- memories/ — Persistent memory data" >> README.md
    echo "- cron/ — Scheduled jobs" >> README.md
    echo "- gateway/ — Gateway state files" >> README.md
    echo "- pairing/ — Pairing configurations" >> README.md
    echo "- hooks/ — Event hooks" >> README.md
    echo "- migration/ — Database migrations" >> README.md
    echo "- sandboxes/ — Sandbox definitions" >> README.md
    echo "- bin/ — Custom binaries (if any)" >> README.md
    echo "- channel_directory.json — Channel mappings" >> README.md
    echo "- gateway_state.json — Gateway state" >> README.md
    echo "- kanban.db — Kanban board state" >> README.md
    echo "" >> README.md
    echo "## What's EXCLUDED" >> README.md
    echo "- hermes-agent/ — The official NousResearch repo (backed up there)"
    echo "- .env — API keys (never pushed to git)"
    echo "- auth.json — Auth tokens"
    echo "- sessions/ — Private conversations"
    echo "- logs/ — Runtime logs"
    echo "- Cache files (audio_cache, image_cache, model caches)"
    echo "- state.db — SQLite runtime state"
    git add README.md
    git commit -m "Initial commit: Hermes-2.0 backup skeleton"
    echo -e "${GREEN}✓ Backup repo initialized${NC}"
else
    cd "${BACKUP_DIR}"
    # Pull latest remote state to sync
    git fetch origin "${BRANCH}" 2>/dev/null || true
    git reset --soft "origin/${BRANCH}" 2>/dev/null || true
fi

# === Step 2: Clear old staging and copy fresh files ===
echo -e "${YELLOW}→ Staging custom files...${NC}"

# Remove everything except .git
find "${BACKUP_DIR}" -mindepth 1 -not -path "${BACKUP_DIR}/.git/*" -not -path "${BACKUP_DIR}/.git" -delete 2>/dev/null || true

copy_file() {
    local src="$1"
    local dst="$2"
    if [ -f "${src}" ]; then
        mkdir -p "$(dirname "${dst}")"
        cp "${src}" "${dst}"
        echo "  ✓ ${src#${HERMES_HOME}/}"
    fi
}

copy_dir() {
    local src="$1"
    local dst="$2"
    if [ -d "${src}" ]; then
        mkdir -p "${dst}"
        # Copy files only, skip hidden/runtime files
        find "${src}" -type f \
            ! -name "*.lock" ! -name "*.pid" \
            ! -name ".tick.lock" \
            ! -name ".curator_state" \
            ! -name ".usage.json" ! -name ".usage.json.lock" \
            ! -name ".bundled_manifest" \
            ! -path "*/output/*" \
            -exec sh -c 'mkdir -p "${3}/$(dirname "${1#${2}/}")" && cp "${1}" "${3}/${1#${2}/}"' _ {} "${src}" "${dst}" \; 2>/dev/null || true
        echo "  ✓ $(basename ${src})/ (files copied)"
    fi
}

# === Files to backup ===
echo -e "${BLUE}  config & identity:${NC}"
copy_file "${HERMES_HOME}/config.yaml" "${BACKUP_DIR}/config.yaml"
copy_file "${HERMES_HOME}/SOUL.md" "${BACKUP_DIR}/SOUL.md"
copy_file "${HERMES_HOME}/channel_directory.json" "${BACKUP_DIR}/channel_directory.json"
copy_file "${HERMES_HOME}/gateway_state.json" "${BACKUP_DIR}/gateway_state.json"

echo -e "${BLUE}  gateway/:${NC}"
copy_dir "${HERMES_HOME}/gateway" "${BACKUP_DIR}/gateway"

echo -e "${BLUE}  skills/:${NC}"
copy_dir "${HERMES_HOME}/skills" "${BACKUP_DIR}/skills"

echo -e "${BLUE}  memories/:${NC}"
copy_dir "${HERMES_HOME}/memories" "${BACKUP_DIR}/memories"

echo -e "${BLUE}  cron/:${NC}"
copy_dir "${HERMES_HOME}/cron" "${BACKUP_DIR}/cron"

echo -e "${BLUE}  hooks/:${NC}"
copy_dir "${HERMES_HOME}/hooks" "${BACKUP_DIR}/hooks"

echo -e "${BLUE}  pairing/:${NC}"
copy_dir "${HERMES_HOME}/pairing" "${BACKUP_DIR}/pairing"

echo -e "${BLUE}  migration/:${NC}"
copy_dir "${HERMES_HOME}/migration" "${BACKUP_DIR}/migration"

echo -e "${BLUE}  sandboxes/:${NC}"
copy_dir "${HERMES_HOME}/sandboxes" "${BACKUP_DIR}/sandboxes"

echo -e "${BLUE}  bin/:${NC}"
copy_dir "${HERMES_HOME}/bin" "${BACKUP_DIR}/bin"

echo -e "${BLUE}  cache/:${NC}"
copy_dir "${HERMES_HOME}/cache" "${BACKUP_DIR}/cache"

# === Step 3: .gitignore for safety ===
cat > "${BACKUP_DIR}/.gitignore" << 'GITIGNORE'
# Sensitive — never push
.env
auth.json
auth.lock

# Runtime / auto-generated
state.db
state.db-shm
state.db-wal
*.lock
*.pid
*.bak*
.tick.lock

# Default installation (already in NousResearch repo)
hermes-agent/

# Caches
audio_cache/
image_cache/

# Sessions & logs
sessions/
logs/

# Auto-generated manifests
.bundled_manifest
.curator_state
.usage.json
.skills_prompt_snapshot.json
models_dev_cache.json
ollama_cloud_models_cache.json

# OS files
.DS_Store
Thumbs.db
GITIGNORE

# === Step 4: Commit and push ===
echo -e "${YELLOW}→ Committing changes...${NC}"

cd "${BACKUP_DIR}"

# Check for changes
if git diff --quiet && git diff --cached --quiet && [ -z "$(git ls-files --others --exclude-standard)" ]; then
    echo -e "${GREEN}✓ No new changes to backup.${NC}"
    exit 0
fi

git add -A
git status --short | head -30
CHANGE_COUNT=$(git status --short | wc -l)
echo -e "${BLUE}  Total changes: ${CHANGE_COUNT} files${NC}"

git commit -m "Auto-backup: ${TIMESTAMP}

Custom Hermes Agent files — config, skills, memories, and user data."

echo -e "${YELLOW}→ Pushing to GitHub...${NC}"
git push origin "${BRANCH}" 2>&1

echo -e "${GREEN}✓ Backup complete! — ${TIMESTAMP}${NC}"
