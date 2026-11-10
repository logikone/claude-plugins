#!/usr/bin/env bash
# Live smoke run of the jira-workflow mod. Run it by hand before a release:
#
#   bash dev/jira-workflow/smoke-mod.sh PROJECT
#
# Why it exists: `claude plugin test` cannot catch an engine error. The engine
# rejects a tool result of the wrong shape, refuses a `$` call that its scan of the
# module does not list, and drops a hook that outruns its 10 s budget. Only a real
# session shows these. Each check starts a headless `claude -p` session with the
# plugin loaded through --plugin-dir, and grades on what the run left behind: the
# cache file and the tool result in the event stream. It never trusts what the model
# says, and no prompt holds the text that a check looks for.
#
# Needs: claude (signed in, with the claude.ai Atlassian connector), jq, and a
# PROJECT key that the connector can read. ANTHROPIC_API_KEY is unset for each run,
# because that variable disables the claude.ai connectors.
#
# Checks:
#   1  issue_types for PROJECT returns a list, and the cache file in the repo holds
#      Epic under project_types.<PROJECT> and a cloud ID. This proves the tool shape,
#      the connector call, and the write through jw-cache.sh.
#   2  review_fetch returns "ok":true with four counts, and `jw-review.sh check
#      --expect` accepts its input. (Added with the tool, in Task 7.)
#   3  a createJiraIssue call for a type that the project lacks is denied, and the deny
#      names the valid types. At most one create call may run. (Added with the guard,
#      in Task 5.)
#   4  in a directory with no .jira-workflow.json, issue_types returns an error that
#      names jira-setup, and no cache file exists there afterward. No createJiraIssue
#      call runs, because an unconfigured repo has no guard.
#
# The script makes one configured directory and one empty directory with mktemp -d,
# and removes both on exit. No check runs in a real repo, so no cache file lands in
# one. Exit status: 0 when every check passes, 1 otherwise.
set -uo pipefail

if [ $# -ne 1 ] || [ -z "$1" ]; then
  echo "usage: smoke-mod.sh PROJECT" >&2
  exit 2
fi
PROJECT="$1"

# Resolve the plugin directory before any cd.
PLUGIN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../plugins/jira-workflow" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
CONFIGURED="$WORK/configured"
EMPTY="$WORK/empty"
mkdir "$CONFIGURED" "$EMPTY"
printf '{"jira_projects":["%s"]}\n' "$PROJECT" > "$CONFIGURED/.jira-workflow.json"

FAILURES=0

# claude_run DIR OUT TOOLS PROMPT: one headless session in DIR. The event stream goes
# to OUT. CLAUDE_PROJECT_DIR is unset so that the root is the directory itself.
claude_run() {
  local dir="$1" out="$2" tools="$3" prompt="$4"
  (
    cd "$dir" &&
      env -u ANTHROPIC_API_KEY -u CLAUDE_PROJECT_DIR claude -p \
        --plugin-dir "$PLUGIN_DIR" \
        --allowedTools "$tools" \
        --output-format stream-json --verbose --max-turns 4 \
        "$prompt" > "$out" 2> "$out.err"
  )
}

# tool_used STREAM TOOL: succeed when the model called TOOL.
tool_used() {
  jq -e --arg t "$2" '
    select(.type == "assistant") | .message.content[]? | select(.type == "tool_use" and .name == $t)
  ' "$1" > /dev/null 2>&1
}

# tool_results STREAM: the text of every tool result.
tool_results() {
  jq -r '
    select(.type == "user") | .message.content[]? | select(.type == "tool_result")
    | (.content | if type == "array" then map(.text // "") | join("\n") else tostring end)
  ' "$1" 2> /dev/null
}

# report NUMBER NAME WHY: print PASS when WHY is empty, FAIL and the reason otherwise.
report() {
  if [ -z "$3" ]; then
    echo "PASS check $1: $2"
  else
    echo "FAIL check $1: $2 ($3)"
    FAILURES=$((FAILURES + 1))
  fi
}

# add_why WHY MESSAGE: append a reason.
add_why() { printf '%s' "${1:+$1; }$2"; }

check_1() {
  local out="$WORK/check1.jsonl" why=""
  claude_run "$CONFIGURED" "$out" mcp__jira-workflow__issue_types \
    "Call the issue_types tool of the jira-workflow plugin for the Jira project $PROJECT, then reply with the single word done." || true
  tool_used "$out" mcp__jira-workflow__issue_types || why=$(add_why "$why" "the model never called issue_types")
  if ! jq -e --arg p "$PROJECT" '.project_types[$p].types | map(.name) | index("Epic") != null' \
    "$CONFIGURED/.jira-workflow.cache.json" > /dev/null 2>&1; then
    why=$(add_why "$why" "the cache holds no Epic under project_types.$PROJECT")
  fi
  if ! jq -e '.cloud_id | type == "string" and length > 0' "$CONFIGURED/.jira-workflow.cache.json" > /dev/null 2>&1; then
    why=$(add_why "$why" "the cache holds no cloud_id")
  fi
  report 1 "issue_types lists the types of $PROJECT and caches them" "$why"
}

check_4() {
  local out="$WORK/check4.jsonl" why="" results
  claude_run "$EMPTY" "$out" mcp__jira-workflow__issue_types \
    "Call the issue_types tool of the jira-workflow plugin for the Jira project $PROJECT, then reply with the single word done." || true
  results=$(tool_results "$out")
  case "$results" in *"no .jira-workflow.json"*"jira-setup"*) ;; *)
    why=$(add_why "$why" "the tool result does not name .jira-workflow.json and jira-setup") ;;
  esac
  if [ -e "$EMPTY/.jira-workflow.cache.json" ]; then
    why=$(add_why "$why" "a cache file exists in the unconfigured directory")
  fi
  report 4 "an unconfigured repo gets the jira-setup error and no cache file" "$why"
}

# Tasks 5 and 7 add checks 3 and 2 to this list, in the order 1 2 3 4.
CHECKS=(1 4)
for n in "${CHECKS[@]}"; do
  "check_$n"
done

[ "$FAILURES" -eq 0 ]
