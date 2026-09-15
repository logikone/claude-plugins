#!/usr/bin/env bash
# Watches the Claude Code cross-session socket dir for new sessions and
# emits one "NEW_SOCKET <name>" line per new one.
#
# Uses a tight ls-diff poll, not fswatch/inotify: a session's socket is
# created via AF_UNIX bind(), which does not raise an FSEvents/inotify
# "Created" notification on macOS (verified empirically) — ls sees the
# new directory entry regardless of which syscall made it.
set -euo pipefail

SOCK_DIR="${SENTINEL_SOCK_DIR:-/tmp/cc-socks}"
POLL_INTERVAL="${SENTINEL_POLL_INTERVAL:-1}"

baseline=$(ls -1 "$SOCK_DIR" 2>/dev/null | sort)

while true; do
  current=$(ls -1 "$SOCK_DIR" 2>/dev/null | sort)
  new=$(comm -13 <(echo "$baseline") <(echo "$current"))
  if [ -n "$new" ]; then
    while IFS= read -r sock; do
      [ -n "$sock" ] && echo "NEW_SOCKET $sock"
    done <<< "$new"
  fi
  baseline="$current"
  sleep "$POLL_INTERVAL"
done
