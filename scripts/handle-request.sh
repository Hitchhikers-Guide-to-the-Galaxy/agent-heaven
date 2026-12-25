#!/usr/bin/env bash
# Handles one mailbox request: checks it against fixed rules, creates the
# repository if it passes, and replies on the issue.
#
# MODE=direct  read a structured request (a ```json block) from ISSUE_BODY.
#              If there is none, set the output needs_claude=true and stop.
# MODE=claude  use REQUEST_JSON, which Claude extracted from a free-text issue.
#
# Environment:
#   MAILBOX_REPO          owner/name of the mailbox repository
#   ISSUE_NUMBER          the request issue
#   SENDER                GitHub login that opened the issue
#   ALLOWED_OWNERS        comma-separated accounts repositories may be created in
#   GH_TOKEN              token for reading and commenting on the mailbox
#   CREATOR_TOKEN         token allowed to create repositories
#   MAILBOX_ENABLED       "false" switches the mailbox off (default: on)
#   MAX_CREATES_PER_HOUR  cap on repositories created per hour (default: 3)
#   RUN_URL               link to this workflow run (optional)
set -euo pipefail

: "${MAILBOX_REPO:?}" "${ISSUE_NUMBER:?}" "${SENDER:?}" "${ALLOWED_OWNERS:?}"
MODE="${MODE:-direct}"
ISSUE_BODY="${ISSUE_BODY:-}"
REQUEST_JSON="${REQUEST_JSON:-}"
CREATOR_TOKEN="${CREATOR_TOKEN:-}"
MAILBOX_ENABLED="${MAILBOX_ENABLED:-true}"
MAX_CREATES_PER_HOUR="${MAX_CREATES_PER_HOUR:-3}"
RUN_URL="${RUN_URL:-}"
GITHUB_OUTPUT="${GITHUB_OUTPUT:-/dev/null}"

request_id=""
from=""
handled_by="script"
[ "$MODE" = "claude" ] && handled_by="claude"

lower() { tr '[:upper:]' '[:lower:]'; }
clean() { tr -d '\000-\037' | cut -c1-"$1"; }

# reply STATUS ERROR_CODE TEXT [EXTRA_JSON]
# Comments on the issue: one line for people, one JSON block for the agent.
reply() {
  local status="$1" code="$2" text="$3" extra="${4:-{\}}"
  local payload body
  payload=$(jq -n --arg status "$status" --arg code "$code" --arg message "$text" \
    --arg request_id "$request_id" --arg from "$from" --arg sender "$SENDER" \
    --arg handled_by "$handled_by" --arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson issue "$ISSUE_NUMBER" --argjson extra "$extra" \
    '({protocol: "agent-mailbox/1", status: $status, error_code: $code,
       request_issue: $issue, request_id: $request_id, from: $from,
       sender: $sender, handled_by: $handled_by, timestamp: $timestamp,
       message: $message} + $extra)
     | with_entries(select(.value != "" and .value != null))')
  # shellcheck disable=SC2016  # the backticks are literal Markdown fences
  body=$(printf '<!-- agent-mailbox:reply -->\n**%s**: %s\n\n```json\n%s\n```\n' "$status" "$text" "$payload")
  if [ -n "$RUN_URL" ]; then
    body+=$(printf '\n[Workflow run](%s)\n' "$RUN_URL")
  fi
  gh api "repos/$MAILBOX_REPO/issues/$ISSUE_NUMBER/comments" -f body="$body" >/dev/null
}

close_issue() {
  gh api -X PATCH "repos/$MAILBOX_REPO/issues/$ISSUE_NUMBER" \
    -f state=closed -f state_reason="$1" >/dev/null
}

# --- Kill switch -------------------------------------------------------------
if [ "$(lower <<<"$MAILBOX_ENABLED")" = "false" ]; then
  reply failed MAILBOX_DISABLED "This mailbox is switched off. Nothing was created."
  exit 0
fi

# --- Who is asking -----------------------------------------------------------
# The sender must be a person's account with write access to the mailbox.
permission=""
if [[ "$SENDER" =~ ^[A-Za-z0-9-]{1,39}$ ]]; then
  permission=$(gh api "repos/$MAILBOX_REPO/collaborators/$SENDER/permission" --jq .permission 2>/dev/null || true)
fi
if [ "$permission" != "admin" ] && [ "$permission" != "write" ]; then
  reply failed SENDER_NOT_ALLOWED "The account that opened this issue may not use this mailbox."
  exit 0
fi

# --- What is being asked -----------------------------------------------------
if [ "$MODE" = "direct" ]; then
  block=$(tr -d '\r' <<<"$ISSUE_BODY" | awk '
    /^```json[[:space:]]*$/ { inside = 1; next }
    /^```[[:space:]]*$/     { if (inside) exit }
    inside')
  if [ -z "$block" ] || ! jq -e 'type == "object" and .action == "create_repo"' >/dev/null 2>&1 <<<"$block"; then
    # No structured request: hand the free text to Claude.
    echo "needs_claude=true" >>"$GITHUB_OUTPUT"
    exit 0
  fi
  REQUEST_JSON="$block"
elif [ -z "$REQUEST_JSON" ] || ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$REQUEST_JSON"; then
  reply error NO_REQUEST "Claude did not return a request for this issue, so nothing was created. Send the structured form, or reopen the issue to try again."
  exit 1
fi

field() { jq -r --arg k "$1" '(.[$k] // "") | tostring' <<<"$REQUEST_JSON"; }

from=$(field from | clean 64)
candidate_id=$(field request_id)
if [ -n "$candidate_id" ]; then
  if [[ "$candidate_id" =~ ^[A-Za-z0-9._:-]{1,64}$ ]]; then
    request_id="$candidate_id"
  else
    reply failed INVALID_REQUEST "request_id must be 1 to 64 characters: letters, digits, '.', '_', ':' and '-'."
    exit 0
  fi
fi

if [ "$(field action)" != "create_repo" ]; then
  reason=$(field reason | clean 500)
  reply rejected UNSUPPORTED_REQUEST "${reason:-This mailbox only creates repositories.}"
  close_issue not_planned
  exit 0
fi

name=$(field name)
owner=$(field owner)
description=$(field description | clean 300)
owner="${owner:-${MAILBOX_REPO%%/*}}"

if ! [[ "$name" =~ ^[A-Za-z0-9_.-]{1,100}$ ]] || [ "$name" = "." ] || [ "$name" = ".." ]; then
  reply failed INVALID_NAME "The repository name is missing or not valid. Use letters, digits, '.', '-' and '_' only."
  exit 0
fi

owner_ok=false
IFS=',' read -ra allowed <<<"$ALLOWED_OWNERS"
for candidate in "${allowed[@]}"; do
  candidate=$(tr -d '[:space:]' <<<"$candidate")
  if [ -n "$candidate" ] && [ "$(lower <<<"$candidate")" = "$(lower <<<"$owner")" ]; then
    owner="$candidate"
    owner_ok=true
  fi
done
if [ "$owner_ok" != true ]; then
  reply failed OWNER_NOT_ALLOWED "This mailbox does not create repositories under the requested owner. Allowed: $ALLOWED_OWNERS."
  exit 0
fi

# --- Hourly cap --------------------------------------------------------------
[[ "$MAX_CREATES_PER_HOUR" =~ ^[0-9]+$ ]] || MAX_CREATES_PER_HOUR=3
since=$(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%SZ)
if ! recent=$(gh api "repos/$MAILBOX_REPO/issues/comments?since=$since&per_page=100" --jq '
    [.[] | select(.user.login == "github-actions[bot]")
         | select(.body | contains("agent-mailbox:reply") and contains("\"status\": \"created\""))]
    | length' 2>/dev/null) || ! [[ "$recent" =~ ^[0-9]+$ ]]; then
  reply failed RATE_CHECK_FAILED "Could not check the hourly limit, so nothing was created."
  exit 1
fi
if [ "$recent" -ge "$MAX_CREATES_PER_HOUR" ]; then
  reply failed RATE_LIMITED "This mailbox already created $recent repositories in the last hour (limit $MAX_CREATES_PER_HOUR). Reopen the issue later to retry."
  exit 0
fi

# --- Create ------------------------------------------------------------------
if [ -z "$CREATOR_TOKEN" ]; then
  reply failed NOT_CONFIGURED "The mailbox has no REPO_CREATOR_TOKEN secret, so it cannot create repositories yet."
  exit 1
fi

# Everything below acts with the creator token.
creator() { GH_TOKEN="$CREATOR_TOKEN" gh api "$@"; }

if ! token_login=$(creator user --jq .login 2>/dev/null); then
  reply failed BAD_CREDENTIALS "GitHub did not accept the mailbox's REPO_CREATOR_TOKEN."
  exit 1
fi

if [ "$(lower <<<"$token_login")" = "$(lower <<<"$owner")" ]; then
  endpoint="user/repos"
else
  endpoint="orgs/$owner/repos"
fi

# Always private. Making a repository public stays a decision for its owner.
if out=$(creator -X POST "$endpoint" -f name="$name" -f description="$description" \
    -F private=true -F auto_init=true 2>/dev/null); then
  extra=$(jq '{repo: .full_name, url: .html_url, private: true, default_branch: .default_branch}' <<<"$out")
  reply created "" "Created the private repository $(jq -r .full_name <<<"$out")." "$extra"
  close_issue completed
else
  detail=$(jq -r '[.message, (.errors[]?.message)] | map(select(. != null)) | join("; ")' 2>/dev/null <<<"$out" || true)
  if grep -qi 'already exists' <<<"$detail"; then
    reply failed REPO_ALREADY_EXISTS "$owner/$name already exists. Nothing was created."
    exit 0
  fi
  reply failed GITHUB_REFUSED "GitHub refused to create $owner/$name. ${detail:-No further detail was returned.}"
  exit 1
fi
