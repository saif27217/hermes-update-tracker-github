#!/bin/bash
# ───────────────────────────────────────────────────────────
# Hermes Updater — GitHub API functions
# ───────────────────────────────────────────────────────────

# ── Extract next page URL from curl's %header{link} output ──
_gh_next_page() {
  local link_header="$1"
  [[ -z "$link_header" ]] && return 1
  # Link header format: <https://...>; rel="next", <https://...>; rel="last"
  local next_url
  next_url=$(echo "$link_header" | tr ',' '\n' | grep 'rel="next"' | sed -n 's/.*<\([^>]*\)>.*/\1/p')
  if [[ -n "$next_url" ]]; then
    echo "$next_url"
    return 0
  fi
  return 1
}

# ── Fetch commits from GitHub API (last 24h) ──
# Returns JSON array. Handles full pagination via Link headers.
fetch_commits_since() {
  local since_iso="$1"
  local url="https://api.github.com/repos/${GITHUB_REPO}/commits?sha=${GITHUB_BRANCH}&since=${since_iso}&per_page=${PER_PAGE}"

  local all_data="[]"
  local page=1
  local link_header next_url

  while [[ -n "$url" ]]; do
    log_debug "Fetching GitHub commits page $page..."

    # Get body and link header in one call
    # -w %header{link} writes the Link header value after the body
    local body_and_link
    body_and_link=$(curl -sS --max-time "$CURL_TIMEOUT" \
      -w '\n__LINK_HEADER__%header{link}' \
      -H "Accept: application/vnd.github.v3+json" \
      -H "User-Agent: hermes-updater/1.0" \
      ${GITHUB_TOKEN:+-H "Authorization: token ${GITHUB_TOKEN}"} \
      "$url" 2>/dev/null)
    local curl_exit=$?

    if [[ $curl_exit -ne 0 ]]; then
      log_error "GitHub API call failed (exit=$curl_exit) on page $page"
      return 1
    fi

    # Split body from link header
    local body link_header
    body=$(echo "$body_and_link" | sed -n '/^__LINK_HEADER__/q;p')
    link_header=$(echo "$body_and_link" | sed -n '/^__LINK_HEADER__/,$ s/^__LINK_HEADER__//p')

    # Check for API error
    local api_error
    api_error=$(echo "$body" | jq -r '.message // empty' 2>/dev/null)
    if [[ -n "$api_error" ]] && [[ "$api_error" != "null" ]]; then
      log_error "GitHub API error: $api_error"
      return 1
    fi

    # Extract commits
    local page_data
    page_data=$(echo "$body" | jq -c '
      map({
        sha: .sha,
        message: .commit.message,
        author: (.commit.author.name // "unknown"),
        date: (.commit.author.date // ""),
        url: .html_url
      })
    ' 2>/dev/null)

    # Merge
    all_data=$(echo "$all_data" "$page_data" | jq -s 'add' 2>/dev/null)

    local commit_count
    commit_count=$(echo "$page_data" | jq 'length' 2>/dev/null || echo 0)
    log_debug "  Got $commit_count commits on page $page"

    # Next page: from Link header, but only if we got a full page
    next_url=""
    if [[ "$commit_count" -eq "$PER_PAGE" ]]; then
      next_url=$(_gh_next_page "$link_header")
    fi
    url="$next_url"
    ((page++))

    # Safety: max 50 pages
    if [[ $page -gt 50 ]]; then
      log_warn "Pagination exceeded 50 pages — breaking to avoid runaway fetch"
      break
    fi
  done

  log_debug "Total commits fetched: $(echo "$all_data" | jq 'length')"
  echo "$all_data"
}

# ── Get latest commits using git (fallback / verification) ──
# Returns: JSON array like GitHub API format
fetch_commits_git() {
  local since_iso="$1"
  cd "$HERMES_REPO" || return 1

  git log "origin/${GITHUB_BRANCH}" \
    --since="$since_iso" \
    --format='{"sha":"%H","message":"%s","author":"%an","date":"%aI","url":"https://github.com/'"${GITHUB_REPO}"'/commit/%H"}' \
    --reverse 2>/dev/null | jq -s '.' 2>/dev/null
}

# ── Compare local → upstream ──
# Returns: number of commits behind
count_commits_behind() {
  cd "$HERMES_REPO" 2>/dev/null || return 1
  git rev-list --count HEAD..origin/main 2>/dev/null || echo "0"
}

# ── Git fetch with retry ──
git_fetch_upstream() {
  cd "$HERMES_REPO" || return 1

  local depth_flag=""
  if [[ "$GIT_FETCH_DEPTH" -gt 0 ]]; then
    depth_flag="--depth $GIT_FETCH_DEPTH"
  fi

  log_info "Fetching upstream (origin main, depth=${GIT_FETCH_DEPTH})..."
  retry "$MAX_RETRIES" "$RETRY_DELAY" \
    git fetch origin main $depth_flag 2>&1 | tee -a "$LOG_FILE" | tail -3

  local fetch_exit=${PIPESTATUS[0]}
  if [[ $fetch_exit -ne 0 ]]; then
    log_error "git fetch failed after retries"
    return 1
  fi
  log_info "Git fetch succeeded"
  return 0
}

# ── Get latest commit SHA on origin/main ──
get_latest_sha() {
  cd "$HERMES_REPO" 2>/dev/null || return 1
  git rev-parse origin/main 2>/dev/null || echo ""
}

# ── Get local HEAD SHA ──
get_local_sha() {
  cd "$HERMES_REPO" 2>/dev/null || return 1
  git rev-parse HEAD 2>/dev/null || echo ""
}
