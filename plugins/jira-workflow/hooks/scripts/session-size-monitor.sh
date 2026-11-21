#!/bin/bash
# Session size monitor.
# Runs on every UserPromptSubmit. A long session re-reads its whole cached
# context on each turn, so cost grows with session size. When the transcript
# crosses a size step, this hook asks the model to checkpoint the work and to
# suggest a fresh session. It never blocks and never ends the session.
#
# Settings (environment):
#   JW_SESSION_NUDGE_MB  Size of one step in MB. Default 8. 0 turns the hook off.
set -euo pipefail

step_mb="${JW_SESSION_NUDGE_MB:-8}"
case "$step_mb" in
  '' | *[!0-9]*) exit 0 ;;
esac
[ "$step_mb" -gt 0 ] || exit 0

payload=$(cat 2>/dev/null || echo '')
session_id=$(printf '%s' "$payload" | jq -r '.session_id // empty' 2>/dev/null || true)
transcript=$(printf '%s' "$payload" | jq -r '.transcript_path // empty' 2>/dev/null || true)
[ -n "$session_id" ] && [ -n "$transcript" ] && [ -f "$transcript" ] || exit 0

# stat -f%z is BSD (macOS), stat -c%s is GNU. Try both.
bytes=$(stat -f%z "$transcript" 2>/dev/null || stat -c%s "$transcript" 2>/dev/null || echo 0)
step_bytes=$((step_mb * 1024 * 1024))
level=$((bytes / step_bytes))
[ "$level" -ge 1 ] || exit 0

flag="${TMPDIR:-/tmp}/jw-size-nudge-${session_id}"
last=$(cat "$flag" 2>/dev/null || echo 0)
case "$last" in '' | *[!0-9]*) last=0 ;; esac
[ "$level" -gt "$last" ] || exit 0
printf '%s\n' "$level" > "$flag"

mb=$((bytes / 1024 / 1024))

_nudge() {
  cat <<NUDGE
[Session size notice — address the user's request first]
This session transcript is about ${mb} MB. Each turn re-reads the whole
context, so a long session costs more per turn.

At a natural stopping point, tell the user in one line that a fresh session
will be cheaper. Offer to save a checkpoint first: the open tasks, the branch,
the PR numbers, and the next step, written with work_state_write. Do not stop
work on your own, and do not repeat this offer until the next size step.
NUDGE
}
context=$(_nudge)

printf '{"continue": true, "hookSpecificOutput": {"hookEventName": "UserPromptSubmit", "additionalContext": %s}}' \
  "$(printf '%s' "$context" | jq -Rs .)"
