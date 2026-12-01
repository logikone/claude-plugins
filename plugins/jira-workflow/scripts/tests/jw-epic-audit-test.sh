#!/usr/bin/env bash
# Test the closure audit with one evidence result per key.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AUDIT="$SCRIPT_DIR/../jw-epic-audit.sh"
WORK=$(mktemp -d) || exit 1
trap 'rm -rf "$WORK"' EXIT
export JW_GH_EVIDENCE="$WORK/evidence stub"
export CALLS="$WORK/calls"
PASS=0
FAIL=0

cat > "$JW_GH_EVIDENCE" <<'STUB'
#!/bin/bash
echo "$1" >> "$CALLS"
[[ $# == 1 && ${JW_GH_KEY_ONLY:-} == 1 ]] || exit 2
case "$1" in
  PROJ-1|PROJ-4)
    jq -cn --argjson n "${1#PROJ-}" '{number:$n,title:"Fix",url:("https://example/pr/" + ($n | tostring))}' ;;
  PROJ-2) exit 1 ;;
  PROJ-3) exit 2 ;;
  PROJ-5) echo '{}' ;;
  *) exit 99 ;;
esac
STUB
chmod +x "$JW_GH_EVIDENCE"

assert_eq() {
  local expected="$1" actual="$2" desc="$3"
  if [[ $actual == "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected '$expected', got '$actual')"; ((FAIL++)) || true
  fi
}

audit() {
  : > "$CALLS"
  printf '%s\n' "$1" > "$WORK/live children.json"
  OUT=$("$AUDIT" PROJ-99 "$WORK/live children.json" 2>"$WORK/stderr")
  RC=$?
}

audit '[{"key":"PROJ-4","status":"Done","summary":"Quote \" and newline\n"},
        {"key":"PROJ-1","status":"Done","summary":"One"}]'
assert_eq 0 "$RC" "all ok exits 0"
assert_eq '{"parent":"PROJ-99","children":[{"key":"PROJ-4","status":"Done","verdict":"ok","pr":{"number":4,"title":"Fix","url":"https://example/pr/4"}},{"key":"PROJ-1","status":"Done","verdict":"ok","pr":{"number":1,"title":"Fix","url":"https://example/pr/1"}}],"counts":{"ok":2,"no_merged_pr":0,"evidence_unavailable":0,"not_done":0}}' \
  "$OUT" "one compact report preserves child order and PR fields"

audit '[{"key":"PROJ-2","status":"Done","summary":"Two"}]'
assert_eq 1 "$RC" "a missing merged PR exits 1"
assert_eq true "$(jq -r '.children == [{key:"PROJ-2",status:"Done",verdict:"no-merged-pr"}] and .counts.no_merged_pr == 1' <<< "$OUT")" \
  "a missing PR has its own verdict and count"

audit '[{"key":"PROJ-3","status":"Done","summary":"Three"},
        {"key":"PROJ-2","status":"Done","summary":"Two"},
        {"key":"PROJ-4","status":"In Progress","summary":"Four"},
        {"key":"PROJ-1","status":"Done","summary":"One"}]'
assert_eq 2 "$RC" "unavailable evidence wins over missing PRs and unfinished children"
assert_eq '["evidence-unavailable","no-merged-pr","not-done","ok"]' "$(jq -c '[.children[].verdict]' <<< "$OUT")" \
  "the audit keeps checking children after a failed lookup"
assert_eq '{"ok":1,"no_merged_pr":1,"evidence_unavailable":1,"not_done":1}' "$(jq -c '.counts' <<< "$OUT")" \
  "the report counts each verdict separately"

audit '[{"key":"PROJ-1","status":"done","summary":"One"}]'
assert_eq 1 "$RC" "a not-done child alone exits 1"
assert_eq '' "$(cat "$CALLS")" "only the literal status Done triggers a lookup"
assert_eq true "$(jq -r '.children == [{key:"PROJ-1",status:"done",verdict:"not-done"}] and .counts.not_done == 1' <<< "$OUT")" \
  "the not-done child keeps its status and has no PR"

audit '[]'
assert_eq 0 "$RC" "an empty array exits 0"
assert_eq '{"parent":"PROJ-99","children":[],"counts":{"ok":0,"no_merged_pr":0,"evidence_unavailable":0,"not_done":0}}' \
  "$OUT" "an empty report has four zero counts"

audit '[{"key":"PROJ-5","status":"Done","summary":"Five"}]'
assert_eq '2/evidence-unavailable' "$RC/$(jq -r '.children[0].verdict' <<< "$OUT")" \
  "an unusable PR result counts as unavailable"

for bad in 'broken' '' '[] []' '{}' '[{"key":"PROJ-1","status":"Done","summary":"One"},{"key":"PROJ-2"}]'; do
  audit "$bad"
  assert_eq '2//' "$RC/$OUT/$(cat "$CALLS")" "invalid input produces no report or lookups ($bad)"
done

echo
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
