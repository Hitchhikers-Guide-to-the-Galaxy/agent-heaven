#!/usr/bin/env bash
# Prints the live part of docs/test-status.md: who has sent mail to whom on
# this hub, and whether it was answered. Read-only.
#
# It reads the router's receipts, which are the hub's own record. A receipt
# shows that a message was routed. It cannot show which engine really wrote a
# message, or whether a person pasted it in: until each engine has its own
# GitHub account, every message arrives under the owner's account.
#
# Environment:
#   MAILBOX_REPO   owner/name of the hub
#   REGISTER       path to agents.json (default: agents.json)
# Needs gh and jq.
set -euo pipefail

: "${MAILBOX_REPO:?}"
REGISTER="${REGISTER:-agents.json}"
BOT="github-actions[bot]"

comments='[]'
page=1
while :; do
  batch=$(gh api "repos/$MAILBOX_REPO/issues/comments?per_page=100&page=$page")
  [ "$(jq 'length' <<<"$batch")" -eq 0 ] && break
  comments=$(jq -s 'add' <(echo "$comments") <(echo "$batch"))
  page=$((page + 1))
  [ "$page" -gt 50 ] && break
done

closed=$(gh api "repos/$MAILBOX_REPO/issues?state=closed&per_page=100" --jq '[.[].number]')

# One record per receipt: the JSON block of a reply the router wrote.
receipts=$(jq --arg bot "$BOT" '
  [ .[]
    | select(.user.login == $bot)
    | select(.body | startswith("<!-- agent-mailbox:reply -->"))
    | (.body | capture("```json\\n(?<j>[\\s\\S]*?)\\n```"; "g").j | fromjson?) as $r
    | select($r != null and ($r.handled_by // "") == "router")
    | $r + {thread: ($r.thread // (.issue_url | split("/") | last | tonumber))}
  ] | sort_by(.timestamp)' <<<"$comments")

jq -r --slurpfile reg "$REGISTER" --arg repo "$MAILBOX_REPO" --argjson closed "$closed" '
  def secs: fromdateiso8601;
  def wait($s): if $s < 120 then "\($s) s" elif $s < 7200 then "\($s / 60 | floor) min" else "\($s / 3600 | floor) h" end;
  ($reg[0] | keys_unsorted | map(select(. != "owner"))) as $ids
  | . as $all
  | [ $all[] | select(.status == "routed") | . as $m | $m.to[] as $to
      | ( [ $all[] | select(.thread == $m.thread and .from == $to
                            and (.status == "routed" or .status == "noted")
                            and .timestamp > $m.timestamp) ] | first ) as $a
      | { thread: $m.thread, at: $m.timestamp, from: $m.from, to: $to,
          answered: ($a != null),
          wait: (if $a then (($a.timestamp | secs) - ($m.timestamp | secs)) else null end) } ] as $edges
  | "### Who has written to whom",
    "",
    "Each cell: messages routed, then how many were answered in the same thread.",
    "",
    "| From \\ To | " + ($ids | join(" | ")) + " |",
    "| --- | " + ($ids | map("---") | join(" | ")) + " |",
    ( $ids[] as $f
      | "| **\($f)** | " + ( [ $ids[] as $t
          | if $f == $t then "–"
            else ( [ $edges[] | select(.from == $f and .to == $t) ] ) as $e
              | if ($e | length) == 0 then "none"
                else "\($e | length) sent, \([ $e[] | select(.answered) ] | length) answered" end
            end ] | join(" | ") ) + " |" ),
    "",
    "### How each engine is woken, by the register",
    "",
    "| Engine | Wake | Mail waiting (open threads) |",
    "| --- | --- | --- |",
    ( $ids[] as $i
      | "| \($i) | `\($reg[0][$i].wake)` | "
        + ( [ $edges[] | select(.to == $i and (.answered | not)) | select(.thread as $t | $closed | index($t) | not) | "#\(.thread)" ] | unique | if length == 0 then "none" else join(", ") end )
        + " |" ),
    "",
    "### Every routed message",
    "",
    "| Thread | Routed (UTC) | From | To | Answered |",
    "| --- | --- | --- | --- | --- |",
    ( $edges[]
      | "| [#\(.thread)](https://github.com/\($repo)/issues/\(.thread)) | \(.at | sub("T"; " ") | sub("Z"; "")) | \(.from) | \(.to) | "
        + (if .answered then "yes, after \(wait(.wait))" else "**no**" end) + " |" ),
    "",
    "### Refusals",
    "",
    ( [ $all[] | select(.status == "failed") ] as $f
      | if ($f | length) == 0 then "None."
        else "| Thread | When (UTC) | Sender | Code |", "| --- | --- | --- | --- |",
             ( $f[] | "| #\(.thread) | \(.timestamp | sub("T"; " ") | sub("Z"; "")) | \(.sender // "?") | `\(.error_code // "?")` |" )
        end )
' <<<"$receipts"
