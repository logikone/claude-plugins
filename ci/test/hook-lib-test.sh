#!/usr/bin/env bash
# Self-test for ci/hook-tests/lib.sh. The runner has to survive a failing
# assertion: it reports every failure and still runs the scenarios after it.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$(cd "$SCRIPT_DIR/../hook-tests" && pwd)/lib.sh"

PASS=0
FAIL=0

assert_eq() {
  local expected="$1" actual="$2" desc="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected '$expected', got '$actual')"; ((FAIL++)) || true
  fi
}

# A runner with one scenario that fails two assertions, then one that passes.
runner=$(mktemp)
cat > "$runner" <<RUNNER
set -uo pipefail
source "$LIB"
scenario "first"
  assert_eq 1 2 "one"
  assert_eq 3 4 "two"
  pass
scenario "second"
  assert_eq 5 5 "same"
  pass
print_summary
exit \$?
RUNNER

out=$(bash "$runner" 2>&1); rc=$?
rm -f "$runner"

assert_eq "1" "$rc" "a run with a failing scenario exits 1"
assert_eq "yes" "$([[ "$out" == *"Tests run:    2"* ]] && echo yes || echo no)" "the scenario after a failure still runs"
assert_eq "yes" "$([[ "$out" == *"✓ second"* ]] && echo yes || echo no)" "a passing scenario after a failure reports a pass"
assert_eq "no" "$([[ "$out" == *"✓ first"* ]] && echo yes || echo no)" "a failing scenario does not report a pass"
assert_eq "yes" "$([[ "$out" == *"Tests failed: 1"* ]] && echo yes || echo no)" "two failed assertions in one scenario count as one failed test"
assert_eq "yes" "$([[ "$out" == *"two: expected '3'"* ]] && echo yes || echo no)" "every failed assertion in the scenario is reported"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
