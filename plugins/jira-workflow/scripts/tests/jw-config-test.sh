#!/usr/bin/env bash
# Unit tests for scripts/jw-config.sh — the skill-facing config resolver.
# The distinction that matters here: unlike load-config.sh (hooks), this
# resolver lets the local file override project-wide settings.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
JW_CONFIG="$(cd "$SCRIPT_DIR/.." && pwd)/jw-config.sh"

PASS=0
FAIL=0
RC=0

assert_eq() {
  local expected="$1" actual="$2" desc="$3"
  if [[ "$actual" == "$expected" ]]; then
    echo "PASS: $desc"; ((PASS++)) || true
  else
    echo "FAIL: $desc (expected '$expected', got '$actual')"; ((FAIL++)) || true
  fi
}

# Runs jw-config.sh in a throwaway project root seeded with the given shared
# and local config. Echoes stdout; sets RC to the exit status.
run_cfg() {
  local shared="$1" local_cfg="$2"; shift 2
  local tmpdir out
  tmpdir=$(mktemp -d)
  [[ "$shared" != "-" ]] && printf '%s' "$shared" > "$tmpdir/.jira-workflow.json"
  [[ "$local_cfg" != "-" ]] && printf '%s' "$local_cfg" > "$tmpdir/.jira-workflow.local.json"
  local rc
  out=$(CLAUDE_PROJECT_DIR="$tmpdir" bash "$JW_CONFIG" "$@" 2>/dev/null)
  rc=$?
  rm -rf "$tmpdir"
  printf '%s' "$out"
  # Callers capture this via `RC=$?` after the command substitution; a
  # subshell cannot set RC in the caller directly.
  return $rc
}

BOTH='{"jira_projects":["WEB","API"],"default_project":"WEB","agile_stance":"textbook","sprint_auto_add":false,"branch_excludes":["main","release/*"]}'
LOCAL='{"user_prefix":"dev","agile_stance":"pragmatic","branch_excludes":["scratch/*"]}'

# Local overrides win — the behavior that separates this from load-config.sh
out=$(run_cfg "$BOTH" "$LOCAL" get agile_stance); RC=$?
assert_eq "pragmatic" "$out" "local config overrides agile_stance for skills"

out=$(run_cfg "$BOTH" '-' get agile_stance); RC=$?
assert_eq "textbook" "$out" "shared agile_stance applies when no local file exists"

out=$(run_cfg "$BOTH" "$LOCAL" get user_prefix); RC=$?
assert_eq "dev" "$out" "user_prefix comes from the local file"

# branch_excludes is additive, not replaced — a local file adds to the project
# list rather than dropping main/release
out=$(run_cfg "$BOTH" "$LOCAL" get branch_excludes); RC=$?
assert_eq $'main\nrelease/*\nscratch/*' "$out" "branch_excludes merges additively and stays unique"

# require_epic_link defaults to true. A local file can override it, in the
# same way as agile_stance. The false cases matter most. This key lets a
# project with no epic layer stop reporting a DoR gap it cannot close. A
# boolean false must read as a value, not as an absent key. The explicit null
# check in jw_merged_config enforces that.
out=$(run_cfg "$BOTH" '-' get require_epic_link); RC=$?
assert_eq "true" "$out" "require_epic_link defaults to true when unset"

out=$(run_cfg '{"jira_projects":["WEB"],"require_epic_link":false}' '-' get require_epic_link); RC=$?
assert_eq "false" "$out" "an explicit false is preserved, not re-defaulted to true"

out=$(run_cfg '{"jira_projects":["WEB"],"require_epic_link":false}' '{"require_epic_link":true}' get require_epic_link); RC=$?
assert_eq "true" "$out" "a local file can re-enable the epic criterion the shared file turned off"

out=$(run_cfg '{"jira_projects":["WEB"]}' '{"require_epic_link":false}' get require_epic_link); RC=$?
assert_eq "false" "$out" "a local file can turn off the epic criterion for one developer"

out=$(run_cfg '{"jira_projects":["WEB"],"require_epic_link":false}' '-' ); RC=$?
assert_eq "false" "$(printf '%s' "$out" | jq -r '.require_epic_link')" "the merged JSON carries require_epic_link for callers that read the whole object"

# A falsy value is a value, not an absence
out=$(run_cfg "$BOTH" '-' get sprint_auto_add); RC=$?
assert_eq "false" "$out" "sprint_auto_add: false reads as a value, not a miss"
assert_eq "0" "$RC" "reading a falsy value exits 0"

# points_scale: "none" turns the story-points DoR criterion off. It must
# survive the read intact — the checker skips the criterion only on a literal
# "none", so a value silently replaced by the "tshirt" default would put a
# permanently failing gate back on a team that does not estimate.
out=$(run_cfg '{"jira_projects":["WEB"],"default_project":"WEB","points_scale":"none"}' '-' get points_scale); RC=$?
assert_eq "none" "$out" "points_scale: none is preserved, not replaced by the tshirt default"
assert_eq "0" "$RC" "reading points_scale: none exits 0"

out=$(run_cfg '{"jira_projects":["WEB"],"default_project":"WEB"}' '-' get points_scale)
assert_eq "tshirt" "$out" "points_scale defaults to tshirt when unset"

out=$(run_cfg '{"jira_projects":["WEB"],"default_project":"WEB","points_scale":"tshirt"}' \
  '{"points_scale":"none"}' get points_scale)
assert_eq "none" "$out" "a local file can turn estimation off for one developer"

run_cfg "$BOTH" '-' get nosuchkey >/dev/null; RC=$?
assert_eq "1" "$RC" "an unknown key exits 1"

# Legacy single-project schema normalizes to the multi-project shape
out=$(run_cfg '{"jira_project":"MYPROJ"}' '-' get jira_projects); RC=$?
assert_eq "MYPROJ" "$out" "legacy jira_project normalizes into jira_projects"

out=$(run_cfg '{"jira_project":"MYPROJ"}' '-' get default_project); RC=$?
assert_eq "MYPROJ" "$out" "legacy jira_project becomes the default project"

out=$(run_cfg '{"jira_projects":["WEB","API"]}' '-' get default_project); RC=$?
assert_eq "WEB" "$out" "default_project falls back to the first configured project"

out=$(run_cfg '-' '-' get default_project); RC=$?
assert_eq "MYPROJ" "$out" "an absent config falls back to the MYPROJ placeholder"

# resolve-project is the guard every project-key-accepting skill needs
out=$(run_cfg "$BOTH" '-' resolve-project); RC=$?
assert_eq "WEB" "$out" "resolve-project with no argument returns default_project"

out=$(run_cfg "$BOTH" '-' resolve-project API); RC=$?
assert_eq "API" "$out" "resolve-project accepts any configured project"

run_cfg "$BOTH" '-' resolve-project BOGUS >/dev/null; RC=$?
assert_eq "2" "$RC" "resolve-project rejects a project the config does not list"

out=$(run_cfg "$BOTH" '-' key-pattern); RC=$?
assert_eq "(WEB|API)-[0-9]+" "$out" "key-pattern alternates the merged project list"

# The local file's project list must reach key-pattern; jw_key_pattern reads
# JIRA_PROJECTS, which load-config.sh populates from the shared file only.
out=$(run_cfg '{"jira_projects":["WEB"]}' '{"jira_projects":["WEB","MOBILE"]}' key-pattern); RC=$?
assert_eq "(WEB|MOBILE)-[0-9]+" "$out" "key-pattern reflects a local project-list override"

# Config resolution is anchored to the project root, not the caller's CWD
tmpdir=$(mktemp -d)
printf '%s' "$BOTH" > "$tmpdir/.jira-workflow.json"
mkdir -p "$tmpdir/deep/nested"
out=$(cd "$tmpdir/deep/nested" && CLAUDE_PROJECT_DIR="$tmpdir" bash "$JW_CONFIG" get default_project 2>/dev/null)
rm -rf "$tmpdir"
assert_eq "WEB" "$out" "config resolves from the project root when run in a subdirectory"

# --- points-scale: per-issue-type override, falling back to points_scale ---
#
# A project can run one scale per issue type. One type estimates in numbers
# while another sizes in T-shirts. The per-type value wins. `points_scale`
# stays the default for every type that names no scale.

PER_TYPE='{"points_scale":"tshirt","issue_types":{"Story":{"points_scale":"fibonacci"}}}'

out=$(run_cfg "$PER_TYPE" '-' points-scale Story); RC=$?
assert_eq "fibonacci" "$out" "a per-type points_scale wins over the project default"

out=$(run_cfg "$PER_TYPE" '-' points-scale Support); RC=$?
assert_eq "tshirt" "$out" "an issue type with no override falls back to points_scale"

out=$(run_cfg '{"issue_types":{"Story":{"points_scale":"linear"}}}' '-' points-scale Bug); RC=$?
assert_eq "tshirt" "$out" "an unlisted type with no project default falls back to tshirt"

# issue_types is an object of objects, not a flat map, because `$s * $l`
# merges per key. A local file can override one type and leave the others in
# place. A flat map would replace all of them.
LOCAL_ONE_TYPE='{"issue_types":{"Support":{"points_scale":"none"}}}'
SHARED_TWO='{"points_scale":"tshirt","issue_types":{"Story":{"points_scale":"fibonacci"},"Support":{"points_scale":"tshirt"}}}'

out=$(run_cfg "$SHARED_TWO" "$LOCAL_ONE_TYPE" points-scale Support); RC=$?
assert_eq "none" "$out" "a local file can override one issue type's scale"

out=$(run_cfg "$SHARED_TWO" "$LOCAL_ONE_TYPE" points-scale Story); RC=$?
assert_eq "fibonacci" "$out" "overriding one type locally leaves the other types intact"

# Mirrors the project-level test. `// "tshirt"` must not swallow a per-type
# `none`, or the DoR gate turns back on for that type without warning.
out=$(run_cfg '{"points_scale":"fibonacci","issue_types":{"Spike":{"points_scale":"none"}}}' '-' points-scale Spike); RC=$?
assert_eq "none" "$out" "a per-type points_scale of none is preserved, not defaulted"

run_cfg "$PER_TYPE" '-' points-scale Story >/dev/null; RC=$?
assert_eq "0" "$RC" "points-scale exits 0 for a resolved type"

# An unknown type is not an error. It means "no override", which is the common
# case. A resolver that exits non-zero mid-skill is worse than one that
# returns the default.
run_cfg "$PER_TYPE" '-' points-scale "Never Heard Of It" >/dev/null; RC=$?
assert_eq "0" "$RC" "points-scale exits 0 for a type the config never mentions"

# jq treats indexing a string as a hard error, which would abort the calling
# skill mid-run. A shorthand entry reads as no override instead.
out=$(run_cfg '{"points_scale":"linear","issue_types":{"Story":"fibonacci"}}' '-' points-scale Story); RC=$?
assert_eq "linear" "$out" "a non-object issue_types entry falls back instead of erroring"

run_cfg '{"issue_types":{"Story":"fibonacci"}}' '-' points-scale Story >/dev/null 2>&1; RC=$?
assert_eq "0" "$RC" "a non-object issue_types entry still exits 0"

run_cfg "$PER_TYPE" '-' points-scale >/dev/null 2>&1; RC=$?
assert_eq "2" "$RC" "points-scale with no issue type is a usage error"

# The project-level key keeps its own meaning as the fallback default.
out=$(run_cfg "$PER_TYPE" '-' get points_scale); RC=$?
assert_eq "tshirt" "$out" "get points_scale still returns the project default"

# --- per-project settings: projects.<KEY> overrides the flat key ---
#
# The cache nests project -> issue type. The config now does too, so a repo
# tracking two projects can give each its own stance and scale.
#
# Precedence, most specific first:
#   projects[P].issue_types[T].points_scale
#   projects[P].points_scale
#   issue_types[T].points_scale
#   points_scale
#   "tshirt"
#
# Project beats type. A project that does not estimate says so about every
# type it holds, which outranks a cross-project default for one type name.

TWO_PROJ='{"jira_projects":["WEB","API"],"default_project":"WEB","agile_stance":"pragmatic","points_scale":"tshirt","issue_types":{"Story":{"points_scale":"fibonacci"}},"projects":{"API":{"agile_stance":"textbook","points_scale":"none"},"WEB":{"issue_types":{"Story":{"points_scale":"linear"}}}}}'

out=$(run_cfg "$TWO_PROJ" '-' get agile_stance API); RC=$?
assert_eq "textbook" "$out" "a per-project agile_stance overrides the flat key"

out=$(run_cfg "$TWO_PROJ" '-' get agile_stance WEB); RC=$?
assert_eq "pragmatic" "$out" "a project with no override falls back to the flat key"

out=$(run_cfg "$TWO_PROJ" '-' get agile_stance); RC=$?
assert_eq "pragmatic" "$out" "get with no project argument resolves default_project"

# The discriminating case. API does not estimate at all, so API/Story is
# `none` even though Story is globally fibonacci. Project beats type.
out=$(run_cfg "$TWO_PROJ" '-' points-scale Story API); RC=$?
assert_eq "none" "$out" "a per-project points_scale beats a flat per-type scale"

out=$(run_cfg "$TWO_PROJ" '-' points-scale Story WEB); RC=$?
assert_eq "linear" "$out" "a per-project per-type scale beats every less specific key"

out=$(run_cfg "$TWO_PROJ" '-' points-scale Bug WEB); RC=$?
assert_eq "tshirt" "$out" "a type named nowhere falls through every level to the flat default"

# A project absent from `projects` picks up the flat per-type map unchanged.
out=$(run_cfg '{"jira_projects":["WEB","API"],"default_project":"WEB","points_scale":"tshirt","issue_types":{"Story":{"points_scale":"fibonacci"}},"projects":{"API":{"agile_stance":"textbook"}}}' '-' points-scale Story API); RC=$?
assert_eq "fibonacci" "$out" "a flat per-type scale applies to a project with no scale of its own"

out=$(run_cfg "$TWO_PROJ" '-' points-scale Discovery API); RC=$?
assert_eq "none" "$out" "a per-project scale covers every type that project holds"

out=$(run_cfg "$TWO_PROJ" '-' points-scale Story); RC=$?
assert_eq "linear" "$out" "points-scale with no project argument resolves default_project"

# The falsy-value trap, one level deeper. `//` reads false as absent, so a
# per-project require_epic_link: false would silently become the flat true.
FALSY='{"jira_projects":["WEB","API"],"default_project":"WEB","require_epic_link":true,"sprint_auto_add":true,"projects":{"API":{"require_epic_link":false,"sprint_auto_add":false}}}'

out=$(run_cfg "$FALSY" '-' get require_epic_link API); RC=$?
assert_eq "false" "$out" "a per-project require_epic_link of false survives"

out=$(run_cfg "$FALSY" '-' get require_epic_link WEB); RC=$?
assert_eq "true" "$out" "the flat require_epic_link still applies to other projects"

out=$(run_cfg "$FALSY" '-' get sprint_auto_add API); RC=$?
assert_eq "false" "$out" "a per-project sprint_auto_add of false survives"

# Deep merge at the new level: a local file overrides one project and leaves
# the other project's shared settings in place.
SHARED_PP='{"jira_projects":["WEB","API"],"default_project":"WEB","projects":{"API":{"points_scale":"fibonacci"},"WEB":{"points_scale":"tshirt"}}}'
LOCAL_PP='{"projects":{"API":{"points_scale":"none"}}}'

out=$(run_cfg "$SHARED_PP" "$LOCAL_PP" points-scale Story API); RC=$?
assert_eq "none" "$out" "a local file can override one project's scale"

out=$(run_cfg "$SHARED_PP" "$LOCAL_PP" points-scale Story WEB); RC=$?
assert_eq "tshirt" "$out" "overriding one project locally leaves the other intact"

# Specificity beats file. Local-wins-over-shared happens inside `$s * $l` at
# each level; it does not promote a flat local value over a per-project shared
# one. A developer overriding one project names that project in the local file.
SPEC_SHARED='{"jira_projects":["WEB","API"],"default_project":"WEB","projects":{"API":{"agile_stance":"textbook","points_scale":"none"}}}'
SPEC_LOCAL='{"agile_stance":"pragmatic","points_scale":"fibonacci"}'

out=$(run_cfg "$SPEC_SHARED" "$SPEC_LOCAL" get agile_stance API); RC=$?
assert_eq "textbook" "$out" "a per-project shared value beats a flat local value"

out=$(run_cfg "$SPEC_SHARED" "$SPEC_LOCAL" points-scale Story API); RC=$?
assert_eq "none" "$out" "the scale ladder follows the same specificity rule"

out=$(run_cfg "$SPEC_SHARED" "$SPEC_LOCAL" get agile_stance WEB); RC=$?
assert_eq "pragmatic" "$out" "a flat local value still wins where no project scopes it"

# A `projects` entry for an unlisted project is data, not a request. Ignoring
# it beats failing: a stale entry must not break every skill in the repo.
out=$(run_cfg '{"jira_projects":["WEB"],"default_project":"WEB","agile_stance":"pragmatic","projects":{"GONE":{"agile_stance":"textbook"}}}' '-' get agile_stance WEB); RC=$?
assert_eq "pragmatic" "$out" "a projects entry for an unlisted project does not leak into another project"

# Non-object guards. jq treats indexing a string as a hard error, which would
# abort the calling skill mid-run.
out=$(run_cfg '{"agile_stance":"pragmatic","projects":"oops"}' '-' get agile_stance WEB); RC=$?
assert_eq "pragmatic" "$out" "a non-object projects value falls back instead of erroring"

out=$(run_cfg '{"points_scale":"linear","projects":{"WEB":"oops"}}' '-' points-scale Story WEB); RC=$?
assert_eq "linear" "$out" "a non-object projects entry falls back instead of erroring"

# Only the four project-scoped keys consult `projects`. user_prefix is a
# per-developer setting with no project dimension.
out=$(run_cfg '{"user_prefix":"dev","projects":{"WEB":{"user_prefix":"other"}}}' '-' get user_prefix WEB); RC=$?
assert_eq "dev" "$out" "an unscoped key ignores the projects block"

# A config that sets both schemas must not let the legacy key outrank the list.
# default_project is a member of jira_projects, or resolve-project rejects it.
out=$(run_cfg '{"jira_project":"OLD","jira_projects":["WEB","API"]}' '-' get default_project); RC=$?
assert_eq "WEB" "$out" "the first listed project is the default when both schemas are set"
out=$(run_cfg '{"jira_project":"OLD","jira_projects":["WEB","API"]}' '-' resolve-project); RC=$?
assert_eq "0/WEB" "$RC/$out" "resolve-project accepts the default when both schemas are set"

# A config file that is not one JSON object stops the skill with a message that
# names the file. Skills write to Jira, so they must not guess a project.
for bad in '' '[]' '"str"' '{not json'; do
  tmpdir=$(mktemp -d)
  printf '%s' "$bad" > "$tmpdir/.jira-workflow.json"
  err=$(CLAUDE_PROJECT_DIR="$tmpdir" bash "$JW_CONFIG" points-scale Story WEB 2>&1 >/dev/null); RC=$?
  rm -rf "$tmpdir"
  assert_eq "2/named" "$RC/$([[ "$err" == *".jira-workflow.json is not a JSON object"* ]] && echo named || echo "$err")" \
    "shared config '$bad' stops jw-config with exit 2 and names the file"
done

# jira-routine reads the cloud environment and model from config. Both belong to
# one developer's account, so the local file supplies them. A key that is not
# set reads as a miss (exit 1), so the skill can look elsewhere.
out=$(run_cfg "$BOTH" '{"routine_environment_id":"env_abc123"}' get routine_environment_id); RC=$?
assert_eq "0/env_abc123" "$RC/$out" "a routine_environment_id in the local file is readable"
out=$(run_cfg "$BOTH" '-' get routine_model); RC=$?
assert_eq "1/" "$RC/$out" "routine_model is a miss when unset"

# A structural key of the wrong type stops the skill with a message that names
# the file and the key. Without the check, a string jira_projects crashes jq
# with exit 5. projects and issue_types are not checked: they fall back on
# purpose, which the tests above pin.
# expect_type_error FILE-NAME JSON MESSAGE: seeds FILE-NAME with JSON.
expect_type_error() {
  local name="$1" json="$2" msg="$3" tmpdir err
  tmpdir=$(mktemp -d)
  [[ "$name" == ".jira-workflow.local.json" ]] && printf '{"jira_projects":["WEB"]}' > "$tmpdir/.jira-workflow.json"
  printf '%s' "$json" > "$tmpdir/$name"
  err=$(CLAUDE_PROJECT_DIR="$tmpdir" bash "$JW_CONFIG" resolve-project 2>&1 >/dev/null); RC=$?
  rm -rf "$tmpdir"
  assert_eq "2/named" "$RC/$([[ "$err" == *"$name: $msg"* ]] && echo named || echo "$err")" \
    "$name $json stops jw-config with exit 2 and names the key"
}
S=.jira-workflow.json
expect_type_error "$S" '{"jira_projects":"WEB"}' "jira_projects must be an array of strings"
expect_type_error "$S" '{"jira_projects":[5,"WEB"]}' "jira_projects must be an array of strings"
expect_type_error "$S" '{"jira_project":7}' "jira_project must be a string"
expect_type_error "$S" '{"jira_projects":["WEB"],"default_project":["WEB"]}' "default_project must be a string"
expect_type_error "$S" '{"jira_projects":["WEB"],"branch_excludes":"main"}' "branch_excludes must be an array of strings"
expect_type_error .jira-workflow.local.json '{"branch_excludes":"scratch"}' "branch_excludes must be an array of strings"

# null means unset, the same as a missing key.
out=$(run_cfg '{"jira_projects":["WEB"],"default_project":null,"branch_excludes":null,"projects":null,"issue_types":null}' '-' resolve-project); RC=$?
assert_eq "0/WEB" "$RC/$out" "a null structural key reads as unset"

# --- hierarchy subcommand -------------------------------------------------
# The hierarchy.* settings come from the shared file only, so the alignment
# check gives every teammate the same answer. A local value never applies.

# Like run_cfg, but prints stderr and drops stdout. The caller reads RC.
run_cfg_err() {
  local shared="$1" local_cfg="$2"; shift 2
  local tmpdir err rc
  tmpdir=$(mktemp -d)
  [[ "$shared" != "-" ]] && printf '%s' "$shared" > "$tmpdir/.jira-workflow.json"
  [[ "$local_cfg" != "-" ]] && printf '%s' "$local_cfg" > "$tmpdir/.jira-workflow.local.json"
  err=$(CLAUDE_PROJECT_DIR="$tmpdir" bash "$JW_CONFIG" "$@" 2>&1 >/dev/null)
  rc=$?
  rm -rf "$tmpdir"
  printf '%s' "$err"
  return $rc
}

DEFAULT_H='{"anchor_type":null,"required_sections":{"Strategic Initiative":["purpose","kpis","out_of_scope","decisions"],"Program":["purpose","kpis","in_scope","out_of_scope","decisions"],"Project":["purpose","in_scope","out_of_scope","ends_when"],"Epic":["purpose"],"*":["purpose"]},"hard_signals":{"priorities":["Highest","High"],"types":["Incident"],"due_soon_days":7,"blocks_phrases":["blocks"]},"priority_order":["Highest","High","Medium","Low","Lowest"],"priority_unset":["Medium"],"intake_types":["Support","Incident"],"review":{"catch_all_label":"catch-all","catch_all_sections":["purpose","admission_test"],"catch_all_hints":["improvement","misc","general","one-off","toil","debt"],"stale_days":90,"empty_grace_days":14,"max_children_catch_all":40,"report_issue":null,"max_age_days":{"Epic":180,"Project":365},"max_children":{"Epic":20,"Project":30}}}'

# jcmp DESC EXPECTED_JSON ACTUAL_JSON: equal as sorted compact JSON.
jcmp() {
  assert_eq "$(printf '%s' "$2" | jq -S -c .)" "$(printf '%s' "$3" | jq -S -c . 2>/dev/null)" "$1"
}

# hier_with FILTER: the default object with a jq filter applied.
hier_with() { printf '%s' "$DEFAULT_H" | jq -S -c "$1"; }

out=$(run_cfg '-' '-' hierarchy); RC=$?
jcmp "hierarchy with no config file prints the defaults" "$DEFAULT_H" "$out"
assert_eq "0" "$RC" "hierarchy with no config file exits 0"

out=$(run_cfg '{"hierarchy":{"hard_signals":{"types":["Incident","Outage"]}}}' '-' hierarchy); RC=$?
jcmp "a partial hard_signals block keeps the other defaults" \
  "$(hier_with '.hard_signals.types = ["Incident","Outage"]')" "$out"

out=$(run_cfg '{"hierarchy":{"required_sections":{"Program":["purpose","kpis"]}}}' '-' hierarchy); RC=$?
jcmp "a listed required_sections type replaces its own default whole" \
  "$(hier_with '.required_sections.Program = ["purpose","kpis"]')" "$out"

out=$(run_cfg '{"hierarchy":{"required_sections":{"*":["purpose","ends_when"]}}}' '-' hierarchy); RC=$?
jcmp "the star entry replaces the any-other-container rule" \
  "$(hier_with '.required_sections["*"] = ["purpose","ends_when"]')" "$out"

out=$(run_cfg '{"hierarchy":{"required_sections":{"Epic":[]}}}' '-' hierarchy); RC=$?
jcmp "an empty array stays empty" "$(hier_with '.required_sections.Epic = []')" "$out"

out=$(run_cfg '{"hierarchy":{"anchor_type":null,"hard_signals":{"priorities":null}}}' '-' hierarchy); RC=$?
jcmp "a null value counts as unset" "$DEFAULT_H" "$out"

out=$(run_cfg '{"hierarchy":{"extra_key":1}}' '-' hierarchy); RC=$?
assert_eq "0" "$RC" "an unknown key inside hierarchy is not rejected"

err=$(run_cfg_err '{"hierarchy":{"required_sections":{"Program":["purpose","scope"]}}}' '-' hierarchy); RC=$?
assert_eq "2/named" "$RC/$([[ "$err" == *"hierarchy.required_sections.Program"* && "$err" == *"scope"* ]] && echo named || echo "$err")" \
  "an unknown section key exits 2 and names the type and the key"

out=$(run_cfg '{"hierarchy":{"required_sections":{"Epic":["purpose","admission_test"]}}}' '-' hierarchy); RC=$?
jcmp "required_sections accepts admission_test" \
  "$(hier_with '.required_sections.Epic = ["purpose","admission_test"]')" "$out"

# expect_h_error JSON PATH: the shared file holds JSON. RC is 2 and stderr
# names PATH.
expect_h_error() {
  local json="$1" path="$2" err
  err=$(run_cfg_err "$json" '-' hierarchy); RC=$?
  assert_eq "2/named" "$RC/$([[ "$err" == "jw-config: "*"$path"* ]] && echo named || echo "$err")" \
    "hierarchy $json exits 2 and names $path"
}
expect_h_error '{"hierarchy":"x"}' 'hierarchy'
expect_h_error '{"hierarchy":{"anchor_type":5}}' 'hierarchy.anchor_type'
expect_h_error '{"hierarchy":{"required_sections":[]}}' 'hierarchy.required_sections'
expect_h_error '{"hierarchy":{"required_sections":{"Epic":"purpose"}}}' 'hierarchy.required_sections.Epic'
expect_h_error '{"hierarchy":{"hard_signals":{"due_soon_days":"7"}}}' 'hierarchy.hard_signals.due_soon_days'
expect_h_error '{"hierarchy":{"hard_signals":{"due_soon_days":-1}}}' 'hierarchy.hard_signals.due_soon_days'
expect_h_error '{"hierarchy":{"hard_signals":{"due_soon_days":1.5}}}' 'hierarchy.hard_signals.due_soon_days'
expect_h_error '{"hierarchy":{"hard_signals":{"priorities":"High"}}}' 'hierarchy.hard_signals.priorities'
expect_h_error '{"hierarchy":{"intake_types":"Support"}}' 'hierarchy.intake_types'
expect_h_error '{"hierarchy":{"priority_order":["High",5]}}' 'hierarchy.priority_order'
expect_h_error '{"hierarchy":{"priority_unset":"Medium"}}' 'hierarchy.priority_unset'
expect_h_error '{"hierarchy":{"priority_unset":["Medium",5]}}' 'hierarchy.priority_unset'

# --- hierarchy.review: the settings of the hierarchy review ----------------

out=$(run_cfg '-' '-' hierarchy)
assert_eq "catch-all/90/14/40/null" \
  "$(printf '%s' "$out" | jq -r '.review | "\(.catch_all_label)/\(.stale_days)/\(.empty_grace_days)/\(.max_children_catch_all)/\(.report_issue)"')" \
  "the review defaults appear under .review"

out=$(run_cfg '{"hierarchy":{"review":{"max_age_days":{"Program":500}}}}' '-' hierarchy)
jcmp "a max_age_days entry for a new type keeps the default types" \
  "$(hier_with '.review.max_age_days.Program = 500')" "$out"

out=$(run_cfg '{"hierarchy":{"review":{"max_children":{"Epic":0}}}}' '-' hierarchy)
jcmp "a value of 0 is kept and exempts only that type" \
  "$(hier_with '.review.max_children.Epic = 0')" "$out"

out=$(run_cfg '{"hierarchy":{"review":{"catch_all_hints":["misc"],"catch_all_sections":[],"report_issue":"PROJ-1","stale_days":30}}}' '-' hierarchy)
jcmp "a listed array replaces its default whole, and scalars replace their defaults" \
  "$(hier_with '.review.catch_all_hints = ["misc"] | .review.catch_all_sections = [] | .review.report_issue = "PROJ-1" | .review.stale_days = 30')" "$out"

out=$(run_cfg '{"hierarchy":{"review":{"report_issue":null,"stale_days":null,"max_age_days":{"Epic":null}}}}' '-' hierarchy)
jcmp "a null review value counts as unset" "$DEFAULT_H" "$out"

out=$(run_cfg '{"hierarchy":{"review":{"stale_days":30.0,"max_age_days":{"Epic":90.0},"max_children":{"Project":5.0}}}}' '-' hierarchy)
assert_eq "30/90/5" \
  "$(printf '%s' "$out" | jq -c '.review | "\(.stale_days)/\(.max_age_days.Epic)/\(.max_children.Project)"' | tr -d '"')" \
  "a whole number written as 30.0 prints as 30 on every jq"

expect_h_error '{"hierarchy":{"review":"x"}}' 'hierarchy.review'
expect_h_error '{"hierarchy":{"review":{"catch_all_label":5}}}' 'hierarchy.review.catch_all_label'
expect_h_error '{"hierarchy":{"review":{"catch_all_label":""}}}' 'hierarchy.review.catch_all_label'
expect_h_error '{"hierarchy":{"review":{"catch_all_sections":"purpose"}}}' 'hierarchy.review.catch_all_sections'
expect_h_error '{"hierarchy":{"review":{"catch_all_sections":["purpose","scope"]}}}' 'hierarchy.review.catch_all_sections'
expect_h_error '{"hierarchy":{"review":{"catch_all_hints":"misc"}}}' 'hierarchy.review.catch_all_hints'
expect_h_error '{"hierarchy":{"review":{"catch_all_hints":["misc",5]}}}' 'hierarchy.review.catch_all_hints'
expect_h_error '{"hierarchy":{"review":{"stale_days":"90"}}}' 'hierarchy.review.stale_days'
expect_h_error '{"hierarchy":{"review":{"stale_days":-1}}}' 'hierarchy.review.stale_days'
expect_h_error '{"hierarchy":{"review":{"empty_grace_days":1.5}}}' 'hierarchy.review.empty_grace_days'
expect_h_error '{"hierarchy":{"review":{"max_children_catch_all":"40"}}}' 'hierarchy.review.max_children_catch_all'
expect_h_error '{"hierarchy":{"review":{"report_issue":5}}}' 'hierarchy.review.report_issue'
expect_h_error '{"hierarchy":{"review":{"max_age_days":[]}}}' 'hierarchy.review.max_age_days'
expect_h_error '{"hierarchy":{"review":{"max_age_days":{"Epic":-1}}}}' 'hierarchy.review.max_age_days.Epic'
expect_h_error '{"hierarchy":{"review":{"max_children":"20"}}}' 'hierarchy.review.max_children'
expect_h_error '{"hierarchy":{"review":{"max_children":{"Project":"x"}}}}' 'hierarchy.review.max_children.Project'

out=$(run_cfg '-' '{"hierarchy":{"review":{"stale_days":5}}}' hierarchy)
assert_eq "90" "$(printf '%s' "$out" | jq -c '.review.stale_days')" "a review block in the local file changes nothing"

# A day count written as 7.0 prints as 7 on every jq.
out=$(run_cfg '{"hierarchy":{"hard_signals":{"due_soon_days":7.0}}}' '-' hierarchy); RC=$?
assert_eq "7" "$(printf '%s' "$out" | jq -c '.hard_signals.due_soon_days')" "a due_soon_days of 7.0 prints as 7"

# The local file never sets hierarchy.*
out=$(run_cfg '{"hierarchy":{"anchor_type":"Program"}}' '{"hierarchy":{"anchor_type":"Epic"}}' hierarchy); RC=$?
assert_eq "Program" "$(printf '%s' "$out" | jq -r '.anchor_type')" "the local file cannot set hierarchy"
out=$(run_cfg '{"hierarchy":{"anchor_type":"Program"}}' '{"hierarchy":{"anchor_type":"Epic"}}'); RC=$?
assert_eq "Program" "$(printf '%s' "$out" | jq -r '.hierarchy.anchor_type')" "the plain read carries the shared hierarchy, not the local one"

out=$(run_cfg '-' '{"hierarchy":"x"}' hierarchy); RC=$?
assert_eq "0" "$RC" "an invalid local hierarchy block is ignored"
jcmp "an invalid local hierarchy block leaves the defaults" "$DEFAULT_H" "$out"

WARN='jw-config: .jira-workflow.local.json: hierarchy is ignored; set it in .jira-workflow.json'
err=$(run_cfg_err '{"hierarchy":{"anchor_type":"Program"}}' '{"hierarchy":{"anchor_type":"Epic"}}' hierarchy); RC=$?
assert_eq "0/$WARN" "$RC/$err" "a local hierarchy key warns on stderr and exits 0"
err=$(run_cfg_err '-' '{"user_prefix":"x"}' hierarchy); RC=$?
assert_eq "0/" "$RC/$err" "no local hierarchy key gives empty stderr"
err=$(run_cfg_err '-' '{"hierarchy":{"anchor_type":"Epic"}}'); RC=$?
assert_eq "0/" "$RC/$err" "the plain read stays quiet with a local hierarchy key"

err=$(run_cfg_err '[]' '-' hierarchy); RC=$?
assert_eq "2/named" "$RC/$([[ "$err" == *".jira-workflow.json is not a JSON object"* ]] && echo named || echo "$err")" \
  "a shared file that is not a JSON object still exits 2"

# --- mirror subcommand ----------------------------------------------------
# The mirror settings come from the merged config, so a local value wins by key. Each
# person owns a mirror, which is why this differs from hierarchy.

DEFAULT_M='{"max_age_hours":12,"similar_threshold":0.6,"superseded_after_days":180,"superseded_threshold":0.45}'
# mirror_with FILTER: the default object with a jq filter applied.
mirror_with() { printf '%s' "$DEFAULT_M" | jq -S -c "$1"; }

out=$(run_cfg '-' '-' mirror); RC=$?
jcmp "mirror with no config file prints the defaults" "$DEFAULT_M" "$out"
assert_eq "0" "$RC" "mirror with no config file exits 0"

out=$(run_cfg '{"mirror":{"max_age_hours":4}}' '-' mirror)
jcmp "a shared mirror key replaces its default" "$(mirror_with '.max_age_hours = 4')" "$out"

out=$(run_cfg '{"mirror":{"max_age_hours":4,"similar_threshold":0.7}}' '{"mirror":{"max_age_hours":1}}' mirror)
jcmp "a local mirror key wins, and a shared key it leaves alone stays" \
  "$(mirror_with '.max_age_hours = 1 | .similar_threshold = 0.7')" "$out"

out=$(run_cfg '{"mirror":{"max_age_hours":null,"superseded_threshold":null}}' '-' mirror)
jcmp "a null mirror key counts as unset" "$DEFAULT_M" "$out"

out=$(run_cfg '{"mirror":{"extra_key":1}}' '-' mirror); RC=$?
jcmp "an unknown key inside mirror does not change the output" "$DEFAULT_M" "$out"
assert_eq "0" "$RC" "an unknown key inside mirror is not rejected"

out=$(run_cfg '{"mirror":{"similar_threshold":1}}' '-' mirror)
jcmp "a threshold of exactly 1 is accepted" "$(mirror_with '.similar_threshold = 1')" "$out"

# expect_m_error SHARED LOCAL FILE PATH: RC is 2, and stderr names FILE and PATH.
expect_m_error() {
  local shared="$1" local_cfg="$2" file="$3" path="$4" err
  err=$(run_cfg_err "$shared" "$local_cfg" mirror); RC=$?
  assert_eq "2/named" "$RC/$([[ "$err" == "jw-config: "*"$file"*"$path"* ]] && echo named || echo "$err")" \
    "mirror $shared $local_cfg exits 2 and names $file and $path"
}
expect_m_error '{"mirror":"x"}' '-' '.jira-workflow.json' 'mirror'
expect_m_error '{"mirror":[]}' '-' '.jira-workflow.json' 'mirror'
expect_m_error '{"mirror":{"similar_threshold":0}}' '-' '.jira-workflow.json' 'mirror.similar_threshold'
expect_m_error '{"mirror":{"superseded_threshold":1.5}}' '-' '.jira-workflow.json' 'mirror.superseded_threshold'
expect_m_error '{"mirror":{"similar_threshold":"0.5"}}' '-' '.jira-workflow.json' 'mirror.similar_threshold'
expect_m_error '{"mirror":{"max_age_hours":0}}' '-' '.jira-workflow.json' 'mirror.max_age_hours'
expect_m_error '{"mirror":{"superseded_after_days":-3}}' '-' '.jira-workflow.json' 'mirror.superseded_after_days'
expect_m_error '-' '{"mirror":{"max_age_hours":"soon"}}' '.jira-workflow.local.json' 'mirror.max_age_hours'

# Only the local file can turn off Codex.
OPT_OUT='{"codex_offload":{"disabled":["WEB"]}}'
OFF='{"codex_offload":{"enabled":false}}'
assert_eq "yes" "$(run_cfg "$BOTH" '-' codex-offload)" "offload defaults to yes"
assert_eq "no" "$(run_cfg "$BOTH" "$OFF" codex-offload API)" "enabled false disables every project"
assert_eq "no" "$(run_cfg "$BOTH" "$OPT_OUT" codex-offload)" "the disabled list applies to the default project"
assert_eq "no" "$(run_cfg "$BOTH" "$OPT_OUT" codex-offload WEB)" "the disabled list keeps WEB local"
assert_eq "yes" "$(run_cfg "$BOTH" "$OPT_OUT" codex-offload API)" "the disabled list permits API"
assert_eq "no" "$(run_cfg "$BOTH" '{"codex_offload":{"enabled":true,"disabled":["WEB"]}}' codex-offload WEB)" "enabled true honors the disabled list"
assert_eq "yes" "$(run_cfg "$OFF" '-' codex-offload WEB)" "the shared switch is ignored"
assert_eq "yes" "$(run_cfg "$OPT_OUT" '{"codex_offload":{}}' codex-offload WEB)" "a local block ignores the shared list"
assert_eq "yes" "$(run_cfg '{"codex_offload":false}' '-' codex-offload WEB)" "a malformed shared setting is ignored"
assert_eq "yes" "$(run_cfg "$BOTH" '{"codex_offload":{"projects":["WEB"]}}' codex-offload API)" "the old projects key has no effect"
out=$(run_cfg "$OPT_OUT" '-')
assert_eq "false" "$(jq 'has("codex_offload")' <<< "$out")" "the merged config omits the shared offload setting"
for bad in 'false' '[]' '{"enabled":"false"}' '{"enabled":null}' '{"disabled":"WEB"}' '{"disabled":null}' '{"enabled":false,"disabled":["WEB",2]}'; do
  err=$(run_cfg_err "$BOTH" "{\"codex_offload\":$bad}" codex-offload WEB); RC=$?
  case "$bad" in
    *disabled*) key=codex_offload.disabled ;;
    *enabled*) key=codex_offload.enabled ;;
    *) key=codex_offload ;;
  esac
  assert_eq "2/named" "$RC/$([[ "$err" == *".jira-workflow.local.json: $key must"* ]] && echo named || echo "$err")" \
    "offload rejects $bad and names the local file and key"
done

echo
echo "Results: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
