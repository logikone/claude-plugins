#!/usr/bin/env bash
# Contract test: the jira-review-fetcher agent text and the scripts it calls agree. An agent
# is prose, so this test cannot prove the behavior. It pins what can drift without notice:
# the frontmatter, the order of the script commands, the stop rules, and the two shapes of
# the status line that the calling skill reads. The agent follows a runbook and judges
# nothing.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=review-lib.sh
. "$SCRIPT_DIR/review-lib.sh"

PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
AGENT="$PLUGIN_ROOT/agents/jira-review-fetcher.md"

# has_text DESC PHRASE...: pass when the agent holds every phrase, as fixed text.
has_text() {
  local desc="$1" phrase missing=""
  shift
  for phrase in "$@"; do
    grep -qF -- "$phrase" "$AGENT" 2>/dev/null || missing="$missing [$phrase]"
  done
  assert_eq "" "$missing" "$desc"
}

# frontmatter: the text between the first two --- lines.
frontmatter() { awk '/^---$/ { n++; next } n == 1' "$AGENT"; }

# description: the folded or plain value of the description key, on one line.
description() {
  frontmatter | awk '
    /^description:/ { sub(/^description:[ ]*>?[ ]*/, ""); want = 1; if ($0 != "") out = $0; next }
    want && /^[A-Za-z_-]+:/ { want = 0 }
    want { sub(/^[ ]+/, ""); out = (out == "" ? $0 : out " " $0) }
    END { print out }'
}

# first_line PHRASE: the line number of the first line that holds PHRASE, or 0.
first_line() { grep -nF -- "$1" "$AGENT" | head -n 1 | cut -d: -f1 | grep . || echo 0; }

assert_eq "yes" "$([ -f "$AGENT" ] && echo yes || echo no)" "the agent file exists"

# --- The frontmatter ----------------------------------------------------------------------------

assert_eq "jira-review-fetcher" "$(frontmatter | sed -n 's/^name:[ ]*//p')" "the name"
case "$(description)" in
  "Use this agent when "*) START=yes ;;
  *) START="$(description | cut -c1-40)" ;;
esac
assert_eq "yes" "$START" "the description starts with Use this agent when"
assert_eq "1" "$(grep -c '<example>' "$AGENT" 2>/dev/null)" "the description holds one example"
assert_eq "claude-haiku-5-5" "$(frontmatter | sed -n 's/^model:[ ]*//p')" "a small model, because the agent follows a runbook"
assert_eq '["Bash", "mcp__claude_ai_Atlassian__searchJiraIssuesUsingJql", "mcp__claude_ai_Atlassian__getJiraProjectIssueTypesMetadata", "ToolSearch"]' \
  "$(frontmatter | sed -n 's/^tools:[ ]*//p')" "the tools: Bash, the two Atlassian tools, and ToolSearch, with no Read"

# --- The runbook ----------------------------------------------------------------------------------

has_text "the agent loads the Atlassian tools with ToolSearch before it calls them" \
  'ToolSearch' 'select:mcp__claude_ai_Atlassian__searchJiraIssuesUsingJql,mcp__claude_ai_Atlassian__getJiraProjectIssueTypesMetadata'
has_text "the agent takes the cloud id, the scripts path, and the project from the caller" \
  '`cloud_id`' '`scripts`' '`project`'
has_text "the agent names the five script commands" \
  'jw-review.sh" queries --types' 'jw-review.sh" paginate --state' 'jw-review.sh" prepare' 'jw-review.sh" queries --probe-from' '--probe'

Q=$(first_line 'jw-review.sh" queries --types')
P=$(first_line 'jw-review.sh" paginate --state')
R=$(first_line 'jw-review.sh" prepare')
PQ=$(first_line 'jw-review.sh" queries --probe-from')
ORDER=no
{ [ "$Q" -gt 0 ] && [ "$P" -gt "$Q" ] && [ "$R" -gt "$P" ] && [ "$PQ" -gt "$R" ]; } && ORDER=yes
assert_eq "yes" "$ORDER" "the commands come in the order queries, paginate, prepare, then the probe queries"
has_text "the agent runs prepare a second time with the probe pages" 'run `prepare` again' '--probe'
has_text "a count line sets the page bound, and a count is recorded" 'searchResultMode' '--expect-count' 'counts'
has_text "the agent reads no saved file" 'Never read a saved file' 'Never copy a page'
has_text "the agent keeps the page files that the tool saved" 'Note the path' 'nextPageToken' 'endCursor'

# --- The stops --------------------------------------------------------------------------------------

has_text "an inline page is fetched again with all fields, and a second inline page stops the run" \
  'inline' 'cannot be saved without copying it' '`["*all"]`' 'still comes back inline' 'inline page'
has_text "a count of 0 gets a constant empty page" 'count of 0' 'empty page' '"hasNextPage":false'
has_text "a failed call is retried 3 times" 'at most 3 times'
has_text "the call budget is a sum, and the agent stops at it" 'call budget' 'sum' 'Stop at that number'
has_text "paginate exit 3 stops the run and names the query" 'exits 3' 'paginate'
has_text "the agent never asks a question" 'Never ask the caller a question' 'one status line'
has_text "the agent judges nothing" 'no judgment'

# --- The status line ---------------------------------------------------------------------------------

has_text "the success shape" '{"ok":true,"input":' '"counts":' '"complete":'
has_text "the failure shape" '{"ok":false,"query":' '"reason":' '"saved":'
has_text "a second run skips the names that are complete" 'previous' 'complete' 'skips'
has_text "a stop carries the counts that the run took, and a resume reuses them" \
  '"counts":{"<query name>":N}' 'previous.counts' 'Reuse the counts'
has_text "a fetch that does not end is never resumed" 'must not be resumed' 'cursor_repeat' 'no_new_keys' 'page_bound'
has_text "the counts hold the four names that check takes" 'containers' 'children' 'recent_closed' 'probe'

# --- The shipped scripts accept what the agent runs -------------------------------------------------

new_root
T=$(mktemp -d)
trap 'rm -rf "$WORK" "$T"' EXIT
jq -nc --argjson t "$(types_json)" '{issueTypes: $t}' > "$T/types.json"
review queries --types "$T/types.json" --project PROJ
assert_eq "0/6" "$RC/$(nlines "$OUT")" "queries gives the count and pages lines that the runbook walks"
review pages 0
assert_eq "0/2" "$RC/$OUT" "pages gives the bound that the budget sums"

align_finish
