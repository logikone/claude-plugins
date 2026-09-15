#!/usr/bin/env bash
# Unit tests for scripts/skip-pattern.sh — the ephemeral-subagent name filter.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKIP_PATTERN="$(cd "$SCRIPT_DIR/.." && pwd)/skip-pattern.sh"

PASS=0
FAIL=0

assert_skip() {
  local name="$1"
  if bash "$SKIP_PATTERN" "$name" >/dev/null 2>&1; then
    echo "PASS: '$name' is skipped"; ((PASS++)) || true
  else
    echo "FAIL: '$name' expected to be skipped, was not"; ((FAIL++)) || true
  fi
}

assert_keep() {
  local name="$1"
  if bash "$SKIP_PATTERN" "$name" >/dev/null 2>&1; then
    echo "FAIL: '$name' expected to be kept, was skipped"; ((FAIL++)) || true
  else
    echo "PASS: '$name' is kept"; ((PASS++)) || true
  fi
}

assert_skip "observer-sessions-8c"
assert_skip "observer-sessions-00"
assert_skip "1617-26"
assert_skip "1610-1c"

# ListAgents' full "<name> [<ref>]" form must match the same as the bare
# name — regression test for the anchored-regex bug where the trailing
# " [ref]" defeated every "$" anchor and silently kept everything.
assert_skip "observer-sessions-8c [d5d393]"
assert_skip "1617-26 [1c7863]"

assert_keep "DEMO-1563"
assert_keep "ste session documentation"
assert_keep "jira workflow start"
assert_keep "DEMO-1544 - Supermicro Interactive RMA"
assert_keep "DEMO-1563 [2da6a3]"
assert_keep "ste session documentation [bb1e9e]"

echo "---"
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
