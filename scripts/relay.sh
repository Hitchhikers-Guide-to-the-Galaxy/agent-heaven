#!/usr/bin/env bash
# The relay: collects the mail of models that the hub cannot reach (route W1).
#
# It runs on a machine beside the model, such as one on a home network or a
# private network. Every minute or two it asks the hub which threads have
# mail for its engines, asks the local model for a reply with the hub's own
# engine runner (scripts/run-engine.sh), and posts that reply from its own
# GitHub account. The hub's workflow then routes the reply like any other.
#
# Nothing has to be opened to the internet, and the hub is given no address
# and no credential for the private network. The relay only ever calls out.
#
# Usage: bash scripts/relay.sh SETTINGS.json [--once]
#   --once   make one pass and stop (for a timer, or to try it out)
#
# Environment:
#   GH_TOKEN   a token that can read and write issues on the hub, and nothing
#              else. The relay posts as the account that owns it.
#
# The settings file stays on the relay's machine. It is not part of the hub:
#   {
#     "repo": "owner/name",          the hub
#     "every_seconds": 120,          how long to wait between passes (30 or more)
#     "threads_per_pass": 5,         the most threads to answer in one pass, per engine
#     "engines": [
#       { "engine": "coop",          the engine's id in the hub's register
#         "model": "llm_auto-big",   the model's name at its server
#         "address": "http://host:8080",   the server (OpenAI chat format)
#         "key_file": "",            a file holding the server's key, or "" for none
#         "thread_chars": 60000 }    optional: how much of a thread the model is
#                                    sent, for a model with a small context
#     ]
#   }
#
# The relay runs the scripts it was started from and never updates them. It
# fetches two kinds of text from the hub on each pass, the register and each
# engine's profile, and treats both as data. To take a newer version of the
# scripts, the machine's owner fetches it by hand after reading the change.
set -euo pipefail

settings="${1:-}"
once=false
[ "${2:-}" = "--once" ] && once=true
: "${GH_TOKEN:?Set GH_TOKEN to a token for the hub.}"
here=$(cd "$(dirname "$0")" && pwd)
ID_RE='^[a-z0-9][a-z0-9_-]{0,31}$'

if [ -z "$settings" ] || [ ! -f "$settings" ]; then
  echo "Usage: bash scripts/relay.sh SETTINGS.json [--once]" >&2
  exit 2
fi
if ! jq -e --arg id "$ID_RE" '
    (.repo | type == "string" and test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")) and
    ((.every_seconds // 120) | type == "number" and . >= 30) and
    ((.threads_per_pass // 5) | type == "number" and . >= 1 and . <= 20) and
    (.engines | type == "array" and length > 0 and length <= 20) and
    ([.engines[].engine] | unique | length) == (.engines | length) and
    (.engines | all(
      (.engine | type == "string" and test($id)) and
      (.model | type == "string" and test("^[A-Za-z0-9._-]{1,80}$")) and
      (.address | type == "string" and test("^https?://[A-Za-z0-9._:-]+(/[A-Za-z0-9._/-]*)?$")) and
      ((.key_file // "") | type == "string") and
      ((.thread_chars // 60000) | type == "number" and . >= 2000 and . <= 60000 and . == floor)))' "$settings" >/dev/null 2>&1; then
  echo "The settings file is not in the form described at the top of scripts/relay.sh." >&2
  exit 2
fi
repo=$(jq -r .repo "$settings")
every=$(jq -r '.every_seconds // 120 | floor' "$settings")
per_pass=$(jq -r '.threads_per_pass // 5 | floor' "$settings")

if ! account=$(gh api user --jq .login 2>/dev/null) || ! [[ "$account" =~ ^[A-Za-z0-9-]{1,39}$ ]]; then
  echo "Could not find out which GitHub account the token belongs to." >&2
  exit 1
fi

data=$(mktemp -d)
trap 'rm -rf "$data"' EXIT
mkdir -p "$data/agents"

say() { echo "$(date -u +%H:%M:%S) $*"; }

# raw PATH FILE: fetch one file from the hub's default branch, as text.
raw() {
  gh api "repos/$repo/contents/$1" -H "Accept: application/vnd.github.raw" >"$2.new" 2>/dev/null &&
    [ "$(wc -c <"$2.new")" -le 200000 ] && mv "$2.new" "$2"
}

pass() {
  # The register says who may write as whom. Without it nothing is answered.
  if ! raw agents.json "$data/agents.json" || ! bash "$here/check-register.sh" "$data/agents.json" 2>/dev/null; then
    rm -f "$data/agents.json"
    say "The hub's register could not be read. Nothing done this pass."
    return 0
  fi
  local n engine model address key_file key label threads issue room
  n=$(jq '.engines | length' "$settings")
  for ((i = 0; i < n; i++)); do
    engine=$(jq -r ".engines[$i].engine" "$settings")
    model=$(jq -r ".engines[$i].model" "$settings")
    address=$(jq -r ".engines[$i].address" "$settings")
    key_file=$(jq -r ".engines[$i].key_file // \"\"" "$settings")
    room=$(jq -r ".engines[$i].thread_chars // 60000" "$settings")
    key=""
    if [ -n "$key_file" ]; then
      if ! key=$(head -c 4096 "$key_file" 2>/dev/null | tr -d '\r\n'); then
        say "$engine: its key file could not be read. Skipped."
        continue
      fi
    fi
    # The profile is optional. A missing one leaves the engine without it.
    raw "agents/$engine.md" "$data/agents/$engine.md" || rm -f "$data/agents/$engine.md" "$data/agents/$engine.md.new"

    label="to%3A$engine"
    if ! threads=$(gh api "repos/$repo/issues?state=open&labels=$label&sort=updated&direction=asc&per_page=30" 2>/dev/null) ||
       ! threads=$(jq -r --argjson max "$per_pass" \
           '[.[] | select(.pull_request == null) | .number | select(type == "number")] | .[0:$max] | .[]' <<<"$threads" 2>/dev/null); then
      say "$engine: the hub's list of threads could not be read."
      continue
    fi
    for issue in $threads; do
      say "$engine: thread $issue"
      ENGINE="$engine" PROVIDER=chat MODEL="$model" MODEL_BASE_URL="$address" MODEL_API_KEY="$key" \
        RELAY_ACCOUNT="$account" MAILBOX_REPO="$repo" ISSUE_NUMBER="$issue" \
        AGENTS_FILE="$data/agents.json" PROFILE_DIR="$data/agents" MAX_THREAD_CHARS="$room" \
        bash "$here/run-engine.sh" || say "$engine: thread $issue was not answered."
    done
  done
}

say "Relay for $repo, posting as $account."
while true; do
  pass
  $once && break
  sleep "$every"
done
