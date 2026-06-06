# Hermes Update Tracker

> Single source of truth for monitoring, updating, and recovering
> [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent)
> on a self-hosted install.

This repo bundles the entire update pipeline I run daily against my own
Hermes installation:

- **Bash updater** — fetches upstream commits, categorises them, and
  sends a Telegram alert only when something meaningful changed
- **Custom-files backup** — pushes 24 hand-edited files (custom model
  list, skills, memories, profiles) to a private GitHub repo before any
  update, so a bad pull is a one-command revert
- **Smoke tests** — 20+ checks that validate config, git, GitHub API,
  Telegram, and the analysis pipeline
- **Auto-update companion** — performs `git pull --ff-only` with an
  automatic rollback tag if smoke tests fail
- **AGENTS.md** — operational manual written for any AI agent (or human)
  that has to operate this stack end-to-end

If you self-host Hermes and want a low-ops, push-only-when-it-matters
upstream monitor, this is everything you need.

---

## Why this exists

Hermes moves fast (500+ commits/week during active periods). I need to
know:

1. Is there anything security-, telegram-, gateway-, or provider-related
   in the last 24h? → Telegram alert with the answer
2. When something interesting lands, can I pull safely without losing
   my custom model list and skills? → Yes, because the backup runs first
3. If a pull breaks things, can I roll back? → Yes, the update creates a
   `pre-update-<timestamp>` git tag automatically
4. Can I verify everything works without leaving my terminal? → Yes,
   `bash tests/test_all.sh` runs 20+ checks in under 30 seconds

---

## Quick start

```bash
# 1. Install OS deps (Debian / Raspberry Pi OS)
sudo apt update && sudo apt install -y curl jq git util-linux

# 2. Clone this repo
git clone https://github.com/saif27217/hermes-update-tracker-github.git
cd hermes-update-tracker-github

# 3. Place the updater at the standard path
mkdir -p ~/.hermes/updater
cp -r updater/* ~/.hermes/updater/
chmod +x ~/.hermes/updater/hermes-updater.sh \
         ~/.hermes/updater/lib/*.sh \
         ~/.hermes/updater/tests/*.sh \
         ~/.hermes/updater/enhanced/*.sh

# 4. Configure (see Configuration below)

# 5. Smoke-test
bash ~/.hermes/updater/tests/test_all.sh

# 6. Run once manually
cd ~/.hermes/updater && bash hermes-updater.sh
```

Full install walkthrough: [docs/playbook-install.md](docs/playbook-install.md)

---

## Architecture

```
hermes-update-tracker-github/
├── README.md                       ← you are here
├── AGENTS.md                       ← single source of truth for any agent
├── LICENSE
├── .gitignore
│
├── updater/                        ← daily monitor (bash, zero deps beyond curl/jq/git)
│   ├── hermes-updater.sh           ← main orchestrator
│   ├── config.cfg.template         ← copy to config.cfg, edit
│   ├── lib/
│   │   ├── utils.sh                ← logging, retry, locking, env loading
│   │   ├── github.sh               ← git fetch, GitHub API, pagination
│   │   ├── telegram.sh             ← Telegram sendMessage + test
│   │   └── summary.sh              ← analysis, categorisation, formatting
│   ├── tests/
│   │   ├── test_all.sh             ← 20+ smoke checks
│   │   └── quick_check.sh          ← connectivity-only
│   ├── enhanced/
│   │   └── auto-update.sh          ← safe-update companion (--ff-only + rollback)
│   ├── state/                      ← last-run state (gitignored, .example provided)
│   └── logs/                       ← updater.log, errors.log (gitignored)
│
├── scripts/
│   └── backup-hermes-2.0.sh        ← custom-files backup → private GitHub repo
│
├── docs/
│   ├── playbook-install.md         ← step-by-step install
│   └── hermes-cron-prompt.txt      ← cron registration prompt
│
└── examples/
    ├── sample-telegram-message.html ← what a Telegram alert looks like
    └── last_run.state.example       ← state-file format
```

### Update flow

```
[Daily Cron: 8:30 AM IST = 03:00 UTC]
         │
         ▼
  load_env()                ← sources ~/.hermes/.env for TELEGRAM_*
         │
         ▼
  acquire_lock()            ← flock on state/updater.lock
         │
         ▼
  validate_config()         ← tokens, git repo, jq, curl, flock
         │
         ▼
  git_fetch_upstream()      ← git fetch origin main --depth 200000
         │
         ▼
  count_commits_behind()    ← git rev-list --count HEAD..origin/main
         │
         ▼
  fetch_commits_since()     ← GitHub API with full pagination
         │                   (follows Link headers, max 50 pages safety)
         ▼
  analyze_commits()         ← categorise by priority keywords, detect trivial
         │
         ▼
  is_significant()          ← skip if nothing important changed → [SILENT]
         │
         ▼
  format_summary()          ← HTML-formatted Telegram message
         │
         ▼
  telegram_send()           ← POST to Telegram Bot API (retry ×3)
         │
         ▼
  write_state()             ← persist behind count + SHA
```

---

## Configuration

### `updater/config.cfg`

| Variable | Default | Purpose |
|---|---|---|
| `HERMES_REPO` | `/home/sak/.hermes/hermes-agent` | Local Hermes install path |
| `GITHUB_REPO` | `NousResearch/hermes-agent` | Upstream to monitor |
| `GITHUB_BRANCH` | `main` | Upstream branch |
| `GITHUB_TOKEN` | *(empty)* | Optional — 5000 req/hr with token, 60/hr without |
| `TELEGRAM_BOT_TOKEN` | *(from `.env`)* | Telegram bot token |
| `TELEGRAM_CHAT_ID` | `524753197` (Sak's home channel) | Target chat |
| `TELEGRAM_THREAD_ID` | *(empty)* | Optional forum-topic ID |
| `LOOKBACK_SECONDS` | `86400` | 24h commit window |
| `GIT_FETCH_DEPTH` | `200000` | ~2 years of upstream history |
| `MAX_RETRIES` | `3` | API / git retries |
| `RETRY_DELAY` | `5` | Seconds between retries |

### `~/.hermes/.env`

The updater auto-sources this file at startup:

```bash
TELEGRAM_BOT_TOKEN=864815...hmod 600 ~/.hermes/.env
```

The backup script (`scripts/backup-hermes-2.0.sh`) reads the same env for
its own configuration and target repo.

---

## Usage

### Daily monitor

```bash
cd ~/.hermes/updater && bash hermes-updater.sh
```

Output: a Telegram message in your home channel — but **only if**
something changed since the last run. The state file
(`state/last_run.state`) is what dedupes.

To force the next run to alert regardless of state:

```bash
rm ~/.hermes/updater/state/last_run.state
```

### Smoke tests

```bash
bash ~/.hermes/updater/tests/test_all.sh
# → 20+ checks, exits 0 on success, non-zero on any failure
```

Output looks like:

```
═══════════════════════════════════════
 Hermes Updater — Smoke Tests
═══════════════════════════════════════

── Config & Environment ──
  ✅ HERMES_REPO is set
  ✅ HERMES_REPO exists
  ✅ jq available
  ...
═══════════════════════════════════════
 Results: 22 passed, 0 failed
═══════════════════════════════════════
```

Add `--send-test` to send an actual Telegram message:

```bash
bash ~/.hermes/updater/tests/test_all.sh --send-test
```

### Custom-files backup (pre-update)

```bash
bash scripts/backup-hermes-2.0.sh
```

This pushes 24 hand-edited files (skills, model lists, config, memories)
to a private GitHub repo (`saif27217/hermes-2.0`) so a bad Hermes update
is recoverable. **Run this before any manual `hermes update`**.

### Safe auto-update (--ff-only + rollback)

```bash
# Dry-run first — checks safety
bash updater/enhanced/auto-update.sh

# Apply for real
bash updater/enhanced/auto-update.sh --apply
```

The companion:

1. Refuses to run if working tree is dirty
2. Tags current HEAD as `pre-update-<timestamp>`
3. `git pull --ff-only origin main`
4. Runs smoke tests
5. On failure: `git reset --hard pre-update-<timestamp>` and exit 1

### One-shot manual update (Hermes built-in)

The official `hermes update --backup -y` command does its own
stash/restore cycle and is the path of least resistance for routine
updates. See [docs/hermes-cron-prompt.txt](docs/hermes-cron-prompt.txt)
for the daily monitor's cron registration prompt.

---

## Commit categorisation

| Pattern | Category |
|---|---|
| `breaking`, `deprecat`, `migration` | ⚠️ BREAKING / Deprecation / Migration |
| `security`, `CVE-` | 🔒 Security |
| `telegram` | 💬 Telegram |
| `memory` | 🧠 Memory |
| `gateway` | 🌉 Gateway |
| `mcp` | 🔧 MCP |
| `kanban` | 📋 Kanban |
| `openrouter`, `anthropic`, `provider` | 🔌 Provider |
| `multi-agent`, `orchestrat`, `subagent`, `delegate` | 🤖 Multi-Agent |
| `auth`, `session`, `credential`, `token` | 🔐 Auth/Session |
| `arch`, `refactor`, `restructur`, `redesign`, `rewrite` | 🏗️ Architecture / Refactor |
| `feat(...):` | ✨ Feature |
| `fix(...):` | 🔧 Fix |
| `docs(...):` | 📝 Docs |
| `chore(...):`, `test(...):`, `style(...):`, `ci(...):` | 🛠️ Trivial (skipped) |
| Anything else | 📦 Other |

A commit is **non-trivial** (warrants an alert) if it matches any
priority keyword above. Pure `chore` / `docs` / `test` / `style` / `ci`
commits are silenced.

---

## Telegram message format

```
📦 Hermes Agent — Daily Update
📅 June 06, 2026

Summary:
• 50 meaningful of 80 total commits
  🔧 Fix 18 · 💬 Telegram 6 · 🌉 Gateway 5 · 🏗️ Refactor 4 · ✨ Feature 3 ...

Notable changes:
[b91aade1] feat(dashboard): strip session token from subprocess env
[947e21b3] fix(gateway): log silent file-delivery drops
[6bf55a47] Add CLI Telegram QR onboarding
... and N more important commits

Local Status:
• Hermes is 38 commits behind main
  Run `cd ~/.hermes/hermes-agent && git pull` to update

Priority watchlist:
  💬 Telegram (6) ·  🔌 Provider (3) ·  🧠 Memory ✅ ·  🌉 Gateway (5) ...

🕐 Generated at 03:05 UTC
```

A live example lives in [examples/sample-telegram-message.html](examples/sample-telegram-message.html).

---

## Alert dedup

`state/last_run.state` tracks:

```bash
LAST_SENT_BEHIND="38"      # how many commits behind we were when we last sent
LAST_SENT_DATE="2026-06-06"
LAST_SENT_SHA="15068744..." # upstream HEAD when we last sent
```

The next run is silenced if:

- behind count is unchanged AND
- no new important commits

You can safely delete the file to force the next run to alert.

---

## Error handling

| Failure | Behaviour |
|---|---|
| GitHub API 403 (rate limit) | Add `GITHUB_TOKEN` to `config.cfg` (60/hr → 5000/hr) |
| GitHub API timeout | Retry 3×, 5s apart, then fall back to `git log` |
| `git fetch` failure | Retry 3×, 5s apart, then abort the run |
| Telegram send failure | Retry 3×, 5s apart, log to `errors.log` |
| Concurrent run | `flock` exits 0 — no crash, no duplicate |
| Trivial-only commits | Log `[SILENT]`, no Telegram message |
| Long message (>4090 chars) | Truncate at safe HTML boundary, log warning |

All errors land in `logs/errors.log`; full trace in `logs/updater.log`.

---

## Operational notes

### Race condition during long `hermes update`

`hermes update --backup` can take 5+ minutes (npm build). During that
window, upstream may advance. After an interrupted update:

```bash
cd ~/.hermes/hermes-agent
git log HEAD..origin/main | wc -l    # is it > 0?
git pull --ff-only                   # if so, catch up
```

This is what the auto-update companion handles automatically.

### Working tree dirt

If your local checkout has uncommitted changes (custom models, skill
edits), `git pull --ff-only` will refuse. Commit or stash first. The
`hermes update` command stashes automatically; the manual path needs
you to do it yourself.

### Slack / lazy-import warnings (cosmetic)

After an update you may see warnings like
`tool.dashboard: lazy import failed`. These are cosmetic — install
reported success, the modules just need a Python restart to import
properly. They don't affect Telegram, terminal, or core agent.

---

## Troubleshooting

| Problem | Check |
|---|---|
| Telegram not sending | `TELEGRAM_BOT_TOKEN` in `~/.hermes/.env`; `bash tests/test_all.sh` for full diagnostic |
| GitHub API 403 | Hit rate limit; add `GITHUB_TOKEN` |
| `git fetch` slow | First fetch is deep (200k). Subsequent are incremental. |
| Duplicate alerts | `rm state/last_run.state` to reset |
| Script hangs | Check `state/updater.lock`; delete if stuck |
| `flock: command not found` | `sudo apt install -y util-linux` |
| `jq: command not found` | `sudo apt install -y jq` |
| Custom models lost after update | Re-run `scripts/backup-hermes-2.0.sh`; restore from `saif27217/hermes-2.0` |

---

## Files in this repo

| Path | Lines | Purpose |
|---|---|---|
| `updater/hermes-updater.sh` | 159 | Daily orchestrator |
| `updater/lib/utils.sh` | 140 | Logging, retry, lock, env |
| `updater/lib/github.sh` | 151 | Git fetch, GitHub API, pagination |
| `updater/lib/telegram.sh` | 89 | Telegram send + test |
| `updater/lib/summary.sh` | 311 | Analysis, categorisation, format |
| `updater/tests/test_all.sh` | 166 | 20+ smoke checks |
| `updater/tests/quick_check.sh` | 22 | Connectivity-only |
| `updater/enhanced/auto-update.sh` | 87 | Safe-update companion |
| `scripts/backup-hermes-2.0.sh` | ~180 | Custom-files backup |
| `AGENTS.md` | — | Operational manual for any agent |

Total: ~1,500 lines of bash. Zero Python. Runs on a Raspberry Pi.

---

## See also

- [AGENTS.md](AGENTS.md) — **read this if you are an agent**
- [docs/playbook-install.md](docs/playbook-install.md) — full install walkthrough
- [docs/hermes-cron-prompt.txt](docs/hermes-cron-prompt.txt) — cron registration
- [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent) — the upstream
- `saif27217/hermes-2.0` — private mirror of my custom Hermes config
