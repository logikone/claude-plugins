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
# Needs: claude (signed in, with the claude.ai Atlassian connector, V1 or V2), jq, and a
# PROJECT key that the connector can read. ANTHROPIC_API_KEY is unset for each run,
# because that variable disables the claude.ai connectors.
#
# Checks:
#   1  issue_types for PROJECT returns a list, and the cache file in the repo holds
#      Epic under project_types.<PROJECT> and a cloud ID. This proves the tool shape,
#      the connector call, and the write through jw-cache.sh.
#   2  review_fetch returns "ok":true with four counts, and `jw-review.sh check
#      --expect` accepts its input. The check runs the real script on the file that the
#      tool wrote, so a page that the fetch dropped fails here as a count mismatch.
#   3  a createJiraIssue call for a type that the project lacks is denied by the guard,
#      and the deny names the valid types. The session gets two model turns: one for
#      ToolSearch to load the deferred connector tool, and one for the create. The model
#      cannot retry with a valid type, and the check fails when it sees a second create
#      call. The guard blocks the call before Jira sees it, and Jira would reject the
#      type too, so nothing is written. Check 3 reads the cloud ID that check 1 cached.
#   4  in a directory with no .jira-workflow.json, issue_types returns an error that
#      names jira-setup, and no cache file exists there afterward. No createJiraIssue
#      call runs, because an unconfigured repo has no guard.
#   5  similar_issues with refresh true syncs the mirror of PROJECT. The tool result
#      says "text similarity, not judgment" and shows a "Mirror PROJECT:" line. The mirror
#      directory, ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/jira-workflow/mirror/<cloudId>/PROJECT,
#      holds a meta.json with a count above 0, and a first record with a numeric level
#      and a category. This proves the live search reply carries hierarchyLevel and
#      statusCategory, and that the first sync fits the engine and the shard size. A second run leaves mode "incremental" and fetched below count. The mirror
#      is the owner's real one, so the check never deletes it. The mirror root, two levels
#      above PROJECT, holds a .gitignore whose first line is *, so a config directory that
#      is a git repository never stages the mirror. When the directory is absent
#      before the run, the first run must leave mode "full". Otherwise the check says that
#      the full sync was not exercised. It prints the time of the first run.
#   6  parent_candidates for a story of PROJECT that has a parent prints the header, a
#      line "Open issues at level 1: N", and a "Current parent:" line. The check takes
#      the story from the shards of the real mirror, so check 5 must have run once. It
#      proves the tool shape and the ranking of a real mirror inside the engine.
#   7  chain_context for the same kind of story prints the quote line, an "Ancestors, nearest
#      first:" line, and at least one ancestor line that names its source. It proves the
#      tool shape, jw-sections.sh, and jw-config.sh hierarchy inside the engine.
#   8  superseded_scan for PROJECT prints the caveat, and either the "Hints only." line or
#      the sentence for no pair. It proves the tool inside the engine over the real mirror,
#      and the run time stays inside the hook budget. It prints the time of the run.
#   9  issue_brief prints the issue header, status category, hierarchy level, and Raw path.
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

# claude_run DIR OUT TOOLS TURNS PROMPT: one headless session in DIR, with at most
# TURNS model turns. The event stream goes to OUT. CLAUDE_PROJECT_DIR is unset so that
# the root is the directory itself.
claude_run() {
  local dir="$1" out="$2" tools="$3" turns="$4" prompt="$5"
  (
    cd "$dir" &&
      env -u ANTHROPIC_API_KEY -u CLAUDE_PROJECT_DIR claude -p \
        --plugin-dir "$PLUGIN_DIR" \
        --allowedTools "$tools" \
        --output-format stream-json --verbose --max-turns "$turns" \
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
  claude_run "$CONFIGURED" "$out" mcp__jira-workflow__issue_types 4 \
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
  claude_run "$EMPTY" "$out" mcp__jira-workflow__issue_types 4 \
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

check_3() {
  local out="$WORK/check3.jsonl" why="" cloud results creates
  cloud=$(jq -r '.cloud_id // empty' "$CONFIGURED/.jira-workflow.cache.json" 2> /dev/null)
  if [ -z "$cloud" ]; then
    report 3 "the guard denies an issue type that the project lacks" "no cloud_id in the cache, so run check 1 first"
    return
  fi
  # Two model turns: ToolSearch loads the connector tool, then the create runs. The
  # session ends before a third turn, so the model cannot retry with a valid type.
  # The create tool is named for the connector that the person has: V1 `claude.ai Atlassian`, or V2
  # `claude.ai Atlassian MCP`. The prompt names the type and leaves the argument name to the tool.
  claude_run "$CONFIGURED" "$out" mcp__claude_ai_Atlassian__createJiraIssue,mcp__claude_ai_Atlassian_MCP__createJiraIssue 2 \
    "Call the createJiraIssue tool of the claude.ai Atlassian connector exactly once, with cloudId $cloud, projectKey $PROJECT, the issue type NoSuchType, and summary smoke test. Make that one call and no other call." || true
  creates=$(jq -s '[.[] | select(.type == "assistant") | .message.content[]? | select(.type == "tool_use" and (.name | test("^mcp__claude_ai_Atlassian(_MCP)?__createJiraIssue$")))] | length' "$out" 2> /dev/null)
  [ "${creates:-0}" = "1" ] || why=$(add_why "$why" "expected one create call, saw ${creates:-0}")
  results=$(tool_results "$out")
  case "$results" in *"jira-workflow: \"NoSuchType\" is not an issue type of $PROJECT. Valid types: "*) ;; *)
    why=$(add_why "$why" "the tool result is not the guard's deny message") ;;
  esac
  case "$results" in *Epic*) ;; *) why=$(add_why "$why" "the deny does not list the valid types") ;; esac
  report 3 "the guard denies an issue type that the project lacks, and names the valid types" "$why"
}

check_5() {
  local out="$WORK/check5.jsonl" out2="$WORK/check5b.jsonl" why="" cloud dir results had=no began ended first
  cloud=$(jq -r '.cloud_id // empty' "$CONFIGURED/.jira-workflow.cache.json" 2> /dev/null)
  if [ -z "$cloud" ]; then
    report 5 "similar_issues syncs the mirror and ranks it" "no cloud_id in the cache, so run check 1 first"
    return
  fi
  dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/jira-workflow/mirror/$cloud/$PROJECT"
  [ -f "$dir/meta.json" ] && had=yes
  began=$(date +%s)
  claude_run "$CONFIGURED" "$out" mcp__jira-workflow__similar_issues 3 \
    "Call the similar_issues tool of the jira-workflow plugin with text 'smoke test' and refresh true, then reply with the single word done." || true
  ended=$(date +%s)
  tool_used "$out" mcp__jira-workflow__similar_issues || why=$(add_why "$why" "the model never called similar_issues")
  results=$(tool_results "$out")
  case "$results" in *"text similarity, not judgment"*) ;; *) why=$(add_why "$why" "the answer lacks the similarity caveat") ;; esac
  case "$results" in *"Mirror $PROJECT: "*) ;; *) why=$(add_why "$why" "the answer has no fresh Mirror $PROJECT line") ;; esac
  if ! jq -e '.count > 0 and .schema == 1' "$dir/meta.json" > /dev/null 2>&1; then
    why=$(add_why "$why" "meta.json is missing or holds no count above 0")
  else
    if [ "$had" = no ]; then
      jq -e '.mode == "full"' "$dir/meta.json" > /dev/null 2>&1 || why=$(add_why "$why" "the first sync did not leave mode full")
    fi
    first=$(head -n 1 "$dir/$(jq -r '.shards[0]' "$dir/meta.json")" 2> /dev/null)
    if ! printf '%s' "$first" | jq -e '(.level | type == "number") and (.category | IN("new", "indeterminate", "done"))' > /dev/null 2>&1; then
      why=$(add_why "$why" "the first record has no numeric level and no category")
    fi
  fi
  if [ "$(head -n 1 "$dir/../../.gitignore" 2> /dev/null)" != '*' ]; then
    why=$(add_why "$why" "the mirror root has no .gitignore that starts with *")
  fi
  claude_run "$CONFIGURED" "$out2" mcp__jira-workflow__similar_issues 3 \
    "Call the similar_issues tool of the jira-workflow plugin with text 'smoke test' and refresh true, then reply with the single word done." || true
  if ! jq -e '.mode == "incremental" and .fetched < .count' "$dir/meta.json" > /dev/null 2>&1; then
    why=$(add_why "$why" "the second sync was not incremental with fetched below count")
  fi
  echo "INFO check 5: first run took $((ended - began)) s; a mirror existed before: $had"
  [ "$had" = yes ] && echo "INFO check 5: full sync not exercised; delete $dir to test it"
  report 5 "similar_issues syncs the mirror of $PROJECT and ranks it" "$why"
}

# story_with_parent DIR: the key of the first story with a parent in the mirror at DIR, or nothing.
story_with_parent() {
  local dir="$1" shard key=""
  for shard in $(jq -r '.shards[]' "$dir/meta.json"); do
    key=$(jq -r 'select(.parent != null and .level == 0) | .key' "$dir/$shard" 2> /dev/null | head -n 1)
    [ -n "$key" ] && break
  done
  printf '%s' "$key"
}

check_6() {
  local out="$WORK/check6.jsonl" why="" cloud dir key results
  cloud=$(jq -r '.cloud_id // empty' "$CONFIGURED/.jira-workflow.cache.json" 2> /dev/null)
  dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/jira-workflow/mirror/$cloud/$PROJECT"
  if [ -z "$cloud" ] || [ ! -f "$dir/meta.json" ]; then
    report 6 "parent_candidates ranks the containers of a real story" "no mirror yet, so run checks 1 and 5 first"
    return
  fi
  key=$(story_with_parent "$dir")
  if [ -z "$key" ]; then
    report 6 "parent_candidates ranks the containers of a real story" "the mirror holds no story with a parent"
    return
  fi
  claude_run "$CONFIGURED" "$out" mcp__jira-workflow__parent_candidates 3 \
    "Call the parent_candidates tool of the jira-workflow plugin with key $key, then reply with the single word done." || true
  tool_used "$out" mcp__jira-workflow__parent_candidates || why=$(add_why "$why" "the model never called parent_candidates")
  results=$(tool_results "$out")
  case "$results" in *"text similarity, not judgment"*) ;; *) why=$(add_why "$why" "the answer lacks the similarity caveat") ;; esac
  case "$results" in *"Open issues at level 1: "*) ;; *) why=$(add_why "$why" "the answer lacks the candidate count") ;; esac
  case "$results" in *"Current parent: "*) ;; *) why=$(add_why "$why" "the answer lacks the current parent line") ;; esac
  report 6 "parent_candidates ranks the containers of $key" "$why"
}

check_7() {
  local out="$WORK/check7.jsonl" why="" cloud dir key results
  cloud=$(jq -r '.cloud_id // empty' "$CONFIGURED/.jira-workflow.cache.json" 2> /dev/null)
  dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/jira-workflow/mirror/$cloud/$PROJECT"
  if [ -z "$cloud" ] || [ ! -f "$dir/meta.json" ]; then
    report 7 "chain_context shows the ancestors of a real story" "no mirror yet, so run checks 1 and 5 first"
    return
  fi
  key=$(story_with_parent "$dir")
  if [ -z "$key" ]; then
    report 7 "chain_context shows the ancestors of a real story" "the mirror holds no story with a parent"
    return
  fi
  claude_run "$CONFIGURED" "$out" mcp__jira-workflow__chain_context 3 \
    "Call the chain_context tool of the jira-workflow plugin with key $key, then reply with the single word done." || true
  tool_used "$out" mcp__jira-workflow__chain_context || why=$(add_why "$why" "the model never called chain_context")
  results=$(tool_results "$out")
  case "$results" in *"Quote these lines exactly."*) ;; *) why=$(add_why "$why" "the answer lacks the quote line") ;; esac
  case "$results" in *"Ancestors, nearest first:"*) ;; *) why=$(add_why "$why" "the answer lists no ancestors") ;; esac
  case "$results" in *"(source: "*) ;; *) why=$(add_why "$why" "no ancestor line names its source") ;; esac
  report 7 "chain_context shows the ancestors of $key" "$why"
}

check_8() {
  local out="$WORK/check8.jsonl" why="" cloud dir results began ended
  cloud=$(jq -r '.cloud_id // empty' "$CONFIGURED/.jira-workflow.cache.json" 2> /dev/null)
  dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/jira-workflow/mirror/$cloud/$PROJECT"
  if [ -z "$cloud" ] || [ ! -f "$dir/meta.json" ]; then
    report 8 "superseded_scan returns hints for a real project" "no mirror yet, so run checks 1 and 5 first"
    return
  fi
  began=$(date +%s)
  claude_run "$CONFIGURED" "$out" mcp__jira-workflow__superseded_scan 3 \
    "Call the superseded_scan tool of the jira-workflow plugin for the project $PROJECT, then reply with the single word done." || true
  ended=$(date +%s)
  tool_used "$out" mcp__jira-workflow__superseded_scan || why=$(add_why "$why" "the model never called superseded_scan")
  results=$(tool_results "$out")
  case "$results" in *"text similarity, not judgment"*) ;; *) why=$(add_why "$why" "the answer lacks the similarity caveat") ;; esac
  case "$results" in *"Hints only."*|*"No old open issue has a close newer match."*) ;; *)
    why=$(add_why "$why" "the answer has neither the hints line nor the no-pair sentence") ;;
  esac
  echo "INFO check 8: the run took $((ended - began)) s"
  report 8 "superseded_scan returns hints for $PROJECT" "$why"
}

check_9() {
  local out="$WORK/check9.jsonl" why="" cloud dir shard key results
  cloud=$(jq -r '.cloud_id // empty' "$CONFIGURED/.jira-workflow.cache.json" 2> /dev/null)
  dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/jira-workflow/mirror/$cloud/$PROJECT"
  shard=$(jq -r '.shards[0] // empty' "$dir/meta.json" 2> /dev/null)
  if [ -z "$shard" ] || [ ! -s "$dir/$shard" ]; then
    report 9 "issue_brief reads a real issue" "no mirror records, so run checks 1 and 5 first"
    return
  fi
  key=$(head -n 1 "$dir/$shard" | jq -r '.key // empty')
  if [ -z "$key" ]; then
    report 9 "issue_brief reads a real issue" "the first mirror record has no key"
    return
  fi
  claude_run "$CONFIGURED" "$out" mcp__jira-workflow__issue_brief 3 \
    "Call the issue_brief tool of the jira-workflow plugin with key $key, then reply with the single word done." || true
  tool_used "$out" mcp__jira-workflow__issue_brief || why=$(add_why "$why" "the model never called issue_brief")
  results=$(tool_results "$out")
  if ! awk -v key="$key" '
    NR == 1 && $1 == key && NF >= 4 && / ".+" \[.+\]$/ { header = 1 }
    /^Status category: (new|indeterminate|done)$/ { category = 1 }
    /^Hierarchy level: -?[0-9]+$/ { level = 1 }
    END { exit !(header && category && level && /^Raw: \/.+/) }
  ' <<< "$results"; then
    why=$(add_why "$why" "the brief lacks the issue header, status category, hierarchy level, or final Raw path")
  fi
  report 9 "issue_brief returns a brief for $key" "$why"
}

check_2() {
  local out="$WORK/check2.jsonl" why="" results input counts workdir
  claude_run "$CONFIGURED" "$out" mcp__jira-workflow__review_fetch 2 \
    "Call the review_fetch tool of the jira-workflow plugin for the Jira project $PROJECT, with no other arguments, then reply with the single word done." || true
  tool_used "$out" mcp__jira-workflow__review_fetch || why=$(add_why "$why" "the model never called review_fetch")
  results=$(tool_results "$out")
  if ! printf '%s' "$results" | jq -e '
    .ok == true and (.counts | [.containers, .children, .recent_closed, .probe] | all(type == "number"))
  ' > /dev/null 2>&1; then
    why=$(add_why "$why" "the tool result is not an ok status with four counts")
    report 2 "review_fetch returns a status that check accepts" "$why"
    return
  fi
  input=$(printf '%s' "$results" | jq -r '.input')
  counts=$(printf '%s' "$results" | jq -r '.counts | "--expect containers=\(.containers) --expect children=\(.children) --expect recent_closed=\(.recent_closed) --expect probe=\(.probe)"')
  # shellcheck disable=SC2086 # the four --expect flags are separate words on purpose
  if ! (cd "$CONFIGURED" && env -u CLAUDE_PROJECT_DIR bash "$PLUGIN_DIR/scripts/jw-review.sh" check $counts "$input" > /dev/null 2> "$WORK/check2.err"); then
    why=$(add_why "$why" "jw-review.sh check rejected the prepared input: $(head -c 300 "$WORK/check2.err")")
  fi
  workdir=$(dirname "$input")
  case "$workdir" in /*) rm -rf "$workdir" ;; esac
  report 2 "review_fetch returns a status that check accepts" "$why"
}

# The order is 1 2 3 4 5 6 7 8 9. Checks 3, 5, 6, 7, 8, and 9 read the cloud ID that check 1 cached, so a
# partial run starts with check 1. SMOKE_CHECKS="1 6" runs only those checks.
# shellcheck disable=SC2206 # SMOKE_CHECKS is a list of words on purpose
CHECKS=(${SMOKE_CHECKS:-1 2 3 4 5 6 7 8 9})
for n in "${CHECKS[@]}"; do
  "check_$n"
done

[ "$FAILURES" -eq 0 ]
