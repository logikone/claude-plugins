#!/usr/bin/env bash
# Check the instructions that connect jira-start to the ranking scripts.
set -uo pipefail

test_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=align-lib.sh
. "$test_dir/align-lib.sh"
root="$(cd "$test_dir/../.." && pwd)"
skill="$root/skills/jira-start/SKILL.md"
recipe="$root/references/container-triage.md"

section() {
  awk -v title="$1" '
    /^##+ / { if (active) exit; active = ($0 == title) }
    active { print }
  ' "$skill"
}

contains() {
  local description="$1" body="$2" phrase
  shift 2
  for phrase in "$@"; do
    if [[ "$body" != *"$phrase"* ]]; then
      assert_eq "$phrase" "missing" "$description"
      return
    fi
  done
  assert_eq "present" "present" "$description"
}

load=$(section '### Step 1 — Load the Issue')
mode=$(section '### Container mode')
refs=$(section '## Reference Files')
contains "Step 1 routes containers by level with the Epic fallback" "$load" \
  'issuetype.hierarchyLevel' 'above 0' 'missing' 'Epic' 'Container mode'
contains "container mode calls the recipe and ranker" "$mode" 'container-triage.md' 'jw-rank.sh'
contains "container mode bypasses the leaf workflow" "$mode" 'Step 2b' 'Step 3' 'Step 5' 'Step 7'
contains "the end offers a transition and a fresh start on a leaf" "$mode" 'In Progress' 'Start now' 'Step 1'
contains "the reference list names the recipe" "$refs" 'references/container-triage.md'
[[ -s "$recipe" ]]
assert_eq 0 "$?" "the fetch recipe ships with the skill"
if [[ -s "$recipe" ]]; then
  body=$(cat "$recipe")
  contains "the recipe checks each bounded search" "$body" 'alignment-fetch.md' 'parent in (' 'searchResultMode' '500' 'exit 2'
  contains "the recipe checks first-pass candidates before ranking again" "$body" \
    'jw-rank.sh" check' '.groups.start_now' 'jw-dor.sh" check' 'jw-rank.sh" check --dor'
fi

align_finish
