#!/usr/bin/env bash
# Unit tests for scripts/skip-session.sh — cwd-first ephemeral-session filter.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKIP_SESSION="$(cd "$SCRIPT_DIR/.." && pwd)/skip-session.sh"

PASS=0
FAIL=0

assert_skip() {
  local json="$1" desc="$2"
  if bash "$SKIP_SESSION" <<< "$json" >/dev/null 2>&1; then
    echo "PASS: $desc is skipped"; ((PASS++)) || true
  else
    echo "FAIL: $desc expected to be skipped, was not"; ((FAIL++)) || true
  fi
}

assert_keep() {
  local json="$1" desc="$2"
  if bash "$SKIP_SESSION" <<< "$json" >/dev/null 2>&1; then
    echo "FAIL: $desc expected to be kept, was skipped"; ((FAIL++)) || true
  else
    echo "PASS: $desc is kept"; ((PASS++)) || true
  fi
}

assert_skip '{"name":"1612-81","cwd":"/Users/dev/.claude-mem/observer-sessions/1612"}' \
  "claude-mem observer session (cwd match)"

assert_skip '{"name":"DEMO-9999","cwd":"/Users/dev/.claude-mem/observer-sessions/9999"}' \
  "a real-looking name under an observer-session cwd still skips (cwd wins)"

assert_skip '{"name":"observer-sessions-8c","cwd":"/some/other/path"}' \
  "name-regex fallback still catches observer-sessions-* without a cwd match"

assert_keep '{"name":"DEMO-1563","cwd":"/Users/dev/Source/example-app/.claude/worktrees/demo-1563"}' \
  "real background session"

assert_keep '{"name":"~/.claude","cwd":"/Users/dev/.claude"}' \
  "real sentinel session"

echo "---"
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
