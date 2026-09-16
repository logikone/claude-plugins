#!/usr/bin/env bash
# Collapses one sentinel poll cycle — list sessions, diff against the last
# known set, classify each new one as real or ephemeral, persist the new
# baseline, and heartbeat the registry — into one call instead of a
# ListAgents read plus a skip-pattern.sh call per name plus a manual
# rewrite of the state file.
#
# Usage: sentinel-cycle.sh <known-sessions-file> [sentinel-id]
# known-sessions-file holds a JSON array of sessionId strings; it is
# created empty on first use and updated with the union of its prior
# contents and the current set on every call — never a plain replace, so
# a resumed session (same sessionId, new pid) that drops out of
# `claude agents --json` around its restart does not fall out of the
# known set and get reported as new again when it reappears.
# sentinel-id, if given, gets its registry heartbeat touched.
#
# Prints: {"new_real": [{sessionId,name,cwd}...], "new_skipped": [...]}
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

known_file="${1:?usage: sentinel-cycle.sh <known-sessions-file> [sentinel-id]}"
sentinel_id="${2:-}"

[ -f "$known_file" ] || echo '[]' > "$known_file"

current=$(bash "$SCRIPT_DIR/list-sessions.sh")
known=$(cat "$known_file")

new_entries=$(jq -c --argjson known "$known" '
  map(select(([.sessionId] - $known) | length > 0))
' <<< "$current")

new_real='[]'
new_skipped='[]'

while IFS= read -r entry; do
  [ -z "$entry" ] && continue
  if bash "$SCRIPT_DIR/skip-session.sh" <<< "$entry" >/dev/null 2>&1; then
    new_skipped=$(jq -c --argjson e "$entry" '. + [$e]' <<< "$new_skipped")
  else
    new_real=$(jq -c --argjson e "$entry" '. + [$e]' <<< "$new_real")
  fi
done < <(jq -c '.[]' <<< "$new_entries")

jq -c -n --argjson known "$known" --argjson current "$current" '($known + [$current[].sessionId]) | unique' > "$known_file"

if [ -n "$sentinel_id" ]; then
  bash "$SCRIPT_DIR/registry.sh" touch "$sentinel_id"
fi

jq -c -n --argjson new_real "$new_real" --argjson new_skipped "$new_skipped" \
  '{new_real: $new_real, new_skipped: $new_skipped}'
