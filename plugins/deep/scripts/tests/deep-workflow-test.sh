#!/usr/bin/env bash
# Unit tests for deep-workflow.sh — run manifests for deep:deep-workflow.
set -uo pipefail

DEEP_WORKFLOW="$(cd "$(dirname "$0")/.." && pwd)/deep-workflow.sh"
PASS=0
FAIL=0
WORK=""

check() {
  local name="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    echo "  OK  $name"
    ((PASS++)) || true
  else
    echo "FAIL  $name — expected '$expected', got '$actual'"
    ((FAIL++)) || true
  fi
}

# Each test group gets a fresh project root with output_dir=out.
new_root() {
  WORK=$(mktemp -d)
  printf '%s' '{"output_dir":"out"}' > "$WORK/deep.json"
}

wf() {
  CLAUDE_PROJECT_DIR="$WORK" bash "$DEEP_WORKFLOW" "$@" 2>/dev/null
  return $?
}

# A minimal in_progress manifest with one pending artifact.
manifest_json() {
  local slug="${1:-software-architect}" status="${2:-in_progress}"
  cat <<EOF
{
  "run_id": "$slug",
  "subject": "Software Architect",
  "kind": "profession",
  "goal": {"type": "agent", "destination": {"kind": "project", "name": null}},
  "depth": "standard",
  "live": false,
  "status": "$status",
  "created_at": "2026-09-03T12:00:00Z",
  "updated_at": "2026-09-03T12:00:00Z",
  "artifacts": [
    {"id": "a1", "kind": "profession", "subject": "Software Architect",
     "slug": "$slug", "status": "pending", "path": null, "note": "primary"}
  ]
}
EOF
}

RC=0
new_root

# --- path -------------------------------------------------------------------

OUT=$(wf path software-architect); RC=$?
check "path is the manifest inside .deep-workflow" \
  "$WORK/out/.deep-workflow/software-architect.json" "$OUT"

OUT=$(wf path); RC=$?
check "path with no slug is a usage error" "2" "$RC"

# --- init -------------------------------------------------------------------

OUT=$(wf read software-architect); RC=$?
check "read on a missing manifest exits 1" "1" "$RC"

OUT=$(wf init software-architect "$(manifest_json)"); RC=$?
check "init succeeds on a fresh slug" "0" "$RC"
check "init created the manifest directory" "present" \
  "$([[ -d "$WORK/out/.deep-workflow" ]] && echo present || echo absent)"

OUT=$(wf read software-architect | jq -r '.subject'); RC=$?
check "read round-trips what init wrote" "Software Architect" "$OUT"

OUT=$(find "$WORK/out/.deep-workflow" -name '*.json.*' | wc -l | tr -d ' ')
check "no mktemp debris is left behind" "0" "$OUT"

OUT=$(wf init software-architect '{"not":'); RC=$?
check "init rejects invalid JSON" "2" "$RC"

OUT=$(wf init software-architect '["an","array"]'); RC=$?
check "init rejects a non-object manifest" "2" "$RC"

# --- init against an existing run -------------------------------------------

# The retry carries a different subject, so this check can actually fail if
# init ever overwrites an in-progress run.
OUT=$(wf init software-architect "$(manifest_json | jq '.subject = "Overwritten"')"); RC=$?
check "init on an in_progress manifest exits 3" "3" "$RC"

OUT=$(wf read software-architect | jq -r '.subject'); RC=$?
check "the refused init left the original manifest intact" "Software Architect" "$OUT"

# Complete the run by hand, then re-init: the predecessor gets archived.
COMPLETED=$(wf read software-architect | jq '.status = "complete"')
printf '%s\n' "$COMPLETED" > "$WORK/out/.deep-workflow/software-architect.json"

OUT=$(wf init software-architect "$(manifest_json software-architect)"); RC=$?
check "init over a complete manifest succeeds" "0" "$RC"
check "the predecessor was archived under its created_at stamp" "present" \
  "$([[ -f "$WORK/out/.deep-workflow/software-architect.20260903T120000Z.json" ]] \
     && echo present || echo absent)"

OUT=$(jq -r '.status' "$WORK/out/.deep-workflow/software-architect.20260903T120000Z.json")
check "the archive keeps its own status" "complete" "$OUT"

OUT=$(wf read software-architect | jq -r '.status'); RC=$?
check "the current manifest is the new run" "in_progress" "$OUT"

# A second archive with the same created_at must not clobber the first.
COMPLETED=$(wf read software-architect | jq '.status = "complete"')
printf '%s\n' "$COMPLETED" > "$WORK/out/.deep-workflow/software-architect.json"
OUT=$(wf init software-architect "$(manifest_json software-architect)"); RC=$?
check "init refuses to clobber an existing archive" "2" "$RC"

# --- init validates the plan it is given ------------------------------------

# A manifest is hand-editable, so the shape is checked rather than assumed.
new_root
BAD=$(manifest_json | jq '.artifacts[0].kind = "profile"')
OUT=$(wf init software-architect "$BAD"); RC=$?
check "init rejects an artifact with an unknown kind" "2" "$RC"
check "init wrote nothing on a rejected plan" "1" \
  "$([ -f "$WORK/out/.deep-workflow/software-architect.json" ] && echo 0 || echo 1)"

BAD=$(manifest_json | jq '.artifacts[0].slug = ""')
OUT=$(wf init software-architect "$BAD"); RC=$?
check "init rejects an artifact with no slug" "2" "$RC"

BAD=$(manifest_json | jq '.artifacts[0].status = "researching"')
OUT=$(wf init software-architect "$BAD"); RC=$?
check "init rejects an artifact with an unknown status" "2" "$RC"

# No id and an empty subject: the entry that a message built with `//` would
# label as "" and let through.
BAD=$(manifest_json | jq '.artifacts[0] |= (del(.id) | .subject = "")')
OUT=$(wf init software-architect "$BAD"); RC=$?
check "init rejects an unnameable artifact" "2" "$RC"

# status and path each have one sensible starting value, so a caller may omit them.
THIN=$(manifest_json | jq '.artifacts[0] |= del(.status, .path)')
OUT=$(wf init software-architect "$THIN"); RC=$?
check "init accepts an artifact without status or path" "0" "$RC"
OUT=$(wf read software-architect | jq -r '.artifacts[0].status')
check "init defaults a missing status to pending" "pending" "$OUT"
OUT=$(wf read software-architect | jq -r '.artifacts[0] | has("path")')
check "init fills in a missing path as null" "true" "$OUT"

# --- dispatch ---------------------------------------------------------------

OUT=$(wf); RC=$?
check "no subcommand is a usage error" "2" "$RC"

OUT=$(wf bogus software-architect); RC=$?
check "an unknown subcommand is a usage error" "2" "$RC"

# A corrupt manifest is a hard error, not an in-progress run: treating it as
# in_progress would make init exit 3 forever with no way to start over.
printf 'not json' > "$WORK/out/.deep-workflow/corrupt.json"
OUT=$(wf init corrupt "$(manifest_json corrupt)"); RC=$?
check "init on a corrupt manifest is an error, not exit 3" "2" "$RC"
OUT=$(wf read corrupt); RC=$?
check "read on a corrupt manifest exits 1" "1" "$RC"

rm -rf "$WORK"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
