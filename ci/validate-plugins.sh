#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

PLUGINS_DIR="${PLUGINS_DIR:-$(cd "$SCRIPT_DIR/.." && pwd)/plugins}"
MARKETPLACE_JSON="${MARKETPLACE_JSON:-$(cd "$SCRIPT_DIR/.." && pwd)/.claude-plugin/marketplace.json}"

# The CI workflow and the directory of CI self-tests. Tests point these at fixtures.
CI_WORKFLOW="${CI_WORKFLOW:-$(cd "$SCRIPT_DIR/.." && pwd)/.github/workflows/ci.yml}"
CI_SELFTEST_DIR="${CI_SELFTEST_DIR:-$SCRIPT_DIR/test}"

require_jq

# Seconds that each test file took, as "seconds<TAB>label". The summary at the end
# lists the slowest, so a slow suite shows up without a profiler.
TIMINGS=()

# run_timed LABEL COMMAND...: run the command, record how long it took, and return
# its exit status.
run_timed() {
  local label="$1" start rc=0
  shift
  start=$(date +%s)
  "$@" || rc=$?
  TIMINGS+=("$(( $(date +%s) - start ))"$'\t'"$label")
  return "$rc"
}

# print_timings: the ten slowest test files, then the total. awk does the cut, not
# head, because head closing the pipe early can fail the run under pipefail.
print_timings() {
  [[ ${#TIMINGS[@]} -gt 0 ]] || return 0
  echo
  echo "Test time by file, slowest first:"
  printf '%s\n' "${TIMINGS[@]}" | sort -t$'\t' -k1,1 -rn \
    | awk -F'\t' 'NR <= 10 { printf "  %5ss  %s\n", $1, $2 }'
  printf '%s\n' "${TIMINGS[@]}" \
    | awk -F'\t' '{ t += $1 } END { printf "  %5ss  in all, over %d test files\n", t, NR }'
}

validate_plugin() {
  local plugin_dir="$1"
  local plugin_name; plugin_name="$(basename "$plugin_dir")"
  local manifest="$plugin_dir/.claude-plugin/plugin.json"
  local failed_before=$FAILED

  # Check 1: plugin.json exists
  if [[ ! -f "$manifest" ]]; then
    fail "[$plugin_name] .claude-plugin/plugin.json not found"
    return
  fi

  # Check 2: valid JSON
  if ! jq empty "$manifest" 2>/dev/null; then
    fail "[$plugin_name] .claude-plugin/plugin.json is not valid JSON"
    return
  fi

  # Check 3: required fields
  for field in '.name' '.version' '.description' '.author.name' '.author.email'; do
    local value; value="$(jq_get "$manifest" "$field")"
    if [[ -z "$value" ]]; then
      fail "[$plugin_name] missing required field: $field"
    fi
  done

  # Check 4: semver
  local version; version="$(jq_get "$manifest" '.version')"
  if [[ -n "$version" ]] && ! [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    fail "[$plugin_name] version '$version' is not valid semver (X.Y.Z)"
  fi

  # Check 5: name matches directory
  local json_name; json_name="$(jq_get "$manifest" '.name')"
  if [[ -n "$json_name" && "$json_name" != "$plugin_name" ]]; then
    fail "[$plugin_name] plugin.json name '$json_name' does not match directory name '$plugin_name'"
  fi

  # Check 6: marketplace entry with matching version
  if [[ -f "$MARKETPLACE_JSON" ]]; then
    local marketplace_version
    marketplace_version="$(jq -r --arg name "$plugin_name" \
      '.plugins[] | select(.name == $name) | .version // empty' \
      "$MARKETPLACE_JSON" 2>/dev/null || true)"
    if [[ -z "$marketplace_version" ]]; then
      fail "[$plugin_name] no entry in marketplace.json"
    elif [[ -n "$version" && "$marketplace_version" != "$version" ]]; then
      fail "[$plugin_name] marketplace.json version '$marketplace_version' != plugin.json version '$version'"
    fi
  fi

  # Check 6b: a Codex manifest carries the same version as the Claude manifest
  local codex_manifest="$plugin_dir/.codex-plugin/plugin.json"
  if [[ -f "$codex_manifest" ]]; then
    local codex_version; codex_version="$(jq_get "$codex_manifest" '.version')"
    if [[ -n "$version" && "$codex_version" != "$version" ]]; then
      fail "[$plugin_name] .codex-plugin/plugin.json version '$codex_version' != plugin.json version '$version'"
    fi
  fi

  # Check 7: hooks.json valid JSON and all referenced scripts exist
  local hooks_json="$plugin_dir/hooks/hooks.json"
  if [[ -f "$hooks_json" ]]; then
    if ! jq empty "$hooks_json" 2>/dev/null; then
      fail "[$plugin_name] hooks/hooks.json is not valid JSON"
    else
      local scripts_dir="$plugin_dir/hooks/scripts"
      while IFS= read -r cmd; do
        if [[ "$cmd" =~ hooks/scripts/([^[:space:]\"\']+) ]]; then
          local script_name="${BASH_REMATCH[1]}"
          if [[ ! -f "$scripts_dir/$script_name" ]]; then
            fail "[$plugin_name] hooks.json references missing script: hooks/scripts/$script_name"
          fi
        fi
      done < <(jq -r '.. | .command? // empty' "$hooks_json" 2>/dev/null)
    fi
  fi

  # Check 8: all .sh files have shebangs. Covers hooks/scripts (hook-invoked)
  # and scripts/ (skill-invoked helpers).
  local script_root
  for script_root in "$plugin_dir/hooks/scripts" "$plugin_dir/scripts"; do
    [[ -d "$script_root" ]] || continue
    while IFS= read -r script; do
      local first_line; first_line="$(head -1 "$script")"
      if [[ "$first_line" != "#!"* ]]; then
        fail "[$plugin_name] $(basename "$script") is missing shebang on line 1"
      fi
    done < <(find "$script_root" -name "*.sh" -type f)
  done

  if [[ $FAILED -eq $failed_before ]]; then
    pass "[$plugin_name] all checks passed"
  fi
}

# check_workflow_selftests: ci/gate.sh runs every ci/test/*-test.sh by glob, but the
# workflow names each file. A new self-test would run locally and never in CI. Fail
# when the two lists differ in either direction.
check_workflow_selftests() {
  [[ -f "$CI_WORKFLOW" && -d "$CI_SELFTEST_DIR" ]] || return 0
  local f name
  for f in "$CI_SELFTEST_DIR"/*-test.sh; do
    [[ -f "$f" ]] || continue
    name="$(basename "$f")"
    if ! grep -qF "ci/test/$name" "$CI_WORKFLOW"; then
      fail "ci/test/$name is not named in $(basename "$CI_WORKFLOW"), so CI never runs it"
    fi
  done
  while IFS= read -r name; do
    if [[ ! -f "$CI_SELFTEST_DIR/$name" ]]; then
      fail "$(basename "$CI_WORKFLOW") runs ci/test/$name, which does not exist"
    fi
  done < <(grep -oE 'ci/test/[A-Za-z0-9._-]+-test\.sh' "$CI_WORKFLOW" | sed 's|^ci/test/||' | sort -u)
}

main() {
  if [[ ! -d "$PLUGINS_DIR" ]]; then
    exit 0
  fi

  local found=0
  for plugin_dir in "$PLUGINS_DIR"/*/; do
    [[ -d "$plugin_dir" ]] || continue
    found=1
    validate_plugin "$plugin_dir"
  done

  [[ $found -gt 0 ]] || { echo "No plugins found in $PLUGINS_DIR"; exit 0; }

  # Layer 1 structural lint runs as a follow-on so existing CI workflow files
  # don't need to call it separately. Inherits the same PLUGINS_DIR /
  # MARKETPLACE_JSON env, so validate-test.sh fixtures stay in their own scope.
  if [[ -x "$SCRIPT_DIR/lint-skills.sh" ]]; then
    PLUGINS_DIR="$PLUGINS_DIR" MARKETPLACE_JSON="$MARKETPLACE_JSON" \
      run_timed "ci/lint-skills.sh" bash "$SCRIPT_DIR/lint-skills.sh" || FAILED=$((FAILED+1))
  fi

  # Layer 6 hook contract tests. Verifies hook scripts produce the right JSON
  # shape and respect protections like timeouts and silent skip on excluded
  # branches. Set HOOK_TESTS=skip to opt out (e.g. environments without git).
  if [[ "${HOOK_TESTS:-run}" != "skip" && -x "$SCRIPT_DIR/hook-tests/run.sh" ]]; then
    run_timed "ci/hook-tests/run.sh" bash "$SCRIPT_DIR/hook-tests/run.sh" || FAILED=$((FAILED+1))
  fi

  # jira-workflow multi-project unit tests: load-config.sh's config-merge
  # fallback chain and jw_key_pattern's multi-project alternation.
  local jira_load_config_test="$PLUGINS_DIR/jira-workflow/hooks/scripts/tests/load-config-test.sh"
  if [[ "${HOOK_TESTS:-run}" != "skip" && -f "$jira_load_config_test" ]]; then
    run_timed "${jira_load_config_test#"$PLUGINS_DIR"/}" bash "$jira_load_config_test" || FAILED=$((FAILED+1))
  fi

  local jira_key_pattern_test="$PLUGINS_DIR/jira-workflow/hooks/scripts/tests/key-pattern-test.sh"
  if [[ "${HOOK_TESTS:-run}" != "skip" && -f "$jira_key_pattern_test" ]]; then
    run_timed "${jira_key_pattern_test#"$PLUGINS_DIR"/}" bash "$jira_key_pattern_test" || FAILED=$((FAILED+1))
  fi

  # Shared skill-helper unit tests for every plugin that ships them: the
  # config-merge and read-modify-write logic skills call instead of inlining.
  local helper_test
  for helper_test in "$PLUGINS_DIR"/*/scripts/tests/*-test.sh; do
    # -f, not -x. The test runs through bash, so its mode is irrelevant, and an
    # -x guard silently skipped any test committed without the executable bit.
    if [[ "${HOOK_TESTS:-run}" != "skip" && -f "$helper_test" ]]; then
      run_timed "${helper_test#"$PLUGINS_DIR"/}" bash "$helper_test" || FAILED=$((FAILED+1))
    fi
  done

  check_workflow_selftests

  print_timings

  [[ $FAILED -eq 0 ]] || exit 1
}

main "$@"
