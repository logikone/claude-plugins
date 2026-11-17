#!/usr/bin/env bash
# Exercise both pilot operations with synthetic evidence and local probe stubs.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/review-lib.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
WORK="$T/project"
mkdir -p "$WORK" "$T/bin" "$T/plugin with spaces/scripts"
new_root
export CLAUDE_PROJECT_DIR="$WORK" PATH="$T/bin:$PATH" STUB_DIR="$T"
analysis="$PLUGIN_DIR/jw-analysis.sh"
plugin="$T/plugin with spaces"
companion="$plugin/scripts/codex-companion.mjs"
cat > "$T/bin/claude" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "list" >> "$STUB_DIR/trace"
[[ "$PWD" -ef "$CLAUDE_PROJECT_DIR" && "$*" == "plugin list --json" ]] || exit 1
[[ ! -f "$STUB_DIR/slow" ]] || exec sleep 60
cat "$STUB_DIR/listing"
exit "${LIST_STATUS:-0}"
STUB
chmod +x "$T/bin/claude"
cat > "$companion" <<'STUB'
import fs from 'node:fs';
const dir = process.env.STUB_DIR;
const args = process.argv.slice(2).join(' ');
fs.appendFileSync(dir + '/trace', args + '\n');
if (args === 'setup --json') {
  process.stdout.write(fs.readFileSync(dir + '/setup'));
  process.exitCode = Number(process.env.SETUP_STATUS || 0);
  if (fs.existsSync(dir + '/slow-setup')) setTimeout(() => {}, 60000);
} else if (args === 'task --fresh') {
  fs.writeFileSync(dir + '/received', fs.readFileSync(0));
  console.error('synthetic progress');
  const mode = process.env.REPLY_MODE;
  const good = fs.readFileSync(dir + '/good', 'utf8');
  if (mode === 'queued') console.log('Queued job 7');
  else if (mode === 'late') console.log(JSON.stringify({ ...JSON.parse(good), request_id: 'expired' }));
  else if (mode !== 'empty') process.stdout.write(good);
  // A failed call can still leave a complete result file.
  if (mode === 'denied') process.exitCode = 1;
} else {
  process.exitCode = 1;
}
STUB
listing() {
  jq -nc --arg root "$plugin" '[{id:"codex@openai-codex",enabled:true,installPath:$root}] | '"$1" > "$T/listing"
}
route_case() {
  local desc="$1" expected="$2" reason="$3" trace="$4" result rc
  shift 4
  : > "$T/trace"
  result=$(bash "$analysis" route "$@"); rc=$?
  assert_eq "0/$expected/$reason" "$rc/$(jq -sr '
    if length == 1
    then .[0] | [.route,.reason] | join("/") else empty end' <<< "$result")" "$desc selects $expected"
  assert_eq "analysis route: $expected ($reason)" "$(jq -r '.line' <<< "$result")" "$desc prints the route line"
  if [[ "$expected" == codex ]]; then
    assert_eq "$companion" "$(jq -r '.companion' <<< "$result")" "$desc returns the checked companion path"
  else
    assert_eq false "$(jq 'has("companion")' <<< "$result")" "$desc omits the companion path"
  fi
  assert_eq "$trace" "$(cat "$T/trace")" "$desc runs only the expected probes"
}
groom=(groom-backlog --project PROJ)
both=$'list\nsetup --json'
echo '{"ready":true}' > "$T/setup"
listing '[]'
route_case "absent plugin" local 'no unique enabled plugin' list "${groom[@]}"
listing '.[0].enabled = false'
route_case "disabled plugin" local 'no unique enabled plugin' list "${groom[@]}"
listing '.[0].id = "codex@elsewhere"'
route_case "wrong marketplace" local 'no unique enabled plugin' list "${groom[@]}"
listing '.'
route_case "unsupported operation" local 'unsupported operation' '' draft-standup --project PROJ
route_case "oversize batch" local 'evidence exceeds 32768 bytes' '' "${groom[@]}" --bytes 32769
route_case "negative byte count" local 'invalid byte count' '' "${groom[@]}" --bytes -1
route_case "nonempty byte count required" local 'invalid options' '' "${groom[@]}" --bytes ''
route_case "missing project" local 'missing project' '' groom-backlog
route_case "default policy" codex ready "$both" "${groom[@]}"
local_config="$WORK/.jira-workflow.local.json"
echo '{"codex_offload":{"enabled":false}}' > "$local_config"
route_case "global opt-out" local 'project opted out' '' "${groom[@]}"
echo '{"codex_offload":{"disabled":["PROJ"]}}' > "$local_config"
route_case "disabled project" local 'project opted out' '' "${groom[@]}"
route_case "other project" codex ready "$both" groom-backlog --project OTHER
for bad in '{"enabled":0}' '{"disabled":[null]}'; do
  printf '{"codex_offload":%s}\n' "$bad" > "$local_config"
  route_case "invalid policy $bad" local 'config unavailable' '' "${groom[@]}"
done
rm "$local_config"
cfg '{"codex_offload":{"enabled":false,"disabled":["PROJ"]}}'
route_case "shared opt-out" codex ready "$both" "${groom[@]}"
new_root
echo 'bad' > "$T/listing"
route_case "bad listing" local 'invalid listing' list "${groom[@]}"
listing '. + .'
route_case "ambiguous listing" local 'no unique enabled plugin' list "${groom[@]}"
listing '.[0].errors = ["failed"]'
route_case "plugin load error" local 'plugin error' list "${groom[@]}"
listing '.[0].installPath = "relative"'
route_case "invalid plugin root" local 'invalid plugin root' list "${groom[@]}"
listing '.[0].readFromFolder = (.[0].installPath + "/gone")'
route_case "stale active root" local 'missing companion' list "${groom[@]}"
listing '.[0].readFromFolder = .[0].installPath | .[0].installPath = "/unused"'
route_case "active folder with spaces" codex 'ready' "$both" "${groom[@]}"
listing '.'
LIST_STATUS=127 route_case "missing listing CLI" local 'listing failed' list "${groom[@]}"
touch "$T/slow"
route_case "listing timeout" local 'listing failed' list "${groom[@]}"
rm "$T/slow"
echo 'bad' > "$T/setup"
route_case "malformed setup" local 'invalid setup' "$both" "${groom[@]}"
echo '{"ready":true}' > "$T/setup"
touch "$T/slow-setup"
route_case "setup timeout despite ready text" local 'setup failed' "$both" "${groom[@]}"
rm "$T/slow-setup"
SETUP_STATUS=1 route_case "setup failure despite ready text" local 'setup failed' "$both" "${groom[@]}"
echo '{"ready":false}' > "$T/setup"
route_case "login required" local 'plugin not ready' "$both" "${groom[@]}"
echo '{"ready":"true"}' > "$T/setup"
route_case "invalid readiness type" local 'plugin not ready' "$both" "${groom[@]}"
echo '{"ready":true}' > "$T/setup"
route_case "exact byte limit" codex 'ready' "$both" "${groom[@]}" --bytes 32768
route_case "ready hierarchy review" codex 'ready' "$both" review-hierarchy --project PROJ

printf '#!/bin/sh\necho "{}"\nexit 127\n' > "$T/bin/node"
chmod +x "$T/bin/node"
route_case "unavailable helper" local 'helper unavailable' '' "${groom[@]}"
printf '#!/bin/sh\nexit 0\n' > "$T/bin/node"
route_case "silent helper" local 'helper unavailable' '' "${groom[@]}"
rm "$T/bin/node"

request=$(bash "$analysis" request-id)
next=$(bash "$analysis" request-id)
assert_eq yes "$([[ -n "$next" && -n "$request" && "$next" != "$request" ]] && echo yes)" "requests have fresh IDs"
printf 'R1\nR2\n' > "$T/refs"
cat > "$T/evidence" <<'DATA'
First synthetic line.
Second line: `id` $(exit 1) "quotes" $HOME & <tag>
DATA
jq -n --arg id "$request" --rawfile quote "$T/evidence" '{
  operation:"groom-backlog",request_id:$id,
  items:[{ref:"R1",quotes:[$quote],gaps:["ac"],invest:["testable"],draft_ac:"Draft one criterion."},
         {ref:"R2",quotes:[],gaps:[],invest:[],draft_ac:null}]
}' > "$T/good"
check_result() {
  local expected="$1" desc="$2" op="${3:-groom-backlog}" id="${4:-$request}" out rc
  out=$(bash "$analysis" validate "$op" "$id" "$T/result" --allowed "$T/refs" --evidence "$T/evidence" 2>&1); rc=$?
  if [[ -z "$expected" ]]; then
    assert_eq "0/" "$rc/$out" "$desc"
  else
    assert_eq "1/$expected" "$rc/$out" "$desc"
  fi
}
mutate() { jq "$1" "$T/good" > "$T/result"; }
mutate '.'
check_result '' "groom accepts complete coverage and a literal multiline quote"
check_result 'wrong request ID' "a late reply from a previous request fails" groom-backlog "$next"
check_result 'unsupported operation' "an unsupported operation fails" draft-standup
mutate '.operation = "review-hierarchy"'
check_result 'wrong operation' "the operation must match"
mutate '.items[0].ref = "R3"'
check_result 'unknown ref' "an unknown ref fails"
mutate '.items += [.items[0]]'
check_result 'duplicate ref' "a duplicate ref fails"
mutate '.items |= .[:1]'
check_result 'missing ref' "partial coverage fails"
mutate '.items[0].quotes = ["invented text"]'
check_result 'invalid evidence quote' "a missing quote fails"
mutate '.items[0].invest = ["priority"]'
check_result 'invalid INVEST flag' "an unknown INVEST flag fails"
mutate '.items[0].extra = true'
check_result 'invalid groom fields' "an unexpected field fails"
cat "$T/good" "$T/good" > "$T/result"
check_result 'expected one JSON object' "a stream of objects fails"
: > "$T/result"
check_result 'expected one JSON object' "an empty reply fails"
echo 'Queued job 7' > "$T/result"
check_result 'expected one JSON object' "a queue acknowledgment fails"
mutate '.'
out=$(bash "$analysis" validate groom-backlog "$request" "$T/result" --allowed "$T/refs" 2>&1); rc=$?
assert_eq "1/invalid evidence quote" "$rc/$out" "a quote needs an evidence file"
mutate '.items[].quotes = []'
out=$(bash "$analysis" validate groom-backlog "$request" "$T/result" --allowed "$T/refs" 2>&1); rc=$?
assert_eq "0/" "$rc/$out" "a result without quotes can omit the evidence file"

# Replay the main thread with the checked stub and a file for each stream.
record() { printf '%s\n' "$1" >> "$T/flow"; }
replay() {
  local mode="$1" decision reason='' result="$T/reply" checked
  : > "$T/flow"
  decision=$(bash "$analysis" route "${groom[@]}" --bytes 128)
  record "$(jq -r '.line' <<< "$decision")"
  if [[ "$(jq -r '.route' <<< "$decision")" == codex ]]; then
    checked=$(jq -r '.companion' <<< "$decision")
    [[ "$checked" == "$companion" ]] || return 1
    record foreground
    if ! REPLY_MODE="$mode" node "$checked" task --fresh < "$T/evidence" > "$result" 2> "$T/progress"; then
      reason=denied
    elif [[ "$mode" == timeout || "$mode" == background ]]; then
      # The host status invalidates even a complete late result.
      reason="$mode"
    elif [[ ! -s "$result" ]]; then
      reason=empty
    else
      local diagnostic
      diagnostic=$(bash "$analysis" validate groom-backlog "$request" "$result" --allowed "$T/refs" --evidence "$T/evidence" 2>&1) ||
        reason=${diagnostic:-validation failed}
    fi
    if [[ -z "$reason" ]]; then
      record accepted
    else
      record "analysis route: local (codex reply rejected: $reason)"
      result="$T/good"
    fi
  else
    result="$T/good"
  fi
  [[ "$result" == "$T/good" ]] && record local
  jq -r '.items[] | select(.draft_ac != null) | [.ref, .draft_ac] | @tsv' "$result" > "$T/draft"
  record confirmation
  record write-intent
}
listing '[]'
replay absent
local_flow=$'local\nconfirmation\nwrite-intent'
assert_eq $'analysis route: local (no unique enabled plugin)\n'"$local_flow" "$(cat "$T/flow")" "the absent route uses the original sequence without dispatch"
expected_draft=$(printf 'R1\tDraft one criterion.')
assert_eq "$expected_draft" "$(cat "$T/draft")" "the absent route preserves the draft"
listing '.'
ready_line='analysis route: codex (ready)'
for mode in denied timeout late queued background empty; do
  replay "$mode"
  case "$mode" in
    late) reason='wrong request ID' ;;
    queued) reason='expected one JSON object' ;;
    *) reason="$mode" ;;
  esac
  fallback_flow=$(printf '%s\nforeground\nanalysis route: local (codex reply rejected: %s)\n%s' "$ready_line" "$reason" "$local_flow")
  assert_eq "$fallback_flow" "$(cat "$T/flow")" "$mode triggers one local analysis and one write intent"
  assert_eq "$expected_draft" "$(cat "$T/draft")" "$mode preserves the original draft"
done
replay ready
assert_eq yes "$(cmp -s "$T/evidence" "$T/received" && echo yes)" "stdin preserves literal multiline evidence"
assert_eq 'synthetic progress' "$(cat "$T/progress")" "stderr captures companion progress"
assert_eq "$ready_line"$'\nforeground\naccepted\nconfirmation\nwrite-intent' "$(cat "$T/flow")" "a valid reply skips local analysis"

# Use the real count check, digest, and plan with one synthetic empty container.
TODAY="$REVIEW_DAY"
chk "$(chk_input "$(arr "$(rissue PROJ-1 Epic 1 indeterminate null)")" '[]')" \
  --expect containers=1 --expect children=0 --expect recent_closed=0 --expect probe=0
assert_eq 0 "$RC" "the synthetic report passes all four counts"
printf '%s\n' "$OUT" > "$T/report"
review digest "$T/report"
assert_eq 0 "$RC" "the checked report produces a digest"
printf '%s\n' "$OUT" > "$T/evidence"
printf 'act-1\nno-parent-1\n' > "$T/refs"
jq -n --arg id "$request" '{operation:"review-hierarchy",request_id:$id,items:[
  {ref:"act-1",quotes:["empty-container"],reason:null,proposals:[
    {kind:"none",title:"Keep the container",rationale:"The project still needs this container.",
     evidence:["PROJ-1"],covers:["empty-container"],actions:[]}]},
  {ref:"no-parent-1",quotes:[],proposals:[],reason:"No suitable parent."}]}' > "$T/result"
check_result '' "hierarchy accepts a proposal and a reason" review-hierarchy
jq '[.items[].proposals[]]' "$T/result" > "$T/proposals"
review plan --report "$T/report" --proposals "$T/proposals" --format json
assert_eq 0 "$RC" "the proposal passes plan"
assert_jq "the plan covers every act finding" "$OUT" '.uncovered_act == []'
review plan --report "$T/report" --proposals "$T/proposals" --format md
assert_eq 0 "$RC" "the accepted proposal produces Markdown"
jq '[.items[].proposals[] | .kind = "edit" | .actions = [{action:"unknown"}]]' "$T/result" > "$T/proposals"
review plan --report "$T/report" --proposals "$T/proposals" --format json
assert_eq 2 "$RC" "plan rejects an illegal action"
align_finish
