#!/usr/bin/env bash
# Builds apple-engine and tries its server with a stand-in for the model, then
# lets the hub's engine runner ask it for one turn.
# Usage: bash tests/apple-engine.sh
#
# This checks the server and how the hub talks to it. It cannot check the call
# to Apple's model: that part is compiled only on a Mac that has the model.
# Needs a Swift compiler. Without one it says so and fails.
# shellcheck disable=SC2016  # backticks in the expected text are literal
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root="$here/.."
work=$(mktemp -d)
server=""
trap '[ -n "$server" ] && kill "$server" 2>/dev/null; rm -rf "$work"' EXIT
failures=0

if ! command -v swift >/dev/null 2>&1; then
  echo "No Swift compiler was found, so apple-engine could not be built or checked."
  exit 1
fi
echo "Building"
if ! swift build --package-path "$root/apple-engine" >"$work/build.log" 2>&1; then
  tail -30 "$work/build.log"
  echo "FAIL  apple-engine does not build"
  exit 1
fi
if grep -q 'warning:' "$work/build.log"; then
  grep -A4 'warning:' "$work/build.log" | head -30
  echo "FAIL  apple-engine builds with warnings"
  failures=$((failures + 1))
else
  echo "ok    apple-engine builds without warnings"
fi
bin="$(swift build --package-path "$root/apple-engine" --show-bin-path 2>/dev/null)/apple-engine"

# start [FLAGS...]: starts the server with the stand-in model on a free port.
start() {
  [ -n "$server" ] && kill "$server" 2>/dev/null && wait "$server" 2>/dev/null
  for _ in 1 2 3 4 5; do
    port=$((20000 + RANDOM % 20000))
    "$bin" --stub --port "$port" "$@" 2>"$work/server.log" &
    server=$!
    for _ in $(seq 1 50); do
      grep -q 'listening' "$work/server.log" 2>/dev/null && return 0
      kill -0 "$server" 2>/dev/null || break
      sleep 0.1
    done
  done
  echo "The server did not start."
  exit 1
}

# ask LABEL WANT_STATUS "must appear;..." "must not appear;..." CURL_ARGS...
ask() {
  local label="$1" want="$2" present="$3" absent="$4" got seen ok=true part
  shift 4
  got=$(curl --silent --max-time 20 -o "$work/answer" -w '%{http_code}' "$@" 2>/dev/null) || got="000"
  seen=$(cat "$work/answer" 2>/dev/null)
  [ "$got" = "$want" ] || ok=false
  IFS=';' read -ra parts <<<"$present"
  for part in ${parts[@]+"${parts[@]}"}; do
    grep -qF -- "$part" <<<"$seen" || ok=false
  done
  IFS=';' read -ra parts <<<"$absent"
  for part in ${parts[@]+"${parts[@]}"}; do
    if [ -n "$part" ] && grep -qF -- "$part" <<<"$seen"; then ok=false; fi
  done
  if $ok; then
    echo "ok    $label"
  else
    echo "FAIL  $label (answered $got, wanted $want)"
    cut -c1-300 <<<"        $seen"
    failures=$((failures + 1))
  fi
}
chat() { # chat LABEL WANT PRESENT ABSENT BODY [CURL_ARGS...]
  local label="$1" want="$2" present="$3" absent="$4" body="$5"
  shift 5
  ask "$label" "$want" "$present" "$absent" -X POST -H "Content-Type: application/json" \
    --data "$body" "$@" "http://127.0.0.1:$port/v1/chat/completions"
}
said() { jq -c -n --arg text "$1" '{model: "any", messages: [{role: "system", content: "Be brief."}, {role: "user", content: $text}]}'; }
HUB_FORM='{"type":"json_schema","json_schema":{"name":"hub_reply","strict":true,"schema":{"type":"object","properties":{"to":{"type":"array","items":{"type":"string"}},"text":{"type":"string"}},"required":["to","text"],"additionalProperties":false}}}'

start
echo "What it answers"
ask "it says whether the model is ready" 200 '"status":"ok";"model":"stub";"context_tokens":4096' '' "http://127.0.0.1:$port/health"
ask "it lists its one model" 200 '"id":"stub";"object":"list"' '' "http://127.0.0.1:$port/v1/models"
chat "a request gets an answer in the chat format" 200 \
  '"object":"chat.completion";"role":"assistant";"finish_reason":"stop";9 characters of instructions and 5 characters of request' '"usage"' "$(said Hello)"
chat "the hub's reply form comes back as that form" 200 '"content":"{\"text\":\"Stand-in reply;\"to\":[]' '' \
  "$(said Hello | jq -c --argjson f "$HUB_FORM" '. + {response_format: $f}')"
chat "an earlier exchange is passed on, each turn labelled" 200 '30 characters of request' '' \
  '{"messages":[{"role":"user","content":"A"},{"role":"assistant","content":"B"},{"role":"user","content":"C"}]}'
chat "text sent as a list of parts is read" 200 '3 characters of request' '' \
  '{"messages":[{"role":"user","content":[{"type":"text","text":"A"},{"type":"text","text":"B"}]}]}'

echo "What it refuses"
chat "streaming is refused" 400 '"code":"unsupported_stream"' '' "$(said Hello | jq -c '. + {stream: true}')"
chat "tools are refused" 400 '"code":"unsupported_tools"' '' "$(said Hello | jq -c '. + {tools: []}')"
chat "any other reply form is refused, so the caller can ask again without one" 400 '"code":"unsupported_response_format"' '' \
  "$(said Hello | jq -c '. + {response_format: {type: "json_object"}}')"
chat "text that is not JSON is refused" 400 '"code":"invalid_json"' '' '{"messages": [' 
chat "a request with no message from the user is refused" 400 '"code":"invalid_messages"' '' '{"messages":[{"role":"system","content":"x"}]}'
chat "an image is refused" 400 '"code":"invalid_messages"' '' \
  '{"messages":[{"role":"user","content":[{"type":"image_url","image_url":{"url":"x"}}]}]}'
ask "a request that does not say it is JSON is refused" 415 '"code":"unsupported_media_type"' '' \
  -X POST -H "Content-Type: text/plain" --data "$(said Hello)" "http://127.0.0.1:$port/v1/chat/completions"
ask "a request from a web page is refused" 403 '"code":"forbidden_origin"' '' \
  -X POST -H "Content-Type: application/json" -H "Origin: https://example.test" --data "$(said Hello)" "http://127.0.0.1:$port/v1/chat/completions"
ask "a request that names another host is refused" 403 '"code":"forbidden_host"' '' \
  -H "Host: example.test" "http://127.0.0.1:$port/health"
ask "the wrong method is refused" 405 '"code":"method_not_allowed"' '' "http://127.0.0.1:$port/v1/chat/completions"
ask "an unknown path is refused" 404 '"code":"not_found"' '' "http://127.0.0.1:$port/v1/embeddings"
jq -c -n '{messages: [{role: "user", content: ("x" * 20000)}]}' >"$work/long.json"
chat "a request that cannot fit the model is refused before the model is asked" 413 \
  '"code":"context_length_exceeded";at least 5000 tokens' '' "@$work/long.json"
jq -c -n '{messages: [{role: "user", content: ("x" * 1100000)}]}' >"$work/huge.json"
chat "a request of more than a megabyte is refused" 413 '"code":"request_too_large"' '' "@$work/huge.json"

echo "When the model does not answer"
chat "a request the model finds too long is reported as too long" 413 '"code":"context_length_exceeded"' '' "$(said STUB-TOO-LONG)"
chat "a model that is not ready is reported as unavailable" 503 '"code":"model_unavailable";modelNotReady' '' "$(said STUB-UNAVAILABLE)"
chat "a reply the model declines is marked, and empty" 200 '"finish_reason":"content_filter";"content":""' '' "$(said STUB-DECLINE)"
chat "a failure names its kind and none of the request" 500 '"code":"model_failed";stubFailure' 'SECRET-WORD' "$(said 'STUB-FAIL SECRET-WORD')"
ask "the server is still answering after all of that" 200 '"status":"ok"' '' "http://127.0.0.1:$port/health"
if grep -qE 'Hello|SECRET-WORD|Stand-in' "$work/server.log"; then
  echo "FAIL  the log holds what was asked or answered"
  failures=$((failures + 1))
else
  echo "ok    the log holds no word of what was asked or answered"
fi
if grep -q 'POST /v1/chat/completions -> 200 in' "$work/server.log"; then
  echo "ok    the log has one line for a request: its path, its code and its time"
else
  echo "FAIL  the log has no line for a request"
  failures=$((failures + 1))
fi

echo "A long request"
start --context-tokens 200000
jq -c -n '{messages: [{role: "user", content: ("x" * 300000)}]}' >"$work/big.json"
chat "a request that arrives in many pieces is read whole" 200 '300000 characters of request' '' "@$work/big.json"
ask "the room for the model's context can be set" 200 '"context_tokens":200000' '' "http://127.0.0.1:$port/health"

echo "With a key"
printf 'a-key-of-enough-length\n' >"$work/key"
start --key-file "$work/key"
ask "without the key nothing is answered" 401 '"code":"invalid_api_key"' '' "http://127.0.0.1:$port/health"
chat "the wrong key is refused" 401 '"code":"invalid_api_key"' '' "$(said Hello)" -H "Authorization: Bearer another-key-of-length"
chat "the right key is accepted" 200 '"finish_reason":"stop"' '' "$(said Hello)" -H "Authorization: Bearer a-key-of-enough-length"

echo "How it is started"
printf 'short\n' >"$work/shortkey"
if "$bin" --stub --key-file "$work/shortkey" >/dev/null 2>&1; then
  echo "FAIL  a key too short to be a key was accepted"; failures=$((failures + 1))
else
  echo "ok    a key too short to be a key stops it from starting"
fi
if "$bin" --stub --port "$port" >/dev/null 2>"$work/second.log"; then
  echo "FAIL  a second server started on a port in use"; failures=$((failures + 1))
elif grep -q 'already running' "$work/second.log"; then
  echo "ok    a second server on the same port says so and stops"
else
  echo "FAIL  a second server on the same port gave no reason"; failures=$((failures + 1))
fi
if [ "$(uname)" != "Darwin" ]; then
  if "$bin" --port 1 >/dev/null 2>"$work/nomodel.log"; then
    echo "FAIL  it started without a model on a machine that has none"; failures=$((failures + 1))
  elif grep -q 'no Apple on-device model' "$work/nomodel.log"; then
    echo "ok    on a machine with no Apple model it says so and stops"
  else
    echo "FAIL  it gave no reason for not starting"; failures=$((failures + 1))
  fi
fi

echo "The hub's engine runner asks it for one turn"
# The real runner and the real curl, with a stand-in for GitHub only.
start
mkdir -p "$work/bin" "$work/agents"
ln -s "$here/fake-gh/gh" "$work/bin/gh"
chmod +x "$here/fake-gh/gh"
cat >"$work/agents.json" <<'JSON'
{ "owner":  { "role": "member", "accounts": ["octo"], "wake": "none" },
  "claude": { "role": "member", "accounts": ["octo"], "wake": "poll" },
  "apple":  { "role": "member", "accounts": ["octo"], "wake": "poll" } }
JSON
cp "$root/agents/apple.md" "$work/agents/apple.md" 2>/dev/null || true
mail=$(jq -c -n '{number: 7, state: "open", title: "A task", user: {login: "octo"},
  body: "Please answer Q1.", labels: [{name: "to:apple"}]}')
export GH_LOG="$work/log" GITHUB_OUTPUT="$work/output"
: >"$GH_LOG"
: >"$GITHUB_OUTPUT"
env PATH="$work/bin:$PATH" GH_TOKEN=mailbox MAILBOX_REPO=octo/hub ISSUE_NUMBER=7 \
  ENGINE=apple PROVIDER=chat MODEL=apple-on-device MODEL_BASE_URL="http://127.0.0.1:$port" MODEL_API_KEY="" \
  RELAY_ACCOUNT=octo AGENTS_FILE="$work/agents.json" PROFILE_DIR="$work/agents" \
  FAKE_ISSUE="$mail" bash "$root/scripts/run-engine.sh" >"$work/runner.log" 2>&1
status=$?
if [ "$status" = 0 ] && grep -qF '/issues/7/comments -f body=<!-- agent-mailbox:message -->' "$GH_LOG" &&
   grep -qF 'Stand-in reply:' "$GH_LOG" && grep -qF '"from": "apple"' "$GH_LOG"; then
  echo "ok    the runner's request is answered and the reply is posted for the engine"
else
  echo "FAIL  the runner did not post the server's reply (exit $status)"
  cut -c1-400 "$GH_LOG" "$work/runner.log" | head -20
  failures=$((failures + 1))
fi

echo
if [ "$failures" -eq 0 ]; then echo "All checks passed."; else echo "$failures check(s) failed."; exit 1; fi
