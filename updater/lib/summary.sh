#!/bin/bash
# ───────────────────────────────────────────────────────────
# Hermes Updater — Commit analysis & summary generation
# ───────────────────────────────────────────────────────────

# Priority keyword patterns (case-insensitive grep patterns)
# Ordered by significance — first match wins for categorization

declare -A PRIORITY_LABELS
PRIORITY_LABELS=(
  ["breaking"]="⚠️ BREAKING"
  ["deprecat"]="⚠️ Deprecation"
  ["migration"]="⚠️ Migration"
  ["security"]="🔒 Security"
  ["CVE-"]="🔒 Security"

  ["telegram"]="💬 Telegram"
  ["memory"]="🧠 Memory"
  ["gateway"]="🌉 Gateway"
  ["mcp"]="🔧 MCP"
  ["kanban"]="📋 Kanban"

  ["openrouter"]="🔌 OpenRouter"
  ["anthropic"]="🔌 Anthropic"
  ["provider"]="🔌 Provider"
  ["model_provider"]="🔌 Provider"

  ["multi-agent"]="🤖 Multi-Agent"
  ["orchestrat"]="🤖 Orchestration"
  ["subagent"]="🤖 Subagent"
  ["delegate"]="🤖 Delegate"

  ["auth"]="🔐 Auth/Session"
  ["session"]="🔐 Auth/Session"
  ["credential"]="🔐 Auth/Session"
  ["token"]="🔐 Auth/Session"

  ["arch"]="🏗️ Architecture"
  ["refactor"]="🏗️ Refactor"
  ["restructur"]="🏗️ Restructure"
  ["redesign"]="🏗️ Redesign"
  ["rewrite"]="🏗️ Rewrite"
)

# Some commits may match multiple patterns; we assign the first hit.
# These patterns let us check structured subjects like "fix(telegram): ..."
_categorize_commit() {
  local message="$1"
  local lower_msg
  lower_msg=$(echo "$message" | tr '[:upper:]' '[:lower:]')

  for pattern in "breaking" "deprecat" "migration" "security" "CVE-" \
                 "telegram" "memory" "gateway" "mcp" "kanban" \
                 "openrouter" "anthropic" "provider" \
                 "multi-agent" "orchestrat" "subagent" "delegate" \
                 "auth" "session" "credential" "token" \
                 "arch" "refactor" "restructur" "redesign" "rewrite"; do
    if echo "$lower_msg" | grep -q "$pattern"; then
      echo "${PRIORITY_LABELS[$pattern]}"
      return
    fi
  done

  # Generic type-based categorization (structured commit messages)
  local type_prefix
  type_prefix=$(echo "$message" | grep -oP '^[a-z]+' 2>/dev/null)
  case "$type_prefix" in
    feat)     echo "✨ Feature" ;;
    fix)      echo "🔧 Fix" ;;
    docs)     echo "📝 Docs" ;;
    chore)    echo "🛠️ Chore" ;;
    test)     echo "🧪 Test" ;;
    perf)     echo "⚡ Performance" ;;
    ci)       echo "🔁 CI/CD" ;;
    style)    echo "🎨 Style" ;;
    *)        echo "📦 Other" ;;
  esac
}

# ── Check if a commit is "trivial" (can be skipped for SILENT mode) ──
_is_trivial() {
  local message="$1"
  local lower_msg
  lower_msg=$(echo "$message" | tr '[:upper:]' '[:lower:]')

  # Trivial types
  if echo "$lower_msg" | grep -qP '^(chore|docs|test|style|ci)(\(|:)' 2>/dev/null; then
    return 0
  fi

  # Keywords that always make a commit non-trivial
  for kw in "breaking" "telegram" "memory" "gateway" "mcp" "kanban" \
            "openrouter" "anthropic" "provider" "orchestrat" "subagent" \
            "auth" "session" "credential" "arch" "refactor" "security" "CVE-"; do
    if echo "$lower_msg" | grep -q "$kw"; then
      return 1
    fi
  done

  return 0  # default: trivial if no priority keyword found
}

# ── Analyze commits and return structured data ──
# Input: JSON array of commit objects (sha, message, author, date)
# Output: JSON with categorized counts + non-trivial count
analyze_commits() {
  local json="$1"
  local total
  total=$(echo "$json" | jq 'length' 2>/dev/null || echo 0)

  if [[ "$total" -eq 0 ]]; then
    echo '{"total":0,"important":0,"categories":{},"important_commits":[],"trivial_count":0}'
    return
  fi

  local important=0
  local trivial=0
  local -A categories
  local -a important_msgs=()

  while IFS=$'\t' read -r sha message; do
    local cat
    cat=$(_categorize_commit "$message")
    categories["$cat"]=$(( ${categories["$cat"]:-0} + 1 ))

    if _is_trivial "$message"; then
      ((trivial++))
    else
      ((important++))
      important_msgs+=("$message")
    fi
  done < <(echo "$json" | jq -r '.[] | [.sha, .message] | @tsv' 2>/dev/null)

  # Build category JSON
  local cat_json="{"
  local first=1
  for key in "${!categories[@]}"; do
    [[ $first -eq 1 ]] && first=0 || cat_json+=", "
    # Escape the key for JSON
    local escaped_key
    escaped_key=$(echo "$key" | jq -Rs '.' 2>/dev/null)
    cat_json+="${escaped_key}: ${categories[$key]}"
  done
  cat_json+="}"

  # Build important commits JSON array
  local important_json="["
  first=1
  for msg in "${important_msgs[@]}"; do
    [[ $first -eq 1 ]] && first=0 || important_json+=", "
    important_json+=$(echo "$msg" | jq -Rs '.' 2>/dev/null)
  done
  important_json+="]"

  echo "{\"total\":$total,\"important\":$important,\"categories\":$cat_json,\"important_commits\":$important_json,\"trivial_count\":$trivial}"
}

# ── Format the Telegram summary message ──
# Input: analysis JSON + behind count + date + commits JSON
# Output: formatted Telegram message (HTML)
format_summary() {
  local analysis="$1"
  local behind="$2"
  local date_str="$3"
  local commits_json="$4"

  local total
  total=$(echo "$analysis" | jq '.total' 2>/dev/null || echo 0)
  local important
  important=$(echo "$analysis" | jq '.important' 2>/dev/null || echo 0)

  # ── Header ──
  local msg="<b>📦 Hermes Agent — Daily Update</b>\n"
  msg+="📅 <b>${date_str}</b>\n\n"

  # ── Summary section ──
  msg+="<b>Summary:</b>\n"

  if [[ "$total" -eq 0 ]]; then
    msg+="• No new commits in the last 24h\n"
  elif [[ "$important" -eq 0 ]]; then
    msg+="• ${total} commits — all trivial (chores, docs, tests)\n"
  else
    # Show the categorized breakdown as a compact single line
    local categories_json
    categories_json=$(echo "$analysis" | jq '.categories' 2>/dev/null)
    local categories_sorted
    categories_sorted=$(echo "$categories_json" | jq -r 'to_entries | sort_by(-.value) | .[] | [.key, (.value | tostring)] | @tsv' 2>/dev/null)

    msg+="• <b>${important}</b> meaningful of <b>${total}</b> total commits\n"
    msg+="  "
    local first_cat=1
    while IFS=$'\t' read -r cat count; do
      [[ -z "$cat" ]] && continue
      [[ $first_cat -eq 1 ]] && first_cat=0 || msg+=" · "
      msg+="${cat} ${count}"
    done <<< "$categories_sorted"

    # Show notable commit subjects (top 5)
    msg+="\n<b>Notable changes:</b>\n"
    local notable_count=0
    while IFS=$'\t' read -r sha msg_text; do
      [[ -z "$sha" ]] && continue
      if [[ $notable_count -ge 5 ]]; then
        local remaining=$((important - 5))
        if [[ $remaining -gt 0 ]]; then
          msg+="… and <b>${remaining}</b> more important commits\n"
        fi
        break
      fi
      local short_sha="${sha:0:7}"
      local first_line
      first_line=$(echo "$msg_text" | head -1)
      # Escape HTML entities to prevent Telegram parse errors
      first_line=$(echo "$first_line" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g')
      msg+="<code>[${short_sha}]</code> ${first_line}\n"
      ((notable_count++))
    done < <(echo "$commits_json" | jq -r '
      sort_by(.date) | reverse | .[] |
      select(.message as $m |
        ($m | test("^(chore|docs|test|style|ci)[(:]"; "i")) | not
      ) |
      [.sha, .message] | @tsv
    ' 2>/dev/null)
  fi

  # ── Local status ──
  msg+="\n<b>Local Status:</b>\n"
  msg+="• Hermes is <b>${behind}</b> commits behind main\n"

  if [[ "$behind" -eq 0 ]]; then
    msg+="  ✅ Up to date!\n"
  else
    msg+="  Run \`cd ~/.hermes/hermes-agent && git pull\` to update\n"
  fi

  # ── Priority watchlist ──
  msg+="\n<b>Priority watchlist:</b>\n"

  local watch_items=(
    "💬 Telegram" "telegram"
    "🔌 Provider" "provider|openrouter|anthropic"
    "🧠 Memory" "memory"
    "🌉 Gateway" "gateway"
    "🔧 MCP" "mcp"
    "🤖 Multi-Agent" "multi-agent|orchestrat|subagent|delegate"
    "📋 Kanban" "kanban"
    "🔐 Auth/Session" "auth|session|credential|token"
  )

  local all_commits_text
  all_commits_text=$(echo "$commits_json" | jq -r '.[] | .message' 2>/dev/null)
  local lower_commits
  lower_commits=$(echo "$all_commits_text" | tr '[:upper:]' '[:lower:]')

  local watch_parts=""
  local i=0
  while [[ $i -lt ${#watch_items[@]} ]]; do
    local label="${watch_items[$i]}"
    local pattern="${watch_items[$((i+1))]}"
    local count
    count=$(echo "$lower_commits" | grep -cE "$pattern" 2>/dev/null || echo 0)
    if [[ $count -gt 0 ]]; then
      watch_parts+="  ${label} (${count}) · "
    else
      watch_parts+="  ${label} ✅ · "
    fi
    i=$((i + 2))
  done
  # Remove trailing separator
  watch_parts="${watch_parts% · }"
  msg+="$watch_parts\n"

  msg+="\n🕐 Generated at $(date '+%H:%M') UTC"
  echo -e "$msg"
}

# ── Determine if update is significant enough to alert ──
is_significant() {
  local analysis="$1"
  local behind="$2"
  local prev_behind="${LAST_SENT_BEHIND:-$behind}"

  local total
  total=$(echo "$analysis" | jq '.total' 2>/dev/null || echo 0)
  local important
  important=$(echo "$analysis" | jq '.important' 2>/dev/null || echo 0)

  # Significant if:
  # 1. There are non-trivial commits
  # 2. Behind count has changed
  # 3. Something actually happened

  if [[ "$total" -eq 0 ]] && [[ "$behind" == "$prev_behind" ]]; then
    return 1  # nothing new
  fi

  if [[ "$total" -eq 0 ]] && [[ "$behind" == "0" ]] && [[ "$prev_behind" == "0" ]]; then
    return 1  # still up to date with no new commits
  fi

  if [[ "$important" -gt 0 ]]; then
    return 0  # non-trivial changes
  fi

  if [[ "$behind" != "$prev_behind" ]]; then
    return 0  # behind count changed
  fi

  return 1  # nothing significant
}
