#!/usr/bin/env bash
# Tells engines that have a webhook that a thread has mail for them (W2).
#
# The call carries the hub's name and the issue number, and nothing from the
# message. The engine reads the thread itself.
#
# Environment:
#   WAKE_IDS          space-separated engine ids, from the router
#   MAILBOX_REPO      owner/name of the hub
#   ISSUE_NUMBER      the thread
#   WAKE_URL_<ID>     the engine's webhook address (a secret)
#   WAKE_TOKEN_<ID>   optional bearer token for it (a secret)
# <ID> is the engine id in upper case with "-" written as "_".
set -uo pipefail

: "${MAILBOX_REPO:?}" "${ISSUE_NUMBER:?}"
[[ "$ISSUE_NUMBER" =~ ^[0-9]+$ ]] || { echo "bad issue number"; exit 1; }
payload=$(jq -c -n --arg repo "$MAILBOX_REPO" --argjson issue "$ISSUE_NUMBER" \
  '{repository: $repo, issue: $issue}')
failed=0

for id in ${WAKE_IDS:-}; do
  [[ "$id" =~ ^[a-z0-9][a-z0-9_-]{0,31}$ ]] || { echo "skipped a malformed id"; failed=1; continue; }
  key=$(tr 'a-z-' 'A-Z_' <<<"$id")
  url_var="WAKE_URL_$key"
  token_var="WAKE_TOKEN_$key"
  url="${!url_var:-}"
  token="${!token_var:-}"
  if [ -z "$url" ]; then
    echo "$id: no webhook address is stored, so it was not woken"
    failed=1
    continue
  fi
  if [[ "$url" != https://* ]]; then
    echo "$id: the stored address is not an https address"
    failed=1
    continue
  fi
  args=(--silent --show-error --fail --max-time 15 -o /dev/null -X POST
        -H "Content-Type: application/json" --data "$payload")
  [ -n "$token" ] && args+=(-H "Authorization: Bearer $token")
  if curl "${args[@]}" "$url"; then
    echo "$id: woken"
  else
    echo "$id: the webhook call failed"
    failed=1
  fi
done
exit "$failed"
