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

# --- add --------------------------------------------------------------------

new_root
wf init software-architect "$(manifest_json)" >/dev/null

OUT=$(wf add software-architect \
  '{"kind":"report","subject":"event-driven architecture tradeoffs","slug":"event-driven-architecture-tradeoffs","status":"pending","path":null,"note":"supporting"}'); RC=$?
check "add prints the id it assigned" "a2" "$OUT"

OUT=$(wf read software-architect | jq -r '.artifacts | length')
check "add appends rather than replaces" "2" "$OUT"

OUT=$(wf read software-architect | jq -r '.artifacts[0].id')
check "add left the first artifact alone" "a1" "$OUT"

OUT=$(wf add software-architect \
  '{"kind":"report","subject":"platform team topologies","slug":"platform-team-topologies","status":"pending","path":null,"note":"supporting"}'); RC=$?
check "add assigns sequential ids" "a3" "$OUT"

OUT=$(wf read software-architect | jq -r '.updated_at')
check "add bumped updated_at" "changed" \
  "$([[ "$OUT" != "2026-09-03T12:00:00Z" ]] && echo changed || echo unchanged)"

OUT=$(wf add software-architect '{"not":'); RC=$?
check "add rejects invalid JSON" "2" "$RC"

# A missing manifest is reported before the artifact's shape is judged.
OUT=$(wf add missing-run '{"kind":"report"}'); RC=$?
check "add on a missing manifest exits 1" "1" "$RC"

OUT=$(wf add software-architect '{"kind":"profile","subject":"x","slug":"x"}'); RC=$?
check "add rejects an unknown kind" "2" "$RC"

OUT=$(wf add software-architect '{"kind":"report","slug":"x"}'); RC=$?
check "add rejects an artifact with no subject" "2" "$RC"

OUT=$(wf add software-architect '{"kind":"report","subject":"x"}'); RC=$?
check "add rejects an artifact with no slug" "2" "$RC"

OUT=$(wf read software-architect | jq -r '.artifacts | length')
check "a rejected artifact was not appended" "3" "$OUT"

OUT=$(wf add software-architect '{"kind":"report","subject":"thin","slug":"thin"}'); RC=$?
check "add accepts an artifact without status or path" "a4" "$OUT"
OUT=$(wf read software-architect | jq -r '.artifacts[3].status')
check "add defaults a missing status to pending" "pending" "$OUT"
OUT=$(wf read software-architect | jq -r '.artifacts[3].path')
check "add fills in a missing path as null" "null" "$OUT"

OUT=$(wf add software-architect); RC=$?
check "add with too few arguments is a usage error" "2" "$RC"

# --- mark -------------------------------------------------------------------

OUT=$(wf mark software-architect a1 done "$WORK/out/software-architect.json"); RC=$?
check "mark succeeds" "0" "$RC"

OUT=$(wf read software-architect | jq -r '.artifacts[0].status')
check "mark set the status" "done" "$OUT"

OUT=$(wf read software-architect | jq -r '.artifacts[0].path')
check "mark normalized an absolute path to repo-relative" \
  "out/software-architect.json" "$OUT"

OUT=$(wf mark software-architect a2 done "out/research/event-driven.json"); RC=$?
check "mark accepts an already-relative path" "0" "$RC"
OUT=$(wf read software-architect | jq -r '.artifacts[1].path')
check "mark left the relative path unchanged" "out/research/event-driven.json" "$OUT"

# Regenerating overwrites the path of an artifact that is already done.
OUT=$(wf mark software-architect a1 done "out/software-architect-v2.json"); RC=$?
check "mark overwrites the path of a done artifact" "0" "$RC"
OUT=$(wf read software-architect | jq -r '.artifacts[0].path')
check "the second mark's path replaced the first" \
  "out/software-architect-v2.json" "$OUT"

OUT=$(wf mark software-architect a3 skipped "" "no sources found"); RC=$?
check "mark records a note with a skip" "0" "$RC"
OUT=$(wf read software-architect | jq -r '.artifacts[2].note')
check "the skip reason is on the artifact" "no sources found" "$OUT"
OUT=$(wf read software-architect | jq -r '.artifacts[2].path')
check "a skipped artifact keeps a null path" "null" "$OUT"

OUT=$(wf mark software-architect a9 done); RC=$?
check "mark on an unknown id is a usage error" "2" "$RC"

OUT=$(wf mark software-architect a1 bogus); RC=$?
check "mark rejects an unknown status" "2" "$RC"

OUT=$(wf mark missing-run a1 done); RC=$?
check "mark on a missing manifest exits 1" "1" "$RC"

# --- next -------------------------------------------------------------------

new_root
wf init software-architect "$(manifest_json)" >/dev/null
wf add software-architect \
  '{"kind":"report","subject":"event-driven architecture tradeoffs","slug":"event-driven-architecture-tradeoffs","status":"pending","path":null,"note":"supporting"}' >/dev/null
wf add software-architect \
  '{"kind":"report","subject":"platform team topologies","slug":"platform-team-topologies","status":"pending","path":null,"note":"supporting"}' >/dev/null

OUT=$(wf next software-architect | jq -r '.id'); RC=$?
check "next returns the first pending artifact" "a1" "$OUT"

wf mark software-architect a1 done "out/software-architect.json"
OUT=$(wf next software-architect | jq -r '.id'); RC=$?
check "next skips a done artifact" "a2" "$OUT"

wf mark software-architect a2 skipped "" "not needed"
OUT=$(wf next software-architect | jq -r '.id'); RC=$?
check "next skips a skipped artifact" "a3" "$OUT"

OUT=$(wf next software-architect | jq -r '.subject'); RC=$?
check "next returns the whole artifact object" "platform team topologies" "$OUT"

wf mark software-architect a3 done "out/research/platform-team-topologies.json"
OUT=$(wf next software-architect); RC=$?
check "next exits 1 when nothing is pending" "1" "$RC"
check "next prints nothing when nothing is pending" "" "$OUT"

OUT=$(wf next missing-run); RC=$?
check "next on a missing manifest exits 1" "1" "$RC"

# --- done and paths ---------------------------------------------------------

OUT=$(wf paths software-architect | tr '\n' ' '); RC=$?
check "paths lists only done artifacts, in order, absolutized" \
  "$WORK/out/software-architect.json $WORK/out/research/platform-team-topologies.json " "$OUT"

OUT=$(wf paths missing-run); RC=$?
check "paths on a missing manifest exits 1" "1" "$RC"

OUT=$(wf done software-architect | jq -r 'length')
check "done returns only the done artifacts" "2" "$OUT"

OUT=$(wf done software-architect | jq -r '.[0].path')
check "done absolutizes a repo-relative path" \
  "$WORK/out/software-architect.json" "$OUT"

OUT=$(wf done software-architect | jq -r '.[0].note')
check "done carries the whole artifact, not just the path" "primary" "$OUT"

OUT=$(wf done software-architect | jq -r '[.[].status] | unique | .[0]')
check "done never includes a skipped artifact" "done" "$OUT"

# An artifact marked done with no path must not become the bare project root.
wf add software-architect \
  '{"kind":"report","subject":"pathless","slug":"pathless","status":"pending","path":null,"note":"supporting"}' >/dev/null
wf mark software-architect a4 done
OUT=$(wf done software-architect | jq -r '.[2].path')
check "done leaves a null path null" "null" "$OUT"
OUT=$(wf paths software-architect | wc -l | tr -d ' ')
check "paths omits an artifact with no path" "2" "$OUT"
wf mark software-architect a4 skipped "" "test fixture"

OUT=$(wf done missing-run); RC=$?
check "done on a missing manifest exits 1" "1" "$RC"

# --- list -------------------------------------------------------------------

OUT=$(wf list | wc -l | tr -d ' '); RC=$?
check "list shows the one in_progress run" "1" "$OUT"

OUT=$(wf list | cut -f3); RC=$?
check "list counts done over total" "2/4" "$OUT"

OUT=$(wf list | cut -f2); RC=$?
check "list carries the subject" "Software Architect" "$OUT"

# --- complete ---------------------------------------------------------------

OUT=$(wf complete software-architect); RC=$?
check "complete succeeds" "0" "$RC"

OUT=$(wf read software-architect | jq -r '.status')
check "complete set the run status" "complete" "$OUT"

OUT=$(wf read software-architect | jq -r '.component // "absent"')
check "complete without a component leaves the field unset" "absent" "$OUT"

OUT=$(wf list | wc -l | tr -d ' '); RC=$?
check "a complete run drops out of list" "0" "$OUT"

OUT=$(wf complete missing-run); RC=$?
check "complete on a missing manifest exits 1" "1" "$RC"

# An archived predecessor must never appear in list.
wf init software-architect "$(manifest_json)" >/dev/null
OUT=$(wf list | wc -l | tr -d ' '); RC=$?
check "list ignores archive files" "1" "$OUT"

# The generated component is part of the run's record, and it arrives as an
# absolute path from deep-generate's COMPONENT: line.
OUT=$(wf complete software-architect \
  "$WORK/out/.claude/agents/software-architect.md"); RC=$?
check "complete accepts a component path" "0" "$RC"
OUT=$(wf read software-architect | jq -r '.component')
check "complete records the component, relativized" \
  "out/.claude/agents/software-architect.md" "$OUT"
OUT=$(wf read software-architect | jq -r '.status')
check "complete with a component still completes the run" "complete" "$OUT"

# --- argument guards --------------------------------------------------------

# Every subcommand rejects a wrong argument count rather than guessing.
OUT=$(wf path a b); RC=$?
check "path rejects an extra argument" "2" "$RC"
OUT=$(wf init software-architect); RC=$?
check "init rejects a missing manifest argument" "2" "$RC"
OUT=$(wf read); RC=$?
check "read rejects a missing slug" "2" "$RC"
OUT=$(wf list extra); RC=$?
check "list rejects any argument" "2" "$RC"
OUT=$(wf add software-architect '{}' extra); RC=$?
check "add rejects an extra argument" "2" "$RC"
OUT=$(wf mark software-architect a1 done p n extra); RC=$?
check "mark rejects a seventh argument" "2" "$RC"
OUT=$(wf next); RC=$?
check "next rejects a missing slug" "2" "$RC"
OUT=$(wf paths software-architect extra); RC=$?
check "paths rejects an extra argument" "2" "$RC"
OUT=$(wf complete); RC=$?
check "complete rejects a missing slug" "2" "$RC"
OUT=$(wf done software-architect extra); RC=$?
check "done rejects an extra argument" "2" "$RC"
OUT=$(wf complete software-architect a b); RC=$?
check "complete rejects a fourth argument" "2" "$RC"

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
