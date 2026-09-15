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

assert_keep "DEMO-1563"
assert_keep "ste session documentation"
assert_keep "jira workflow start"
assert_keep "DEMO-1544 - Supermicro Interactive RMA"

echo "---"
echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
