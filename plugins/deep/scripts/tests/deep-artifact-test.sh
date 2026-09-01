#!/usr/bin/env bash
# Unit tests for deep-artifact.sh — slug derivation, paths, and safe writes.
set -uo pipefail

DEEP_ARTIFACT="$(cd "$(dirname "$0")/.." && pwd)/deep-artifact.sh"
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

art() {
  CLAUDE_PROJECT_DIR="$WORK" bash "$DEEP_ARTIFACT" "$@" 2>/dev/null
  # Callers capture this via `RC=$?` after the command substitution; a
  # subshell cannot set RC in the caller directly.
  return $?
}

RC=0
new_root

# --- slug -------------------------------------------------------------------

OUT=$(art slug "Cardiothoracic Surgeon"); RC=$?
check "slug lowercases and hyphenates" "cardiothoracic-surgeon" "$OUT"

OUT=$(art slug "  C++ / Rust  Engineer!  "); RC=$?
check "slug collapses runs and trims edges" "c-rust-engineer" "$OUT"

OUT=$(art slug "LLM context windows"); RC=$?
check "slug handles a research topic" "llm-context-windows" "$OUT"

# --- path -------------------------------------------------------------------

OUT=$(art path profile neurosurgeon); RC=$?
check "profile path" "$WORK/out/neurosurgeon.json" "$OUT"

OUT=$(art path persona neurosurgeon); RC=$?
check "persona companion path" "$WORK/out/neurosurgeon-persona.md" "$OUT"

OUT=$(art path checklists neurosurgeon); RC=$?
check "checklists companion path" "$WORK/out/neurosurgeon-checklists.md" "$OUT"

# Reports nest one level deeper than profession profiles.
OUT=$(art path report llm-context-windows); RC=$?
check "report path nests under research/" "$WORK/out/research/llm-context-windows.json" "$OUT"

OUT=$(art path report-md llm-context-windows); RC=$?
check "report companion path" "$WORK/out/research/llm-context-windows.md" "$OUT"

OUT=$(art path bogus neurosurgeon); RC=$?
check "an unknown path kind is a usage error" "2" "$RC"

# --- check ------------------------------------------------------------------

PROFILE="$WORK/out/neurosurgeon.json"

OUT=$(art check "$PROFILE"); RC=$?
check "check exits 1 when the artifact is absent" "1" "$RC"
check "check prints nothing on a miss" "" "$OUT"
check "check does not create the file" "absent" "$([[ -f "$PROFILE" ]] && echo present || echo absent)"

mkdir -p "$WORK/out"
printf 'not json' > "$PROFILE"
OUT=$(art check "$PROFILE"); RC=$?
check "a corrupt artifact reads as a miss, not an error" "1" "$RC"
rm -f "$PROFILE"

# --- init -------------------------------------------------------------------

art init "$PROFILE" "Neurosurgeon" neurosurgeon true >/dev/null; RC=$?
check "init exits 0" "0" "$RC"
check "init creates the output directory" "present" "$([[ -f "$PROFILE" ]] && echo present || echo absent)"

OUT=$(jq -r '.profession' "$PROFILE")
check "init records the profession" "Neurosurgeon" "$OUT"

OUT=$(jq -r '.live_search_used' "$PROFILE")
check "init records live_search_used as a boolean" "true" "$OUT"

OUT=$(jq -r '.generated_at' "$PROFILE")
check "init stamps generated_at" "$(date -u +%Y-%m-%d)" "$OUT"

# init must never silently clobber an existing profile — that is what
# put-block is for.
OUT=$(art init "$PROFILE" "Neurosurgeon" neurosurgeon); RC=$?
check "init refuses to overwrite an existing artifact" "1" "$RC"

# --- put-block --------------------------------------------------------------

art put-block "$PROFILE" persona '{"archetype":"The Calm Operator"}' >/dev/null; RC=$?
check "put-block exits 0" "0" "$RC"

art put-block "$PROFILE" blueprint '{"phases":["a","b"]}' >/dev/null; RC=$?
OUT=$(jq -r '.persona.archetype' "$PROFILE")
check "put-block preserves a sibling block" "The Calm Operator" "$OUT"

OUT=$(jq -r '.blueprint.phases | length' "$PROFILE")
check "put-block writes the new block" "2" "$OUT"

OUT=$(jq -r '.profession' "$PROFILE")
check "put-block preserves the top-level metadata" "Neurosurgeon" "$OUT"

art put-block "$PROFILE" persona '{"archetype":"The Second Take"}' >/dev/null
OUT=$(jq -r '.persona.archetype' "$PROFILE")
check "put-block replaces rather than merges a block" "The Second Take" "$OUT"

OUT=$(art put-block "$PROFILE" persona 'not json'); RC=$?
check "put-block rejects a non-JSON block value" "2" "$RC"

OUT=$(art put-block "$WORK/out/missing.json" persona '{}'); RC=$?
check "put-block exits 1 when the artifact does not exist" "1" "$RC"

# --- put-task ---------------------------------------------------------------

art put-block "$PROFILE" checklists '{"daily_excellence":["read the chart"],"common_tasks":{"pre-op":["scrub"]}}' >/dev/null

art put-task "$PROFILE" "patient handoff" '["state the plan","confirm receipt"]' >/dev/null; RC=$?
check "put-task exits 0" "0" "$RC"

OUT=$(jq -r '.checklists.common_tasks["patient handoff"] | length' "$PROFILE")
check "put-task adds the named task" "2" "$OUT"

OUT=$(jq -r '.checklists.common_tasks["pre-op"][0]' "$PROFILE")
check "put-task preserves the other tasks" "scrub" "$OUT"

OUT=$(jq -r '.checklists.daily_excellence[0]' "$PROFILE")
check "put-task preserves daily_excellence" "read the chart" "$OUT"

OUT=$(art put-task "$PROFILE" "bad" '{"not":"an array"}'); RC=$?
check "put-task rejects a non-array value" "2" "$RC"

# `--task` on a brand-new profile: daily_excellence must exist as an empty
# array, because the companion writer and deep:generate both read that key.
FRESH="$WORK/out/fresh-task.json"
art init "$FRESH" "Fresh" fresh-task >/dev/null
art put-task "$FRESH" "pre-shift briefing" '["check the board"]' >/dev/null
OUT=$(jq -r '.checklists.daily_excellence | type' "$FRESH")
check "put-task on a fresh profile seeds daily_excellence as an array" "array" "$OUT"

OUT=$(jq -r '.checklists.daily_excellence | length' "$FRESH")
check "the seeded daily_excellence is empty" "0" "$OUT"

# --- merge ------------------------------------------------------------------

art merge "$PROFILE" '{"summary":"A refreshed summary","core_competencies":[1,2,3]}' >/dev/null; RC=$?
check "merge exits 0" "0" "$RC"

OUT=$(jq -r '.summary' "$PROFILE")
check "merge writes the new keys" "A refreshed summary" "$OUT"

OUT=$(jq -r '.persona.archetype' "$PROFILE")
check "merge preserves the generated blocks" "The Second Take" "$OUT"

OUT=$(jq -r '.checklists.common_tasks["pre-op"][0]' "$PROFILE")
check "merge preserves nested blocks it does not name" "scrub" "$OUT"

OUT=$(art merge "$PROFILE" '["not","an","object"]'); RC=$?
check "merge rejects a non-object value" "2" "$RC"

# --- write ------------------------------------------------------------------

REPORT=$(art path report llm-context-windows)
art write "$REPORT" '{"topic":"LLM context windows","key_findings":["a","b","c"]}' >/dev/null; RC=$?
check "write exits 0" "0" "$RC"
check "write creates the nested research directory" "present" "$([[ -f "$REPORT" ]] && echo present || echo absent)"

OUT=$(jq -r '.key_findings | length' "$REPORT")
check "write stores the report body" "3" "$OUT"

OUT=$(art write "$REPORT" '["not","an","object"]'); RC=$?
check "write rejects a non-object artifact" "2" "$RC"

# --- hygiene ----------------------------------------------------------------

OUT=$(jq -e '.' "$PROFILE" >/dev/null 2>&1 && echo valid || echo invalid)
check "the profile is still valid JSON after every write" "valid" "$OUT"

# mktemp scratch files must not survive an atomic write.
OUT=$(find "$WORK/out" -name '*.json.*' | wc -l | tr -d ' ')
check "no mktemp debris is left behind" "0" "$OUT"

OUT=$(art check "$PROFILE"); RC=$?
check "check reports the artifact date after writes" "$(date -u +%Y-%m-%d)" "$OUT"

OUT=$(art put-block "$PROFILE" persona); RC=$?
check "put-block with too few arguments is a usage error" "2" "$RC"

OUT=$(art); RC=$?
check "no command is a usage error" "2" "$RC"

rm -rf "$WORK"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
