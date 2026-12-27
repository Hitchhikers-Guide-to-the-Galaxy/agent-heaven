#!/usr/bin/env bash
# Runs scripts/daily-report.sh against a stand-in for GitHub, and checks what
# it would have counted and posted. Usage: bash tests/report.sh
# shellcheck disable=SC2016  # backticks and dollar signs in the expected text are literal
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root="$here/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
chmod +x "$here/fake-gh/gh"
failures=0
DAY=2026-12-20

# check LABEL EXPECTED_EXIT "must appear;..." "must not appear;..." [VAR=value ...]
# What is searched: the report as printed, the calls made, and the outputs.
check() {
  local label="$1" want_exit="$2" present="$3" absent="$4"
  shift 4
  export GH_LOG="$work/log" GITHUB_OUTPUT="$work/output"
  : >"$GH_LOG"
  : >"$GITHUB_OUTPUT"
  rm -f "$GH_LOG.labels"
  env PATH="$here/fake-gh:$PATH" GH_TOKEN=mailbox MAILBOX_REPO=octo/hub REPORT_DAY="$DAY" \
    FAKE_HUB="@$work/hub.json" "$@" bash "$root/scripts/daily-report.sh" >"$work/printed" 2>&1
  local got_exit=$? seen ok=true part
  seen=$(cat "$work/printed" "$GH_LOG" "$GITHUB_OUTPUT")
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
    sed 's/^/        /' <<<"$seen" | cut -c1-300
    failures=$((failures + 1))
  fi
}

# written LOGIN TIME THREAD BODY: a comment as GitHub would list it. TIME is
# HH:MM on the day of the report, or a whole timestamp.
written() {
  local at="$2"
  [[ "$at" == *T* ]] || at="${DAY}T$at:00Z"
  jq -c -n --arg login "$1" --arg at "$at" --arg url "https://example.test/repos/octo/hub/issues/$3" --arg body "$4" \
    '{user: {login: $login}, created_at: $at, issue_url: $url, body: $body}'
}
# receipt TIME THREAD JSON [LOGIN]: one of the hub's replies holding that JSON.
receipt() {
  # shellcheck disable=SC2016  # the backticks are literal Markdown fences
  written "${4:-github-actions[bot]}" "$1" "$2" "$(printf '<!-- agent-mailbox:reply -->\n**x**: text\n\n```json\n%s\n```\n' "$3")"
}
routed() { # routed TIME THREAD FROM TO_JSON [HALTED] [LOGIN]
  receipt "$1" "$2" "$(jq -n --arg from "$3" --argjson to "$4" --argjson halted "${5:-false}" \
    '{status: "routed", handled_by: "router", from: $from, to: $to, halted: $halted}')" "${6:-}"
}
refused() { receipt "$1" "$2" "$(jq -n --arg code "$3" '{status: "failed", handled_by: "router", error_code: $code}')"; }
# reply TIME THREAD ENGINE [MODEL TOKENS_IN TOKENS_OUT] [LOGIN]: a reply the hub posted for an engine.
reply() {
  local usage=""
  # shellcheck disable=SC2016  # the backticks are literal Markdown fences
  [ -n "${4:-}" ] && usage=$(printf '\n<!-- agent-mailbox:usage %s -->' \
    "$(jq -c -n --arg e "$3" --arg m "$4" --argjson i "$5" --argjson o "$6" '{engine: $e, model: $m, input_tokens: $i, output_tokens: $o}')")
  # shellcheck disable=SC2016  # the backticks are literal Markdown fences
  written "${7:-github-actions[bot]}" "$1" "$2" "$(printf '<!-- agent-mailbox:message -->\n```json\n{"protocol": "agent-mailbox/1", "type": "message", "from": "%s", "to": []}\n```\nSome text.%s' "$3" "$usage")"
}
# note TIME THREAD ENGINE CODE [MODEL TOKENS_IN TOKENS_OUT]: the runner's note that an engine did not answer.
note() {
  receipt "$1" "$2" "$(jq -n --arg e "$3" --arg code "$4" --arg m "${5:-}" --argjson i "${6:-0}" --argjson o "${7:-0}" \
    '{status: "failed", handled_by: "engine-runner", engine: $e, error_code: $code}
     + if $m != "" then {model: $m, usage: {input_tokens: $i, output_tokens: $o}} else {} end')"
}
list() { jq -c -s '.'; }
THREAD='[{"number": 7, "user": {"login": "github-actions[bot]"}}]'
POSTED="/issues/7/comments -f body=<!-- agent-mailbox:daily-report -->"
OPENED="/issues -f title=Daily report"
FLAGGED="issues/7/labels -f labels[]=to:owner"

# An ordinary day: three threads, two engines run by the hub, one failure.
{
  routed 09:05 3 grok '["gemini","codex"]'
  reply 09:06 3 gemini flash-test 4000 500
  routed 09:06 3 gemini '["grok"]'
  reply 09:07 3 codex astra-test 6000 1500
  routed 09:07 3 codex '["grok"]'
  routed 09:40 4 claude '["gemini"]'
  note 09:41 4 gemini ENGINE_FAILED flash-test 3000 0
  routed 14:10 5 grok '["codex"]'
  reply 14:11 5 codex
  routed 14:11 5 codex '[]' | jq -c '.body |= sub("\"routed\""; "\"noted\"")'
  refused 14:20 5 INVALID_ENVELOPE
  # Not that day, not the hub's own, or not a count: none of these is counted.
  routed "2026-12-19T23:59:00Z" 3 grok '["gemini"]'
  routed "2026-12-21T00:00:00Z" 3 grok '["gemini"]'
  routed 10:00 3 grok '["gemini"]' false mallory
  reply 10:01 3 gemini flash-test 900000 900000 mallory
  written octo 10:02 3 "Thanks, looks good."
  written "github-actions[bot]" 10:03 9 "<!-- agent-mailbox:daily-report -->\nAn earlier report."
} | list >"$work/hub.json"
PRICES='{"flash-test": {"input": 1, "output": 10}, "astra-test": {"input": 2, "output": 20}}'

echo "What is counted"
check "routed messages, runs and tokens are counted for that day only" 0 \
  '## Hub report for 20 December 2026;| Messages routed | 5 | 120 |;| Engine runs (a model was asked) | 4 | 60 |;| Tokens those runs used | 15,000 | 1,500,000 |' ''
check "the busiest hour, messages to nobody and refusals are named" 0 \
  'Busiest hour: 4 routed from 09:00 (limit 30 an hour). Messages to nobody: 1. Refused: 1 `INVALID_ENVELOPE`. Runs held back by a limit: 0.' ''
check "each engine has its own line" 0 \
  '| `gemini` | 1 | 2 | 2 | 1 | 7,000 | 500 |;| `codex` | 1 | 2 | 2 | 0 | 6,000 | 1,500 |;| `grok` | 2 | 2 | 0 | 0 | 0 | 0 |;| `claude` | 1 | 0 | 0 | 0 | 0 | 0 |' ''
check "the busiest threads are listed" 0 'Busiest threads: #3 (3), #4 (1), #5 (1).' ''
check "a run that came back with no count is said to be missing from the totals" 0 \
  '1 run(s) came back with no token count' ''
check "a quiet day asks nothing of the owner" 0 '**Nothing needs you.**;attention=false' 'Please look'
check "nothing written by another account is counted" 0 '| Messages routed | 5 |' '1,815,000;900,000'
check "without prices the cost is left out, not guessed" 0 '| Estimated cost | no prices stored | |' '$'
check "with prices the cost is worked out for each model" 0 \
  '| Estimated cost | $0.05 | |;| `gemini` | 1 | 2 | 2 | 1 | 7,000 | 500 | $0.01 |;| `codex` | 1 | 2 | 2 | 0 | 6,000 | 1,500 | $0.04 |' '' \
  MODEL_PRICES="$PRICES"
check "a model with no price is named, and left out of the estimate" 0 \
  'No price is stored for: `astra-test`.;| Estimated cost | $0.01 | |' '' MODEL_PRICES='{"flash-test": {"input": 1, "output": 10}}'
check "prices that cannot be read are reported, and nothing is guessed" 0 \
  '`MODEL_PRICES` is not in the form this report reads;attention=true;no prices stored' '' MODEL_PRICES='[1, 2'
check "the owner's own limits are the ones shown" 0 '| Messages routed | 5 | 40 |;| Engine runs (a model was asked) | 4 | 10 |;(limit 6 an hour)' '' \
  MAX_HUB_MESSAGES_PER_DAY=40 MAX_ENGINE_RUNS_PER_DAY=10 MAX_HUB_MESSAGES_PER_HOUR=6

jq -c '.[]' "$work/hub.json" | cat - <(
  receipt 15:00 3 '{"status":"routed","handled_by":"router","from":"grok","to":["owner"],"estimate":{"input_tokens":3000,"output_tokens":200}}'
  receipt 15:01 3 '{"status":"routed","handled_by":"router","from":"grok","to":["owner"],"estimate":{"input_tokens":9000000,"output_tokens":0}}' mallory
) | list >"$work/guess.json"
check "an engine the hub does not run is estimated, apart from the measured total" 0 \
  'estimated: `grok` about 3,200 tokens in 1 message(s);| #3 | 4 | 12,000 | 3,200 |;| Tokens those runs used | 15,000 |' '9,0' FAKE_HUB="@$work/guess.json"
check "each thread's use and the share of the budget are shown" 0 \
  '| #3 | 3 | 12,000 | 0 |;| #4 | 1 | 3,000 | 0 |;| Share of the token budget | 1% | 100% |' ''

echo "When the owner is asked to look"
check "a count at four fifths of its limit is flagged" 0 \
  'Please look;Routed messages reached 5 of the daily limit of 6.;Engine runs reached 4 of the daily limit of 5.;Tokens reached 15,000 of the daily limit of 18,000.;attention=true' '' \
  MAX_HUB_MESSAGES_PER_DAY=6 MAX_ENGINE_RUNS_PER_DAY=5 MAX_ENGINE_TOKENS_PER_DAY=18000
{ cat "$work/hub.json" | jq -c '.[]'; refused 15:00 5 DAILY_LIMIT; note 15:01 5 codex DAILY_LIMIT; routed 16:00 6 grok '["claude"]' true; } | list >"$work/busy.json"
check "a limit that held something back is flagged" 0 \
  'A limit was reached and held something back.;Runs held back by a limit: 1.;1 `DAILY_LIMIT`;attention=true' '' FAKE_HUB="@$work/busy.json"
check "a run a limit held back is not counted as a run" 0 '| Engine runs (a model was asked) | 4 |' '' FAKE_HUB="@$work/busy.json"
check "a thread halted that day is named" 0 'Halted that day: #6.' '' FAKE_HUB="@$work/busy.json"
check "threads that are halted now are listed" 0 'Halted now: #12, #15.' '' \
  FAKE_HALTED='[{"number": 12}, {"number": 15}, {"number": 16, "pull_request": {}}]'
check "a switched-off hub is said to be off" 0 'The hub is switched off now' '' MAILBOX_ENABLED=false
check "a day with nothing on it still gets a report" 0 \
  '| Messages routed | 0 | 120 |;Busiest hour: none.;No engine sent, received or ran anything.;attention=false' '' FAKE_HUB='[]'

echo "Where the report goes"
check "by default it is printed and nothing is written" 0 '## Hub report' "$POSTED;$OPENED;-X POST"
check "it is added to the hub's own report thread" 0 "$POSTED;Posted to thread 7." "$OPENED;$FLAGGED" \
  POST=true FAKE_REPORT_THREAD="$THREAD"
check "the report thread is opened when there is none" 0 "$OPENED;labels[]=daily-report;$POSTED" '' POST=true
check "a thread somebody else labelled is not used" 0 "$OPENED" '/issues/99/' \
  POST=true FAKE_REPORT_THREAD='[{"number": 99, "user": {"login": "mallory"}}]'
check "the thread is put in the owner's inbox only when something needs a look" 0 "$POSTED;$FLAGGED" '' \
  POST=true FAKE_REPORT_THREAD="$THREAD" FAKE_HUB="@$work/busy.json"
check "nothing in the report can be taken for a message" 0 "$POSTED" 'agent-mailbox:message -->;agent-mailbox:reply -->' \
  POST=true FAKE_REPORT_THREAD="$THREAD"

echo "When it cannot be done"
check "unreadable hub history gives no report and posts nothing" 1 'could not be read' "$POSTED;## Hub report" POST=true FAKE_HUB=fail
check "a date that is not a date is refused" 2 'REPORT_DAY must be a date' 'gh api' REPORT_DAY=2026-13-45
check "a report thread that cannot be opened is an error" 1 'could not be opened' "$POSTED" POST=true FAKE_OPEN=fail
{ for i in $(seq 1 100); do written octo 08:00 3 "chatter $i"; done; } | list >"$work/full.json"
check "more than it will read is said, not hidden" 0 \
  'more written that day than this report reads;attention=true' '' FAKE_HUB="@$work/full.json" FAKE_ALL_PAGES=true

echo
if [ "$failures" -eq 0 ]; then echo "All checks passed."; else echo "$failures check(s) failed."; exit 1; fi
