#!/bin/bash
# ───────────────────────────────────────────────────────────
# Hermes Updater — Telegram notification module
# ───────────────────────────────────────────────────────────

# ── Send message to Telegram ──
# Usage: telegram_send "message text"
# Message supports Telegram HTML parse mode.
telegram_send() {
  local text="$1"

  if [[ -z "$TELEGRAM_BOT_TOKEN" ]]; then
    log_error "TELEGRAM_BOT_TOKEN not set — cannot send Telegram message"
    return 1
  fi

  local url="https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage"

  log_info "Sending Telegram message (${#text} chars)"

  # Telegram has a 4096-char limit for sendMessage
  local msg_text="$text"
  if [[ ${#msg_text} -gt 4090 ]]; then
    log_warn "Message too long (${#msg_text} chars), truncating to 4090"
    # Truncate at a safe boundary (not in the middle of a HTML tag)
    local truncated="${msg_text:0:4070}"
    # Remove any unclosed HTML tag at the end
    truncated=$(echo "$truncated" | sed 's/<[^>]*$//')
    msg_text="${truncated}…\n\n<i>⚠️ Message truncated (${#text} total chars)</i>"
  fi

  local url="https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage"

  local response
  response=$(curl -sS --max-time "$CURL_TIMEOUT" -X POST "$url" \
    -d "chat_id=${TELEGRAM_CHAT_ID}" \
    -d "parse_mode=HTML" \
    -d "disable_web_page_preview=true" \
    ${TELEGRAM_THREAD_ID:+-d "message_thread_id=${TELEGRAM_THREAD_ID}"} \
    --data-urlencode "text=${msg_text}" \
    2>&1)
  local curl_exit=$?

  if [[ $curl_exit -ne 0 ]]; then
    log_error "Telegram API call failed (exit=$curl_exit): $(echo "$response" | head -c 200)"
    return 1
  fi

  local ok
  ok=$(echo "$response" | jq -r '.ok' 2>/dev/null)
  if [[ "$ok" != "true" ]]; then
    local desc
    desc=$(echo "$response" | jq -r '.description // "unknown error"' 2>/dev/null)
    log_error "Telegram API error: $desc"
    return 1
  fi

  log_info "Telegram message sent successfully"
  return 0
}

# ── Validate Telegram connectivity ──
# Used by test script to verify setup
telegram_test() {
  local url="https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/getMe"

  local response
  response=$(curl -sS --max-time "$CURL_TIMEOUT" "$url" 2>&1)
  local curl_exit=$?

  if [[ $curl_exit -ne 0 ]]; then
    echo "ERROR: Telegram API unreachable (exit=$curl_exit)"
    return 1
  fi

  local ok
  ok=$(echo "$response" | jq -r '.ok' 2>/dev/null)
  if [[ "$ok" != "true" ]]; then
    local desc
    desc=$(echo "$response" | jq -r '.description // "unknown"' 2>/dev/null)
    echo "ERROR: Telegram: $desc"
    return 1
  fi

  local bot_name
  bot_name=$(echo "$response" | jq -r '.result.username' 2>/dev/null)
  echo "OK: Telegram bot @${bot_name} is reachable"
  return 0
}
