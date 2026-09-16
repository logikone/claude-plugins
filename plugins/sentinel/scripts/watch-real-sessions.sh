#!/usr/bin/env bash
# Polls `claude agents --json` (via list-sessions.sh) on a short interval
# and emits one JSON session object per real new session, as soon as it
# shows up in that listing.
#
# Earlier versions watched /tmp/cc-socks for a new socket, then resolved
# its pid to a session via `claude agents --json` with a handful of quick
# retries. That resolution step raced a session that hadn't registered in
# `claude agents --json` yet: a socket can exist before the session is
# listed, so a short retry budget (3 tries, ~0.3s apart) gave up and
# permanently dropped a session that hadn't exited at all — it hadn't
# shown up yet. Polling the session list directly removes the
# pid<->socket correlation: nothing needs resolving, so nothing races. A
# session appears on whichever poll first sees it, and a slow-to-register
# session costs one extra poll interval, never a permanent drop.
#
# Usage: watch-real-sessions.sh   — prints one JSON session object per
# real new session; suppresses ephemeral ones. Runs until killed.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
POLL_INTERVAL="${SENTINEL_POLL_INTERVAL:-3}"

seen='[]'

while true; do
  if ! current=$(bash "$SCRIPT_DIR/list-sessions.sh" 2>/dev/null) || ! jq -e 'type == "array"' >/dev/null 2>&1 <<< "$current"; then
    # A transient `claude agents --json` failure must not touch $seen —
    # overwriting it with an empty list here would forget every session
    # already announced and re-emit them all on the next successful poll.
    sleep "$POLL_INTERVAL"
    continue
  fi

  new_entries=$(jq -c --argjson seen "$seen" '
    map(select(([.sessionId] - $seen) | length > 0))
  ' <<< "$current")

  while IFS= read -r entry; do
    [ -z "$entry" ] && continue
    if ! bash "$SCRIPT_DIR/skip-session.sh" <<< "$entry" >/dev/null 2>&1; then
      echo "$entry"
    fi
  done < <(jq -c '.[]' <<< "$new_entries")

  seen=$(jq -c -n --argjson current "$current" '[$current[].sessionId]')
  sleep "$POLL_INTERVAL"
done
