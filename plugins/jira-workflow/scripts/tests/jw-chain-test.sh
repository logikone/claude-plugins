#!/usr/bin/env bash
# Test the merge chain in an isolated state directory.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHAIN="$SCRIPT_DIR/../jw-chain.sh"
WORK=$(mktemp -d) || exit 1
trap 'rm -rf "$WORK"' EXIT
export XDG_STATE_HOME="$WORK/xdg"
export JW_CHAIN_DIR="$WORK/chain state"
project=TEST
key="$project-1"
PASS=0
FAIL=0

assert_eq() {
  local expected="$1" actual="$2" desc="$3"
  if [[ $actual == "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected '$expected', got '$actual')"; ((FAIL++)) || true
  fi
}

chain() {
  OUT=$("$BASH" "$CHAIN" "$@" 2>"$WORK/stderr")
  RC=$?
}

assert_error() {
  assert_eq 2 "$RC" "$1 exits 2"
  assert_eq 'JW-CHAIN FAILED' "${OUT%%: *}" "$1 reports the error on stdout"
}

chain get "$key"
assert_eq '1/' "$RC/$OUT" "get on a missing issue exits 1 with empty stdout"
chain set "$key" kickoff --branch feature
assert_eq 0 "$RC" "set creates a checkpoint"
chain get "$key"
assert_eq 0 "$RC" "get reads the checkpoint"
assert_eq true "$(jq -r --arg key "$key" '.key == $key and .step == "kickoff" and
  .branch == "feature" and has("pr") and .pr == null and (.updated | fromdateiso8601 > 0)' <<< "$OUT")" \
  "the checkpoint records the issue, step, branch, PR, and UTC time"

chain set "$key" pr --pr 42
assert_eq 0 "$RC" "set advances the step"
chain set "$key" pr
assert_eq 0 "$RC" "set accepts the same step"
chain set "$key" build
assert_error "a backward step"
chain set "$key" unknown
assert_error "an unknown step"
chain set "../$key" kickoff
assert_error "an invalid key"
chain set "$key" watch --pr abc
assert_error "an invalid PR number"
chain get "$key"
assert_eq 'pr/42/feature' "$(jq -r '[.step, .pr, .branch] | join("/")' <<< "$OUT")" \
  "set preserves metadata and rejected writes preserve the step"

assert_eq "$key.json" "$(ls -A "$JW_CHAIN_DIR" 2>/dev/null)" "atomic writes leave only the state file"
assert_eq '' "$(ls -A "$XDG_STATE_HOME" 2>/dev/null)" "JW_CHAIN_DIR overrides XDG_STATE_HOME"
if [[ -f "$JW_CHAIN_DIR/$key.json" ]]; then
  printf 'broken\n' > "$JW_CHAIN_DIR/$key.json"
fi
chain get "$key"
assert_error "a damaged checkpoint"
chain set "$key" watch
assert_error "an update to a damaged checkpoint"
chain clear "$key"
assert_eq 0 "$RC" "clear removes the checkpoint"
chain get "$key"
assert_eq '1/' "$RC/$OUT" "get after clear exits 1 with empty stdout"

export CLAUDE_PROJECT_DIR="$WORK"
printf '%s\n' '{"watch_script":"/shared/watch","merge_script":"/shared/merge"}' > "$WORK/.jira-workflow.json"
for setting in watch_script merge_script; do
  bash "$SCRIPT_DIR/../jw-config.sh" get "$setting" >/dev/null 2>&1
  assert_eq 1 "$?" "$setting requires a local value"
done
printf '%s\n' '{"watch_script":"/local/watch","merge_script":"/local/merge"}' > "$WORK/.jira-workflow.local.json"
for setting in watch_script merge_script; do
  assert_eq "/local/${setting%_script}" "$(bash "$SCRIPT_DIR/../jw-config.sh" get "$setting")" "$setting reads the local path"
done

echo
echo "Results: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
