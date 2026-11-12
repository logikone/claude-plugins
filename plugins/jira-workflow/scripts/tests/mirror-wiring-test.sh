#!/usr/bin/env bash
# Contract test: four skills read the mirror through the tools of the mod. A skill is prose, so
# this test pins the sentences that carry the rules:
#   jira-create            looks for a similar issue before it confirms a create, never stops the
#                          create, and passes the drafted summary alone
#   jira-align             asks parent_candidates and chain_context for an orphan, and keeps the
#                          manual steps as the fallback
#   jira-groom             lists the top candidates under the first five orphans
#   jira-hierarchy-review  prints the overlap hints of superseded_scan, outside plan.json
# Each skill lists its tools in allowed-tools, and each skips its new step with one line when
# a tool is missing or fails.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=align-lib.sh
. "$SCRIPT_DIR/align-lib.sh"

PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# has_text FILE DESC PHRASE...: pass when FILE holds every phrase, as fixed text.
has_text() {
  local file="$1" desc="$2" phrase missing=""
  shift 2
  for phrase in "$@"; do
    grep -qF -- "$phrase" "$file" 2>/dev/null || missing="$missing [$phrase]"
  done
  assert_eq "" "$missing" "$desc"
}

# lacks_text FILE DESC PHRASE...: pass when FILE holds none of the phrases, as fixed text.
lacks_text() {
  local file="$1" desc="$2" phrase found=""
  shift 2
  for phrase in "$@"; do
    ! grep -qF -- "$phrase" "$file" 2>/dev/null || found="$found [$phrase]"
  done
  assert_eq "" "$found" "$desc"
}

# section FILE START END: the lines from the START heading up to, and not including, the END heading.
section() {
  awk -v s="$2" -v e="$3" '$0 ~ s {on = 1; next} $0 ~ e {on = 0} on' "$1"
}

CREATE="$PLUGIN_ROOT/skills/jira-create/SKILL.md"
ALIGN="$PLUGIN_ROOT/skills/jira-align/SKILL.md"
GROOM="$PLUGIN_ROOT/skills/jira-groom/SKILL.md"
REVIEW="$PLUGIN_ROOT/skills/jira-hierarchy-review/SKILL.md"
REVIEW_REF="$PLUGIN_ROOT/references/hierarchy-review.md"
T='mcp__jira-workflow__'

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
section "$CREATE" '^### Step 4 ' '^### Step 5 ' > "$WORK/create4.md"
section "$ALIGN" '^\*\*Orphans\.\*\*' '^\*\*Conflict\.\*\*' > "$WORK/align-orphans.md"
section "$GROOM" '^### Step 3 ' '^### Step 4 ' > "$WORK/groom3.md"
section "$REVIEW" '^### Step 6 ' '^## References' > "$WORK/review6.md"
section "$REVIEW_REF" '^## Overlap hints' '^## The plan file' > "$WORK/overlap.md"
for skill in create align groom review; do
  case "$skill" in
    create) file="$CREATE" ;; align) file="$ALIGN" ;; groom) file="$GROOM" ;; review) file="$REVIEW" ;;
  esac
  grep '^allowed-tools:' "$file" > "$WORK/allowed-$skill.txt"
done

# --- allowed-tools -----------------------------------------------------------------------------

has_text "$WORK/allowed-create.txt" "jira-create lists similar_issues in allowed-tools" "${T}similar_issues"
has_text "$WORK/allowed-align.txt" "jira-align lists parent_candidates and chain_context in allowed-tools" \
  "${T}parent_candidates" "${T}chain_context"
has_text "$WORK/allowed-groom.txt" "jira-groom lists parent_candidates in allowed-tools" "${T}parent_candidates"
has_text "$WORK/allowed-review.txt" "jira-hierarchy-review lists superseded_scan beside review_fetch in allowed-tools" \
  "${T}superseded_scan" "${T}review_fetch"

# --- jira-create -------------------------------------------------------------------------------

has_text "$WORK/create4.md" "jira-create Step 4 asks similar_issues before the confirmation, with the drafted summary alone" \
  'similar_issues' 'the drafted summary alone'
has_text "$WORK/create4.md" "jira-create Step 4 shows at most three matches and asks one question with three answers" \
  'at most three' 'use one of them' 'link the new issue to one' 'create anyway'
has_text "$WORK/create4.md" "jira-create Step 4 says that the check never stops the create" 'never stops the create'
has_text "$WORK/create4.md" "jira-create Step 4 links through createIssueLink with a type from getIssueLinkTypes" \
  'createIssueLink' 'getIssueLinkTypes'
has_text "$WORK/create4.md" "jira-create Step 4 says when a done match closed" 'closed N days ago'
has_text "$WORK/create4.md" "jira-create Step 4 skips the check with one line when the tool is missing or fails" \
  'Similar-issue check skipped:' 'goes on'
lacks_text "$WORK/create4.md" "jira-create Step 4 does not pass the description to the check" '600 characters'

# --- jira-align --------------------------------------------------------------------------------

has_text "$WORK/align-orphans.md" "jira-align asks parent_candidates for an orphan, and chain_context with include_self for the top three" \
  'parent_candidates' 'chain_context' 'include_self: true' 'top three'
has_text "$WORK/align-orphans.md" "jira-align quotes the lines of chain_context exactly" 'Quote them exactly'
has_text "$WORK/align-orphans.md" "jira-align keeps the manual steps as the fallback when a tool is missing or fails" \
  'follow the manual steps' 'searchJiraIssuesUsingJql' 'responseContentFormat'

# --- jira-groom --------------------------------------------------------------------------------

has_text "$WORK/groom3.md" "jira-groom lists the top three candidates under the first five orphans" \
  'parent_candidates' 'first five orphans' 'top three candidates'
has_text "$WORK/groom3.md" "jira-groom skips the candidates with one line, and never stops for them" \
  'Orphan candidates skipped:' 'never stops'

# --- jira-hierarchy-review ---------------------------------------------------------------------

has_text "$WORK/review6.md" "jira-hierarchy-review Step 6 prints the hints of superseded_scan under their own heading" \
  'superseded_scan' 'Possible overlaps (hints only)'
has_text "$WORK/review6.md" "jira-hierarchy-review keeps the hints out of plan.json and plan.md" \
  'never enter `plan.json`' '`plan.md`'
has_text "$WORK/review6.md" "jira-hierarchy-review skips the hints with one line when the tool is missing or fails" \
  'Overlap hints skipped:'
has_text "$WORK/overlap.md" "hierarchy-review.md says that overlap hints are advisory and stay out of the plan" \
  'hints' '`plan.json`' 'text similarity'

align_finish
