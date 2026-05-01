#!/bin/bash
# Layer 6 hook contract tests. Verifies stdin/env/exit/JSON contracts.
# Targets: session-start.sh, context-monitor.sh, branch-detector.sh.

set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$SCRIPT_DIR/lib.sh"

CONFIG_BASIC='{"jira_project":"PROJ","branch_excludes":["main","master","release/*"]}'

# ──────────────────────────────────────────────────────────────────────
# session-start.sh
# ──────────────────────────────────────────────────────────────────────

echo ""
echo "session-start.sh:"

scenario "session-start happy-path: branch with key emits additionalContext"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj"
  assert_exit 0
  assert_json_field '.hookSpecificOutput.hookEventName' "SessionStart"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "PROJ-1234"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "feat/PROJ-1234-foo"
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "session-start no-key: branch without project key still emits additionalContext"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/cleanup"
  run_hook session-start.sh "$proj"
  assert_exit 0
  assert_json_field '.hookSpecificOutput.hookEventName' "SessionStart"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "No PROJ key detected"
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "session-start excluded-branch: main exits 0 silently"
  proj=$(make_fake_project "$CONFIG_BASIC")
  # main is the default branch
  run_hook session-start.sh "$proj"
  assert_exit 0
  assert_empty_stdout
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "session-start excluded-branch: release/* glob honored"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "release/2026-q2"
  run_hook session-start.sh "$proj"
  assert_exit 0
  assert_empty_stdout
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "session-start state-file: writes git state snapshot for context-monitor"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj"
  state_file="$proj/.git/jira-ctx"
  if [ ! -f "$state_file" ]; then
    fail "state file $state_file not created"
  else
    grep -q "PROJ-1234" "$state_file" || fail "state file missing PROJ-1234"
  fi
  [ "$TESTS_FAILED" -eq 0 ] && pass

# ──────────────────────────────────────────────────────────────────────
# context-monitor.sh
# ──────────────────────────────────────────────────────────────────────

echo ""
echo "context-monitor.sh:"

scenario "context-monitor no-state-file: silent exit 0 when session-start hasn't run"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  # Note: do NOT run session-start.sh
  run_hook context-monitor.sh "$proj"
  assert_exit 0
  assert_empty_stdout
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "context-monitor no-change: silent exit when state unchanged since session-start"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj"  # seed state file
  run_hook context-monitor.sh "$proj"
  assert_exit 0
  assert_empty_stdout
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "context-monitor state-changed: emits additionalContext on branch switch"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj"
  checkout_branch "$proj" "feat/PROJ-9999-bar"
  run_hook context-monitor.sh "$proj"
  assert_exit 0
  assert_json_field '.continue' "true"
  assert_json_field '.suppressOutput' "true"
  assert_json_field '.hookSpecificOutput.hookEventName' "UserPromptSubmit"
  assert_json_field_contains '.hookSpecificOutput.additionalContext' "PROJ-9999"
  [ "$TESTS_FAILED" -eq 0 ] && pass

# REGRESSION: memory 960 — context-monitor must not use systemMessage
scenario "context-monitor regression-960: never emits systemMessage (uses additionalContext)"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj"
  checkout_branch "$proj" "feat/PROJ-9999-bar"
  run_hook context-monitor.sh "$proj"
  assert_exit 0
  # The fix was: route updates through hookSpecificOutput.additionalContext,
  # never via top-level systemMessage which produces visible UI noise.
  assert_stdout_not_contains '"systemMessage"'
  assert_stdout_contains '"additionalContext"'
  [ "$TESTS_FAILED" -eq 0 ] && pass

# REGRESSION: memory 963 — context-monitor must complete within timeout budget
# even if `git log` is artificially slow.
scenario "context-monitor regression-963: honors timeout 5 on slow git log"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj"
  checkout_branch "$proj" "feat/PROJ-9999-bar"
  # Stub git in a temp dir that delays the `log` subcommand for >5s; the
  # script's `timeout 5` must kick in and let the hook return promptly.
  stub_dir=$(mktemp -d)
  TMP_DIRS+=("$stub_dir")
  cat >"$stub_dir/git" <<'STUB'
#!/bin/bash
if [ "${1:-}" = "log" ]; then
  sleep 30
  exit 0
fi
exec /usr/bin/env -u PATH PATH="/usr/local/bin:/usr/bin:/bin" git "$@"
STUB
  chmod +x "$stub_dir/git"
  PATH_ORIG="$PATH"
  TIME_THIS_HOOK=1 PATH="$stub_dir:$PATH" run_hook context-monitor.sh "$proj"
  PATH="$PATH_ORIG"
  # The hook's `timeout 5` wraps the slow git log, so total wall time should be
  # around 5s, well under 8s. Without the timeout it would be 30+s.
  if [ "${HOOK_WALL_MS:-0}" -gt 8000 ]; then
    fail "context-monitor hung past timeout: ${HOOK_WALL_MS}ms (expected ≤ 8000ms)"
  fi
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "context-monitor skip-flag: TMPDIR/jira-skip-session suppresses output"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  run_hook session-start.sh "$proj"
  checkout_branch "$proj" "feat/PROJ-9999-bar"
  flag="${TMPDIR:-/tmp}/jira-skip-session"
  touch "$flag"
  TMP_DIRS+=("$flag")
  run_hook context-monitor.sh "$proj"
  rm -f "$flag"
  assert_exit 0
  assert_empty_stdout
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "context-monitor excluded-branch: main exits 0 silently"
  proj=$(make_fake_project "$CONFIG_BASIC")
  # State file from session-start happens to exist (e.g. user moved to main mid-session)
  echo "feat/PROJ-1234-foo|PROJ-1234|" > "$proj/.git/jira-ctx"
  run_hook context-monitor.sh "$proj"
  assert_exit 0
  assert_empty_stdout
  [ "$TESTS_FAILED" -eq 0 ] && pass

# ──────────────────────────────────────────────────────────────────────
# branch-detector.sh
# ──────────────────────────────────────────────────────────────────────

echo ""
echo "branch-detector.sh:"

mk_bash_input() {
  # Helper: build the hook stdin payload as JSON.
  local cmd="$1"
  local result="${2:-}"
  jq -n --arg c "$cmd" --arg r "$result" \
    '{tool_name:"Bash", tool_input:{command:$c}, tool_result:$r}'
}

scenario "branch-detector with-key: extracts PROJ-1234 from feat/PROJ-1234-foo"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/PROJ-1234-foo"
  payload=$(mk_bash_input "git checkout -b feat/PROJ-1234-foo" "Switched to a new branch 'feat/PROJ-1234-foo'")
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_json_field '.continue' "true"
  assert_json_field_contains '.systemMessage' "PROJ-1234"
  assert_json_field_contains '.systemMessage' "/jira-workflow:jira-start"
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "branch-detector no-key: emits jira-find suggestion"
  proj=$(make_fake_project "$CONFIG_BASIC")
  checkout_branch "$proj" "feat/cleanup"
  payload=$(mk_bash_input "git checkout -b feat/cleanup" "Switched to a new branch 'feat/cleanup'")
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_json_field_contains '.systemMessage' "jira-find"
  assert_json_field_contains '.systemMessage' "PROJ"
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "branch-detector excluded-branch: main is silent"
  proj=$(make_fake_project "$CONFIG_BASIC")
  payload=$(mk_bash_input "git checkout -b main" "")
  # main is the default; tag the create cmd anyway
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_empty_stdout
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "branch-detector non-bash: ignores non-Bash tool calls"
  proj=$(make_fake_project "$CONFIG_BASIC")
  payload='{"tool_name":"Edit","tool_input":{"file_path":"foo"}}'
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_empty_stdout
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "branch-detector unrelated-bash: ignores non-branch git commands"
  proj=$(make_fake_project "$CONFIG_BASIC")
  payload=$(mk_bash_input "git status" "On branch main")
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_empty_stdout
  [ "$TESTS_FAILED" -eq 0 ] && pass

scenario "branch-detector failed-checkout: ignores when result has 'fatal'"
  proj=$(make_fake_project "$CONFIG_BASIC")
  payload=$(mk_bash_input "git checkout -b feat/PROJ-1234-foo" "fatal: A branch named 'feat/PROJ-1234-foo' already exists.")
  run_hook branch-detector.sh "$proj" "$payload"
  assert_exit 0
  assert_empty_stdout
  [ "$TESTS_FAILED" -eq 0 ] && pass

# ──────────────────────────────────────────────────────────────────────
# Summary
# ──────────────────────────────────────────────────────────────────────

print_summary
exit $?
