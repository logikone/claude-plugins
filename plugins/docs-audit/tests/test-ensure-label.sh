#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ENSURE="$PLUGIN_ROOT/scripts/ensure-label.sh"
STUB="$SCRIPT_DIR/fixtures/gh-stub.sh"

PASS=0
FAIL=0

setup_path() {
  local tmp; tmp=$(mktemp -d)
  ln -s "$STUB" "$tmp/gh"
  echo "$tmp"
}

# Scenario 1: label already exists → no create call
test_label_exists() {
  local pdir; pdir=$(setup_path)
  local rec; rec=$(mktemp)
  PATH="$pdir:$PATH" GH_STUB_LABEL_LIST="doc-audit"$'\n'"other" GH_STUB_RECORD="$rec" bash "$ENSURE" doc-audit
  if grep -q '^gh label create' "$rec"; then
    echo "  FAIL: label_exists: should not create when label exists"; FAIL=$((FAIL+1))
  else
    echo "  PASS: label_exists: no create call"; PASS=$((PASS+1))
  fi
  rm -rf "$pdir" "$rec"
}
echo "TEST: label exists → idempotent"
test_label_exists

# Scenario 2: label missing → create call
test_label_missing() {
  local pdir; pdir=$(setup_path)
  local rec; rec=$(mktemp)
  PATH="$pdir:$PATH" GH_STUB_LABEL_LIST="" GH_STUB_RECORD="$rec" bash "$ENSURE" doc-audit
  if grep -q '^gh label create.* doc-audit' "$rec"; then
    echo "  PASS: label_missing: create called"; PASS=$((PASS+1))
  else
    echo "  FAIL: label_missing: create not called"; FAIL=$((FAIL+1))
  fi
  rm -rf "$pdir" "$rec"
}
echo "TEST: label missing → creates"
test_label_missing

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
echo "All tests passed"
