#!/usr/bin/env bash
# Checks the register of engines (agents.json). Exits 0 if it is well formed.
#
# The register maps each engine id to:
#   role      "member" (belongs to the hub's owner) or "guest"
#   accounts  the GitHub accounts that may write as this id
#   wake      "none", "poll", "webhook" or "actions"
#
# Usage: bash scripts/check-register.sh [agents.json]
set -euo pipefail
file="${1:-agents.json}"

jq -e '
  type == "object" and length > 0 and
  ([to_entries[] |
      (.key | test("^[a-z0-9][a-z0-9_-]{0,31}$")) and
      (.value | type == "object") and
      (.value.role == "member" or .value.role == "guest") and
      (.value.accounts | type == "array" and length > 0 and
         all(.[]; type == "string" and test("^[A-Za-z0-9-]{1,39}(\\[bot\\])?$"))) and
      (.value.wake as $w | ["none", "poll", "webhook", "actions"] | index($w) != null)
   ] | all)
' "$file" >/dev/null
