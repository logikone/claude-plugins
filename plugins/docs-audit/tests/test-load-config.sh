#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
LOAD="$PLUGIN_ROOT/scripts/load-config.sh"

PASS=0
FAIL=0

assert_eq() {
  local label="$1"; local expected="$2"; local actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "  PASS: $label"
    PASS=$((PASS+1))
  else
    echo "  FAIL: $label"
    echo "    expected: $expected"
    echo "    actual:   $actual"
    FAIL=$((FAIL+1))
  fi
}

with_tmpdir() {
  local fn="$1"
  local tmp; tmp=$(mktemp -d)
  local saved_pwd="$PWD"
  # Run in current shell (no subshell) so $PASS/$FAIL updates propagate.
  cd "$tmp"
  local rc=0
  "$fn" || rc=$?
  cd "$saved_pwd"
  rm -rf "$tmp"
  return $rc
}

# Scenario 1: no config files → all defaults
test_no_config() {
  local out; out=$(bash "$LOAD")
  assert_eq "no_config: label=doc-audit" "doc-audit" "$(echo "$out" | jq -r .label)"
  assert_eq "no_config: loop_mode=auto" "auto" "$(echo "$out" | jq -r .loop_mode)"
  assert_eq "no_config: max_iterations=10" "10" "$(echo "$out" | jq -r .max_iterations)"
  assert_eq "no_config: extra_audit_paths=[]" "[]" "$(echo "$out" | jq -c .extra_audit_paths)"
  assert_eq "no_config: extra_operational_paths=[]" "[]" "$(echo "$out" | jq -c .extra_operational_paths)"
  assert_eq "no_config: custom_linter=null" "null" "$(echo "$out" | jq -r .custom_linter)"
}
echo "TEST: no config files"
with_tmpdir test_no_config

# Scenario 2: shared only
test_shared_only() {
  cat > .docs-audit.json <<'JSON'
{"label":"my-label","max_iterations":5,"extra_audit_paths":["plans/"]}
JSON
  local out; out=$(bash "$LOAD")
  assert_eq "shared_only: label=my-label" "my-label" "$(echo "$out" | jq -r .label)"
  assert_eq "shared_only: max_iterations=5" "5" "$(echo "$out" | jq -r .max_iterations)"
  assert_eq "shared_only: loop_mode=auto (default)" "auto" "$(echo "$out" | jq -r .loop_mode)"
  assert_eq "shared_only: extra_audit_paths=[plans/]" '["plans/"]' "$(echo "$out" | jq -c .extra_audit_paths)"
}
echo "TEST: shared config only"
with_tmpdir test_shared_only

# Scenario 3: local only
test_local_only() {
  cat > .docs-audit.local.json <<'JSON'
{"loop_mode":"inline","max_iterations":2}
JSON
  local out; out=$(bash "$LOAD")
  assert_eq "local_only: loop_mode=inline" "inline" "$(echo "$out" | jq -r .loop_mode)"
  assert_eq "local_only: max_iterations=2" "2" "$(echo "$out" | jq -r .max_iterations)"
  assert_eq "local_only: label=doc-audit (default)" "doc-audit" "$(echo "$out" | jq -r .label)"
}
echo "TEST: local config only"
with_tmpdir test_local_only

# Scenario 4: both — local overrides
test_both() {
  cat > .docs-audit.json <<'JSON'
{"label":"shared-label","loop_mode":"ralph-loop","max_iterations":10,"extra_audit_paths":["plans/"]}
JSON
  cat > .docs-audit.local.json <<'JSON'
{"loop_mode":"inline","extra_audit_paths":["docs/"]}
JSON
  local out; out=$(bash "$LOAD")
  assert_eq "both: label from shared" "shared-label" "$(echo "$out" | jq -r .label)"
  assert_eq "both: loop_mode from local" "inline" "$(echo "$out" | jq -r .loop_mode)"
  assert_eq "both: max_iterations from shared" "10" "$(echo "$out" | jq -r .max_iterations)"
  assert_eq "both: extra_audit_paths replaced by local" '["docs/"]' "$(echo "$out" | jq -c .extra_audit_paths)"
}
echo "TEST: both files — local overrides"
with_tmpdir test_both

# Scenario 5: invalid JSON in shared
test_invalid_shared() {
  echo "{not valid json" > .docs-audit.json
  if bash "$LOAD" 2>/dev/null; then
    echo "  FAIL: invalid_shared: expected non-zero exit"
    FAIL=$((FAIL+1))
  else
    echo "  PASS: invalid_shared: exited non-zero"
    PASS=$((PASS+1))
  fi
}
echo "TEST: invalid JSON in shared file"
with_tmpdir test_invalid_shared

# Scenario 6: empty file in shared
test_empty_shared() {
  : > .docs-audit.json   # empty file
  if bash "$LOAD" 2>/dev/null; then
    echo "  FAIL: empty_shared: expected non-zero exit"
    FAIL=$((FAIL+1))
  else
    echo "  PASS: empty_shared: exited non-zero"
    PASS=$((PASS+1))
  fi
}
echo "TEST: empty JSON file in shared"
with_tmpdir test_empty_shared

# Scenario 7: JSON array (not object) in shared
test_array_shared() {
  echo '[1,2,3]' > .docs-audit.json
  if bash "$LOAD" 2>/dev/null; then
    echo "  FAIL: array_shared: expected non-zero exit"
    FAIL=$((FAIL+1))
  else
    echo "  PASS: array_shared: exited non-zero"
    PASS=$((PASS+1))
  fi
}
echo "TEST: JSON array (not object) in shared"
with_tmpdir test_array_shared

# Scenario 8: JSON scalar (not object) in shared
test_scalar_shared() {
  echo '"hello"' > .docs-audit.json
  if bash "$LOAD" 2>/dev/null; then
    echo "  FAIL: scalar_shared: expected non-zero exit"
    FAIL=$((FAIL+1))
  else
    echo "  PASS: scalar_shared: exited non-zero"
    PASS=$((PASS+1))
  fi
}
echo "TEST: JSON scalar (not object) in shared"
with_tmpdir test_scalar_shared

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
echo "All tests passed"
