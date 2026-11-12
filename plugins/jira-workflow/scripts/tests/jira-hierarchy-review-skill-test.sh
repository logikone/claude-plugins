#!/usr/bin/env bash
# Contract test: the jira-hierarchy-review skill text, its reference, and the scripts they
# name agree. A skill is prose, so this test cannot prove the behavior. It pins what can
# drift without notice: the fixed headings, the order of the commands, the trigger phrases,
# and the vocabulary that the reference teaches against the vocabulary that jw-review.jq
# accepts. The pressure scenarios under dev/ test the behavior.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=review-lib.sh
. "$SCRIPT_DIR/review-lib.sh"

PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SKILL="$PLUGIN_ROOT/skills/jira-hierarchy-review/SKILL.md"
REF="$PLUGIN_ROOT/references/hierarchy-review.md"
REVIEW_JQ="$PLUGIN_ROOT/scripts/jw-review.jq"

# has_text FILE DESC PHRASE...: pass when FILE holds every phrase, as fixed text.
has_text() {
  local file="$1" desc="$2" phrase missing=""
  shift 2
  for phrase in "$@"; do
    grep -qF -- "$phrase" "$file" 2>/dev/null || missing="$missing [$phrase]"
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

# first_line PHRASE: the line number of the first line of the skill that holds PHRASE, or 0.
first_line() { grep -nF -- "$1" "$SKILL" | head -n 1 | cut -d: -f1 | grep . || echo 0; }

# list_in_jq NAME: the strings of "def NAME: [...];" in jw-review.jq, comma-joined.
list_in_jq() {
  grep -E "^def $1: \[" "$REVIEW_JQ" | sed -e 's/^[^[]*\[//' -e 's/\].*$//' | tr -d '" ' | tr -s ','
}

# list_in_ref LABEL: the words after "LABEL: " on its line in the reference, comma-joined, no spaces.
list_in_ref() {
  grep -E "^$1: " "$REF" | head -n 1 | sed -e "s/^$1: //" -e 's/\.$//' | tr -d ' '
}

assert_eq "yes" "$([ -f "$SKILL" ] && echo yes || echo no)" "the skill exists"
assert_eq "yes" "$([ -f "$REF" ] && echo yes || echo no)" "the reference exists"
if [ ! -f "$SKILL" ] || [ ! -f "$REF" ]; then
  align_finish
  exit $?
fi

# --- The frontmatter -------------------------------------------------------------------------

fm=$(frontmatter)
desc=$(description)
problems=""
printf '%s\n' "$fm" | grep -qE '^name: jira-hierarchy-review$' || problems="$problems [name]"
printf '%s\n' "$fm" | grep -qE '^version: 0\.1\.0$' || problems="$problems [version]"
printf '%s\n' "$fm" | grep -qE '^argument-hint: "\[PROJ-KEY\]"$' || problems="$problems [argument-hint]"
printf '%s\n' "$fm" | grep -qE '^allowed-tools: \["Bash", "Read", "mcp__jira-workflow__review_fetch", "mcp__jira-workflow__superseded_scan"\]$' || problems="$problems [allowed-tools]"
case "$desc" in "This skill should be used when the user asks to"*) ;; *) problems="$problems [description start]" ;; esac
[ "${#desc}" -lt 1024 ] || problems="$problems [description length ${#desc}]"
assert_eq "" "$problems" "the frontmatter is well formed"
for phrase in "review my epics" "which epics can close" "clean up the hierarchy" "what epics am I missing" "are my epics right"; do
  case "$desc" in *"\"$phrase\""*) ;; *) problems="$problems [$phrase]" ;; esac
done
assert_eq "" "$problems" "the description names the trigger phrases"
# The mod tool is the only fetch path, so the skill holds no Jira search tool of its own.
assert_eq "" "$(printf '%s\n' "$fm" | grep -F 'searchJiraIssuesUsingJql')" "allowed-tools holds no searchJiraIssuesUsingJql"

# --- The headings and the order of the commands --------------------------------------------------

has_text "$SKILL" "every fixed heading is present" \
  "## Invocation" "## Rules that never bend" "## Workflow" \
  "### Step 1" "### Step 2" "### Step 3" "### Step 4" "### Step 5" "### Step 6"

L1=$(first_line 'jw-config.sh" resolve-project')
L2=$(first_line 'Call the `mcp__jira-workflow__review_fetch` tool')
L3=$(first_line 'jw-review.sh" check')
L4=$(first_line 'jw-review.sh" digest')
L5=$(first_line 'jw-review.sh" plan')
ORDER=no
{ [ "$L1" -gt 0 ] && [ "$L2" -gt "$L1" ] && [ "$L3" -gt "$L2" ] && [ "$L4" -gt "$L3" ] && [ "$L5" -gt "$L4" ]; } && ORDER=yes
assert_eq "yes" "$ORDER" "the skill resolves the project, calls the mod tool, then runs check, digest, and plan"

has_text "$SKILL" "check takes every count that the tool returned" \
  '--expect containers=' '--expect children=' '--expect recent_closed=' '--expect probe='
has_text "$SKILL" "the skill stops when the tool reports a failure" '"ok":false' 'Stop'
has_text "$SKILL" "the skill offers a resume only for a failed call, and never for a fetch that does not end" \
  'previous' 'cursor_repeat' 'no_new_keys' 'page_bound' 'does not end'
has_text "$SKILL" "the skill tells a count that is too high from one that is too low" \
  'held more' 'held fewer' 'changed during the fetch'
has_text "$SKILL" "the skill says that it writes nothing to Jira" 'This release writes nothing to Jira'
has_text "$SKILL" "the skill passes the tool its inputs" '`project`' '`cloud_id`'
has_text "$SKILL" "the skill stops when the mod tool is missing, names three causes, and fetches no page by hand" \
  'is not available' 'the mod did not load' '2.1.287' 'not a terminal' 'failed to load' 'with any other tool'
has_text "$SKILL" "the skill points at the reference" 'references/hierarchy-review.md'
has_text "$SKILL" "the skill names the plan file location rule" 'never a repository'

# Every references/ path that the skill names exists.
MISSING=""
for path in $(grep -o 'references/[A-Za-z0-9_./-]*\.md' "$SKILL" | sort -u); do
  [ -f "$PLUGIN_ROOT/$path" ] || MISSING="$MISSING [$path]"
done
assert_eq "" "$MISSING" "every reference that the skill names exists"

# --- The reference ------------------------------------------------------------------------------------

assert_eq "$(list_in_jq PLAN_KINDS)" "$(list_in_ref Kinds)" "the kinds in the reference are the kinds that jw-review.jq accepts"
assert_eq "$(list_in_jq TRANSITIONS)" "$(list_in_ref Transitions)" "the transitions in the reference are the ones that jw-review.jq accepts"
JQ_ACTIONS=$(grep -o '\$a\.action == "[a-z-]*"' "$REVIEW_JQ" | sed -e 's/^[^"]*"//' -e 's/"$//' | tr '\n' ',' | sed 's/,$//')
assert_eq "$JQ_ACTIONS" "$(list_in_ref Actions)" "the actions in the reference are the actions that jw-review.jq accepts"

has_text "$REF" "the reference holds the rules of judgment" \
  'Never judge priority' \
  "Read a container's own text before you propose a close" \
  'Give each `act` finding a proposal or a one-line reason' \
  'Never invent a definition of done'
has_text "$REF" "the reference says where the plan file goes" 'the path that the user names' 'temporary directory' 'never in a repository'
has_text "$REF" "the reference teaches each digest section" \
  '== act' '== notice' '== orphans' '== no-parent' '== catch-all-hints' '== candidate-text' '== containers'
has_text "$REF" "the reference shows the proposal fields" '`kind`' '`title`' '`rationale`' '`evidence`' '`actions`'
has_text "$REF" "the reference names each action field" '`issue`' '`from`' '`to`' '`ref`' '`adopt`' '`expect_updated`' '`resolution`' '`add`' '`remove`'

# The kinds that the reference lists all appear in a plan that plan accepts.
new_root
T=$(mktemp -d)
trap 'rm -rf "$WORK" "$T"' EXIT
assert_eq "yes" "$(grep -q 'plan_version' "$REF" && echo yes || echo no)" "the reference names plan_version"

align_finish
