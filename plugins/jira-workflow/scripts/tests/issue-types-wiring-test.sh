#!/usr/bin/env bash
# Contract test: no skill or reference teaches a work item type that a site may lack. A site
# defines its own issue types, so jira-create gets the list from the issue_types tool of the
# mod. It falls back to the read-only connector call when the tool is missing, and Step 6
# passes the argument names of the live createJiraIssue tool. A skill is prose, so this test
# pins the sentences that carry these rules.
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

CONVENTIONS="$PLUGIN_ROOT/references/conventions.md"
CREATE="$PLUGIN_ROOT/skills/jira-create/SKILL.md"
TOOL='mcp__jira-workflow__issue_types'

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
section "$CREATE" '^### Step 1 ' '^### Step 2 ' > "$WORK/step1.md"
section "$CREATE" '^### Step 6 ' '^### Step 7 ' > "$WORK/step6.md"
grep '^allowed-tools:' "$CREATE" > "$WORK/allowed.txt"

# --- conventions.md ----------------------------------------------------------------------------

lacks_text "$CONVENTIONS" "conventions.md does not draw the hierarchy as Story / Bug / Task" \
  'Story / Bug / Task' 'Stories/Bugs/Tasks'

# --- jira-create -------------------------------------------------------------------------------

has_text "$WORK/step1.md" "jira-create fetches the type list with the issue_types tool" "$TOOL"
has_text "$WORK/allowed.txt" "jira-create lists the issue_types tool in allowed-tools" "$TOOL"

has_text "$CREATE" "jira-create reads a new issue back with getJiraIssue and says never JQL" \
  'Read the issue back with `getJiraIssue`' 'never JQL'

has_text "$WORK/step1.md" "jira-create falls back to getJiraProjectIssueTypesMetadata when the issue_types tool is missing" \
  'tool is missing' '`listJiraProjectIssueTypesMetadata`' '`getJiraProjectIssueTypesMetadata`' 'write no cache'

has_text "$WORK/step6.md" "jira-create Step 6 names the createJiraIssue arguments projectKey, issueType (V1: issueTypeName), and cloudId" \
  '`projectKey`' '`issueType` (V1 connector: `issueTypeName`)' '`cloudId`'
lacks_text "$WORK/step6.md" "jira-create Step 6 does not name project.key or issuetype.name" \
  'project.key' 'issuetype.name'

align_finish
