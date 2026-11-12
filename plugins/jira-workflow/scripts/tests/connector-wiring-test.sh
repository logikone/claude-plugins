#!/usr/bin/env bash
# Contract test: the skills work with both Atlassian connectors. A skill is prose, so this test
# pins the sentences and the names that carry the rules:
#   - no skill, agent, or reference names a tool with the prefix of one connector, because the
#     prefix differs between the V1 and the V2 connector;
#   - each operation that the V2 connector renamed names its V1 tool beside it, and
#     references/atlassian-connector.md maps it;
#   - a skill that names a renamed operation points at that reference;
#   - the V2 custom-field shape, and the --omitted-is-unset flag that reads it, are documented where
#     a skill runs the Definition of Ready check;
#   - the skills that read hierarchy levels may call the issue_types tool, which reads the levels
#     that the V2 type listing lacks.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=align-lib.sh
. "$SCRIPT_DIR/align-lib.sh"

PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
REF="$PLUGIN_ROOT/references/atlassian-connector.md"

# has_text FILE DESC PHRASE...: pass when FILE holds every phrase, as fixed text.
has_text() {
  local file="$1" desc="$2" phrase missing=""
  shift 2
  for phrase in "$@"; do
    grep -qF -- "$phrase" "$file" 2>/dev/null || missing="$missing [$phrase]"
  done
  assert_eq "" "$missing" "$desc"
}

# The prose that a skill reads: every skill, agent, and reference except the connector reference itself.
prose() {
  find "$PLUGIN_ROOT/skills" "$PLUGIN_ROOT/agents" "$PLUGIN_ROOT/references" -name '*.md' ! -name 'atlassian-connector.md' 2>/dev/null | sort
}

# --- no connector prefix ---------------------------------------------------------------------

found=""
while IFS= read -r file; do
  hit=$(grep -n 'mcp__claude_ai_Atlassian' "$file" | head -1)
  [ -z "$hit" ] || found="$found [${file#"$PLUGIN_ROOT"/}: $hit]"
done < <(prose)
assert_eq "" "$found" "no skill, agent, or reference names a tool with the prefix of one connector"

# --- the renamed operations ------------------------------------------------------------------

[ -r "$REF" ] || { echo "FAIL: references/atlassian-connector.md is missing"; FAIL=$((FAIL + 1)); align_finish; }

unmapped=""
while IFS= read -r v1; do
  grep -qF -- "\`$v1\`" "$REF" || unmapped="$unmapped [$v1]"
done < <(prose | xargs grep -ho '(V1: `[A-Za-z]*`' 2>/dev/null | sed 's/(V1: `//; s/`//' | sort -u)
assert_eq "" "$unmapped" "each V1 tool that a skill names beside a V2 operation appears in the connector reference"

has_text "$REF" "the connector reference maps every renamed operation" \
  '`listJiraIssueTransitions`' '`getTransitionsForJiraIssue`' \
  '`listJiraIssueLinkTypes`' '`getIssueLinkTypes`' \
  '`createJiraIssueLink`' '`createIssueLink`' \
  '`addOrEditJiraIssueComment`' '`addCommentToJiraIssue`' \
  '`listJiraProjectIssueTypesMetadata`' '`getJiraProjectIssueTypesMetadata`'
has_text "$REF" "the connector reference says how to run an operation that is not a tool" \
  '`executeRead`' '`executeWrite`' '`executeDestructive`' '`discover`' '`inputs`'
has_text "$REF" "the connector reference names both servers and both prefixes" \
  'claude.ai Atlassian MCP' 'mcp__claude_ai_Atlassian_MCP__' 'mcp__claude_ai_Atlassian__'

unpointed=""
while IFS= read -r file; do
  grep -qE 'listJiraIssueTransitions|listJiraIssueLinkTypes|createJiraIssueLink|addOrEditJiraIssueComment|listJiraProjectIssueTypesMetadata' "$file" || continue
  grep -qF 'atlassian-connector.md' "$file" || unpointed="$unpointed [${file#"$PLUGIN_ROOT"/}]"
done < <(prose)
assert_eq "" "$unpointed" "a skill or reference that names a renamed operation points at the connector reference"

# --- custom fields ---------------------------------------------------------------------------

has_text "$REF" "the connector reference documents the V2 custom-field shape" \
  '## Custom fields' '`fields.customFields`' '"id": "customfield_10048"' 'omits a requested field'
has_text "$PLUGIN_ROOT/references/helper-scripts.md" "helper-scripts documents --omitted-is-unset and the lift of customFields" \
  '--omitted-is-unset' '`fields.customFields`' 'counts as unset'
for skill in jira-quality jira-start; do
  has_text "$PLUGIN_ROOT/skills/$skill/SKILL.md" "$skill passes --omitted-is-unset to the check on the V2 connector" \
    '--omitted-is-unset' 'atlassian-connector.md'
done
has_text "$PLUGIN_ROOT/references/conventions.md" "the DoR recipe and the custom-field recipe say how the V2 connector differs" \
  '--omitted-is-unset' '`fields.customFields`'

# --- hierarchy levels ------------------------------------------------------------------------

for skill in jira-align jira-groom jira-sprint-plan jira-start; do
  allowed=$(sed -n 's/^allowed-tools: *//p' "$PLUGIN_ROOT/skills/$skill/SKILL.md" | head -1)
  case "$allowed" in
    *mcp__jira-workflow__issue_types*) assert_eq ok ok "$skill lists the issue_types tool in allowed-tools" ;;
    *) assert_eq ok missing "$skill lists the issue_types tool in allowed-tools" ;;
  esac
done
has_text "$PLUGIN_ROOT/references/alignment-fetch.md" "the alignment recipe gets the levels from issue_types on the V2 connector" \
  '`issue_types`' 'V2 connector' 'issuetype.hierarchyLevel'

align_finish
