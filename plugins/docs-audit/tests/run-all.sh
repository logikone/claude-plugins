#!/usr/bin/env bash
# run-all.sh — discover and run every test-*.sh in this directory.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

PASSED=0
FAILED=0
FAILED_NAMES=()

for test in test-*.sh; do
  [[ -f "$test" ]] || continue
  echo "=== $test ==="
  if bash "$test"; then
    PASSED=$((PASSED + 1))
  else
    FAILED=$((FAILED + 1))
    FAILED_NAMES+=("$test")
  fi
  echo ""
done

echo "===================="
echo "Test files: $((PASSED + FAILED)) (passed: $PASSED, failed: $FAILED)"
if (( FAILED > 0 )); then
  echo "Failed:"
  printf '  - %s\n' "${FAILED_NAMES[@]}"
  exit 1
fi
echo "All test files passed."
