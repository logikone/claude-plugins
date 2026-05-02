#!/usr/bin/env bash
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CREATE="$PLUGIN_ROOT/scripts/create-issue-fallback.sh"
STUB="$SCRIPT_DIR/fixtures/gh-stub.sh"

PASS=0
FAIL=0

# Scenario: passes label, title, body-file to gh
test_create_issue() {
  local tmp; tmp=$(mktemp -d)
  ln -s "$STUB" "$tmp/gh"
  local rec; rec=$(mktemp)
  local body; body=$(mktemp)
  echo "# audit body" > "$body"
  local url; url=$(PATH="$tmp:$PATH" GH_STUB_RECORD="$rec" bash "$CREATE" doc-audit "Audit Title" "$body")
  if [[ "$url" == "https://github.com/example/repo/issues/123" ]]; then
    echo "  PASS: returns issue URL"; PASS=$((PASS+1))
  else
    echo "  FAIL: did not return issue URL (got: $url)"; FAIL=$((FAIL+1))
  fi
  if grep -q 'gh issue create.*--label doc-audit.*--title Audit Title' "$rec"; then
    echo "  PASS: gh invoked with label and title"; PASS=$((PASS+1))
  else
    echo "  FAIL: gh args missing"; cat "$rec"; FAIL=$((FAIL+1))
  fi
  rm -rf "$tmp" "$rec" "$body"
}
echo "TEST: create-issue-fallback invokes gh correctly"
test_create_issue

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]] || exit 1
echo "All tests passed"
