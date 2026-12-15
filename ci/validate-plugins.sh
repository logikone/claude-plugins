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
  printf '  Wall time: %ss with %s jobs\n' "$WALL_SECONDS" "$VALIDATE_JOBS"
}

# The test files to run, as parallel arrays of label and path. The label is the
# path under the plugins directory, or ci/... for a CI script.
TEST_LABELS=()
TEST_PATHS=()

# add_test_file LABEL PATH: queue one test file.
add_test_file() { TEST_LABELS+=("$1"); TEST_PATHS+=("$2"); }

# VALIDATE_JOBS: how many test files run at once. 1 runs them one at a time.
default_jobs() { getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4; }
VALIDATE_JOBS="${VALIDATE_JOBS:-$(default_jobs)}"
[[ "$VALIDATE_JOBS" =~ ^[1-9][0-9]*$ ]] || { echo "ERROR: VALIDATE_JOBS must be a positive integer" >&2; exit 2; }

# VALIDATE_SERIAL_LIST names the test files that must run alone, one label a line.
# These are timing-sensitive, so the load of a full pool could make them fail.
VALIDATE_SERIAL_LIST="${VALIDATE_SERIAL_LIST:-$SCRIPT_DIR/serial-tests.txt}"

# VALIDATE_ONLY_FILE, when set, names the only test files to run, one label a line.
# ci/gate.sh --changed sets it. The skill lint always runs.

# in_list FILE LABEL: succeed when FILE holds LABEL as a whole line.
in_list() { [[ -f "$1" ]] && grep -qxF -- "$2" "$1"; }

# start_test_file INDEX DIR: run one queued test file in the background. Its output,
# exit status, and seconds go to files in DIR, because a background job cannot set
# the variables of this shell. Each job gets its own TMPDIR.
start_test_file() {
  local i="$1" dir="$2"
  (
    export TMPDIR="$dir/tmp.$i"
    mkdir -p "$TMPDIR"
    start=$(date +%s)
    rc=0
    if [[ "${TEST_LABELS[$i]}" == "ci/lint-skills.sh" ]]; then
      PLUGINS_DIR="$PLUGINS_DIR" MARKETPLACE_JSON="$MARKETPLACE_JSON" bash "${TEST_PATHS[$i]}" >"$dir/$i.log" 2>&1 || rc=$?
    else
      bash "${TEST_PATHS[$i]}" >"$dir/$i.log" 2>&1 || rc=$?
    fi
    echo "$rc" >"$dir/$i.rc"
    echo "$(( $(date +%s) - start ))" >"$dir/$i.secs"
  ) &
  PIDS+=("$!")
}

# run_batch JOBS INDEX...: run the queued test files with at most JOBS at once, then
# print their logs in queue order. It waits for the oldest job first, not with
# wait -n, because the bash 3.2 on macOS lacks wait -n.
run_batch() {
  local jobs="$1" dir i k=0 rc
  shift
  [[ $# -gt 0 ]] || return 0
  dir=$(mktemp -d)
  PIDS=()
  for i in "$@"; do
    while (( ${#PIDS[@]} - k >= jobs )); do
      wait "${PIDS[$k]}" 2>/dev/null || true
      k=$((k + 1))
    done
    start_test_file "$i" "$dir"
  done
  while (( k < ${#PIDS[@]} )); do
    wait "${PIDS[$k]}" 2>/dev/null || true
    k=$((k + 1))
  done
  for i in "$@"; do
    echo "== ${TEST_LABELS[$i]}"
    cat "$dir/$i.log"
    rc=$(cat "$dir/$i.rc" 2>/dev/null || echo 1)
    TIMINGS+=("$(cat "$dir/$i.secs" 2>/dev/null || echo 0)"$'\t'"${TEST_LABELS[$i]}")
    if [[ "$rc" -ne 0 ]]; then
      fail "${TEST_LABELS[$i]} exited $rc"
    fi
  done
  rm -rf "$dir"
}

# run_test_files: run the queued test files. The pool runs first, then each serial file
# alone. A file that VALIDATE_ONLY_FILE omits does not run.
run_test_files() {
  local i pool=() serial=() skipped=0 start
  for i in "${!TEST_LABELS[@]}"; do
    if [[ -n "${VALIDATE_ONLY_FILE:-}" && "${TEST_LABELS[$i]}" != "ci/lint-skills.sh" ]] \
       && ! in_list "$VALIDATE_ONLY_FILE" "${TEST_LABELS[$i]}"; then
      skipped=$((skipped + 1))
    elif in_list "$VALIDATE_SERIAL_LIST" "${TEST_LABELS[$i]}"; then
      serial+=("$i")
    else
      pool+=("$i")
    fi
  done
  start=$(date +%s)
  run_batch "$VALIDATE_JOBS" ${pool[@]+"${pool[@]}"}
  run_batch 1 ${serial[@]+"${serial[@]}"}
  WALL_SECONDS=$(( $(date +%s) - start ))
  if [[ $skipped -eq 1 ]]; then
    echo "1 test file not selected (VALIDATE_ONLY_FILE)"
  elif [[ $skipped -gt 1 ]]; then
    echo "$skipped test files not selected (VALIDATE_ONLY_FILE)"
  fi
}

WALL_SECONDS=0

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

  # The test files. Each one runs in its own process, so they run in a pool of
  # VALIDATE_JOBS at a time. A file in VALIDATE_SERIAL_LIST runs alone, after the pool.
  # Set HOOK_TESTS=skip to run only the skill lint (e.g. environments without git).

  # Layer 1 structural lint. It inherits the same PLUGINS_DIR / MARKETPLACE_JSON env,
  # so validate-test.sh fixtures stay in their own scope.
  if [[ -f "$SCRIPT_DIR/lint-skills.sh" ]]; then add_test_file "ci/lint-skills.sh" "$SCRIPT_DIR/lint-skills.sh"; fi

  if [[ "${HOOK_TESTS:-run}" != "skip" ]]; then
    # Layer 6 hook contract tests: the JSON shape of each hook, its timeouts, and its
    # silent skip on excluded branches.
    if [[ -f "$SCRIPT_DIR/hook-tests/run.sh" ]]; then add_test_file "ci/hook-tests/run.sh" "$SCRIPT_DIR/hook-tests/run.sh"; fi
    # jira-workflow multi-project unit tests: load-config.sh's config-merge fallback
    # chain and jw_key_pattern's multi-project alternation.
    local hook_test
    for hook_test in "$PLUGINS_DIR/jira-workflow/hooks/scripts/tests/load-config-test.sh" \
                     "$PLUGINS_DIR/jira-workflow/hooks/scripts/tests/key-pattern-test.sh"; do
      if [[ -f "$hook_test" ]]; then add_test_file "${hook_test#"$PLUGINS_DIR"/}" "$hook_test"; fi
    done
    # Shared skill-helper unit tests for every plugin that ships them. The check is
    # -f, not -x: the test runs through bash, so its mode is irrelevant, and an -x
    # guard silently skipped any test committed without the executable bit.
    local helper_test
    for helper_test in "$PLUGINS_DIR"/*/scripts/tests/*-test.sh; do
      if [[ -f "$helper_test" ]]; then add_test_file "${helper_test#"$PLUGINS_DIR"/}" "$helper_test"; fi
    done
  fi

  run_test_files

  check_workflow_selftests

  print_timings

  [[ $FAILED -eq 0 ]] || exit 1
}

main "$@"
