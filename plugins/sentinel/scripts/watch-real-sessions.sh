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
# A fresh $seen also means a fresh start replays every currently-live real
# session as "new" on its first poll — including ones already announced
# through sentinel-cycle.sh moments earlier (e.g. right before a re-arm).
# Passing the known-sessions file lets a re-armed watch seed $seen from
# sentinel-cycle.sh's last-known set instead of starting blind.
#
# The reverse gap also needs closing: this loop announces new sessions in
# real time, but a bare in-process $seen never reaches sentinel-cycle.sh.
# The next reconciliation pass (Step 6, on Monitor expiry) diffs against
# the known-sessions file as it stood before this loop started, so it
# would re-flag every session this loop already announced as new_real —
# a guaranteed duplicate announcement on every expiry. Writing $seen back
# to the known-sessions file after each poll keeps it current, so
# sentinel-cycle.sh sees the same set this loop already processed.
#
# The caller re-arming Monitor on a *live* watch (not an expiry) is a
# distinct bug this loop can't fix by itself: this process never exits on
# its own, so a second `Monitor` call starts a second instance rather than
# replacing the first, and the two never share $seen in memory — each
# announces the same new session independently. The mkdir lock below is
# the backstop for that: a duplicate arm for the same known-sessions file
# exits immediately instead of double-polling.
#
# $seen only ever grows within one run of this loop. A resumed session
# reuses its sessionId but starts a new pid — `claude agents --json` can
# report a gap for it around that restart, or between the old process
# exiting and the new one registering. Recomputing $seen as exactly
# `current`'s sessionIds would drop that sessionId across the gap and
# re-announce it the moment it reappears — a real, observed duplicate,
# not a hypothetical. Folding `current` into the running $seen instead of
# replacing it means a sessionId, once seen, stays seen for the rest of
# this process's life, regardless of any listing gap.
#
# Usage: watch-real-sessions.sh [known-sessions-file]   — prints one JSON
# session object per real new session; suppresses ephemeral ones. Runs
# until killed. known-sessions-file, if given and readable, seeds $seen —
# same JSON-array-of-sessionId shape sentinel-cycle.sh reads and writes —
# and is kept in sync with $seen after every poll.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
POLL_INTERVAL="${SENTINEL_POLL_INTERVAL:-3}"
known_file="${1:-}"

# Backstop against the caller re-arming Monitor on a live watch (the loop
# below runs until killed, so a re-arm starts a second instance rather
# than replacing the first). The lock is a directory that holds the pid of
# its watcher, because Darwin does not ship `flock`. mkdir alone is not
# exclusive: the uutils mkdir of Ubuntu 26.04 can exit 0 for two racing
# calls. The watcher that creates the pid file with O_EXCL (noclobber)
# holds the lock. The lock is self-healing: a stale directory left by a
# killed process is reclaimed once its pid is confirmed gone, so a crash
# never wedges future watches.
if [ -n "$known_file" ]; then
  lock_dir="${known_file}.lock"
  acquired=""
  for _ in 1 2; do
    # A sandbox can deny writes under $known_file's path but still allow
    # the mkdir. Then no pid file exists, and the watch runs without a
    # confirmed holder. A later watch reclaims an empty lock dir (see
    # below), so a failed pid write never wedges future watches.
    if mkdir "$lock_dir" 2>/dev/null &&
      { ( set -C; echo "$$" > "$lock_dir/pid" ) 2>/dev/null || [ ! -e "$lock_dir/pid" ]; }; then
      # A plain `trap ... EXIT` is not reliably run when bash is killed
      # by SIGTERM while blocked in the poll loop's `sleep` — the signal
      # can terminate the shell before it gets a chance to run the EXIT
      # trap. TaskStop and a Monitor-timeout kill both deliver SIGTERM,
      # so an explicit INT/TERM handler that cleans up and then exits
      # (re-triggering EXIT for the normal-exit paths too) is what
      # actually makes the lock self-healing under a real kill, not just
      # under `exit 0`.
      trap 'rm -rf "$lock_dir"' EXIT
      trap 'rm -rf "$lock_dir"; exit' INT TERM
      acquired=1
      break
    fi
    holder="$(cat "$lock_dir/pid" 2>/dev/null || true)"
    if [ -z "$holder" ] || ! kill -0 "$holder" 2>/dev/null; then
      rm -rf "$lock_dir"
      continue
    fi
    break
  done
  if [ -z "$acquired" ]; then
    echo "watch-real-sessions.sh: another instance already watching $known_file (pid $(cat "$lock_dir/pid" 2>/dev/null)); exiting" >&2
    exit 0
  fi
fi

seen='[]'
if [ -n "$known_file" ] && [ -f "$known_file" ]; then
  seen=$(jq -c 'select(type == "array")' "$known_file" 2>/dev/null || echo '[]')
  [ -n "$seen" ] || seen='[]'
fi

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

  seen=$(jq -c -n --argjson seen "$seen" --argjson current "$current" '($seen + [$current[].sessionId]) | unique')
  if [ -n "$known_file" ]; then
    printf '%s' "$seen" > "$known_file"
  fi
  sleep "$POLL_INTERVAL"
done
