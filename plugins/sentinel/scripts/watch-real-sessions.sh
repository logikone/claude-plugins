#!/usr/bin/env bash
# Wraps watch-sockets.sh and filters out ephemeral sessions before they
# ever become an event — the raw socket stream fires for claude-mem's
# internal observer-session housekeeping too, and a bare NEW_SOCKET line
# forces a full ListAgents-and-reason turn just to discover it should be
# ignored. Resolves each new socket's pid to a session via `claude agents
# --json`, applies skip-session.sh, and only emits real ones — as their
# full JSON entry, so the caller does not need a follow-up ListAgents
# call either.
#
# Usage: watch-real-sessions.sh   — prints one JSON session object per
# real new session; suppresses ephemeral ones and unresolvable pids.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RESOLVE_RETRIES="${SENTINEL_RESOLVE_RETRIES:-3}"
RESOLVE_DELAY="${SENTINEL_RESOLVE_DELAY:-0.3}"

bash "$SCRIPT_DIR/watch-sockets.sh" | while IFS=' ' read -r _ sock; do
  [ -z "$sock" ] && continue
  pid="${sock%.sock}"
  [[ "$pid" =~ ^[0-9]+$ ]] || continue

  entry=""
  for _ in $(seq 1 "$RESOLVE_RETRIES"); do
    entry=$(claude agents --json 2>/dev/null | jq -c --argjson pid "$pid" '.[] | select(.pid == $pid)' | head -1 || true)
    [ -n "$entry" ] && break
    sleep "$RESOLVE_DELAY"
  done

  # A pid that never resolves is a socket from a process that exited
  # before `claude agents` could see it — nothing to announce to.
  [ -z "$entry" ] && continue

  if bash "$SCRIPT_DIR/skip-session.sh" <<< "$entry" >/dev/null 2>&1; then
    continue
  fi

  echo "$entry"
done
