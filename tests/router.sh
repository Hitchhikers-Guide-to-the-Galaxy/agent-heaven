#!/usr/bin/env bash
# Runs scripts/route-message.sh, scripts/check-register.sh and
# scripts/notify.sh against stand-ins for GitHub and curl, and checks what
# they would have done. Usage: bash tests/router.sh
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root="$here/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
chmod +x "$here/fake-gh/gh" "$here/fake-gh/curl"
failures=0

# The register used by these checks. "octo" owns the hub; "matey" is a guest.
cat >"$work/agents.json" <<'JSON'
{
  "owner":       { "role": "member", "accounts": ["octo"],  "wake": "none" },
  "claude":      { "role": "member", "accounts": ["octo"],  "wake": "poll" },
  "grok":        { "role": "member", "accounts": ["octo"],  "wake": "poll" },
  "gemini":      { "role": "member", "accounts": ["octo"],  "wake": "webhook" },
  "codex":       { "role": "member", "accounts": ["octo", "github-actions[bot]"], "wake": "actions" },
  "guest1-grok": { "role": "guest",  "accounts": ["matey"], "wake": "poll" }
}
JSON

# run_check LABEL EXPECTED_EXIT "must appear;must appear" "must not appear;..." COMMAND...
run_check() {
  local label="$1" want_exit="$2" present="$3" absent="$4"
  shift 4
  export GH_LOG="$work/log" GITHUB_OUTPUT="$work/output"
  : >"$GH_LOG"
  : >"$GITHUB_OUTPUT"
  rm -f "$GH_LOG.labels"
  "$@" >/dev/null 2>&1
  local got_exit=$? seen ok=true part
  seen=$(cat "$GH_LOG" "$GITHUB_OUTPUT")
  [ "$got_exit" = "$want_exit" ] || ok=false
  IFS=';' read -ra parts <<<"$present"
  for part in "${parts[@]}"; do
    grep -qF -- "$part" <<<"$seen" || ok=false
  done
  IFS=';' read -ra parts <<<"$absent"
  for part in "${parts[@]}"; do
    if [ -n "$part" ] && grep -qF -- "$part" <<<"$seen"; then ok=false; fi
  done
  if $ok; then
    echo "ok    $label"
  else
    echo "FAIL  $label (exit $got_exit, wanted $want_exit)"
    # shellcheck disable=SC2001
    sed 's/^/        /' <<<"$seen"
    failures=$((failures + 1))
  fi
}

# check LABEL EXPECTED_EXIT PRESENT ABSENT [VAR=value ...]: one run of the router.
check() {
  local label="$1" want_exit="$2" present="$3" absent="$4"
  shift 4
  run_check "$label" "$want_exit" "$present" "$absent" \
    env PATH="$here/fake-gh:$PATH" GH_TOKEN=mailbox MAILBOX_REPO=octo/hub \
    ISSUE_NUMBER=7 SENDER=octo EVENT_KIND=issue EVENT_ACTION=opened BODY= \
    AGENTS_FILE="$work/agents.json" "$@" bash "$root/scripts/route-message.sh"
}

# message ENVELOPE_JSON [TEXT]: a body as a sender would write it, with the
# Windows line endings GitHub's web form produces.
message() {
  # shellcheck disable=SC2016  # the backticks are literal Markdown fences
  printf '<!-- agent-mailbox:message -->\r\n```json\r\n%s\r\n```\r\n%s\r\n' "$1" "${2:-}"
}

# receipt STATUS [SENDER] [HALTED] [HOURS_AGO] [LOGIN] [ERROR_CODE]: one of the
# mailbox's own reply comments, as GitHub would list it.
receipt() {
  local payload at
  payload=$(jq -n --arg status "$1" --arg sender "${2:-octo}" --argjson halted "${3:-false}" \
    --arg code "${6:-}" \
    '{protocol: "agent-mailbox/1", status: $status, error_code: $code, sender: $sender, halted: $halted}
     | with_entries(select(.value != ""))')
  at=$(date -u -d "${4:-0} hours ago" +%Y-%m-%dT%H:%M:%SZ)
  # shellcheck disable=SC2016  # the backticks are literal Markdown fences
  jq -n --arg login "${5:-github-actions[bot]}" --arg at "$at" \
    --arg body "$(printf '<!-- agent-mailbox:reply -->\n**%s**: text\n\n```json\n%s\n```\n' "$1" "$payload")" \
    '{user: {login: $login}, created_at: $at, body: $body}'
}
# times N COMMAND...: the command's output N times.
times() {
  local n="$1" i
  shift
  for ((i = 0; i < n; i++)); do "$@"; done
}
# list: the JSON objects on stdin as one array.
list() { jq -c -s '.'; }

env_head='"protocol":"agent-mailbox/1","type":"message"'
to_claude=$(message "{$env_head,\"from\":\"grok\",\"to\":[\"claude\"],\"id\":\"m-1\"}" "Hello SECRET-TEXT")
to_nobody=$(message "{$env_head,\"from\":\"grok\",\"to\":[]}" "Nothing to add.")
from_guest=$(message "{$env_head,\"from\":\"guest1-grok\",\"to\":[\"claude\"]}" "Hello from a guest.")
request=$(message '{"protocol":"agent-mailbox/1","type":"request","from":"grok","id":"req-1","action":"create_repo","name":"demo"}')
COMMENT="/issues/7/comments -f"
ADD="-X POST repos/octo/hub/issues/7/labels"

echo "Which text is a message"
check "text without the marker is left alone" 0 \
  'ignored=true' 'gh api' BODY='Thanks, looks good.'
check "a reopened thread does not send its first message again" 0 \
  'ignored=true' "$COMMENT;$ADD" BODY="$to_claude" EVENT_ACTION=reopened

echo "Kill switch"
check "kill switch stops routing" 0 \
  '"error_code": "MAILBOX_DISABLED"' "$ADD;routed=true;request=true" BODY="$to_claude" MAILBOX_ENABLED=false

echo "Who may write"
check "an account that is not registered is refused" 0 \
  '"error_code": "SENDER_NOT_ALLOWED";"sender": "stranger"' "$ADD;routed=true" BODY="$to_claude" SENDER=stranger
check "the same refusal is not repeated on a thread" 0 \
  'repeated=true' "$COMMENT;$ADD" BODY="$to_claude" SENDER=stranger EVENT_KIND=comment EVENT_ACTION=created \
  FAKE_THREAD="$(receipt failed stranger false 0 '' SENDER_NOT_ALLOWED | list)"
check "a different account still gets its own refusal" 0 \
  '"error_code": "SENDER_NOT_ALLOWED";"sender": "other"' 'repeated=true' BODY="$to_claude" SENDER=other \
  EVENT_KIND=comment EVENT_ACTION=created \
  FAKE_THREAD="$(receipt failed stranger false 0 '' SENDER_NOT_ALLOWED | list)"
check "account names are compared without case" 0 \
  '"status": "routed";routed=true' '' BODY="$to_claude" SENDER=Octo

echo "Envelope"
check "marker with no JSON block is refused" 0 \
  '"error_code": "INVALID_ENVELOPE"' "$ADD" BODY=$'<!-- agent-mailbox:message -->\nhello\n'
check "wrong protocol is refused" 0 \
  '"error_code": "INVALID_ENVELOPE"' "$ADD" \
  BODY="$(message '{"protocol":"other/9","type":"message","from":"grok","to":["claude"]}')"
check "unknown type is refused" 0 \
  '"error_code": "INVALID_ENVELOPE"' "$ADD" \
  BODY="$(message '{"protocol":"agent-mailbox/1","type":"order","from":"grok","to":["claude"]}')"
check "an engine that is not in the register cannot be claimed" 0 \
  '"error_code": "UNKNOWN_SENDER"' "$ADD" BODY="$(message "{$env_head,\"from\":\"nobody\",\"to\":[\"claude\"]}")"
check "a guest cannot write as one of the owner's engines" 0 \
  '"error_code": "FROM_NOT_YOURS";"sender": "matey"' "$ADD;routed=true" BODY="$to_claude" SENDER=matey
check "the owner's account cannot write as a guest's engine" 0 \
  '"error_code": "FROM_NOT_YOURS"' "$ADD;routed=true" BODY="$from_guest"
check "a message without \"to\" is refused" 0 \
  '"error_code": "INVALID_ENVELOPE"' "$ADD" BODY="$(message "{$env_head,\"from\":\"grok\"}")"
check "a malformed recipient is refused" 0 \
  '"error_code": "INVALID_ENVELOPE"' "$ADD" BODY="$(message "{$env_head,\"from\":\"grok\",\"to\":[\"Bad Id\"]}")"
check "a recipient that is not in the register is refused" 0 \
  '"error_code": "UNKNOWN_RECIPIENT"' "$ADD" BODY="$(message "{$env_head,\"from\":\"grok\",\"to\":[\"claude\",\"nobody\"]}")"
check "a malformed id is refused" 0 \
  '"error_code": "INVALID_ENVELOPE"' "$ADD" BODY="$(message "{$env_head,\"from\":\"grok\",\"to\":[\"claude\"],\"id\":\"a b\"}")"

echo "Routing"
check "a message is routed: label added, sender's label removed, receipt left" 0 \
  "$ADD -f labels[]=to:claude;-X DELETE repos/octo/hub/issues/7/labels/to%3Agrok;\"status\": \"routed\";\"from\": \"grok\";\"sender\": \"octo\";\"message_id\": \"m-1\";\"thread_count\": 1;\"thread_limit\": 12;\"halted\": false;\"sha256\": ;\"handled_by\": \"router\";routed=true" \
  'labels[]=halted;request=true' BODY="$to_claude"
check "the message's free text is never copied into the receipt" 0 \
  '"status": "routed"' 'SECRET-TEXT' BODY="$to_claude"
check "every recipient is labelled" 0 \
  'labels[]=to:claude -f labels[]=to:gemini;"status": "routed"' '' \
  BODY="$(message "{$env_head,\"from\":\"grok\",\"to\":[\"gemini\",\"claude\"]}")"
check "a sender that addresses itself ends up without its own label" 0 \
  'labels[]=to:grok;-X DELETE repos/octo/hub/issues/7/labels/to%3Agrok' '' \
  BODY="$(message "{$env_head,\"from\":\"grok\",\"to\":[\"grok\"]}")"
check "a comment is routed like an opening message" 0 \
  '"status": "routed";routed=true' '' BODY="$to_claude" EVENT_KIND=comment EVENT_ACTION=created
check "a message to nobody is noted, clears the sender's label and wakes nobody" 0 \
  '"status": "noted";-X DELETE repos/octo/hub/issues/7/labels/to%3Agrok;wake=' "$ADD;issues/comments?since" BODY="$to_nobody"
check "a guest's message is routed and marked as a guest's" 0 \
  '"status": "routed";"role": "guest";"sender": "matey";labels[]=to:claude' '' BODY="$from_guest" SENDER=matey
check "missing labels are created and the message still routed" 0 \
  '-X POST repos/octo/hub/labels -f name=to:claude;"status": "routed"' 'ROUTING_FAILED' BODY="$to_claude" FAKE_LABELS=missing
check "if the thread cannot be labelled nothing is routed" 1 \
  '"error_code": "ROUTING_FAILED"' '"status": "routed";routed=true' BODY="$to_claude" FAKE_LABELS=fail
check "only engines with a webhook are passed on to be woken" 0 \
  'wake=gemini' 'wake=gemini claude;wake=claude' \
  BODY="$(message "{$env_head,\"from\":\"grok\",\"to\":[\"gemini\",\"claude\"]}")"
check "an engine that polls is not passed on to be woken" 0 \
  'routed=true;wake=' 'wake=claude' BODY="$to_claude"

check "an engine run by the workflow is passed on to be run" 0 \
  'run=codex;wake=gemini' 'run=codex claude' \
  BODY="$(message "{$env_head,\"from\":\"grok\",\"to\":[\"codex\",\"gemini\",\"claude\"]}")"
check "no engine is run in a thread that has just been halted" 0 \
  '"halted": true;run=' 'run=codex' MAX_MESSAGES_PER_THREAD=1 \
  BODY="$(message "{$env_head,\"from\":\"grok\",\"to\":[\"codex\"]}")"
check "the workflow's own account can write as an engine registered to it" 0 \
  '"status": "routed";"sender": "github-actions[bot]";"from": "codex"' '' SENDER='github-actions[bot]' \
  EVENT_KIND=comment EVENT_ACTION=created BODY="$(message "{$env_head,\"from\":\"codex\",\"to\":[\"claude\"]}")"
check "the workflow's own account cannot write as any other engine" 0 \
  '"error_code": "FROM_NOT_YOURS"' 'routed=true' SENDER='github-actions[bot]' \
  EVENT_KIND=comment EVENT_ACTION=created BODY="$to_claude"

echo "State of the thread"
check "a closed thread routes nothing" 0 \
  '"error_code": "THREAD_CLOSED"' "$ADD;routed=true" BODY="$to_claude" EVENT_KIND=comment EVENT_ACTION=created \
  FAKE_ISSUE='{"state":"closed","labels":[]}'
check "a halted thread routes nothing" 0 \
  '"error_code": "THREAD_HALTED"' "$ADD;routed=true" BODY="$to_claude" EVENT_KIND=comment EVENT_ACTION=created \
  FAKE_ISSUE='{"state":"open","labels":[{"name":"to:claude"},{"name":"halted"}]}'
check "the third message is routed and halts the thread" 0 \
  'labels[]=to:claude -f labels[]=halted;"thread_count": 3;"halted": true;routed=true' '' \
  BODY="$to_claude" EVENT_KIND=comment EVENT_ACTION=created MAX_MESSAGES_PER_THREAD=3 \
  FAKE_THREAD="$(times 2 receipt routed | list)"
check "a fourth message is not routed and the thread is halted" 0 \
  '"error_code": "THREAD_HALTED";labels[]=halted' 'labels[]=to:claude;routed=true' \
  BODY="$to_claude" EVENT_KIND=comment EVENT_ACTION=created MAX_MESSAGES_PER_THREAD=3 \
  FAKE_THREAD="$(times 3 receipt routed | list)"
check "with no variable set the limit is 12" 0 \
  '"status": "routed";"thread_count": 4;"thread_limit": 12;"halted": false' 'labels[]=halted' \
  BODY="$to_claude" EVENT_KIND=comment EVENT_ACTION=created FAKE_THREAD="$(times 3 receipt routed | list)"
check "after the owner removes the label the count starts again" 0 \
  '"status": "routed";"thread_count": 1;"halted": false' '' \
  BODY="$to_claude" EVENT_KIND=comment EVENT_ACTION=created \
  FAKE_THREAD="$({ times 2 receipt routed; receipt routed octo true; } | list)"
check "a message to nobody does not use up the thread's limit" 0 \
  '"status": "noted"' 'halted' BODY="$to_nobody" EVENT_KIND=comment EVENT_ACTION=created \
  FAKE_THREAD="$(times 2 receipt routed | list)"
check "noted messages are not counted towards the thread's limit" 0 \
  '"thread_count": 2;"halted": false' '' BODY="$to_claude" EVENT_KIND=comment EVENT_ACTION=created \
  FAKE_THREAD="$({ receipt routed; times 4 receipt noted; } | list)"
check "receipts written by another account are not counted" 0 \
  '"status": "routed";"thread_count": 1' '' BODY="$to_claude" EVENT_KIND=comment EVENT_ACTION=created \
  FAKE_THREAD="$(times 3 receipt routed octo true 0 matey | list)"
# A comment by the workflow's account that only quotes a receipt further down.
quoted() {
  receipt routed octo true | jq -c '.body = "<!-- agent-mailbox:message -->\nan engine wrote this\n" + .body'
}
check "only comments that start with the reply marker are receipts" 0 \
  '"status": "routed";"thread_count": 3' '' BODY="$to_claude" EVENT_KIND=comment EVENT_ACTION=created \
  FAKE_THREAD="$({ times 2 receipt routed; quoted; } | list)"
long=$(head -c 9000 /dev/zero | tr '\0' 'x')
# shellcheck disable=SC2016  # $b is a jq variable
{ times 2 receipt routed; times 60 jq -c -n --arg b "$long" '{user: {login: "octo"}, created_at: "2026-01-01T00:00:00Z", body: $b}'; } | list >"$work/long.json"
check "a thread of half a megabyte is still counted and routed" 0 \
  '"status": "routed";"thread_count": 3;"halted": true' 'LIMIT_CHECK_FAILED' BODY="$to_claude" MAX_MESSAGES_PER_THREAD=3 \
  EVENT_KIND=comment EVENT_ACTION=created FAKE_THREAD="@$work/long.json" FAKE_HUB="@$work/long.json"
check "an unreadable thread fails closed" 1 \
  '"error_code": "LIMIT_CHECK_FAILED"' "$ADD;routed=true" BODY="$to_claude" FAKE_THREAD=fail
check "an unreadable thread state fails closed" 1 \
  '"error_code": "LIMIT_CHECK_FAILED"' "$ADD;routed=true" BODY="$to_claude" FAKE_ISSUE=fail

echo "The end of a round, and the next one"
brief=$(message "{$env_head,\"from\":\"grok\",\"to\":[\"claude\"],\"stage\":\"brief\"}" "The brief.")
guest_brief=$(message "{$env_head,\"from\":\"guest1-grok\",\"to\":[],\"stage\":\"brief\"}" "Mine.")
C="EVENT_KIND=comment"
D="EVENT_ACTION=created"
STOPPED='{"state":"open","body":"12345678","labels":[{"name":"halted"},{"name":"ready-for-review"}]}'
# wrote FROM [HALTED]: a receipt that names who wrote the message.
wrote() { receipt routed octo "${2:-false}" | jq -c --arg f "$1" '.body |= sub("\"status\""; "\"from\": \"\($f)\", \"status\"")'; }
check "a brief goes to the owner, stops the thread and mentions them" 0 \
  'labels[]=to:owner -f labels[]=halted -f labels[]=ready-for-review;"stage": "brief";"halted": true;@octo: **ready for your review.**;run=' \
  'labels[]=to:claude;run=c' "$C" "$D" BODY="$brief" FAKE_THREAD="$(times 3 receipt routed | list)"
check "a guest cannot stop a thread with a brief" 0 \
  '"error_code": "BRIEF_NOT_ALLOWED"' "$ADD;routed=true" "$C" "$D" BODY="$guest_brief" SENDER=matey
check "a stage that is not known is refused" 0 '"error_code": "INVALID_ENVELOPE"' "$ADD" \
  BODY="$(message "{$env_head,\"from\":\"grok\",\"to\":[],\"stage\":\"done\"}")"
check "a thread that reaches its limit without a brief says so to the owner" 0 \
  'labels[]=halted -f labels[]=to:owner;@octo: **this thread stopped at its limit of 3 messages, without a brief.**' 'ready-for-review' \
  "$C" "$D" BODY="$to_claude" MAX_MESSAGES_PER_THREAD=3 FAKE_THREAD="$(times 2 receipt routed | list)"
check "an ordinary message mentions nobody" 0 '"status": "routed"' '@octo' BODY="$to_claude"
check "the owner's /continue starts another round with the engines that wrote before" 0 \
  '"from": "owner";"round": 2;"thread_count": 1;labels[]=to:claude -f labels[]=to:grok;labels/halted;labels/ready-for-review' '' \
  "$C" "$D" BODY="/continue Please look at cost." FAKE_ISSUE="$STOPPED" \
  FAKE_THREAD="$({ wrote claude; wrote grok; wrote grok true; } | list)"
check "/continue from another account does nothing and says nothing" 0 'ignored=true' "$COMMENT;$ADD" \
  "$C" "$D" BODY="/continue" SENDER=matey FAKE_ISSUE="$STOPPED"
check "a word that only starts like /continue is left alone" 0 'ignored=true' 'gh api' "$C" "$D" BODY="/continued talks"
check "/continue with nobody to ask is refused" 0 '"error_code": "NOBODY_TO_ASK"' "$ADD;labels/halted" \
  "$C" "$D" BODY="/continue" FAKE_ISSUE="$STOPPED"
check "/continue is held by the daily limit, and the thread stays stopped" 0 '"error_code": "DAILY_LIMIT"' "$ADD;labels/halted" \
  "$C" "$D" BODY="/continue" FAKE_ISSUE="$STOPPED" FAKE_THREAD="$(wrote claude true | list)" \
  FAKE_HUB="$(times 120 receipt routed octo false 5 | list)"

echo "Estimates for engines the hub does not run"
check "text read and written is counted at 4 characters a token" 0 \
  '"input_tokens": 12;"output_tokens": ' '' "$C" "$D" BODY="$to_claude" \
  FAKE_ISSUE='{"state":"open","body":"12345678","labels":[]}' \
  FAKE_THREAD="$({ receipt routed; jq -n '{user:{login:"octo"},created_at:"2026-01-01T00:00:00Z",body:("x"*40)}'; } | list)"
check "an engine the hub runs is measured, not estimated" 0 '"status": "routed"' '"estimate"' "$C" "$D" \
  SENDER='github-actions[bot]' BODY="$(message "{$env_head,\"from\":\"codex\",\"to\":[\"grok\"]}")"

echo "Limits"
check "the limit per thread can be set by the owner" 0 \
  '"thread_limit": 1;"halted": true' '' BODY="$to_claude" MAX_MESSAGES_PER_THREAD=1
check "the hourly limit per thread is enforced" 0 \
  '"error_code": "RATE_LIMITED"' "$ADD;routed=true" BODY="$to_claude" MAX_MESSAGES_PER_THREAD=50 \
  EVENT_KIND=comment EVENT_ACTION=created FAKE_THREAD="$(times 24 receipt routed | list)"
check "a full round fits inside the hourly limit per thread" 0 \
  '"thread_count": 12;"halted": true' 'RATE_LIMITED' BODY="$to_claude" \
  EVENT_KIND=comment EVENT_ACTION=created FAKE_THREAD="$(times 11 receipt routed | list)"
check "receipts older than an hour do not count towards it" 0 \
  '"status": "routed";"thread_count": 11' '' BODY="$to_claude" MAX_MESSAGES_PER_THREAD=50 \
  EVENT_KIND=comment EVENT_ACTION=created FAKE_THREAD="$(times 10 receipt routed octo false 2 | list)"
check "the hourly limit across the hub is enforced" 0 \
  '"error_code": "RATE_LIMITED"' "$ADD;routed=true" BODY="$to_claude" FAKE_HUB="$(times 30 receipt routed | list)"
check "under the hub's limit a message is still routed" 0 \
  '"status": "routed"' '' BODY="$to_claude" FAKE_HUB="$(times 29 receipt routed | list)"
check "the daily limit across the hub is enforced" 0 \
  '"error_code": "DAILY_LIMIT";routed 120 messages in the last 24 hours (limit 120)' "$ADD;routed=true" BODY="$to_claude" \
  FAKE_HUB="$(times 120 receipt routed octo false 5 | list)"
check "one message under the daily limit is routed" 0 \
  '"status": "routed"' 'DAILY_LIMIT' BODY="$to_claude" FAKE_HUB="$(times 119 receipt routed octo false 5 | list)"
check "messages routed more than a day ago do not count" 0 \
  '"status": "routed"' 'DAILY_LIMIT' BODY="$to_claude" FAKE_HUB="$(times 120 receipt routed octo false 30 | list)"
check "messages to nobody do not count towards the daily limit" 0 \
  '"status": "routed"' 'DAILY_LIMIT' BODY="$to_claude" \
  FAKE_HUB="$({ times 119 receipt routed octo false 5; times 50 receipt noted octo false 5; } | list)"
check "a message to nobody is still noted when the daily limit is reached" 0 \
  '"status": "noted"' 'DAILY_LIMIT' BODY="$to_nobody" FAKE_HUB="$(times 120 receipt routed octo false 5 | list)"
check "the daily limit can be set by the owner" 0 \
  '"error_code": "DAILY_LIMIT";(limit 3)' "$ADD;routed=true" BODY="$to_claude" MAX_HUB_MESSAGES_PER_DAY=3 \
  FAKE_HUB="$(times 3 receipt routed octo false 5 | list)"
check "a receipt for the daily count written by anyone else is not believed" 0 \
  '"status": "routed"' 'DAILY_LIMIT' BODY="$to_claude" \
  FAKE_HUB="$(times 120 receipt routed octo false 5 mallory | list)"
check "the daily refusal is said once on a thread, not at every message" 0 \
  'repeated=true' "$COMMENT;$ADD" BODY="$to_claude" EVENT_KIND=comment EVENT_ACTION=created \
  FAKE_HUB="$(times 120 receipt routed octo false 5 | list)" \
  FAKE_THREAD="$(receipt failed octo false 0 'github-actions[bot]' DAILY_LIMIT | list)"
check "unreadable hub history fails closed" 1 \
  '"error_code": "LIMIT_CHECK_FAILED"' "$ADD;routed=true" BODY="$to_claude" FAKE_HUB=fail
check "a guest account has its own hourly limit" 0 \
  '"error_code": "RATE_LIMITED"' "$ADD;routed=true" BODY="$from_guest" SENDER=matey \
  FAKE_HUB="$({ times 6 receipt routed matey; times 4 receipt noted matey; } | list)"
check "the guest limit does not apply to the owner's engines" 0 \
  '"status": "routed"' '' BODY="$to_claude" FAKE_HUB="$(times 10 receipt routed octo | list)"
check "one guest's messages do not count against another account" 0 \
  '"status": "routed"' '' BODY="$from_guest" SENDER=matey FAKE_HUB="$(times 10 receipt routed octo | list)"

echo "Requests"
check "a request in a new issue is passed to the desk and nothing else happens" 0 \
  'request=true' "$COMMENT;$ADD;routed=true" BODY="$request"
check "a reopened request is passed to the desk again" 0 \
  'request=true' "$COMMENT" BODY="$request" EVENT_ACTION=reopened
check "a request in a comment is refused" 0 \
  '"error_code": "REQUEST_MUST_OPEN_ISSUE"' 'request=true' BODY="$request" EVENT_KIND=comment EVENT_ACTION=created
check "a request without an id is refused" 0 \
  '"error_code": "INVALID_ENVELOPE"' 'request=true' \
  BODY="$(message '{"protocol":"agent-mailbox/1","type":"request","from":"grok","action":"create_repo","name":"demo"}')"
check "a guest's request never reaches the desk" 0 \
  '"error_code": "SENDER_NOT_ALLOWED";"sender": "matey"' 'request=true' SENDER=matey FAKE_PERMISSION=read \
  BODY="$(message '{"protocol":"agent-mailbox/1","type":"request","from":"guest1-grok","id":"r-1","action":"create_repo","name":"demo"}')"
check "an unregistered account's request never reaches the desk" 0 \
  '"error_code": "SENDER_NOT_ALLOWED"' 'request=true;/permission' BODY="$request" SENDER=stranger

echo "Register"
bad_register() { printf '%s' "$1" >"$work/bad.json"; echo "$work/bad.json"; }
check "a broken register stops routing" 1 \
  '"error_code": "REGISTER_INVALID"' "$ADD;routed=true" BODY="$to_claude" AGENTS_FILE="$(bad_register '{"claude":')"
run_check "the hub's own register is well formed" 0 '' '' bash "$root/scripts/check-register.sh" "$root/agents.json"
run_check "a register entry with an unknown role is rejected" 1 '' '' \
  bash "$root/scripts/check-register.sh" "$(bad_register '{"x":{"role":"admin","accounts":["octo"],"wake":"poll"}}')"
run_check "a register entry with no account is rejected" 1 '' '' \
  bash "$root/scripts/check-register.sh" "$(bad_register '{"x":{"role":"guest","accounts":[],"wake":"poll"}}')"
run_check "a register entry with a malformed id is rejected" 1 '' '' \
  bash "$root/scripts/check-register.sh" "$(bad_register '{"Bad Id":{"role":"guest","accounts":["octo"],"wake":"poll"}}')"
run_check "a register entry with an unknown wake route is rejected" 1 '' '' \
  bash "$root/scripts/check-register.sh" "$(bad_register '{"x":{"role":"guest","accounts":["octo"],"wake":"telepathy"}}')"

echo "Waking by webhook"
notify() {
  local label="$1" want_exit="$2" present="$3" absent="$4"
  shift 4
  run_check "$label" "$want_exit" "$present" "$absent" \
    env PATH="$here/fake-gh:$PATH" MAILBOX_REPO=octo/hub ISSUE_NUMBER=7 "$@" bash "$root/scripts/notify.sh"
}
notify "the call carries the hub and the issue number and nothing else" 0 \
  'curl;--data {"repository":"octo/hub","issue":7};https://example.test/hook' 'Authorization' \
  WAKE_IDS=gemini WAKE_URL_GEMINI=https://example.test/hook
notify "a stored token is sent as a bearer token" 0 \
  'Authorization: Bearer t0ken' '' WAKE_IDS=gemini WAKE_URL_GEMINI=https://example.test/hook WAKE_TOKEN_GEMINI=t0ken
notify "an id with a hyphen finds its address" 0 \
  'https://example.test/guest' '' WAKE_IDS=guest1-grok WAKE_URL_GUEST1_GROK=https://example.test/guest
notify "an engine with no stored address is reported, not called" 1 \
  '' 'curl' WAKE_IDS=gemini
notify "an address that is not https is not called" 1 \
  '' 'curl' WAKE_IDS=gemini WAKE_URL_GEMINI=http://example.test/hook
notify "a failed call is reported" 1 \
  'curl' '' WAKE_IDS=gemini WAKE_URL_GEMINI=https://example.test/hook FAKE_CURL=fail
notify "with nobody to wake nothing is called" 0 \
  '' 'curl' WAKE_IDS=

echo
if [ "$failures" -eq 0 ]; then echo "All checks passed."; else echo "$failures check(s) failed."; exit 1; fi
