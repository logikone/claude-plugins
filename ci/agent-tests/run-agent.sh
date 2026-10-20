#!/bin/bash
# Layer 6 agent contract test runner.
#
# This script is a manifest helper, not an end-to-end runner. Agent invocation
# requires the Agent({subagent_type, prompt}) tool, which is only available
# inside Claude Code. This script:
#
#   - Lists available cases for an agent
#   - Validates fixture JSON shape
#   - Prints the prompt template the operator should hand to the Agent tool
#   - Validates a result file against the case's expected block (deterministic
#     subset only; LLM-judged criteria like "spec_must_contain" produce a hint)
#
# Usage:
#   ci/agent-tests/run-agent.sh list <agent>
#   ci/agent-tests/run-agent.sh prompt <agent> <case_id>
#   ci/agent-tests/run-agent.sh check <agent> <case_id> <result-json-file>

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

usage() {
  sed -n '5,18p' "$0"
  exit 2
}

cmd="${1:-}"
agent="${2:-}"
case_id="${3:-}"
result_file="${4:-}"

[ -z "$cmd" ] && usage
[ -z "$agent" ] && usage

agent_dir="$SCRIPT_DIR/$agent"
[ -d "$agent_dir" ] || { echo "No agent directory at $agent_dir" >&2; exit 2; }

list_cases() {
  for f in "$agent_dir"/cases/*.json; do
    [ -f "$f" ] || continue
    local id
    id=$(jq -r '.case_id' "$f" 2>/dev/null || basename "$f" .json)
    local desc
    desc=$(jq -r '.description // ""' "$f" 2>/dev/null)
    printf "  %-30s %s\n" "$id" "$desc"
  done
}

prompt_for_case() {
  local f="$agent_dir/cases/$case_id.json"
  [ -f "$f" ] || { echo "Case not found: $f" >&2; exit 2; }
  local agent_spec="$REPO_ROOT/plugins/jira-workflow/agents/${agent}.md"
  cat <<EOF
═══════════════════════════════════════════════════════════════════
Agent contract test prompt for $agent / $case_id
═══════════════════════════════════════════════════════════════════

Dispatch via:

  Agent({
    subagent_type: "$agent",
    prompt: <<below>>
  })

Then save the agent's structured output to a JSON file and validate with:

  $0 check $agent $case_id <result-file.json>

═══════════════════════════════════════════════════════════════════
PROMPT (paste verbatim into the Agent tool):
═══════════════════════════════════════════════════════════════════

You are operating under the contract defined in:
$agent_spec

Use the inputs below as your sole context (do not call MCP tools — this is
a contract test). Return only the JSON document specified by your spec's
"Output Format" section. No prose, no markdown fences.

Inputs:
$(cat "$f")

═══════════════════════════════════════════════════════════════════
EOF
}

# Deterministic checks. Return 0 if all checks pass.
# LLM-judged checks (spec_must_contain) are reported as warnings.
check_result() {
  local f="$agent_dir/cases/$case_id.json"
  [ -f "$f" ] || { echo "Case not found: $f" >&2; exit 2; }
  [ -f "$result_file" ] || { echo "Result file not found: $result_file" >&2; exit 2; }

  if ! jq empty "$result_file" 2>/dev/null; then
    echo "FAIL: result file is not valid JSON" >&2
    return 1
  fi

  local fail_count=0
  local warn_count=0

  # ── overall (exact) ──
  if jq -e '.expected.overall' "$f" >/dev/null 2>&1; then
    local exp got
    exp=$(jq -r '.expected.overall' "$f")
    got=$(jq -r '.overall // ""' "$result_file")
    if [ "$exp" != "$got" ]; then
      printf "FAIL: overall expected '%s' got '%s'\n" "$exp" "$got"
      fail_count=$((fail_count+1))
    else
      printf "PASS: overall=%s\n" "$got"
    fi
  fi

  # ── overall_in ──
  if jq -e '.expected.overall_in' "$f" >/dev/null 2>&1; then
    local got
    got=$(jq -r '.overall // ""' "$result_file")
    if jq -e --arg g "$got" '.expected.overall_in | index($g) // false' "$f" >/dev/null; then
      printf "PASS: overall '%s' in allowed set\n" "$got"
    else
      printf "FAIL: overall '%s' not in allowed set %s\n" "$got" "$(jq -c '.expected.overall_in' "$f")"
      fail_count=$((fail_count+1))
    fi
  fi

  # ── must_have_gaps ──
  while IFS= read -r criterion; do
    [ -z "$criterion" ] && continue
    if jq -e --arg c "$criterion" '.gaps // [] | map(.criterion) | index($c) // false' "$result_file" >/dev/null; then
      printf "PASS: must_have_gaps[%s]\n" "$criterion"
    else
      printf "FAIL: must_have_gaps[%s] absent\n" "$criterion"
      fail_count=$((fail_count+1))
    fi
  done < <(jq -r '.expected.must_have_gaps[]? // empty' "$f" 2>/dev/null)

  # ── must_not_have_gaps ──
  while IFS= read -r criterion; do
    [ -z "$criterion" ] && continue
    if jq -e --arg c "$criterion" '.gaps // [] | map(.criterion) | index($c) // false' "$result_file" >/dev/null; then
      printf "FAIL: must_not_have_gaps[%s] present\n" "$criterion"
      fail_count=$((fail_count+1))
    else
      printf "PASS: must_not_have_gaps[%s] absent\n" "$criterion"
    fi
  done < <(jq -r '.expected.must_not_have_gaps[]? // empty' "$f" 2>/dev/null)

  # ── must_have_severity ──
  while IFS=$'\t' read -r criterion sev; do
    [ -z "$criterion" ] && continue
    local got_sev
    got_sev=$(jq -r --arg c "$criterion" '.gaps // [] | map(select(.criterion == $c)) | .[0].severity // ""' "$result_file")
    if [ "$got_sev" = "$sev" ]; then
      printf "PASS: must_have_severity[%s]=%s\n" "$criterion" "$sev"
    else
      printf "FAIL: must_have_severity[%s] expected '%s' got '%s'\n" "$criterion" "$sev" "$got_sev"
      fail_count=$((fail_count+1))
    fi
  done < <(jq -r '.expected.must_have_severity // {} | to_entries[] | "\(.key)\t\(.value)"' "$f" 2>/dev/null)

  # ── primary_key (analyzer) ──
  if jq -e '.expected.primary_key' "$f" >/dev/null 2>&1; then
    local exp got
    exp=$(jq -r '.expected.primary_key' "$f")
    got=$(jq -r '.primary_key // ""' "$result_file")
    if [ "$exp" = "$got" ]; then
      printf "PASS: primary_key=%s\n" "$got"
    else
      printf "FAIL: primary_key expected '%s' got '%s'\n" "$exp" "$got"
      fail_count=$((fail_count+1))
    fi
  fi

  # ── primary_key_in (analyzer) ──
  if jq -e '.expected.primary_key_in' "$f" >/dev/null 2>&1; then
    local got
    got=$(jq -r '.primary_key // ""' "$result_file")
    if jq -e --arg g "$got" '.expected.primary_key_in | map(. // "") | index($g) // false' "$f" >/dev/null; then
      printf "PASS: primary_key '%s' in allowed set\n" "$got"
    else
      printf "FAIL: primary_key '%s' not in allowed set\n" "$got"
      fail_count=$((fail_count+1))
    fi
  fi

  # ── confidence_in (analyzer) ──
  if jq -e '.expected.confidence_in' "$f" >/dev/null 2>&1; then
    local got
    got=$(jq -r '.confidence // ""' "$result_file")
    if jq -e --arg g "$got" '.expected.confidence_in | index($g) // false' "$f" >/dev/null; then
      printf "PASS: confidence '%s' in allowed set\n" "$got"
    else
      printf "FAIL: confidence '%s' not in allowed set\n" "$got"
      fail_count=$((fail_count+1))
    fi
  fi

  # ── extracted_keys_must_include ──
  while IFS= read -r k; do
    [ -z "$k" ] && continue
    if jq -e --arg k "$k" '.extracted_keys // [] | index($k) // false' "$result_file" >/dev/null; then
      printf "PASS: extracted_keys includes %s\n" "$k"
    else
      printf "FAIL: extracted_keys missing %s\n" "$k"
      fail_count=$((fail_count+1))
    fi
  done < <(jq -r '.expected.extracted_keys_must_include[]? // empty' "$f" 2>/dev/null)

  # ── must_have_search_terms ──
  if [ "$(jq -r '.expected.must_have_search_terms // false' "$f")" = "true" ]; then
    local n; n=$(jq -r '.search_terms // [] | length' "$result_file")
    if [ "${n:-0}" -gt 0 ]; then
      printf "PASS: search_terms non-empty (%s)\n" "$n"
    else
      printf "FAIL: search_terms empty\n"
      fail_count=$((fail_count+1))
    fi
  fi

  # ── must_have_jql_query ──
  if [ "$(jq -r '.expected.must_have_jql_query // false' "$f")" = "true" ]; then
    local q; q=$(jq -r '.jql_query // ""' "$result_file")
    if [ -n "$q" ]; then
      printf "PASS: jql_query non-empty\n"
    else
      printf "FAIL: jql_query empty\n"
      fail_count=$((fail_count+1))
    fi
  fi

  # ── jql_must_contain / jql_must_not_contain ──
  local q_jql; q_jql=$(jq -r '.jql_query // ""' "$result_file")
  if jq -e '.expected.jql_must_contain' "$f" >/dev/null 2>&1; then
    local needle; needle=$(jq -r '.expected.jql_must_contain' "$f")
    if printf '%s' "$q_jql" | grep -qF -- "$needle"; then
      printf "PASS: jql_query contains '%s'\n" "$needle"
    else
      printf "FAIL: jql_query missing '%s' (got: %s)\n" "$needle" "$q_jql"
      fail_count=$((fail_count+1))
    fi
  fi
  if jq -e '.expected.jql_must_not_contain' "$f" >/dev/null 2>&1; then
    local needle; needle=$(jq -r '.expected.jql_must_not_contain' "$f")
    if printf '%s' "$q_jql" | grep -qF -- "$needle"; then
      printf "FAIL: jql_query contains '%s' (got: %s)\n" "$needle" "$q_jql"
      fail_count=$((fail_count+1))
    else
      printf "PASS: jql_query omits '%s'\n" "$needle"
    fi
  fi

  # ── should_suggest_in ──
  # jq's `// ""` triggers on null OR false, so bool fields need a different
  # extraction path. Use `if has(...) then tostring else "" end` to coerce.
  if jq -e '.expected.should_suggest_in' "$f" >/dev/null 2>&1; then
    local got; got=$(jq -r 'if has("should_suggest") then (.should_suggest | tostring) else "" end' "$result_file")
    if jq -e --arg g "$got" '.expected.should_suggest_in | map(. | tostring) | index($g) // false' "$f" >/dev/null; then
      printf "PASS: should_suggest '%s' in allowed set\n" "$got"
    else
      printf "FAIL: should_suggest '%s' not in allowed set\n" "$got"
      fail_count=$((fail_count+1))
    fi
  fi

  # ── reason_must_signal ──
  if jq -e '.expected.reason_must_signal' "$f" >/dev/null 2>&1; then
    local needle reason
    needle=$(jq -r '.expected.reason_must_signal' "$f")
    reason=$(jq -r '.reason // ""' "$result_file")
    if printf '%s' "$reason" | grep -qi -- "$needle"; then
      printf "PASS: reason contains '%s'\n" "$needle"
    else
      printf "FAIL: reason missing keyword '%s' (got: %s)\n" "$needle" "$reason"
      fail_count=$((fail_count+1))
    fi
  fi

  # ── spec_must_contain / spec_must_state (LLM-style — checked deterministically here) ──
  for key in spec_must_contain spec_must_state; do
    if jq -e ".expected.$key" "$f" >/dev/null 2>&1; then
      local needle
      needle=$(jq -r ".expected.$key" "$f")
      local spec="$REPO_ROOT/plugins/jira-workflow/agents/${agent}.md"
      if grep -qF -- "$needle" "$spec" 2>/dev/null; then
        printf "PASS: %s '%s' present in %s\n" "$key" "$needle" "$(basename "$spec")"
      else
        printf "FAIL: %s '%s' missing from %s\n" "$key" "$needle" "$(basename "$spec")"
        fail_count=$((fail_count+1))
      fi
    fi
  done

  echo ""
  if [ "$fail_count" -eq 0 ]; then
    echo "Result: PASS ($warn_count warnings)"
    return 0
  else
    echo "Result: FAIL ($fail_count failed assertions)"
    return 1
  fi
}

case "$cmd" in
  list)
    list_cases
    ;;
  prompt)
    [ -z "$case_id" ] && usage
    prompt_for_case
    ;;
  check)
    [ -z "$case_id" ] && usage
    [ -z "$result_file" ] && usage
    check_result
    exit $?
    ;;
  *)
    usage
    ;;
esac
