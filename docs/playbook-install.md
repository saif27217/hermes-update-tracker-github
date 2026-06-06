# Install Playbook — Hermes Updater

This is the exact procedure used to install the updater on a fresh Hermes
instance. Follow these steps in order.

## Prerequisites

```bash
sudo apt update && sudo apt install -y curl jq git util-linux
# jq          → JSON parsing
# curl        → GitHub API + Telegram Bot API
# git         → fetch upstream
# util-linux  → flock (concurrent-run lock)
```

## 1. Clone this repo

```bash
git clone https://github.com/saif27217/hermes-update-tracker-github.git
cd hermes-update-tracker-github
```

## 2. Place the updater at ~/.hermes/updater

```bash
mkdir -p ~/.hermes/updater
cp -r updater/* ~/.hermes/updater/
chmod +x ~/.hermes/updater/hermes-updater.sh \
         ~/.hermes/updater/lib/*.sh \
         ~/.hermes/updater/tests/*.sh \
         ~/.hermes/updater/enhanced/*.sh
```

## 3. Configure

```bash
# 3a. Edit config.cfg — point HERMES_REPO at your local install
cp ~/.hermes/updater/config.cfg ~/.hermes/updater/config.cfg.bak  # backup
${EDITOR:-nano} ~/.hermes/updater/config.cfg

# 3b. Tokens — put TELEGRAM_BOT_TOKEN and TELEGRAM_HOME_CHANNEL in
#     ~/.hermes/.env (the updater auto-sources this file)
cat >> ~/.hermes/.env <<'EOF'
TELEGRAM_BOT_TOKEN=864815...IppU
TELEGRAM_HOME_CHANNEL=524753197
TELEGRAM_HOME_CHANNEL_THREAD_ID=15027
EOF
chmod 600 ~/.hermes/.env
```

## 4. Smoke-test

```bash
bash ~/.hermes/updater/tests/test_all.sh
# Expect: 20+ checks pass, 0 fail
```

## 5. Run once manually

```bash
cd ~/.hermes/updater && bash hermes-updater.sh
# Expect: Telegram message lands in your home channel
```

## 6. Schedule

### Option A — Hermes cron (recommended)

```bash
# Register a daily run at 03:00 UTC = 08:30 AM IST
# Use the Hermes built-in scheduler so output is auto-delivered to Telegram.
# The exact prompt is in docs/hermes-cron-prompt.txt
```

### Option B — System cron

```bash
crontab -e
# Add:
30 8 * * * cd /home/sak/.hermes/updater && bash hermes-updater.sh >> /home/sak/.hermes/updater/logs/cron.log 2>&1
```

## 7. Verify

```bash
# Next morning, check logs
tail -50 ~/.hermes/updater/logs/updater.log
tail -10 ~/.hermes/updater/logs/errors.log
# And check Telegram — you should have received the daily update.
```

## Rollback (if anything breaks)

```bash
# Delete state to force next-run alert
rm ~/.hermes/updater/state/last_run.state

# Or disable the cron
crontab -l | grep -v 'hermes-updater' | crontab -

# Restore previous config
mv ~/.hermes/updater/config.cfg.bak ~/.hermes/updater/config.cfg
```
