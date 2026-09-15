#!/usr/bin/env bash
# Recomputes which currently-running sessions in a known-sessions baseline
# are real (not ephemeral), for reannouncing a scope/purpose change to
# everyone already onboarded. The known-sessions file only tracks which
# session ids have been seen, not which were classified real vs skipped —
# re-deriving live is simpler than persisting that split, since a running
# session's cwd (the classifier) does not change mid-session.
#
# Usage: reannounce-targets.sh <known-sessions-file>
# Prints a JSON array of {name, sessionId} for real sessions still running.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

known_file="${1:?usage: reannounce-targets.sh <known-sessions-file>}"
[ -f "$known_file" ] || { echo '[]'; exit 0; }

known=$(cat "$known_file")
current=$(bash "$SCRIPT_DIR/list-sessions.sh")

still_known=$(jq -c --argjson known "$known" '
  map(select(([.sessionId] - $known) | length == 0))
' <<< "$current")

result='[]'
while IFS= read -r entry; do
  [ -z "$entry" ] && continue
  if bash "$SCRIPT_DIR/skip-session.sh" <<< "$entry" >/dev/null 2>&1; then
    continue
  fi
  result=$(jq -c --arg name "$(jq -r '.name' <<< "$entry")" \
                  --arg sid "$(jq -r '.sessionId' <<< "$entry")" \
    '. + [{name: $name, sessionId: $sid}]' <<< "$result")
done < <(jq -c '.[]' <<< "$still_known")

echo "$result"
