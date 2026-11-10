#!/usr/bin/env bash
# Contract test for the review_fetch tool of the mod. The mod tests replay recorded
# replies of jw-review.sh from hooks/lib/fixtures.ts, so they never drift from a reply
# that a person typed by hand. This test closes the loop in CI, which has no claude CLI:
# it records the replies again from the real script and fails when the committed file
# differs. A change to a reply then fails here until someone runs the recorder and
# commits the new file. If the mod no longer copes with the new reply, the regenerated
# file fails the mod tests on the owner's machine.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
RECORDER="$SCRIPT_DIR/record-review-fixtures.sh"
# FIXTURES_FILE points the comparison at another file.
FIXTURES="${FIXTURES_FILE:-$PLUGIN_DIR/hooks/lib/fixtures.ts}"

PASS=0
FAIL=0

ok() { echo "PASS: $1"; ((PASS++)) || true; }
bad() { echo "FAIL: $1"; ((FAIL++)) || true; }

# matches FILE: succeed when FILE equals a fresh recording. The diff goes to stderr.
matches() {
  [[ -f "$1" ]] || { echo "no such file: $1" >&2; return 1; }
  bash "$RECORDER" --stdout | diff -u "$1" - >&2
}

# --- fixtures.ts equals a fresh recording --------------------------------------------

if matches "$FIXTURES"; then
  ok "fixtures.ts equals a fresh recording"
else
  bad "fixtures.ts differs from a fresh recording of jw-review.sh. Run scripts/tests/record-review-fixtures.sh and commit hooks/lib/fixtures.ts"
fi

# --- a tampered file fails the comparison -------------------------------------------

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
if [[ -f "$FIXTURES" ]]; then
  sed 's/"exitCode": 0/"exitCode": 9/' "$FIXTURES" > "$T/tampered.ts"
  if cmp -s "$FIXTURES" "$T/tampered.ts"; then
    bad "the tampering changed nothing, so the case proves nothing"
  elif matches "$T/tampered.ts" 2> /dev/null; then
    bad "a tampered fixtures file passed the comparison"
  else
    ok "a tampered fixtures file fails the comparison"
  fi
else
  bad "no fixtures file to tamper with: $FIXTURES"
fi

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
