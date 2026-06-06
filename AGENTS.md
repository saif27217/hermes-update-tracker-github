# AGENTS.md

> **You are an agent — human, AI, or hybrid — operating the Hermes update
> pipeline. Read this file end-to-end before touching anything.**
>
> It is the **single source of truth** for:
>
> - what this repo is and what it owns
> - the user's install layout (do not assume defaults)
> - the canonical flow of every operation this repo supports
> - the order of operations, and which ones are mandatory
> - known pitfalls, race conditions, and recovery paths
> - what success looks like for each operation
>
> If you read this and a task still feels ambiguous, **stop and ask**
> before writing or running anything. The pipeline is small, but the
> consequences of getting it wrong (lost custom model list, broken
> Telegram, corrupted Hermes checkout) are not recoverable by
> re-running.

---

## 1. Mission

Monitor [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent)
for upstream activity, alert the user on Telegram when something
material changes, and provide a safe, recoverable path to apply those
updates — **without losing the user's hand-edited customisations**.

Three guarantees this repo must always keep:

1. **Custom files survive any update.** Skills, model lists, memories,
   config — preserved via a separate backup repo + the built-in
   `hermes update --backup` stash/restore cycle.
2. **Updates are reversible.** Every meaningful update creates a
   pre-update git tag (`pre-update-<timestamp>`) before pulling.
3. **The user only hears from us when it matters.** A silent run is a
   success, not a failure.

---

## 2. The user's environment (do not assume defaults blindly)

| Thing | Value | Where it lives |
|---|---|---|
| Hermes install path | `/home/sak/.hermes/hermes-agent` | `updater/config.cfg` → `HERMES_REPO` |
| Upstream to monitor | `NousResearch/hermes-agent` (main) | `updater/config.cfg` |
| Updater path | `~/.hermes/updater/` | standard |
| Telegram bot token | env var `TELEGRAM_BOT_TOKEN` | `~/.hermes/.env` (mode 600) |
| Telegram home channel | `524753197` | `~/.hermes/.env` → `TELEGRAM_HOME_CHANNEL` |
| Backup target repo | `saif27217/hermes-2.0` (private) | `scripts/backup-hermes-2.0.sh` |
| Cron schedule | 30 8 * * *  (08:30 IST = 03:00 UTC) | `docs/hermes-cron-prompt.txt` |
| OS | Debian 13 (Trixie), also tested on Raspberry Pi OS | `uname -a` |
| User account | `sak` (uid 1000) | `/etc/passwd` |
| Working directory | `/home/sak` | `$HOME` |
| Python | 3.11.14 native venv | `~/.hermes/hermes-agent/.venv/` |

If any of these are different on the box you are working on, **verify
first, ask second**.

---

## 3. Repository layout — what owns what

```
hermes-update-tracker-github/
├── README.md                       Human-facing overview, install, troubleshooting
├── AGENTS.md                       THIS FILE — single source of truth for agents
├── LICENSE                         MIT
├── .gitignore                      Ignores runtime state, logs, local config
│
├── updater/                        THE daily monitor (bash, zero heavy deps)
│   ├── hermes-updater.sh           ← main entry point; sourced by all tests
│   ├── config.cfg.template         ← copy to config.cfg, edit values
│   ├── lib/                        ← sourced by hermes-updater.sh in this order:
│   │   ├── utils.sh                  1. logging, retry, lock, env loading
│   │   ├── github.sh                 2. git fetch + GitHub API + pagination
│   │   ├── telegram.sh               3. Telegram sendMessage + bot test
│   │   └── summary.sh                4. analysis, categorisation, format
│   ├── tests/
│   │   ├── test_all.sh             ← 20+ smoke checks; runs in <30s
│   │   └── quick_check.sh          ← connectivity-only (GitHub + Telegram)
│   ├── enhanced/
│   │   └── auto-update.sh          ← safe-update companion (--ff-only + rollback)
│   ├── state/                      runtime — gitignored
│   │   ├── last_run.state          tracks behind count + SHA for dedup
│   │   └── updater.lock            flock lock — delete if stuck
│   └── logs/                       runtime — gitignored
│       ├── updater.log             full run log (rotated manually)
│       └── errors.log              errors only (subset of updater.log)
│
├── scripts/
│   └── backup-hermes-2.0.sh        Pre-update backup of 24 custom files
│
├── docs/
│   ├── playbook-install.md         Step-by-step install (human-oriented)
│   └── hermes-cron-prompt.txt      Cron registration prompt for Hermes scheduler
│
└── examples/
    ├── sample-telegram-message.html  Live example of a Telegram alert
    └── last_run.state.example        Format of the state file
```

**Rule: anything under `updater/state/` and `updater/logs/` is runtime.
Never commit it. The `.gitignore` already excludes it.**

---

## 4. Operations — the canonical playbook

Each operation below is a discrete task. Follow the steps in order.
**Do not skip the verification step.** It is what tells you whether
you succeeded.

### 4.1 First-time install on a fresh machine

**When:** the user is setting up monitoring for the first time, or on a
new VPS.

**Inputs you need from the user (or .env):**

- `TELEGRAM_BOT_TOKEN` (required)
- `TELEGRAM_HOME_CHANNEL` numeric chat ID (default: `524753197` for Sak)
- The path to their local Hermes install (default: `/home/sak/.hermes/hermes-agent`)

**Steps:**

1. Verify OS deps:
   ```bash
   command -v curl jq git flock
   ```
   If any are missing: `sudo apt update && sudo apt install -y curl jq git util-linux`

2. Clone this repo to a working directory:
   ```bash
   git clone https://github.com/saif27217/hermes-update-tracker-github.git
   cd hermes-update-tracker-github
   ```

3. Place the updater at the standard path:
   ```bash
   mkdir -p ~/.hermes/updater
   cp -r updater/* ~/.hermes/updater/
   chmod +x ~/.hermes/updater/hermes-updater.sh \
            ~/.hermes/updater/lib/*.sh \
            ~/.hermes/updater/tests/*.sh \
            ~/.hermes/updater/enhanced/*.sh
   ```

4. Configure (do not edit `config.cfg.template` — copy it):
   ```bash
   cp updater/config.cfg.template ~/.hermes/updater/config.cfg
   ${EDITOR:-nano} ~/.hermes/updater/config.cfg
   # Edit HERMES_REPO, GITHUB_TOKEN (if you have one), leave TELEGRAM_* alone
   # (they come from ~/.hermes/.env)
   ```

5. Ensure `~/.hermes/.env` exists and has the Telegram token:
   ```bash
   touch ~/.hermes/.env
   chmod 600 ~/.hermes/.env
   # Add: TELEGRAM_BOT_TOKEN=...
   # Add: TELEGRAM_HOME_CHANNEL=...
   ```

6. Smoke-test:
   ```bash
   bash ~/.hermes/updater/tests/test_all.sh
   ```
   **Success:** `Results: 22 passed, 0 failed` (exact count may grow over time)
   **Failure modes:**
   - `TELEGRAM_BOT_TOKEN set: FAIL` → check `~/.hermes/.env`
   - `HERMES_REPO exists: FAIL` → install Hermes first, or fix the path
   - `jq available: FAIL` → `sudo apt install -y jq`

7. Manual run:
   ```bash
   cd ~/.hermes/updater && bash hermes-updater.sh
   ```
   **Success:** Telegram message arrives in the home channel within ~10s
   **Failure modes:**
   - No Telegram message + `errors.log` says `TELEGRAM API error: chat not found` → wrong chat ID
   - `git fetch failed after retries` → check network / GitHub status
   - `[SILENT] Nothing significant` → this is a valid success, just means nothing changed

8. Schedule the daily cron. Two options:
   - **Hermes built-in cron** (preferred — output auto-delivered to Telegram):
     see [docs/hermes-cron-prompt.txt](docs/hermes-cron-prompt.txt)
   - **System cron:**
     ```cron
     30 8 * * * cd /home/sak/.hermes/updater && bash hermes-updater.sh >> /home/sak/.hermes/updater/logs/cron.log 2>&1
     ```

**Verification:**

- Wait 24h, then check `~/.hermes/updater/logs/updater.log` — it should
  show exactly one INFO block ending with `Run completed in <N>s`
- The user's Telegram should have received the daily update at ~08:30 IST

---

### 4.2 Daily monitor run (cron, automated)

**When:** the cron job fires at 30 8 * * *.

**Steps (handled by `hermes-updater.sh` itself, listed for understanding):**

1. Source `config.cfg` and `lib/utils.sh`
2. `load_env()` — sources `~/.hermes/.env` if present
3. Source `lib/{github,telegram,summary}.sh`
4. `acquire_lock()` — `flock` on `state/updater.lock`; exits 0 if held
5. `validate_config()` — checks tokens, jq, curl, git repo
6. `git_fetch_upstream()` — `git fetch origin main --depth 200000` with retry
7. `count_commits_behind()` — `git rev-list --count HEAD..origin/main`
8. `fetch_commits_since()` — GitHub API with full pagination (max 50 pages)
9. `analyze_commits()` — categorise, mark trivial vs important
10. `is_significant()` — true if (important > 0) OR (behind count changed)
11. If silent: log `[SILENT] Nothing significant` and exit 0
12. If significant: `format_summary()` → `telegram_send()` (retry 3×) → `write_state()`

**Verification (manual):**

```bash
tail -30 ~/.hermes/updater/logs/updater.log
tail -5 ~/.hermes/updater/logs/errors.log
cat ~/.hermes/updater/state/last_run.state
```

---

### 4.3 Apply an update (manual, one-shot)

**When:** the user has seen the daily alert and decided "yes, I want to
update now."

**Mandatory order — do not skip step 1:**

1. **Backup custom files first** (NOT optional — this is what protects
   against losing the custom model list and skills):
   ```bash
   bash scripts/backup-hermes-2.0.sh
   ```
   **Verify:** script prints `✅ Backup complete` and exits 0. The
   target repo `saif27217/hermes-2.0` should show a new commit on main.

2. Run the built-in updater with auto-rollback:
   ```bash
   cd ~/.hermes/hermes-agent
   hermes update --backup -y
   ```
   The `--backup` flag stashes any local changes, pulls, then restores.
   The `-y` skips the "are you sure" prompt.

3. Verify state:
   ```bash
   cd ~/.hermes/hermes-agent
   git status           # should be clean
   git log --oneline -5 # HEAD should be at or near origin/main
   git stash list       # should be empty (changes were restored)
   ```
   **Race condition check:**
   ```bash
   git log HEAD..origin/main | wc -l
   ```
   If this returns > 0, upstream advanced during the npm build phase.
   Catch up:
   ```bash
   git pull --ff-only
   ```
   **Do this** — the auto-update companion (`enhanced/auto-update.sh`)
   does it for you, but the manual `hermes update` path does not.

4. If something broke:
   ```bash
   cd ~/.hermes/hermes-agent
   git reset --hard <SHA-from-pre-update-tag>
   # Or, if you used enhanced/auto-update.sh --apply, use the tag it created:
   git reset --hard pre-update-<timestamp-shown-in-output>
   ```
   Then restore custom files from the backup repo:
   ```bash
   cd /tmp/hermes-2.0-restore   # or wherever you cloned saif27217/hermes-2.0
   # copy back the 24 files manually based on git log
   ```

**Verification:**

- `git status` is clean
- `git log HEAD..origin/main | wc -l` returns 0 (or 0-3 for commits
  that landed during the build)
- Telegram bot responds to a test message (sanity check that the install is alive)
- Custom model list is intact:
  ```bash
  grep -c "Qwen\|DeepSeek\|Hermes" ~/.hermes/hermes-agent/hermes_cli/models.py
  # should be > 0 (i.e. your custom models are still there)
  ```

---

### 4.4 Apply an update (companion, with rollback safety)

**When:** the user wants to update but prefers the companion's
auto-rollback to the built-in `hermes update`.

**Steps:**

1. Backup first (same as 4.3 step 1):
   ```bash
   bash scripts/backup-hermes-2.0.sh
   ```

2. Dry-run the companion:
   ```bash
   bash updater/enhanced/auto-update.sh
   ```
   **Verify:** output shows `Working tree is clean`, a rollback tag was
   created, and the behind count is correct.

3. Apply for real:
   ```bash
   bash updater/enhanced/auto-update.sh --apply
   ```

4. Verify the same way as 4.3 step 3.

**When to prefer this over `hermes update`:**

- You want a hard pre-update git tag (not just a stash) for one-command rollback
- You want smoke tests to gate the pull — companion runs `tests/test_all.sh`
  after pulling and resets on failure
- You are doing it from a non-Hermes shell (CI, system cron)

---

### 4.5 Debug the daily monitor

**When:** the user reports "I didn't get the Telegram update today" or
"the script is failing."

**Steps:**

1. Check the lock:
   ```bash
   ls -la ~/.hermes/updater/state/updater.lock
   # If a lock file is sitting there with no active process, delete it.
   ```

2. Check the logs:
   ```bash
   tail -50 ~/.hermes/updater/logs/updater.log
   tail -20 ~/.hermes/updater/logs/errors.log
   ```

3. Run the smoke tests:
   ```bash
   bash ~/.hermes/updater/tests/test_all.sh
   ```
   Any failure points at the broken layer:
   - Config & Environment: token / path / dep missing
   - Git / Repo: network or repo issue
   - GitHub API: rate limit or auth
   - Commit Analysis: jq pipeline broken
   - Telegram: bot / chat ID wrong

4. Run the quick connectivity check:
   ```bash
   bash ~/.hermes/updater/tests/quick_check.sh
   ```

5. Run a forced manual send (this overrides the silent-mode dedup):
   ```bash
   rm ~/.hermes/updater/state/last_run.state
   cd ~/.hermes/updater && bash hermes-updater.sh
   ```

6. If all of the above pass, run with `bash -x` for full trace:
   ```bash
   bash -x ~/.hermes/updater/hermes-updater.sh
   ```

**Verification:**

- Smoke tests: 22+/0
- Manual run: Telegram message arrives
- No entries in `errors.log` other than "Message too long" warnings
  (those are expected during heavy upstream days)

---

### 4.6 Restore from backup (catastrophic recovery)

**When:** the local install is so broken that no git operation works
and you need a clean slate.

**Steps:**

1. Clone the backup repo:
   ```bash
   git clone https://github.com/saif27217/hermes-2.0.git /tmp/hermes-2.0-restore
   cd /tmp/hermes-2.0-restore
   git log --oneline -20    # see the 24 saved files
   ```

2. Identify which commit corresponds to the state you want:
   ```bash
   git log -p -- hermes_cli/models.py | head -100
   ```

3. Wipe and reinstall Hermes from upstream (use the latest tag):
   ```bash
   cd ~/.hermes
   rm -rf hermes-agent
   git clone https://github.com/NousResearch/hermes-agent.git
   cd hermes-agent
   git checkout <known-good-tag-or-sha>
   # Run upstream's setup
   bash setup-hermes.sh
   ```

4. Restore the 24 custom files from the backup repo:
   ```bash
   # For each file in /tmp/hermes-2.0-restore/, copy to the right path:
   cp hermes_cli/models.py ~/.hermes/hermes-agent/hermes_cli/models.py
   cp hermes_cli/setup.py ~/.hermes/hermes-agent/hermes_cli/setup.py
   # ... etc. The backup repo's README lists all 24.
   ```

5. Reinstall Python deps if needed (the backup repo does not store
   `.venv/`):
   ```bash
   cd ~/.hermes/hermes-agent
   uv sync    # or whatever the current install method is
   ```

6. Verify:
   ```bash
   cd ~/.hermes/hermes-agent
   git status
   # The 24 restored files should appear as "modified" relative to upstream
   git diff --stat | tail -1
   ```

**Verification:**

- Telegram bot responds
- Custom model list is loaded:
  `grep -c "Qwen\|DeepSeek\|Hermes" hermes_cli/models.py` → > 0
- All custom skills are present in `~/.hermes/skills/`

---

## 5. Decision matrix — what to use when

| User says | You do |
|---|---|
| "Set this up for the first time" | §4.1 |
| "Update Hermes" (and Telegram alert is in) | §4.3 — always backup first |
| "Update Hermes but make it safe" | §4.4 — companion with --apply |
| "Daily monitor didn't fire today" | §4.5 — debug |
| "Hermes is broken, fix it" | §4.6 — restore from backup |
| "Add a new category to the categoriser" | Edit `updater/lib/summary.sh` → `PRIORITY_LABELS` |
| "Add a new check to smoke tests" | Edit `updater/tests/test_all.sh` → add a `check "..."` line |
| "Move the cron to weekly" | Change `LOOKBACK_SECONDS=604800` in `config.cfg` and update cron to `0 8 * * 1` |
| "Add a new channel for alerts" | Add `TELEGRAM_SECONDARY_CHAT_ID` to `config.cfg`, extend `telegram.sh` |
| "This is on a fresh box" | §4.1 from scratch |

---

## 6. Known pitfalls — read these BEFORE you do anything

### 6.1 Race condition during long `hermes update`

`hermes update --backup` can take 5+ minutes (the npm build is slow).
During that window, upstream may advance 30+ commits.

**Symptom:** you run `hermes update`, it appears to finish, but
`git log HEAD..origin/main | wc -l` returns 30+.

**Fix:**
```bash
cd ~/.hermes/hermes-agent
git pull --ff-only
```

The companion (`enhanced/auto-update.sh --apply`) handles this
implicitly by rechecking behind-count after the pull.

### 6.2 Working tree dirt breaks `git pull --ff-only`

If you have uncommitted changes in `~/.hermes/hermes-agent/`
(custom model edits, skill experiments), `git pull --ff-only` will
refuse with `fatal: Not possible to fast-forward, aborting`.

**Fix:** `git stash` first, then `git pull`, then `git stash pop`.
Or use the built-in `hermes update --backup` which does this for you.

### 6.3 Slack / lazy-import warnings are cosmetic

After an update you may see warnings like
`tool.dashboard: lazy import failed`. These are non-blocking — install
reported success, the modules just need a Python restart to import
properly. They do not affect Telegram, terminal, or core agent. Do not
spend cycles chasing them.

### 6.4 GitHub API rate limit (60 req/hr unauthed)

If you see `GitHub API error: API rate limit exceeded`, either:

- Wait an hour, or
- Add `GITHUB_TOKEN=<your-pat>` to `~/.hermes/updater/config.cfg`
  (5000 req/hr with a personal access token — no scopes needed for
  public repos)

### 6.5 Truncation at 4090 chars

Telegram's `sendMessage` cap is 4096 chars. The updater truncates at
4090 to leave a safety margin. On heavy upstream days you'll see
`Message too long (XXX chars), truncating to 4090` in `errors.log`.
This is expected. The summary is designed to fit in the cap; the
truncation is a fallback for surprise upstream bursts.

### 6.6 The updater is **not** a security auditor

The categoriser uses keyword grep on commit messages. A commit that
fixes a security issue but doesn't include the word "security" or a
CVE ID will be classified as a regular fix. If the user needs true
CVE monitoring, point them at GitHub's Dependabot / security advisories
for the upstream repo.

### 6.7 Configuration drift between this repo and the install

This repo's `updater/config.cfg.template` is the source of truth for
**structure**, but the live `~/.hermes/updater/config.cfg` is the
operational one. They will drift over time. The `playbook-install.md`
shows the canonical install path. If you ever need to push a config
change, update the template in this repo, then propagate manually
(there is no auto-sync — and shouldn't be, to avoid surprising the
user).

### 6.8 The backup script is a one-way push

`scripts/backup-hermes-2.0.sh` is `git add . && git commit && git push`
to `saif27217/hermes-2.0`. It does **not** pull. If two machines run
it concurrently, the second one will fail. Run it on one machine at a
time.

---

## 7. What success looks like

| Operation | Success signal |
|---|---|
| First-time install | `test_all.sh` → 22+/0; manual run → Telegram message in <10s |
| Daily monitor | `updater.log` ends with `Run completed in <N>s`; user's Telegram has the alert |
| Manual update | `git status` clean; `git log HEAD..origin/main` is 0–3 commits; custom models still in `models.py` |
| Companion update | New HEAD reported, smoke tests ran, no rollback triggered |
| Debug | Smoke tests pass, manual run sends a Telegram, no entries in `errors.log` |
| Restore from backup | Telegram bot responds, custom model list intact, all skills present |

---

## 8. Escalation

If you hit a failure mode that isn't covered here:

1. Read the relevant log (`updater.log` or `errors.log`)
2. Run the smoke tests — they catch 90% of issues
3. If still stuck, read the upstream Hermes docs:
   https://hermes-agent.nousresearch.com/docs
4. If you suspect a real bug in the updater, file an issue on this
   repo with the log attached (sanitise any tokens first)

**Do not** invent workarounds that involve editing the live
`~/.hermes/updater/config.cfg` in ways not covered by the template.
Push the change to this repo first, then propagate.

---

## 9. Quick reference — commands

```bash
# Run the daily monitor manually
cd ~/.hermes/updater && bash hermes-updater.sh

# Run smoke tests
bash ~/.hermes/updater/tests/test_all.sh

# Run smoke tests + send a test Telegram
bash ~/.hermes/updater/tests/test_all.sh --send-test

# Force next run to alert (skip silent mode)
rm ~/.hermes/updater/state/last_run.state

# Backup custom files
bash scripts/backup-hermes-2.0.sh

# Safe auto-update (dry-run)
bash updater/enhanced/auto-update.sh

# Safe auto-update (apply)
bash updater/enhanced/auto-update.sh --apply

# One-shot built-in update
cd ~/.hermes/hermes-agent && hermes update --backup -y

# Catch up after a race
cd ~/.hermes/hermes-agent && git pull --ff-only

# Rollback to a specific pre-update tag
cd ~/.hermes/hermes-agent && git reset --hard pre-update-<timestamp>

# Tail logs
tail -50 ~/.hermes/updater/logs/updater.log
tail -10 ~/.hermes/updater/logs/errors.log

# Delete a stuck lock
rm ~/.hermes/updater/state/updater.lock
```

---

**End of AGENTS.md.** If you have read this end-to-end, you are ready to
operate the pipeline. The README is the human overview; this file is
the agent operating manual. They are not the same.
