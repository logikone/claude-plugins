#!/usr/bin/env bash
# Shared helpers for the jw-align tests. A test sources this file and never
# runs it alone. It carries the assert harness of jw-dor-test.sh, the builders
# for check input, and a runner that keeps stdout, stderr, and the exit code.
#
# Fixture keys use the prefix PROJ. A key from another project uses OTHER.

ALIGN_TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_DIR="$(cd "$ALIGN_TESTS_DIR/.." && pwd)"
ALIGN="$PLUGIN_DIR/jw-align.sh"

PASS=0
FAIL=0
RC=0
OUT=""
ERR=""
WORK=""

assert_eq() {
  local expected="$1" actual="$2" desc="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected '$expected', got '$actual')"; ((FAIL++)) || true
  fi
}

# assert_jq <desc> <json> <jq filter>: pass when the filter is true.
assert_jq() {
  local desc="$1" json="$2" filter="$3"
  if printf '%s' "$json" | jq -e "$filter" >/dev/null 2>&1; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (filter '$filter' on: $json)"; ((FAIL++)) || true
  fi
}

# align_finish: print the totals and exit with the test status.
align_finish() {
  echo
  echo "Results: $PASS passed, $FAIL failed"
  [[ "$FAIL" -eq 0 ]]
}

# new_root: a throwaway project root whose shared config anchors at Program.
new_root() {
  [ -n "$WORK" ] && [ -d "$WORK" ] || WORK=$(mktemp -d)
  printf '%s' '{"jira_projects":["PROJ"],"default_project":"PROJ","hierarchy":{"anchor_type":"Program"}}' \
    > "$WORK/.jira-workflow.json"
}

# cfg <json>: replace the shared config of the current root.
cfg() { printf '%s' "$1" > "$WORK/.jira-workflow.json"; }

# hier <json>: replace the shared config with one holding this hierarchy block.
hier() {
  cfg "$(jq -nc --argjson h "$1" '{jira_projects: ["PROJ"], default_project: "PROJ", hierarchy: $h}')"
}

# types_json: the standard issue types, as getJiraProjectIssueTypesMetadata
# lists them.
types_json() {
  jq -nc '[["Strategic Initiative", 4], ["Program", 3], ["Project", 2], ["Epic", 1],
           ["Story", 0], ["Bug", 0], ["Discovery", 0], ["Support", 0], ["Incident", 0],
           ["Sub-task", -1]]
          | map({name: .[0], hierarchyLevel: .[1], subtask: (.[1] < 0)})'
}

# issue KEY TYPE LEVEL CAT PARENT [FIELDS_JSON]: one complete issue. CAT is
# new, indeterminate, or done. PARENT is a key or the word null. A key becomes
# a nested parent that holds only the key. FIELDS_JSON merges into fields.
issue() {
  local key="$1" type="$2" level="$3" cat="$4" parent="$5" over="${6:-}"
  [ -n "$over" ] || over='{}'
  jq -nc --arg key "$key" --arg type "$type" --argjson level "$level" \
    --arg cat "$cat" --arg parent "$parent" --argjson o "$over" '
    ({new: "To Do", indeterminate: "In Progress", done: "Done"}[$cat]) as $name
    | {key: $key,
       fields: ({
         summary: ("Summary of " + $key),
         status: {name: $name, statusCategory: {key: $cat, name: $name}},
         issuetype: {name: $type, hierarchyLevel: $level},
         priority: {name: "Medium"},
         labels: [],
         parent: (if $parent == "null" then null else {key: $parent} end),
         duedate: null,
         issuelinks: [],
         description: null,
         updated: null
       } + $o)}'
}

# ext KEY TYPE LEVEL CAT [PRIORITY]: a nested parent from another project, in
# the shape Jira returns.
ext() {
  jq -nc --arg key "$1" --arg type "$2" --argjson level "$3" --arg cat "$4" \
    --arg pr "${5:-Medium}" '
    {key: $key,
     fields: {issuetype: {name: $type, hierarchyLevel: $level},
              status: {statusCategory: {key: $cat}},
              priority: {name: $pr}}}'
}

# parent_ext KEY TYPE LEVEL CAT [PRIORITY]: FIELDS_JSON that sets a nested
# parent from another project.
parent_ext() { printf '{"parent": %s}' "$(ext "$@")"; }

# arr JSON...: a JSON array of the arguments.
arr() { printf '%s\n' "$@" | jq -sc .; }

# pile ISSUES_JSON ANCESTORS_JSON [TYPES_JSON]: the input of check.
pile() {
  jq -nc --argjson i "$1" --argjson a "$2" --argjson t "${3:-$(types_json)}" \
    '{issues: $i, ancestors: $a, types: $t}'
}

# align ARGS...: run jw-align.sh with the project root. Stdin is the input.
# Sets OUT, ERR, and RC in the caller's shell.
align() {
  local errf
  errf=$(mktemp)
  OUT=$(CLAUDE_PROJECT_DIR="$WORK" bash "$ALIGN" "$@" 2>"$errf")
  RC=$?
  ERR=$(cat "$errf")
  rm -f "$errf"
}

# run_align ARGS...: align, then print stdout and return the exit code. A
# command substitution hides ERR, so read ERR only after a plain call.
run_align() {
  align "$@"
  printf '%s' "$OUT"
  return "$RC"
}

# split_pile PILE_JSON N: print N chunk inputs, one compact JSON object per
# line. Every chunk keeps the same ancestors and types. The issues go to the
# chunks round-robin, so any one chunk can hold a mix of verdicts.
split_pile() {
  printf '%s' "$1" | jq -c --argjson n "$2" '
    . as $p
    | range(0; $n) as $i
    | $p + {issues: [$p.issues | to_entries[] | select(.key % $n == $i) | .value]}'
}
