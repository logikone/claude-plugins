#!/usr/bin/env bash
# Contract test: the hierarchy review is wired into the rest of the plugin. jira-groom
# offers it and never runs it unasked. jira-routine does not schedule it, because a cloud
# routine cannot run the mod that fetches the data. The fetcher agent is gone. The docs
# describe every command of jw-review.sh, and the two manifests agree on the version. A
# skill is prose, so this test pins the sentences that carry these rules.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=review-lib.sh
. "$SCRIPT_DIR/review-lib.sh"

PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
REPO_ROOT="$(cd "$PLUGIN_ROOT/../.." && pwd)"

# has_text FILE DESC PHRASE...: pass when FILE holds every phrase, as fixed text.
has_text() {
  local file="$1" desc="$2" phrase missing=""
  shift 2
  for phrase in "$@"; do
    grep -qF -- "$phrase" "$file" 2>/dev/null || missing="$missing [$phrase]"
  done
  assert_eq "" "$missing" "$desc"
}

GROOM="$PLUGIN_ROOT/skills/jira-groom/SKILL.md"
ROUTINE="$PLUGIN_ROOT/skills/jira-routine/SKILL.md"
DONE="$PLUGIN_ROOT/skills/jira-done/SKILL.md"
HELPERS="$PLUGIN_ROOT/references/helper-scripts.md"
HIERARCHY="$PLUGIN_ROOT/references/hierarchy.md"
README="$PLUGIN_ROOT/README.md"
AGENTS="$REPO_ROOT/AGENTS.md"

# --- jira-groom -------------------------------------------------------------------------------

has_text "$GROOM" "groom offers the review when the pass finds orphans, and never runs it unasked" \
  '/jira-workflow:jira-hierarchy-review' 'offer' 'Never run it unasked'

# --- jira-routine ------------------------------------------------------------------------------

# A cloud routine cannot run the mod, and the mod is the only fetch path. So no routine row
# runs the review, and no doc says that a routine does.
ROUTINE_ROW=$(grep -cF '| hierarchy-review' "$ROUTINE" || true)
assert_eq "0" "$ROUTINE_ROW" "the routine table has no hierarchy-review row"
assert_eq "0" "$(grep -cF 'jw-review.sh' "$ROUTINE" || true)" "the routine skill does not run jw-review.sh"
assert_eq "" "$(grep -n 'jira-routine' "$README" | grep -i 'review' || true)" "the README does not say that jira-routine runs the review"
assert_eq "" "$(grep -n 'jira-routine' "$AGENTS" | grep -i 'review' || true)" "AGENTS.md does not say that jira-routine runs the review"

# --- jira-done ----------------------------------------------------------------------------------

has_text "$DONE" "jira-done says that the review sweeps up what it misses" 'jira-hierarchy-review' 'sweeps up'

# --- helper-scripts.md ---------------------------------------------------------------------------

has_text "$HELPERS" "helper-scripts.md has a jw-review.sh section" '## `jw-review.sh`'
# The text of the jw-review.sh section only, because jw-align.sh has its own prepare and check.
# The greps read a here-string. A pipe from printf fails under pipefail: grep -q exits at the first
# match, and the next write of printf gets SIGPIPE.
REVIEW_SECTION=$(awk '/^## `jw-review.sh`/ { want = 1; print; next } want && /^## / { exit } want { print }' "$HELPERS")
USAGE=$(CLAUDE_PROJECT_DIR=/nonexistent bash "$PLUGIN_ROOT/scripts/jw-review.sh" 2>&1 >/dev/null || true)
COMMANDS=$(printf '%s\n' "$USAGE" | grep -o 'jw-review\.sh [a-z]*' | sed 's/^jw-review\.sh //' | sort -u)
assert_eq "check digest pages paginate plan prepare queries" "$(printf '%s' "$COMMANDS" | tr '\n' ' ' | sed 's/ $//')" \
  "the usage text lists seven commands"
MISSING=""
for cmd in $COMMANDS; do
  grep -qF -- "### \`$cmd\`" <<< "$REVIEW_SECTION" || MISSING="$MISSING [$cmd]"
done
assert_eq "" "$MISSING" "the jw-review.sh section documents each command that the usage text lists"
MISSING=""
for phrase in 'Exit codes' '`cursor_repeat`' '`no_new_keys`' '`page_bound`' '`meta`' '`counts`' '`findings`' \
              '`orphans`' '`candidates`' '`catch_alls`' '`hints`' '`containers`' '`children`'; do
  grep -qF -- "$phrase" <<< "$REVIEW_SECTION" || MISSING="$MISSING [$phrase]"
done
assert_eq "" "$MISSING" "the section documents the exit codes and the report keys"

# --- hierarchy.md, README, and AGENTS.md -----------------------------------------------------------

has_text "$HIERARCHY" "hierarchy.md says what the review reads" '## What the review reads' 'catch-all'
has_text "$README" "the README names the skill, the script, and the mod tool" 'jira-hierarchy-review' 'jw-review.sh' 'review_fetch'
has_text "$AGENTS" "AGENTS.md names the script" 'jw-review.sh'

# --- The fetcher agent is gone -----------------------------------------------------------------------

# The mod is the only fetch path. No file of the plugin names the old agent, apart from this
# test, which names it to say so.
STALE=$(grep -rlF 'jira-review-fetcher' "$PLUGIN_ROOT" 2>/dev/null | grep -v '/review-wiring-test.sh$' || true)
assert_eq "" "$STALE" "no file of the plugin mentions jira-review-fetcher"
assert_eq "no" "$([ -e "$PLUGIN_ROOT/agents/jira-review-fetcher.md" ] && echo yes || echo no)" "the fetcher agent file is deleted"

# --- The version ----------------------------------------------------------------------------------------

PLUGIN_VERSION=$(jq -r '.version' "$PLUGIN_ROOT/.claude-plugin/plugin.json")
MARKET_VERSION=$(jq -r '.plugins[] | select(.name == "jira-workflow") | .version' "$REPO_ROOT/.claude-plugin/marketplace.json")
assert_eq "$PLUGIN_VERSION" "$MARKET_VERSION" "the two manifests agree on the version"

align_finish
