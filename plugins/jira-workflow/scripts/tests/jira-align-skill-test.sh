#!/usr/bin/env bash
# Contract test: the jira-align skill text and the scripts and tools it calls
# agree. A skill is prose, so this test cannot prove the behavior. It pins the
# parts that can drift without notice: the fixed headings, the script and tool
# names, and the required keys that the skill re-types for jw-align.sh. The
# pressure scenarios under dev/ test the behavior.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=align-lib.sh
. "$SCRIPT_DIR/align-lib.sh"

PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SKILL="$PLUGIN_ROOT/skills/jira-align/SKILL.md"
REF="$PLUGIN_ROOT/references/alignment-fetch.md"
ALIGN_JQ="$PLUGIN_ROOT/scripts/jw-align.jq"

# has_text DESC PHRASE...: pass when the skill holds every phrase, as fixed text.
has_text() {
  local desc="$1" phrase missing=""
  shift
  for phrase in "$@"; do
    grep -qF -- "$phrase" "$SKILL" 2>/dev/null || missing="$missing [$phrase]"
  done
  assert_eq "" "$missing" "$desc"
}

# frontmatter: the text between the first two --- lines.
frontmatter() { awk '/^---$/ { n++; next } n == 1' "$SKILL"; }

# description: the folded or plain value of the description key, on one line.
description() {
  frontmatter | awk '
    /^description:/ { sub(/^description:[ ]*>?[ ]*/, ""); want = 1; if ($0 != "") out = $0; next }
    want && /^[A-Za-z_-]+:/ { want = 0 }
    want { sub(/^[ ]+/, ""); out = (out == "" ? $0 : out " " $0) }
    END { print out }'
}

# section HEADING: the lines under a "## HEADING" line, up to the next "## " line.
section() {
  awk -v h="## $1" '
    $0 == h { want = 1; next }
    want && /^## / { exit }
    want { print }' "$SKILL"
}

# prose [FILE]: the skill, or FILE, with fenced blocks and inline code spans removed.
prose() {
  awk '/^```/ { fence = !fence; next } !fence' "${1:-$SKILL}" | sed 's/`[^`]*`//g'
}

# The fetch recipe lives in the shared reference, which the skill points at.
# ref_has DESC PHRASE...: pass when the reference holds every phrase, as fixed text.
ref_has() {
  local desc="$1" phrase missing=""
  shift
  for phrase in "$@"; do
    grep -qF -- "$phrase" "$REF" 2>/dev/null || missing="$missing [$phrase]"
  done
  assert_eq "" "$missing" "$desc"
}

# ref_section HEADING: the lines under a "## HEADING" line of the reference.
ref_section() {
  awk -v h="## $1" '
    $0 == h { want = 1; next }
    want && /^## / { exit }
    want { print }' "$REF" 2>/dev/null
}

# ref_section_has HEADING DESC PHRASE...: pass when that section holds every phrase.
ref_section_has() {
  local heading="$1" desc="$2" body phrase missing=""
  shift 2
  body=$(ref_section "$heading")
  [ -n "$body" ] || missing=" [no section $heading]"
  for phrase in "$@"; do
    printf '%s\n' "$body" | grep -qF -- "$phrase" || missing="$missing [$phrase]"
  done
  assert_eq "" "$missing" "$desc"
}

# req_keys NAME: the keys that jw-align.jq lists in "def NAME: [...];".
req_keys() {
  grep -E "^def $1: \[" "$ALIGN_JQ" | sed -e 's/^[^[]*\[//' -e 's/\].*$//' | tr -d '" ' | tr ',' '\n'
}

assert_eq "yes" "$([ -f "$SKILL" ] && echo yes || echo no)" "the skill exists"

if [ ! -f "$SKILL" ]; then
  align_finish
  exit $?
fi

fm=$(frontmatter)
desc=$(description)
fm_problems=""
printf '%s\n' "$fm" | grep -qE '^name: jira-align$' || fm_problems="$fm_problems [name]"
printf '%s\n' "$fm" | grep -qE '^version: 0\.1\.0$' || fm_problems="$fm_problems [version]"
printf '%s\n' "$fm" | grep -qE '^argument-hint: ' || fm_problems="$fm_problems [argument-hint]"
tools=$(printf '%s\n' "$fm" | grep -E '^allowed-tools:')
case "$tools" in *'"Bash"'*) ;; *) fm_problems="$fm_problems [allowed-tools Bash]" ;; esac
case "$tools" in *'"Read"'*) ;; *) fm_problems="$fm_problems [allowed-tools Read]" ;; esac
case "$desc" in "This skill should be used when"*) ;; *) fm_problems="$fm_problems [description start]" ;; esac
[ "${#desc}" -lt 1024 ] || fm_problems="$fm_problems [description length ${#desc}]"
assert_eq "" "$fm_problems" "the frontmatter is well formed"

has_text "every fixed heading is present" \
  "## Invocation" "## Rules that never bend" "## Workflow" \
  "### Step 1" "### Step 2" "### Step 3" "### Step 4" "### Step 5" "### Step 6" "### Step 7" \
  "## Common Rationalizations"

assert_eq "" "$(grep -n '^## The projection' "$SKILL" | head -1)" "the skill no longer carries the projection"

has_text "the skill points at the reference" "references/alignment-fetch.md"

has_text "the skill names the scripts it calls" "jw-config.sh" "resolve-project"

has_text "the skill names the Jira tools it calls" "searchJiraIssuesUsingJql" "responseContentFormat"

assert_eq "yes" "$([ -f "$REF" ] && echo yes || echo no)" "the reference exists"

ref_has "the reference names the Jira tools and the missing-ancestor field" \
  "searchResultMode" "getJiraProjectIssueTypesMetadata" "missing_ancestors"

ref_section_has "Run the script" "the run section names the script, both commands, and both flags" \
  '/jw-align.sh" check' '/jw-align.sh" merge' "--expect" "--today"

# The projection shows every key that the script requires, as a JSON key. A new
# required key in the script fails this case until the reference names it.
proj=$(ref_section "The projection")
missing=""
for name in PILE_REQ ANCESTOR_REQ NESTED_REQ; do
  keys=$(req_keys "$name")
  [ -n "$keys" ] || missing="$missing [no keys read for $name]"
  for k in $keys; do
    printf '%s\n' "$proj" | grep -qF "\"$k\":" || missing="$missing [$name $k]"
  done
done
assert_eq "" "$missing" "the reference exists and holds the projection"

assert_eq "" "$(prose | grep -iE 'level [0-9]' | head -3)$(prose "$REF" 2>/dev/null | grep -iE 'level [0-9]' | head -3)" \
  "the skill and the reference state no numeric level"

assert_eq "" "$(grep -nE 'MYPROJ|DEMO-' "$SKILL" "$REF" 2>/dev/null | head -3)" "no placeholder leaks"

# step_has N DESC PHRASE...: pass when the text under "### Step N" holds every phrase.
step_has() {
  local n="$1" desc="$2" body phrase missing=""
  shift 2
  body=$(awk -v h="### Step $n " '
    index($0, h) == 1 { want = 1; next }
    want && /^##/ { exit }
    want { print }' "$SKILL")
  for phrase in "$@"; do
    printf '%s\n' "$body" | grep -qF -- "$phrase" || missing="$missing [$phrase]"
  done
  assert_eq "" "$missing" "$desc"
}

step_has 5 "the judge step names the three judgment words" '`conflict`' '`weak fit`' "\`can't tell\`"

rules=$(section "Rules that never bend")
assert_eq "yes" "$(printf '%s\n' "$rules" | grep -qF 'model judgment, may differ per run' && echo yes || echo no)" \
  "the rules require the label on every judgment line"

# The example in the judge step shows judgment lines, and each one ends with the label.
judged=$(awk '/^### Step 5 /{w=1; next} w && /^##/{exit} w' "$SKILL" | grep -E "^PROJ-[0-9]+.*(conflict|weak fit|can't tell)")
assert_eq "yes" "$([ "$(printf '%s\n' "$judged" | grep -c .)" -ge 2 ] && echo yes || echo no)" \
  "the judge step example shows judgment lines"
assert_eq "" "$(printf '%s\n' "$judged" | grep -vF 'model judgment, may differ per run')" \
  "every judgment example line in the judge step carries the label"

step_has 5 "the quote rule is stated in the judge step" \
  "quoted out-of-scope line" "quoted purpose or scope line" "container's key"

step_has 5 "the judge step never lets a judgment change a verdict" "never changes"

step_has 6 "the report sections are named" \
  "attention list" "ranked list" "tied, no priority signal" "card gaps"

# Grouping by chain top must not sort: the step says never to sort again.
step_has 6 "a group takes the place of its first issue and keeps the report order" \
  "takes the place of its first issue" "keep the report's order"

step_has 5 "the orphan suggestion limits are stated" "maxResults: 50" "at most five" "one level above"

# A type name with a space, such as Strategic Initiative, breaks unquoted JQL.
step_has 5 "the orphan query quotes each type name" \
  'issuetype in ("<type name>"' "double quotes"

step_has 7 "the write step names the tools and the label" \
  "editJiraIssue" "getJiraIssue" "fit-ok-" "jw-cache.sh" "issue set-parent"

step_has 7 "the label write keeps the labels" \
  'replaces the whole `labels` field' "Read the labels again"

step_has 7 "the confirmation rule is stated" "One yes covers the listed drafts only"

# One row of the rationalization table for each excuse that the baseline runs
# recorded. Each red.md ends with a "Key phrase:" line, and the table holds it.
table=$(section "Common Rationalizations")
REDS="$(cd "$SCRIPT_DIR/../../../.." && pwd)/dev/jira-workflow/plans-workspace/discipline/jira-align"
missing=""
n=0
for red in "$REDS"/scenario-*/red.md; do
  phrase=$(sed -n 's/^Key phrase: "\(.*\)"$/\1/p' "$red")
  n=$((n + 1))
  [ -n "$phrase" ] || { missing="$missing [no key phrase in $red]"; continue; }
  printf '%s\n' "$table" | grep -qF -- "$phrase" || missing="$missing [$phrase]"
done
[ "$n" -ge 3 ] || missing="$missing [only $n red.md files]"
assert_eq "" "$missing" "the rationalization table has a row for each baseline excuse"

# The shipped example config shows the hierarchy block, and jw-config.sh reads it.
EXAMPLE="$PLUGIN_ROOT/jira-workflow.example.json"
SETTINGS="$PLUGIN_ROOT/settings.example.md"

anchor=$(jq -r '.hierarchy.anchor_type // empty' "$EXAMPLE" 2>/dev/null)
cfg_root=$(mktemp -d)
cp "$EXAMPLE" "$cfg_root/.jira-workflow.json"
CLAUDE_PROJECT_DIR="$cfg_root" bash "$PLUGIN_ROOT/scripts/jw-config.sh" hierarchy >/dev/null 2>&1
rc=$?
rm -rf "$cfg_root"
assert_eq "Program 0" "${anchor:-none} $rc" "the example config carries a valid hierarchy block"

assert_eq "" "$(grep -n 'later release' "$SETTINGS" | head -2)" "the settings text no longer promises a later release"

# Final review fixes. Each Bash call starts a fresh shell, so the run recipe may
# not rely on a variable that an earlier call set.
assert_eq "" "$(grep -nE '\$(\{)?(today|dir)\b' "$SKILL" "$REF" 2>/dev/null | head -3)" \
  "the run recipe sets no shell variable for a later Bash call"
ref_has "the reference says that shell state does not persist" "Shell state does not persist between Bash calls"

# The counts are taken before the fetch, and a retry takes them again, so a pile
# that changed during the run cannot fail the same count twice.
ref_section_has "Take the counts" "the counts are taken before any fetch" \
  "parent is EMPTY" 'priority = "<name>"' "Take every count now"
ref_section_has "Run the script" "a retry takes the counts again" "take the counts again"

# Paging over a changing list can serve one issue twice, and check exits 2 on a
# duplicate key. prepare keeps the first entry for each key.
ref_section_has "Fetch the pile and the ancestors" "prepare deduplicates the fetched pile by key" \
  "keeps the first entry for each key"

# A large answer lands in a file, and the model must not copy it by hand. The
# recipe asks for small pages, never reads a saved page, lists the parent keys
# with jq, and hands every page to prepare. The old rule of 75 issues for each
# chunk is gone, because the model no longer re-types the pile.
ref_section_has "Fetch the pile and the ancestors" "pages are small, saved, and never copied by hand" \
  "maxResults: 50" "at most 25 keys" "Never copy a page by hand" "Never read the file" "jq -r"
# A live run showed three gaps. The tool's own message asks the model to read the
# whole saved file, so the recipe must say to ignore it. The cursor for the next
# page sits in pageInfo, as endCursor and hasNextPage, inside the file that the
# model never reads. And the types need only a name and a level for each type.
ref_section_has "Fetch the pile and the ancestors" "the recipe overrides the tool's request to read the file, and names the paging fields" \
  "Ignore that request" "pageInfo" "endCursor" "hasNextPage"
ref_section_has "Check the types" "the types are written with a name and a level for each type" \
  'Copy `name` and `hierarchyLevel`'
ref_section_has "Run the script" "prepare reads every page, and check reads its output" \
  '/jw-align.sh" prepare' "--types" "--pile" "--ancestors" "input.json"
assert_eq "" "$(grep -nE 'chunks? of at most|Re-type each issue|maxResults: 100|at most 50 keys' "$REF" | head -3)" \
  "the recipe no longer asks the model to chunk, re-type the pile, or fetch large pages"

# jw-config.sh resolve-project takes a project key. An issue key such as PROJ-1234
# exits 2, so the skill derives the project from the key before it calls the script.
step_has 1 "the skill derives the project from an issue key and never passes the key itself" \
  "before the hyphen" "never an issue key"

align_finish
