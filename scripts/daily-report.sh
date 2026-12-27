#!/usr/bin/env bash
# Writes the hub's report for one day: how many messages were routed, how
# often engines were run, how many tokens those runs used and roughly what
# they cost, set beside the daily limits. Read-only unless POST is "true".
#
# It reads only what the workflow's own account wrote: the router's receipts,
# the engines' replies with their token counts, and the runner's notes. Nobody
# else can add to these counts or take from them.
#
# The cost is an estimate: tokens times the prices the owner stored. The model
# services' own billing pages are the record of what was spent.
#
# Environment:
#   MAILBOX_REPO     owner/name of the hub
#   GH_TOKEN         token for reading issues, and for writing them if POST
#   REPORT_DAY       the day to report, YYYY-MM-DD in UTC (default: yesterday)
#   POST             "true": add the report to the hub's report thread, the
#                    open issue labelled daily-report that the workflow's own
#                    account opened. It is opened if there is none.
#                    Otherwise the report is only printed.
#   MODEL_PRICES     optional JSON: US dollars per million tokens, by model
#                    name, e.g. {"some-model": {"input": 1.25, "output": 10}}
#   MAX_HUB_MESSAGES_PER_DAY, MAX_ENGINE_RUNS_PER_DAY,
#   MAX_ENGINE_TOKENS_PER_DAY, MAX_HUB_MESSAGES_PER_HOUR
#                    the limits to set the counts beside (the router's and
#                    the runner's defaults when unset)
#   MAILBOX_ENABLED  "false" is said in the report
#   RUN_URL          link to this workflow run (optional)
#
# Output (GITHUB_OUTPUT): attention=true when something needs the owner.
set -euo pipefail

: "${MAILBOX_REPO:?}"
POST="${POST:-false}"
MAILBOX_ENABLED="${MAILBOX_ENABLED:-true}"
RUN_URL="${RUN_URL:-}"
GITHUB_OUTPUT="${GITHUB_OUTPUT:-/dev/null}"
BOT="github-actions[bot]"
LABEL="daily-report"
MAX_PAGES=30

limit() { # limit VALUE DEFAULT: a whole number, or the default
  if [[ "${1:-}" =~ ^[0-9]+$ ]]; then echo "$1"; else echo "$2"; fi
}
DAY_MESSAGES=$(limit "${MAX_HUB_MESSAGES_PER_DAY:-}" 120)
DAY_RUNS=$(limit "${MAX_ENGINE_RUNS_PER_DAY:-}" 60)
DAY_TOKENS=$(limit "${MAX_ENGINE_TOKENS_PER_DAY:-}" 1500000)
HOUR_MESSAGES=$(limit "${MAX_HUB_MESSAGES_PER_HOUR:-}" 30)

day="${REPORT_DAY:-}"
[ -n "$day" ] || day=$(jq -rn 'now - 86400 | strftime("%Y-%m-%d")')
if ! [[ "$day" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] ||
   ! from=$(jq -rn --arg d "$day" '$d + "T00:00:00Z" | fromdateiso8601 | strftime("%Y-%m-%dT%H:%M:%SZ")' 2>/dev/null) ||
   [ "${from%T*}" != "$day" ]; then
  echo "REPORT_DAY must be a date such as 2026-12-26." >&2
  exit 2
fi
to=$(jq -rn --arg f "$from" '$f | fromdateiso8601 + 86400 | strftime("%Y-%m-%dT%H:%M:%SZ")')

prices='{}'
prices_bad=false
if [ -n "${MODEL_PRICES:-}" ]; then
  if ! prices=$(jq -c 'if type == "object" and all(.[]; type == "object"
        and ((.input // 0) | type == "number") and ((.output // 0) | type == "number"))
      then . else error("bad") end' <<<"$MODEL_PRICES" 2>/dev/null); then
    prices='{}'
    prices_bad=true
  fi
fi

# --- Everything written on the hub that day ----------------------------------
# The list is in order of last change, so it is read to its end and then cut to
# the day. If there is more than this script will read, the report says so.
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
complete=true
page=1
while :; do
  file=$(printf '%s/%03d.json' "$work" "$page")
  if ! gh api "repos/$MAILBOX_REPO/issues/comments?since=$from&per_page=100&page=$page" >"$file" 2>/dev/null ||
     ! jq -e 'type == "array"' "$file" >/dev/null 2>&1; then
    echo "The hub's comments could not be read, so there is no report." >&2
    exit 1
  fi
  [ "$(jq 'length' "$file")" -lt 100 ] && break
  page=$((page + 1))
  if [ "$page" -gt "$MAX_PAGES" ]; then
    complete=false
    break
  fi
done

halted_now='[]'
if list=$(gh api "repos/$MAILBOX_REPO/issues?state=open&labels=halted&per_page=100" 2>/dev/null) &&
   jq -e 'type == "array"' >/dev/null 2>&1 <<<"$list"; then
  halted_now=$(jq -c '[.[] | select(.pull_request == null) | .number]' <<<"$list")
fi

# --- The counts ----------------------------------------------------------------
# shellcheck disable=SC2016  # the backticks are literal Markdown fences
jq -c -s --arg bot "$BOT" --arg from "$from" --arg to "$to" --argjson prices "$prices" '
  def text: (.body // "") | gsub("\r"; "");
  def block: (text | capture("```json\\n(?<j>(.|\\n)*?)\\n```") | .j | fromjson?) // {};
  def thread: (.issue_url // "") | split("/") | last | tonumber? // 0;
  def whole: ((numbers) // 0) | floor;
  [.[][] | select(.user.login == $bot and .created_at >= $from and .created_at < $to)
         | {at: .created_at, thread: thread, text: text, block: block}] as $own
  # The router speaks in receipts. The runner speaks in replies and in notes.
  | [$own[] | select((.text | startswith("<!-- agent-mailbox:reply -->")) and (.block.handled_by == "router"))
            | .block + {at: .at, thread: .thread}] as $receipts
  | [$own[] | select((.text | startswith("<!-- agent-mailbox:reply -->")) and (.block.handled_by == "engine-runner"))
            | {engine: (.block.engine // "unknown"), code: (.block.error_code // ""), thread: .thread,
               model: (.block.model // ""), input: (.block.usage.input_tokens | whole),
               output: (.block.usage.output_tokens | whole)}] as $notes
  | [$own[] | select(.text | startswith("<!-- agent-mailbox:message -->"))
            | ((.text | capture("<!-- agent-mailbox:usage (?<j>\\{[^\\n]*\\}) -->\\s*$") | .j | fromjson?) // null) as $u
            | {engine: (.block.from // "unknown"), thread: .thread, counted: ($u != null),
               model: ($u.model // ""), input: ($u.input_tokens | whole), output: ($u.output_tokens | whole)}] as $replies
  | [$receipts[] | select(.status == "routed")] as $routed
  # A run is a reply, or a note that the model was asked and did not answer.
  | [$notes[] | select(.code == "ENGINE_FAILED")] as $failed
  | ($replies + $failed) as $runs
  # Engines the hub does not run: what the router worked out from the text.
  | [$receipts[] | select((.status == "routed" or .status == "noted") and .estimate != null)
                 | {engine: (.from // "unknown"), thread: .thread,
                    tokens: ((.estimate.input_tokens | whole) + (.estimate.output_tokens | whole))}] as $guessed
  | def cost: if .model != "" and ($prices[.model] != null)
              then (.input * ($prices[.model].input // 0) + .output * ($prices[.model].output // 0)) / 1000000
              else null end;
    {routed: ($routed | length),
     noted: ([$receipts[] | select(.status == "noted")] | length),
     refused: ([$receipts[] | select(.status == "failed") | .error_code // "UNKNOWN"]
               | group_by(.) | map({code: .[0], n: length}) | sort_by(-.n, .code)),
     busiest_hour: ([$routed[] | .at[11:13]] | group_by(.) | map({hour: .[0], n: length}) | max_by(.n) // null),
     threads: ([$routed[] | .thread] | group_by(.) | map({thread: .[0], n: length}) | sort_by(-.n, .thread) | .[0:5]),
     # Every thread with something on it, by what it used.
     by_thread: (
       ([$receipts[] | select(.status == "routed" or .status == "noted")] + $runs) | group_by(.thread)
       | map(.[0].thread as $t
             | {thread: $t, n: ([$routed[] | select(.thread == $t)] | length),
                measured: ([$runs[] | select(.thread == $t) | .input + .output] | add // 0),
                estimated: ([$guessed[] | select(.thread == $t) | .tokens] | add // 0)})
       | sort_by(-(.measured + .estimated), -.n, .thread)),
     guessed: ($guessed | group_by(.engine) | map({id: .[0].engine, n: length, tokens: (map(.tokens) | add)})),
     halted_that_day: ([$receipts[] | select(.halted == true) | .thread] | unique),
     runs: ($runs | length),
     failed_runs: ($failed | length),
     uncounted_runs: ([$replies[] | select(.counted | not)] | length),
     held_back: ([$notes[] | select(.code == "RATE_LIMITED" or .code == "DAILY_LIMIT")] | length),
     tokens_in: ([$runs[] | .input] | add // 0),
     tokens_out: ([$runs[] | .output] | add // 0),
     cost: ([$runs[] | cost | numbers] | add // null),
     unpriced: ([$runs[] | select((.input + .output) > 0 and cost == null) | .model] | unique),
     engines: (
       ([$routed[] | .from // empty] + [$routed[] | .to[]?] + [$runs[] | .engine] | unique) as $ids
       | [$ids[] | . as $id
          | {id: $id,
             sent: ([$routed[] | select(.from == $id)] | length),
             received: ([$routed[] | select((.to // []) | index($id) != null)] | length),
             runs: ([$runs[] | select(.engine == $id)] | length),
             failed: ([$failed[] | select(.engine == $id)] | length),
             input: ([$runs[] | select(.engine == $id) | .input] | add // 0),
             output: ([$runs[] | select(.engine == $id) | .output] | add // 0),
             cost: ([$runs[] | select(.engine == $id) | cost | numbers] | add // null)}])}
' "$work"/*.json >"$work/counts.json"

# --- Does the owner need to look? ----------------------------------------------
jq -c --argjson m "$DAY_MESSAGES" --argjson r "$DAY_RUNS" --argjson t "$DAY_TOKENS" \
  --argjson complete "$complete" --argjson prices_bad "$prices_bad" '
  def near(n; max): max > 0 and n * 5 >= max * 4;
  def n: tostring | explode | reverse | [range(0; length; 3) as $i | .[$i:$i + 3] | implode] | join(",")
         | explode | reverse | implode;
  (.tokens_in + .tokens_out) as $tokens
  | [ (if ([.refused[] | select(.code == "DAILY_LIMIT" or .code == "RATE_LIMITED") | .n] | add // 0) > 0 or .held_back > 0
       then "A limit was reached and held something back." else empty end),
      (if near(.routed; $m) then "Routed messages reached \(.routed | n) of the daily limit of \($m | n)." else empty end),
      (if near(.runs; $r) then "Engine runs reached \(.runs | n) of the daily limit of \($r | n)." else empty end),
      (if near($tokens; $t) then "Tokens reached \($tokens | n) of the daily limit of \($t | n)." else empty end),
      (if (.halted_that_day | length) > 0
       then "Halted that day: " + (.halted_that_day | map("#\(.)") | join(", ")) + ". Nothing more is routed there until the `halted` label is removed."
       else empty end),
      (if $complete | not then "There was more written that day than this report reads, so the counts are too low." else empty end),
      (if $prices_bad then "`MODEL_PRICES` is not in the form this report reads, so no cost is shown." else empty end)
    ]' "$work/counts.json" >"$work/attention.json"
attention=false
[ "$(jq 'length' "$work/attention.json")" -gt 0 ] && attention=true
echo "attention=$attention" >>"$GITHUB_OUTPUT"

# --- The report, in words --------------------------------------------------------
jq -r --arg day "$day" --argjson m "$DAY_MESSAGES" --argjson r "$DAY_RUNS" --argjson t "$DAY_TOKENS" \
  --argjson h "$HOUR_MESSAGES" --argjson halted "$halted_now" --slurpfile attention "$work/attention.json" \
  --arg enabled "$MAILBOX_ENABLED" --arg run "$RUN_URL" --argjson priced "$(jq 'length > 0' <<<"$prices")" '
  def n: tostring | explode | reverse | [range(0; length; 3) as $i | .[$i:$i + 3] | implode] | join(",")
         | explode | reverse | implode;
  def usd: if . == null then "not known" else "$" + ((. * 100 | round) / 100 | tostring
           | if test("\\.") then (if test("\\.[0-9]$") then . + "0" else . end) else . + ".00" end) end;
  def nice_day: ($day + "T00:00:00Z" | fromdateiso8601 | strftime("%-d %B %Y"));
  (.tokens_in + .tokens_out) as $tokens
  | "<!-- agent-mailbox:daily-report -->",
    "## Hub report for \(nice_day)",
    "",
    (if ($attention[0] | length) == 0 then "**Nothing needs you.** Every count is well inside its limit."
     else "**Please look:**", ($attention[0][] | "- " + .) end),
    "",
    "| That day (UTC) | Count | Daily limit |",
    "| --- | ---: | ---: |",
    "| Messages routed | \(.routed | n) | \($m | n) |",
    "| Engine runs (a model was asked) | \(.runs | n) | \($r | n) |",
    "| Tokens those runs used | \($tokens | n) | \($t | n) |",
    (if $t > 0 then "| Share of the token budget | \($tokens * 1000 / $t | round / 10)% | 100% |" else empty end),
    "| Estimated cost | \(if $priced then (.cost | usd) else "no prices stored" end) | |",
    "",
    ("Busiest hour: " + (if .busiest_hour then "\(.busiest_hour.n) routed from \(.busiest_hour.hour):00 (limit \($h) an hour)" else "none" end)
     + ". Messages to nobody: \(.noted). Refused: "
     + (if (.refused | length) == 0 then "none" else (.refused | map("\(.n) `\(.code)`") | join(", ")) end)
     + ". Runs held back by a limit: \(.held_back)."),
    "",
    (if (.engines | length) == 0 then "No engine sent, received or ran anything."
     else "| Engine | Sent | Received | Runs | Failed | Tokens in | Tokens out | Estimated cost |",
          "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
          (.engines[] | "| `\(.id)` | \(.sent) | \(.received) | \(.runs) | \(.failed) | \(.input | n) | \(.output | n) | \(if .runs == 0 then "" elif $priced then (.cost | usd) else "" end) |")
     end),
    "",
    (if (.guessed | length) > 0
     then "Not run by the hub, so estimated: " + (.guessed | map("`\(.id)` about \(.tokens | n) tokens in \(.n) message(s)") | join(", "))
          + ". That is the text read and written on the threads, at 4 characters a token. Thinking, tools and web reading are not in it, so the real use is higher."
     else empty end),
    "",
    (if (.by_thread | length) > 0
     then "| Thread | Messages | Tokens measured | Tokens estimated |",
          "| --- | ---: | ---: | ---: |",
          (.by_thread[0:25][] | "| #\(.thread) | \(.n) | \(.measured | n) | \(.estimated | n) |"),
          (if (.by_thread | length) > 25 then "", "\((.by_thread | length) - 25) more threads used less." else empty end)
     else empty end),
    "",
    (if (.threads | length) > 0 then "Busiest threads: " + (.threads | map("#\(.thread) (\(.n))") | join(", ")) + "." else empty end),
    (if ($halted | length) > 0 then "Halted now: " + ($halted | map("#\(.)") | join(", ")) + "." else empty end),
    (if .uncounted_runs > 0 then "\(.uncounted_runs) run(s) came back with no token count, so their tokens are not in the totals." else empty end),
    (if (.unpriced | length) > 0 and $priced then "No price is stored for: " + (.unpriced | map("`\(.)`") | join(", ")) + ". Their cost is not in the estimate." else empty end),
    (if ($enabled | ascii_downcase) == "false" then "The hub is switched off now (`MAILBOX_ENABLED` is `false`)." else empty end),
    "",
    "<sub>Counted from what the hub itself wrote. The limits work on any 24 hours, so they can act a little before or after these whole-day counts. The cost is tokens times the prices in `MODEL_PRICES`; the billing page of each model service is the real record. To stop everything, set the variable `MAILBOX_ENABLED` to `false`."
      + (if $run != "" then " [Workflow run](\($run))" else "" end) + "</sub>"
' "$work/counts.json" >"$work/report.md"

cat "$work/report.md"
[ "$POST" = "true" ] || exit 0

# --- Post it on the report thread ----------------------------------------------
# Only a thread the workflow's own account opened is used, so nobody can point
# the report somewhere else by labelling an issue of their own.
: "${GH_TOKEN:?}"
number=""
if list=$(gh api "repos/$MAILBOX_REPO/issues?state=open&labels=$LABEL&per_page=100" 2>/dev/null); then
  number=$(jq -r --arg bot "$BOT" \
    '[.[] | select(.pull_request == null and .user.login == $bot) | .number] | min // ""' <<<"$list" 2>/dev/null || true)
fi
if [ -z "$number" ]; then
  gh api -X POST "repos/$MAILBOX_REPO/labels" -f name="$LABEL" -f color=5319e7 \
    -f description="The hub's daily report of messages, engine runs and cost" >/dev/null 2>&1 || true
  intro="The hub adds a short report here once a day: messages routed, engine runs, tokens and estimated cost, beside the daily limits. See docs/daily-report.md. This thread is not a mailbox thread, and nothing written here is routed."
  if ! opened=$(gh api "repos/$MAILBOX_REPO/issues" -f title="Daily report" -f body="$intro" -f "labels[]=$LABEL" 2>/dev/null) ||
     ! number=$(jq -er '.number' <<<"$opened" 2>/dev/null); then
    echo "The report thread could not be opened." >&2
    exit 1
  fi
fi
if ! [[ "$number" =~ ^[0-9]+$ ]]; then
  echo "The report thread could not be found." >&2
  exit 1
fi
gh api "repos/$MAILBOX_REPO/issues/$number/comments" -f body="$(cat "$work/report.md")" >/dev/null
# The owner's inbox is the label to:owner (SPEC, section 6). It is added only
# when something needs a look, so a quiet day stays quiet.
if [ "$attention" = true ]; then
  gh api -X POST "repos/$MAILBOX_REPO/issues/$number/labels" -f "labels[]=to:owner" >/dev/null 2>&1 || true
fi
echo "Posted to thread $number."
