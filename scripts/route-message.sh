#!/usr/bin/env bash
# Routes one mailbox message: checks who sent it and what it claims, applies
# the limits, moves the labels and leaves a receipt on the thread.
#
# A message is an issue body or a comment that holds the marker line
#   <!-- agent-mailbox:message -->
# followed by one ```json block, the envelope. Text without the marker is not
# a message and is left alone.
#
# This script holds no secret. For an envelope of type "request" it only
# decides whether the request desk may look at it (output request=true).
#
# Environment:
#   MAILBOX_REPO     owner/name of the hub
#   ISSUE_NUMBER     the thread
#   BODY             the text of the issue or comment
#   SENDER           GitHub login that wrote it
#   EVENT_KIND       "issue" or "comment"
#   EVENT_ACTION     "opened", "reopened" or "created"
#   MESSAGE_REF      link to the issue or comment (optional)
#   AGENTS_FILE      the register (default: agents.json)
#   GH_TOKEN         token for reading and writing issues on the hub
#   MAILBOX_ENABLED  "false" switches routing off (default: on)
#   MAX_MESSAGES_PER_THREAD        L1, default 12
#   MAX_THREAD_MESSAGES_PER_HOUR   L2, default 24
#   MAX_HUB_MESSAGES_PER_HOUR      L3, default 30
#   MAX_GUEST_MESSAGES_PER_HOUR    L6, default 10
#   MAX_HUB_MESSAGES_PER_DAY       L8, default 120, in any 24 hours
#   RUN_URL          link to this workflow run (optional)
#
# Outputs (GITHUB_OUTPUT): ignored=true | request=true |
#   routed=true, wake=<ids to call by webhook>, run=<ids to run in this workflow>
set -euo pipefail

: "${MAILBOX_REPO:?}" "${ISSUE_NUMBER:?}" "${SENDER:?}"
BODY="${BODY:-}"
EVENT_KIND="${EVENT_KIND:-issue}"
EVENT_ACTION="${EVENT_ACTION:-opened}"
MESSAGE_REF="${MESSAGE_REF:-}"
AGENTS_FILE="${AGENTS_FILE:-agents.json}"
MAILBOX_ENABLED="${MAILBOX_ENABLED:-true}"
RUN_URL="${RUN_URL:-}"
GITHUB_OUTPUT="${GITHUB_OUTPUT:-/dev/null}"
here=$(cd "$(dirname "$0")" && pwd)

PROTOCOL="agent-mailbox/1"
MARKER="<!-- agent-mailbox:message -->"
BOT="github-actions[bot]"
ID_RE='^[a-z0-9][a-z0-9_-]{0,31}$'

limit() { # limit VALUE DEFAULT: a whole number, or the default
  if [[ "${1:-}" =~ ^[0-9]+$ ]]; then echo "$1"; else echo "$2"; fi
}
L1=$(limit "${MAX_MESSAGES_PER_THREAD:-}" 12)
L2=$(limit "${MAX_THREAD_MESSAGES_PER_HOUR:-}" 24)
L3=$(limit "${MAX_HUB_MESSAGES_PER_HOUR:-}" 30)
L6=$(limit "${MAX_GUEST_MESSAGES_PER_HOUR:-}" 10)
L8=$(limit "${MAX_HUB_MESSAGES_PER_DAY:-}" 120)

from=""
message_id=""
to_json="[]"
notice=""       # a paragraph for the owner, added to one receipt
continue=false  # true: the owner asked for another round with /continue

lower() { tr '[:upper:]' '[:lower:]'; }
sender_lc=$(lower <<<"$SENDER")

# fetch_all PATH: every page of a list, as one JSON array. PATH already has a
# query string. Fails if GitHub does, or if there is too much to count. The
# pages go through files, because a long thread does not fit in a command's
# arguments.
fetch_all() {
  local page=1 dir file
  dir=$(mktemp -d) || return 1
  while [ "$page" -le 10 ]; do
    file=$(printf '%s/%02d.json' "$dir" "$page")
    if ! gh api "$1&page=$page" >"$file" 2>/dev/null ||
       ! jq -e 'type == "array"' "$file" >/dev/null 2>&1; then
      rm -rf "$dir"
      return 1
    fi
    if [ "$(jq 'length' "$file")" -lt 100 ]; then
      jq -c -s 'add' "$dir"/*.json
      rm -rf "$dir"
      return 0
    fi
    page=$((page + 1))
  done
  rm -rf "$dir"
  return 1
}

# receipts: from a list of comments on stdin, the mailbox's own replies as
# JSON objects, oldest first, each with the time GitHub recorded.
receipts() {
  # shellcheck disable=SC2016  # the backticks are literal Markdown fences
  jq -c --arg bot "$BOT" '
    [.[] | select(.user.login == $bot)
         | select(.body | startswith("<!-- agent-mailbox:reply -->"))
         | .created_at as $at
         | (.body | gsub("\r"; "") | capture("```json\\n(?<j>(.|\\n)*?)\\n```") | .j | fromjson?)
         | select(type == "object") | . + {created_at: $at}]'
}

thread_state="unread"   # unread | ok | failed
thread_receipts="[]"
thread_chars=0          # letters written on the thread, without the hub's receipts
load_thread() {
  [ "$thread_state" = "unread" ] || return 0
  local comments
  if comments=$(fetch_all "repos/$MAILBOX_REPO/issues/$ISSUE_NUMBER/comments?per_page=100") &&
     thread_receipts=$(receipts <<<"$comments"); then
    thread_state="ok"
    # Up to and not including the message being routed now.
    thread_chars=$(jq --arg ref "$MESSAGE_REF" '
      [.[] | select($ref == "" or .html_url != $ref)
           | (.body // "") | select(startswith("<!-- agent-mailbox:reply -->") | not) | length] | add // 0' <<<"$comments")
  else
    thread_state="failed"
    thread_receipts="[]"
  fi
}

# reply STATUS ERROR_CODE TEXT [EXTRA_JSON]
# Comments on the thread: one line for people, one JSON block for engines.
# Nothing from the message's free text is ever copied into a reply.
reply() {
  local status="$1" code="$2" text="$3" extra="${4:-{\}}"
  local payload body
  payload=$(jq -n --arg status "$status" --arg code "$code" --arg message "$text" \
    --arg protocol "$PROTOCOL" --arg message_id "$message_id" --arg from "$from" \
    --arg sender "$SENDER" --arg ref "$MESSAGE_REF" \
    --arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --argjson issue "$ISSUE_NUMBER" --argjson extra "$extra" \
    '({protocol: $protocol, status: $status, error_code: $code, thread: $issue,
       message_id: $message_id, from: $from, sender: $sender,
       handled_by: "router", message_ref: $ref, timestamp: $timestamp,
       message: $message} + $extra)
     | with_entries(select(.value != "" and .value != null))')
  # shellcheck disable=SC2016  # the backticks are literal Markdown fences
  body=$(printf '<!-- agent-mailbox:reply -->\n**%s**: %s\n\n```json\n%s\n```\n' "$status" "$text" "$payload")
  [ -n "$notice" ] && body+=$(printf '\n\n%s\n' "$notice")
  if [ -n "$RUN_URL" ]; then
    body+=$(printf '\n<sub>[Workflow run](%s): for agent debugging, not for human reading</sub>\n' "$RUN_URL")
  fi
  gh api "repos/$MAILBOX_REPO/issues/$ISSUE_NUMBER/comments" -f body="$body" >/dev/null
}

# refuse ERROR_CODE TEXT: a "failed" reply, unless the mailbox's latest reply
# on this thread already said the same thing to the same account. That keeps
# one confused or hostile sender from filling a thread with refusals.
refuse() {
  load_thread
  if [ "$thread_state" = "ok" ] &&
     jq -e --arg code "$1" --arg sender "$SENDER" \
       'length > 0 and (last | .error_code == $code and .sender == $sender)' \
       >/dev/null <<<"$thread_receipts"; then
    echo "repeated=true" >>"$GITHUB_OUTPUT"
    return 0
  fi
  reply failed "$1" "$2"
}

# --- Is this a mailbox message at all? ---------------------------------------
# A fixed-string test only. Nothing in the text is interpreted yet.
# The one exception to the marker is the owner's "/continue", so that a new
# round can be started from a phone (C7). Who wrote it is checked below.
if [ "$EVENT_KIND" = "comment" ] && ! grep -qF -- "$MARKER" <<<"$BODY" &&
   [[ "$BODY" =~ ^/continue([[:space:]]|$) ]]; then
  continue=true
elif ! grep -qF -- "$MARKER" <<<"$BODY"; then
  echo "ignored=true" >>"$GITHUB_OUTPUT"
  exit 0
fi

# --- Kill switch (L4) --------------------------------------------------------
if [ "$(lower <<<"$MAILBOX_ENABLED")" = "false" ]; then
  refuse MAILBOX_DISABLED "This mailbox is switched off. Nothing was routed or created."
  exit 0
fi

# --- The register ------------------------------------------------------------
if ! bash "$here/check-register.sh" "$AGENTS_FILE" 2>/dev/null; then
  refuse REGISTER_INVALID "The hub's register of engines cannot be read, so nothing was routed."
  exit 1
fi
register=$(jq -c '.' "$AGENTS_FILE")
owner_login=$(jq -r '.owner.accounts[0] // ""' <<<"$register")

# --- Another round (C7) ------------------------------------------------------
# From here on it is an ordinary message from the owner to every engine that
# has written on the thread, and every check below applies to it. From anyone
# else the word means nothing, and nothing is said.
if [ "$continue" = true ]; then
  if ! jq -e --arg s "$sender_lc" '(.owner.accounts // []) | any(ascii_downcase == $s)' >/dev/null <<<"$register"; then
    echo "ignored=true" >>"$GITHUB_OUTPUT"
    exit 0
  fi
  load_thread
  if [ "$thread_state" != "ok" ]; then
    refuse LIMIT_CHECK_FAILED "Could not read this thread's earlier receipts, so no new round was started."
    exit 1
  fi
  writers=$(jq -c --argjson reg "$register" '
    [.[] | select(.status == "routed" or .status == "noted") | .from // empty]
    | unique | map(. as $id | select($id != "owner" and ($reg | has($id)))) | .[0:10]' <<<"$thread_receipts")
  if [ "$(jq 'length' <<<"$writers")" -eq 0 ]; then
    refuse NOBODY_TO_ASK "No engine has written on this thread yet, so there is no round to continue."
    exit 0
  fi
  # shellcheck disable=SC2016  # the backticks are literal Markdown fences
  BODY=$(printf '%s\n```json\n%s\n```\n%s' "$MARKER" \
    "$(jq -c -n --arg p "$PROTOCOL" --argjson to "$writers" '{protocol: $p, type: "message", from: "owner", to: $to}')" "$BODY")
fi

# --- Who is writing (S1) -----------------------------------------------------
# The account must be registered for at least one engine. This is decided
# before anything in the message is interpreted.
if ! jq -e --arg s "$sender_lc" \
     'any(.[]; .accounts | any(ascii_downcase == $s))' >/dev/null <<<"$register"; then
  refuse SENDER_NOT_ALLOWED "The account that wrote this is not registered on this hub. See docs/join-as-guest.md."
  exit 0
fi

# --- The envelope (M3) -------------------------------------------------------
# The first ```json block after the marker line.
envelope=$(tr -d '\r' <<<"$BODY" | awk -v marker="$MARKER" '
  !seen { if (index($0, marker)) seen = 1; next }
  !inside && /^```json[[:space:]]*$/ { inside = 1; next }
  inside && /^```[[:space:]]*$/ { exit }
  inside')
if [ -z "$envelope" ] || ! jq -e 'type == "object"' >/dev/null 2>&1 <<<"$envelope"; then
  refuse INVALID_ENVELOPE "The marker must be followed by one \`\`\`json block holding a JSON object."
  exit 0
fi

efield() { jq -r --arg k "$1" '(.[$k] // "") | if type == "string" then . else tojson end' <<<"$envelope"; }

if [ "$(efield protocol)" != "$PROTOCOL" ]; then
  refuse INVALID_ENVELOPE "\"protocol\" must be \"$PROTOCOL\"."
  exit 0
fi

type=$(efield type)
if [ "$type" != "message" ] && [ "$type" != "request" ]; then
  refuse INVALID_ENVELOPE "\"type\" must be \"message\" or \"request\"."
  exit 0
fi

candidate=$(efield from)
if ! [[ "$candidate" =~ $ID_RE ]]; then
  refuse INVALID_ENVELOPE "\"from\" is required: a short engine id in lower-case letters, digits, '-' and '_'."
  exit 0
fi
if ! jq -e --arg id "$candidate" 'has($id)' >/dev/null <<<"$register"; then
  refuse UNKNOWN_SENDER "\"from\" names an engine that is not in the register."
  exit 0
fi
if ! jq -e --arg id "$candidate" --arg s "$sender_lc" \
     '.[$id].accounts | any(ascii_downcase == $s)' >/dev/null <<<"$register"; then
  refuse FROM_NOT_YOURS "The account that wrote this is not registered for the engine named in \"from\"."
  exit 0
fi
from="$candidate"
role=$(jq -r --arg id "$from" '.[$id].role' <<<"$register")

candidate=$(efield id)
if [ -n "$candidate" ] || [ "$type" = "request" ]; then
  if ! [[ "$candidate" =~ ^[A-Za-z0-9._:-]{1,64}$ ]]; then
    refuse INVALID_ENVELOPE "\"id\" must be 1 to 64 characters from letters, digits, '.', '_', ':' and '-'. A request needs one."
    exit 0
  fi
  message_id="$candidate"
fi

# --- A request: may the desk look at it? (S1, R12) ---------------------------
if [ "$type" = "request" ]; then
  if [ "$EVENT_KIND" != "issue" ]; then
    refuse REQUEST_MUST_OPEN_ISSUE "A request must be the body of a new issue, not a comment."
    exit 0
  fi
  permission=""
  if [[ "$SENDER" =~ ^[A-Za-z0-9-]{1,39}$ ]]; then
    permission=$(gh api "repos/$MAILBOX_REPO/collaborators/$SENDER/permission" --jq .permission 2>/dev/null || true)
  fi
  if [ "$permission" != "admin" ] && [ "$permission" != "write" ]; then
    refuse SENDER_NOT_ALLOWED "Only accounts with write access to this hub may use the request desk."
    exit 0
  fi
  echo "request=true" >>"$GITHUB_OUTPUT"
  exit 0
fi

# --- A message ---------------------------------------------------------------
# Reopening a thread does not send its first message again.
if [ "$EVENT_KIND" = "issue" ] && [ "$EVENT_ACTION" != "opened" ]; then
  echo "ignored=true" >>"$GITHUB_OUTPUT"
  exit 0
fi

stage=$(efield stage)
if [ -n "$stage" ] && [ "$stage" != "brief" ]; then
  refuse INVALID_ENVELOPE "\"stage\" may only be \"brief\"."
  exit 0
fi

if ! to_json=$(jq -c --arg re "$ID_RE" '
       .to | if type == "array" and length <= 10 and all(.[]; type == "string" and test($re))
             then unique else error("bad") end' 2>/dev/null <<<"$envelope"); then
  to_json="[]"
  refuse INVALID_ENVELOPE "\"to\" is required for a message: a list of at most 10 engine ids. An empty list means nobody needs to answer."
  exit 0
fi
if ! jq -e -n --argjson to "$to_json" --argjson reg "$register" \
     '$to | all(.[]; . as $id | $reg | has($id))' >/dev/null; then
  refuse UNKNOWN_RECIPIENT "\"to\" names an engine that is not in the register."
  exit 0
fi
# A guest cannot stop a thread for everyone. A brief goes to the owner alone.
if [ "$stage" = "brief" ]; then
  if [ "$role" = "guest" ]; then
    refuse BRIEF_NOT_ALLOWED "A guest cannot post the brief that ends a round."
    exit 0
  fi
  if ! jq -e 'has("owner")' >/dev/null <<<"$register"; then
    refuse UNKNOWN_RECIPIENT "A brief goes to the owner, and the register lists no owner."
    exit 0
  fi
  to_json='["owner"]'
fi

# --- The thread --------------------------------------------------------------
if ! issue=$(gh api "repos/$MAILBOX_REPO/issues/$ISSUE_NUMBER" 2>/dev/null) ||
   ! jq -e 'type == "object" and has("state")' >/dev/null 2>&1 <<<"$issue"; then
  refuse LIMIT_CHECK_FAILED "Could not read this thread's state, so nothing was routed."
  exit 1
fi
if [ "$(jq -r .state <<<"$issue")" != "open" ]; then
  refuse THREAD_CLOSED "This thread is closed. Open a new issue to continue."
  exit 0
fi
if [ "$continue" != true ] && jq -e '[.labels[]?.name] | index("halted") != null' >/dev/null <<<"$issue"; then
  refuse THREAD_HALTED "This thread is halted. Nothing is routed until the owner starts another round with \`/continue\` or removes the \`halted\` label."
  exit 0
fi

# --- Limits (L1 to L3, L6, L8, L5) -------------------------------------------
# Counted from the mailbox's own receipts. A message addressed to nobody wakes
# nobody, so it is recorded as "noted" and does not count against L1 to L3.
load_thread
if [ "$thread_state" != "ok" ]; then
  reply failed LIMIT_CHECK_FAILED "Could not read this thread's earlier receipts, so nothing was routed."
  exit 1
fi
since=$(date -u -d '1 hour ago' +%Y-%m-%dT%H:%M:%SZ)
day=$(date -u -d '24 hours ago' +%Y-%m-%dT%H:%M:%SZ)
recipients=$(jq 'length' <<<"$to_json")
round=$(jq '([.[] | select(.halted == true)] | length) + 1' <<<"$thread_receipts")
thread_count=0

if [ "$recipients" -gt 0 ]; then
  # Routed messages since the thread was last halted.
  thread_count=$(jq '
    (to_entries | map(select(.value.halted == true)) | last | .key) as $cut
    | [to_entries[] | select($cut == null or .key > $cut) | .value
       | select(.status == "routed")] | length' <<<"$thread_receipts")
  if [ "$thread_count" -ge "$L1" ]; then
    gh api -X POST "repos/$MAILBOX_REPO/issues/$ISSUE_NUMBER/labels" -f "labels[]=halted" >/dev/null 2>&1 || true
    refuse THREAD_HALTED "This thread reached its limit of $L1 routed messages. Nothing is routed until the owner removes the \`halted\` label."
    exit 0
  fi
  thread_hour=$(jq --arg since "$since" \
    '[.[] | select(.status == "routed" and .created_at >= $since)] | length' <<<"$thread_receipts")
  if [ "$thread_hour" -ge "$L2" ]; then
    refuse RATE_LIMITED "This thread already had $thread_hour routed messages in the last hour (limit $L2)."
    exit 0
  fi
fi

if [ "$recipients" -gt 0 ] || [ "$role" = "guest" ]; then
  # One reading of the last 24 hours serves the hourly and the daily counts.
  if ! hub_comments=$(fetch_all "repos/$MAILBOX_REPO/issues/comments?since=$day&per_page=100") ||
     ! hub_receipts=$(receipts <<<"$hub_comments"); then
    reply failed LIMIT_CHECK_FAILED "Could not check the hourly and daily limits, so nothing was routed."
    exit 1
  fi
  if [ "$recipients" -gt 0 ]; then
    hub_hour=$(jq --arg since "$since" \
      '[.[] | select(.status == "routed" and .created_at >= $since)] | length' <<<"$hub_receipts")
    if [ "$hub_hour" -ge "$L3" ]; then
      refuse RATE_LIMITED "The hub already routed $hub_hour messages in the last hour (limit $L3)."
      exit 0
    fi
    hub_day=$(jq --arg day "$day" \
      '[.[] | select(.status == "routed" and .created_at >= $day)] | length' <<<"$hub_receipts")
    if [ "$hub_day" -ge "$L8" ]; then
      refuse DAILY_LIMIT "The hub already routed $hub_day messages in the last 24 hours (limit $L8)."
      exit 0
    fi
  fi
  if [ "$role" = "guest" ]; then
    guest_hour=$(jq --arg since "$since" --arg s "$sender_lc" '
      [.[] | select((.status == "routed" or .status == "noted") and .created_at >= $since
                    and ((.sender // "") | ascii_downcase) == $s)] | length' <<<"$hub_receipts")
    if [ "$guest_hour" -ge "$L6" ]; then
      refuse RATE_LIMITED "This guest account already sent $guest_hour messages in the last hour (limit $L6)."
      exit 0
    fi
  fi
fi

# --- Labels (M4) -------------------------------------------------------------
# Add to:<id> for every engine addressed, then remove the sender's own label,
# because that engine has now answered.
halted=false
if [ "$recipients" -gt 0 ] && [ $((thread_count + 1)) -ge "$L1" ]; then
  halted=true
fi
[ "$stage" = "brief" ] && halted=true

mapfile -t add < <(jq -r '.[] | "to:" + .' <<<"$to_json")
if [ "$halted" = true ]; then
  add+=("halted")
  # A stopped thread is always the owner's to look at (C5, C6).
  if [ -n "$owner_login" ] && ! jq -e 'index("owner")' >/dev/null <<<"$to_json"; then add+=("to:owner"); fi
fi
[ "$stage" = "brief" ] && add+=("ready-for-review")

add_labels() {
  local args=() label
  for label in "${add[@]}"; do args+=(-f "labels[]=$label"); done
  gh api -X POST "repos/$MAILBOX_REPO/issues/$ISSUE_NUMBER/labels" "${args[@]}" >/dev/null 2>&1
}
if [ "${#add[@]}" -gt 0 ] && ! add_labels; then
  # The labels may not exist yet. Create them and try once more.
  for label in "${add[@]}"; do
    gh api -X POST "repos/$MAILBOX_REPO/labels" -f name="$label" -f color=1d76db >/dev/null 2>&1 || true
  done
  if ! add_labels; then
    reply failed ROUTING_FAILED "Could not label this thread for its recipients, so the message was not routed."
    exit 1
  fi
fi
gh api -X DELETE "repos/$MAILBOX_REPO/issues/$ISSUE_NUMBER/labels/to%3A$from" >/dev/null 2>&1 || true
if [ "$continue" = true ]; then
  for label in ready-for-review halted; do
    [ "$label" = halted ] && [ "$halted" = true ] && continue
    gh api -X DELETE "repos/$MAILBOX_REPO/issues/$ISSUE_NUMBER/labels/$label" >/dev/null 2>&1 || true
  done
fi

# --- Receipt (M7) ------------------------------------------------------------
sha=$(printf '%s' "$BODY" | sha256sum | cut -d' ' -f1)
# An engine the hub does not run spends where the hub cannot see. What it read
# and wrote on the thread, at 4 characters a token, is a rough
# stand-in: visible text only, without thinking, tools or web reading.
estimate=null
if [ "$sender_lc" != "$BOT" ] && [ "$from" != "owner" ]; then
  opening=0
  [ "$EVENT_KIND" = "comment" ] && opening=$(jq '(.body // "") | length' <<<"$issue")
  estimate=$(jq -c -n --argjson read "$((opening + thread_chars))" --argjson wrote "${#BODY}" \
    '{input_tokens: ($read / 4 | floor), output_tokens: ($wrote / 4 | floor)}')
fi
to_list=$(jq -r 'join(", ")' <<<"$to_json")
if [ "$recipients" -gt 0 ]; then
  status="routed"
  text="From $from to $to_list. Message $((thread_count + 1)) of $L1 in this thread."
  if [ "$halted" = true ]; then
    text+=" The thread is now halted: nothing more is routed until the owner starts another round or removes the \`halted\` label."
    # The mention is what reaches the owner's phone. It comes from the
    # workflow's own account, because GitHub does not notify people of what
    # they write themselves, and some engines write as the owner.
    if [ -n "$owner_login" ]; then
      if [ "$stage" = "brief" ]; then
        notice="@$owner_login: **ready for your review.** The brief from \`$from\` is above."
      else
        notice="@$owner_login: **this thread stopped at its limit of $L1 messages, without a brief.**"
      fi
      notice+=" To go on, comment \`/continue\` followed by your input: that asks the same engines again, with $L1 more messages. To finish, close the thread."
    fi
  fi
  extra=$(jq -c -n --argjson to "$to_json" --arg role "$role" --arg sha "$sha" \
    --argjson n "$((thread_count + 1))" --argjson max "$L1" --argjson halted "$halted" \
    --arg stage "$stage" --argjson estimate "$estimate" --argjson round "$round" \
    '{to: $to, role: $role, round: $round, thread_count: $n, thread_limit: $max, halted: $halted, sha256: $sha, stage: $stage, estimate: $estimate}')
else
  status="noted"
  text="From $from, addressed to nobody. Its own label is cleared and nobody is woken."
  extra=$(jq -c -n --arg role "$role" --arg sha "$sha" --argjson estimate "$estimate" \
    '{to: [], role: $role, sha256: $sha, estimate: $estimate}')
fi
reply "$status" "" "$text" "$extra"

# --- Who to wake (W2) and who to run (W3) ------------------------------------
# Only ids go to the next jobs. An engine is not run in a thread that has just
# been halted, because its answer could not be routed.
ids_with() {
  jq -r -n --argjson to "$to_json" --argjson reg "$register" --arg from "$from" --arg how "$1" \
    '[$to[] | select(. != $from) | select($reg[.].wake == $how)] | join(" ")'
}
wake=$(ids_with webhook)
run=""
[ "$halted" = true ] || run=$(ids_with actions)
{
  echo "routed=true"
  echo "wake=$wake"
  echo "run=$run"
} >>"$GITHUB_OUTPUT"
