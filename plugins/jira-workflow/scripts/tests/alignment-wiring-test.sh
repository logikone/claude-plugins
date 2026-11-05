#!/usr/bin/env bash
# Contract test: the skills that show hierarchy alignment follow the rules of the
# design. A wired skill keeps its own job first. It never blocks or filters on
# alignment, it stays silent where nothing sits above the Epic level, and it
# skips alignment, with one line, when the fetch cannot finish. A skill is
# prose, so this test pins the sentences that carry those rules. The pressure
# scenarios under dev/ test the behavior.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=align-lib.sh
. "$SCRIPT_DIR/align-lib.sh"

PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
SKILLS="$PLUGIN_ROOT/skills"

# skill_has SKILL DESC PHRASE...: pass when the skill holds every phrase, as fixed text.
skill_has() {
  local skill="$1" desc="$2" phrase missing=""
  shift 2
  for phrase in "$@"; do
    grep -qF -- "$phrase" "$SKILLS/$skill/SKILL.md" 2>/dev/null || missing="$missing [$phrase]"
  done
  assert_eq "" "$missing" "$desc"
}

# skill_step_has SKILL STEP DESC PHRASE...: pass when the text under "### Step STEP "
# holds every phrase. STEP is a label such as 2b or 5.
skill_step_has() {
  local skill="$1" step="$2" desc="$3" body phrase missing=""
  shift 3
  body=$(awk -v h="### Step $step " '
    index($0, h) == 1 { want = 1; next }
    want && /^##/ { exit }
    want { print }' "$SKILLS/$skill/SKILL.md" 2>/dev/null)
  [ -n "$body" ] || missing=" [no Step $step]"
  for phrase in "$@"; do
    printf '%s\n' "$body" | grep -qF -- "$phrase" || missing="$missing [$phrase]"
  done
  assert_eq "" "$missing" "$desc"
}

# --- jira-sprint-plan ---------------------------------------------------------

SP=jira-sprint-plan
skill_has $SP "sprint-plan points at the shared reference" "references/alignment-fetch.md"

skill_step_has $SP 2b "sprint-plan checks alignment on the candidates and skips it when it cannot run" \
  "references/alignment-fetch.md" "Alignment check skipped" "300 issues"

skill_step_has $SP 2b "sprint-plan stays silent when nothing is above Epic or the epic link is off" \
  "defines no issue type above Epic" "require_epic_link"

skill_step_has $SP 5 "sprint-plan adds the verdict to the table and the attention list to the call-outs" \
  "the verdict" "attention list" '`stale`' '`orphan`' '`partial`' '`external`'

skill_step_has $SP 5 "sprint-plan treats order as a hint and never as a filter" \
  "is a hint" "It never removes an issue and never adds one"

skill_has $SP "sprint-plan still lists four required sections" \
  "Required output sections" "**Proposed sprint table** —" "**Total** —" \
  "**Rationale** —" "**Risks / call-outs** —"

# The pile of Step 2b holds Backlog issues only. A carryover row was never checked,
# so the report may not print a verdict for it.
skill_step_has $SP 5 "sprint-plan shows no verdict on a row that Step 2b did not check" \
  "shows no verdict" "that Step 2b checked"

assert_eq "" "$(grep -nE '^ +PROJ-[0-9]+ .* In Progress .*(aligned|partial|stale|orphan|external)' "$SKILLS/$SP/SKILL.md" | head -2)" \
  "sprint-plan example shows no verdict on an In Progress carryover row"

# Step 5 adds a verdict to each row, so Step 2b must say what an orphan row shows
# when the epic link is off. An empty cell is a guess.
skill_step_has $SP 2b "sprint-plan shows an orphan row with no verdict when the epic link is off" \
  "row shows no verdict" "out of the attention list"

# --- jira-groom ---------------------------------------------------------------

GR=jira-groom
GROOM="$SKILLS/$GR/SKILL.md"

assert_eq "yes" "$(grep -qE '^argument-hint:.*--missing [a-z|]*\|parent' "$GROOM" 2>/dev/null && echo yes || echo no)" \
  "groom lists parent in the argument-hint"
skill_has $GR "groom lists parent in the invocation" "/jira-workflow:jira-groom --missing parent"

skill_has $GR "groom says that parent returns orphans and no other verdict" \
  '`orphan`' "no other verdict"

skill_has $GR "groom keeps the meaning of --missing epic" "stays the DoR epic-link criterion"

skill_step_has $GR 1 "groom follows the shared reference and skips alignment when it cannot run" \
  "references/alignment-fetch.md" "Alignment check skipped" "300 issues"

skill_step_has $GR 3 "groom adds the orphan line and omits it when nothing is above Epic or the epic link is off" \
  "Orphans (no parent)" "defines no issue type above Epic" "require_epic_link"

# The reference wraps the condition in parentheses and adds its own ORDER BY, so a
# condition that held the query's ORDER BY would make an invalid query, and every
# run would skip alignment. --epic narrows the pile, so the 300 cap counts children.
skill_step_has $GR 1 "groom names the alignment pile condition, leaves out ORDER BY, and narrows it for --epic" \
  'pile condition is `status = Backlog AND sprint is EMPTY`' \
  'add `AND parent = PROJ-KEY`' 'never holds an `ORDER BY`'

assert_eq "" "$(grep -n 'the query above, with' "$GROOM" | head -2)" \
  "groom does not hand the whole query to the recipe as the pile condition"

# jira-align counts its whole pile, and groom counts the issues it fetched, so the
# two numbers can differ for one project. The line says how many issues it scanned.
skill_step_has $GR 3 "groom writes the orphan count as a share of the issues scanned" \
  "N of M scanned"

assert_eq "yes" "$(grep -qE '^Orphans \(no parent\): +[0-9]+ of [0-9]+ scanned' "$GROOM" 2>/dev/null && echo yes || echo no)" \
  "groom example orphan line shows the scanned count"

# --- jira-start ---------------------------------------------------------------

ST=jira-start
START="$SKILLS/$ST/SKILL.md"

assert_eq "yes" "$(grep -q '^### Step 2b — Check Alignment' "$START" 2>/dev/null && echo yes || echo no)" \
  "start has the alignment step"

skill_step_has $ST 2b "start warns on orphan, stale, and external, and on nothing else" \
  'Warn on three verdicts and on nothing else: `orphan`, `stale`, and `external`.'

step2b=$(awk 'index($0, "### Step 2b ") == 1 { want = 1; next } want && /^##/ { exit } want { print }' "$START" 2>/dev/null)
assert_eq "yes" "$(printf '%s\n' "$step2b" | grep -qE '[Nn]ever block' && echo yes || echo no)" \
  "start never blocks on alignment"

skill_step_has $ST 2b "start names a skipped fetch and stays quiet where nothing is above Epic" \
  "Alignment check skipped" "defines no issue type above Epic" "require_epic_link"

skill_step_has $ST 2b "start points at the shared reference" "references/alignment-fetch.md"

# Step 2 reports a skipped epic link for an Epic-tier issue too, so it cannot say
# whether require_epic_link is off. The step reads the setting itself.
skill_step_has $ST 2b "start reads require_epic_link from the config script" \
  '`jw-config.sh get require_epic_link <project>`'

skill_has $ST "start has the rationalization row" "textbook means block everything"

# --- jira-create --------------------------------------------------------------

CR=jira-create
CREATE="$SKILLS/$CR/SKILL.md"

assert_eq "yes" "$(grep -qE '^argument-hint:.*--parent PROJ-KEY' "$CREATE" 2>/dev/null && echo yes || echo no)" \
  "create lists --parent in the argument-hint"
skill_has $CR "create lists --parent in the invocation and the arguments" \
  "/jira-workflow:jira-create --type Epic --parent" '`--parent PROJ-XXXX`'

skill_step_has $CR 1 "create keeps a portfolio type that --type names and still drops it from the inferred list" \
  "Drop entries above the Epic level from the inferred list" 'names it with `--type`'

skill_step_has $CR 3 "create maps a container type to its template" \
  "Strategic Initiative Format" "Program Format" "Project Format" "Epic Format"

skill_step_has $CR 4 "create states the parent rule and never guesses a parent" \
  "one level above" "another project" "Never guess a parent"

skill_step_has $CR 6 "create writes the parent through the create call and names the fallback" \
  '`parent` argument' "editJiraIssue" "then link"

skill_has $CR "create keeps --epic for work items" '`--epic` keeps its meaning for work items'

skill_step_has $CR 4 "create skips the level check when Step 1 fetched no type list" \
  "When Step 1 fetched no type list" "skip this check"

# The script treats a type at or above the anchor level as needing no parent.
skill_step_has $CR 4 "create states the anchor rule as at or above, as the script does" \
  "at or above the anchor level"

assert_eq "" "$(grep -n 'a type at the anchor level' "$CREATE" | head -1)" \
  "create no longer states the narrower anchor rule"

skill_step_has $CR 4 "create does not read --epic as the parent of a container" \
  'a container takes `--parent`' 'Never read the `--epic` value as the parent'

# --- README and CLAUDE.md -----------------------------------------------------

README="$PLUGIN_ROOT/README.md"
CLAUDE_MD="$(cd "$SCRIPT_DIR/../../../.." && pwd)/CLAUDE.md"

# doc_has FILE DESC PHRASE...: pass when the file holds every phrase, as fixed text.
doc_has() {
  local file="$1" desc="$2" phrase missing=""
  shift 2
  for phrase in "$@"; do
    grep -qF -- "$phrase" "$file" 2>/dev/null || missing="$missing [$phrase]"
  done
  assert_eq "" "$missing" "$desc"
}

assert_eq "yes" "$(grep -qE '^\| `/jira-workflow:jira-align ' "$README" 2>/dev/null && echo yes || echo no)" \
  "the README lists the jira-align command"
doc_has "$README" "the README names the script and the section" \
  '- `jw-align.sh` — checks a fetched pile' "## Hierarchy alignment"
doc_has "$README" "the README lists the reference" "alignment-fetch.md"
doc_has "$README" "the README says that prepare builds the input" '`prepare` builds'

# Only jira-align stops when meta.applies is false. The wired skills stay silent.
doc_has "$PLUGIN_ROOT/references/helper-scripts.md" \
  "helper-scripts says what the wired skills do when meta.applies is false" \
  "The wired skills print nothing"

doc_has "$PLUGIN_ROOT/references/helper-scripts.md" \
  "helper-scripts says that the noise warning names where the partial chains end" \
  "names the types where those chains end" "most chains first"
doc_has "$PLUGIN_ROOT/settings.example.md" \
  "the settings text tells a reader what the noise warning offers" \
  "The warning names the types where the partial chains end"
doc_has "$PLUGIN_ROOT/references/helper-scripts.md" \
  "helper-scripts documents prepare, its flags, and its fills" \
  '### `prepare`' '`prepare --types FILE --pile FILE' "A bare array is the caller's own projection"

config_block=$(awk '/^\*\*Configuration\*\*/ { want = 1 } want && /^\*\*Hook behavior/ { exit } want { print }' "$CLAUDE_MD" 2>/dev/null)
missing=""
for k in '`hierarchy`' '`type_guide_dir`'; do
  printf '%s\n' "$config_block" | grep -qF -- "$k" || missing="$missing [$k]"
done
assert_eq "" "$missing" "CLAUDE.md lists the keys in the configuration list"

doc_has "$CLAUDE_MD" "CLAUDE.md has the alignment paragraph" "Hierarchy alignment is a script plus a skill" "jw-align.sh" "jira-align"
doc_has "$CLAUDE_MD" "CLAUDE.md lists the three subcommands" '(`prepare`, `check`, and `merge`)'
doc_has "$CLAUDE_MD" "CLAUDE.md states the shared-only rule" '`hierarchy.*` settings come from the shared file only'

align_finish
