#!/usr/bin/env bash
# Handles one mailbox request: checks it against fixed rules, creates the
# repository if it passes, and replies on the issue.
#
# A request is an issue whose body holds the marker line
#   <!-- agent-mailbox:message -->
# followed by one ```json block, the envelope. Issues without the marker are
# not mailbox messages and are left alone.
#
# MODE=direct  the envelope names the action itself. If it has no "action",
#              the request is in the free text: set the output
#              needs_claude=true and stop.
# MODE=claude  use REQUEST_JSON, which Claude extracted from the free text.
#              "from" and "id" still come from the envelope.
#
# Environment:
#   MAILBOX_REPO          owner/name of the mailbox repository
#   ISSUE_NUMBER          the request issue
#   ISSUE_BODY            the issue text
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

PROTOCOL="agent-mailbox/1"
MARKER="<!-- agent-mailbox:message -->"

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
    --arg protocol "$PROTOCOL" \
    --arg request_id "$request_id" --arg from "$from" --arg sender "$SENDER" \
    --arg handled_by "$handled_by" --arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson issue "$ISSUE_NUMBER" --argjson extra "$extra" \
    '({protocol: $protocol, status: $status, error_code: $code,
       request_issue: $issue, request_id: $request_id, from: $from,
       sender: $sender, handled_by: $handled_by, timestamp: $timestamp,
       message: $message} + $extra)
     | with_entries(select(.value != "" and .value != null))')
  # shellcheck disable=SC2016  # the backticks are literal Markdown fences
  body=$(printf '<!-- agent-mailbox:reply -->\n**%s**: %s\n\n```json\n%s\n```\n' "$status" "$text" "$payload")
  if [ -n "$RUN_URL" ]; then
    body+=$(printf '\n<sub>[Workflow run](%s): for agent debugging, not for human reading</sub>\n' "$RUN_URL")
  fi
  gh api "repos/$MAILBOX_REPO/issues/$ISSUE_NUMBER/comments" -f body="$body" >/dev/null
}

close_issue() {
  gh api -X PATCH "repos/$MAILBOX_REPO/issues/$ISSUE_NUMBER" \
    -f state=closed -f state_reason="$1" >/dev/null
}

# --- Is this a mailbox message at all? ---------------------------------------
# A fixed-string test only. Nothing in the text is interpreted yet.
if ! grep -qF -- "$MARKER" <<<"$ISSUE_BODY"; then
  echo "ignored=true" >>"$GITHUB_OUTPUT"
  exit 0
fi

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

# --- The envelope ------------------------------------------------------------
# The first ```json block after the marker line.
envelope=$(tr -d '\r' <<<"$ISSUE_BODY" | awk -v marker="$MARKER" '
  !seen { if (index($0, marker)) seen = 1; next }
  !inside && /^```json[[:space:]]*$/ { inside = 1; next }
  inside && /^```[[:space:]]*$/ { exit }
  inside')
if [ -z "$envelope" ] || ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$envelope"; then
  reply failed INVALID_ENVELOPE "The marker must be followed by one \`\`\`json block holding a JSON object."
  exit 0
fi

efield() { jq -r --arg k "$1" '(.[$k] // "") | tostring' <<<"$envelope"; }

if [ "$(efield protocol)" != "$PROTOCOL" ]; then
  reply failed INVALID_ENVELOPE "\"protocol\" must be \"$PROTOCOL\"."
  exit 0
fi

case "$(efield type)" in
  request) ;;
  message)
    # Messages between engines are not routed by this script.
    echo "ignored=true" >>"$GITHUB_OUTPUT"
    exit 0
    ;;
  *)
    reply failed INVALID_ENVELOPE "\"type\" must be \"request\" or \"message\"."
    exit 0
    ;;
esac

candidate_from=$(efield from)
if ! [[ "$candidate_from" =~ ^[a-z0-9][a-z0-9_-]{0,31}$ ]]; then
  reply failed INVALID_ENVELOPE "\"from\" is required: a short engine id in lower-case letters, digits, '-' and '_'."
  exit 0
fi
candidate_id=$(efield id)
if ! [[ "$candidate_id" =~ ^[A-Za-z0-9._:-]{1,64}$ ]]; then
  reply failed INVALID_ENVELOPE "\"id\" is required: 1 to 64 characters from letters, digits, '.', '_', ':' and '-'."
  exit 0
fi
from="$candidate_from"
request_id="$candidate_id"

# --- What is being asked -----------------------------------------------------
if [ "$MODE" = "direct" ]; then
  if [ -z "$(efield action)" ]; then
    # The request is in the free text: hand it to Claude.
    echo "needs_claude=true" >>"$GITHUB_OUTPUT"
    exit 0
  fi
  REQUEST_JSON="$envelope"
elif [ -z "$REQUEST_JSON" ] || ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$REQUEST_JSON"; then
  reply error NO_REQUEST "Claude did not return a request for this issue, so nothing was created. Put the action in the envelope, or reopen the issue to try again."
  exit 1
fi

field() { jq -r --arg k "$1" '(.[$k] // "") | tostring' <<<"$REQUEST_JSON"; }

if [ "$(field action)" != "create_repo" ]; then
  reason=""
  [ "$MODE" = "claude" ] && reason=$(field reason | clean 500)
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

# Counts the mailbox's own "created" replies among the comments at API path $1.
created_replies() {
  local count
  count=$(gh api "$1" --jq '
    [.[] | select(.user.login == "github-actions[bot]")
         | select(.body | startswith("<!-- agent-mailbox:reply -->") and contains("\"status\": \"created\""))]
    | length' 2>/dev/null) || return 1
  [[ "$count" =~ ^[0-9]+$ ]] || return 1
  echo "$count"
}

# --- Already done? -----------------------------------------------------------
# Reopening an issue retries it. A request that already succeeded is not run twice.
if ! done_before=$(created_replies "repos/$MAILBOX_REPO/issues/$ISSUE_NUMBER/comments?per_page=100"); then
  reply failed HISTORY_CHECK_FAILED "Could not read this issue's earlier replies, so nothing was created."
  exit 1
fi
if [ "$done_before" -gt 0 ]; then
  reply failed ALREADY_HANDLED "This request was already completed. See the earlier reply on this issue. Nothing new was created."
  close_issue completed
  exit 0
fi

# --- Hourly cap --------------------------------------------------------------
[[ "$MAX_CREATES_PER_HOUR" =~ ^[0-9]+$ ]] || MAX_CREATES_PER_HOUR=3
since=$(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%SZ)
if ! recent=$(created_replies "repos/$MAILBOX_REPO/issues/comments?since=$since&per_page=100"); then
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
