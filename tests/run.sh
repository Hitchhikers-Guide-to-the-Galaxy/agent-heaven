#!/usr/bin/env bash
# Runs scripts/handle-request.sh against a stand-in for GitHub and checks what
# it would have done. Usage: bash tests/run.sh
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
chmod +x "$here/fake-gh/gh"
failures=0

# check LABEL EXPECTED_EXIT "must appear;must appear" "must not appear" [VAR=value ...]
check() {
  local label="$1" want_exit="$2" present="$3" absent="$4"
  shift 4
  export GH_LOG="$work/log" GITHUB_OUTPUT="$work/output"
  : >"$GH_LOG"
  : >"$GITHUB_OUTPUT"
  env PATH="$here/fake-gh:$PATH" MODE=direct ISSUE_BODY= REQUEST_JSON= \
    CREATOR_TOKEN=creator GH_TOKEN=mailbox MAILBOX_REPO=octo/agent-mailbox \
    ISSUE_NUMBER=7 SENDER=octo ALLOWED_OWNERS="octo, MyOrg" "$@" \
    bash "$here/../scripts/handle-request.sh" >/dev/null 2>&1
  local got_exit=$? seen ok=true part
  seen=$(cat "$GH_LOG" "$GITHUB_OUTPUT")
  [ "$got_exit" = "$want_exit" ] || ok=false
  IFS=';' read -ra parts <<<"$present"
  for part in "${parts[@]}"; do
    grep -qF -- "$part" <<<"$seen" || ok=false
  done
  if [ -n "$absent" ] && grep -qF -- "$absent" <<<"$seen"; then ok=false; fi
  if $ok; then
    echo "ok    $label"
  else
    echo "FAIL  $label (exit $got_exit, wanted $want_exit)"
    # shellcheck disable=SC2001
    sed 's/^/        /' <<<"$seen"
    failures=$((failures + 1))
  fi
}

structured=$'@claude please create this.\r\n\r\n```json\r\n{"action":"create_repo","name":"demo","description":"A demo","from":"grok","request_id":"req-1"}\r\n```\r\n'
claude_ok='{"action":"create_repo","name":"demo","from":"grok","reason":"ok"}'
POST="-X POST"

check "structured request creates a private repository" 0 \
  '[creator] gh api -X POST user/repos -f name=demo -f description=A demo -F private=true -F auto_init=true;"status": "created";"request_id": "req-1";"from": "grok";"sender": "octo";"default_branch": "main";"handled_by": "script";"timestamp": ;state_reason=completed' \
  'needs_claude' ISSUE_BODY="$structured"
check "free text is handed to Claude, nothing else happens" 0 \
  'needs_claude=true' '/comments -f' ISSUE_BODY='@claude please make me a repo called demo'
check "broken JSON block is handed to Claude" 0 \
  'needs_claude=true' "$POST" ISSUE_BODY=$'@claude\n```json\n{"action":"create_repo",\n```\n'
check "Claude's request creates a repository" 0 \
  '[creator] gh api -X POST user/repos;"status": "created";"handled_by": "claude"' '' \
  MODE=claude REQUEST_JSON="$claude_ok"
check "allowed organisation uses the organisation endpoint" 0 \
  '[creator] gh api -X POST orgs/MyOrg/repos' '' \
  MODE=claude REQUEST_JSON='{"action":"create_repo","name":"demo","owner":"myorg","reason":"ok"}'
check "owner outside the allowlist is refused" 0 \
  '"error_code": "OWNER_NOT_ALLOWED"' "$POST" \
  MODE=claude REQUEST_JSON='{"action":"create_repo","name":"demo","owner":"evil","reason":"ok"}'
check "malformed name is refused" 0 \
  '"error_code": "INVALID_NAME"' "$POST" \
  MODE=claude REQUEST_JSON='{"action":"create_repo","name":"../x; rm -rf","reason":"ok"}'
check "malformed request_id is refused" 0 \
  '"error_code": "INVALID_REQUEST"' "$POST" \
  MODE=claude REQUEST_JSON='{"action":"create_repo","name":"demo","request_id":"a b","reason":"ok"}'
check "unsupported request is rejected and closed" 0 \
  '"status": "rejected";"error_code": "UNSUPPORTED_REQUEST";state_reason=not_planned' "$POST" \
  MODE=claude REQUEST_JSON='{"action":"reject","reason":"Only repository creation is supported."}'
check "nothing from Claude gives an error reply" 1 \
  '"status": "error";"error_code": "NO_REQUEST"' "$POST" MODE=claude
check "kill switch stops everything" 0 \
  '"error_code": "MAILBOX_DISABLED"' "$POST" ISSUE_BODY="$structured" MAILBOX_ENABLED=false
check "sender without write access is refused" 0 \
  '"error_code": "SENDER_NOT_ALLOWED"' "$POST" ISSUE_BODY="$structured" FAKE_PERMISSION=read
check "bot sender is refused" 0 \
  '"error_code": "SENDER_NOT_ALLOWED"' "$POST" ISSUE_BODY="$structured" SENDER='some-app[bot]'
check "hourly cap is enforced" 0 \
  '"error_code": "RATE_LIMITED"' "$POST" ISSUE_BODY="$structured" FAKE_RECENT=3
check "under the cap still creates" 0 \
  '"status": "created"' '' ISSUE_BODY="$structured" FAKE_RECENT=2
check "unreadable cap fails closed" 1 \
  '"error_code": "RATE_CHECK_FAILED"' "$POST" ISSUE_BODY="$structured" FAKE_RECENT=oops
check "missing creator token is reported" 1 \
  '"error_code": "NOT_CONFIGURED"' "$POST" ISSUE_BODY="$structured" CREATOR_TOKEN=
check "existing repository gets its own code" 0 \
  '"error_code": "REPO_ALREADY_EXISTS"' 'state=closed' ISSUE_BODY="$structured" FAKE_CREATE=exists
check "other GitHub refusal is reported" 1 \
  '"error_code": "GITHUB_REFUSED";Resource not accessible' 'state=closed' ISSUE_BODY="$structured" FAKE_CREATE=refused

echo
if [ "$failures" -eq 0 ]; then echo "All checks passed."; else echo "$failures check(s) failed."; exit 1; fi
